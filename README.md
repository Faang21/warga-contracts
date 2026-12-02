# Warga Network — Smart Contract Suite (Vyper 0.4.3)

Official open-source smart contract suite for **Warga Network** ([warganetwork.org](https://warganetwork.org)) and **UMKM Rumahan Digital** ([umkmrumahan.com](https://umkmrumahan.com)) — a live Indonesian hyperlocal MSME super-app expanding its on-chain escrow, settlement, and KYC reputation layer onto **Arbitrum One** and **Arbitrum Orbit**.

All 9 contracts are written in **Vyper `0.4.3`** (`# pragma version ^0.4.3`) with zero external dependencies and verified to compile cleanly with `vyper 0.4.3+commit.bff19ea2`.

## Contract Inventory & Exact Audit Scope

| File | Description | Exact SLOC |
| :--- | :--- | ---: |
| `MerchantEscrow.vy` | Atomic buyer–merchant order escrow with settled `order_id` replay protection and `@nonreentrant` CEI guards | 76 |
| `WrgVault.vy` | M-of-N multi-sig treasury & reserve vault with duplicate-signer prevention and native ETH/ERC-20 support | 90 |
| `WargaSwapV3Pool.vy` | Constant-product AMM pool (`x * y = k`, 0.30% LP fee) with `add_liquidity`, `remove_liquidity`, `swap`, slippage bounds, and `MINIMUM_LIQUIDITY` inflation lock *(filename retained for link compatibility; implements `x * y = k`, not Uniswap V3 ticks)* | 167 |
| `MerchantKYCBadgeNFT.vy` | True **ERC-721 + ERC-5192 Soulbound NFT** (`WRGBADGE`) for e-KYC verified users/merchants; transfers & approvals permanently revert, supports `revokeBadge`, stores SHA-256 hashes only (no PII) | 167 |
| `ValidatorRegistry.vy` | Governance-managed validator registry, stake weight accounting, and slashing (blocks re-registration of jailed IDs) | 89 |
| `WargaCoin.vy` | Utility & governance ERC-20 (`WRG`) with **100% fixed 1,000,000,000 genesis supply** minted directly into 4 allocation vaults; **zero post-genesis mint functions** anywhere in the contract, strictly deflationary via `burn()` | 107 |
| `IDRToken.vy` | Custodial IDR-denominated settlement ERC-20 wrapper (`IDR`) controlled by authorized reserve custodian | 102 |
| `USDTToken.vy` | Custodial USD-denominated settlement ERC-20 wrapper (`USDT`) for Warga L1; native USDC/USDT preferred on Arbitrum One | 102 |
| `JPYToken.vy` | Custodial JPY-denominated settlement ERC-20 wrapper (`JPY`) for cross-border remittance accounting | 102 |
| **Total** | **9 Vyper 0.4.3 Contracts (Compiled & Verified)** | **1,002 SLOC** |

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

- **`WargaCoin.vy`**: **100% fixed genesis supply (`1,000,000,000 WRG`)** minted directly into the 4 allocation vaults in `__init__()`. There is **no `mint()` function anywhere in the contract** — neither owner nor governance can mint additional WRG. Only `governance_multisig` can toggle emergency pause or rotate `governance_multisig`.
- **`MerchantEscrow.vy`**: The `operator` address can resolve buyer–merchant disputes via `release_escrow` or `refund_escrow`, and settled `order_id`s are permanently locked against replay. Intended to be operated by a multisig/dispute controller in production.
- **`MerchantKYCBadgeNFT.vy`**: Strictly non-transferable per ERC-5192 (`locked(tokenId) == True`; `approve`, `setApprovalForAll`, `transferFrom`, and `safeTransferFrom` revert unconditionally). Only `owner`/`minter` may mint or revoke badges after off-chain e-KYC verification.
- **`WargaSwapV3Pool.vy`**: Standard constant-product (`x * y = k`) pool with 0.30% LP fee, `min_amount_out` / `amount_min` slippage bounds, `MINIMUM_LIQUIDITY = 1000` locked on first deposit, and `@nonreentrant` across all state-changing calls. Assumes standard non-fee-on-transfer ERC-20 tokens.
- **`IDRToken.vy` / `USDTToken.vy` / `JPYToken.vy`**: Explicitly **custodial fiat-settlement wrappers** (not algorithmic or over-collateralized DeFi stablecoins). Mint and burn are controlled by the designated reserve custodian matching off-chain fiat/QRIS settlement balances. On **Arbitrum One** mainnet, native canonical stablecoins (USDC/USDT) will be integrated directly alongside `MerchantEscrow.vy` and `MerchantKYCBadgeNFT.vy`.

## Local Compilation Check (Vyper 0.4.3)

```bash
pip install vyper==0.4.3
for f in *.vy; do
  echo -n "Compiling $f... "
  vyper "$f" > /dev/null && echo "OK"
done
```

## Security Status

These contracts have passed internal static checks and Vyper `0.4.3` compilation verification, and **have not yet undergone an independent third-party audit**. We are applying to the **Arbitrum Security Program** to commission an independent audit prior to **Arbitrum One** mainnet launch.

## Ecosystem Links

- **Warga Network**: https://warganetwork.org
- **Developer Portal**: https://warganetwork.org/developer
- **Security & Audit Scope**: https://warganetwork.org/audit
- **Live Explorer**: https://warganetwork.org/explorer
- **Live Consumer Super-App**: https://umkmrumahan.com

## License

MIT License
