# Security Policy & Responsible Disclosure

**Entity:** PT UMKM RUMAHAN DIGITAL — Warga Network Layer-1 (`Chain ID 882026`)  
**Audit-Freeze Target:** `v2.2.0` (`14` Vyper `0.4.3` contracts, `2,975` SLOC)

---

## 1. Supported Repositories & Exact Audit Scope

| Repository | Scope | Current Version | Audit Status |
| :--- | :--- | :---: | :--- |
| `Faang21/warga-contracts` | **14 Vyper `0.4.3` smart contracts** (`MerchantEscrow.vy`, `WargaCoin.vy`, `WrgVault.vy`, `QuantumGuardVault.vy`, `MerchantKYCBadgeNFT.vy`, `WargaSwapV3Pool.vy`, `ValidatorRegistry.vy`, `WargaMultiCurrencyVault.vy`, `WargaBridgeVault.vy`, `WargaRegionalToken.vy`, `WargaTokenRegistry.vy`, `IDRToken.vy`, `USDTToken.vy`, `JPYToken.vy`) | **`v2.2.0`** *(Audit-Freeze)* | Pre-External Audit (`16/16` Titanoboa CI, `17,500` fuzz iterations) |
| `Faang21/warga-sdk` | `@warganetwork/sdk` zero-dependency browser-native ESM + CJS client & 14 verified ABIs | **`v1.5.1`** | Active (`17/17` unit tests PASS) |

---

## 2. Reporting a Vulnerability (Responsible Disclosure)

If you discover a security vulnerability, invariant violation, or cryptographic/logic bug:

1. **Do NOT open a public GitHub issue** for unpatched high or critical vulnerabilities.
2. Report privately via **GitHub Private Vulnerability Reporting** (*Security* tab → *Report a vulnerability*) or contact **security@warganetwork.org** / **aang@umkmrumahan.com**.
3. Please include:
   - Affected contract/file and exact line numbers,
   - Minimal Proof of Concept (Titanoboa/`pytest` or Node.js script),
   - Impact assessment and suggested remediation.

We acknowledge private reports within **24 hours** and provide an initial triage assessment within **72 hours**.

---

## 3. Core Hardening Guarantees (`v2.2.0`) & Operational Security

- **Trust-Minimized Escrow (`MerchantEscrow.vy` v2.2):** Operator **cannot** release or refund normal undisputed orders. Operator intervention is restricted strictly to disputed orders after a mandatory **24-hour timelock** (`resolve_dispute` / `resolve_dispute_split` with on-chain `submit_dispute_evidence` hashes). If an operator disappears or fails to act, the buyer can permissionlessly reclaim **100% of locked funds** after **14 days** via `claim_abandoned_dispute()`.
- **Multi-Oracle Swap Vault (`WargaMultiCurrencyVault.vy` v2.2):** Price updates require an on-chain **M-of-N Multi-Oracle Consensus Quorum** (`submit_oracle_price`) bounded by a `5%` deviation circuit breaker and freshness window. LP withdrawals (`withdraw_liquidity`) remain **ALWAYS OPEN** even if the vault is globally paused.
- **Multi-Relayer Bridge (`WargaBridgeVault.vy` v2.2):** Cross-chain releases require an on-chain **M-of-N Multi-Relayer Quorum** (`attest_release`). Releases at or above `large_release_threshold` enter a mandatory **Optimistic Challenge Window** during which an independent `guardian` can permanently halt fraudulent releases via `veto_release()`.
- **Safe 3-of-5 & Key Isolation Policy:** Prior to handling significant TVL or launching on **Arbitrum One**, all privileged roles (`governance_multisig`, `operator`, `guardian`, `custodian`) are required to migrate to hardware-backed **Safe 3-of-5 Multisigs**, with distinct independent keyholders operating oracle and relayer quorum signers.
- **Custodial Boundary Disclosure:** `IDRToken.vy`, `USDTToken.vy`, `JPYToken.vy`, and `WargaRegionalToken.vy` are explicitly **custodial 1:1 fiat-backed wrappers** protected by rolling 24-hour mint caps. On **Arbitrum One** mainnet, native canonical USDC/USDT replaces custodial USD wrappers.

---

## 4. Independent Audit & Bug Bounty Commitment

- **No Audit Claim Without Third-Party Review:** Automated internal verification (`Vyper 0.4.3` `0` warnings, `16/16` Titanoboa tests, `17,500` fuzz iterations) does **not** substitute for an independent third-party smart contract audit.
- **Arbitrum One Mainnet Gate:** Production deployment onto **Arbitrum One** is strictly gated behind completion of at least one independent third-party audit (e.g., via the Arbitrum Security Program / established audit firms).
- **Public Bug Bounty:** A formal public bug bounty program (Immunefi / Hats Finance) will launch in parallel with the external audit prior to Arbitrum One mainnet release.
