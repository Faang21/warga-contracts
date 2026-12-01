# pragma version ^0.4.0

"""
@title Tether USD (Warga L1)
@notice Kontrak Resmi Stablecoin USDT di Jaringan Warga Network Layer-1
@dev Kontrak ERC-20 independen dengan kontrol ketat ACC Dompet Founder untuk minting/burning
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
    self.name = "Tether USD (Warga L1)"
    self.symbol = "USDT"
    self.decimals = 18
    self.owner = _initial_owner
    self.paused = False

    if _initial_supply > 0 and _initial_recipient != empty(address):
        self.totalSupply = _initial_supply
        self.balanceOf[_initial_recipient] = _initial_supply
        log Transfer(sender=empty(address), receiver=_initial_recipient, value=_initial_supply)

@external
def transfer(dst: address, amount: uint256) -> bool:
    assert not self.paused, "Transfer USDT sedang dijeda"
    assert dst != empty(address), "Alamat tujuan tidak boleh nol"
    assert self.balanceOf[msg.sender] >= amount, "Saldo USDT tidak mencukupi"

    self.balanceOf[msg.sender] -= amount
    self.balanceOf[dst] += amount
    log Transfer(sender=msg.sender, receiver=dst, value=amount)
    return True

@external
def transferFrom(src: address, dst: address, amount: uint256) -> bool:
    assert not self.paused, "Transfer USDT sedang dijeda"
    assert dst != empty(address), "Alamat tujuan tidak boleh nol"
    assert self.balanceOf[src] >= amount, "Saldo USDT sumber tidak mencukupi"
    assert self.allowance[src][msg.sender] >= amount, "Allowance USDT tidak mencukupi"

    self.allowance[src][msg.sender] -= amount
    self.balanceOf[src] -= amount
    self.balanceOf[dst] += amount
    log Transfer(sender=src, receiver=dst, value=amount)
    return True

@external
def approve(spender: address, amount: uint256) -> bool:
    assert spender != empty(address), "Spender tidak boleh alamat nol"
    self.allowance[msg.sender][spender] = amount
    log Approval(owner=msg.sender, spender=spender, value=amount)
    return True

@external
def mint(to: address, amount: uint256) -> bool:
    """
    @notice Minting USDT HANYA dapat dilakukan jika di-ACC oleh dompet Founder (Owner)
    """
    assert msg.sender == self.owner, "ACC Ditolak: Hanya Dompet Founder yang berhak Minting USDT"
    assert to != empty(address), "Alamat tujuan tidak boleh nol"

    self.totalSupply += amount
    self.balanceOf[to] += amount

    log MintApproved(caller=msg.sender, recipient=to, amount=amount)
    log Transfer(sender=empty(address), receiver=to, value=amount)
    return True

@external
def burn(amount: uint256) -> bool:
    """
    @notice Burning USDT dari saldo pemanggil dengan izin Founder
    """
    assert msg.sender == self.owner, "ACC Ditolak: Hanya Dompet Founder yang berhak Burn USDT"
    assert self.balanceOf[msg.sender] >= amount, "Saldo USDT tidak mencukupi untuk burn"
    self.balanceOf[msg.sender] -= amount
    self.totalSupply -= amount

    log BurnApproved(burner=msg.sender, amount=amount)
    log Transfer(sender=msg.sender, receiver=empty(address), value=amount)
    return True

@external
def set_owner(_new_owner: address):
    assert msg.sender == self.owner, "ACC Ditolak: Hanya Dompet Founder yang berhak mengganti Owner"
    assert _new_owner != empty(address), "Owner baru tidak boleh nol"
    self.owner = _new_owner

@external
def toggle_pause():
    assert msg.sender == self.owner, "Hanya Dompet Founder yang berhak jeda darurat"
    self.paused = not self.paused
