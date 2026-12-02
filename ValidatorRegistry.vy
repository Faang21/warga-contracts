# pragma version ^0.4.3
"""
@title ValidatorRegistry
@license MIT
@notice Governance-managed validator registry with stake weight tracking and slashing penalties.
@dev Prevents re-registration of previously jailed validator IDs and enforces non-zero governance.
"""

event ValidatorRegistered:
    val_id: indexed(bytes32)
    node_pubkey: indexed(address)
    voting_signer: address
    treasury_authority: address
    tier: String[32]
    stake_weight: uint256

event ValidatorSlashed:
    val_id: indexed(bytes32)
    slasher: indexed(address)
    penalty_weight: uint256
    reason: String[64]

struct Validator:
    node_pubkey: address
    voting_signer: address
    treasury_authority: address
    tier: String[32]
    region: String[64]
    stake_weight: uint256
    slashing_count: uint256
    is_active: bool
    is_jailed: bool

validators: public(HashMap[bytes32, Validator])
validator_keys: public(DynArray[bytes32, 64])

total_active_weight: public(uint256)
governance: public(address)


@deploy
def __init__(_governance: address):
    assert _governance != empty(address), "Zero governance address"
    self.governance = _governance


@external
def register_validator(
    val_id: bytes32,
    node_pubkey: address,
    voting_signer: address,
    treasury_authority: address,
    tier: String[32],
    region: String[64],
    stake_weight: uint256
):
    assert msg.sender == self.governance, "Only governance"
    assert not self.validators[val_id].is_active, "Validator already active"
    assert not self.validators[val_id].is_jailed, "Validator ID previously jailed"
    assert node_pubkey != empty(address), "Zero node pubkey"
    assert voting_signer != empty(address), "Zero voting signer"
    assert treasury_authority != empty(address), "Zero treasury authority"
    assert stake_weight > 0, "Stake weight must be > 0"

    self.validators[val_id] = Validator(
        node_pubkey=node_pubkey,
        voting_signer=voting_signer,
        treasury_authority=treasury_authority,
        tier=tier,
        region=region,
        stake_weight=stake_weight,
        slashing_count=0,
        is_active=True,
        is_jailed=False
    )
    self.validator_keys.append(val_id)
    self.total_active_weight += stake_weight

    log ValidatorRegistered(
        val_id=val_id,
        node_pubkey=node_pubkey,
        voting_signer=voting_signer,
        treasury_authority=treasury_authority,
        tier=tier,
        stake_weight=stake_weight
    )


@external
def slash_validator(val_id: bytes32, penalty: uint256, reason: String[64]):
    assert msg.sender == self.governance, "Only governance"
    assert self.validators[val_id].is_active, "Validator not active"
    assert not self.validators[val_id].is_jailed, "Validator already jailed"
    assert penalty > 0, "Penalty must be > 0"

    self.validators[val_id].slashing_count += 1
    if self.validators[val_id].stake_weight <= penalty:
        self.total_active_weight -= self.validators[val_id].stake_weight
        self.validators[val_id].stake_weight = 0
        self.validators[val_id].is_jailed = True
        self.validators[val_id].is_active = False
    else:
        self.validators[val_id].stake_weight -= penalty
        self.total_active_weight -= penalty

    log ValidatorSlashed(
        val_id=val_id,
        slasher=msg.sender,
        penalty_weight=penalty,
        reason=reason
    )
