# Cultivar

A Stacks blockchain smart contract for managing plant variety and agricultural breeding rights. Cultivar provides seed developers, breeders, and agricultural organizations with on-chain tools to register hybrid lineages, record field trial data, issue commercialization licenses, and collect royalties — all enforced transparently by Clarity smart contract logic.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Contract Architecture](#contract-architecture)
  - [Constants](#constants)
  - [Data Maps](#data-maps)
- [Contract Functions](#contract-functions)
  - [Operator Management](#operator-management)
  - [Variety Registration](#variety-registration)
  - [Field Trial Management](#field-trial-management)
  - [License Management](#license-management)
  - [Read-Only Queries](#read-only-queries)
- [Error Codes](#error-codes)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

Cultivar enables seed developers to register plant varieties on-chain, document hybrid parent lineages, submit and manage field trial performance data, issue commercialization licenses to third parties, and programmatically collect royalty payments. The contract enforces access controls so that only authorized parties — the variety's registered breeder, the contract owner, or approved operators — can take sensitive actions.

---

## Features

- **Variety Registration** — Register named plant varieties with species classification, royalty rate, and optional free-text notes. A name-plus-species uniqueness index prevents duplicate registrations.
- **Hybrid Lineage Tracking** — Record up to four parent variety IDs per registered variety to document cross-breeding and hybrid derivation chains.
- **Status Lifecycle** — Varieties progress through a defined lifecycle: `PENDING` -> `CERTIFIED` -> `DEPRECATED` or `REVOKED`. Only certified varieties may be licensed.
- **Field Trial Records** — Submit georeferenced, seasonally-tagged field trials carrying yield (kg/ha), disease resistance scores, and drought tolerance scores. Trials can be updated, closed, or flagged as disputed.
- **Commercialization Licenses** — Breeders issue typed licenses (Research, Commercial, Exclusive, or Sublicensable) to named licensees with optional expiry blocks, territory designations, and per-license royalty rates.
- **Royalty Payment and Escrow** — Licensees pay royalties in microSTX. Payments are held in contract escrow and credited to the licensor's claimable balance. Breeders withdraw accumulated royalties at any time.
- **Operator Delegation** — The contract owner may designate approved operators who share administrative privileges for certification, revocation, and dispute management.
- **Fully On-Chain Queries** — All data is queryable via read-only functions with no off-chain indexer required for basic lookups.

---

## Contract Architecture

### Constants

| Constant | Value | Description |
|---|---|---|
| `MAX-ROYALTY-BPS` | `3000` | Maximum royalty rate in basis points (30%) |
| `MIN-LICENSE-BLOCKS` | `144` | Minimum license duration in blocks (approximately 1 day) |

**Variety status codes**

| Name | Value | Meaning |
|---|---|---|
| `STATUS-PENDING` | `0` | Registered but not yet certified |
| `STATUS-CERTIFIED` | `1` | Certified and eligible for licensing |
| `STATUS-REVOKED` | `2` | Administratively revoked |
| `STATUS-DEPRECATED` | `3` | Soft-retired by the breeder or admin |

**License type codes**

| Name | Value | Meaning |
|---|---|---|
| `LICENSE-RESEARCH` | `0` | Research and development use only |
| `LICENSE-COMMERCIAL` | `1` | Commercial production and sale |
| `LICENSE-EXCLUSIVE` | `2` | Exclusive commercial rights |
| `LICENSE-SUBLICENSABLE` | `3` | Licensee may sublicense to others |

**Trial status codes**

| Name | Value | Meaning |
|---|---|---|
| `TRIAL-OPEN` | `0` | Active and updatable |
| `TRIAL-CLOSED` | `1` | Finalized, no further updates |
| `TRIAL-DISPUTED` | `2` | Flagged by admin for review |

### Data Maps

| Map | Key | Purpose |
|---|---|---|
| `varieties` | `variety-id` | Core variety record including breeder, status, and royalty rate |
| `variety-name-index` | `name + species` | Uniqueness index mapping name/species pairs to a variety ID |
| `variety-parents` | `variety-id` | List of up to four parent variety IDs for hybrid lineage |
| `field-trials` | `trial-id` | Field trial record with performance metrics |
| `variety-trial-index` | `variety-id` | List of up to 32 trial IDs associated with a variety |
| `licenses` | `license-id` | Commercialization license record |
| `variety-licensee-index` | `variety-id + licensee` | Uniqueness index preventing duplicate licenses per licensee |
| `royalty-balances` | `breeder` | Accumulated claimable royalty balance in microSTX |
| `approved-operators` | `operator` | Active flag for delegated operator principals |

---

## Contract Functions

### Operator Management

#### `add-operator`

```clarity
(add-operator (operator principal))
```

Grants operator privileges to the specified principal. Only the contract owner may call this function. The operator principal must not already be active and must not be the contract owner itself.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `operator` | `principal` | The principal to grant operator access |

**Returns** `(ok true)` on success.

---

#### `remove-operator`

```clarity
(remove-operator (operator principal))
```

Revokes operator privileges from the specified principal. Only the contract owner may call this function. The operator must currently be active.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `operator` | `principal` | The principal to remove |

**Returns** `(ok true)` on success.

---

### Variety Registration

#### `register-variety`

```clarity
(register-variety (name (string-ascii 64)) (species (string-ascii 64)) (royalty-bps uint) (notes (string-ascii 256)) (parents (list 4 uint)))
```

Registers a new plant variety. The calling principal becomes the variety's breeder. Pass an empty list for `parents` when registering a non-hybrid variety. The name-and-species combination must be unique across all registered varieties.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `name` | `string-ascii 64` | Variety cultivar name (must be non-empty) |
| `species` | `string-ascii 64` | Binomial or common species name (must be non-empty) |
| `royalty-bps` | `uint` | Default royalty rate in basis points (0–3000) |
| `notes` | `string-ascii 256` | Free-text description or breeding notes |
| `parents` | `list 4 uint` | Parent variety IDs for hybrid lineage (empty list for non-hybrids) |

**Returns** `(ok variety-id)` where `variety-id` is the newly assigned ID.

---

#### `update-variety`

```clarity
(update-variety (variety-id uint) (royalty-bps uint) (notes (string-ascii 256)))
```

Updates the royalty rate and notes on a variety that is still in `PENDING` status. Only the registered breeder may update the variety. Once a variety is certified this function is no longer available.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `variety-id` | `uint` | ID of the variety to update |
| `royalty-bps` | `uint` | New royalty rate in basis points (0–3000) |
| `notes` | `string-ascii 256` | Replacement notes |

**Returns** `(ok true)` on success.

---

#### `certify-variety`

```clarity
(certify-variety (variety-id uint))
```

Certifies a pending variety, advancing its status to `CERTIFIED`. Only the contract owner or an approved operator may certify. Certified varieties become eligible for licensing.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `variety-id` | `uint` | ID of the pending variety to certify |

**Returns** `(ok true)` on success.

---

#### `revoke-variety`

```clarity
(revoke-variety (variety-id uint))
```

Revokes a variety, setting its status to `REVOKED`. Only the contract owner or an approved operator may revoke. Revocation is irreversible via the contract.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `variety-id` | `uint` | ID of the variety to revoke |

**Returns** `(ok true)` on success.

---

#### `deprecate-variety`

```clarity
(deprecate-variety (variety-id uint))
```

Soft-retires a certified variety by setting its status to `DEPRECATED`. The breeder, contract owner, or an approved operator may deprecate. Only varieties in `CERTIFIED` status may be deprecated.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `variety-id` | `uint` | ID of the certified variety to deprecate |

**Returns** `(ok true)` on success.

---

#### `transfer-variety`

```clarity
(transfer-variety (variety-id uint) (new-breeder principal))
```

Transfers breeder ownership of a variety to a new principal. Only the current breeder may initiate a transfer. The new breeder address must differ from the caller.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `variety-id` | `uint` | ID of the variety to transfer |
| `new-breeder` | `principal` | Recipient principal for breeder rights |

**Returns** `(ok true)` on success.

---

### Field Trial Management

#### `submit-trial`

```clarity
(submit-trial (variety-id uint) (location (string-ascii 64)) (season (string-ascii 16)) (yield-kg-ha uint) (disease-score uint) (drought-score uint) (notes (string-ascii 256)))
```

Submits a new field trial record linked to a variety. The variety must be in `PENDING` or `CERTIFIED` status. Only the variety's breeder, the contract owner, or an approved operator may submit trials. Disease and drought scores must be in the range 0–100.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `variety-id` | `uint` | ID of the variety being trialed |
| `location` | `string-ascii 64` | Geographic location of the trial (must be non-empty) |
| `season` | `string-ascii 16` | Growing season identifier, e.g. `"2025-Spring"` (must be non-empty) |
| `yield-kg-ha` | `uint` | Measured yield in kilograms per hectare |
| `disease-score` | `uint` | Disease resistance score (0–100) |
| `drought-score` | `uint` | Drought tolerance score (0–100) |
| `notes` | `string-ascii 256` | Supplementary trial notes |

**Returns** `(ok trial-id)` where `trial-id` is the newly assigned ID.

---

#### `update-trial`

```clarity
(update-trial (trial-id uint) (yield-kg-ha uint) (disease-score uint) (drought-score uint) (notes (string-ascii 256)))
```

Updates performance metrics on an open trial. Only the original submitter may update the trial. The trial must still have `TRIAL-OPEN` status.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `trial-id` | `uint` | ID of the trial to update |
| `yield-kg-ha` | `uint` | Revised yield figure in kilograms per hectare |
| `disease-score` | `uint` | Revised disease resistance score (0–100) |
| `drought-score` | `uint` | Revised drought tolerance score (0–100) |
| `notes` | `string-ascii 256` | Replacement notes |

**Returns** `(ok true)` on success.

---

#### `close-trial`

```clarity
(close-trial (trial-id uint))
```

Closes an open trial, preventing further updates. The trial submitter, the variety's breeder, the contract owner, or an approved operator may close a trial.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `trial-id` | `uint` | ID of the open trial to close |

**Returns** `(ok true)` on success.

---

#### `dispute-trial`

```clarity
(dispute-trial (trial-id uint))
```

Flags a trial as disputed. Only the contract owner or an approved operator may dispute a trial. A trial may not be disputed if it is already in `TRIAL-DISPUTED` status.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `trial-id` | `uint` | ID of the trial to flag as disputed |

**Returns** `(ok true)` on success.

---

### License Management

#### `issue-license`

```clarity
(issue-license (variety-id uint) (licensee principal) (license-type uint) (expires-at uint) (royalty-bps uint) (territory (string-ascii 64)) (notes (string-ascii 256)))
```

Issues a commercialization license for a certified variety. Only the variety's registered breeder may issue licenses. A licensee may hold at most one license per variety. Set `expires-at` to `0` for a perpetual license; otherwise the expiry block must be at least `MIN-LICENSE-BLOCKS` (144 blocks) beyond the current block height.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `variety-id` | `uint` | ID of the certified variety to license |
| `licensee` | `principal` | Recipient of the license (must not be the breeder) |
| `license-type` | `uint` | License category code (0=Research, 1=Commercial, 2=Exclusive, 3=Sublicensable) |
| `expires-at` | `uint` | Expiry block height, or `0` for perpetual |
| `royalty-bps` | `uint` | Royalty rate for this license in basis points (0–3000) |
| `territory` | `string-ascii 64` | Territorial scope of the license (e.g. `"United States"`) |
| `notes` | `string-ascii 256` | Additional license terms or notes |

**Returns** `(ok license-id)` where `license-id` is the newly assigned ID.

---

#### `revoke-license`

```clarity
(revoke-license (license-id uint))
```

Deactivates an active license. The original licensor, the contract owner, or an approved operator may revoke. Revoked licenses cannot be reinstated.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `license-id` | `uint` | ID of the active license to revoke |

**Returns** `(ok true)` on success.

---

#### `extend-license`

```clarity
(extend-license (license-id uint) (new-expires-at uint))
```

Extends the expiry block of a time-limited license. Only the original licensor may extend. The new expiry must be greater than the current expiry. Perpetual licenses (expires-at = 0) cannot be extended.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `license-id` | `uint` | ID of the active, time-limited license to extend |
| `new-expires-at` | `uint` | New expiry block height (must exceed current expiry) |

**Returns** `(ok true)` on success.

---

#### `pay-royalty`

```clarity
(pay-royalty (license-id uint) (payment uint))
```

Pays a royalty for usage under a license. The full payment amount in microSTX is transferred from the caller to the contract escrow. The royalty portion (calculated from the license's `royalty-bps`) is credited to the licensor's claimable balance. The license must be active and not expired.

**Parameters**

| Parameter | Type | Description |
|---|---|---|
| `license-id` | `uint` | ID of the license under which the payment is made |
| `payment` | `uint` | Gross payment amount in microSTX (must be greater than zero) |

**Returns** `(ok royalty-amount)` where `royalty-amount` is the microSTX credited to the licensor.

---

#### `claim-royalties`

```clarity
(claim-royalties)
```

Withdraws the caller's entire accumulated royalty balance from contract escrow to their wallet. The balance is zeroed before the transfer to prevent reentrancy. The caller must have a positive balance.

**Parameters** — None.

**Returns** `(ok amount)` where `amount` is the microSTX transferred.

---

### Read-Only Queries

#### `get-variety`

```clarity
(get-variety (variety-id uint))
```

Returns the full variety record for the given ID, or `none` if not found.

---

#### `get-variety-by-name`

```clarity
(get-variety-by-name (name (string-ascii 64)) (species (string-ascii 64)))
```

Looks up a variety by its name and species combination. Returns the full variety record or `none`.

---

#### `get-variety-parents`

```clarity
(get-variety-parents (variety-id uint))
```

Returns the list of parent variety IDs for the given variety, or `none` if no parent record exists.

---

#### `get-field-trial`

```clarity
(get-field-trial (trial-id uint))
```

Returns the full field trial record for the given trial ID, or `none` if not found.

---

#### `get-variety-trials`

```clarity
(get-variety-trials (variety-id uint))
```

Returns the list of trial IDs associated with the given variety, or `none` if no trials have been submitted.

---

#### `get-license`

```clarity
(get-license (license-id uint))
```

Returns the full license record for the given license ID, or `none` if not found.

---

#### `get-license-for-licensee`

```clarity
(get-license-for-licensee (variety-id uint) (licensee principal))
```

Returns the license record held by the specified licensee for the given variety, or `none` if no such license exists.

---

#### `get-royalty-balance`

```clarity
(get-royalty-balance (breeder principal))
```

Returns the claimable royalty balance for the given breeder principal in microSTX. Returns `{ balance: u0 }` if no balance record exists.

---

#### `is-license-valid`

```clarity
(is-license-valid (license-id uint))
```

Returns `true` if the license is active and not expired at the current block height, `false` otherwise.

---

#### `get-variety-count`

```clarity
(get-variety-count)
```

Returns the total number of varieties registered since contract deployment.

---

#### `get-trial-count`

```clarity
(get-trial-count)
```

Returns the total number of field trials submitted since contract deployment.

---

#### `get-license-count`

```clarity
(get-license-count)
```

Returns the total number of licenses issued since contract deployment.

---

#### `is-approved-operator`

```clarity
(is-approved-operator (operator principal))
```

Returns `true` if the given principal is an active approved operator, `false` otherwise.

---

## Error Codes

| Code | Constant | Description |
|---|---|---|
| `u100` | `ERR-NOT-AUTHORIZED` | Caller lacks permission for this action |
| `u101` | `ERR-VARIETY-NOT-FOUND` | No variety record found for the given ID |
| `u102` | `ERR-VARIETY-EXISTS` | A variety with this name and species is already registered |
| `u103` | `ERR-PARENT-NOT-FOUND` | One or more parent variety IDs do not exist |
| `u104` | `ERR-TRIAL-NOT-FOUND` | No trial record found for the given ID |
| `u105` | `ERR-LICENSE-NOT-FOUND` | No license record found for the given ID |
| `u106` | `ERR-LICENSE-EXISTS` | The licensee already holds a license for this variety |
| `u107` | `ERR-LICENSE-EXPIRED` | The license has passed its expiry block |
| `u108` | `ERR-LICENSE-INACTIVE` | The license has been revoked |
| `u109` | `ERR-INVALID-PARAMS` | One or more parameters fail validation |
| `u110` | `ERR-ALREADY-CERTIFIED` | The variety is already certified (or beyond pending) |
| `u111` | `ERR-NOT-CERTIFIED` | The variety is not in certified status |
| `u112` | `ERR-ROYALTY-TOO-HIGH` | Royalty rate exceeds the 3000 basis point maximum |
| `u113` | `ERR-INSUFFICIENT-PAYMENT` | Payment amount is too low |
| `u114` | `ERR-TRANSFER-FAILED` | STX transfer failed |
| `u115` | `ERR-SELF-PARENT` | A variety cannot list itself as a parent |
| `u116` | `ERR-MAX-PARENTS-REACHED` | The parent list exceeds the four-entry maximum |
| `u117` | `ERR-TRIAL-CLOSED` | The trial is closed and cannot be modified |
| `u118` | `ERR-ALREADY-OPERATOR` | The principal is already an active operator |
| `u119` | `ERR-NOT-OPERATOR` | The principal is not a currently active operator |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for test tooling)
- A [Hiro Wallet](https://wallet.hiro.so/) or other Stacks-compatible wallet for testnet and mainnet deployment

### Clone and Initialize

```bash
git clone https://github.com/your-org/cultivar.git
cd cultivar
clarinet check
```

`clarinet check` parses and type-checks all Clarity contracts. A clean run with no errors confirms the contract is syntactically valid.

### Project Structure

```
cultivar/
  contracts/
    cultivar.clar        # Main contract
  tests/
    cultivar.test.ts     # Vitest integration tests
  Clarinet.toml          # Project configuration
  settings/
    Devnet.toml          # Local devnet configuration
    Testnet.toml         # Testnet deployment configuration
    Mainnet.toml         # Mainnet deployment configuration
```

---

## Running Tests

Clarinet ships with an integrated test harness backed by Vitest and the Clarinet SDK.

```bash
# Run all tests
clarinet test

# Run tests with coverage report
clarinet test --coverage

# Run a specific test file
clarinet test tests/cultivar.test.ts
```

To launch an interactive Clarinet console for manual exploration:

```bash
clarinet console
```

Within the console you can call any public or read-only function directly:

```clarity
(contract-call? .cultivar register-variety "Zenith-X1" "Zea mays" u500 "High-yield hybrid" (list))
(contract-call? .cultivar get-variety u1)
```

---

## Deployment

### Testnet

1. Configure your deployer account in `settings/Testnet.toml` with a funded testnet mnemonic. Testnet STX is available from the [Stacks faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. Verify the contract one final time:

   ```bash
   clarinet check
   ```

3. Deploy to testnet:

   ```bash
   clarinet deployments apply --testnet
   ```

4. Confirm the deployment by looking up the contract on the [Stacks Testnet Explorer](https://explorer.hiro.so/?chain=testnet).

### Mainnet

1. Ensure the deployer address in `settings/Mainnet.toml` holds sufficient STX to cover transaction fees.

2. Generate and review the deployment plan before applying:

   ```bash
   clarinet deployments generate --mainnet
   ```

   Inspect the generated plan file under `deployments/` to confirm contract addresses and transaction order.

3. Apply the deployment:

   ```bash
   clarinet deployments apply --mainnet
   ```

4. Verify the deployed contract on the [Stacks Mainnet Explorer](https://explorer.hiro.so/).

### Post-Deployment Setup

After deployment, the contract owner address (the `tx-sender` at deploy time) is permanently set as `CONTRACT-OWNER`. Perform the following administrative steps as needed:

1. **Add operators** — delegate certification and administrative tasks to trusted principals:

   ```clarity
   (contract-call? .cultivar add-operator 'SP...)
   ```

2. **Register the first variety** — the deployer can immediately register varieties:

   ```clarity
   (contract-call? .cultivar register-variety "VarietyName" "Species name" u200 "Notes here" (list))
   ```

3. **Certify varieties** — as owner or operator, certify pending varieties to enable licensing:

   ```clarity
   (contract-call? .cultivar certify-variety u1)
   ```

---

## Security Considerations

- **CONTRACT-OWNER is immutable.** The owner principal is set to `tx-sender` at deploy time and cannot be changed. Deploy from a dedicated, secured wallet.
- **Royalty escrow.** All royalty payments are held in the contract itself. The `claim-royalties` function zeros a breeder's balance before executing the STX transfer, preventing double-claim attacks.
- **Basis point cap.** Royalty rates are hard-capped at 3000 bps (30%) for both variety registrations and individual licenses.
- **License uniqueness.** The `variety-licensee-index` map enforces a one-license-per-licensee-per-variety constraint at the contract level. A licensor must revoke an existing license before a new one can be issued to the same licensee for the same variety.
- **Trial index overflow.** The `append-trial-to-index` private function uses `unwrap-panic` on the `as-max-len?` call capped at 32 entries. Once a variety accumulates 32 trial records the function will panic. Monitor trial volume on high-activity varieties and consider off-chain archival workflows.
- **Parent validation.** All parent variety IDs in the `parents` list are validated to exist and to differ from the child variety ID before the variety is stored.

---

## License

This project is released under the [MIT License](LICENSE).