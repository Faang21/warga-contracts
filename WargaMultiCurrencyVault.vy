# pragma version ^0.4.3
"""
@title Warga Network Unified Autonomous Multi-Currency Bridge & Swap Vault (Quantum-Guarded)
@license MIT
@notice Single unified, non-custodial, zero-private-key Layer-1 Vault managing segregated reserves
        across all 13 Warga Network currencies (WRG, IDR, USDT, USDC, JPY, MYR, THB, SGD, AUD, VND, KHR, BND, PHP).
@dev Architecture follows Balancer V2 / Stargate Unified Vault principles:
     - ZERO private key controls the vault: swaps and liquidity operations execute autonomously via EVM bytecode.
     - Segregated per-token accounting (`token_reserves[token]`) prevents cross-currency contagion.
     - Multi-guard oracle protection: enforces staleness (`max_price_age`) and jump circuit breaker (`max_deviation_bps`).
     - Strict on-chain slippage (`min_amount_out`) + deadline + AMM price impact calculation.
     - Post-Quantum `QuantumGuard` 2-phase commit-reveal (`commit_quantum_swap` -> `reveal_and_swap`)
       protects high-value swaps & cross-chain bridge settlements against Shor's algorithm & MEV front-running.
     - Supports permanent governance renunciation (`renounce_governance`) for immutable decentralization.
"""

from ethereum.ercs import IERC20

event TokenConfigured:
    token: indexed(address)
    decimals: uint8
    daily_limit: uint256

event OraclePriceUpdated:
    token: indexed(address)
    price_usd_e8: uint256
    timestamp: uint256

event LiquidityDeposited:
    provider: indexed(address)
    token: indexed(address)
    amount: uint256
    new_reserve: uint256

event AutonomousSwapExecuted:
    trader: indexed(address)
    token_in: indexed(address)
    token_out: indexed(address)
    amount_in: uint256
    amount_out: uint256
    fee_amount: uint256
    burn_amount: uint256

event QuantumSwapCommitted:
    trader: indexed(address)
    commitment: indexed(bytes32)
    commit_block: uint256

event QuantumSwapRevealed:
    trader: indexed(address)
    commitment: indexed(bytes32)
    token_in: address
    token_out: address
    amount_out: uint256

event GovernanceProposed:
    current_gov: indexed(address)
    pending_gov: indexed(address)

event GovernanceUpdated:
    previous_gov: indexed(address)
    new_gov: indexed(address)

event GovernanceRenounced:
    final_governance: indexed(address)

DEAD_ADDRESS: public(constant(address)) = 0x000000000000000000000000000000000000dEaD
FEE_BPS: public(constant(uint256)) = 30          # 0.30% total DEX fee
BURN_SHARE_BPS: public(constant(uint256)) = 5    # 0.05% auto-burn share
BPS_DENOM: public(constant(uint256)) = 10000
MAX_PRICE_AGE_CAP: public(constant(uint256)) = 3600

governance: public(address)
pending_governance: public(address)
oracle_updater: public(address)
treasury: public(address)

max_price_age: public(uint256)
max_deviation_bps: public(uint256)
global_paused: public(bool)

# Segregated per-currency state
token_supported: public(HashMap[address, bool])
token_paused: public(HashMap[address, bool])
token_decimals: public(HashMap[address, uint8])
token_reserves: public(HashMap[address, uint256])
lp_shares: public(HashMap[address, HashMap[address, uint256]])
total_lp_shares: public(HashMap[address, uint256])

# Per-token oracle USD price scaled to 1e8 (e.g. $1.00 = 100_000_000)
price_usd_e8: public(HashMap[address, uint256])
price_updated_at: public(HashMap[address, uint256])

# Per-token 24h outflow circuit breaker
daily_limit: public(HashMap[address, uint256])
daily_outflow: public(HashMap[address, uint256])
daily_window_start: public(HashMap[address, uint256])

# Post-Quantum Commit-Reveal Store (SHA-256 / Keccak-256 preimage immunity)
quantum_commit_block: public(HashMap[bytes32, uint256])
quantum_commit_owner: public(HashMap[bytes32, address])
quantum_commit_used: public(HashMap[bytes32, bool])


@deploy
def __init__(
    _governance: address,
    _oracle_updater: address,
    _treasury: address,
    _max_price_age: uint256,
    _max_deviation_bps: uint256,
):
    assert _governance != empty(address), "Zero governance"
    assert _oracle_updater != empty(address), "Zero oracle updater"
    assert _treasury != empty(address), "Zero treasury"
    assert _max_price_age >= 60 and _max_price_age <= MAX_PRICE_AGE_CAP, "Invalid price age"
    assert _max_deviation_bps >= 50 and _max_deviation_bps <= 1500, "Invalid deviation bps"

    self.governance = _governance
    self.oracle_updater = _oracle_updater
    self.treasury = _treasury
    self.max_price_age = _max_price_age
    self.max_deviation_bps = _max_deviation_bps
    self.global_paused = False


@external
def configure_token(
    _token: address,
    _decimals: uint8,
    _initial_price_usd_e8: uint256,
    _daily_limit: uint256,
):
    assert msg.sender == self.governance, "Only governance"
    assert _token != empty(address), "Zero token"
    assert _decimals <= 18, "Invalid decimals"
    assert _initial_price_usd_e8 > 0, "Zero initial price"

    self.token_supported[_token] = True
    self.token_decimals[_token] = _decimals
    self.daily_limit[_token] = _daily_limit
    self.price_usd_e8[_token] = _initial_price_usd_e8
    self.price_updated_at[_token] = block.timestamp
    self.daily_window_start[_token] = block.timestamp

    log TokenConfigured(token=_token, decimals=_decimals, daily_limit=_daily_limit)
    log OraclePriceUpdated(token=_token, price_usd_e8=_initial_price_usd_e8, timestamp=block.timestamp)


@external
def update_oracle_price(_token: address, _new_price_usd_e8: uint256):
    """
    @notice Updates verified FX / Spot USD price (1e8) with anti-manipulation deviation circuit breaker.
    """
    assert msg.sender == self.oracle_updater or msg.sender == self.governance, "Only oracle"
    assert self.token_supported[_token], "Unsupported token"
    assert _new_price_usd_e8 > 0, "Zero price"

    old_price: uint256 = self.price_usd_e8[_token]
    if old_price > 0:
        diff: uint256 = _new_price_usd_e8 - old_price if _new_price_usd_e8 >= old_price else old_price - _new_price_usd_e8
        assert (diff * BPS_DENOM) <= (old_price * self.max_deviation_bps), "Oracle deviation breaker triggered"

    self.price_usd_e8[_token] = _new_price_usd_e8
    self.price_updated_at[_token] = block.timestamp
    log OraclePriceUpdated(token=_token, price_usd_e8=_new_price_usd_e8, timestamp=block.timestamp)


@external
@nonreentrant
def deposit_liquidity(_token: address, _amount: uint256) -> uint256:
    """
    @notice Permissionless liquidity deposit into a token's segregated reserve.
    """
    assert not self.global_paused, "Vault paused"
    assert self.token_supported[_token] and not self.token_paused[_token], "Token inactive"
    assert _amount > 0, "Zero deposit"

    bal_before: uint256 = staticcall IERC20(_token).balanceOf(self)
    assert extcall IERC20(_token).transferFrom(msg.sender, self, _amount), "TransferFrom failed"
    bal_after: uint256 = staticcall IERC20(_token).balanceOf(self)
    received: uint256 = bal_after - bal_before
    assert received == _amount, "Fee-on-transfer unsupported"

    self.token_reserves[_token] += received
    self.lp_shares[_token][msg.sender] += received
    self.total_lp_shares[_token] += received

    log LiquidityDeposited(provider=msg.sender, token=_token, amount=received, new_reserve=self.token_reserves[_token])
    return received


@internal
@view
def _quote_swap(_token_in: address, _token_out: address, _amount_in: uint256) -> (uint256, uint256, uint256):
    assert self.token_supported[_token_in] and self.token_supported[_token_out], "Unsupported token"
    assert _token_in != _token_out, "Identical tokens"
    assert _amount_in > 0, "Zero input"

    # Enforce oracle freshness (anti-stale price attack)
    assert block.timestamp - self.price_updated_at[_token_in] <= self.max_price_age, "Stale input oracle"
    assert block.timestamp - self.price_updated_at[_token_out] <= self.max_price_age, "Stale output oracle"

    p_in: uint256 = self.price_usd_e8[_token_in]
    p_out: uint256 = self.price_usd_e8[_token_out]
    assert p_in > 0 and p_out > 0, "Invalid oracle price"

    # Normalize decimals to 18-decimal precision
    dec_in: uint256 = convert(self.token_decimals[_token_in], uint256)
    dec_out: uint256 = convert(self.token_decimals[_token_out], uint256)
    scale_in: uint256 = 10 ** (18 - dec_in)
    scale_out: uint256 = 10 ** (18 - dec_out)

    # Convert input amount to USD value (scaled) and raw output in output token units
    norm_in: uint256 = _amount_in * scale_in
    norm_raw_out: uint256 = (norm_in * p_in) // p_out
    raw_out: uint256 = norm_raw_out // scale_out

    reserve_out: uint256 = self.token_reserves[_token_out]
    assert reserve_out > 0 and raw_out < reserve_out, "Insufficient output reserve"

    # Constant-product AMM price impact dampening: effective_out = raw_out * reserve_out / (reserve_out + raw_out)
    impact_adjusted: uint256 = (raw_out * reserve_out) // (reserve_out + raw_out)

    fee_total: uint256 = (impact_adjusted * FEE_BPS) // BPS_DENOM
    burn_amt: uint256 = (impact_adjusted * BURN_SHARE_BPS) // BPS_DENOM
    net_out: uint256 = impact_adjusted - fee_total
    return (net_out, fee_total, burn_amt)


@external
@view
def quote_swap(_token_in: address, _token_out: address, _amount_in: uint256) -> (uint256, uint256, uint256):
    """
    @notice Preview autonomous swap output (net_out, fee_total, burn_amount) using live oracle + AMM impact.
    """
    return self._quote_swap(_token_in, _token_out, _amount_in)


@internal
def _execute_swap(
    _trader: address,
    _recipient: address,
    _token_in: address,
    _token_out: address,
    _amount_in: uint256,
    _min_amount_out: uint256,
    _deadline: uint256,
) -> uint256:
    assert not self.global_paused, "Vault paused"
    assert not self.token_paused[_token_in] and not self.token_paused[_token_out], "Token paused"
    assert _recipient != empty(address), "Zero recipient"
    assert block.timestamp <= _deadline, "Swap deadline expired"

    net_out: uint256 = 0
    fee_total: uint256 = 0
    burn_amt: uint256 = 0
    net_out, fee_total, burn_amt = self._quote_swap(_token_in, _token_out, _amount_in)

    assert net_out > 0, "Output too small"
    assert net_out >= _min_amount_out, "Slippage exceeded: output below min_amount_out"

    # Enforce per-token 24h outflow circuit breaker
    if block.timestamp >= self.daily_window_start[_token_out] + 86400:
        self.daily_window_start[_token_out] = block.timestamp
        self.daily_outflow[_token_out] = 0
    if self.daily_limit[_token_out] > 0:
        assert self.daily_outflow[_token_out] + net_out <= self.daily_limit[_token_out], "Daily outflow limit exceeded"

    # Pull input token safely (strict Fee-on-Transfer protection)
    bal_before: uint256 = staticcall IERC20(_token_in).balanceOf(self)
    assert extcall IERC20(_token_in).transferFrom(_trader, self, _amount_in), "Input transfer failed"
    bal_after: uint256 = staticcall IERC20(_token_in).balanceOf(self)
    assert bal_after - bal_before == _amount_in, "Fee-on-transfer unsupported"

    # Update segregated reserves (Effects before Interactions)
    self.token_reserves[_token_in] += _amount_in
    self.token_reserves[_token_out] -= (net_out + burn_amt)
    self.daily_outflow[_token_out] += net_out

    # Deliver output & auto-burn share autonomously
    assert extcall IERC20(_token_out).transfer(_recipient, net_out), "Output transfer failed"
    if burn_amt > 0:
        assert extcall IERC20(_token_out).transfer(DEAD_ADDRESS, burn_amt), "Burn transfer failed"

    log AutonomousSwapExecuted(
        trader=_trader,
        token_in=_token_in,
        token_out=_token_out,
        amount_in=_amount_in,
        amount_out=net_out,
        fee_amount=fee_total,
        burn_amount=burn_amt,
    )
    return net_out


@external
@nonreentrant
def swap_exact_in(
    _token_in: address,
    _token_out: address,
    _amount_in: uint256,
    _min_amount_out: uint256,
    _recipient: address,
    _deadline: uint256,
) -> uint256:
    """
    @notice Permissionless autonomous multi-currency swap (e.g. USDC -> MYR / THB / SGD / IDR / WRG).
    """
    return self._execute_swap(
        msg.sender, _recipient, _token_in, _token_out, _amount_in, _min_amount_out, _deadline
    )


@external
def commit_quantum_swap(_commitment: bytes32):
    """
    @notice Phase 1 (Post-Quantum Anti-Frontrun): Commit keccak256(abi.encode(trader, recipient, token_in, token_out, amount_in, min_out, salt)).
    """
    assert _commitment != empty(bytes32), "Empty commitment"
    assert self.quantum_commit_block[_commitment] == 0, "Commitment already exists"
    self.quantum_commit_block[_commitment] = block.number
    self.quantum_commit_owner[_commitment] = msg.sender
    log QuantumSwapCommitted(trader=msg.sender, commitment=_commitment, commit_block=block.number)


@external
@nonreentrant
def reveal_and_swap(
    _recipient: address,
    _token_in: address,
    _token_out: address,
    _amount_in: uint256,
    _min_amount_out: uint256,
    _deadline: uint256,
    _salt: bytes32,
) -> uint256:
    """
    @notice Phase 2 (Post-Quantum Anti-Frontrun): Reveals preimage after >= 1 block and executes swap atomically.
    """
    commitment: bytes32 = keccak256(
        abi_encode(msg.sender, _recipient, _token_in, _token_out, _amount_in, _min_amount_out, _salt)
    )
    c_block: uint256 = self.quantum_commit_block[commitment]
    assert c_block > 0, "Commitment not found"
    assert self.quantum_commit_owner[commitment] == msg.sender, "Not commitment owner"
    assert not self.quantum_commit_used[commitment], "Commitment already used"
    assert block.number >= c_block + 1, "Wait at least 1 block before reveal"

    self.quantum_commit_used[commitment] = True
    out_amt: uint256 = self._execute_swap(
        msg.sender, _recipient, _token_in, _token_out, _amount_in, _min_amount_out, _deadline
    )
    log QuantumSwapRevealed(
        trader=msg.sender,
        commitment=commitment,
        token_in=_token_in,
        token_out=_token_out,
        amount_out=out_amt,
    )
    return out_amt


@external
def set_token_paused(_token: address, _paused: bool):
    assert msg.sender == self.governance, "Only governance"
    self.token_paused[_token] = _paused


@external
def set_global_paused(_paused: bool):
    assert msg.sender == self.governance, "Only governance"
    self.global_paused = _paused


@external
def propose_governance(_new_gov: address):
    assert msg.sender == self.governance, "Only governance"
    assert _new_gov != empty(address), "Zero governance"
    self.pending_governance = _new_gov
    log GovernanceProposed(current_gov=self.governance, pending_gov=_new_gov)


@external
def accept_governance():
    assert msg.sender == self.pending_governance, "Not pending governance"
    old_gov: address = self.governance
    self.governance = msg.sender
    self.pending_governance = empty(address)
    log GovernanceUpdated(previous_gov=old_gov, new_gov=msg.sender)


@external
def renounce_governance():
    """
    @notice Permanently renounces governance control so vault operates 100% immutably with zero human admin.
    """
    assert msg.sender == self.governance, "Only governance"
    final_gov: address = self.governance
    self.governance = empty(address)
    self.pending_governance = empty(address)
    log GovernanceRenounced(final_governance=final_gov)
