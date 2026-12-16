# Formal Threat Model, OpSec Policy & Decentralization Roadmap (`v2.3.0`)

**Repository:** `Faang21/warga-contracts` (`v2.3.0`)  
**Entity:** PT UMKM RUMAHAN DIGITAL  
**Compiler & Suite:** Vyper `0.4.3+commit.bff19ea2` (`14` contracts, `v2.2.0` baseline `2,975` SLOC + `v2.3.0` hardening, zero external dependencies)

---

## 1. Custodial vs. Non-Custodial Component Classification

| Classification | Contracts | Trust Model | Mainnet BNB Smart Chain (BSC) Strategy |
| :--- | :--- | :--- | :--- |
| **Non-Custodial / Trust-Minimized** | `WargaCoin.vy`, `MerchantEscrow.vy`, `WargaSwapV3Pool.vy`, `WargaMultiCurrencyVault.vy`, `WargaBridgeVault.vy`, `WrgVault.vy`, `QuantumGuardVault.vy` | Enforced in immutable Vyper bytecode: zero admin fund seizure, always-open LP withdrawals, permissionless escrow expiry & 14-day abandoned-dispute failsafe, M-of-N oracle/relayer quorums | BEP-20 `$WRG` live on BSC (`0x2c5756e699C897a68A6390040c5FdD3Aa04bc76e`); escrow & vaults deployed on BSC after independent third-party audit with privileged roles on hardware **Safe 3-of-5 Multisigs** |
| **Permissioned Identity / Registry** | `MerchantKYCBadgeNFT.vy`, `WargaTokenRegistry.vy`, `ValidatorRegistry.vy` | Zero PII on-chain (SHA-256 hash only); permanent ERC-5192 Soulbound non-transferability; 2-step governance handover | Operated by verified MSME compliance multisig |
| **Regulated Custodial Wrappers** | `IDRToken.vy`, `USDTToken.vy`, `JPYToken.vy`, `WargaRegionalToken.vy` | **Explicitly Custodial** 1:1 fiat-backed settlement tokens backed by PT UMKM Rumahan Digital's regulated accounts, bounded by rolling 24h `daily_mint_limit` circuit breakers | **Native canonical USDT/USDC replaces custodial USD wrappers on BNB Smart Chain (BSC)**; regional fiat wrappers remain transparently disclosed as regulated custodial rails |

---

## 2. Complete 14-Contract Privilege Boundary & Actor Matrix

| Contract | Privileged Role(s) | Exact Allowed Actions | Strictly Forbidden Actions (Enforced in Bytecode) |
| :--- | :--- | :--- | :--- |
| **`WargaCoin.vy`** | `governance_multisig` (2-step handover) | `toggle_pause()`, `propose_governance_multisig()` | **CANNOT mint** (zero `mint()` function anywhere), cannot freeze individual accounts, cannot confiscate balances |
| **`MerchantEscrow.vy`** *(v2.2)* | `operator` (2-step handover; Safe 3-of-5 in prod) | `resolve_dispute()` / `resolve_dispute_split()` **ONLY** when `is_disputed == True` **AND** `>= 24h` timelock elapsed; `recover_stray_token()` (non-settlement only) | **CANNOT call `release_escrow()`**, **CANNOT call `refund_escrow()`**, **CANNOT touch undisputed orders**, **CANNOT bypass 24h timelock**, **CANNOT block 14-day permissionless `claim_abandoned_dispute()`**, **CANNOT withdraw `settlement_token`** |
| **`WargaSwapV3Pool.vy`** | `owner` (2-step handover) | `toggle_pause()` (halts `swap` & `add_liquidity`), `recover_stray_token()` (non-reserve only) | **CANNOT block `remove_liquidity()`** (LP exit ALWAYS open), **CANNOT withdraw reserves**, **CANNOT alter ERC-20 `WRG-LP` balances**; rejects fee-on-transfer tokens at runtime |
| **`WargaMultiCurrencyVault.vy`** *(v2.3)* | `governance` (2-step + `renounce_governance()`), `oracles[]` (M-of-N median quorum) | Oracles submit price votes via tolerance-bounded median `submit_oracle_price()` (`<= 2%` spread, `<= 5%` max deviation); governance configures tokens/quorum/pause | **Single oracle CANNOT move price or DoS a round**; **CANNOT block `withdraw_liquidity()`** (LP exit ALWAYS open even when paused); **CANNOT drain segregated LP reserves** (`>5%` utilization pays dynamic surcharge to LPs) |
| **`WargaBridgeVault.vy`** *(v2.3)* | `relayers[]` (M-of-N quorum), `guardian` (2-step rotatable), `governance` (2-step + `renounce_governance()`) | Relayers attest via `attest_release()` (M-of-N required); `guardian` can `veto_release()` during challenge window; governance configures `small_velocity_limit`, rotates `guardian`, and executes 48h timelocked `queue_unveto`/`execute_unveto` | **Single relayer CANNOT release funds**; **CANNOT smurf beyond 1h velocity cap without triggering challenge window**; **Compromised guardian CANNOT permanently censor deposits**; **CANNOT replay processed `deposit_id`** |
| **`WrgVault.vy`** | `signers[]` (M-of-N threshold) | `propose_transfer()`, `confirm_proposal()`, `execute_proposal()` | Single signer cannot move funds; duplicate signers rejected at deployment |
| **`QuantumGuardVault.vy`** | `owner` (2-step handover) + offline SHA-256 preimage holder | `toggle_pause()`, 2-phase `commit_withdrawal()` + `reveal_and_execute()` / `rotate_anchor()` (`>= 2`-block delay on both) | **Compromised ECDSA `owner` CANNOT drain funds or front-run anchor rotation** without offline SHA-256 preimage + prior commit; preimages are strictly one-time |
| **`MerchantKYCBadgeNFT.vy`** | `owner` (2-step handover), `minter` | `mintBadge()` (SHA-256 hash only, zero PII), `revokeBadge()` (`Unlocked` + `Revoked`) | Transfers & approvals permanently revert (ERC-5192 Soulbound) |
| **`IDRToken.vy` / `USDTToken.vy` / `JPYToken.vy`** | `owner` (custodian multisig, 2-step handover) | `mint()` (capped by rolling 24h `daily_mint_limit`), `burn()`, `toggle_pause()`, `set_daily_mint_limit()` | Cannot exceed rolling 24h mint cap without explicit limit update; explicitly custodial wrappers |
| **`WargaRegionalToken.vy`** | `custodian` (2-step handover) | `mint()` (bounded by hard `supply_cap`), `burn()`, `toggle_pause()`, metadata URI updates | Cannot exceed immutable/configured `supply_cap`; explicitly custodial regional fiat wrappers |
| **`WargaTokenRegistry.vy`** | `governance` (2-step handover) | `register_token()`, `update_token_metadata()`, `set_token_active()` | Metadata directory only; holds zero user funds |
| **`ValidatorRegistry.vy`** | `governance` | `register_validator()`, `slash_validator()` | Cannot re-register jailed validator IDs |

---

## 3. Concrete Attack Trees & Mitigations (`v2.2.0`)

| Attack Vector | Residual Risk (Pre-Audit) | Mitigation Enforced in `v2.2.0` |
| :--- | :---: | :--- |
| **Compromised Escrow Operator Key** | **Low–Medium** | Operator **cannot** call `release_escrow` or `refund_escrow`. Can only act on disputed orders after `24h` timelock; evidence hashes anchored on-chain; production operator migrated to Safe 3-of-5. |
| **Permanent Escrow Fund Lockup / Abandoned Dispute** | **Eliminated** | Undisputed expired orders reclaimed via `claim_expired_order()`; disputed orders ignored by operator for **14 days (`1,209,600s`)** reclaimed 100% permissionlessly by buyer via `claim_abandoned_dispute()`. Verified in 500-iteration fuzzing. |
| **Single Oracle Compromise / Flash Price Manipulation / Liveness Deadlock** | **Medium (Requires External Audit)** | Eliminated single-oracle SPOF & exact-match rounding deadlock: `WargaMultiCurrencyVault.vy` `v2.3` enforces **tolerance-bounded M-of-N Median Consensus** (`<= 2%` tightest cluster spread, ignoring outliers), **`<= 5%` max deviation circuit breaker**, freshness guard, and **dynamic utilization anti-drain fee** (`+0.80%` max surcharge on `>5%` reserve utilization). |
| **Single Relayer Compromise / Smurfing Drain / Guardian Censorship** | **Medium (Requires External Audit)** | Eliminated single-relayer SPOF, smurfing bypass & permanent guardian griefing: `WargaBridgeVault.vy` `v2.3` enforces **M-of-N Multi-Relayer quorum**, rolling **24h outflow cap**, **1h small-release anti-smurfing velocity cap** (auto-routing bursts to challenge window), **2-step guardian rotation**, and **48h governance timelocked unveto**. |
| **LP Lockup During Emergency Pause** | **Eliminated** | Both `WargaSwapV3Pool.vy` (`remove_liquidity`) and `WargaMultiCurrencyVault.vy` (`withdraw_liquidity`) keep LP withdrawals **unpausable (ALWAYS OPEN)** so LPs can never be trapped by governance pause. |
| **Compromised Custodial Token Key** | **High (Custodial Counterparty)** | Rolling 24-hour `daily_mint_limit` circuit breaker + supply caps + 2-step custodian handover + Safe 3-of-5 migration. **BNB Smart Chain (BSC) uses native canonical USDT/USDC.** |
| **AMM First-Depositor Inflation / Fee-on-Transfer / Reentrancy** | **Low** | `MINIMUM_LIQUIDITY = 1000` locked to `0x...dEaD`, `@nonreentrant` + `x * y >= k` invariant check, explicit runtime balance-delta rejection of fee-on-transfer tokens, transferable ERC-20 `WRG-LP`. |
| **Quantum ECDSA Recovery (Shor's Algorithm) & Mempool Front-Run** | **Low (Protected Vaults)** | `QuantumGuardVault.vy` enforces domain-separated two-phase SHA-256 commit-reveal (`>= 2`-block delay) on BOTH `reveal_and_execute()` and `rotate_anchor()` + atomic one-time anchor rotation (`5,000` fuzz iterations). Complemented by live NIST FIPS 204 `ML-DSA-65` backend attestations and Cloudflare FIPS 203 `X25519MLKEM768` TLS. |
| **Accidental Admin Handover / Post-Genesis WRG Inflation** | **Eliminated** | Mandatory 2-step `propose_*` → `accept_*` across privileged contracts; zero `mint()` functions in `WargaCoin.vy` bytecode. |

---

## 4. Oracle, Relayer & Safe 3-of-5 Operational Security (OpSec) Policy

On-chain M-of-N thresholds only provide genuine security when backed by strict off-chain key separation:

1. **Key Separation & Hardware Isolation:**
   - Each oracle signer in `WargaMultiCurrencyVault` and each relayer signer in `WargaBridgeVault` MUST run on isolated hosts/containers with distinct private keys (never sharing a single mnemonic or shared `.env` file in production).
   - The `guardian` key (`WargaBridgeVault.veto_release`) MUST be operationally independent from the relayer set so a compromised relayer quorum can still be vetoed during the optimistic challenge window.
2. **Production Safe 3-of-5 Multisig Checklist (Mandatory Before Large TVL / Full BSC Settlement):**
   - `governance_multisig` (`WargaCoin`, `WargaMultiCurrencyVault`, `WargaBridgeVault`, `WargaTokenRegistry`, `ValidatorRegistry`) → **Safe 3-of-5 hardware multisig**.
   - `operator` (`MerchantEscrow`) → **Safe 3-of-5** (with automated monitoring alerts whenever `DisputeOpened` fires so disputes are resolved well inside the 14-day failsafe window).
   - `custodian` (`IDRToken`, `JPYToken`, `WargaRegionalToken`) → **Safe 3-of-5** bound to daily reconciliation & Proof-of-Reserve verification.
3. **Offline Preimage Custody (`QuantumGuardVault`):**
   - Preimages MUST be generated air-gapped with `>= 256-bit` CSPRNG entropy, split via Shamir Secret Sharing (`3-of-5`), and never stored on internet-facing servers.
4. **Live Price Feed Fail-Closed Guard:**
   - Off-chain oracle feeds aggregate independent institutional sources (Open Exchange Rates + ECB Frankfurter median + Indodax/Binance spot) with a strict fail-closed `5%` deviation breaker — zero hardcoded fallback rates.

---

## 5. Measurable 3-Phase Progressive Decentralization Roadmap

We transparently acknowledge current Phase 1 early-stage centralization boundaries (consortium Dual-DC L1, custodial regional wrappers, single primary maintainer) and commit to measurable milestones:

### Phase 1 — Audit-Freeze, Live BSC `$WRG` & OJK Regulatory Sandbox Consultation (Current: `v2.3.0`)
- **Completed:** Codebase frozen at `v2.3.0` (`14` Vyper `0.4.3` contracts, `2,975+` SLOC, `0` warnings, `18/18` Titanoboa tests, `17,500+` fuzz iterations green in GitHub Actions CI), `@warganetwork/sdk@1.5.2` live on npm, and BEP-20 `$WRG` live on **BNB Smart Chain (Chain ID `56`, `0x2c5756e699C897a68A6390040c5FdD3Aa04bc76e`)**.
- **In Progress:** Operate limited pilot under Indonesian PSE Lingkup Privat (`PB UMKU 280826003794100010002`) & active **OJK GIKD Regulatory Sandbox** consultation with daily encrypted backups and live supply reconciliation.
- **Next Gate:** Migrate all privileged roles to production **Safe 3-of-5 hardware multisigs** and onboard additional independent repository maintainers & quorum signers.

### Phase 2 — Independent External Audit, Bug Bounty & Full BSC Multi-Chain Settlement
- **Strict Launch Gate:** Complete at least **one independent third-party security audit** prioritizing `WargaMultiCurrencyVault.vy`, `WargaBridgeVault.vy`, `MerchantEscrow.vy`, and core tokens.
- Launch public **Bug Bounty** (Immunefi / Hats Finance) alongside the external audit report publication.
- Deploy audited `MerchantEscrow.vy` and `MerchantKYCBadgeNFT.vy` on **BNB Smart Chain (BSC Mainnet)** using **native canonical USDT/USDC** (eliminating custodial USD counterparty risk) alongside PancakeSwap V3 liquidity.

### Phase 3 — Progressive Protocol Decentralization
- Expand oracle and relayer quorums to **independent external institutional/community node operators** (`3-of-5` / `5-of-7`).
- Transition dispute arbitration from single-multisig operator to a **timelocked multi-party MSME dispute council** backed by on-chain `submit_dispute_evidence` hashes.
- Introduce **48-hour on-chain `TimelockController`** ahead of all governance parameter changes and publish open-source read-only Sentry RPC node packages for independent RPC operators.
