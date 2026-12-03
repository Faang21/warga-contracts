# pragma version ^0.4.3
"""
@title Warga Network Merchant KYC Badge NFT (ERC-721 + ERC-5192 Soulbound)
@license MIT
@notice Non-transferable Soulbound e-KYC credential badge for verified Buyers, Sellers, and Drivers.
@dev Enforces ERC-5192 Soulbound non-transferability: all transfer and approval functions revert.
     Stores only SHA-256 identity commitments on-chain (no raw PII).
"""

event Transfer:
    sender: indexed(address)
    receiver: indexed(address)
    tokenId: indexed(uint256)

event Locked:
    tokenId: indexed(uint256)

event Unlocked:
    tokenId: uint256

event OwnershipProposed:
    currentOwner: indexed(address)
    pendingOwner: indexed(address)

event MerchantKYCBadgeMinted:
    tokenId: indexed(uint256)
    recipient: indexed(address)
    storeId: String[64]
    storeName: String[64]
    kycHash: String[66]
    verifiedAt: uint256

event MerchantKYCBadgeRevoked:
    tokenId: indexed(uint256)
    storeId: String[64]
    revokedBy: indexed(address)

event MinterUpdated:
    previousMinter: indexed(address)
    newMinter: indexed(address)

event OwnershipTransferred:
    previousOwner: indexed(address)
    newOwner: indexed(address)

# Metadata
name: public(String[64])
symbol: public(String[32])

# Roles
owner: public(address)
pending_owner: public(address)
minter: public(address)

# Counters
total_supply: public(uint256)
next_token_id: public(uint256)

# ERC-721 State
_owner_of: HashMap[uint256, address]
_balance_of: HashMap[address, uint256]
_token_uri: HashMap[uint256, String[256]]

# Merchant & KYC Registry Mappings
store_to_token_id: public(HashMap[String[64], uint256])
token_to_store_id: public(HashMap[uint256, String[64]])
store_name_of: public(HashMap[uint256, String[64]])
kyc_hash_of: public(HashMap[uint256, String[66]])
verified_at_of: public(HashMap[uint256, uint256])
is_store_verified: public(HashMap[String[64], bool])


@deploy
def __init__():
    self.name = "Warga Verified KYC Badge (SBT)"
    self.symbol = "WRGBADGE"
    self.owner = msg.sender
    self.minter = msg.sender
    self.total_supply = 0
    self.next_token_id = 0


@external
@view
def supportsInterface(interface_id: bytes4) -> bool:
    return (
        interface_id == 0x01ffc9a7  # ERC-165
        or interface_id == 0x80ac58cd  # ERC-721
        or interface_id == 0x5b5e139f  # ERC-721 Metadata
        or interface_id == 0xb45a3c0e  # ERC-5192 Minimal Soulbound NFT
    )


@external
@view
def locked(tokenId: uint256) -> bool:
    assert self._owner_of[tokenId] != empty(address), "Token does not exist"
    return True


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
    return empty(address)


@external
@view
def isApprovedForAll(account: address, operator: address) -> bool:
    return False


@external
def setMinter(new_minter: address):
    assert msg.sender == self.owner, "Only owner"
    assert new_minter != empty(address), "Zero address"
    old_minter: address = self.minter
    self.minter = new_minter
    log MinterUpdated(previousMinter=old_minter, newMinter=new_minter)


@external
def transferOwnership(new_owner: address):
    assert msg.sender == self.owner, "Only owner"
    assert new_owner != empty(address), "Zero address"
    old_owner: address = self.owner
    self.owner = new_owner
    log OwnershipTransferred(previousOwner=old_owner, newOwner=new_owner)


@external
@nonreentrant
def mintBadge(
    recipient: address,
    store_id: String[64],
    store_name: String[64],
    kyc_hash: String[66],
    metadata_uri: String[256]
) -> uint256:
    assert msg.sender == self.owner or msg.sender == self.minter, "Unauthorized minter"
    assert recipient != empty(address), "Zero address"
    assert len(store_id) > 0, "Empty store ID"
    assert not self.is_store_verified[store_id], "Store already verified with badge"

    self.next_token_id += 1
    token_id: uint256 = self.next_token_id
    self.total_supply += 1

    self._owner_of[token_id] = recipient
    self._balance_of[recipient] += 1
    self._token_uri[token_id] = metadata_uri

    self.store_to_token_id[store_id] = token_id
    self.token_to_store_id[token_id] = store_id
    self.store_name_of[token_id] = store_name
    self.kyc_hash_of[token_id] = kyc_hash
    self.verified_at_of[token_id] = block.timestamp
    self.is_store_verified[store_id] = True

    log Transfer(sender=empty(address), receiver=recipient, tokenId=token_id)
    log Locked(tokenId=token_id)
    log MerchantKYCBadgeMinted(
        tokenId=token_id,
        recipient=recipient,
        storeId=store_id,
        storeName=store_name,
        kycHash=kyc_hash,
        verifiedAt=block.timestamp
    )

    return token_id


@external
@nonreentrant
def revokeBadge(tokenId: uint256):
    assert msg.sender == self.owner or msg.sender == self.minter, "Unauthorized revoker"
    holder: address = self._owner_of[tokenId]
    assert holder != empty(address), "Token does not exist"

    store_id: String[64] = self.token_to_store_id[tokenId]

    self._owner_of[tokenId] = empty(address)
    self._balance_of[holder] -= 1
    self.total_supply -= 1
    self._token_uri[tokenId] = ""
    self.is_store_verified[store_id] = False
    self.store_to_token_id[store_id] = 0

    log Unlocked(tokenId=tokenId)
    log Transfer(sender=holder, receiver=empty(address), tokenId=tokenId)
    log MerchantKYCBadgeRevoked(tokenId=tokenId, storeId=store_id, revokedBy=msg.sender)


# --- Strict ERC-5192 Soulbound Enforcement: Transfers & Approvals Permanently Disabled ---

@external
def approve(approved: address, tokenId: uint256):
    raise "Soulbound: approvals are disabled"


@external
def setApprovalForAll(operator: address, approved: bool):
    raise "Soulbound: operator approvals are disabled"


@external
def transferFrom(sender: address, receiver: address, tokenId: uint256):
    raise "Soulbound: token is non-transferable"


@external
def safeTransferFrom(
    sender: address,
    receiver: address,
    tokenId: uint256,
    data: Bytes[1024] = b""
):
    raise "Soulbound: token is non-transferable"


@external
def proposeOwnership(new_owner: address):
    """Step 1 of 2-step ownership handover."""
    assert msg.sender == self.owner, "Only owner"
    assert new_owner != empty(address), "Zero address"
    self.pending_owner = new_owner
    log OwnershipProposed(currentOwner=self.owner, pendingOwner=new_owner)


@external
def acceptOwnership():
    """Step 2 of 2-step ownership handover."""
    assert msg.sender == self.pending_owner, "Only pending owner"
    old_owner: address = self.owner
    self.owner = msg.sender
    self.pending_owner = empty(address)
    log OwnershipTransferred(previousOwner=old_owner, newOwner=msg.sender)
