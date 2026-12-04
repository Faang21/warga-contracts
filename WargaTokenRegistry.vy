# pragma version ^0.4.3
"""
@title Warga Network On-Chain Token & Logo Registry (Chain ID 882026)
@license MIT
@notice Canonical on-chain directory mapping every verified Warga Network Layer-1 token
        (WRG, IDR, USDT, USDC, JPY, MYR, THB, SGD, AUD, VND, KHR, BND, PHP) to its
        contract address, decimals, ISO country code, verified logo URI, and country flag URI.
@dev Enables wallets, DEX frontends, block explorers, and SDKs to resolve token branding
     directly from on-chain state without trusting off-chain lists.
"""

struct TokenMetadata:
    token_address: address
    symbol: String[12]
    name: String[48]
    country_code: String[8]
    logo_uri: String[256]
    flag_uri: String[256]
    decimals: uint8
    verified: bool

event TokenRegistered:
    token_address: indexed(address)
    symbol: String[12]
    country_code: String[8]
    logo_uri: String[256]
    flag_uri: String[256]

event TokenVerificationUpdated:
    token_address: indexed(address)
    verified: bool

event GovernanceProposed:
    current_governance: indexed(address)
    pending_governance: indexed(address)

event GovernanceUpdated:
    previous_governance: indexed(address)
    new_governance: indexed(address)

governance: public(address)
pending_governance: public(address)

token_count: public(uint256)
token_at: public(HashMap[uint256, address])
metadata_by_address: public(HashMap[address, TokenMetadata])
address_by_symbol: public(HashMap[String[12], address])


@deploy
def __init__(_governance: address):
    assert _governance != empty(address), "Zero governance address"
    self.governance = _governance


@external
def register_token(
    _token_address: address,
    _symbol: String[12],
    _name: String[48],
    _country_code: String[8],
    _logo_uri: String[256],
    _flag_uri: String[256],
    _decimals: uint8,
):
    """
    @notice Registers or updates a verified L1 token with its canonical logo and flag URI.
    """
    assert msg.sender == self.governance, "Only governance"
    assert _token_address != empty(address), "Zero token address"
    assert len(_symbol) > 0, "Empty symbol"
    assert len(_name) > 0, "Empty name"
    assert len(_logo_uri) > 0, "Empty logo URI"
    assert len(_flag_uri) > 0, "Empty flag URI"
    assert _decimals <= 18, "Decimals exceed 18"

    existing: TokenMetadata = self.metadata_by_address[_token_address]
    if existing.token_address == empty(address):
        self.token_at[self.token_count] = _token_address
        self.token_count += 1

    self.metadata_by_address[_token_address] = TokenMetadata(
        token_address=_token_address,
        symbol=_symbol,
        name=_name,
        country_code=_country_code,
        logo_uri=_logo_uri,
        flag_uri=_flag_uri,
        decimals=_decimals,
        verified=True,
    )
    self.address_by_symbol[_symbol] = _token_address

    log TokenRegistered(
        token_address=_token_address,
        symbol=_symbol,
        country_code=_country_code,
        logo_uri=_logo_uri,
        flag_uri=_flag_uri,
    )


@external
def set_verified(_token_address: address, _verified: bool):
    assert msg.sender == self.governance, "Only governance"
    assert self.metadata_by_address[_token_address].token_address != empty(address), "Token not registered"
    self.metadata_by_address[_token_address].verified = _verified
    log TokenVerificationUpdated(token_address=_token_address, verified=_verified)


@external
@view
def get_token_by_symbol(_symbol: String[12]) -> TokenMetadata:
    addr: address = self.address_by_symbol[_symbol]
    assert addr != empty(address), "Symbol not registered"
    return self.metadata_by_address[addr]


@external
def propose_governance(_new_governance: address):
    assert msg.sender == self.governance, "Only governance"
    assert _new_governance != empty(address), "Zero governance address"
    self.pending_governance = _new_governance
    log GovernanceProposed(current_governance=self.governance, pending_governance=_new_governance)


@external
def accept_governance():
    assert msg.sender == self.pending_governance, "Not pending governance"
    old_gov: address = self.governance
    self.governance = msg.sender
    self.pending_governance = empty(address)
    log GovernanceUpdated(previous_governance=old_gov, new_governance=msg.sender)
