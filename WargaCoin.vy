# pragma version ^0.4.3
"""
@title WargaCoin ($WRG) v2
@license MIT
@notice Native utility & governance ERC-20 token for Warga Network (Chain ID 882026) and BNB Smart Chain (BSC) integration.
@dev 100% Fixed Supply (1,000,000,000 WRG) minted at genesis into 4 dedicated allocation vaults.
     ZERO post-genesis mint functions exist anywhere in this contract; supply is strictly deflationary via burn().
     v2 Hardening: Emergency pause blocks transfer, transferFrom, approve, and burn; 2-step governance handover.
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

event FeeBurned:
    burner: indexed(address)
    amount: uint256

event EmergencyPauseToggled:
    paused: bool

event GovernanceProposed:
    currentGovernance: indexed(address)
    pendingGovernance: indexed(address)

event GovernanceUpdated:
    previousGovernance: indexed(address)
    newGovernance: indexed(address)

name: public(String[32])
symbol: public(String[10])
decimals: public(uint8)
totalSupply: public(uint256)

MAX_SUPPLY: public(constant(uint256)) = 1_000_000_000 * 10**18
POC_ECOSYSTEM_ALLOC: public(constant(uint256)) = 400_000_000 * 10**18
TREASURY_LP_ALLOC: public(constant(uint256)) = 200_000_000 * 10**18
VALIDATOR_STAKING_ALLOC: public(constant(uint256)) = 200_000_000 * 10**18
CORE_STRATEGIC_ALLOC: public(constant(uint256)) = 200_000_000 * 10**18

balanceOf: public(HashMap[address, uint256])
allowance: public(HashMap[address, HashMap[address, uint256]])

governance_multisig: public(address)
pending_governance_multisig: public(address)
paused: public(bool)
total_burned: public(uint256)


@deploy
def __init__(
    _poc_ecosystem_vault: address,
    _treasury_lp_vault: address,
    _validator_treasury: address,
    _core_strategic_vault: address,
    _governance_multisig: address
):
    assert _poc_ecosystem_vault != empty(address), "Zero PoC vault"
    assert _treasury_lp_vault != empty(address), "Zero treasury LP vault"
    assert _validator_treasury != empty(address), "Zero validator treasury"
    assert _core_strategic_vault != empty(address), "Zero core strategic vault"
    assert _governance_multisig != empty(address), "Zero governance multisig"

    self.name = "Warga Coin"
    self.symbol = "WRG"
    self.decimals = 18
    self.governance_multisig = _governance_multisig
    self.paused = False

    self.totalSupply = MAX_SUPPLY
    self.balanceOf[_poc_ecosystem_vault] += POC_ECOSYSTEM_ALLOC
    self.balanceOf[_treasury_lp_vault] += TREASURY_LP_ALLOC
    self.balanceOf[_validator_treasury] += VALIDATOR_STAKING_ALLOC
    self.balanceOf[_core_strategic_vault] += CORE_STRATEGIC_ALLOC

    log Transfer(sender=empty(address), receiver=_poc_ecosystem_vault, value=POC_ECOSYSTEM_ALLOC)
    log Transfer(sender=empty(address), receiver=_treasury_lp_vault, value=TREASURY_LP_ALLOC)
    log Transfer(sender=empty(address), receiver=_validator_treasury, value=VALIDATOR_STAKING_ALLOC)
    log Transfer(sender=empty(address), receiver=_core_strategic_vault, value=CORE_STRATEGIC_ALLOC)


@external
def transfer(to: address, amount: uint256) -> bool:
    assert not self.paused, "Contract paused"
    assert to != empty(address), "Zero recipient"
    assert self.balanceOf[msg.sender] >= amount, "Insufficient balance"

    self.balanceOf[msg.sender] -= amount
    self.balanceOf[to] += amount
    log Transfer(sender=msg.sender, receiver=to, value=amount)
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
def burn(amount: uint256) -> bool:
    assert not self.paused, "Contract paused"
    assert amount > 0, "Zero burn amount"
    assert self.balanceOf[msg.sender] >= amount, "Insufficient balance to burn"
    self.balanceOf[msg.sender] -= amount
    self.totalSupply -= amount
    self.total_burned += amount

    log FeeBurned(burner=msg.sender, amount=amount)
    log Transfer(sender=msg.sender, receiver=empty(address), value=amount)
    return True


@external
def propose_governance_multisig(_new_governance: address):
    """Step 1 of 2-step governance multisig handover."""
    assert msg.sender == self.governance_multisig, "Only governance multisig"
    assert _new_governance != empty(address), "Zero governance address"
    self.pending_governance_multisig = _new_governance
    log GovernanceProposed(currentGovernance=self.governance_multisig, pendingGovernance=_new_governance)


@external
def accept_governance_multisig():
    """Step 2 of 2-step governance multisig handover."""
    assert msg.sender == self.pending_governance_multisig, "Only pending governance"
    old_gov: address = self.governance_multisig
    self.governance_multisig = msg.sender
    self.pending_governance_multisig = empty(address)
    log GovernanceUpdated(previousGovernance=old_gov, newGovernance=msg.sender)


@external
def toggle_pause():
    assert msg.sender == self.governance_multisig, "Only governance multisig"
    self.paused = not self.paused
    log EmergencyPauseToggled(paused=self.paused)
