# pragma version ^0.4.3
"""
@title MerchantEscrow
@license MIT
@notice Atomic buyer-merchant order escrow for UMKM Rumahan & Warga Network.
@dev Locks ERC-20 funds per unique order_id, prevents order_id replay after settlement,
     and enforces @nonreentrant Checks-Effects-Interactions on release and refund.
"""

from ethereum.ercs import IERC20

event EscrowLocked:
    order_id: indexed(bytes32)
    buyer: indexed(address)
    merchant: indexed(address)
    amount: uint256

event EscrowReleased:
    order_id: indexed(bytes32)
    merchant: indexed(address)
    amount: uint256

event EscrowRefunded:
    order_id: indexed(bytes32)
    buyer: indexed(address)
    amount: uint256
    reason: String[64]

struct Order:
    buyer: address
    merchant: address
    amount: uint256
    is_active: bool
    is_settled: bool

orders: public(HashMap[bytes32, Order])
settlement_token: public(address)
operator: public(address)


@deploy
def __init__(_token: address, _operator: address):
    assert _token != empty(address), "Zero token address"
    assert _operator != empty(address), "Zero operator address"
    self.settlement_token = _token
    self.operator = _operator


@external
@nonreentrant
def lock_order(order_id: bytes32, merchant: address, amount: uint256) -> bool:
    existing: Order = self.orders[order_id]
    assert not existing.is_active, "Order already active"
    assert not existing.is_settled, "Order ID already settled"
    assert merchant != empty(address), "Zero merchant address"
    assert merchant != msg.sender, "Buyer cannot be merchant"
    assert amount > 0, "Amount must be > 0"

    self.orders[order_id] = Order(
        buyer=msg.sender,
        merchant=merchant,
        amount=amount,
        is_active=True,
        is_settled=False
    )

    success: bool = extcall IERC20(self.settlement_token).transferFrom(msg.sender, self, amount)
    assert success, "ERC-20 transferFrom failed"

    log EscrowLocked(order_id=order_id, buyer=msg.sender, merchant=merchant, amount=amount)
    return True


@external
@nonreentrant
def release_escrow(order_id: bytes32) -> bool:
    order: Order = self.orders[order_id]
    assert order.is_active, "Order not active"
    assert not order.is_settled, "Order already settled"
    assert msg.sender == order.buyer or msg.sender == self.operator, "Only buyer or operator"

    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    success: bool = extcall IERC20(self.settlement_token).transfer(order.merchant, order.amount)
    assert success, "ERC-20 transfer to merchant failed"

    log EscrowReleased(order_id=order_id, merchant=order.merchant, amount=order.amount)
    return True


@external
@nonreentrant
def refund_escrow(order_id: bytes32, reason: String[64]) -> bool:
    order: Order = self.orders[order_id]
    assert order.is_active, "Order not active"
    assert not order.is_settled, "Order already settled"
    assert msg.sender == order.merchant or msg.sender == self.operator, "Only merchant or operator"

    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    success: bool = extcall IERC20(self.settlement_token).transfer(order.buyer, order.amount)
    assert success, "ERC-20 refund to buyer failed"

    log EscrowRefunded(order_id=order_id, buyer=order.buyer, amount=order.amount, reason=reason)
    return True
