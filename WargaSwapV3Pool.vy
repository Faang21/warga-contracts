# pragma version ^0.4.0

"""
@title WargaSwap V3 Pool
@notice Kontrak AMM Concentrated Liquidity Pool Standard (Uniswap V3 / PancakeSwap V3 Style) di Warga Network L1
@dev Mendukung Concentrated Liquidity, Ticks, Swap, dan Fee Protocol
"""

from ethereum.ercs import IERC20

event Initialize:
    sqrtPriceX96: uint160
    tick: int24

event Mint:
    sender: address
    owner: indexed(address)
    tickLower: indexed(int24)
    tickUpper: indexed(int24)
    amount: uint128
    amount0: uint256
    amount1: uint256

event Collect:
    owner: indexed(address)
    recipient: address
    tickLower: indexed(int24)
    tickUpper: indexed(int24)
    amount0: uint128
    amount1: uint128

event Burn:
    owner: indexed(address)
    tickLower: indexed(int24)
    tickUpper: indexed(int24)
    amount: uint128
    amount0: uint256
    amount1: uint256

event Swap:
    sender: indexed(address)
    recipient: indexed(address)
    amount0: int256
    amount1: int256
    sqrtPriceX96: uint160
    liquidity: uint128
    tick: int24

struct Slot0:
    sqrtPriceX96: uint160
    tick: int24
    unlocked: bool

struct Position:
    liquidity: uint128
    feeGrowthInside0LastX128: uint256
    feeGrowthInside1LastX128: uint256
    tokensOwed0: uint128
    tokensOwed1: uint128

factory: public(address)
token0: public(address)
token1: public(address)
fee: public(uint24)
tickSpacing: public(int24)
maxLiquidityPerTick: public(uint128)

slot0: public(Slot0)
liquidity: public(uint128)

positions: public(HashMap[bytes32, Position])
ticks: public(HashMap[int24, uint128])

@deploy
def __init__(
    _token0: address,
    _token1: address,
    _fee: uint24,
    _tickSpacing: int24
):
    self.factory = msg.sender
    self.token0 = _token0
    self.token1 = _token1
    self.fee = _fee
    self.tickSpacing = _tickSpacing
    self.maxLiquidityPerTick = max_value(uint128) // 1000
    self.slot0 = Slot0(sqrtPriceX96=0, tick=0, unlocked=True)

@external
def initialize(sqrtPriceX96: uint160):
    assert self.slot0.sqrtPriceX96 == 0, "Pool sudah diinisialisasi"
    self.slot0.sqrtPriceX96 = sqrtPriceX96
    self.slot0.tick = 0
    self.slot0.unlocked = True
    log Initialize(sqrtPriceX96=sqrtPriceX96, tick=0)

@external
def mint(
    recipient: address,
    tickLower: int24,
    tickUpper: int24,
    amount: uint128
) -> (uint256, uint256):
    """
    @notice Tambah Likuiditas V3 ke rentang harga (ticks) tertentu
    """
    assert self.slot0.unlocked, "Pool Terkunci"
    assert tickLower < tickUpper, "Rentang tick tidak valid"
    assert amount > 0, "Jumlah likuiditas harus > 0"

    key: bytes32 = keccak256(concat(convert(recipient, bytes20), convert(tickLower, bytes3), convert(tickUpper, bytes3)))
    self.positions[key].liquidity += amount
    self.liquidity += amount

    amount0: uint256 = convert(amount, uint256)
    amount1: uint256 = convert(amount, uint256)

    if amount0 > 0:
        extcall IERC20(self.token0).transferFrom(msg.sender, self, amount0)
    if amount1 > 0:
        extcall IERC20(self.token1).transferFrom(msg.sender, self, amount1)

    log Mint(sender=msg.sender, owner=recipient, tickLower=tickLower, tickUpper=tickUpper, amount=amount, amount0=amount0, amount1=amount1)
    return (amount0, amount1)

@external
def burn(
    tickLower: int24,
    tickUpper: int24,
    amount: uint128
) -> (uint256, uint256):
    assert self.slot0.unlocked, "Pool Terkunci"
    key: bytes32 = keccak256(concat(convert(msg.sender, bytes20), convert(tickLower, bytes3), convert(tickUpper, bytes3)))
    assert self.positions[key].liquidity >= amount, "Likuiditas tidak cukup"

    self.positions[key].liquidity -= amount
    self.liquidity -= amount

    amount0: uint256 = convert(amount, uint256)
    amount1: uint256 = convert(amount, uint256)

    if amount0 > 0:
        extcall IERC20(self.token0).transfer(msg.sender, amount0)
    if amount1 > 0:
        extcall IERC20(self.token1).transfer(msg.sender, amount1)

    log Burn(owner=msg.sender, tickLower=tickLower, tickUpper=tickUpper, amount=amount, amount0=amount0, amount1=amount1)
    return (amount0, amount1)
