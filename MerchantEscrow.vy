# pragma version ^0.4.3
"""
@title MerchantEscrow v2 (Timeout, On-Chain Dispute & 2-Step Operator)
@license MIT
@notice Atomic buyer-merchant order escrow for UMKM Rumahan & Warga Network.
@dev Eliminates permanent fund lockup via per-order expiry + permissionless buyer refund,
     adds on-chain dispute flag freezing expiry for multisig mediation, enforces
     nonreentrant CEI guards, 2-step operator handover, and stray-token recovery.
"""

from ethereum.ercs import IERC20

event EscrowLocked:
    order_id: indexed(bytes32)
    buyer: indexed(address)
    merchant: indexed(address)
    amount: uint256
    expires_at: uint256

event EscrowReleased:
    order_id: indexed(bytes32)
    merchant: indexed(address)
    amount: uint256
    released_by: indexed(address)

event EscrowRefunded:
    order_id: indexed(bytes32)
    buyer: indexed(address)
    amount: uint256
    refunded_by: indexed(address)
    reason: String[128]

event EscrowDisputed:
    order_id: indexed(bytes32)
    opened_by: indexed(address)
    reason: String[128]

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
    is_active: bool
    is_settled: bool
    is_disputed: bool

MIN_TIMEOUT: public(constant(uint256)) = 3_600       # 1 hour
DEFAULT_TIMEOUT: public(constant(uint256)) = 604_800 # 7 days
MAX_TIMEOUT: public(constant(uint256)) = 7_776_000   # 90 days

orders: public(HashMap[bytes32, Order])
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
def open_dispute(order_id: bytes32, reason: String[128]) -> bool:
    """Buyer or merchant raises an on-chain dispute, freezing auto-expiry pending arbitration."""
    order: Order = self.orders[order_id]
    assert order.is_active and not order.is_settled, "Order not active"
    assert not order.is_disputed, "Already disputed"
    assert msg.sender == order.buyer or msg.sender == order.merchant, "Only buyer or merchant"
    assert len(reason) > 0, "Empty dispute reason"

    self.orders[order_id].is_disputed = True
    log EscrowDisputed(order_id=order_id, opened_by=msg.sender, reason=reason)
    return True


@external
@nonreentrant
def release_escrow(order_id: bytes32) -> bool:
    """Buyer confirms delivery or dispute operator resolves in favor of merchant."""
    order: Order = self.orders[order_id]
    assert order.is_active and not order.is_settled, "Order not active"
    assert msg.sender == order.buyer or msg.sender == self.operator, "Only buyer or operator"

    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    success: bool = extcall IERC20(self.settlement_token).transfer(order.merchant, order.amount)
    assert success, "ERC-20 transfer to merchant failed"

    log EscrowReleased(order_id=order_id, merchant=order.merchant, amount=order.amount, released_by=msg.sender)
    return True


@external
@nonreentrant
def refund_escrow(order_id: bytes32, reason: String[128]) -> bool:
    """Merchant cancels voluntarily or dispute operator refunds buyer."""
    order: Order = self.orders[order_id]
    assert order.is_active and not order.is_settled, "Order not active"
    assert msg.sender == order.merchant or msg.sender == self.operator, "Only merchant or operator"

    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    success: bool = extcall IERC20(self.settlement_token).transfer(order.buyer, order.amount)
    assert success, "ERC-20 refund to buyer failed"

    log EscrowRefunded(order_id=order_id, buyer=order.buyer, amount=order.amount, refunded_by=msg.sender, reason=reason)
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

    log EscrowRefunded(order_id=order_id, buyer=order.buyer, amount=order.amount, refunded_by=msg.sender, reason="TIMEOUT_EXPIRED")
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
