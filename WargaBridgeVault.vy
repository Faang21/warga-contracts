# pragma version ^0.4.3
"""
@title Warga Network Autonomous Cross-Chain 1:1 Bridge Vault v2.3 (Anti-Smurfing Velocity Cap + M-of-N Multi-Relayer + Timelocked Unveto)
@license MIT
@notice Deployable on Arbitrum One, BNB Smart Chain, Polygon PoS, Base, Ethereum, and Warga Network L1 (882026).
        Locks canonical tokens (USDC, USDT, WRG) on source chain and autonomously releases exact 1:1 equivalent
        liquidity on destination chain with:
        - True on-chain M-of-N Multi-Relayer Quorum (eliminating single-relayer SPOF)
        - Optimistic Challenge Window + Guardian Veto for large releases (`amount >= large_release_threshold`)
        - Anti-Smurfing 1h small-release velocity cap (`small_velocity_limit`): bursts > cap auto-route to Challenge Window
        - 2-step Guardian Rotation (`propose_guardian`/`accept_guardian`) & 48h Governance Timelock Unveto (`queue_unveto`/`execute_unveto`)
        - Permanent anti-replay (`processed_deposits`), 24h daily outflow circuit breaker, Fee-on-Transfer guard
        - NIST FIPS 204 ML-DSA-65 attestation hash anchoring, 2-step governance & `renounce_governance()`
@dev Pure EVM bytecode (zero private key on vault). Non-reentrant CEI throughout.
"""

from ethereum.ercs import IERC20

struct PendingRelease:
    token: address
    recipient: address
    amount: uint256
    source_chain_id: uint256
    pqc_attestation_hash: bytes32
    attestations: uint256
    quorum_reached_at: uint256
    executed: bool
    vetoed: bool

event BridgeTokenConfigured:
    token: indexed(address)
    enabled: bool
    daily_release_limit: uint256
    large_release_threshold: uint256

event BridgeLocked:
    deposit_id: indexed(bytes32)
    token: indexed(address)
    sender: indexed(address)
    recipient: address
    amount: uint256
    source_chain_id: uint256
    target_chain_id: uint256
    nonce: uint256

event ReleaseAttested:
    deposit_id: indexed(bytes32)
    relayer: indexed(address)
    attestations: uint256
    quorum_required: uint256

event ReleaseQueuedForChallenge:
    deposit_id: indexed(bytes32)
    unlock_at: uint256

event ReleaseVetoed:
    deposit_id: indexed(bytes32)
    guardian: indexed(address)
    reason: String[128]

event BridgeReleased:
    deposit_id: indexed(bytes32)
    token: indexed(address)
    recipient: indexed(address)
    net_amount: uint256
    fee_amount: uint256
    source_chain_id: uint256
    pqc_attestation_hash: bytes32

event LiquiditySeeded:
    provider: indexed(address)
    token: indexed(address)
    amount: uint256

event GovernanceProposed:
    current_gov: indexed(address)
    pending_gov: indexed(address)

event GovernanceUpdated:
    previous_gov: indexed(address)
    new_gov: indexed(address)

event GovernanceRenounced:
    final_governance: indexed(address)

event VelocityLimitConfigured:
    token: indexed(address)
    hourly_small_limit: uint256

event GuardianProposed:
    current_guardian: indexed(address)
    pending_guardian: indexed(address)

event GuardianUpdated:
    previous_guardian: indexed(address)
    new_guardian: indexed(address)

event ReleaseUnvetoQueued:
    deposit_id: indexed(bytes32)
    eta: uint256

event ReleaseUnvetoed:
    deposit_id: indexed(bytes32)

BRIDGE_FEE_BPS: public(constant(uint256)) = 10      # 0.10% bridge relay fee
BPS_DENOM: public(constant(uint256)) = 10000
MAX_CHALLENGE_PERIOD: public(constant(uint256)) = 86_400  # Max 24h optimistic window
VELOCITY_WINDOW_SECONDS: public(constant(uint256)) = 3_600 # 1h rolling anti-smurfing velocity window
UNVETO_TIMELOCK: public(constant(uint256)) = 172_800       # 48h governance timelock to override malicious veto

governance: public(address)
pending_governance: public(address)
guardian: public(address)
pending_guardian: public(address)
fee_treasury: public(address)
paused: public(bool)

# M-of-N On-Chain Multi-Relayer Quorum (NO single relayer SPOF)
is_relayer: public(HashMap[address, bool])
relayers: public(DynArray[address, 16])
relayer_threshold: public(uint256)
challenge_period: public(uint256)

deposit_nonce: public(uint256)
token_enabled: public(HashMap[address, bool])
token_locked_balance: public(HashMap[address, uint256])
daily_release_limit: public(HashMap[address, uint256])
large_release_threshold: public(HashMap[address, uint256])
daily_released: public(HashMap[address, uint256])
daily_window_start: public(HashMap[address, uint256])

# Anti-smurfing 1h cumulative small-release velocity guard
small_velocity_limit: public(HashMap[address, uint256])
hourly_small_released: public(HashMap[address, uint256])
hourly_window_start: public(HashMap[address, uint256])

# Permanent anti-replay + optimistic release registry + governance unveto timelock
processed_deposits: public(HashMap[bytes32, bool])
release_pqc_anchor: public(HashMap[bytes32, bytes32])
pending_releases: public(HashMap[bytes32, PendingRelease])
release_attested: public(HashMap[bytes32, HashMap[address, bool]])
unveto_eta: public(HashMap[bytes32, uint256])


@deploy
def __init__(
    _governance: address,
    _guardian: address,
    _fee_treasury: address,
    _relayers: DynArray[address, 16],
    _relayer_threshold: uint256,
    _challenge_period: uint256,
):
    assert _governance != empty(address), "Zero governance"
    assert _guardian != empty(address), "Zero guardian"
    assert _fee_treasury != empty(address), "Zero treasury"
    assert len(_relayers) >= _relayer_threshold and _relayer_threshold > 0, "Invalid relayer threshold"
    assert _challenge_period <= MAX_CHALLENGE_PERIOD, "Challenge period too long"

    self.governance = _governance
    self.guardian = _guardian
    self.fee_treasury = _fee_treasury
    self.relayer_threshold = _relayer_threshold
    self.challenge_period = _challenge_period
    self.paused = False

    for r: address in _relayers:
        assert r != empty(address), "Zero relayer"
        assert not self.is_relayer[r], "Duplicate relayer"
        self.is_relayer[r] = True
        self.relayers.append(r)


@external
def configure_bridge_token(
    _token: address,
    _enabled: bool,
    _daily_release_limit: uint256,
    _large_release_threshold: uint256,
):
    assert msg.sender == self.governance, "Only governance"
    assert _token != empty(address), "Zero token"
    self.token_enabled[_token] = _enabled
    self.daily_release_limit[_token] = _daily_release_limit
    self.large_release_threshold[_token] = _large_release_threshold
    if self.daily_window_start[_token] == 0:
        self.daily_window_start[_token] = block.timestamp
    if self.hourly_window_start[_token] == 0:
        self.hourly_window_start[_token] = block.timestamp
    log BridgeTokenConfigured(
        token=_token,
        enabled=_enabled,
        daily_release_limit=_daily_release_limit,
        large_release_threshold=_large_release_threshold,
    )


@external
def configure_velocity_limit(_token: address, _hourly_small_limit: uint256):
    """
    @notice Configures the 1-hour rolling velocity cap on unchallenged small releases to stop smurfing attacks.
            When cumulative small releases exceed this cap within 1h, subsequent small releases automatically route
            into the Optimistic Challenge Window for Guardian inspection. Set 0 to disable velocity throttling.
    """
    assert msg.sender == self.governance, "Only governance"
    assert self.token_enabled[_token], "Token not enabled"
    self.small_velocity_limit[_token] = _hourly_small_limit
    if self.hourly_window_start[_token] == 0:
        self.hourly_window_start[_token] = block.timestamp
    log VelocityLimitConfigured(token=_token, hourly_small_limit=_hourly_small_limit)


@external
@nonreentrant
def seed_liquidity(_token: address, _amount: uint256):
    """
    @notice Permissionlessly seeds destination-chain vault liquidity for instant 1:1 releases.
    """
    assert not self.paused, "Bridge paused"
    assert self.token_enabled[_token], "Token not enabled"
    assert _amount > 0, "Zero amount"

    bal_before: uint256 = staticcall IERC20(_token).balanceOf(self)
    assert extcall IERC20(_token).transferFrom(msg.sender, self, _amount), "TransferFrom failed"
    bal_after: uint256 = staticcall IERC20(_token).balanceOf(self)
    assert bal_after - bal_before == _amount, "Fee-on-transfer unsupported"

    self.token_locked_balance[_token] += _amount
    log LiquiditySeeded(provider=msg.sender, token=_token, amount=_amount)


@external
@nonreentrant
def lock_for_bridge(
    _token: address,
    _amount: uint256,
    _target_chain_id: uint256,
    _recipient: address,
) -> bytes32:
    """
    @notice Locks ERC-20 tokens (e.g. 1 USDC / 1 USDT / 1 WRG) on this chain to trigger autonomous
            1:1 release on `_target_chain_id`.
    """
    assert not self.paused, "Bridge paused"
    assert self.token_enabled[_token], "Token not enabled"
    assert _amount > 0, "Zero bridge amount"
    assert _recipient != empty(address), "Zero recipient"
    assert _target_chain_id != chain.id and _target_chain_id > 0, "Invalid target chain"

    bal_before: uint256 = staticcall IERC20(_token).balanceOf(self)
    assert extcall IERC20(_token).transferFrom(msg.sender, self, _amount), "Lock transferFrom failed"
    bal_after: uint256 = staticcall IERC20(_token).balanceOf(self)
    assert bal_after - bal_before == _amount, "Fee-on-transfer unsupported"

    nonce: uint256 = self.deposit_nonce
    self.deposit_nonce = nonce + 1
    self.token_locked_balance[_token] += _amount

    deposit_id: bytes32 = keccak256(
        abi_encode(chain.id, _target_chain_id, _token, msg.sender, _recipient, _amount, nonce)
    )

    log BridgeLocked(
        deposit_id=deposit_id,
        token=_token,
        sender=msg.sender,
        recipient=_recipient,
        amount=_amount,
        source_chain_id=chain.id,
        target_chain_id=_target_chain_id,
        nonce=nonce,
    )
    return deposit_id


@internal
def _execute_release(_deposit_id: bytes32):
    pr: PendingRelease = self.pending_releases[_deposit_id]
    assert not self.paused, "Bridge paused"
    assert not pr.executed, "Already executed"
    assert not pr.vetoed, "Release vetoed"
    assert not self.processed_deposits[_deposit_id], "Deposit already processed"
    assert pr.attestations >= self.relayer_threshold, "Relayer quorum not met"
    assert self.token_locked_balance[pr.token] >= pr.amount, "Insufficient vault liquidity"

    # Enforce 24h outflow circuit breaker
    if block.timestamp >= self.daily_window_start[pr.token] + 86_400:
        self.daily_window_start[pr.token] = block.timestamp
        self.daily_released[pr.token] = 0
    if self.daily_release_limit[pr.token] > 0:
        assert self.daily_released[pr.token] + pr.amount <= self.daily_release_limit[pr.token], "Daily release cap exceeded"

    fee_amt: uint256 = (pr.amount * BRIDGE_FEE_BPS) // BPS_DENOM
    net_amt: uint256 = pr.amount - fee_amt

    # Effects before interactions (CEI)
    self.pending_releases[_deposit_id].executed = True
    self.processed_deposits[_deposit_id] = True
    self.release_pqc_anchor[_deposit_id] = pr.pqc_attestation_hash
    self.token_locked_balance[pr.token] -= pr.amount
    self.daily_released[pr.token] += pr.amount

    assert extcall IERC20(pr.token).transfer(pr.recipient, net_amt), "Recipient release failed"
    if fee_amt > 0:
        assert extcall IERC20(pr.token).transfer(self.fee_treasury, fee_amt), "Fee transfer failed"

    log BridgeReleased(
        deposit_id=_deposit_id,
        token=pr.token,
        recipient=pr.recipient,
        net_amount=net_amt,
        fee_amount=fee_amt,
        source_chain_id=pr.source_chain_id,
        pqc_attestation_hash=pr.pqc_attestation_hash,
    )


@external
@nonreentrant
def attest_release(
    _deposit_id: bytes32,
    _token: address,
    _recipient: address,
    _amount: uint256,
    _source_chain_id: uint256,
    _pqc_attestation_hash: bytes32,
) -> bool:
    """
    @notice Authorized relayer attests a verified source-chain deposit.
            Once M-of-N quorum is reached:
            - Small releases (< large_release_threshold) execute immediately.
            - Large releases (>= large_release_threshold) enter the optimistic challenge window
              where guardian/governance may veto fraudulent claims before `finalize_release()`.
    """
    assert not self.paused, "Bridge paused"
    assert self.is_relayer[msg.sender], "Only authorized relayer"
    assert self.token_enabled[_token], "Token not enabled"
    assert _deposit_id != empty(bytes32), "Empty deposit ID"
    assert not self.processed_deposits[_deposit_id], "Deposit already processed"
    assert _recipient != empty(address), "Zero recipient"
    assert _amount > 0, "Zero release amount"
    assert _source_chain_id != chain.id and _source_chain_id > 0, "Invalid source chain"
    assert _pqc_attestation_hash != empty(bytes32), "Missing PQC attestation hash"
    assert not self.release_attested[_deposit_id][msg.sender], "Relayer already attested"

    existing: PendingRelease = self.pending_releases[_deposit_id]
    assert not existing.vetoed, "Release vetoed"
    assert not existing.executed, "Already executed"

    if existing.attestations == 0:
        self.pending_releases[_deposit_id] = PendingRelease(
            token=_token,
            recipient=_recipient,
            amount=_amount,
            source_chain_id=_source_chain_id,
            pqc_attestation_hash=_pqc_attestation_hash,
            attestations=1,
            quorum_reached_at=0,
            executed=False,
            vetoed=False,
        )
    else:
        # All relayers in quorum MUST attest identical parameters
        assert existing.token == _token, "Mismatched token"
        assert existing.recipient == _recipient, "Mismatched recipient"
        assert existing.amount == _amount, "Mismatched amount"
        assert existing.source_chain_id == _source_chain_id, "Mismatched source chain"
        assert existing.pqc_attestation_hash == _pqc_attestation_hash, "Mismatched PQC hash"
        self.pending_releases[_deposit_id].attestations += 1

    self.release_attested[_deposit_id][msg.sender] = True
    att_count: uint256 = self.pending_releases[_deposit_id].attestations
    log ReleaseAttested(
        deposit_id=_deposit_id,
        relayer=msg.sender,
        attestations=att_count,
        quorum_required=self.relayer_threshold,
    )

    if att_count >= self.relayer_threshold and self.pending_releases[_deposit_id].quorum_reached_at == 0:
        self.pending_releases[_deposit_id].quorum_reached_at = block.timestamp
        large_thr: uint256 = self.large_release_threshold[_token]

        # Roll 1-hour anti-smurfing velocity window
        if block.timestamp >= self.hourly_window_start[_token] + VELOCITY_WINDOW_SECONDS:
            self.hourly_window_start[_token] = block.timestamp
            self.hourly_small_released[_token] = 0

        vel_limit: uint256 = self.small_velocity_limit[_token]
        velocity_exceeded: bool = vel_limit > 0 and (self.hourly_small_released[_token] + _amount > vel_limit)
        needs_challenge: bool = self.challenge_period > 0 and (
            (large_thr > 0 and _amount >= large_thr) or velocity_exceeded
        )
        if needs_challenge:
            log ReleaseQueuedForChallenge(deposit_id=_deposit_id, unlock_at=block.timestamp + self.challenge_period)
            return False
        else:
            self.hourly_small_released[_token] += _amount
            self._execute_release(_deposit_id)
            return True
    return False


@external
@nonreentrant
def finalize_release(_deposit_id: bytes32):
    """
    @notice Permissionlessly finalizes a large quorum-attested release once its optimistic challenge window has passed.
    """
    pr: PendingRelease = self.pending_releases[_deposit_id]
    assert pr.quorum_reached_at > 0, "Quorum not reached"
    assert not pr.vetoed, "Release vetoed"
    assert not pr.executed, "Already executed"
    assert block.timestamp >= pr.quorum_reached_at + self.challenge_period, "Challenge window active"
    self._execute_release(_deposit_id)


@external
def veto_release(_deposit_id: bytes32, _reason: String[128]):
    """
    @notice Guardian or governance vetoes a fraudulent/compromised pending release during its challenge window.
    """
    assert msg.sender == self.guardian or msg.sender == self.governance, "Only guardian or governance"
    pr: PendingRelease = self.pending_releases[_deposit_id]
    assert pr.attestations > 0, "Release not found"
    assert not pr.executed, "Already executed"
    assert not pr.vetoed, "Already vetoed"
    self.pending_releases[_deposit_id].vetoed = True
    self.processed_deposits[_deposit_id] = True
    log ReleaseVetoed(deposit_id=_deposit_id, guardian=msg.sender, reason=_reason)


@external
def queue_unveto(_deposit_id: bytes32):
    """
    @notice Initiates a 48-hour governance timelock to overturn an erroneous or malicious Guardian veto,
            preventing permanent censorship/griefing by a single compromised Guardian key.
    """
    assert msg.sender == self.governance, "Only governance"
    pr: PendingRelease = self.pending_releases[_deposit_id]
    assert pr.vetoed, "Release not vetoed"
    assert not pr.executed, "Already executed"
    assert self.unveto_eta[_deposit_id] == 0, "Unveto already queued"
    eta: uint256 = block.timestamp + UNVETO_TIMELOCK
    self.unveto_eta[_deposit_id] = eta
    log ReleaseUnvetoQueued(deposit_id=_deposit_id, eta=eta)


@external
def execute_unveto(_deposit_id: bytes32):
    """
    @notice Executes a queued governance unveto after the 48-hour transparency timelock expires,
            resetting `quorum_reached_at` so a fresh challenge window runs before `finalize_release()`.
    """
    assert msg.sender == self.governance, "Only governance"
    eta: uint256 = self.unveto_eta[_deposit_id]
    assert eta > 0, "Unveto not queued"
    assert block.timestamp >= eta, "Unveto timelock active"
    pr: PendingRelease = self.pending_releases[_deposit_id]
    assert pr.vetoed and not pr.executed, "Invalid unveto state"

    self.pending_releases[_deposit_id].vetoed = False
    self.processed_deposits[_deposit_id] = False
    self.pending_releases[_deposit_id].quorum_reached_at = block.timestamp
    self.unveto_eta[_deposit_id] = 0
    log ReleaseUnvetoed(deposit_id=_deposit_id)


@external
def propose_guardian(_new_guardian: address):
    """
    @notice Step 1 of 2-step guardian rotation by governance (recovers from compromised guardian key).
    """
    assert msg.sender == self.governance, "Only governance"
    assert _new_guardian != empty(address), "Zero guardian"
    self.pending_guardian = _new_guardian
    log GuardianProposed(current_guardian=self.guardian, pending_guardian=_new_guardian)


@external
def accept_guardian():
    """
    @notice Step 2 of 2-step guardian rotation accepted by pending guardian.
    """
    assert msg.sender == self.pending_guardian, "Not pending guardian"
    old_guardian: address = self.guardian
    self.guardian = msg.sender
    self.pending_guardian = empty(address)
    log GuardianUpdated(previous_guardian=old_guardian, new_guardian=msg.sender)


@external
def toggle_pause():
    assert msg.sender == self.governance or msg.sender == self.guardian, "Only governance or guardian"
    self.paused = not self.paused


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
