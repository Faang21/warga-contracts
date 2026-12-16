# pragma version ^0.4.3
"""
@title WrgVault
@license MIT
@notice Multi-signature treasury & reserve vault for Warga Network and BNB Smart Chain (BSC) deployment.
@dev Enforces unique signers, M-of-N quorum confirmations, @nonreentrant execution,
     and native ETH/gas-token deposits via payable __default__.
"""

from ethereum.ercs import IERC20

event Deposit:
    sender: indexed(address)
    token: indexed(address)
    amount: uint256

event ProposalCreated:
    proposal_id: indexed(uint256)
    target: indexed(address)
    token: indexed(address)
    amount: uint256
    description: String[100]

event ProposalSigned:
    proposal_id: indexed(uint256)
    signer: indexed(address)

event ProposalExecuted:
    proposal_id: indexed(uint256)
    target: indexed(address)
    amount: uint256

struct Proposal:
    target: address
    token: address
    amount: uint256
    description: String[100]
    confirmations: uint256
    executed: bool

is_signer: public(HashMap[address, bool])
signers: public(DynArray[address, 16])
threshold: public(uint256)

proposals: public(HashMap[uint256, Proposal])
proposal_signed: public(HashMap[uint256, HashMap[address, bool]])
proposal_count: public(uint256)


@deploy
def __init__(_signers: DynArray[address, 16], _threshold: uint256):
    assert len(_signers) >= _threshold, "Signer count below threshold"
    assert _threshold > 0, "Threshold must be > 0"

    self.threshold = _threshold
    for s: address in _signers:
        assert s != empty(address), "Zero signer address"
        assert not self.is_signer[s], "Duplicate signer address"
        self.is_signer[s] = True
        self.signers.append(s)


@external
@payable
def __default__():
    if msg.value > 0:
        log Deposit(sender=msg.sender, token=empty(address), amount=msg.value)


@external
def propose_transfer(target: address, token: address, amount: uint256, description: String[100]) -> uint256:
    assert self.is_signer[msg.sender], "Only authorized signer"
    assert target != empty(address), "Zero target address"
    assert amount > 0, "Amount must be > 0"

    pid: uint256 = self.proposal_count
    self.proposals[pid] = Proposal(
        target=target,
        token=token,
        amount=amount,
        description=description,
        confirmations=1,
        executed=False
    )
    self.proposal_signed[pid][msg.sender] = True
    self.proposal_count += 1

    log ProposalCreated(proposal_id=pid, target=target, token=token, amount=amount, description=description)
    log ProposalSigned(proposal_id=pid, signer=msg.sender)
    return pid


@external
def confirm_proposal(proposal_id: uint256):
    assert self.is_signer[msg.sender], "Only authorized signer"
    assert proposal_id < self.proposal_count, "Invalid proposal ID"
    assert not self.proposals[proposal_id].executed, "Proposal already executed"
    assert not self.proposal_signed[proposal_id][msg.sender], "Signer already confirmed"

    self.proposal_signed[proposal_id][msg.sender] = True
    self.proposals[proposal_id].confirmations += 1

    log ProposalSigned(proposal_id=proposal_id, signer=msg.sender)


@external
@nonreentrant
def execute_proposal(proposal_id: uint256):
    assert self.is_signer[msg.sender], "Only authorized signer"
    assert proposal_id < self.proposal_count, "Invalid proposal ID"
    prop: Proposal = self.proposals[proposal_id]
    assert not prop.executed, "Proposal already executed"
    assert prop.confirmations >= self.threshold, "Quorum not reached"

    self.proposals[proposal_id].executed = True

    if prop.token == empty(address):
        assert self.balance >= prop.amount, "Insufficient native balance"
        send(prop.target, prop.amount)
    else:
        success: bool = extcall IERC20(prop.token).transfer(prop.target, prop.amount)
        assert success, "ERC-20 transfer failed"

    log ProposalExecuted(proposal_id=proposal_id, target=prop.target, amount=prop.amount)
