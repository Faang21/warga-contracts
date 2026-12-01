# pragma version ^0.4.0

"""
@title ValidatorRegistry
@license MIT
@notice Registri Validator Konsorsium Tier-1 & Sentry Node Tier-2 Warga Network
@dev Mengelola registrasi node, bobot voting, dan penalti slashing konsensus.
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
    assert msg.sender == self.governance, "Hanya governance konsorsium"
    assert not self.validators[val_id].is_active, "Validator ID sudah terdaftar"
    assert node_pubkey != empty(address), "Node pubkey tidak boleh nol"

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
    assert msg.sender == self.governance, "Hanya konsensus governance"
    assert self.validators[val_id].is_active, "Validator tidak aktif"
    assert not self.validators[val_id].is_jailed, "Validator sudah di-jail"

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
