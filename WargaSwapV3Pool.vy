# pragma version ^0.4.3
"""
@title WargaSwap Constant-Product AMM Pool with Standard ERC-20 LP Token (WRG-LP)
@author PT UMKM RUMAHAN DIGITAL — Warga Network Layer-1
@license MIT
@notice Constant-product Automated Market Maker (x * y = k, 0.30% LP fee) issuing standard
        transferable ERC-20 LP tokens (implements IERC20), with slippage protection on all
        deposit/withdraw/swap paths, explicit runtime fee-on-transfer token rejection,
        MINIMUM_LIQUIDITY first-depositor inflation lock, emergency pause (keeping
        remove_liquidity ALWAYS open), 2-step ownership, and stray-token recovery.
@dev File retained as WargaSwapV3Pool.vy for backwards link compatibility; implements a
     battle-tested Uniswap-V2 style constant-product x * y = k invariant (not Uniswap V3 ticks).
     Constant-product x * y = k is intentional for volatile token pairs (e.g., WRG/USDT, WRG/IDR);
     pegged FX/regional swaps route through WargaMultiCurrencyVault.vy's oracle-referenced curve.
     Fee formula: amount_out = (amount_in * 9970 * reserve_out) // (reserve_in * 10000 + amount_in * 9970).
     Explicitly rejects fee-on-transfer or rebasing tokens via strict balance delta assertions.
"""

from ethereum.ercs import IERC20

implements: IERC20

event Transfer:
    sender: indexed(address)
    receiver: indexed(address)
    value: uint256

event Approval:
    owner: indexed(address)
    spender: indexed(address)
    value: uint256

event LiquidityAdded:
    provider: indexed(address)
    recipient: indexed(address)
    amount0: uint256
    amount1: uint256
    liquidity: uint256

event LiquidityRemoved:
    provider: indexed(address)
    recipient: indexed(address)
    amount0: uint256
    amount1: uint256
    liquidity: uint256

event Swap:
    sender: indexed(address)
    recipient: indexed(address)
    tokenIn: indexed(address)
    amountIn: uint256
    amountOut: uint256

event Sync:
    reserve0: uint256
    reserve1: uint256

event PoolPauseToggled:
    paused: bool

event OwnerProposed:
    currentOwner: indexed(address)
    pendingOwner: indexed(address)

event OwnerTransferred:
    previousOwner: indexed(address)
    newOwner: indexed(address)

FEE_BPS: public(constant(uint256)) = 30        # 0.30% LP swap fee retained in pool reserves
BPS_DENOM: public(constant(uint256)) = 10_000
MINIMUM_LIQUIDITY: public(constant(uint256)) = 1000
DEAD_ADDRESS: public(constant(address)) = 0x000000000000000000000000000000000000dEaD

# Standard ERC-20 LP Token metadata & storage
name: public(String[32])
symbol: public(String[12])
decimals: public(uint8)
totalSupply: public(uint256)
balanceOf: public(HashMap[address, uint256])
allowance: public(HashMap[address, HashMap[address, uint256]])

# AMM Pool state
token0: public(address)
token1: public(address)
reserve0: public(uint256)
reserve1: public(uint256)

owner: public(address)
pending_owner: public(address)
paused: public(bool)


@deploy
def __init__(_token0: address, _token1: address):
    """
    @notice Initialize a two-token constant-product AMM pool with ERC-20 WRG-LP shares.
    @param _token0 Standard ERC-20 token0 address (non-fee-on-transfer).
    @param _token1 Standard ERC-20 token1 address (non-fee-on-transfer, distinct from _token0).
    """
    assert _token0 != empty(address) and _token1 != empty(address), "Zero token address"
    assert _token0 != _token1, "Identical token addresses"
    self.name = "WargaSwap LP Token"
    self.symbol = "WRG-LP"
    self.decimals = 18
    self.token0 = _token0
    self.token1 = _token1
    self.owner = msg.sender
    self.paused = False


# ==================== STANDARD ERC-20 LP TOKEN FUNCTIONS ====================

@external
def transfer(to: address, amount: uint256) -> bool:
    """
    @notice Transfer WRG-LP shares to another address.
    @param to Non-zero recipient address.
    @param amount Amount of WRG-LP shares to transfer.
    @return bool True on success.
    """
    assert to != empty(address), "Zero recipient"
    assert self.balanceOf[msg.sender] >= amount, "Insufficient LP balance"
    self.balanceOf[msg.sender] -= amount
    self.balanceOf[to] += amount
    log Transfer(sender=msg.sender, receiver=to, value=amount)
    return True


@external
def approve(spender: address, amount: uint256) -> bool:
    """
    @notice Approve spender to transfer WRG-LP shares on behalf of msg.sender.
    @param spender Non-zero spender address.
    @param amount Allowance amount.
    @return bool True on success.
    """
    assert spender != empty(address), "Zero spender"
    self.allowance[msg.sender][spender] = amount
    log Approval(owner=msg.sender, spender=spender, value=amount)
    return True


@external
def transferFrom(src: address, dst: address, amount: uint256) -> bool:
    """
    @notice Transfer WRG-LP shares from src to dst using allowance.
    @param src Source LP holder address.
    @param dst Non-zero destination address.
    @param amount Amount of WRG-LP shares to transfer.
    @return bool True on success.
    """
    assert dst != empty(address), "Zero recipient"
    assert self.balanceOf[src] >= amount, "Insufficient LP balance"
    assert self.allowance[src][msg.sender] >= amount, "Insufficient LP allowance"
    self.allowance[src][msg.sender] -= amount
    self.balanceOf[src] -= amount
    self.balanceOf[dst] += amount
    log Transfer(sender=src, receiver=dst, value=amount)
    return True


@external
@view
def lp_balance(account: address) -> uint256:
    """
    @notice Backwards-compatible alias for ERC-20 balanceOf.
    @param account Holder address.
    @return uint256 WRG-LP token balance.
    """
    return self.balanceOf[account]


@external
@view
def total_supply() -> uint256:
    """
    @notice Backwards-compatible alias for ERC-20 totalSupply.
    @return uint256 Total WRG-LP supply including locked MINIMUM_LIQUIDITY.
    """
    return self.totalSupply


# ==================== AMM PRICING & LIQUIDITY ====================

@external
@view
def get_reserves() -> (uint256, uint256):
    """
    @notice Return current tracked reserves (reserve0, reserve1).
    @return Tuple of (reserve0, reserve1).
    """
    return (self.reserve0, self.reserve1)


@internal
@pure
def _quote_out(amount_in: uint256, reserve_in: uint256, reserve_out: uint256) -> uint256:
    """
    @dev Constant-product pricing with 0.30% fee (FEE_BPS = 30, BPS_DENOM = 10000):
         out = floor((amount_in * 9970 * reserve_out) / (reserve_in * 10000 + amount_in * 9970)).
    """
    assert amount_in > 0, "Zero input amount"
    assert reserve_in > 0 and reserve_out > 0, "Insufficient pool liquidity"
    amount_in_with_fee: uint256 = amount_in * (BPS_DENOM - FEE_BPS)
    numerator: uint256 = amount_in_with_fee * reserve_out
    denominator: uint256 = (reserve_in * BPS_DENOM) + amount_in_with_fee
    return numerator // denominator


@external
@view
def get_amount_out(token_in: address, amount_in: uint256) -> uint256:
    """
    @notice Quote exact output amount for a swap of amount_in of token_in (net of 0.30% fee).
    @param token_in Either token0 or token1.
    @param amount_in Positive input amount.
    @return uint256 Quoted output amount in the opposite token.
    """
    assert token_in == self.token0 or token_in == self.token1, "Invalid input token"
    if token_in == self.token0:
        return self._quote_out(amount_in, self.reserve0, self.reserve1)
    return self._quote_out(amount_in, self.reserve1, self.reserve0)


@external
@nonreentrant
def add_liquidity(
    amount0_desired: uint256,
    amount1_desired: uint256,
    amount0_min: uint256,
    amount1_min: uint256,
    recipient: address
) -> (uint256, uint256, uint256):
    """
    @notice Deposit token0 and token1 proportionally and mint standard ERC-20 WRG-LP tokens.
    @dev Reverts when paused, on slippage violation, or if either token deducts fee-on-transfer.
         First deposit locks MINIMUM_LIQUIDITY (1000 wei) to DEAD_ADDRESS against inflation attacks.
    @param amount0_desired Maximum token0 to deposit.
    @param amount1_desired Maximum token1 to deposit.
    @param amount0_min Minimum acceptable actual token0 deposited (slippage guard).
    @param amount1_min Minimum acceptable actual token1 deposited (slippage guard).
    @param recipient Address receiving newly minted WRG-LP shares.
    @return Tuple of (actual_amount0, actual_amount1, liquidity_minted).
    """
    assert not self.paused, "Pool paused"
    assert recipient != empty(address) and recipient != self, "Invalid recipient"
    assert amount0_desired > 0 and amount1_desired > 0, "Zero deposit amount"

    r0: uint256 = self.reserve0
    r1: uint256 = self.reserve1
    amount0: uint256 = amount0_desired
    amount1: uint256 = amount1_desired

    if r0 > 0 and r1 > 0:
        amount1_optimal: uint256 = (amount0_desired * r1) // r0
        if amount1_optimal <= amount1_desired:
            assert amount1_optimal >= amount1_min, "Slippage: amount1 below minimum"
            amount1 = amount1_optimal
        else:
            amount0_optimal: uint256 = (amount1_desired * r0) // r1
            assert amount0_optimal <= amount0_desired, "Invalid ratio"
            assert amount0_optimal >= amount0_min, "Slippage: amount0 below minimum"
            amount0 = amount0_optimal

    # Explicit runtime Fee-on-Transfer guard: verify exact balance delta received
    bal0_before: uint256 = staticcall IERC20(self.token0).balanceOf(self)
    ok0: bool = extcall IERC20(self.token0).transferFrom(msg.sender, self, amount0)
    assert ok0, "token0 transferFrom failed"
    bal0_after: uint256 = staticcall IERC20(self.token0).balanceOf(self)
    assert bal0_after >= bal0_before and bal0_after - bal0_before == amount0, "Fee-on-transfer token unsupported"

    bal1_before: uint256 = staticcall IERC20(self.token1).balanceOf(self)
    ok1: bool = extcall IERC20(self.token1).transferFrom(msg.sender, self, amount1)
    assert ok1, "token1 transferFrom failed"
    bal1_after: uint256 = staticcall IERC20(self.token1).balanceOf(self)
    assert bal1_after >= bal1_before and bal1_after - bal1_before == amount1, "Fee-on-transfer token unsupported"

    liquidity: uint256 = 0
    if self.totalSupply == 0:
        root_k: uint256 = isqrt(amount0 * amount1)
        assert root_k > MINIMUM_LIQUIDITY, "Initial liquidity too low"
        liquidity = root_k - MINIMUM_LIQUIDITY
        # Permanently lock MINIMUM_LIQUIDITY to DEAD_ADDRESS against first-depositor inflation
        self.balanceOf[DEAD_ADDRESS] = MINIMUM_LIQUIDITY
        self.totalSupply = root_k
        log Transfer(sender=empty(address), receiver=DEAD_ADDRESS, value=MINIMUM_LIQUIDITY)
    else:
        liq0: uint256 = (amount0 * self.totalSupply) // r0
        liq1: uint256 = (amount1 * self.totalSupply) // r1
        liquidity = min(liq0, liq1)
        assert liquidity > 0, "Insufficient liquidity minted"
        self.totalSupply += liquidity

    self.balanceOf[recipient] += liquidity
    self.reserve0 = r0 + amount0
    self.reserve1 = r1 + amount1

    log Transfer(sender=empty(address), receiver=recipient, value=liquidity)
    log LiquidityAdded(provider=msg.sender, recipient=recipient, amount0=amount0, amount1=amount1, liquidity=liquidity)
    log Sync(reserve0=self.reserve0, reserve1=self.reserve1)
    return (amount0, amount1, liquidity)


@external
@nonreentrant
def remove_liquidity(
    liquidity: uint256,
    amount0_min: uint256,
    amount1_min: uint256,
    recipient: address
) -> (uint256, uint256):
    """
    @notice Burn ERC-20 WRG-LP tokens and withdraw proportional reserves.
    @dev Intentionally ALWAYS open even when pool is paused so LPs can never be trapped.
    @param liquidity Amount of WRG-LP tokens to burn.
    @param amount0_min Minimum token0 out (slippage protection).
    @param amount1_min Minimum token1 out (slippage protection).
    @param recipient Non-zero address receiving withdrawn reserves.
    @return Tuple of (amount0_out, amount1_out).
    """
    assert recipient != empty(address) and recipient != self, "Invalid recipient"
    assert liquidity > 0, "Zero liquidity"
    assert self.balanceOf[msg.sender] >= liquidity, "Insufficient LP balance"

    ts: uint256 = self.totalSupply
    assert ts > 0, "Empty pool"

    r0: uint256 = self.reserve0
    r1: uint256 = self.reserve1
    amount0: uint256 = (liquidity * r0) // ts
    amount1: uint256 = (liquidity * r1) // ts
    assert amount0 >= amount0_min and amount1 >= amount1_min, "Slippage: output below minimum"
    assert amount0 > 0 and amount1 > 0, "Insufficient liquidity burned"

    self.balanceOf[msg.sender] -= liquidity
    self.totalSupply = ts - liquidity
    self.reserve0 = r0 - amount0
    self.reserve1 = r1 - amount1

    ok0: bool = extcall IERC20(self.token0).transfer(recipient, amount0)
    assert ok0, "token0 transfer failed"
    ok1: bool = extcall IERC20(self.token1).transfer(recipient, amount1)
    assert ok1, "token1 transfer failed"

    log Transfer(sender=msg.sender, receiver=empty(address), value=liquidity)
    log LiquidityRemoved(provider=msg.sender, recipient=recipient, amount0=amount0, amount1=amount1, liquidity=liquidity)
    log Sync(reserve0=self.reserve0, reserve1=self.reserve1)
    return (amount0, amount1)


@external
@nonreentrant
def swap(
    token_in: address,
    amount_in: uint256,
    min_amount_out: uint256,
    recipient: address
) -> uint256:
    """
    @notice Swap exact amount_in of token_in for at least min_amount_out of the paired token.
    @dev Enforces 0.30% fee, constant-product invariant k_after >= k_before, slippage guard,
         and strict balance-delta verification rejecting fee-on-transfer tokens.
    @param token_in Address of input token (must be token0 or token1).
    @param amount_in Exact input token amount pulled from msg.sender.
    @param min_amount_out Minimum acceptable output amount (slippage protection).
    @param recipient Non-zero destination address receiving output tokens.
    @return uint256 Actual output token amount transferred to recipient.
    """
    assert not self.paused, "Pool paused"
    assert recipient != empty(address) and recipient != self, "Invalid recipient"
    assert token_in == self.token0 or token_in == self.token1, "Invalid input token"
    assert amount_in > 0, "Zero input amount"

    is_t0: bool = token_in == self.token0
    r_in: uint256 = self.reserve0 if is_t0 else self.reserve1
    r_out: uint256 = self.reserve1 if is_t0 else self.reserve0
    token_out: address = self.token1 if is_t0 else self.token0

    amount_out: uint256 = self._quote_out(amount_in, r_in, r_out)
    assert amount_out >= min_amount_out, "Slippage: output below min_amount_out"
    assert amount_out > 0 and amount_out < r_out, "Insufficient output liquidity"

    k_before: uint256 = r_in * r_out
    new_r_in: uint256 = r_in + amount_in
    new_r_out: uint256 = r_out - amount_out
    assert new_r_in * new_r_out >= k_before, "Invariant k violation"

    if is_t0:
        self.reserve0 = new_r_in
        self.reserve1 = new_r_out
    else:
        self.reserve1 = new_r_in
        self.reserve0 = new_r_out

    # Explicit runtime Fee-on-Transfer guard: verify exact balance delta received
    bal_in_before: uint256 = staticcall IERC20(token_in).balanceOf(self)
    ok_in: bool = extcall IERC20(token_in).transferFrom(msg.sender, self, amount_in)
    assert ok_in, "token_in transferFrom failed"
    bal_in_after: uint256 = staticcall IERC20(token_in).balanceOf(self)
    assert bal_in_after >= bal_in_before and bal_in_after - bal_in_before == amount_in, "Fee-on-transfer token unsupported"

    ok_out: bool = extcall IERC20(token_out).transfer(recipient, amount_out)
    assert ok_out, "token_out transfer failed"

    log Swap(sender=msg.sender, recipient=recipient, tokenIn=token_in, amountIn=amount_in, amountOut=amount_out)
    log Sync(reserve0=self.reserve0, reserve1=self.reserve1)
    return amount_out


# ==================== GOVERNANCE & STRAY RECOVERY ====================

@external
def toggle_pause():
    """
    @notice Emergency circuit breaker halting swaps and deposits; remove_liquidity ALWAYS stays open.
    @dev Restricted to owner (recommended 3-of-5 Safe Multisig).
    """
    assert msg.sender == self.owner, "Only owner"
    self.paused = not self.paused
    log PoolPauseToggled(paused=self.paused)


@external
def propose_owner(new_owner: address):
    """
    @notice Step 1 of 2-step ownership transfer.
    @param new_owner Candidate Safe Multisig or governance address.
    """
    assert msg.sender == self.owner, "Only owner"
    assert new_owner != empty(address), "Zero address"
    self.pending_owner = new_owner
    log OwnerProposed(currentOwner=self.owner, pendingOwner=new_owner)


@external
def accept_owner():
    """@notice Step 2 of 2-step ownership transfer; must be called by pending_owner."""
    assert msg.sender == self.pending_owner, "Only pending owner"
    old_owner: address = self.owner
    self.owner = msg.sender
    self.pending_owner = empty(address)
    log OwnerTransferred(previousOwner=old_owner, newOwner=msg.sender)


@external
@nonreentrant
def recover_stray_token(token: address, to: address, amount: uint256):
    """
    @notice Recover unrelated ERC-20 tokens sent accidentally to the pool.
    @dev Strictly forbids touching token0 or token1 pool reserves.
    @param token Unrelated ERC-20 token address (must not be token0 or token1).
    @param to Non-zero recovery destination address.
    @param amount Amount of stray token to recover.
    """
    assert msg.sender == self.owner, "Only owner"
    assert token != self.token0 and token != self.token1, "Cannot recover pool reserve token"
    assert token != empty(address) and to != empty(address), "Zero address"
    ok: bool = extcall IERC20(token).transfer(to, amount)
    assert ok, "Recovery transfer failed"
