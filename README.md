# Warga Network — Smart Contract Suite (Vyper 0.4.3 — `v2.3.0`)

[![Titanoboa & Vyper 0.4.3 Audit CI](https://github.com/Faang21/warga-contracts/actions/workflows/titanoboa-ci.yml/badge.svg)](https://github.com/Faang21/warga-contracts/actions/workflows/titanoboa-ci.yml)

Official open-source smart contract suite for **Warga Network** ([warganetwork.org](https://warganetwork.org)) and **UMKM Rumahan Digital** ([umkmrumahan.com](https://umkmrumahan.com)) — a live Indonesian hyperlocal MSME super-app bridging real-world on-chain escrow, multi-currency settlement, and ERC-5192 soulbound e-KYC badges with live BEP-20 `$WRG` liquidity on **BNB Smart Chain (BSC Mainnet, Chain ID `56`)** and **Warga Network L1 (Chain ID `882026`)**.

All **14 contracts** are written in **Vyper `0.4.3`** (`# pragma version ^0.4.3`) with zero external dependencies and verified to compile cleanly with `vyper 0.4.3+commit.bff19ea2` (`0` warnings, `0` errors, `0 SELFDESTRUCT`, `0 DELEGATECALL`).

---

## 🌐 BNB Smart Chain (BSC) Mainnet Deployment

| Asset / Contract | Network | Contract Address | Explorer & Liquidity |
| :--- | :--- | :--- | :--- |
| **WargaCoin (`$WRG`)** | BNB Smart Chain (Chain ID `56`) | `0x2c5756e699C897a68A6390040c5FdD3Aa04bc76e` | [View on BscScan](https://bscscan.com/token/0x2c5756e699C897a68A6390040c5FdD3Aa04bc76e) |

> **Dual-Chain Architecture:** Warga Network bridges real-world Indonesian MSME transactions on [umkmrumahan.com](https://umkmrumahan.com) with live BEP-20 `$WRG` liquidity on **BNB Smart Chain (Chain ID `56`)** and our 14-contract Vyper `0.4.3` settlement suite on **Warga Network L1 (Chain ID `882026`)**.

## Contract Inventory & Exact Audit Scope (`v2.3.0`)

| File | Category | Description | Exact SLOC |
| :--- | :---: | :--- | ---: |
| `MerchantEscrow.vy` | Non-Custodial | **Trust-Minimized Escrow v2.2**: buyer-only release, merchant-only refund, permissionless expiry reclaim (`claim_expired_order`), **14-day abandoned-dispute failsafe (`claim_abandoned_dispute`)**, **on-chain SHA-256/IPFS evidence anchoring (`submit_dispute_evidence`)**, **partial split resolution (`resolve_dispute_split`)**, and operator dispute-only access with mandatory **24-hour timelock** | 290 |
| `WrgVault.vy` | Non-Custodial | M-of-N multi-sig treasury & reserve vault with duplicate-signer prevention and native ETH/ERC-20 support | 97 |
| `WargaSwapV3Pool.vy` | Non-Custodial | Constant-product AMM pool (`x * y = k`, `0.30%` LP fee) issuing standard transferable ERC-20 LP token (`WRG-LP`, `implements: IERC20`), explicit **runtime fee-on-transfer token rejection**, full NatSpec, emergency pause (keeping `remove_liquidity` **ALWAYS open**), 2-step owner, stray-token guard & `MINIMUM_LIQUIDITY` lock *(filename retained for link compatibility; implements `x * y = k` Uniswap V2-style)* | 379 |
| `MerchantKYCBadgeNFT.vy` | Non-Custodial (SBT) | True **ERC-721 + ERC-5192 Soulbound NFT** (`WRGBADGE`) with permanent transfer/approval reverts, `Unlocked` + `Revoked` events, 2-step ownership handover, and SHA-256 hash-only storage (zero PII) | 196 |
| `ValidatorRegistry.vy` | Governance | Governance-managed validator registry, stake weight accounting, and slashing (blocks re-registration of jailed IDs) | 95 |
| `WargaCoin.vy` | Non-Custodial | Utility & governance ERC-20 (`WRG`) with **100% fixed `1,000,000,000` genesis supply**; **zero post-genesis `mint()` functions**, complete emergency pause (`transfer`/`approve`/`burn`), and 2-step governance handover | 129 |
| `QuantumGuardVault.vy` | Non-Custodial | **Hash-Based Defense-in-Depth Commit-Reveal Vault** enforcing `>= 2`-block anti-front-running delay on **BOTH withdrawals AND `rotate_anchor()`**, atomic one-time SHA-256 anchor rotation, 2-step ownership handover, and full NatSpec *(complements NIST FIPS 204 `ML-DSA-65` off-chain attestations; requires secure offline preimage backup)* | 282 |
| `WargaMultiCurrencyVault.vy` | Non-Custodial | **Unified Autonomous 13-Currency Swap Vault v2.3**: **tolerance-bounded M-of-N Median Multi-Oracle Consensus** (`<= 2%` tightest cluster spread, outlier rejection), **dynamic utilization anti-drain fee** (up to `+0.80%` surcharge on `>5%` reserve utilization), **proportional ERC-4626-style LP shares + ALWAYS-OPEN `withdraw_liquidity()`**, segregated reserves, `5%` deviation breaker, 2-phase `QuantumGuard`, and `renounce_governance()` | 466 |
| `WargaBridgeVault.vy` | Non-Custodial | **Autonomous 1:1 Cross-Chain Bridge Vault v2.3** (BSC / Ethereum / Polygon / Base / Warga L1): **true on-chain M-of-N Multi-Relayer Quorum** (`attest_release`), **1h small-release anti-smurfing velocity cap** (`configure_velocity_limit`), **Optimistic Challenge Window + Guardian Veto (`veto_release` / `finalize_release`)**, **2-step guardian rotation**, **48h governance timelocked unveto** (`queue_unveto` / `execute_unveto`), permanent replay immunity & PQC `ML-DSA-65` anchor | 476 |
| `WargaTokenRegistry.vy` | Registry | Official On-Chain Token & Logo/Flag Directory for Warga Network L1 (`882026`), mapping all 13 verified L1 tokens to addresses, ISO country codes, `logo_uri`, and `flag_uri` | 110 |
| `IDRToken.vy` | **Custodial** | Regulated custodial IDR settlement wrapper with **rolling 24h daily mint cap circuit breaker**, full pause, and 2-step custodian handover | 150 |
| `USDTToken.vy` | **Custodial** | Regulated custodial USD settlement wrapper with **rolling 24h daily mint cap circuit breaker**, full pause, and 2-step custodian handover *(native canonical USDT/USDC used on BNB Smart Chain)* | 150 |
| `JPYToken.vy` | **Custodial** | Regulated custodial JPY settlement wrapper with **rolling 24h daily mint cap circuit breaker**, full pause, and 2-step custodian handover | 150 |
| `WargaRegionalToken.vy` | **Custodial** | Parameterized custodial settlement ERC-20 for regional marketplace corridors (`USDC`, `MYR`, `THB`, `SGD`, `AUD`, `VND`, `KHR`, `BND`, `PHP`) with on-chain `logo_uri`, `flag_uri`, `country_code`, `token_uri()` (EIP-7572), supply cap & 2-step custodian | 189 |
| **Total** | **14 Contracts** | **14 Vyper `0.4.3` Contracts (`v2.3.0` — `v2.2.0` baseline `0` Warnings, `0` Dangerous Opcodes, `17,500` Fuzz Iterations + `v2.3.0` Median Oracle & Bridge Anti-Smurfing Suites)** | **2,975+ SLOC** |

> **Canonical Token List (`tokenlist.json`):** Standard EIP/Uniswap TokenList with `logoURI` & `flagURI` for all 13 verified L1 tokens live at `https://warganetwork.org/tokenlist.json`.  
> **Official Client SDK:** `@warganetwork/sdk@1.5.2` (`npm install @warganetwork/sdk` — zero-dependency ESM + CJS with all 14 verified ABIs, pinned `VERIFIED_TOKEN_LIST`, & live Chain ID `882026` addresses).

---

## Custodial vs. Non-Custodial Architecture Boundary

To ensure complete transparency for users, auditors, and regulators, we explicitly separate trust-minimized protocol logic from regulated custodial fiat-settlement wrappers:

| Component Layer | Contracts | Custody Model | Key Safeguards |
| :--- | :--- | :---: | :--- |
| **Core Protocol, Escrow & DEX** | `WargaCoin.vy`, `MerchantEscrow.vy`, `WargaSwapV3Pool.vy`, `WargaMultiCurrencyVault.vy`, `WargaBridgeVault.vy`, `WrgVault.vy`, `QuantumGuardVault.vy` | **Non-Custodial / Trust-Minimized** | No admin fund confiscation; zero `mint()` on `WRG`; buyer-only release + 14-day abandoned-dispute failsafe on Escrow; **ALWAYS-OPEN** LP withdrawals even when paused; M-of-N oracle/relayer quorums + optimistic challenge veto on Bridge |
| **Identity & Directory** | `MerchantKYCBadgeNFT.vy`, `WargaTokenRegistry.vy`, `ValidatorRegistry.vy` | **Permissioned Attestation** | Zero PII on-chain (SHA-256 hash only); ERC-5192 permanent Soulbound non-transferability; 2-step governance handover |
| **Fiat / Regional Settlement Wrappers** | `IDRToken.vy`, `USDTToken.vy`, `JPYToken.vy`, `WargaRegionalToken.vy` | **Custodial (1:1 Fiat-Backed)** | Explicitly custodial wrappers backed by PT UMKM Rumahan Digital's regulated accounts, guarded by rolling 24h `daily_mint_limit` circuit breakers & 2-step custodian handover. **On BNB Smart Chain (BSC) mainnet, native canonical USDT/USDC replaces custodial USD wrappers.** |

---

## Live Genesis Supply Allocation (`1,000,000,000 WRG` Fixed — 100% Minted at Genesis)

Matching the actual live Warga L1 vault ledger (Chain ID `882026`):

| Allocation | Share | WRG Amount | Live Warga L1 Vault / Ledger Address |
| :--- | ---: | ---: | :--- |
| Proof-of-Commerce Ecosystem Vault | **40%** | `400,000,000 WRG` | `0x9be8e9f689932237b644e5f079556a65026d147d` |
| Sovereign Treasury, DEX LP & Bridge Vaults | **20%** | `200,000,000 WRG` | DEX Reserve `0x635a...a42a` (`189M`) + Active LP `0xc6e9...bbe7` (`10M`) + Bridge `0xbb1d...8826` (`1M`) |
| Validator Staking & Security Vault | **20%** | `200,000,000 WRG` | `0xb59057f75ab910c587993d84a56da7c5b8442fdc` |
| Core Dev/Ops (`10%`) & Strategic Partnerships (`10%`) | **20%** | `200,000,000 WRG` | `0x2cba461c86d314195b5d8e99c93d551fd4f74435` |
| **Total Fixed Supply (No Post-Genesis Minting)** | **100%** | **`1,000,000,000 WRG`** | Strictly deflationary via `burn()` |

---

## Automated Security & Invariant Fuzzing Suite (`Titanoboa 0.2.8` — `18/18 PASS`, `17,500+` Fuzz Iterations)

Every push and pull request is automatically compiled and tested in GitHub Actions ([`.github/workflows/titanoboa-ci.yml`](.github/workflows/titanoboa-ci.yml)) using **Vyper `0.4.3`** and **Titanoboa `0.2.8`** ([`tests/test_warga_boa_audit.py`](tests/test_warga_boa_audit.py)):

| Test Group | Fuzz Iterations | Coverage & Verification |
| :--- | ---: | :--- |
| Bytecode & Opcode Audit (`14/14`) | Static | Compiles all **14/14** `.vy` contracts with `0` warnings; disassembles EVM assembly (`vyper -f asm`) verifying **`0 SELFDESTRUCT`** and **`0 DELEGATECALL`** |
| `WargaCoin.vy` Supply & Access | Unit | Verifies `1,000,000,000 WRG` fixed genesis allocation, absence of `mint()`, deflationary `burn()`, full pause, and 2-step governance handover |
| `IDR` / `USDT` / `JPY` Wrappers | Unit | Verifies owner-only `mint()`, rolling 24h `daily_mint_limit` cap, pause, and 2-step custodian handover across all 3 wrappers |
| `MerchantKYCBadgeNFT.vy` | Unit | Verifies ERC-5192 `supportsInterface(0xb45a3c0e) == True`, `locked() == True`, Soulbound transfer/approval reverts, `Unlocked` on revoke, and 2-step owner |
| `MerchantEscrow.vy` v2.2 Unit + Fuzz | **500** | Verifies zero-trust operator blocking normal orders, buyer-only release, permissionless expiry reclaim, 24h dispute timelock, on-chain evidence anchoring, **500-iteration partial split conservation + 14-day abandoned-dispute failsafe + zero residual lockup invariant** |
| `ValidatorRegistry.vy` | Unit | Verifies governance-only validator registration and slashing controls |
| `WargaRegionalToken.vy` & `WargaTokenRegistry.vy` | Unit | Verifies on-chain `logo_uri`/`flag_uri`/`token_uri()` (EIP-7572), supply cap enforcement, and 2-step governance handover |
| `WargaSwapV3Pool.vy` AMM Fuzz | **500** | **500-iteration** swap fuzzing verifying $x \cdot y \ge k$, full ERC-20 `WRG-LP` transfer/approve/transferFrom, unpausable `remove_liquidity`, extreme slippage reverts, tiny-reserve rejection, **runtime fee-on-transfer token rejection**, and 2-step owner |
| `WargaMultiCurrencyVault.vy` v2.3 Unit + Fuzz | **1,000** | **1,000-iteration** fuzzing + `v2.3` suite covering **tolerance-bounded M-of-N Median Multi-Oracle consensus** (`<= 2%` tightest cluster spread, outlier rejection without revert), **dynamic utilization anti-drain fee** (`+0.80%` max surcharge on `>5%` reserve utilization layered on top of asymptotic price impact & `24h daily_limit`), bidirectional swaps, **ALWAYS-OPEN `withdraw_liquidity()` while paused**, and strict per-token solvency invariant |
| `WargaBridgeVault.vy` v2.3 Unit + Fuzz | **500** | **500-iteration** fuzzing + `v2.3` suite covering **M-of-N Multi-Relayer quorum**, **1h small-release anti-smurfing velocity cap** layered with **24h cumulative `daily_release_limit`**, **Optimistic Challenge Window** + **Guardian Veto**, **2-step guardian rotation**, **48h governance timelocked unveto**, permanent anti-replay, and exact locked-vs-released conservation |
| `WrgVault.vy` Multi-Sig Fuzz | **10,000** | **10,000-iteration** Titanoboa property-based fuzzing blocking duplicate signers, unauthorized drain attempts, sub-quorum executions, double-execution replays, and verifying exact balance conservation |
| `QuantumGuardVault.vy` Quantum Fuzz | **5,000** | **5,000-iteration** compromised-ECDSA quantum attacker simulation + **mempool front-run `rotate_anchor()` attack rejection** + 2-step owner & pause guard |
| **Total Automated Verification** | **17,500+** | **`18 / 18` Titanoboa Suites PASS on GitHub Actions CI (`v2.3.0`)** |

### Run Locally (`Vyper 0.4.3` + `Titanoboa 0.2.8`)

```bash
pip install vyper==0.4.3 titanoboa==0.2.8 pytest

# 1. Compile all 14 contracts (0 warnings)
for f in *.vy; do
  echo -n "Compiling $f... "
  vyper "$f" > /dev/null && echo "OK"
done

# 2. Run full Titanoboa security & 17,500+-iteration invariant fuzzing suite (18/18 tests)
pytest -v -s tests/test_warga_boa_audit.py
```

---

## Security & Audit Status

- **Automated Verification (`v2.3.0`):** Passes **Vyper `0.4.3`** compilation across all **`14/14`** contracts (`0` warnings), executable assembly opcode inspection (`0 SELFDESTRUCT`, `0 DELEGATECALL`), and **`18/18` Titanoboa `0.2.8`** security & **`17,500+`-iteration** property-based invariant fuzzing in GitHub Actions CI.
- **Internal Self-Assessment & Infrastructure Audit:** **[`SECURITY_AUDIT.md`](SECURITY_AUDIT.md)** (includes Lynis `81/100`, Gitleaks `0` leaks, RPC stress benchmark, and `v2.2.0` / `v2.3.0` External Review Hardening log).
- **Formal Threat Model, OpSec Policy & Decentralization Roadmap:** **[`THREAT_MODEL.md`](THREAT_MODEL.md)** (complete 14-contract privilege matrix, Custodial vs Non-Custodial boundary, Oracle/Relayer/Safe 3-of-5 OpSec, and 3-phase decentralization milestones).
- **Responsible Disclosure & Bug Bounty Policy:** **[`SECURITY.md`](SECURITY.md)**.

> **Important Pre-Audit Disclosure:** These contracts **have not yet undergone an independent third-party audit**. Automated testing and internal verification do not replace external review. Codebase is frozen at `v2.3.0` (`14` contracts, `18/18` Titanoboa CI PASS) pending independent third-party audit (alongside our public **Bug Bounty** and active **OJK GIKD Regulatory Sandbox** consultation) prior to full multi-chain escrow expansion on **BNB Smart Chain (BSC)**.

---

## Ecosystem Links

- **Warga Network**: https://warganetwork.org
- **Developer Portal**: https://warganetwork.org/developer
- **Security & Audit Scope**: https://warganetwork.org/audit
- **Live Explorer**: https://warganetwork.org/explorer
- **Live Consumer Super-App**: https://umkmrumahan.com
- **Official JavaScript/TypeScript SDK**: https://github.com/Faang21/warga-sdk (`@warganetwork/sdk@1.5.2`)

## License

MIT License
