# pragma version ^0.4.0
"""
@title Warga Network Merchant KYC Badge NFT (ERC-721)
@notice Sertifikat Lencana Toko Terverifikasi e-KYC Warga Network (Chain ID: 882026)
@dev Vyper v0.4.3 Native Implementation
"""

# ERC-721 Standard Implementation

event Transfer:
    sender: indexed(address)
    receiver: indexed(address)
    tokenId: indexed(uint256)

event Approval:
    owner: indexed(address)
    approved: indexed(address)
    tokenId: indexed(uint256)

event ApprovalForAll:
    owner: indexed(address)
    operator: indexed(address)
    approved: bool

event MerchantKYCBadgeMinted:
    tokenId: indexed(uint256)
    recipient: indexed(address)
    storeId: String[64]
    storeName: String[64]
    kycHash: String[66]
    verifiedAt: uint256

# Metadata
name: public(String[64])
symbol: public(String[32])

# Roles
owner: public(address)
minter: public(address)

# Counters & Supply
total_supply: public(uint256)

# ERC721 State
_owner_of: HashMap[uint256, address]
_balance_of: HashMap[address, uint256]
_token_approvals: HashMap[uint256, address]
_operator_approvals: HashMap[address, HashMap[address, bool]]
_token_uri: HashMap[uint256, String[256]]

# Merchant & KYC Registry Mappings
store_to_token_id: public(HashMap[String[64], uint256])
store_name_of: public(HashMap[uint256, String[64]])
kyc_hash_of: public(HashMap[uint256, String[66]])
verified_at_of: public(HashMap[uint256, uint256])
is_store_verified: public(HashMap[String[64], bool])


@deploy
def __init__():
    self.name = "Warga Verified Merchant NFT"
    self.symbol = "WRGBADGE"
    self.owner = msg.sender
    self.minter = msg.sender
    self.total_supply = 0


@external
@view
def supportsInterface(interface_id: bytes4) -> bool:
    return (
        interface_id == 0x01ffc9a7
        or interface_id == 0x80ac58cd
        or interface_id == 0x5b5e139f
    )


@external
@view
def balanceOf(account: address) -> uint256:
    assert account != empty(address), "Zero address"
    return self._balance_of[account]


@external
@view
def ownerOf(tokenId: uint256) -> address:
    owner_addr: address = self._owner_of[tokenId]
    assert owner_addr != empty(address), "Token does not exist"
    return owner_addr


@external
@view
def tokenURI(tokenId: uint256) -> String[256]:
    assert self._owner_of[tokenId] != empty(address), "Token does not exist"
    return self._token_uri[tokenId]


@external
@view
def getApproved(tokenId: uint256) -> address:
    assert self._owner_of[tokenId] != empty(address), "Token does not exist"
    return self._token_approvals[tokenId]


@external
@view
def isApprovedForAll(owner: address, operator: address) -> bool:
    return self._operator_approvals[owner][operator]


@external
def setMinter(new_minter: address):
    assert msg.sender == self.owner, "Only owner"
    assert new_minter != empty(address), "Zero address"
    self.minter = new_minter


@external
def mintBadge(
    recipient: address,
    store_id: String[64],
    store_name: String[64],
    kyc_hash: String[66],
    metadata_uri: String[256]
) -> uint256:
    assert msg.sender == self.owner or msg.sender == self.minter, "Unauthorized minter"
    assert recipient != empty(address), "Zero address"
    assert not self.is_store_verified[store_id], "Store already verified with badge"

    self.total_supply += 1
    token_id: uint256 = self.total_supply

    self._owner_of[token_id] = recipient
    self._balance_of[recipient] += 1
    self._token_uri[token_id] = metadata_uri

    self.store_to_token_id[store_id] = token_id
    self.store_name_of[token_id] = store_name
    self.kyc_hash_of[token_id] = kyc_hash
    self.verified_at_of[token_id] = block.timestamp
    self.is_store_verified[store_id] = True

    log Transfer(sender=empty(address), receiver=recipient, tokenId=token_id)
    log MerchantKYCBadgeMinted(tokenId=token_id, recipient=recipient, storeId=store_id, storeName=store_name, kycHash=kyc_hash, verifiedAt=block.timestamp)

    return token_id


@external
def approve(approved: address, tokenId: uint256):
    owner_addr: address = self._owner_of[tokenId]
    assert owner_addr != empty(address), "Token does not exist"
    assert msg.sender == owner_addr or self._operator_approvals[owner_addr][msg.sender], "Not authorized"
    self._token_approvals[tokenId] = approved
    log Approval(owner=owner_addr, approved=approved, tokenId=tokenId)


@external
def setApprovalForAll(operator: address, approved: bool):
    assert operator != msg.sender, "Approve to caller"
    self._operator_approvals[msg.sender][operator] = approved
    log ApprovalForAll(owner=msg.sender, operator=operator, approved=approved)


@internal
def _transfer(sender: address, receiver: address, tokenId: uint256):
    assert self._owner_of[tokenId] == sender, "Sender not owner"
    assert receiver != empty(address), "Zero receiver"
    assert (
        msg.sender == sender
        or msg.sender == self._token_approvals[tokenId]
        or self._operator_approvals[sender][msg.sender]
    ), "Not authorized"

    self._balance_of[sender] -= 1
    self._balance_of[receiver] += 1
    self._owner_of[tokenId] = receiver
    self._token_approvals[tokenId] = empty(address)

    log Transfer(sender=sender, receiver=receiver, tokenId=tokenId)


@external
def transferFrom(sender: address, receiver: address, tokenId: uint256):
    self._transfer(sender, receiver, tokenId)


@external
def safeTransferFrom(
    sender: address,
    receiver: address,
    tokenId: uint256,
    data: Bytes[1024] = b""
):
    self._transfer(sender, receiver, tokenId)
