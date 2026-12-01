# pragma version ^0.4.0

"""
@title WrgVault
@license MIT
@notice Brankas Cadangan Likuiditas & Treasury Multi-Sig Konsorsium Warga Network
@dev Memerlukan persetujuan quorum (e.g. 6 dari 8 validator konsorsium)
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
    assert len(_signers) >= _threshold, "Jumlah signer kurang dari threshold"
    assert _threshold > 0, "Threshold harus > 0"
    
    self.signers = _signers
    self.threshold = _threshold
    for s: address in _signers:
        assert s != empty(address), "Signer tidak boleh nol"
        self.is_signer[s] = True

@external
def propose_transfer(target: address, token: address, amount: uint256, description: String[100]) -> uint256:
    assert self.is_signer[msg.sender], "Hanya signer konsorsium resmi"
    assert target != empty(address), "Target tidak boleh nol"
    assert amount > 0, "Amount harus > 0"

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
    assert self.is_signer[msg.sender], "Hanya signer konsorsium resmi"
    assert proposal_id < self.proposal_count, "Proposal ID tidak valid"
    assert not self.proposals[proposal_id].executed, "Proposal sudah dieksekusi"
    assert not self.proposal_signed[proposal_id][msg.sender], "Sudah menandatangani proposal"

    self.proposal_signed[proposal_id][msg.sender] = True
    self.proposals[proposal_id].confirmations += 1

    log ProposalSigned(proposal_id=proposal_id, signer=msg.sender)

@external
@nonreentrant
def execute_proposal(proposal_id: uint256):
    assert proposal_id < self.proposal_count, "Proposal ID tidak valid"
    prop: Proposal = self.proposals[proposal_id]
    assert not prop.executed, "Proposal sudah dieksekusi"
    assert prop.confirmations >= self.threshold, "Quorum tanda tangan belum tercapai"

    self.proposals[proposal_id].executed = True

    if prop.token == empty(address):
        send(prop.target, prop.amount)
    else:
        success: bool = extcall IERC20(prop.token).transfer(prop.target, prop.amount)
        assert success, "Gagal transfer token"

    log ProposalExecuted(proposal_id=proposal_id, target=prop.target, amount=prop.amount)
