# pragma version ^0.4.3
"""
@title Warga Rupiah Settlement Wrapper (IDR)
@license MIT
@notice Custodial Rupiah-denominated settlement ERC-20 token for Warga Network & UMKM Rumahan.
@dev Mint and burn are explicitly controlled by the authorized reserve custodian/multisig
     corresponding to off-chain IDR/QRIS merchant reserves (not an algorithmic stablecoin).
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

event MintApproved:
    caller: indexed(address)
    recipient: indexed(address)
    amount: uint256

event BurnApproved:
    burner: indexed(address)
    amount: uint256

event CustodianUpdated:
    previousCustodian: indexed(address)
    newCustodian: indexed(address)

name: public(String[32])
symbol: public(String[10])
decimals: public(uint8)
totalSupply: public(uint256)

balanceOf: public(HashMap[address, uint256])
allowance: public(HashMap[address, HashMap[address, uint256]])

owner: public(address)
paused: public(bool)


@deploy
def __init__(
    _initial_owner: address,
    _initial_recipient: address,
    _initial_supply: uint256
):
    assert _initial_owner != empty(address), "Zero custodian address"
    self.name = "Warga Rupiah"
    self.symbol = "IDR"
    self.decimals = 18
    self.owner = _initial_owner
    self.paused = False

    if _initial_supply > 0:
        assert _initial_recipient != empty(address), "Zero initial recipient"
        self.totalSupply = _initial_supply
        self.balanceOf[_initial_recipient] = _initial_supply
        log Transfer(sender=empty(address), receiver=_initial_recipient, value=_initial_supply)


@external
def transfer(dst: address, amount: uint256) -> bool:
    assert not self.paused, "Transfers paused"
    assert dst != empty(address), "Zero recipient"
    assert self.balanceOf[msg.sender] >= amount, "Insufficient balance"

    self.balanceOf[msg.sender] -= amount
    self.balanceOf[dst] += amount
    log Transfer(sender=msg.sender, receiver=dst, value=amount)
    return True


@external
def transferFrom(src: address, dst: address, amount: uint256) -> bool:
    assert not self.paused, "Transfers paused"
    assert dst != empty(address), "Zero recipient"
    assert self.balanceOf[src] >= amount, "Insufficient balance"
    assert self.allowance[src][msg.sender] >= amount, "Insufficient allowance"

    self.allowance[src][msg.sender] -= amount
    self.balanceOf[src] -= amount
    self.balanceOf[dst] += amount
    log Transfer(sender=src, receiver=dst, value=amount)
    return True


@external
def approve(spender: address, amount: uint256) -> bool:
    assert spender != empty(address), "Zero spender"
    self.allowance[msg.sender][spender] = amount
    log Approval(owner=msg.sender, spender=spender, value=amount)
    return True


@external
def mint(to: address, amount: uint256) -> bool:
    assert msg.sender == self.owner, "Only authorized custodian"
    assert to != empty(address), "Zero recipient"
    assert amount > 0, "Zero mint amount"

    self.totalSupply += amount
    self.balanceOf[to] += amount

    log MintApproved(caller=msg.sender, recipient=to, amount=amount)
    log Transfer(sender=empty(address), receiver=to, value=amount)
    return True


@external
def burn(amount: uint256) -> bool:
    assert msg.sender == self.owner, "Only authorized custodian"
    assert amount > 0, "Zero burn amount"
    assert self.balanceOf[msg.sender] >= amount, "Insufficient balance"
    self.balanceOf[msg.sender] -= amount
    self.totalSupply -= amount

    log BurnApproved(burner=msg.sender, amount=amount)
    log Transfer(sender=msg.sender, receiver=empty(address), value=amount)
    return True


@external
def set_owner(_new_owner: address):
    assert msg.sender == self.owner, "Only authorized custodian"
    assert _new_owner != empty(address), "Zero custodian address"
    old_owner: address = self.owner
    self.owner = _new_owner
    log CustodianUpdated(previousCustodian=old_owner, newCustodian=_new_owner)


@external
def toggle_pause():
    assert msg.sender == self.owner, "Only authorized custodian"
    self.paused = not self.paused
