# pragma version ^0.4.3
"""
@title MerchantEscrow v2.1 (Trust-Minimized: Dispute-Only Operator + 24h Timelock + Expiry)
@license MIT
@notice Atomic buyer-merchant order escrow for UMKM Rumahan & Warga Network.
@dev Trust-minimized design:
     - Normal orders: ONLY buyer can release_escrow(); ONLY merchant can refund_escrow();
       buyer can permissionlessly reclaim via claim_expired_order() after timeout.
     - Operator CANNOT touch normal undisputed orders under any circumstance.
     - Operator can ONLY intervene via resolve_dispute() AFTER buyer or merchant explicitly
       opens an on-chain dispute AND a mandatory 24-hour dispute timelock has elapsed.
"""

from ethereum.ercs import IERC20

event EscrowLocked:
    order_id: indexed(bytes32)
    buyer: indexed(address)
    merchant: indexed(address)
    amount: uint256
    expires_at: uint256

event EscrowReleasedByBuyer:
    order_id: indexed(bytes32)
    buyer: indexed(address)
    merchant: indexed(address)
    amount: uint256

event EscrowRefundedByMerchant:
    order_id: indexed(bytes32)
    merchant: indexed(address)
    buyer: indexed(address)
    amount: uint256
    reason: String[128]

event EscrowExpiredClaimed:
    order_id: indexed(bytes32)
    buyer: indexed(address)
    amount: uint256

event EscrowDisputed:
    order_id: indexed(bytes32)
    opened_by: indexed(address)
    disputed_at: uint256
    reason: String[128]

event DisputeResolvedByOperator:
    order_id: indexed(bytes32)
    operator: indexed(address)
    recipient: indexed(address)
    amount: uint256
    released_to_merchant: bool
    resolution_note: String[128]

event DisputeSplitResolved:
    order_id: indexed(bytes32)
    operator: indexed(address)
    merchant_amount: uint256
    buyer_amount: uint256
    resolution_note: String[128]

event DisputeEvidenceSubmitted:
    order_id: indexed(bytes32)
    submitted_by: indexed(address)
    evidence_hash: bytes32

event AbandonedDisputeClaimed:
    order_id: indexed(bytes32)
    buyer: indexed(address)
    amount: uint256

event OperatorProposed:
    current_operator: indexed(address)
    pending_operator: indexed(address)

event OperatorTransferred:
    previous_operator: indexed(address)
    new_operator: indexed(address)

struct Order:
    buyer: address
    merchant: address
    amount: uint256
    expires_at: uint256
    disputed_at: uint256
    is_active: bool
    is_settled: bool
    is_disputed: bool

MIN_TIMEOUT: public(constant(uint256)) = 3_600               # 1 hour
DEFAULT_TIMEOUT: public(constant(uint256)) = 604_800         # 7 days
MAX_TIMEOUT: public(constant(uint256)) = 7_776_000           # 90 days
DISPUTE_TIMELOCK: public(constant(uint256)) = 86_400         # 24 hours mandatory timelock
DISPUTE_MAX_DURATION: public(constant(uint256)) = 1_209_600  # 14 days operator failsafe timeout

orders: public(HashMap[bytes32, Order])
buyer_evidence: public(HashMap[bytes32, bytes32])
merchant_evidence: public(HashMap[bytes32, bytes32])
settlement_token: public(address)
operator: public(address)
pending_operator: public(address)


@deploy
def __init__(_token: address, _operator: address):
    assert _token != empty(address), "Zero token address"
    assert _operator != empty(address), "Zero operator address"
    self.settlement_token = _token
    self.operator = _operator


@internal
def _lock(order_id: bytes32, merchant: address, amount: uint256, timeout_sec: uint256) -> bool:
    existing: Order = self.orders[order_id]
    assert not existing.is_active, "Order already active"
    assert not existing.is_settled, "Order ID already settled"
    assert merchant != empty(address), "Zero merchant address"
    assert merchant != msg.sender, "Buyer cannot be merchant"
    assert amount > 0, "Amount must be > 0"
    assert timeout_sec >= MIN_TIMEOUT and timeout_sec <= MAX_TIMEOUT, "Invalid timeout window"

    expiry: uint256 = block.timestamp + timeout_sec
    self.orders[order_id] = Order(
        buyer=msg.sender,
        merchant=merchant,
        amount=amount,
        expires_at=expiry,
        disputed_at=0,
        is_active=True,
        is_settled=False,
        is_disputed=False
    )

    success: bool = extcall IERC20(self.settlement_token).transferFrom(msg.sender, self, amount)
    assert success, "ERC-20 transferFrom failed"

    log EscrowLocked(order_id=order_id, buyer=msg.sender, merchant=merchant, amount=amount, expires_at=expiry)
    return True


@external
@nonreentrant
def lock_order(order_id: bytes32, merchant: address, amount: uint256) -> bool:
    """Lock ERC-20 order funds using the default 7-day escrow timeout."""
    return self._lock(order_id, merchant, amount, DEFAULT_TIMEOUT)


@external
@nonreentrant
def lock_order_with_timeout(order_id: bytes32, merchant: address, amount: uint256, timeout_sec: uint256) -> bool:
    """Lock ERC-20 order funds with a custom expiry between 1 hour and 90 days."""
    return self._lock(order_id, merchant, amount, timeout_sec)


@external
@nonreentrant
def release_escrow(order_id: bytes32) -> bool:
    """Buyer directly confirms delivery and releases funds to merchant. Operator CANNOT call this."""
    order: Order = self.orders[order_id]
    assert order.is_active and not order.is_settled, "Order not active"
    assert msg.sender == order.buyer, "Only buyer can release"

    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    success: bool = extcall IERC20(self.settlement_token).transfer(order.merchant, order.amount)
    assert success, "ERC-20 transfer to merchant failed"

    log EscrowReleasedByBuyer(order_id=order_id, buyer=msg.sender, merchant=order.merchant, amount=order.amount)
    return True


@external
@nonreentrant
def refund_escrow(order_id: bytes32, reason: String[128]) -> bool:
    """Merchant voluntarily refunds buyer. Operator CANNOT call this."""
    order: Order = self.orders[order_id]
    assert order.is_active and not order.is_settled, "Order not active"
    assert msg.sender == order.merchant, "Only merchant can refund"

    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    success: bool = extcall IERC20(self.settlement_token).transfer(order.buyer, order.amount)
    assert success, "ERC-20 refund to buyer failed"

    log EscrowRefundedByMerchant(order_id=order_id, merchant=msg.sender, buyer=order.buyer, amount=order.amount, reason=reason)
    return True


@external
@nonreentrant
def claim_expired_order(order_id: bytes32) -> bool:
    """Permissionless timeout safety valve: buyer reclaims funds after expiry if undisputed."""
    order: Order = self.orders[order_id]
    assert order.is_active and not order.is_settled, "Order not active"
    assert not order.is_disputed, "Order under active dispute"
    assert block.timestamp >= order.expires_at, "Order not yet expired"
    assert msg.sender == order.buyer, "Only buyer can claim expiry"

    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    success: bool = extcall IERC20(self.settlement_token).transfer(order.buyer, order.amount)
    assert success, "ERC-20 expiry refund failed"

    log EscrowExpiredClaimed(order_id=order_id, buyer=order.buyer, amount=order.amount)
    return True


@external
@nonreentrant
def open_dispute(order_id: bytes32, reason: String[128]) -> bool:
    """Buyer or merchant opens an on-chain dispute, starting the mandatory 24h timelock."""
    order: Order = self.orders[order_id]
    assert order.is_active and not order.is_settled, "Order not active"
    assert not order.is_disputed, "Already disputed"
    assert msg.sender == order.buyer or msg.sender == order.merchant, "Only buyer or merchant"
    assert len(reason) > 0, "Empty dispute reason"

    self.orders[order_id].is_disputed = True
    self.orders[order_id].disputed_at = block.timestamp
    log EscrowDisputed(order_id=order_id, opened_by=msg.sender, disputed_at=block.timestamp, reason=reason)
    return True


@external
@nonreentrant
def resolve_dispute(order_id: bytes32, release_to_merchant: bool, resolution_note: String[128]) -> bool:
    """
    Dispute arbitrator (intended to be multisig) resolves an actively disputed order
    ONLY AFTER the mandatory 24-hour dispute timelock has elapsed.
    """
    order: Order = self.orders[order_id]
    assert msg.sender == self.operator, "Only dispute operator"
    assert order.is_active and not order.is_settled, "Order not active"
    assert order.is_disputed, "Order is not disputed"
    assert block.timestamp >= order.disputed_at + DISPUTE_TIMELOCK, "Dispute timelock active"
    assert len(resolution_note) > 0, "Empty resolution note"

    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    target: address = order.merchant if release_to_merchant else order.buyer
    success: bool = extcall IERC20(self.settlement_token).transfer(target, order.amount)
    assert success, "Dispute settlement transfer failed"

    log DisputeResolvedByOperator(
        order_id=order_id,
        operator=msg.sender,
        recipient=target,
        amount=order.amount,
        released_to_merchant=release_to_merchant,
        resolution_note=resolution_note
    )
    return True


@external
def submit_dispute_evidence(order_id: bytes32, evidence_hash: bytes32) -> bool:
    """Buyer or merchant anchors immutable SHA-256 / IPFS evidence hash on-chain during a dispute."""
    order: Order = self.orders[order_id]
    assert order.is_active and not order.is_settled, "Order not active"
    assert order.is_disputed, "Order is not disputed"
    assert evidence_hash != empty(bytes32), "Empty evidence hash"
    assert msg.sender == order.buyer or msg.sender == order.merchant, "Only buyer or merchant"

    if msg.sender == order.buyer:
        self.buyer_evidence[order_id] = evidence_hash
    else:
        self.merchant_evidence[order_id] = evidence_hash

    log DisputeEvidenceSubmitted(order_id=order_id, submitted_by=msg.sender, evidence_hash=evidence_hash)
    return True


@external
@nonreentrant
def resolve_dispute_split(order_id: bytes32, merchant_amount: uint256, resolution_note: String[128]) -> bool:
    """
    Multisig dispute arbitrator resolves partial-delivery disputes by splitting escrowed funds
    between merchant and buyer after the mandatory 24-hour dispute timelock.
    """
    order: Order = self.orders[order_id]
    assert msg.sender == self.operator, "Only dispute operator"
    assert order.is_active and not order.is_settled, "Order not active"
    assert order.is_disputed, "Order is not disputed"
    assert block.timestamp >= order.disputed_at + DISPUTE_TIMELOCK, "Dispute timelock active"
    assert merchant_amount <= order.amount, "Split exceeds order amount"
    assert len(resolution_note) > 0, "Empty resolution note"

    buyer_amount: uint256 = order.amount - merchant_amount
    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    if merchant_amount > 0:
        assert extcall IERC20(self.settlement_token).transfer(order.merchant, merchant_amount), "Merchant split failed"
    if buyer_amount > 0:
        assert extcall IERC20(self.settlement_token).transfer(order.buyer, buyer_amount), "Buyer split failed"

    log DisputeSplitResolved(
        order_id=order_id,
        operator=msg.sender,
        merchant_amount=merchant_amount,
        buyer_amount=buyer_amount,
        resolution_note=resolution_note,
    )
    return True


@external
@nonreentrant
def claim_abandoned_dispute(order_id: bytes32) -> bool:
    """
    Permissionless anti-hang failsafe: if operator fails to resolve a dispute within 14 days,
    buyer can reclaim 100% of escrowed funds so money can NEVER be trapped permanently.
    """
    order: Order = self.orders[order_id]
    assert order.is_active and not order.is_settled, "Order not active"
    assert order.is_disputed, "Order is not disputed"
    assert msg.sender == order.buyer, "Only buyer can claim abandoned dispute"
    assert block.timestamp >= order.disputed_at + DISPUTE_MAX_DURATION, "Dispute timeout not reached"

    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    assert extcall IERC20(self.settlement_token).transfer(order.buyer, order.amount), "Abandoned dispute refund failed"
    log AbandonedDisputeClaimed(order_id=order_id, buyer=order.buyer, amount=order.amount)
    return True


@external
def propose_operator(new_operator: address):
    """Step 1 of 2-step operator handover."""
    assert msg.sender == self.operator, "Only operator"
    assert new_operator != empty(address), "Zero operator address"
    self.pending_operator = new_operator
    log OperatorProposed(current_operator=self.operator, pending_operator=new_operator)


@external
def accept_operator():
    """Step 2 of 2-step operator handover."""
    assert msg.sender == self.pending_operator, "Only pending operator"
    old_op: address = self.operator
    self.operator = msg.sender
    self.pending_operator = empty(address)
    log OperatorTransferred(previous_operator=old_op, new_operator=msg.sender)


@external
@nonreentrant
def recover_stray_token(token: address, to: address, amount: uint256):
    """Recover unrelated tokens sent accidentally; strictly forbids touching settlement_token."""
    assert msg.sender == self.operator, "Only operator"
    assert token != self.settlement_token, "Cannot recover settlement token"
    assert token != empty(address) and to != empty(address), "Zero address"
    ok: bool = extcall IERC20(token).transfer(to, amount)
    assert ok, "Recovery transfer failed"
