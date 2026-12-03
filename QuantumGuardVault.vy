# pragma version ^0.4.3

"""
@title QuantumGuardVault (On-Chain Shor-Resistant Two-Phase Commit-Reveal Vault)
@author PT UMKM RUMAHAN DIGITAL — Warga Network Layer-1
@notice Protects native WRG/ETH and ERC-20 treasury reserves against ECDSA (secp256k1)
        quantum key-recovery (Shor's algorithm) using:
          1. Hash-based one-time preimage verification (SHA-256, 128-bit Grover-resistant).
          2. Mandatory two-phase Commit-Reveal with >= 2-block anti-front-running delay,
             preventing mempool hijacking even if an attacker compromises ECDSA keys.
          3. Atomic one-time anchor rotation (current_pq_anchor -> next_pq_anchor) on every
             execution so no preimage is ever reusable.
"""

interface IERC20:
    def transfer(receiver: address, amount: uint256) -> bool: nonpayable

struct CommitRecord:
    committer: address
    commit_block: uint256
    consumed: bool

event Deposit:
    sender: indexed(address)
    amount: uint256

event WithdrawalCommitted:
    commit_hash: indexed(bytes32)
    committer: indexed(address)
    commit_block: uint256

event QuantumWithdrawalExecuted:
    nonce: indexed(uint256)
    recipient: indexed(address)
    token: address
    amount: uint256
    new_pq_anchor: bytes32

event QuantumAnchorRotated:
    nonce: indexed(uint256)
    new_pq_anchor: bytes32

owner: public(address)
current_pq_anchor: public(bytes32)
min_commit_blocks: public(uint256)
nonce: public(uint256)
paused: public(bool)
pending_commits: public(HashMap[bytes32, CommitRecord])

@deploy
def __init__(_initial_pq_anchor: bytes32, _min_commit_blocks: uint256):
    assert _initial_pq_anchor != empty(bytes32), "INVALID_ANCHOR"
    assert _min_commit_blocks >= 2, "MIN_DELAY_2_BLOCKS"
    self.owner = msg.sender
    self.current_pq_anchor = _initial_pq_anchor
    self.min_commit_blocks = _min_commit_blocks
    self.nonce = 0
    self.paused = False

@payable
@external
def __default__():
    if msg.value > 0:
        log Deposit(sender=msg.sender, amount=msg.value)

@view
@external
def compute_commit_hash(
    secret_preimage: Bytes[64],
    next_pq_anchor: bytes32,
    recipient: address,
    token: address,
    amount: uint256,
    committer: address,
    vault_nonce: uint256
) -> bytes32:
    return keccak256(
        abi_encode(
            secret_preimage,
            next_pq_anchor,
            recipient,
            token,
            amount,
            committer,
            vault_nonce
        )
    )

@external
@nonreentrant
def commit_withdrawal(commit_hash: bytes32):
    """
    Phase 1: Commit opaque hash on-chain without revealing secret_preimage or recipient.
    Even if an attacker steals msg.sender's ECDSA key, they cannot forge a valid preimage.
    """
    assert not self.paused, "VAULT_PAUSED"
    assert commit_hash != empty(bytes32), "EMPTY_COMMIT"
    assert self.pending_commits[commit_hash].commit_block == 0, "COMMIT_EXISTS"
    self.pending_commits[commit_hash] = CommitRecord(
        committer=msg.sender,
        commit_block=block.number,
        consumed=False
    )
    log WithdrawalCommitted(
        commit_hash=commit_hash,
        committer=msg.sender,
        commit_block=block.number
    )

@external
@nonreentrant
def reveal_and_execute(
    secret_preimage: Bytes[64],
    next_pq_anchor: bytes32,
    recipient: address,
    token: address,
    amount: uint256
):
    """
    Phase 2: Reveal SHA-256 preimage matching current_pq_anchor after min_commit_blocks delay,
    atomically rotate to next_pq_anchor (one-time use), and transfer funds (CEI pattern).
    """
    assert not self.paused, "VAULT_PAUSED"
    assert len(secret_preimage) >= 32, "PREIMAGE_TOO_SHORT"
    assert recipient != empty(address), "INVALID_RECIPIENT"
    assert amount > 0, "ZERO_AMOUNT"
    assert next_pq_anchor != empty(bytes32), "INVALID_NEXT_ANCHOR"
    assert next_pq_anchor != self.current_pq_anchor, "ANCHOR_REUSE_FORBIDDEN"

    # 1. Quantum-safe hash-preimage proof (Shor-immune: requires SHA-256 inversion)
    assert sha256(secret_preimage) == self.current_pq_anchor, "INVALID_PQ_PREIMAGE"

    # 2. Verify finalized Phase-1 commit binding exact recipient, amount, next_anchor & committer
    expected_commit: bytes32 = keccak256(
        abi_encode(
            secret_preimage,
            next_pq_anchor,
            recipient,
            token,
            amount,
            msg.sender,
            self.nonce
        )
    )
    rec: CommitRecord = self.pending_commits[expected_commit]
    assert rec.commit_block > 0, "COMMIT_NOT_FOUND"
    assert rec.committer == msg.sender, "WRONG_COMMITTER"
    assert not rec.consumed, "COMMIT_CONSUMED"
    assert block.number >= rec.commit_block + self.min_commit_blocks, "COMMIT_DELAY_NOT_MET"

    # 3. Effects BEFORE Interactions (strict CEI + atomic one-time anchor rotation)
    exec_nonce: uint256 = self.nonce
    self.pending_commits[expected_commit].consumed = True
    self.current_pq_anchor = next_pq_anchor
    self.nonce = exec_nonce + 1

    # 4. Interactions
    if token == empty(address):
        assert self.balance >= amount, "INSUFFICIENT_NATIVE_BALANCE"
        send(recipient, amount)
    else:
        ok: bool = extcall IERC20(token).transfer(recipient, amount)
        assert ok, "ERC20_TRANSFER_FAILED"

    log QuantumWithdrawalExecuted(
        nonce=exec_nonce,
        recipient=recipient,
        token=token,
        amount=amount,
        new_pq_anchor=next_pq_anchor
    )

@external
@nonreentrant
def rotate_anchor(secret_preimage: Bytes[64], next_pq_anchor: bytes32):
    """
    Rotate the SHA-256 quantum anchor without transferring funds (requires valid preimage).
    """
    assert len(secret_preimage) >= 32, "PREIMAGE_TOO_SHORT"
    assert next_pq_anchor != empty(bytes32), "INVALID_NEXT_ANCHOR"
    assert next_pq_anchor != self.current_pq_anchor, "ANCHOR_REUSE_FORBIDDEN"
    assert sha256(secret_preimage) == self.current_pq_anchor, "INVALID_PQ_PREIMAGE"

    rot_nonce: uint256 = self.nonce
    self.current_pq_anchor = next_pq_anchor
    self.nonce = rot_nonce + 1
    log QuantumAnchorRotated(nonce=rot_nonce, new_pq_anchor=next_pq_anchor)

@external
def toggle_pause():
    assert msg.sender == self.owner, "ONLY_OWNER"
    self.paused = not self.paused
