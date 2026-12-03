# pragma version ^0.4.3
"""
@title WargaSwap AMM Pool (Constant-Product x * y = k)
@license MIT
@notice Constant-product Automated Market Maker pool with 0.30% LP swap fee,
        slippage protection, minimum-liquidity inflation guard, and @nonreentrant safety.
@dev File retained as WargaSwapV3Pool.vy for backwards link compatibility; implements a
     battle-tested x * y = k invariant (not concentrated-liquidity ticks) for minimal attack surface.
"""

from ethereum.ercs import IERC20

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

FEE_BPS: public(constant(uint256)) = 30        # 0.30% LP swap fee
BPS_DENOM: public(constant(uint256)) = 10_000
MINIMUM_LIQUIDITY: public(constant(uint256)) = 1000

token0: public(address)
token1: public(address)
reserve0: public(uint256)
reserve1: public(uint256)

total_supply: public(uint256)
lp_balance: public(HashMap[address, uint256])
owner: public(address)
pending_owner: public(address)
paused: public(bool)


@deploy
def __init__(_token0: address, _token1: address):
    assert _token0 != empty(address) and _token1 != empty(address), "Zero token address"
    assert _token0 != _token1, "Identical token addresses"
    self.token0 = _token0
    self.token1 = _token1
    self.owner = msg.sender
    self.paused = False


@external
@view
def get_reserves() -> (uint256, uint256):
    return (self.reserve0, self.reserve1)


@internal
@pure
def _quote_out(amount_in: uint256, reserve_in: uint256, reserve_out: uint256) -> uint256:
    assert amount_in > 0, "Zero input amount"
    assert reserve_in > 0 and reserve_out > 0, "Insufficient pool liquidity"
    amount_in_with_fee: uint256 = amount_in * (BPS_DENOM - FEE_BPS)
    numerator: uint256 = amount_in_with_fee * reserve_out
    denominator: uint256 = (reserve_in * BPS_DENOM) + amount_in_with_fee
    return numerator // denominator


@external
@view
def get_amount_out(token_in: address, amount_in: uint256) -> uint256:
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

    assert amount0 >= amount0_min and amount1 >= amount1_min, "Slippage limit exceeded"

    liquidity: uint256 = 0
    if self.total_supply == 0:
        root_k: uint256 = isqrt(amount0 * amount1)
        assert root_k > MINIMUM_LIQUIDITY, "Initial liquidity too low"
        # Permanently lock MINIMUM_LIQUIDITY to prevent first-depositor share inflation
        self.lp_balance[empty(address)] = MINIMUM_LIQUIDITY
        self.total_supply = root_k
        liquidity = root_k - MINIMUM_LIQUIDITY
    else:
        liq0: uint256 = (amount0 * self.total_supply) // r0
        liq1: uint256 = (amount1 * self.total_supply) // r1
        liquidity = min(liq0, liq1)
        assert liquidity > 0, "Insufficient liquidity minted"
        self.total_supply += liquidity

    self.lp_balance[recipient] += liquidity
    self.reserve0 = r0 + amount0
    self.reserve1 = r1 + amount1

    ok0: bool = extcall IERC20(self.token0).transferFrom(msg.sender, self, amount0)
    assert ok0, "token0 transferFrom failed"
    ok1: bool = extcall IERC20(self.token1).transferFrom(msg.sender, self, amount1)
    assert ok1, "token1 transferFrom failed"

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
    assert recipient != empty(address) and recipient != self, "Invalid recipient"
    assert liquidity > 0, "Zero liquidity"
    assert self.lp_balance[msg.sender] >= liquidity, "Insufficient LP balance"
    assert self.total_supply > 0, "Empty pool"

    amount0: uint256 = (liquidity * self.reserve0) // self.total_supply
    amount1: uint256 = (liquidity * self.reserve1) // self.total_supply
    assert amount0 >= amount0_min and amount1 >= amount1_min, "Slippage: output below minimum"
    assert amount0 > 0 and amount1 > 0, "Zero output amount"

    # Effects before external interactions (CEI)
    self.lp_balance[msg.sender] -= liquidity
    self.total_supply -= liquidity
    self.reserve0 -= amount0
    self.reserve1 -= amount1

    ok0: bool = extcall IERC20(self.token0).transfer(recipient, amount0)
    assert ok0, "token0 transfer failed"
    ok1: bool = extcall IERC20(self.token1).transfer(recipient, amount1)
    assert ok1, "token1 transfer failed"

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
    assert not self.paused, "Pool paused"
    assert recipient != empty(address) and recipient != self, "Invalid recipient"
    assert token_in == self.token0 or token_in == self.token1, "Invalid input token"
    assert amount_in > 0, "Zero input amount"

    is_token0: bool = token_in == self.token0
    reserve_in: uint256 = self.reserve0 if is_token0 else self.reserve1
    reserve_out: uint256 = self.reserve1 if is_token0 else self.reserve0
    token_out: address = self.token1 if is_token0 else self.token0

    amount_out: uint256 = self._quote_out(amount_in, reserve_in, reserve_out)
    assert amount_out >= min_amount_out, "Slippage: amount_out below min_amount_out"
    assert amount_out < reserve_out, "Insufficient output reserve"

    new_reserve_in: uint256 = reserve_in + amount_in
    new_reserve_out: uint256 = reserve_out - amount_out
    assert new_reserve_in * new_reserve_out >= reserve_in * reserve_out, "Invariant k violated"

    if is_token0:
        self.reserve0 = new_reserve_in
        self.reserve1 = new_reserve_out
    else:
        self.reserve1 = new_reserve_in
        self.reserve0 = new_reserve_out

    ok_in: bool = extcall IERC20(token_in).transferFrom(msg.sender, self, amount_in)
    assert ok_in, "Input token transferFrom failed"
    ok_out: bool = extcall IERC20(token_out).transfer(recipient, amount_out)
    assert ok_out, "Output token transfer failed"

    log Swap(sender=msg.sender, recipient=recipient, tokenIn=token_in, amountIn=amount_in, amountOut=amount_out)
    log Sync(reserve0=self.reserve0, reserve1=self.reserve1)
    return amount_out


@external
def toggle_pause():
    """Emergency circuit breaker halting swaps/deposits; remove_liquidity ALWAYS stays open."""
    assert msg.sender == self.owner, "Only owner"
    self.paused = not self.paused
    log PoolPauseToggled(paused=self.paused)


@external
def propose_owner(new_owner: address):
    assert msg.sender == self.owner, "Only owner"
    assert new_owner != empty(address), "Zero address"
    self.pending_owner = new_owner
    log OwnerProposed(currentOwner=self.owner, pendingOwner=new_owner)


@external
def accept_owner():
    assert msg.sender == self.pending_owner, "Only pending owner"
    old_owner: address = self.owner
    self.owner = msg.sender
    self.pending_owner = empty(address)
    log OwnerTransferred(previousOwner=old_owner, newOwner=msg.sender)


@external
@nonreentrant
def recover_stray_token(token: address, to: address, amount: uint256):
    """Recover unrelated tokens sent accidentally; strictly forbids touching pool reserves."""
    assert msg.sender == self.owner, "Only owner"
    assert token != self.token0 and token != self.token1, "Cannot recover pool reserve token"
    assert token != empty(address) and to != empty(address), "Zero address"
    ok: bool = extcall IERC20(token).transfer(to, amount)
    assert ok, "Recovery transfer failed"
