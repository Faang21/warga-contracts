# Formal Threat Model & Decentralization Roadmap

**Repository:** `Faang21/warga-contracts` (`v2.0.0-rc2`)  
**Entity:** PT UMKM RUMAHAN DIGITAL  
**Compiler:** Vyper `0.4.3+commit.bff19ea2` (Zero external dependencies)

---

## 1. Privilege Boundary & Actor Matrix

| Contract | Privileged Role | Exact Allowed Actions | Strictly Forbidden Actions (Enforced in Bytecode) |
| :--- | :--- | :--- | :--- |
| **`WargaCoin.vy`** | `governance_multisig` (2-step handover) | `toggle_pause()`, `propose_governance_multisig()` | **CANNOT mint** (zero `mint()` function anywhere), cannot freeze individual accounts, cannot confiscate balances |
| **`MerchantEscrow.vy`** | `operator` (2-step handover; multisig in prod) | `resolve_dispute()` **ONLY** when `is_disputed == True` **AND** `>= 24h` timelock elapsed; `recover_stray_token()` (non-settlement only) | **CANNOT call `release_escrow()`**, **CANNOT call `refund_escrow()`**, **CANNOT touch normal undisputed orders**, **CANNOT bypass 24h dispute timelock**, **CANNOT withdraw `settlement_token`** |
| **`WargaSwapV3Pool.vy`** | `owner` (2-step handover) | `toggle_pause()` (halts `swap` & `add_liquidity`), `recover_stray_token()` (non-reserve only) | **CANNOT block `remove_liquidity()`** (LP exit ALWAYS open), **CANNOT withdraw `token0` or `token1`**, **CANNOT alter LP balances** (standard ERC-20 `WRG-LP`); **rejects fee-on-transfer tokens at runtime** |
| **`WrgVault.vy`** | `signers[]` (M-of-N threshold) | `propose_transfer()`, `confirm_proposal()`, `execute_proposal()` | Single signer cannot move funds; duplicate signers rejected at deployment |
| **`QuantumGuardVault.vy`** | `owner` (2-step handover) + off-chain SHA-256 preimage holder | `toggle_pause()`, `commit_withdrawal()` + `reveal_and_execute()` / `rotate_anchor()` (both enforce `>= 2`-block commit-reveal delay) | **Compromised ECDSA `owner` CANNOT drain funds or front-run anchor rotation** without SHA-256 preimage + prior Phase-1 commit; preimage is strictly one-time (atomic anchor rotation) |
| **`MerchantKYCBadgeNFT.vy`** | `owner` (2-step handover), `minter` | `mintBadge()` (SHA-256 hash only, zero PII), `revokeBadge()` (emits `Unlocked` + `Transfer` + `Revoked`) | Transfers & approvals permanently revert (ERC-5192 Soulbound) |
| **`IDR/USDT/JPYToken.vy`** | `owner` (custodian multisig, 2-step handover) | `mint()` (capped by rolling 24h `daily_mint_limit`), `burn()`, `toggle_pause()`, `set_daily_mint_limit()` | Cannot exceed rolling 24h mint cap without explicit limit update; explicitly custodial wrappers (native USDC/USDT used on Arbitrum One) |
| **`ValidatorRegistry.vy`** | `governance` | `register_validator()`, `slash_validator()` | Cannot re-register jailed validator IDs |

---

## 2. Concrete Attack Trees & Mitigations

| Attack Vector | Residual Risk | Mitigation Enforced |
| :--- | :---: | :--- |
| **Compromised Escrow Operator Key** | **Low** | Operator **cannot** call `release_escrow` or `refund_escrow`. Can only act via `resolve_dispute` after buyer/merchant opens dispute on-chain **and** 24-hour timelock elapses. Normal orders remain 100% untouchable. |
| **Permanent Escrow Fund Lockup (Silent Operator/Merchant)** | **Eliminated** | Every order carries `expires_at` (`1h`–`90d`, default `7d`). Buyer reclaims funds permissionlessly via `claim_expired_order()` after expiry if undisputed. |
| **Compromised Custodial Token Key** | **Medium (Custodial)** | Rolling 24-hour `daily_mint_limit` circuit breaker + full pause + 2-step handover. On **Arbitrum One**, native canonical USDC/USDT replaces custodial wrappers. |
| **AMM First-Depositor Inflation / Fee-on-Transfer / Reentrancy / LP Trap** | **Low** | `MINIMUM_LIQUIDITY = 1000` burned to `0x...dEaD`, `@nonreentrant` + strict `x * y >= k` post-swap check, explicit runtime balance-delta guard rejecting fee-on-transfer tokens, standard ERC-20 `WRG-LP` token, and `remove_liquidity()` remains **unpausable**. |
| **Quantum ECDSA Key Recovery (Shor's Algorithm) & Mempool Front-Run** | **Low (Protected Vaults)** | Treasury reserves guarded by `QuantumGuardVault.vy` (domain-separated two-phase SHA-256 commit-reveal + `>= 2`-block delay enforced on BOTH `reveal_and_execute()` AND `rotate_anchor()` + atomic one-time anchor rotation). Off-chain preimages MUST be generated with >=256-bit entropy in air-gapped/Shamir custody. Backend attestations signed with live **NIST FIPS 204 `ML-DSA-65`**; edge HTTPS protected by Cloudflare **FIPS 203 `X25519MLKEM768`**. *(Note: Other EVM contracts use standard secp256k1 ECDSA until native EVM PQC precompiles are standardized.)* |
| **Accidental Admin Handover to Typo Address** | **Eliminated** | Mandatory 2-step `propose_*` → `accept_*` across `WargaCoin`, `MerchantEscrow`, `WargaSwapV3Pool`, `QuantumGuardVault`, `MerchantKYCBadgeNFT`, and `IDR/USDT/JPYToken`. |
| **Post-Genesis WRG Inflation** | **Eliminated** | Zero `mint()` functions in `WargaCoin.vy` bytecode; verified automatically in Titanoboa CI. |

---

## 3. Measurable 3-Phase Decentralization Roadmap

We explicitly acknowledge current Phase 1 centralization boundaries (consortium Dual-DC L1, custodial Rupiah wrapper, internal operator) and commit to measurable milestones:

### Phase 1 — Regulatory Sandbox & Hardened Consortium (Current: `v2.0.0-rc1`)
- Freeze contract codebase at `v2.0.0-rc1` with 100% public GitHub Actions CI (`15,500` Titanoboa fuzz iterations + `0` Vyper warnings).
- Migrate all privileged roles (`operator`, `governance_multisig`, `custodian`) to a **3-of-5 hardware-backed Safe Multi-Sig** (`WrgVault` / Gnosis Safe).
- Operate under **OJK Regulatory Sandbox (POJK No. 3 Tahun 2024)** oversight with public Proof-of-Reserve & daily encrypted backups.

### Phase 2 — External Audit & Arbitrum One Mainnet Expansion
- Complete at least **one independent third-party security audit** (Arbitrum Security Program / Spearbit / Trail of Bits / OpenZeppelin) prior to Arbitrum One deployment.
- Launch public **Bug Bounty** (Immunefi / Hats Finance).
- Deploy `MerchantEscrow.vy` and `MerchantKYCBadgeNFT.vy` on **Arbitrum One** using **native canonical USDC/USDT** (eliminating custodial USD stablecoin trust) and integrate directly with battle-tested **Uniswap / Camelot** liquidity instead of custom AMMs.

### Phase 3 — Progressive Protocol Decentralization
- Replace single-multisig dispute arbitration with a **timelocked decentralized arbitrator / multi-party MSME dispute council** (with on-chain evidence hashes).
- Introduce **on-chain TimelockController (48h delay)** ahead of all governance parameter changes and publish open-source read-only Sentry RPC node packages for independent third-party RPC operators.
