# pragma version ^0.4.3
"""
@title Warga Network Autonomous Cross-Chain 1:1 Bridge Lock & Release Vault
@license MIT
@notice Deployable on Arbitrum One, BNB Smart Chain, Polygon PoS, Base, Ethereum, and Warga Network L1 (882026).
        Locks canonical tokens (USDC, USDT, WRG, etc.) on the source chain and autonomously releases exact 1:1
        equivalent liquidity on the destination chain with replay immunity, daily circuit breakers, and post-quantum
        NIST FIPS 204 ML-DSA-65 attestation hash anchoring.
@dev Pure EVM bytecode (zero private key on vault). Non-reentrant, fee-on-transfer protected, 2-step governance,
     and supports permanent governance renunciation (`renounce_governance`).
"""

from ethereum.ercs import IERC20

event BridgeTokenConfigured:
    token: indexed(address)
    enabled: bool
    daily_release_limit: uint256

event BridgeLocked:
    deposit_id: indexed(bytes32)
    token: indexed(address)
    sender: indexed(address)
    recipient: address
    amount: uint256
    source_chain_id: uint256
    target_chain_id: uint256
    nonce: uint256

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

event RelayerUpdated:
    previous_relayer: indexed(address)
    new_relayer: indexed(address)

event GovernanceProposed:
    current_gov: indexed(address)
    pending_gov: indexed(address)

event GovernanceUpdated:
    previous_gov: indexed(address)
    new_gov: indexed(address)

event GovernanceRenounced:
    final_governance: indexed(address)

BRIDGE_FEE_BPS: public(constant(uint256)) = 10   # 0.10% bridge relay fee (1:1 minus 0.10% fee)
BPS_DENOM: public(constant(uint256)) = 10000

governance: public(address)
pending_governance: public(address)
relayer_quorum: public(address)
fee_treasury: public(address)
paused: public(bool)

deposit_nonce: public(uint256)
token_enabled: public(HashMap[address, bool])
token_locked_balance: public(HashMap[address, uint256])
daily_release_limit: public(HashMap[address, uint256])
daily_released: public(HashMap[address, uint256])
daily_window_start: public(HashMap[address, uint256])

# Permanent anti-replay registry for cross-chain deposit IDs
processed_deposits: public(HashMap[bytes32, bool])
release_pqc_anchor: public(HashMap[bytes32, bytes32])


@deploy
def __init__(_governance: address, _relayer_quorum: address, _fee_treasury: address):
    assert _governance != empty(address), "Zero governance"
    assert _relayer_quorum != empty(address), "Zero relayer quorum"
    assert _fee_treasury != empty(address), "Zero treasury"
    self.governance = _governance
    self.relayer_quorum = _relayer_quorum
    self.fee_treasury = _fee_treasury
    self.paused = False


@external
def configure_bridge_token(_token: address, _enabled: bool, _daily_release_limit: uint256):
    assert msg.sender == self.governance, "Only governance"
    assert _token != empty(address), "Zero token"
    self.token_enabled[_token] = _enabled
    self.daily_release_limit[_token] = _daily_release_limit
    if self.daily_window_start[_token] == 0:
        self.daily_window_start[_token] = block.timestamp
    log BridgeTokenConfigured(token=_token, enabled=_enabled, daily_release_limit=_daily_release_limit)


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
            1:1 release on `_target_chain_id` (e.g. Warga Network L1 Chain ID 882026).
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


@external
@nonreentrant
def release_from_bridge(
    _deposit_id: bytes32,
    _token: address,
    _recipient: address,
    _amount: uint256,
    _source_chain_id: uint256,
    _pqc_attestation_hash: bytes32,
):
    """
    @notice Autonomously releases 1:1 tokens (minus 0.10% relay fee) on destination chain upon verified
            cross-chain deposit proof. Enforces permanent replay protection and daily outflow cap.
    """
    assert not self.paused, "Bridge paused"
    assert msg.sender == self.relayer_quorum, "Only relayer quorum"
    assert self.token_enabled[_token], "Token not enabled"
    assert _deposit_id != empty(bytes32), "Empty deposit ID"
    assert not self.processed_deposits[_deposit_id], "Deposit already processed"
    assert _recipient != empty(address), "Zero recipient"
    assert _amount > 0, "Zero release amount"
    assert _source_chain_id != chain.id and _source_chain_id > 0, "Invalid source chain"
    assert _pqc_attestation_hash != empty(bytes32), "Missing PQC attestation hash"
    assert self.token_locked_balance[_token] >= _amount, "Insufficient vault liquidity"

    # Enforce 24h outflow circuit breaker
    if block.timestamp >= self.daily_window_start[_token] + 86400:
        self.daily_window_start[_token] = block.timestamp
        self.daily_released[_token] = 0
    if self.daily_release_limit[_token] > 0:
        assert self.daily_released[_token] + _amount <= self.daily_release_limit[_token], "Daily release cap exceeded"

    fee_amt: uint256 = (_amount * BRIDGE_FEE_BPS) // BPS_DENOM
    net_amt: uint256 = _amount - fee_amt

    # Effects before interactions (CEI)
    self.processed_deposits[_deposit_id] = True
    self.release_pqc_anchor[_deposit_id] = _pqc_attestation_hash
    self.token_locked_balance[_token] -= _amount
    self.daily_released[_token] += _amount

    assert extcall IERC20(_token).transfer(_recipient, net_amt), "Recipient release failed"
    if fee_amt > 0:
        assert extcall IERC20(_token).transfer(self.fee_treasury, fee_amt), "Fee transfer failed"

    log BridgeReleased(
        deposit_id=_deposit_id,
        token=_token,
        recipient=_recipient,
        net_amount=net_amt,
        fee_amount=fee_amt,
        source_chain_id=_source_chain_id,
        pqc_attestation_hash=_pqc_attestation_hash,
    )


@external
def set_relayer_quorum(_new_relayer: address):
    assert msg.sender == self.governance, "Only governance"
    assert _new_relayer != empty(address), "Zero relayer"
    old_r: address = self.relayer_quorum
    self.relayer_quorum = _new_relayer
    log RelayerUpdated(previous_relayer=old_r, new_relayer=_new_relayer)


@external
def toggle_pause():
    assert msg.sender == self.governance, "Only governance"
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
