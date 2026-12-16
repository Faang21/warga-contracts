# Security Self-Assessment & Technical Audit Evidence (`v2.3.0`)

[![Titanoboa & Vyper 0.4.3 Audit CI](https://github.com/Faang21/warga-contracts/actions/workflows/titanoboa-ci.yml/badge.svg)](https://github.com/Faang21/warga-contracts/actions/workflows/titanoboa-ci.yml)

**Entity:** PT UMKM RUMAHAN DIGITAL  
**Ecosystem Scope:** Warga Network L1 (`Chain ID 882026`), `warga-contracts` (`v2.3.0`), `warga-sdk` (`v1.5.2`) & UMKM Rumahan Platform  
**Assessment Date:** December 3, 2026 *(Updated December 9, 2026 for `v2.3.0` External Review Hardening)*  
**Regulatory Reference:** PSE Lingkup Privat Komdigi (`PB UMKU 280826003794100010002`) | POJK No. 3 Tahun 2024 & SEOJK No. 5/SEOJK.07/2024 | UU No. 27 Tahun 2022 (Personal Data Protection / UU PDP)  
**Assessment Type:** Internal Empirical Technical Audit & Continuous Automated Verification *(explicitly NOT a substitute for an independent third-party audit)*

> **Security Disclosure Note:** All server origin IPs, internal account identifiers, private paths, and credentials are intentionally omitted from this public document.

---

## 1. Executive Summary (`v2.2.0` Baseline + `v2.3.0` Hardening)

| Audit Domain | Tooling / Standard | Verified Result | Status |
| :--- | :--- | :--- | :---: |
| **Smart Contract Compilation** | `vyper 0.4.3+commit.bff19ea2` | **14 / 14** contracts compile cleanly (`0` warnings, `0` errors, **`2,975` SLOC**) | **PASS** |
| **EVM Runtime Bytecode Audit** | Executable Assembly Disassembler (`vyper -f asm`) | **`94,328`** runtime bytes inspected — **`0 SELFDESTRUCT`**, **`0 DELEGATECALL`** | **PASS** |
| **Smart Contract Security & Fuzzing** | `titanoboa 0.2.8` + `pytest` (GitHub Actions CI) | **`16 / 16`** test suites **PASS** (`321.66s`), **`17,500`** property-based invariant fuzz iterations | **PASS** |
| **Secret Scanning** | `gitleaks v8.18.4` | **`0` leaks** across contract suite & deployment/backup scripts | **PASS** |
| **Backend Static Analysis (SAST)** | `bandit` + JS AST / Pattern Audit | **`0` High Severity**, `0` `eval()`, `0` stack trace disclosures, `195` parameterized SQL queries | **PASS** |
| **JSON-RPC Security & Throughput** | Live RPC Probe + Concurrent Benchmark | `admin_*` & `debug_*` rejected (`-32601`); **2,000 / 2,000 OK** (`0` dropped, `798.9 TPS`) | **PASS** |
| **Supply Reconciliation** | Ledger Hard-Cap Check | Circulating WRG **`999,984,854.9995 <= 1,000,000,000`** Hard-Cap (`0` discrepancy) | **PASS** |
| **Host OS Hardening** | `lynis v3.0.7` (272 tests) | Hardening Index **`81 / 100`**, **`0 Warnings`** | **PASS** |
| **Transport & Edge Security** | Nginx + Cloudflare WAF + Headers | `TLSv1.2 / TLSv1.3` only, HSTS, `X-Frame-Options`, `nosniff`, Direct-IP HTTP `444` ghosting | **PASS** |
| **Encrypted Off-Site Backups** | Daily Automated S3 Backup | `AES-256-CBC` (`PBKDF2`) + `SHA-256` checksums, private ACL, zero private keys | **PASS** |
| **Independent Third-Party Audit** | Independent External Security Firm | **Pending** — Strictly required prior to full BSC multi-chain settlement deployment | **PENDING** |

---

## 2. Smart Contract Verification (`v2.2.0` — Reproducible via GitHub Actions)

All smart contract tests are open-source in [`tests/test_warga_boa_audit.py`](tests/test_warga_boa_audit.py) and executed automatically on every push in [`.github/workflows/titanoboa-ci.yml`](.github/workflows/titanoboa-ci.yml).

### 2.1 Compilation & Runtime Opcode Inspection (`Vyper 0.4.3` — `14 / 14 Contracts`)

| Contract | Custody Model | Compiler Warnings | Runtime Bytecode (Bytes) | `SELFDESTRUCT` | `DELEGATECALL` |
| :--- | :---: | :---: | ---: | :---: | :---: |
| `WargaCoin.vy` | Non-Custodial | 0 | 3,690 | 0 | 0 |
| `WrgVault.vy` | Non-Custodial | 0 | 3,144 | 0 | 0 |
| `MerchantEscrow.vy` *(v2.2)* | Non-Custodial | 0 | 11,294 | 0 | 0 |
| `MerchantKYCBadgeNFT.vy` | Permissioned SBT | 0 | 6,493 | 0 | 0 |
| `WargaSwapV3Pool.vy` | Non-Custodial | 0 | 11,414 | 0 | 0 |
| `ValidatorRegistry.vy` | Governance | 0 | 2,699 | 0 | 0 |
| `QuantumGuardVault.vy` | Non-Custodial | 0 | 5,777 | 0 | 0 |
| `WargaMultiCurrencyVault.vy` *(v2.2)* | Non-Custodial | 0 | 13,346 | 0 | 0 |
| `WargaBridgeVault.vy` *(v2.2)* | Non-Custodial | 0 | 11,123 | 0 | 0 |
| `WargaTokenRegistry.vy` | Directory | 0 | 4,437 | 0 | 0 |
| `IDRToken.vy` | Custodial | 0 | 4,956 | 0 | 0 |
| `USDTToken.vy` | Custodial | 0 | 4,956 | 0 | 0 |
| `JPYToken.vy` | Custodial | 0 | 4,956 | 0 | 0 |
| `WargaRegionalToken.vy` | Custodial | 0 | 6,043 | 0 | 0 |
| **Total (`14 / 14 Contracts`, `2,975` SLOC)** | — | **0** | **94,328** | **0** | **0** |

### 2.2 Titanoboa `0.2.8` Automated Security & Invariant Fuzzing (`16 / 16 PASS` — `17,500` Fuzz Iterations)

1. **`test_all_14_contracts_compile_clean_and_zero_dangerous_opcodes`**: Compiles all `14/14` `.vy` contracts with `0` warnings and disassembles executable assembly verifying `0 SELFDESTRUCT` and `0 DELEGATECALL`.
2. **`test_wargacoin_v2_fixed_supply_full_pause_and_2step_governance`**: Confirms fixed `1,000,000,000 WRG` genesis supply, absence of `mint()`, deflationary `burn()`, full pause (`transfer`/`approve`/`burn`), and 2-step governance handover.
3. **`test_custodial_tokens_v2_daily_mint_cap_pause_and_2step_owner`**: Enforces owner-only `mint()`, rolling 24-hour `daily_mint_limit` circuit breaker, pause, and 2-step custodian handover across `IDRToken.vy`, `USDTToken.vy`, and `JPYToken.vy`.
4. **`test_merchant_kyc_badge_nft_v2_erc5192_soulbound_and_2step_owner`**: Verifies ERC-5192 `supportsInterface(0xb45a3c0e) == True`, `locked(tokenId) == True`, permanent transfer/approval reverts, `Unlocked` + `Revoked` on revoke, and 2-step owner.
5. **`test_merchant_escrow_v2_timeout_dispute_2step_and_stray_recovery`**: Verifies anti-self-escrow, zero-trust operator blocking normal orders, permissionless expiry reclaim, 24h dispute timelock, stray-token guard, and 2-step operator handover.
6. **`test_validator_registry_governance_only`**: Enforces governance-only `register_validator()` and `slash_validator()`.
7. **`test_wargaswap_v3_pool_v2_emergency_pause_lp_always_exit_and_500_fuzz`**: Executes **500 randomized swaps** verifying $x_{\text{new}} \cdot y_{\text{new}} \ge x_{\text{old}} \cdot y_{\text{old}}$, ERC-20 `WRG-LP` transferability, ALWAYS-OPEN `remove_liquidity()` when paused, tiny-reserve rejection, and runtime fee-on-transfer token rejection.
8. **`test_wrg_vault_10000_iteration_property_based_invariant_fuzz`**: Executes **10,000 randomized adversarial iterations** against `WrgVault.vy` (`4,923` unauthorized blocked, `1,695` sub-quorum blocked, `1,685` replay blocked, `1,697` invalid mutation blocked, exact balance conservation verified).
9. **`test_quantum_guard_vault_shor_resistant_commit_reveal_and_5k_fuzz`**: Executes **5,000 compromised-ECDSA quantum attacker iterations** + mempool front-run `rotate_anchor()` attack rejection + 2-step owner & pause guard.
10. **`test_warga_regional_token_and_registry_v21`**: Verifies `WargaRegionalToken.vy` (`token_uri()` EIP-7572, `supply_cap`) and `WargaTokenRegistry.vy` (2-step governance, on-chain symbol lookup).
11. **`test_warga_multi_currency_vault_slippage_oracle_and_quantum_v21`**: Verifies `WargaMultiCurrencyVault.vy` v2.2 M-of-N oracle quorum, `5%` deviation breaker, slippage guard, staleness revert, ALWAYS-OPEN `withdraw_liquidity()` while paused, and `renounce_governance()`.
12. **`test_warga_bridge_vault_autonomous_1to1_and_anti_replay_v21`**: Verifies `WargaBridgeVault.vy` v2.2 M-of-N multi-relayer quorum, permanent anti-replay, Optimistic Challenge Window on large releases, and Guardian `veto_release()`.
13. **`test_merchant_escrow_v22_abandoned_dispute_failsafe_evidence_and_split`**: Verifies `MerchantEscrow.vy` v2.2 on-chain evidence hash anchoring (`submit_dispute_evidence`), partial split resolution (`resolve_dispute_split`), and 14-day abandoned-dispute permissionless reclaim (`claim_abandoned_dispute`).
14. **`test_warga_multi_currency_vault_v22_1000_iteration_invariant_fuzz`**: Executes **1,000 randomized iterations** (`539` swaps, `102` M-of-N oracle consensus updates, `109` unauthorized/deviation attacks blocked, `250` LP deposits & paused-state withdrawals) verifying strict per-token solvency & LP share conservation on every iteration.
15. **`test_warga_bridge_vault_v22_500_iteration_invariant_fuzz`**: Executes **500 randomized iterations** (`217` small M-of-N releases, `88` large optimistic-challenge releases, `44` Guardian vetoes halting fraudulent releases, `151` unauthorized attacks blocked) verifying exact locked-vs-released conservation and `0` attacker balance.
16. **`test_merchant_escrow_v22_500_iteration_split_and_failsafe_fuzz`**: Executes **500 randomized iterations** (`224` randomized partial splits, `179` 14-day abandoned-dispute failsafe reclaims, `97` direct buyer releases) verifying exact payout conservation and `0` residual token lockup on every settled order.

> **Tooling Transparency Note (`Slither`):** `slither 0.11.6`'s `crytic-compile` Vyper parser currently raises `AttributeError` on Vyper `0.4.3`'s updated JSON `sourceMap` structure. Automated contract verification therefore relies on the Vyper `0.4.3` compiler, assembly opcode inspection, and the Titanoboa `0.2.8` invariant fuzzing suite.
>
> **v2.3.0 Security Hardening Addendum:** Two additional test suites (`test_warga_multi_currency_vault_v23_median_oracle_and_utilization_surcharge` and `test_warga_bridge_vault_v23_anti_smurfing_velocity_and_timelocked_unveto`) have been added in `tests/test_warga_boa_audit.py` to cover tolerance-bounded M-of-N median oracle consensus, dynamic utilization anti-drain surcharges, 1h anti-smurfing bridge velocity caps, 2-step guardian rotation, and 48h timelocked governance unveto (verified in GitHub Actions `titanoboa-ci.yml` on push).

---

## 3. Application, API, RPC & Ledger Hardening

- **JSON-RPC Security Isolation**: Administrative & debug methods (`admin_nodeInfo`, `debug_traceTransaction`) are explicitly disabled and return JSON-RPC error `-32601`. Malformed JSON payloads return `HTTP 400` without process crashes.
- **Concurrent RPC Benchmark**: `2,000 / 2,000` concurrent requests across `50` workers completed with **`0` dropped requests**, **`798.9 TPS`**, `p50 = 57.4 ms`, `p95 = 93.4 ms`, `p99 = 102.8 ms`.
- **SQL Injection & Concurrency Protection**: All production SQL queries use parameterized placeholders (`$1`, `$2`, ...) with strict hardcoded allowlist column mapping; balance mutations use `SELECT ... FOR UPDATE` row-level locking and database `statement_timeout = 10s`.
- **File Upload Malware / Polyglot Defense**: Upload pipeline validates raw file **Magic Bytes** (allowing JPEG, PNG, GIF, WebP, PDF) and rejects executable/script payloads (ELF `7F454C46`, PE/EXE `4D5A`, `<?php`, `<script`, `#!`).
- **Sensitive Path Shielding**: Verified `HTTP 404` across both production domains (`umkmrumahan.com` & `warganetwork.org`) for `/.env`, `/database.json`, `/server.js`, `/dex-api.js`, `/package.json`, `/contracts/*`, and `/scripts/*`.
- **WRG Supply Hard-Cap Reconciliation**: Live ledger balance sum across all wallets is `999,984,854.9995 WRG` (`<= 1,000,000,000 WRG` hard-cap, zero unauthorized inflation).

---

## 4. Infrastructure, OS & Backup Security Baseline

- **Host Hardening (`Lynis v3.0.7`)**: **Hardening Index `81 / 100`**, **`0 Warnings`**, `272` tests performed on Ubuntu 22.04 LTS with up-to-date security patches.
- **Kernel & Memory Protections**: `net.ipv4.tcp_syncookies = 1`, `fs.suid_dumpable = 0`, `kernel.kptr_restrict = 2`, `fs.protected_hardlinks = 1`, `vm.swappiness = 10`, `/dev/shm` mounted `noexec,nosuid,nodev`.
- **Network & Edge Controls**: `TLSv1.2` & `TLSv1.3` only, HSTS (`max-age=31536000; includeSubDomains; preload`), `X-Frame-Options: SAMEORIGIN`, `X-Content-Type-Options: nosniff`, Direct-to-origin dropped with Nginx HTTP `444` behind Cloudflare WAF + `limit_req`, loopback-only Node/PostgreSQL, `UFW`, `Fail2ban`, `auditd`.
- **Encrypted Off-Site Backups & Dual-DC DR**: Daily `AES-256-CBC` (`PBKDF2`) + `SHA-256` encrypted S3 backups (zero private keys) plus warm standby DR node (`warganode-02`) with verified live bytecode parity.

---

## 5. Post-Quantum Cryptography & Third-Party Audit Transparency

- **Transport Layer (Edge HTTPS):** Cloudflare TLS 1.3 with **NIST FIPS 203 Hybrid `X25519MLKEM768`** key exchange.
- **Backend Digital Signatures (LIVE NIST FIPS 204 `ML-DSA-65`):** Production backend signs live attestations via audited `@noble/post-quantum` (`1,952`-byte public key, `3,309`-byte lattice signature), publicly verifiable via `/api/pqc/pubkey`, `/api/pqc/attestation`, and `/api/pqc/verify`.
- **On-Chain Shor-Resistant Reserve Vault (`QuantumGuardVault.vy`):** Two-Phase SHA-256 Commit-Reveal (`>= 2`-block delay) enforced on both `reveal_and_execute()` and `rotate_anchor()` (`5,000/5,000` compromised-ECDSA fuzz attacks blocked).
- **Independent Audit Roadmap:** This document reflects internal empirical verification and continuous CI testing. An independent third-party smart contract audit + public Bug Bounty (alongside active **OJK GIKD Regulatory Sandbox** consultation) is mandatory prior to full multi-chain escrow & vault deployment on **BNB Smart Chain (BSC)**.

---

## 6. Remediation Log — Phase A (December 3, 2026 Infrastructure & Core Re-Audit)

| Finding | Severity | Remediation Applied & Verified |
| :--- | :---: | :--- |
| Hardcoded S3 & backup passphrase in backup script | Critical | Migrated secrets to `chmod 600` `.env`, switched OpenSSL to `-pass env:`, restricted script to `chmod 700`, verified **`gitleaks` = `0` leaks** |
| Backend Node.js bound to `0.0.0.0` | High | Re-bound strictly to `127.0.0.1` behind Nginx reverse proxy |
| Legacy `TLSv1`/`TLSv1.1` enabled & server banners exposed | High | Restricted Nginx globally to `TLSv1.2 TLSv1.3`, `server_tokens off`, stripped `X-Powered-By` |
| Missing HSTS on root & RPC rate-limit on Web3 vhost | High | Restored HSTS, added `limit_req` zones for `/rpc` & `/api/`, blocked sensitive paths (`HTTP 404`) |
| Missing raw file Magic Bytes verification on uploads | High | Implemented `isValidMagicBytes()` validator rejecting ELF/PE/PHP/script polyglots |
| Pending OS updates, `/dev/shm` flags & unlimited PG `statement_timeout` | Medium | Patched OS (`Lynis 81/100`, `0 warnings`), remounted `/dev/shm` `noexec,nosuid,nodev`, set `statement_timeout = 10s` |

---

## 7. Remediation Log — Phase B (December 4, 2026 External Review Hardening — `v2.2.0`)

| External Review Finding | Priority | Remediation Applied & Verified in `v2.2.0` |
| :--- | :---: | :--- |
| Single relayer SPOF on `WargaBridgeVault.vy` | High | Upgraded to **true on-chain M-of-N Multi-Relayer Quorum** (`attest_release`) + **Optimistic Challenge Window** + independent **Guardian Veto** (`veto_release`), verified in **500-iteration fuzzing** |
| Single oracle SPOF & missing LP exit on `WargaMultiCurrencyVault.vy` | High | Upgraded to **true on-chain M-of-N Multi-Oracle Consensus Quorum** (`submit_oracle_price`) + **ERC-4626-style LP shares** + **ALWAYS-OPEN `withdraw_liquidity()`** (never blocked by pause), verified in **1,000-iteration fuzzing** |
| Potential hung dispute / all-or-nothing payout on `MerchantEscrow.vy` | High | Added **14-day permissionless abandoned-dispute failsafe** (`claim_abandoned_dispute`), **on-chain evidence hash anchoring** (`submit_dispute_evidence`), and **partial split resolution** (`resolve_dispute_split`), verified in **500-iteration fuzzing** |
| Documentation version drift (`8/8`, `9/9`, `10/10`, `v2.0/v2.1` references) & missing custodial/OpSec clarity | Medium | Synchronized `README.md`, `SECURITY.md`, `SECURITY_AUDIT.md`, and `THREAT_MODEL.md` to `v2.2.0` (`14/14` contracts, `2,975` SLOC, `16/16` tests, `17,500` fuzz iterations) with explicit Custodial vs. Non-Custodial boundary, Oracle/Relayer/Safe 3-of-5 OpSec Policy, and 3-phase decentralization roadmap |
