# Warga Network — Smart Contract Suite (Vyper 0.4.3)

Official smart contract repository for **Warga Network** ([warganetwork.org](https://warganetwork.org)) & **UMKM Rumahan Digital** ([umkmrumahan.com](https://umkmrumahan.com)) — a real-world MSME commerce, merchant escrow, live-shopping, hyperlocal logistics, and Soulbound e-KYC settlement ecosystem expanding onto **Arbitrum (Arbitrum One / Arbitrum Orbit)**.

## Audit Scope & SLOC Summary

All contracts are written in **Vyper `0.4.3`** (`pragma version ^0.4.3`) with zero external unaudited dependencies.

| Contract | Purpose | SLOC |
| :--- | :--- | ---: |
| `contracts/MerchantEscrow.vy` | Trustless buyer-seller-driver order escrow, release & return/refund dispute settlement | 78 |
| `contracts/WrgVault.vy` | Reserve-backed vault & merchant payout settlement accounting | 88 |
| `contracts/WargaSwapV3Pool.vy` | On-chain AMM liquidity & swap pool (WRG / IDR / USDT / JPY) | 123 |
| `contracts/MerchantKYCBadgeNFT.vy` | Soulbound ERC-721 e-KYC verification badge for Buyers, Sellers & Drivers | 145 |
| `contracts/ValidatorRegistry.vy` | Validator registry, staking & governance accounting | 89 |
| `contracts/WargaCoin.vy` | Native utility & governance ERC-20 token (WRG) | 131 |
| `contracts/IDRToken.vy` | Rupiah-denominated settlement token (IDRW) | 104 |
| `contracts/USDTToken.vy` | USD stablecoin settlement wrapper (USDT) | 104 |
| `contracts/JPYToken.vy` | JPY stablecoin settlement wrapper (JPY) | 104 |
| **Total** | **9 Production Vyper 0.4.3 Contracts** | **966 SLOC** |

## Architecture & Security Focus Areas

1. **Access Control & Role Separation**: Owner/minter/escrow-operator permissions across vault, token mint/burn, and KYC badge issuance.
2. **Escrow & Dispute Invariants**: Strict state transitions in `MerchantEscrow.vy` preventing double-release, reentrancy, or stuck buyer funds during returns/refunds.
3. **AMM Pricing & Rounding Safety**: Pool liquidity, swap math, and slippage bounds in `WargaSwapV3Pool.vy`.
4. **Soulbound Non-Transferability**: Enforcing non-transferable ERC-721 invariants and zero-persistence SHA-256 KYC hash commitments in `MerchantKYCBadgeNFT.vy`.
5. **Arbitrum L2 EVM Compatibility**: Safe block timestamp / gas assumptions for deployment on **Arbitrum One** and **Arbitrum Orbit**.

## Compilation

```bash
pip install vyper==0.4.3
for f in contracts/*.vy; do
  echo "Compiling $f..."
  vyper "$f" > /dev/null && echo "OK: $f"
done
```

## Links

- **Warga Network**: https://warganetwork.org
- **Developer Portal**: https://warganetwork.org/developer
- **Live Explorer**: https://warganetwork.org/explorer
- **Live MSME Super-App**: https://umkmrumahan.com

## License

MIT License
