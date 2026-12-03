# Security Self-Assessment & Technical Audit Evidence

[![Titanoboa & Vyper 0.4.3 Audit CI](https://github.com/Faang21/warga-contracts/actions/workflows/titanoboa-ci.yml/badge.svg)](https://github.com/Faang21/warga-contracts/actions/workflows/titanoboa-ci.yml)

**Entity:** PT UMKM RUMAHAN DIGITAL  
**Ecosystem Scope:** Warga Network L1 (`Chain ID 882026`) & UMKM Rumahan Platform  
**Assessment Date:** December 3, 2026  
**Regulatory Reference:** POJK No. 3 Tahun 2024 & SEOJK No. 5/SEOJK.07/2024 (OJK Regulatory Sandbox) | UU No. 27 Tahun 2022 (Personal Data Protection / UU PDP)  
**Assessment Type:** Internal Empirical Technical Audit & Continuous Automated Verification *(not a substitute for an independent third-party audit)*

> **Security Disclosure Note:** All server origin IPs, internal account identifiers, private paths, and credentials are intentionally omitted from this public document.

---

## 1. Executive Summary

| Audit Domain | Tooling / Standard | Verified Result | Status |
| :--- | :--- | :--- | :---: |
| **Smart Contract Compilation** | `vyper 0.4.3+commit.bff19ea2` | **9 / 9** contracts compile cleanly (`0` warnings, `0` errors, `1,002` SLOC) | **PASS** |
| **EVM Runtime Bytecode Audit** | Bytecode Disassembler (`PUSH`-aware) | `35,705` runtime bytes inspected — **`0 SELFDESTRUCT`**, **`0 DELEGATECALL`** | **PASS** |
| **Smart Contract Security & Fuzzing** | `titanoboa 0.2.8` + `pytest` (CI) | **8 / 8** test suites **PASS** (`55.34s`), incl. **10,000** `WrgVault` fuzz + **500** AMM fuzz | **PASS** |
| **Secret Scanning** | `gitleaks v8.18.4` | **`0` leaks** across contract suite & deployment/backup scripts | **PASS** |
| **Backend Static Analysis (SAST)** | `bandit` + JS AST / Pattern Audit | **`0` High Severity**, `0` `eval()`, `0` stack trace disclosures, `195` parameterized SQL queries | **PASS** |
| **JSON-RPC Security & Throughput** | Live RPC Probe + Concurrent Benchmark | `admin_*` & `debug_*` rejected (`-32601`); **2,000 / 2,000 OK** (`0` dropped, `798.9 TPS`) | **PASS** |
| **Supply Reconciliation** | Ledger Hard-Cap Check | Circulating WRG **`999,984,854.9995 <= 1,000,000,000`** Hard-Cap (`0` discrepancy) | **PASS** |
| **Host OS Hardening** | `lynis v3.0.7` (272 tests) | Hardening Index **`81 / 100`**, **`0 Warnings`** | **PASS** |
| **Transport & Edge Security** | Nginx + Cloudflare WAF + Headers | `TLSv1.2 / TLSv1.3` only, HSTS, `X-Frame-Options`, `nosniff`, Direct-IP HTTP `444` ghosting | **PASS** |
| **Encrypted Off-Site Backups** | Daily Automated S3 Backup | `AES-256-CBC` (`PBKDF2`) + `SHA-256` checksums, private ACL, zero private keys | **PASS** |

---

## 2. Smart Contract Verification (Reproducible via GitHub Actions)

All smart contract tests are open-source in [`tests/test_warga_boa_audit.py`](tests/test_warga_boa_audit.py) and executed automatically on every push in [`.github/workflows/titanoboa-ci.yml`](.github/workflows/titanoboa-ci.yml).

### 2.1 Compilation & Runtime Opcode Inspection (`Vyper 0.4.3`)

| Contract | Compiler Warnings | Runtime Bytecode (Bytes) | `SELFDESTRUCT` | `DELEGATECALL` |
| :--- | :---: | ---: | :---: | :---: |
| `WargaCoin.vy` | 0 | 3,238 | 0 | 0 |
| `WrgVault.vy` | 0 | 3,144 | 0 | 0 |
| `MerchantEscrow.vy` | 0 | 3,024 | 0 | 0 |
| `MerchantKYCBadgeNFT.vy` | 0 | 5,910 | 0 | 0 |
| `WargaSwapV3Pool.vy` | 0 | 6,815 | 0 | 0 |
| `ValidatorRegistry.vy` | 0 | 2,699 | 0 | 0 |
| `IDRToken.vy` | 0 | 3,625 | 0 | 0 |
| `USDTToken.vy` | 0 | 3,625 | 0 | 0 |
| `JPYToken.vy` | 0 | 3,625 | 0 | 0 |
| **Total (9 / 9 Contracts)** | **0** | **35,705** | **0** | **0** |

### 2.2 Titanoboa `0.2.8` Automated Security & Invariant Fuzzing (`8 / 8 PASS`)

1. **`test_all_9_contracts_compile_clean_and_zero_dangerous_opcodes`**: Verifies clean compilation and zero dangerous EVM opcodes across all 9 contracts.
2. **`test_wargacoin_fixed_genesis_supply_and_zero_mint`**: Confirms exact `1,000,000,000 WRG` genesis supply (`400M` PoC, `200M` Treasury), verifies `mint()` does not exist on the contract, validates deflationary `burn()`, and enforces governance-only `toggle_pause()`.
3. **`test_stablecoins_idr_usdt_jpy_access_control`**: Enforces owner-only `mint()` and `toggle_pause()` across `IDRToken.vy`, `USDTToken.vy`, and `JPYToken.vy`.
4. **`test_merchant_kyc_badge_nft_erc5192_soulbound`**: Verifies ERC-5192 `supportsInterface(0xb45a3c0e) == True`, `locked(tokenId) == True`, permanent reverts on `transferFrom()` and `approve()`, and minter-only minting.
5. **`test_merchant_escrow_anti_self_and_anti_replay`**: Rejects self-escrow (`buyer == merchant`), blocks unauthorized release, confirms clean operator settlement, and rejects double-release replays.
6. **`test_validator_registry_governance_only`**: Enforces governance-only `register_validator()` and `slash_validator()`.
7. **`test_wargaswap_v3_pool_constant_product_invariant_fuzz_500`**: Executes **500 randomized swaps** verifying $x_{\text{new}} \cdot y_{\text{new}} \ge x_{\text{old}} \cdot y_{\text{old}}$ on every trade and strict `min_amount_out` slippage revert protection.
8. **`test_wrg_vault_10000_iteration_property_based_invariant_fuzz`**: Executes **10,000 randomized adversarial iterations** against `WrgVault.vy`:
   - Duplicate signers rejected at deployment.
   - `4,923` unauthorized non-signer drain attempts blocked.
   - `1,695` sub-quorum execution attempts blocked.
   - `1,685` double-execution replay attempts blocked.
   - `1,697` state-mutation / invalid-proposal attempts blocked.
   - Exact balance conservation invariant verified (`vault_balance + disbursed == initial_balance`).

> **Tooling Transparency Note (`Slither`):** `slither 0.11.6` is installed on the audit host, but its underlying `crytic-compile` Vyper parser currently raises `AttributeError` on Vyper `0.4.3`'s updated JSON `sourceMap` structure. Contract verification therefore relies on the Vyper `0.4.3` compiler, `PUSH`-aware bytecode opcode auditing, and the full Titanoboa `0.2.8` invariant fuzzing suite.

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

- **Host Hardening (`Lynis v3.0.7`)**: **Hardening Index `81 / 100`**, **`0 Warnings`**, `272` tests performed on Ubuntu 22.04 LTS with up-to-date security patches (`openssl`, `libssl3`, `libnghttp2`, `rsyslog`).
- **Kernel & Memory Protections**: `net.ipv4.tcp_syncookies = 1`, `fs.suid_dumpable = 0`, `kernel.kptr_restrict = 2`, `fs.protected_hardlinks = 1`, `vm.swappiness = 10`, `/dev/shm` mounted `noexec,nosuid,nodev`.
- **Network & Edge Controls**:
  - `TLSv1.2` & `TLSv1.3` only (`TLSv1.0` & `TLSv1.1` disabled).
  - `Strict-Transport-Security: max-age=31536000; includeSubDomains; preload`, `X-Frame-Options: SAMEORIGIN`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin`.
  - Server version banners hidden (`server_tokens off`, `X-Powered-By` stripped).
  - Direct-to-origin HTTP/HTTPS probes dropped with **Nginx HTTP `444`** behind Cloudflare WAF + per-IP rate limiting (`limit_req`).
  - Application backend and PostgreSQL bound strictly to loopback (`127.0.0.1`), protected by `UFW`, `Fail2ban` (`sshd` jail active), and `auditd`.
- **Encrypted Off-Site Backups**: Automated daily database dumps encrypted via `AES-256-CBC` (`PBKDF2`) with `SHA-256` integrity checksums uploaded to private S3 storage, excluding all private keys and `.env` secrets.

---

## 5. Post-Quantum Cryptography & Third-Party Audit Transparency

- **Transport Layer (Edge HTTPS):** Cloudflare TLS 1.3 with **NIST FIPS 203 Hybrid `X25519MLKEM768`** key exchange protects traffic against *Harvest Now, Decrypt Later*.
- **Backend Digital Signatures (LIVE NIST FIPS 204 `ML-DSA-65`):** Production backend (`warga-pqc.js`) signs live attestations using **NIST FIPS 204 `ML-DSA-65` (CRYSTALS-Dilithium3)** via audited `@noble/post-quantum` (`1,952`-byte public key, `3,309`-byte lattice signature). Publicly verifiable live via `/api/pqc/pubkey`, `/api/pqc/attestation`, and `/api/pqc/verify`.
- **On-Chain Shor-Resistant Reserve Vault (`QuantumGuardVault.vy`):** Standard EVM wallets use `secp256k1` (`msg.sender`) for Ethereum/Arbitrum compatibility; to protect treasury reserves against Shor-based ECDSA recovery today, [`QuantumGuardVault.vy`](QuantumGuardVault.vy) enforces a **Two-Phase SHA-256 Commit-Reveal** (`>= 2`-block delay) with **atomic one-time anchor rotation** (`5,000/5,000` compromised-ECDSA quantum attacker fuzz iterations blocked in Titanoboa CI).
- **Independent Audit Roadmap:** This document reflects internal empirical verification and continuous CI testing. An independent third-party smart contract audit is planned prior to **Arbitrum One** mainnet deployment.

---

## 6. Remediation Log (December 3, 2026 Re-Audit)

All findings discovered during our internal re-audit were remediated and re-verified on live production:

| Finding | Severity | Remediation Applied & Verified |
| :--- | :---: | :--- |
| Hardcoded S3 & backup passphrase in backup script | Critical | Migrated secrets to `chmod 600` `.env`, switched OpenSSL to `-pass env:`, restricted script to `chmod 700`, verified **`gitleaks` = `0` leaks** |
| Backend Node.js bound to `0.0.0.0` | High | Re-bound strictly to `127.0.0.1` behind Nginx reverse proxy (zero-downtime reload) |
| Legacy `TLSv1`/`TLSv1.1` enabled & server banners exposed | High | Restricted Nginx globally to `TLSv1.2 TLSv1.3`, enabled `server_tokens off`, stripped `X-Powered-By` |
| Missing HSTS on primary root location & RPC rate-limit on Web3 vhost | High | Restored HSTS header on root, added `limit_req` zones for `/rpc` & `/api/`, blocked `/scripts/` and `/dex-api.js` (`HTTP 404`) |
| Missing raw file Magic Bytes verification on uploads | High | Implemented `isValidMagicBytes()` validator rejecting ELF/PE/PHP/script polyglots |
| Pending OS security updates (`Lynis PKGS-7392`) | Medium | Applied Ubuntu security patches; **Lynis** improved from `75/100 (1 warning)` to **`81/100 (0 warnings)`** |
| `/dev/shm` missing `noexec` & `vm.swappiness=60` | Medium | Remounted & persisted `/dev/shm` with `noexec,nosuid,nodev` and hardened `vm.swappiness=10` |
| Unlimited PostgreSQL `statement_timeout` (`0`) | Medium | Enforced `statement_timeout = 10s` on application role and database |
| Missing persisted automated Titanoboa fuzz test suite | High | Added [`tests/test_warga_boa_audit.py`](tests/test_warga_boa_audit.py) + GitHub Actions CI (`8/8 PASS`, `10,000` vault fuzz iterations) |
