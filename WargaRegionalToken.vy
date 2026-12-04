# pragma version ^0.4.3
"""
@title Warga Network Regional & Stable Settlement Token (ERC-20 + On-Chain Logo/Flag Metadata)
@license MIT
@notice Parameterized reserve-backed ERC-20 settlement token for ASEAN & APAC corridors
        (MYR, THB, SGD, USDC, AUD, VND, KHR, BND, PHP) on Warga Network Layer-1 (Chain ID 882026).
@dev Implements IERC20 with immutable identity, on-chain logo_uri & flag_uri metadata (EIP-7572 style),
     supply cap enforcement, emergency pause, and 2-step governance custodian transfer.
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

event MetadataUpdated:
    logo_uri: String[256]
    flag_uri: String[256]

event OwnershipProposed:
    current_owner: indexed(address)
    pending_owner: indexed(address)

event CustodianUpdated:
    previous_custodian: indexed(address)
    new_custodian: indexed(address)

event PauseToggled:
    paused: bool

name: public(String[48])
symbol: public(String[12])
country_code: public(String[8])
decimals: public(uint8)
totalSupply: public(uint256)
supply_cap: public(uint256)

logo_uri: public(String[256])
flag_uri: public(String[256])

balanceOf: public(HashMap[address, uint256])
allowance: public(HashMap[address, HashMap[address, uint256]])

owner: public(address)
pending_owner: public(address)
paused: public(bool)


@deploy
def __init__(
    _name: String[48],
    _symbol: String[12],
    _country_code: String[8],
    _decimals: uint8,
    _logo_uri: String[256],
    _flag_uri: String[256],
    _supply_cap: uint256,
    _initial_owner: address,
    _initial_recipient: address,
    _initial_supply: uint256,
):
    assert _initial_owner != empty(address), "Zero custodian address"
    assert len(_name) > 0, "Empty token name"
    assert len(_symbol) > 0, "Empty token symbol"
    assert len(_logo_uri) > 0, "Empty logo URI"
    assert len(_flag_uri) > 0, "Empty flag URI"
    assert _decimals <= 18, "Decimals exceed 18"
    if _supply_cap > 0:
        assert _initial_supply <= _supply_cap, "Initial supply exceeds cap"

    self.name = _name
    self.symbol = _symbol
    self.country_code = _country_code
    self.decimals = _decimals
    self.logo_uri = _logo_uri
    self.flag_uri = _flag_uri
    self.supply_cap = _supply_cap
    self.owner = _initial_owner
    self.paused = False

    if _initial_supply > 0:
        assert _initial_recipient != empty(address), "Zero initial recipient"
        self.totalSupply = _initial_supply
        self.balanceOf[_initial_recipient] = _initial_supply
        log Transfer(sender=empty(address), receiver=_initial_recipient, value=_initial_supply)

    log MetadataUpdated(logo_uri=_logo_uri, flag_uri=_flag_uri)


@external
@view
def token_uri() -> String[768]:
    """
    @notice Returns on-chain JSON metadata containing verified token name, symbol,
            ISO country code, token logo URI, and country flag URI.
    """
    return concat(
        '{"name":"',
        self.name,
        '","symbol":"',
        self.symbol,
        '","country":"',
        self.country_code,
        '","logoURI":"',
        self.logo_uri,
        '","flagURI":"',
        self.flag_uri,
        '"}'
    )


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
    assert not self.paused, "Contract paused"
    assert to != empty(address), "Zero recipient"
    assert amount > 0, "Zero mint amount"
    if self.supply_cap > 0:
        assert self.totalSupply + amount <= self.supply_cap, "Exceeds supply cap"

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
def set_metadata_uris(_logo_uri: String[256], _flag_uri: String[256]):
    """
    @notice Updates canonical on-chain logo and country flag URIs (governance custodian only).
    """
    assert msg.sender == self.owner, "Only authorized custodian"
    assert len(_logo_uri) > 0, "Empty logo URI"
    assert len(_flag_uri) > 0, "Empty flag URI"
    self.logo_uri = _logo_uri
    self.flag_uri = _flag_uri
    log MetadataUpdated(logo_uri=_logo_uri, flag_uri=_flag_uri)


@external
def propose_owner(_new_owner: address):
    """
    @notice Step 1 of 2-step custodian ownership transfer.
    """
    assert msg.sender == self.owner, "Only authorized custodian"
    assert _new_owner != empty(address), "Zero custodian address"
    self.pending_owner = _new_owner
    log OwnershipProposed(current_owner=self.owner, pending_owner=_new_owner)


@external
def accept_owner():
    """
    @notice Step 2 of 2-step custodian ownership transfer.
    """
    assert msg.sender == self.pending_owner, "Not pending custodian"
    old_owner: address = self.owner
    self.owner = msg.sender
    self.pending_owner = empty(address)
    log CustodianUpdated(previous_custodian=old_owner, new_custodian=msg.sender)


@external
def toggle_pause():
    assert msg.sender == self.owner, "Only authorized custodian"
    self.paused = not self.paused
    log PauseToggled(paused=self.paused)
