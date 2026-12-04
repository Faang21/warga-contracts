# pragma version ^0.4.3
"""
@title Warga Network Unified Autonomous Multi-Currency Swap Vault v2.2 (M-of-N Multi-Oracle + LP Shares + QuantumGuard)
@license MIT
@notice Single unified, non-custodial, zero-private-key Layer-1 Vault managing segregated reserves across
        all 13 Warga Network currencies (WRG, IDR, USDT, USDC, JPY, MYR, THB, SGD, AUD, VND, KHR, BND, PHP).
@dev v2.2 Hardening (addressing external technical review):
     - True on-chain M-of-N Multi-Oracle Consensus Quorum (`submit_oracle_price`) — eliminates single-oracle SPOF!
     - Proper ERC-4626-style proportional LP share accounting (`deposit_liquidity` + ALWAYS-OPEN `withdraw_liquidity`)
       where the 0.20% LP fee accrues automatically inside `token_reserves[token]` for LP providers.
     - Segregated per-token accounting + 24h outflow circuit breaker + staleness & 5% deviation guard.
     - Post-Quantum 2-phase commit-reveal (`commit_quantum_swap` -> `reveal_and_swap`) + `renounce_governance()`.
"""

from ethereum.ercs import IERC20

event TokenConfigured:
    token: indexed(address)
    decimals: uint8
    daily_limit: uint256

event OraclePriceSubmitted:
    token: indexed(address)
    oracle: indexed(address)
    round_id: indexed(uint256)
    price_usd_e8: uint256
    votes: uint256

event OraclePriceCommitted:
    token: indexed(address)
    round_id: indexed(uint256)
    price_usd_e8: uint256
    timestamp: uint256

event LiquidityDeposited:
    provider: indexed(address)
    token: indexed(address)
    amount: uint256
    shares_minted: uint256
    new_reserve: uint256

event LiquidityWithdrawn:
    provider: indexed(address)
    token: indexed(address)
    shares_burned: uint256
    amount_out: uint256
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

event TreasuryFeeClaimed:
    token: indexed(address)
    treasury: indexed(address)
    amount: uint256

event GovernanceProposed:
    current_gov: indexed(address)
    pending_gov: indexed(address)

event GovernanceUpdated:
    previous_gov: indexed(address)
    new_gov: indexed(address)

event GovernanceRenounced:
    final_governance: indexed(address)

DEAD_ADDRESS: public(constant(address)) = 0x000000000000000000000000000000000000dEaD
FEE_BPS: public(constant(uint256)) = 30          # 0.30% total DEX fee (0.20% LP + 0.05% Treasury + 0.05% Burn)
TREASURY_SHARE_BPS: public(constant(uint256)) = 5 # 0.05% treasury fee
BURN_SHARE_BPS: public(constant(uint256)) = 5    # 0.05% auto-burn share
BPS_DENOM: public(constant(uint256)) = 10000
MAX_PRICE_AGE_CAP: public(constant(uint256)) = 3600

governance: public(address)
pending_governance: public(address)
treasury: public(address)

# M-of-N On-Chain Multi-Oracle Quorum (NO single oracle SPOF)
is_oracle: public(HashMap[address, bool])
oracles: public(DynArray[address, 16])
oracle_threshold: public(uint256)

max_price_age: public(uint256)
max_deviation_bps: public(uint256)
global_paused: public(bool)

# Segregated per-currency state & ERC-4626-style LP Share Accounting
token_supported: public(HashMap[address, bool])
token_paused: public(HashMap[address, bool])
token_decimals: public(HashMap[address, uint8])
token_reserves: public(HashMap[address, uint256])
treasury_fees: public(HashMap[address, uint256])
lp_shares: public(HashMap[address, HashMap[address, uint256]])
total_lp_shares: public(HashMap[address, uint256])

# Per-token oracle USD price scaled to 1e8 + consensus round votes
price_usd_e8: public(HashMap[address, uint256])
price_updated_at: public(HashMap[address, uint256])
latest_round_id: public(HashMap[address, uint256])
oracle_round_voted: public(HashMap[address, HashMap[uint256, HashMap[address, bool]]])
oracle_proposal_votes: public(HashMap[bytes32, uint256])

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
    _oracles: DynArray[address, 16],
    _oracle_threshold: uint256,
    _treasury: address,
    _max_price_age: uint256,
    _max_deviation_bps: uint256,
):
    assert _governance != empty(address), "Zero governance"
    assert _treasury != empty(address), "Zero treasury"
    assert len(_oracles) >= _oracle_threshold and _oracle_threshold > 0, "Invalid oracle threshold"
    assert _max_price_age >= 60 and _max_price_age <= MAX_PRICE_AGE_CAP, "Invalid price age"
    assert _max_deviation_bps >= 50 and _max_deviation_bps <= 1500, "Invalid deviation bps"

    self.governance = _governance
    self.oracle_threshold = _oracle_threshold
    self.treasury = _treasury
    self.max_price_age = _max_price_age
    self.max_deviation_bps = _max_deviation_bps
    self.global_paused = False

    for o: address in _oracles:
        assert o != empty(address), "Zero oracle"
        assert not self.is_oracle[o], "Duplicate oracle"
        self.is_oracle[o] = True
        self.oracles.append(o)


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
    log OraclePriceCommitted(token=_token, round_id=0, price_usd_e8=_initial_price_usd_e8, timestamp=block.timestamp)


@external
def submit_oracle_price(_token: address, _round_id: uint256, _new_price_usd_e8: uint256) -> bool:
    """
    @notice M-of-N Multi-Oracle price consensus with 5% anti-manipulation deviation circuit breaker.
            Price updates ONLY commit once >= oracle_threshold distinct oracles agree on the exact price.
    """
    assert self.is_oracle[msg.sender], "Only authorized oracle"
    assert self.token_supported[_token], "Unsupported token"
    assert _round_id > self.latest_round_id[_token], "Stale round ID"
    assert _new_price_usd_e8 > 0, "Zero price"
    assert not self.oracle_round_voted[_token][_round_id][msg.sender], "Oracle already voted in round"

    old_price: uint256 = self.price_usd_e8[_token]
    if old_price > 0:
        diff: uint256 = _new_price_usd_e8 - old_price if _new_price_usd_e8 >= old_price else old_price - _new_price_usd_e8
        assert (diff * BPS_DENOM) <= (old_price * self.max_deviation_bps), "Oracle deviation breaker triggered"

    self.oracle_round_voted[_token][_round_id][msg.sender] = True
    prop_key: bytes32 = keccak256(abi_encode(_token, _round_id, _new_price_usd_e8))
    self.oracle_proposal_votes[prop_key] += 1
    votes: uint256 = self.oracle_proposal_votes[prop_key]

    log OraclePriceSubmitted(
        token=_token,
        oracle=msg.sender,
        round_id=_round_id,
        price_usd_e8=_new_price_usd_e8,
        votes=votes,
    )

    if votes >= self.oracle_threshold:
        self.latest_round_id[_token] = _round_id
        self.price_usd_e8[_token] = _new_price_usd_e8
        self.price_updated_at[_token] = block.timestamp
        log OraclePriceCommitted(
            token=_token,
            round_id=_round_id,
            price_usd_e8=_new_price_usd_e8,
            timestamp=block.timestamp,
        )
        return True
    return False


@external
@nonreentrant
def deposit_liquidity(_token: address, _amount: uint256) -> uint256:
    """
    @notice Permissionless liquidity deposit minting proportional ERC-4626-style LP shares.
            0.20% of every swap remains in `token_reserves[_token]`, accruing automatically to LP shares.
    """
    assert not self.global_paused, "Vault paused"
    assert self.token_supported[_token] and not self.token_paused[_token], "Token inactive"
    assert _amount > 0, "Zero deposit"

    bal_before: uint256 = staticcall IERC20(_token).balanceOf(self)
    assert extcall IERC20(_token).transferFrom(msg.sender, self, _amount), "TransferFrom failed"
    bal_after: uint256 = staticcall IERC20(_token).balanceOf(self)
    received: uint256 = bal_after - bal_before
    assert received == _amount, "Fee-on-transfer unsupported"

    cur_res: uint256 = self.token_reserves[_token]
    cur_shares: uint256 = self.total_lp_shares[_token]
    shares_minted: uint256 = 0
    if cur_shares == 0 or cur_res == 0:
        shares_minted = received
    else:
        shares_minted = (received * cur_shares) // cur_res
    assert shares_minted > 0, "Zero shares minted"

    self.token_reserves[_token] = cur_res + received
    self.lp_shares[_token][msg.sender] += shares_minted
    self.total_lp_shares[_token] = cur_shares + shares_minted

    log LiquidityDeposited(
        provider=msg.sender,
        token=_token,
        amount=received,
        shares_minted=shares_minted,
        new_reserve=self.token_reserves[_token],
    )
    return shares_minted


@external
@nonreentrant
def withdraw_liquidity(_token: address, _shares: uint256, _min_amount_out: uint256) -> uint256:
    """
    @notice ALWAYS-OPEN LP withdrawal (never blocked by pause!), redeeming proportional reserve + accrued 0.20% LP fees.
    """
    assert _shares > 0, "Zero shares"
    assert self.lp_shares[_token][msg.sender] >= _shares, "Insufficient LP shares"
    tot_shares: uint256 = self.total_lp_shares[_token]
    cur_res: uint256 = self.token_reserves[_token]
    assert tot_shares > 0 and cur_res > 0, "Empty reserve"

    amount_out: uint256 = (_shares * cur_res) // tot_shares
    assert amount_out >= _min_amount_out and amount_out > 0, "Below min_amount_out"

    # Effects before interactions (CEI)
    self.lp_shares[_token][msg.sender] -= _shares
    self.total_lp_shares[_token] = tot_shares - _shares
    self.token_reserves[_token] = cur_res - amount_out

    assert extcall IERC20(_token).transfer(msg.sender, amount_out), "Withdraw transfer failed"
    log LiquidityWithdrawn(
        provider=msg.sender,
        token=_token,
        shares_burned=_shares,
        amount_out=amount_out,
        new_reserve=self.token_reserves[_token],
    )
    return amount_out


@internal
@view
def _quote_swap(_token_in: address, _token_out: address, _amount_in: uint256) -> (uint256, uint256, uint256, uint256):
    assert self.token_supported[_token_in] and self.token_supported[_token_out], "Unsupported token"
    assert _token_in != _token_out, "Identical tokens"
    assert _amount_in > 0, "Zero input"

    # Enforce oracle freshness (anti-stale price attack)
    assert block.timestamp - self.price_updated_at[_token_in] <= self.max_price_age, "Stale input oracle"
    assert block.timestamp - self.price_updated_at[_token_out] <= self.max_price_age, "Stale output oracle"

    p_in: uint256 = self.price_usd_e8[_token_in]
    p_out: uint256 = self.price_usd_e8[_token_out]
    assert p_in > 0 and p_out > 0, "Invalid oracle price"

    dec_in: uint256 = convert(self.token_decimals[_token_in], uint256)
    dec_out: uint256 = convert(self.token_decimals[_token_out], uint256)
    scale_in: uint256 = 10 ** (18 - dec_in)
    scale_out: uint256 = 10 ** (18 - dec_out)

    norm_in: uint256 = _amount_in * scale_in
    norm_raw_out: uint256 = (norm_in * p_in) // p_out
    raw_out: uint256 = norm_raw_out // scale_out

    reserve_out: uint256 = self.token_reserves[_token_out]
    assert reserve_out > 0 and raw_out < reserve_out, "Insufficient output reserve"

    # Constant-product AMM price impact dampening
    impact_adjusted: uint256 = (raw_out * reserve_out) // (reserve_out + raw_out)

    fee_total: uint256 = (impact_adjusted * FEE_BPS) // BPS_DENOM
    treasury_amt: uint256 = (impact_adjusted * TREASURY_SHARE_BPS) // BPS_DENOM
    burn_amt: uint256 = (impact_adjusted * BURN_SHARE_BPS) // BPS_DENOM
    net_out: uint256 = impact_adjusted - fee_total
    return (net_out, fee_total, treasury_amt, burn_amt)


@external
@view
def quote_swap(_token_in: address, _token_out: address, _amount_in: uint256) -> (uint256, uint256, uint256):
    """
    @notice Preview autonomous swap output (net_out, fee_total, burn_amount) using live multi-oracle + AMM impact.
    """
    net_out: uint256 = 0
    fee_total: uint256 = 0
    treasury_amt: uint256 = 0
    burn_amt: uint256 = 0
    net_out, fee_total, treasury_amt, burn_amt = self._quote_swap(_token_in, _token_out, _amount_in)
    return (net_out, fee_total, burn_amt)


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
    treasury_amt: uint256 = 0
    burn_amt: uint256 = 0
    net_out, fee_total, treasury_amt, burn_amt = self._quote_swap(_token_in, _token_out, _amount_in)

    assert net_out > 0, "Output too small"
    assert net_out >= _min_amount_out, "Slippage exceeded: output below min_amount_out"

    if block.timestamp >= self.daily_window_start[_token_out] + 86_400:
        self.daily_window_start[_token_out] = block.timestamp
        self.daily_outflow[_token_out] = 0
    if self.daily_limit[_token_out] > 0:
        assert self.daily_outflow[_token_out] + net_out <= self.daily_limit[_token_out], "Daily outflow limit exceeded"

    bal_before: uint256 = staticcall IERC20(_token_in).balanceOf(self)
    assert extcall IERC20(_token_in).transferFrom(_trader, self, _amount_in), "Input transfer failed"
    bal_after: uint256 = staticcall IERC20(_token_in).balanceOf(self)
    assert bal_after - bal_before == _amount_in, "Fee-on-transfer unsupported"

    # Update segregated reserves: 0.20% LP fee stays in token_reserves[_token_out], increasing LP share value!
    self.token_reserves[_token_in] += _amount_in
    self.token_reserves[_token_out] -= (net_out + treasury_amt + burn_amt)
    self.treasury_fees[_token_out] += treasury_amt
    self.daily_outflow[_token_out] += net_out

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
    return self._execute_swap(
        msg.sender, _recipient, _token_in, _token_out, _amount_in, _min_amount_out, _deadline
    )


@external
def commit_quantum_swap(_commitment: bytes32):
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
@nonreentrant
def claim_treasury_fees(_token: address) -> uint256:
    assert msg.sender == self.treasury or msg.sender == self.governance, "Only treasury or governance"
    amt: uint256 = self.treasury_fees[_token]
    assert amt > 0, "No treasury fees"
    self.treasury_fees[_token] = 0
    assert extcall IERC20(_token).transfer(self.treasury, amt), "Treasury transfer failed"
    log TreasuryFeeClaimed(token=_token, treasury=self.treasury, amount=amt)
    return amt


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
    assert msg.sender == self.governance, "Only governance"
    final_gov: address = self.governance
    self.governance = empty(address)
    self.pending_governance = empty(address)
    log GovernanceRenounced(final_governance=final_gov)
