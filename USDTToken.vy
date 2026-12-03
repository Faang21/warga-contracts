# pragma version ^0.4.3
"""
@title Warga USD Settlement Wrapper (USDT) v2
@license MIT
@notice Custodial USD-denominated settlement ERC-20 wrapper for Warga Network & UMKM Rumahan.
@dev Explicitly custodial (NOT a decentralized stablecoin). Hardened with a rolling 24-hour
     daily mint cap circuit breaker, full pause coverage, and 2-step custodian handover.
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

event DailyMintLimitUpdated:
    previousLimit: uint256
    newLimit: uint256

event CustodianProposed:
    currentCustodian: indexed(address)
    pendingCustodian: indexed(address)

event CustodianUpdated:
    previousCustodian: indexed(address)
    newCustodian: indexed(address)

event EmergencyPauseToggled:
    paused: bool

DAY_SECONDS: public(constant(uint256)) = 86_400
DEFAULT_DAILY_MINT_LIMIT: public(constant(uint256)) = 10_000_000 * 10**18

name: public(String[32])
symbol: public(String[10])
decimals: public(uint8)
totalSupply: public(uint256)

balanceOf: public(HashMap[address, uint256])
allowance: public(HashMap[address, HashMap[address, uint256]])

owner: public(address)
pending_owner: public(address)
paused: public(bool)

daily_mint_limit: public(uint256)
mint_window_start: public(uint256)
minted_in_window: public(uint256)


@deploy
def __init__(
    _initial_owner: address,
    _initial_recipient: address,
    _initial_supply: uint256
):
    assert _initial_owner != empty(address), "Zero custodian address"
    self.name = "Warga USD Settlement"
    self.symbol = "USDT"
    self.decimals = 18
    self.owner = _initial_owner
    self.paused = False
    self.daily_mint_limit = DEFAULT_DAILY_MINT_LIMIT
    self.mint_window_start = block.timestamp
    self.minted_in_window = 0

    if _initial_supply > 0:
        assert _initial_recipient != empty(address), "Zero initial recipient"
        self.totalSupply = _initial_supply
        self.balanceOf[_initial_recipient] = _initial_supply
        log Transfer(sender=empty(address), receiver=_initial_recipient, value=_initial_supply)


@external
def transfer(dst: address, amount: uint256) -> bool:
    assert not self.paused, "Contract paused"
    assert dst != empty(address), "Zero recipient"
    assert self.balanceOf[msg.sender] >= amount, "Insufficient balance"

    self.balanceOf[msg.sender] -= amount
    self.balanceOf[dst] += amount
    log Transfer(sender=msg.sender, receiver=dst, value=amount)
    return True


@external
def transferFrom(src: address, dst: address, amount: uint256) -> bool:
    assert not self.paused, "Contract paused"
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
    assert not self.paused, "Contract paused"
    assert spender != empty(address), "Zero spender"
    self.allowance[msg.sender][spender] = amount
    log Approval(owner=msg.sender, spender=spender, value=amount)
    return True


@external
def mint(to: address, amount: uint256) -> bool:
    assert not self.paused, "Contract paused"
    assert msg.sender == self.owner, "Only authorized custodian"
    assert to != empty(address), "Zero recipient"
    assert amount > 0, "Zero mint amount"

    if block.timestamp >= self.mint_window_start + DAY_SECONDS:
        self.mint_window_start = block.timestamp
        self.minted_in_window = 0
    assert self.minted_in_window + amount <= self.daily_mint_limit, "Daily mint limit exceeded"
    self.minted_in_window += amount

    self.totalSupply += amount
    self.balanceOf[to] += amount

    log MintApproved(caller=msg.sender, recipient=to, amount=amount)
    log Transfer(sender=empty(address), receiver=to, value=amount)
    return True


@external
def burn(amount: uint256) -> bool:
    assert not self.paused, "Contract paused"
    assert msg.sender == self.owner, "Only authorized custodian"
    assert amount > 0, "Zero burn amount"
    assert self.balanceOf[msg.sender] >= amount, "Insufficient balance"
    self.balanceOf[msg.sender] -= amount
    self.totalSupply -= amount

    log BurnApproved(burner=msg.sender, amount=amount)
    log Transfer(sender=msg.sender, receiver=empty(address), value=amount)
    return True


@external
def set_daily_mint_limit(new_limit: uint256):
    assert msg.sender == self.owner, "Only authorized custodian"
    assert new_limit > 0, "Zero daily limit"
    old_limit: uint256 = self.daily_mint_limit
    self.daily_mint_limit = new_limit
    log DailyMintLimitUpdated(previousLimit=old_limit, newLimit=new_limit)


@external
def propose_owner(_new_owner: address):
    """Step 1 of 2-step custodian handover."""
    assert msg.sender == self.owner, "Only authorized custodian"
    assert _new_owner != empty(address), "Zero custodian address"
    self.pending_owner = _new_owner
    log CustodianProposed(currentCustodian=self.owner, pendingCustodian=_new_owner)


@external
def accept_owner():
    """Step 2 of 2-step custodian handover."""
    assert msg.sender == self.pending_owner, "Only pending custodian"
    old_owner: address = self.owner
    self.owner = msg.sender
    self.pending_owner = empty(address)
    log CustodianUpdated(previousCustodian=old_owner, newCustodian=msg.sender)


@external
def toggle_pause():
    assert msg.sender == self.owner, "Only authorized custodian"
    self.paused = not self.paused
    log EmergencyPauseToggled(paused=self.paused)
