# Security Policy & Responsible Disclosure

**Entity:** PT UMKM RUMAHAN DIGITAL — Warga Network Layer-1 (`Chain ID 882026`)  
**Release Candidate Freeze Target:** `v2.0.0-rc1`

## Supported Repositories & Scope

| Repository | Scope | Status |
| :--- | :--- | :--- |
| `Faang21/warga-contracts` | 10 Vyper `0.4.3` smart contracts (`MerchantEscrow.vy`, `WargaCoin.vy`, `WrgVault.vy`, `QuantumGuardVault.vy`, `MerchantKYCBadgeNFT.vy`, `WargaSwapV3Pool.vy`, `ValidatorRegistry.vy`, `IDR/USDT/JPYToken.vy`) | Pre-External Audit (`v2.0.0-rc1`) |
| `Faang21/warga-sdk` | `@warganetwork/sdk` browser-native ESM + CJS client & ABIs | Active (`v1.3.0`) |

## Reporting a Vulnerability (Responsible Disclosure)

If you discover a security vulnerability, logic bug, or invariant violation:

1. **Do NOT open a public GitHub issue** for unpatched high/critical vulnerabilities.
2. Report privately via **GitHub Private Vulnerability Reporting** (Security tab → *Report a vulnerability*) or contact **security@warganetwork.org** / **aang@umkmrumahan.com**.
3. Include:
   - Affected contract/file and exact line numbers,
   - Minimal Proof of Concept (Titanoboa / pytest or Node.js script),
   - Impact assessment and suggested remediation.

We aim to acknowledge reports within **24 hours** and provide an initial triage response within **72 hours**.

## Threat Model & Audit Status

- **Trust-Minimized Escrow (`MerchantEscrow.vy` v2.1):** Operator **cannot** release or refund normal undisputed orders. Operator intervention is restricted strictly to `resolve_dispute()` **only after** buyer or merchant opens an on-chain dispute **and** a mandatory **24-hour timelock** has elapsed. Undisputed expired orders can be reclaimed permissionlessly by the buyer.
- **External Audit Roadmap:** Automated internal checks (`Vyper 0.4.3` 0 warnings, `15,500` Titanoboa fuzz iterations in GitHub Actions CI) do **not** replace an independent third-party audit. Production deployment to **Arbitrum One** is strictly gated behind an independent third-party audit.
- **Bug Bounty Program:** A formal public bug bounty (Immunefi / Hats Finance) will launch alongside the external audit prior to Arbitrum One mainnet release.
