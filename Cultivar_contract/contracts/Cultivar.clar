;; Cultivar - Plant Variety and Agricultural Breeding Rights
;; Manages hybrid lineage, field trial data, and commercialization licenses
;; for seed developers on the Stacks blockchain.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED         (err u100))
(define-constant ERR-VARIETY-NOT-FOUND      (err u101))
(define-constant ERR-VARIETY-EXISTS         (err u102))
(define-constant ERR-PARENT-NOT-FOUND       (err u103))
(define-constant ERR-TRIAL-NOT-FOUND        (err u104))
(define-constant ERR-LICENSE-NOT-FOUND      (err u105))
(define-constant ERR-LICENSE-EXISTS         (err u106))
(define-constant ERR-LICENSE-EXPIRED        (err u107))
(define-constant ERR-LICENSE-INACTIVE       (err u108))
(define-constant ERR-INVALID-PARAMS         (err u109))
(define-constant ERR-ALREADY-CERTIFIED      (err u110))
(define-constant ERR-NOT-CERTIFIED          (err u111))
(define-constant ERR-ROYALTY-TOO-HIGH       (err u112))
(define-constant ERR-INSUFFICIENT-PAYMENT   (err u113))
(define-constant ERR-TRANSFER-FAILED        (err u114))
(define-constant ERR-SELF-PARENT            (err u115))
(define-constant ERR-MAX-PARENTS-REACHED    (err u116))
(define-constant ERR-TRIAL-CLOSED           (err u117))
(define-constant ERR-ALREADY-OPERATOR       (err u118))
(define-constant ERR-NOT-OPERATOR           (err u119))

;; Variety status codes
(define-constant STATUS-PENDING     u0)
(define-constant STATUS-CERTIFIED   u1)
(define-constant STATUS-REVOKED     u2)
(define-constant STATUS-DEPRECATED  u3)

;; License type codes
(define-constant LICENSE-RESEARCH       u0)
(define-constant LICENSE-COMMERCIAL     u1)
(define-constant LICENSE-EXCLUSIVE      u2)
(define-constant LICENSE-SUBLICENSABLE  u3)

;; Trial status codes
(define-constant TRIAL-OPEN     u0)
(define-constant TRIAL-CLOSED   u1)
(define-constant TRIAL-DISPUTED u2)

;; Caps
(define-constant MAX-ROYALTY-BPS    u3000)  ;; 30% max royalty in basis points
(define-constant MIN-LICENSE-BLOCKS u144)   ;; ~1 day minimum license duration

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var variety-id-nonce   uint u0)
(define-data-var trial-id-nonce     uint u0)
(define-data-var license-id-nonce   uint u0)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Core variety record
(define-map varieties
  { variety-id: uint }
  {
    name:            (string-ascii 64),
    species:         (string-ascii 64),
    breeder:         principal,
    registered-at:   uint,
    certified-at:    (optional uint),
    status:          uint,
    royalty-bps:     uint,
    notes:           (string-ascii 256)
  }
)

;; Name + species -> variety-id uniqueness index
(define-map variety-name-index
  { name: (string-ascii 64), species: (string-ascii 64) }
  { variety-id: uint }
)

;; Hybrid lineage: up to 4 parent variety-ids per child
(define-map variety-parents
  { variety-id: uint }
  { parent-ids: (list 4 uint) }
)

;; Field trial record
(define-map field-trials
  { trial-id: uint }
  {
    variety-id:      uint,
    location:        (string-ascii 64),
    season:          (string-ascii 16),
    submitter:       principal,
    submitted-at:    uint,
    status:          uint,
    yield-kg-ha:     uint,
    disease-score:   uint,
    drought-score:   uint,
    notes:           (string-ascii 256)
  }
)

;; variety-id -> list of up to 32 trial-ids
(define-map variety-trial-index
  { variety-id: uint }
  { trial-ids: (list 32 uint) }
)

;; Commercialization license record
(define-map licenses
  { license-id: uint }
  {
    variety-id:      uint,
    licensee:        principal,
    licensor:        principal,
    license-type:    uint,
    issued-at:       uint,
    expires-at:      uint,            ;; 0 = perpetual
    active:          bool,
    royalty-bps:     uint,
    territory:       (string-ascii 64),
    notes:           (string-ascii 256)
  }
)

;; (variety-id, licensee) -> license-id uniqueness index
(define-map variety-licensee-index
  { variety-id: uint, licensee: principal }
  { license-id: uint }
)

;; Claimable royalty balances per breeder (in microSTX)
(define-map royalty-balances
  { breeder: principal }
  { balance: uint }
)

;; Approved operators who can act on behalf of CONTRACT-OWNER
(define-map approved-operators
  { operator: principal }
  { active: bool }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-operator)
  (match (map-get? approved-operators { operator: tx-sender })
    entry (get active entry)
    false
  )
)

(define-private (is-owner-or-operator)
  (or (is-owner) (is-operator))
)

(define-private (variety-exists (vid uint))
  (is-some (map-get? varieties { variety-id: vid }))
)

(define-private (get-variety-status (vid uint))
  (match (map-get? varieties { variety-id: vid })
    v (get status v)
    STATUS-PENDING
  )
)

(define-private (is-variety-certified (vid uint))
  (is-eq (get-variety-status vid) STATUS-CERTIFIED)
)

;; Append trial-id to per-variety index (no-op if already at max 32)
(define-private (append-trial-to-index (vid uint) (tid uint))
  (let (
    (current (default-to { trial-ids: (list) }
                          (map-get? variety-trial-index { variety-id: vid })))
    (lst (get trial-ids current))
  )
    (map-set variety-trial-index
             { variety-id: vid }
             { trial-ids: (unwrap-panic (as-max-len? (append lst tid) u32)) })
  )
)

;; Credit royalty balance for a breeder
(define-private (credit-royalty (breeder principal) (amount uint))
  (let (
    (current (default-to { balance: u0 }
                          (map-get? royalty-balances { breeder: breeder })))
  )
    (map-set royalty-balances
             { breeder: breeder }
             { balance: (+ (get balance current) amount) })
  )
)

;; Fold helper: validate each parent id exists and differs from the child
(define-private (validate-parent-fold
  (pid uint)
  (acc { ok: bool, child-id: uint })
)
  {
    ok: (and (get ok acc)
             (variety-exists pid)
             (not (is-eq pid (get child-id acc)))),
    child-id: (get child-id acc)
  }
)

;; Compute royalty amount from a gross payment and basis points
(define-private (calc-royalty (payment uint) (bps uint))
  (/ (* payment bps) u10000)
)

;; ============================================================
;; OPERATOR MANAGEMENT
;; ============================================================

(define-public (add-operator (operator principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq operator CONTRACT-OWNER)) ERR-INVALID-PARAMS)
    (asserts! (match (map-get? approved-operators { operator: operator })
                entry (not (get active entry))
                true)
              ERR-ALREADY-OPERATOR)
    (map-set approved-operators { operator: operator } { active: true })
    (ok true)
  )
)

(define-public (remove-operator (operator principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (match (map-get? approved-operators { operator: operator })
                entry (get active entry)
                false)
              ERR-NOT-OPERATOR)
    (map-set approved-operators { operator: operator } { active: false })
    (ok true)
  )
)

;; ============================================================
;; VARIETY REGISTRATION
;; ============================================================

;; Register a new plant variety.
;; Pass an empty list for parents on non-hybrid varieties.
(define-public (register-variety
  (name         (string-ascii 64))
  (species      (string-ascii 64))
  (royalty-bps  uint)
  (notes        (string-ascii 256))
  (parents      (list 4 uint))
)
  (let (
    (vid          (+ (var-get variety-id-nonce) u1))
    (parent-check (fold validate-parent-fold parents
                        { ok: true, child-id: vid }))
  )
    (asserts! (> (len name) u0)    ERR-INVALID-PARAMS)
    (asserts! (> (len species) u0) ERR-INVALID-PARAMS)
    (asserts! (<= royalty-bps MAX-ROYALTY-BPS) ERR-ROYALTY-TOO-HIGH)
    (asserts! (is-none (map-get? variety-name-index
                                  { name: name, species: species }))
              ERR-VARIETY-EXISTS)
    (asserts! (get ok parent-check) ERR-PARENT-NOT-FOUND)

    (map-set varieties
      { variety-id: vid }
      {
        name:          name,
        species:       species,
        breeder:       tx-sender,
        registered-at: stacks-block-height,
        certified-at:  none,
        status:        STATUS-PENDING,
        royalty-bps:   royalty-bps,
        notes:         notes
      }
    )

    (map-set variety-name-index
      { name: name, species: species }
      { variety-id: vid }
    )

    (if (> (len parents) u0)
      (map-set variety-parents { variety-id: vid } { parent-ids: parents })
      true
    )

    (var-set variety-id-nonce vid)
    (ok vid)
  )
)

;; Update royalty rate and notes on a still-pending variety (breeder only)
(define-public (update-variety
  (variety-id  uint)
  (royalty-bps uint)
  (notes       (string-ascii 256))
)
  (let (
    (v (unwrap! (map-get? varieties { variety-id: variety-id })
                ERR-VARIETY-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get breeder v)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status v) STATUS-PENDING) ERR-ALREADY-CERTIFIED)
    (asserts! (<= royalty-bps MAX-ROYALTY-BPS) ERR-ROYALTY-TOO-HIGH)

    (map-set varieties
      { variety-id: variety-id }
      (merge v { royalty-bps: royalty-bps, notes: notes })
    )
    (ok true)
  )
)

;; Certify a registered variety (owner or operator only)
(define-public (certify-variety (variety-id uint))
  (let (
    (v (unwrap! (map-get? varieties { variety-id: variety-id })
                ERR-VARIETY-NOT-FOUND))
  )
    (asserts! (is-owner-or-operator) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status v) STATUS-PENDING) ERR-ALREADY-CERTIFIED)

    (map-set varieties
      { variety-id: variety-id }
      (merge v {
        status:       STATUS-CERTIFIED,
        certified-at: (some stacks-block-height)
      })
    )
    (ok true)
  )
)

;; Revoke a variety (owner or operator only)
(define-public (revoke-variety (variety-id uint))
  (let (
    (v (unwrap! (map-get? varieties { variety-id: variety-id })
                ERR-VARIETY-NOT-FOUND))
  )
    (asserts! (is-owner-or-operator) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq (get status v) STATUS-REVOKED)) ERR-INVALID-PARAMS)

    (map-set varieties
      { variety-id: variety-id }
      (merge v { status: STATUS-REVOKED })
    )
    (ok true)
  )
)

;; Soft-retire a certified variety (breeder, owner, or operator)
(define-public (deprecate-variety (variety-id uint))
  (let (
    (v (unwrap! (map-get? varieties { variety-id: variety-id })
                ERR-VARIETY-NOT-FOUND))
  )
    (asserts! (or (is-eq tx-sender (get breeder v)) (is-owner-or-operator))
              ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status v) STATUS-CERTIFIED) ERR-NOT-CERTIFIED)

    (map-set varieties
      { variety-id: variety-id }
      (merge v { status: STATUS-DEPRECATED })
    )
    (ok true)
  )
)

;; Transfer breeder ownership of a variety to a new principal
(define-public (transfer-variety (variety-id uint) (new-breeder principal))
  (let (
    (v (unwrap! (map-get? varieties { variety-id: variety-id })
                ERR-VARIETY-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get breeder v)) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq new-breeder tx-sender)) ERR-INVALID-PARAMS)

    (map-set varieties
      { variety-id: variety-id }
      (merge v { breeder: new-breeder })
    )
    (ok true)
  )
)

;; ============================================================
;; FIELD TRIAL MANAGEMENT
;; ============================================================

;; Submit field trial results for a variety (breeder, owner, or operator)
(define-public (submit-trial
  (variety-id    uint)
  (location      (string-ascii 64))
  (season        (string-ascii 16))
  (yield-kg-ha   uint)
  (disease-score uint)
  (drought-score uint)
  (notes         (string-ascii 256))
)
  (let (
    (tid (+ (var-get trial-id-nonce) u1))
    (v   (unwrap! (map-get? varieties { variety-id: variety-id })
                  ERR-VARIETY-NOT-FOUND))
  )
    (asserts! (> (len location) u0) ERR-INVALID-PARAMS)
    (asserts! (> (len season) u0)   ERR-INVALID-PARAMS)
    (asserts! (<= disease-score u100) ERR-INVALID-PARAMS)
    (asserts! (<= drought-score u100) ERR-INVALID-PARAMS)
    (asserts! (or (is-eq tx-sender (get breeder v)) (is-owner-or-operator))
              ERR-NOT-AUTHORIZED)
    ;; Variety must not be revoked or deprecated to accept new trials
    (asserts! (or (is-eq (get status v) STATUS-CERTIFIED)
                  (is-eq (get status v) STATUS-PENDING))
              ERR-VARIETY-NOT-FOUND)

    (map-set field-trials
      { trial-id: tid }
      {
        variety-id:    variety-id,
        location:      location,
        season:        season,
        submitter:     tx-sender,
        submitted-at:  stacks-block-height,
        status:        TRIAL-OPEN,
        yield-kg-ha:   yield-kg-ha,
        disease-score: disease-score,
        drought-score: drought-score,
        notes:         notes
      }
    )

    (append-trial-to-index variety-id tid)
    (var-set trial-id-nonce tid)
    (ok tid)
  )
)

;; Update performance data on an open trial (original submitter only)
(define-public (update-trial
  (trial-id      uint)
  (yield-kg-ha   uint)
  (disease-score uint)
  (drought-score uint)
  (notes         (string-ascii 256))
)
  (let (
    (t (unwrap! (map-get? field-trials { trial-id: trial-id })
                ERR-TRIAL-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get submitter t)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status t) TRIAL-OPEN) ERR-TRIAL-CLOSED)
    (asserts! (<= disease-score u100) ERR-INVALID-PARAMS)
    (asserts! (<= drought-score u100) ERR-INVALID-PARAMS)

    (map-set field-trials
      { trial-id: trial-id }
      (merge t {
        yield-kg-ha:   yield-kg-ha,
        disease-score: disease-score,
        drought-score: drought-score,
        notes:         notes
      })
    )
    (ok true)
  )
)

;; Close a trial (submitter, breeder of that variety, owner, or operator)
(define-public (close-trial (trial-id uint))
  (let (
    (t (unwrap! (map-get? field-trials { trial-id: trial-id })
                ERR-TRIAL-NOT-FOUND))
    (v (unwrap! (map-get? varieties { variety-id: (get variety-id t) })
                ERR-VARIETY-NOT-FOUND))
  )
    (asserts! (or (is-eq tx-sender (get submitter t))
                  (is-eq tx-sender (get breeder v))
                  (is-owner-or-operator))
              ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status t) TRIAL-OPEN) ERR-TRIAL-CLOSED)

    (map-set field-trials
      { trial-id: trial-id }
      (merge t { status: TRIAL-CLOSED })
    )
    (ok true)
  )
)

;; Flag a trial as disputed (owner or operator only)
(define-public (dispute-trial (trial-id uint))
  (let (
    (t (unwrap! (map-get? field-trials { trial-id: trial-id })
                ERR-TRIAL-NOT-FOUND))
  )
    (asserts! (is-owner-or-operator) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq (get status t) TRIAL-DISPUTED)) ERR-INVALID-PARAMS)

    (map-set field-trials
      { trial-id: trial-id }
      (merge t { status: TRIAL-DISPUTED })
    )
    (ok true)
  )
)

;; ============================================================
;; LICENSE MANAGEMENT
;; ============================================================

;; Issue a commercialization license for a certified variety.
;; Set expires-at to 0 for a perpetual license.
;; Only the variety's breeder may issue licenses.
(define-public (issue-license
  (variety-id    uint)
  (licensee      principal)
  (license-type  uint)
  (expires-at    uint)
  (royalty-bps   uint)
  (territory     (string-ascii 64))
  (notes         (string-ascii 256))
)
  (let (
    (lid (+ (var-get license-id-nonce) u1))
    (v   (unwrap! (map-get? varieties { variety-id: variety-id })
                  ERR-VARIETY-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get breeder v)) ERR-NOT-AUTHORIZED)
    (asserts! (is-variety-certified variety-id)  ERR-NOT-CERTIFIED)
    (asserts! (not (is-eq licensee tx-sender))   ERR-INVALID-PARAMS)
    (asserts! (<= royalty-bps MAX-ROYALTY-BPS)   ERR-ROYALTY-TOO-HIGH)
    ;; expires-at 0 = perpetual; otherwise must be in the future by MIN-LICENSE-BLOCKS
    (asserts! (or (is-eq expires-at u0)
                  (> expires-at (+ stacks-block-height MIN-LICENSE-BLOCKS)))
              ERR-INVALID-PARAMS)
    (asserts! (is-none (map-get? variety-licensee-index
                                  { variety-id: variety-id, licensee: licensee }))
              ERR-LICENSE-EXISTS)
    (asserts! (or (is-eq license-type LICENSE-RESEARCH)
                  (is-eq license-type LICENSE-COMMERCIAL)
                  (is-eq license-type LICENSE-EXCLUSIVE)
                  (is-eq license-type LICENSE-SUBLICENSABLE))
              ERR-INVALID-PARAMS)

    (map-set licenses
      { license-id: lid }
      {
        variety-id:   variety-id,
        licensee:     licensee,
        licensor:     tx-sender,
        license-type: license-type,
        issued-at:    stacks-block-height,
        expires-at:   expires-at,
        active:       true,
        royalty-bps:  royalty-bps,
        territory:    territory,
        notes:        notes
      }
    )

    (map-set variety-licensee-index
      { variety-id: variety-id, licensee: licensee }
      { license-id: lid }
    )

    (var-set license-id-nonce lid)
    (ok lid)
  )
)

;; Revoke an active license (licensor, owner, or operator)
(define-public (revoke-license (license-id uint))
  (let (
    (lic (unwrap! (map-get? licenses { license-id: license-id })
                  ERR-LICENSE-NOT-FOUND))
  )
    (asserts! (or (is-eq tx-sender (get licensor lic)) (is-owner-or-operator))
              ERR-NOT-AUTHORIZED)
    (asserts! (get active lic) ERR-LICENSE-INACTIVE)

    (map-set licenses
      { license-id: license-id }
      (merge lic { active: false })
    )
    (ok true)
  )
)

;; Extend a time-limited license expiry (licensor only, new date must be later)
(define-public (extend-license (license-id uint) (new-expires-at uint))
  (let (
    (lic (unwrap! (map-get? licenses { license-id: license-id })
                  ERR-LICENSE-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get licensor lic)) ERR-NOT-AUTHORIZED)
    (asserts! (get active lic) ERR-LICENSE-INACTIVE)
    ;; Cannot extend a perpetual license (expires-at = 0)
    (asserts! (not (is-eq (get expires-at lic) u0)) ERR-INVALID-PARAMS)
    (asserts! (> new-expires-at (get expires-at lic)) ERR-INVALID-PARAMS)

    (map-set licenses
      { license-id: license-id }
      (merge lic { expires-at: new-expires-at })
    )
    (ok true)
  )
)

;; Pay a royalty for usage under a license.
;; The full payment (microSTX) is transferred to the contract; the
;; calculated royalty portion is credited to the licensor's claimable balance.
(define-public (pay-royalty (license-id uint) (payment uint))
  (let (
    (lic           (unwrap! (map-get? licenses { license-id: license-id })
                            ERR-LICENSE-NOT-FOUND))
    (royalty-amount (calc-royalty payment (get royalty-bps lic)))
  )
    (asserts! (get active lic) ERR-LICENSE-INACTIVE)
    (asserts! (or (is-eq (get expires-at lic) u0)
                  (< stacks-block-height (get expires-at lic)))
              ERR-LICENSE-EXPIRED)
    (asserts! (> payment u0) ERR-INVALID-PARAMS)

    ;; Transfer payment to contract escrow
    (unwrap! (stx-transfer? payment tx-sender (as-contract tx-sender))
             ERR-TRANSFER-FAILED)

    ;; Credit the royalty portion to the licensor's withdrawable balance
    (credit-royalty (get licensor lic) royalty-amount)

    (ok royalty-amount)
  )
)

;; Withdraw accumulated royalties to the caller's wallet
(define-public (claim-royalties)
  (let (
    (entry  (unwrap! (map-get? royalty-balances { breeder: tx-sender })
                     ERR-NOT-AUTHORIZED))
    (amount (get balance entry))
    (caller tx-sender)
  )
    (asserts! (> amount u0) ERR-INVALID-PARAMS)

    ;; Zero out balance before transfer to prevent double-claim
    (map-set royalty-balances { breeder: caller } { balance: u0 })

    ;; Transfer from contract to the breeder
    (unwrap! (as-contract (stx-transfer? amount tx-sender caller))
             ERR-TRANSFER-FAILED)

    (ok amount)
  )
)

;; ============================================================
;; READ-ONLY QUERIES
;; ============================================================

(define-read-only (get-variety (variety-id uint))
  (map-get? varieties { variety-id: variety-id })
)

(define-read-only (get-variety-by-name
  (name    (string-ascii 64))
  (species (string-ascii 64))
)
  (match (map-get? variety-name-index { name: name, species: species })
    idx (map-get? varieties { variety-id: (get variety-id idx) })
    none
  )
)

(define-read-only (get-variety-parents (variety-id uint))
  (map-get? variety-parents { variety-id: variety-id })
)

(define-read-only (get-field-trial (trial-id uint))
  (map-get? field-trials { trial-id: trial-id })
)

(define-read-only (get-variety-trials (variety-id uint))
  (map-get? variety-trial-index { variety-id: variety-id })
)

(define-read-only (get-license (license-id uint))
  (map-get? licenses { license-id: license-id })
)

(define-read-only (get-license-for-licensee (variety-id uint) (licensee principal))
  (match (map-get? variety-licensee-index { variety-id: variety-id, licensee: licensee })
    idx (map-get? licenses { license-id: (get license-id idx) })
    none
  )
)

(define-read-only (get-royalty-balance (breeder principal))
  (default-to { balance: u0 }
    (map-get? royalty-balances { breeder: breeder }))
)

(define-read-only (is-license-valid (license-id uint))
  (match (map-get? licenses { license-id: license-id })
    lic (and
          (get active lic)
          (or (is-eq (get expires-at lic) u0)
              (< stacks-block-height (get expires-at lic))))
    false
  )
)

(define-read-only (get-variety-count)
  (var-get variety-id-nonce)
)

(define-read-only (get-trial-count)
  (var-get trial-id-nonce)
)

(define-read-only (get-license-count)
  (var-get license-id-nonce)
)

(define-read-only (is-approved-operator (operator principal))
  (match (map-get? approved-operators { operator: operator })
    entry (get active entry)
    false
  )
)
