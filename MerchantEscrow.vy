# pragma version ^0.4.0

"""
@title MerchantEscrow
@license MIT
@notice Kontrak Escrow Belanja Nyata UMKM Rumahan & Jasa Driver
@dev Mengamankan dana pesanan secara atomik, melepaskan pembayaran ke merchant/driver
     setelah pesanan selesai / dikonfirmasi, serta mengembalikan dana jika dibatalkan.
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
wrg_token: public(address)
operator: public(address)

@deploy
def __init__(_token: address, _operator: address):
    self.wrg_token = _token
    self.operator = _operator

@external
@nonreentrant
def lock_order(order_id: bytes32, merchant: address, amount: uint256) -> bool:
    assert not self.orders[order_id].is_active, "Pesanan sudah pernah di-lock"
    assert merchant != empty(address), "Merchant tidak boleh nol"
    assert amount > 0, "Jumlah harus lebih dari 0"

    success: bool = extcall IERC20(self.wrg_token).transferFrom(msg.sender, self, amount)
    assert success, "Gagal transfer token ke escrow"

    self.orders[order_id] = Order(
        buyer=msg.sender,
        merchant=merchant,
        amount=amount,
        is_active=True,
        is_settled=False
    )

    log EscrowLocked(order_id=order_id, buyer=msg.sender, merchant=merchant, amount=amount)
    return True

@external
@nonreentrant
def release_escrow(order_id: bytes32) -> bool:
    order: Order = self.orders[order_id]
    assert order.is_active, "Pesanan tidak aktif"
    assert not order.is_settled, "Pesanan sudah selesai"
    assert msg.sender == order.buyer or msg.sender == self.operator, "Hanya pembeli atau operator"

    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    success: bool = extcall IERC20(self.wrg_token).transfer(order.merchant, order.amount)
    assert success, "Gagal mengirim dana ke merchant"

    log EscrowReleased(order_id=order_id, merchant=order.merchant, amount=order.amount)
    return True

@external
@nonreentrant
def refund_escrow(order_id: bytes32, reason: String[64]) -> bool:
    order: Order = self.orders[order_id]
    assert order.is_active, "Pesanan tidak aktif"
    assert not order.is_settled, "Pesanan sudah selesai"
    assert msg.sender == order.merchant or msg.sender == self.operator, "Hanya merchant atau operator"

    self.orders[order_id].is_active = False
    self.orders[order_id].is_settled = True

    success: bool = extcall IERC20(self.wrg_token).transfer(order.buyer, order.amount)
    assert success, "Gagal mengembalikan dana ke pembeli"

    log EscrowRefunded(order_id=order_id, buyer=order.buyer, amount=order.amount, reason=reason)
    return True
