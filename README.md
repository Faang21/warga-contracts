# Warga Network — Smart Contract Suite (Vyper 0.4.3)

[![Titanoboa & Vyper 0.4.3 Audit CI](https://github.com/Faang21/warga-contracts/actions/workflows/titanoboa-ci.yml/badge.svg)](https://github.com/Faang21/warga-contracts/actions/workflows/titanoboa-ci.yml)

Official open-source smart contract suite for **Warga Network** ([warganetwork.org](https://warganetwork.org)) and **UMKM Rumahan Digital** ([umkmrumahan.com](https://umkmrumahan.com)) — a live Indonesian hyperlocal MSME super-app expanding its on-chain escrow, settlement, and KYC reputation layer onto **Arbitrum One** and **Arbitrum Orbit**.

All 14 contracts are written in **Vyper `0.4.3`** (`# pragma version ^0.4.3`) with zero external dependencies and verified to compile cleanly with `vyper 0.4.3+commit.bff19ea2` (`0` warnings, `0` errors).

## Contract Inventory & Exact Audit Scope (`v2.2.0` — External Review Hardening)

| File | Description | Exact SLOC |
| :--- | :--- | ---: |
| `MerchantEscrow.vy` | **Trust-Minimized Escrow v2.2**: buyer-only release, merchant-only refund, permissionless expiry reclaim (`claim_expired_order`), **14-day abandoned-dispute failsafe (`claim_abandoned_dispute`)**, **on-chain evidence hash anchoring (`submit_dispute_evidence`)**, **partial split resolution (`resolve_dispute_split`)**, and operator dispute-only access with mandatory **24-hour timelock** | 290 |
| `WrgVault.vy` | M-of-N multi-sig treasury & reserve vault with duplicate-signer prevention and native ETH/ERC-20 support | 97 |
| `WargaSwapV3Pool.vy` | Constant-product AMM pool (`x * y = k`, 0.30% LP fee) issuing a **standard transferable ERC-20 LP token (`WRG-LP`, `implements: IERC20`)**, explicit **runtime fee-on-transfer token rejection**, full NatSpec, emergency pause (keeping `remove_liquidity` ALWAYS open), 2-step owner, stray-token guard & `MINIMUM_LIQUIDITY` lock *(filename retained for link compatibility; implements `x * y = k` Uniswap V2-style, not Uniswap V3 ticks)* | 379 |
| `MerchantKYCBadgeNFT.vy` | True **ERC-721 + ERC-5192 Soulbound NFT** (`WRGBADGE`) with permanent transfer/approval reverts, `Unlocked` + `Revoked` events, 2-step ownership handover, and SHA-256 hash-only storage (zero PII) | 196 |
| `ValidatorRegistry.vy` | Governance-managed validator registry, stake weight accounting, and slashing (blocks re-registration of jailed IDs) | 95 |
| `WargaCoin.vy` | Utility & governance ERC-20 (`WRG`) with **100% fixed 1,000,000,000 genesis supply**; **zero post-genesis mint functions**, complete emergency pause (`transfer`/`approve`/`burn`), and 2-step governance handover | 129 |
| `IDRToken.vy` | Custodial IDR settlement wrapper with **rolling 24h daily mint cap circuit breaker**, full pause, and 2-step custodian handover | 150 |
| `USDTToken.vy` | Custodial USD settlement wrapper with **rolling 24h daily mint cap circuit breaker**, full pause, and 2-step custodian handover *(native USDC/USDT preferred on Arbitrum One)* | 150 |
| `JPYToken.vy` | Custodial JPY settlement wrapper with **rolling 24h daily mint cap circuit breaker**, full pause, and 2-step custodian handover | 150 |
| `QuantumGuardVault.vy` | **Hash-Based Defense-in-Depth Commit-Reveal Vault** enforcing `>= 2`-block anti-front-running delay on **BOTH withdrawals AND `rotate_anchor()`**, atomic one-time SHA-256 anchor rotation, 2-step ownership handover, and full NatSpec *(complements NIST FIPS 204 `ML-DSA-65` off-chain/validator signatures; requires secure offline preimage backup)* | 282 |
| `WargaMultiCurrencyVault.vy` | **Unified Autonomous 13-Currency Swap Vault v2.2**: **true on-chain M-of-N Multi-Oracle Consensus Quorum** (`submit_oracle_price`), **proportional ERC-4626-style LP shares + ALWAYS-OPEN `withdraw_liquidity()`** with automatic `0.20%` LP fee accrual, segregated per-token reserves, oracle staleness & `5%` deviation breaker, slippage guard, 2-phase `QuantumGuard` commit-reveal, and `renounce_governance()` | 418 |
| `WargaBridgeVault.vy` | **Autonomous 1:1 Cross-Chain Bridge Vault v2.2** (Arbitrum / BSC / Polygon / Base / ETH / Warga L1): **true on-chain M-of-N Multi-Relayer Quorum** (`attest_release`), **Optimistic Challenge Window + Guardian Veto (`veto_release` / `finalize_release`)** for large releases, permanent replay immunity, 24h outflow cap, Fee-on-Transfer guard & PQC `ML-DSA-65` attestation anchor | 340 |
| `WargaRegionalToken.vy` | Parameterized custodial settlement ERC-20 for global multi-country marketplace corridors (`USDC`, `MYR`, `THB`, `SGD`, `AUD`, `VND`, `KHR`, `BND`, `PHP`) with on-chain `logo_uri`, `flag_uri`, `country_code`, `token_uri()` (EIP-7572), supply cap & 2-step custodian | 189 |
| `WargaTokenRegistry.vy` | Official On-Chain Token & Logo/Flag Directory for Warga Network L1 (`882026`), mapping all 13 verified L1 tokens to addresses, ISO country codes, `logo_uri`, and `flag_uri` | 110 |
| **Total** | **14 Vyper 0.4.3 Contracts (`v2.2.0` — 0 Warnings, 0 Dangerous Opcodes, 13/13 Titanoboa Tests)** | **2,975 SLOC** |

> **Canonical Token List (`tokenlist.json`):** Standard EIP/Uniswap TokenList with `logoURI` & `flagURI` for all 13 verified L1 tokens live at `https://warganetwork.org/tokenlist.json`.

## Live Genesis Supply Allocation (`1,000,000,000 WRG` Fixed — 100% Minted at Genesis)

Matching the actual live Warga L1 vault ledger (Chain ID `882026`):

| Allocation | Share | WRG Amount | Live Warga L1 Vault / Ledger Address |
| :--- | ---: | ---: | :--- |
| Proof-of-Commerce Ecosystem Vault | **40%** | `400,000,000 WRG` | `0x9be8e9f689932237b644e5f079556a65026d147d` |
| Sovereign Treasury, DEX LP & Bridge Vaults | **20%** | `200,000,000 WRG` | DEX Reserve `0x635a...a42a` (`189M`) + Active LP `0xc6e9...bbe7` (`10M`) + Bridge `0xbb1d...8826` (`1M`) |
| Validator Staking & Security Vault | **20%** | `200,000,000 WRG` | `0xb59057f75ab910c587993d84a56da7c5b8442fdc` |
| Core Dev/Ops (`10%`) & Strategic Partnerships (`10%`) | **20%** | `200,000,000 WRG` | `0x2cba461c86d314195b5d8e99c93d551fd4f74435` |
| **Total Fixed Supply (No Post-Genesis Minting)** | **100%** | **`1,000,000,000 WRG`** | Strictly deflationary via `burn()` |

## Trust Assumptions & Threat Model

We document privilege boundaries transparently for auditors and reviewers:

- **`WargaCoin.vy`**: **100% fixed genesis supply (`1,000,000,000 WRG`)** minted directly into the 4 allocation vaults in `__init__()`. There is **no `mint()` function anywhere in the contract** — neither owner nor governance can mint additional WRG. Only `governance_multisig` (2-step handover) can toggle emergency pause (`transfer`/`transferFrom`/`approve`/`burn`) or propose governance rotation.
- **`MerchantEscrow.vy`**: **Zero-trust operator on normal orders**: ONLY the buyer can call `release_escrow`, ONLY the merchant can call `refund_escrow`, and buyers can permissionlessly reclaim expired undisputed orders via `claim_expired_order()`. The `operator` (2-step handover; Safe 3-of-5 multisig in production) may **ONLY** call `resolve_dispute()` after an on-chain `open_dispute()` + mandatory **24-hour timelock**.
- **`MerchantKYCBadgeNFT.vy`**: Strictly non-transferable per ERC-5192 (`locked(tokenId) == True`; `approve`, `setApprovalForAll`, `transferFrom`, and `safeTransferFrom` revert unconditionally). Only `owner`/`minter` may mint or revoke badges (emitting `Unlocked` + `Revoked`) after off-chain e-KYC verification.
- **`WargaSwapV3Pool.vy`**: Standard constant-product (`x * y = k`) pool with 0.30% LP fee, full transferable ERC-20 `WRG-LP` token (`implements: IERC20`), `min_amount_out` / `amount_min` slippage bounds on all paths, `MINIMUM_LIQUIDITY = 1000` locked on first deposit, `@nonreentrant` across all state-changing calls, unpausable `remove_liquidity()`, and **explicit runtime balance-delta rejection of fee-on-transfer tokens**.
- **`QuantumGuardVault.vy`**: Hash-based Shor-resistant mitigation for treasury reserves using domain-separated two-phase SHA-256 commit-reveal (`>= 2` blocks) enforced on **both** `reveal_and_execute()` and `rotate_anchor()` (preventing mempool front-running) + 2-step ownership. Preimages MUST be generated with >= 256-bit entropy offline; complements live backend NIST FIPS 204 `ML-DSA-65` attestation and Cloudflare FIPS 203 `X25519MLKEM768` TLS. *(Note: Other contracts rely on standard EVM secp256k1 ECDSA until native EVM PQC precompiles are available.)*
- **`IDRToken.vy` / `USDTToken.vy` / `JPYToken.vy`**: Explicitly **custodial fiat-settlement wrappers** (not algorithmic or over-collateralized DeFi stablecoins) guarded by rolling 24h `daily_mint_limit` circuit breakers and 2-step custodian handover. On **Arbitrum One** mainnet, native canonical stablecoins (USDC/USDT) will be integrated directly alongside `MerchantEscrow.vy` and `MerchantKYCBadgeNFT.vy`.

## Automated Security & Invariant Fuzzing Suite (Titanoboa 0.2.8)

Every push and pull request is automatically compiled and tested in GitHub Actions ([`.github/workflows/titanoboa-ci.yml`](.github/workflows/titanoboa-ci.yml)) using **Vyper `0.4.3`** and **Titanoboa `0.2.8`** ([`tests/test_warga_boa_audit.py`](tests/test_warga_boa_audit.py)):

| Test Group | Coverage & Verification |
| :--- | :--- |
| Bytecode & Opcode Audit | Compiles all **10/10** `.vy` contracts with `0` warnings; disassembles executable EVM assembly (`vyper -f asm`) verifying **`0 SELFDESTRUCT`** and **`0 DELEGATECALL`** |
| `WargaCoin.vy` Supply & Access | Verifies `1,000,000,000 WRG` fixed genesis allocation (`400M` PoC / `200M` Treasury), absence of `mint()`, deflationary `burn()`, full pause, and 2-step governance handover |
| `IDR` / `USDT` / `JPY` Wrappers | Verifies owner-only `mint()`, rolling 24h `daily_mint_limit` cap, pause, and 2-step custodian handover across all 3 wrappers |
| `MerchantKYCBadgeNFT.vy` | Verifies ERC-5192 `supportsInterface(0xb45a3c0e) == True`, `locked() == True`, Soulbound transfer/approval reverts, `Unlocked` on revoke, and 2-step owner |
| `MerchantEscrow.vy` | Verifies self-escrow rejection, zero-trust operator blocking `release`/`refund`, buyer-only release, permissionless expiry reclaim, 24h dispute timelock, stray-token guard, and 2-step operator handover |
| `ValidatorRegistry.vy` | Verifies governance-only validator registration and slashing controls |
| `WargaSwapV3Pool.vy` Fuzzing | **500-iteration** swap fuzzing verifying $x \cdot y \ge k$, full ERC-20 `WRG-LP` transfer/approve/transferFrom, unpausable `remove_liquidity`, extreme slippage reverts, tiny-reserve rejection, **runtime fee-on-transfer token rejection**, and 2-step owner |
| `WrgVault.vy` 10k Invariant Fuzz | **10,000-iteration** Titanoboa property-based fuzzing blocking duplicate signers, unauthorized drain attempts, sub-quorum executions, double-execution replays, and verifying exact balance conservation |
| `QuantumGuardVault.vy` 5k Quantum Fuzz | **5,000-iteration** compromised-ECDSA quantum attacker simulation + **mempool front-run `rotate_anchor()` attack rejection** + 2-step owner & pause guard |

### Run Locally (Vyper 0.4.3 + Titanoboa 0.2.8)

```bash
pip install vyper==0.4.3 titanoboa==0.2.8 pytest

# 1. Compile all 10 contracts
for f in *.vy; do
  echo -n "Compiling $f... "
  vyper "$f" > /dev/null && echo "OK"
done

# 2. Run full Titanoboa security & 15,500-iteration invariant fuzzing suite
pytest -v -s tests/test_warga_boa_audit.py
```

## Security Status

These contracts pass automated **Vyper `0.4.3`** compilation (`0` warnings), executable assembly opcode verification (`0 SELFDESTRUCT`, `0 DELEGATECALL`), and an automated **Titanoboa `0.2.8`** security & **15,500-iteration** property-based invariant fuzzing suite (**`9/9 PASS`**) in GitHub Actions CI.

- Full sanitized internal security & infrastructure audit report (including Lynis `81/100`, Gitleaks `0` leaks, RPC stress tests, and remediation log): **[`SECURITY_AUDIT.md`](SECURITY_AUDIT.md)**
- Formal Threat Model, Privilege Matrix & 3-Phase Decentralization Roadmap: **[`THREAT_MODEL.md`](THREAT_MODEL.md)**
- Responsible Disclosure & Bug Bounty Policy: **[`SECURITY.md`](SECURITY.md)**

These contracts **have not yet undergone an independent third-party audit**. We are applying to the **Arbitrum Security Program** to commission an independent audit prior to **Arbitrum One** mainnet launch.

## Ecosystem Links

- **Warga Network**: https://warganetwork.org
- **Developer Portal**: https://warganetwork.org/developer
- **Security & Audit Scope**: https://warganetwork.org/audit
- **Live Explorer**: https://warganetwork.org/explorer
- **Live Consumer Super-App**: https://umkmrumahan.com

## License

MIT License
