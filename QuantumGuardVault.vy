# pragma version ^0.4.3

"""
@title QuantumGuardVault (On-Chain Shor-Resistant Two-Phase Commit-Reveal Vault)
@author PT UMKM RUMAHAN DIGITAL — Warga Network Layer-1
@license MIT
@notice Protects native WRG/ETH and ERC-20 treasury reserves against ECDSA (secp256k1)
        quantum key-recovery (Shor's algorithm) using:
          1. Hash-based one-time preimage verification (SHA-256, 128-bit Grover-resistant).
          2. Mandatory two-phase Commit-Reveal with >= 2-block anti-front-running delay
             enforced on BOTH withdrawals AND anchor rotations, preventing mempool hijacking
             even if an attacker compromises ECDSA keys.
          3. Atomic one-time anchor rotation (current_pq_anchor -> next_pq_anchor) on every
             execution so no preimage is ever reusable.
          4. Two-step ownership handover (propose_owner / accept_owner) intended for a
             3-of-5 Safe Multisig governing emergency pause only (owner CANNOT withdraw
             without a valid SHA-256 preimage).
@dev SECURITY ASSUMPTIONS & SCOPE:
     - This contract implements a gas-efficient hash-based Shor-resistant mitigation on EVM
       (not on-chain NIST ML-DSA signature verification, which is complemented at the
       Warga Network backend attestation layer via NIST FIPS 204 ML-DSA-65 and transport
       layer via hybrid X25519MLKEM768).
     - Operators MUST generate high-entropy (>= 256-bit) preimages offline (e.g. air-gapped
       hardware / Shamir-split custody) and NEVER transmit a preimage before its Phase-1
       commit has aged at least min_commit_blocks.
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

event VaultPauseToggled:
    paused: bool

event OwnerProposed:
    currentOwner: indexed(address)
    pendingOwner: indexed(address)

event OwnerTransferred:
    previousOwner: indexed(address)
    newOwner: indexed(address)

ROTATE_DOMAIN: constant(String[16]) = "ROTATE_ANCHOR"

owner: public(address)
pending_owner: public(address)
current_pq_anchor: public(bytes32)
min_commit_blocks: public(uint256)
nonce: public(uint256)
paused: public(bool)
pending_commits: public(HashMap[bytes32, CommitRecord])


@deploy
def __init__(_initial_pq_anchor: bytes32, _min_commit_blocks: uint256):
    """
    @notice Deploy vault with initial SHA-256 anchor and minimum commit-reveal block delay.
    @param _initial_pq_anchor SHA-256 hash of the initial >=32-byte off-chain secret preimage.
    @param _min_commit_blocks Minimum blocks between Phase-1 commit and Phase-2 reveal (>= 2).
    """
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
    """@notice Receive native WRG/ETH deposits into the quantum-guarded treasury."""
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
    """
    @notice Compute the Phase-1 commitment hash for a withdrawal execution.
    @dev Call off-chain (or via local eth_call) so secret_preimage is never broadcast before Phase 2.
    @param secret_preimage Secret bytes whose sha256 equals current_pq_anchor.
    @param next_pq_anchor Fresh SHA-256 anchor for the next vault nonce.
    @param recipient Withdrawal recipient address.
    @param token ERC-20 token address, or zero address for native WRG/ETH.
    @param amount Amount to withdraw.
    @param committer Address that will submit both Phase-1 commit and Phase-2 reveal.
    @param vault_nonce Current vault nonce.
    @return bytes32 Keccak-256 commitment hash to pass to commit_withdrawal.
    """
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


@view
@external
def compute_rotate_commit_hash(
    secret_preimage: Bytes[64],
    next_pq_anchor: bytes32,
    committer: address,
    vault_nonce: uint256
) -> bytes32:
    """
    @notice Compute the domain-separated Phase-1 commitment hash for an anchor rotation.
    @dev Prevents mempool front-running of rotate_anchor() by binding next_pq_anchor and committer.
    @param secret_preimage Secret bytes whose sha256 equals current_pq_anchor.
    @param next_pq_anchor Fresh SHA-256 anchor replacing current_pq_anchor.
    @param committer Address submitting both commit_withdrawal and rotate_anchor.
    @param vault_nonce Current vault nonce.
    @return bytes32 Domain-separated commitment hash for rotate_anchor.
    """
    return keccak256(
        abi_encode(
            ROTATE_DOMAIN,
            secret_preimage,
            next_pq_anchor,
            committer,
            vault_nonce
        )
    )


@external
@nonreentrant
def commit_withdrawal(commit_hash: bytes32):
    """
    @notice Phase 1: Commit an opaque hash on-chain without revealing secret_preimage or recipient.
    @dev Used as Phase-1 commitment for both reveal_and_execute() and rotate_anchor().
    @param commit_hash Output of compute_commit_hash() or compute_rotate_commit_hash().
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
    @notice Phase 2: Reveal SHA-256 preimage after min_commit_blocks delay, rotate anchor, and transfer.
    @dev Enforces strict Checks-Effects-Interactions and atomic one-time anchor consumption.
    @param secret_preimage Off-chain preimage (>= 32 bytes) hashing to current_pq_anchor.
    @param next_pq_anchor New SHA-256 anchor (must differ from current_pq_anchor).
    @param recipient Non-zero destination address for withdrawn funds.
    @param token ERC-20 address or empty(address) for native WRG/ETH.
    @param amount Positive withdrawal amount.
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
    @notice Phase 2: Rotate the SHA-256 quantum anchor without transferring funds.
    @dev Requires a prior Phase-1 commit via commit_withdrawal(compute_rotate_commit_hash(...))
         aged >= min_commit_blocks so mempool front-runners cannot hijack next_pq_anchor.
    @param secret_preimage Off-chain preimage (>= 32 bytes) hashing to current_pq_anchor.
    @param next_pq_anchor New SHA-256 anchor replacing current_pq_anchor.
    """
    assert not self.paused, "VAULT_PAUSED"
    assert len(secret_preimage) >= 32, "PREIMAGE_TOO_SHORT"
    assert next_pq_anchor != empty(bytes32), "INVALID_NEXT_ANCHOR"
    assert next_pq_anchor != self.current_pq_anchor, "ANCHOR_REUSE_FORBIDDEN"
    assert sha256(secret_preimage) == self.current_pq_anchor, "INVALID_PQ_PREIMAGE"

    expected_commit: bytes32 = keccak256(
        abi_encode(
            ROTATE_DOMAIN,
            secret_preimage,
            next_pq_anchor,
            msg.sender,
            self.nonce
        )
    )
    rec: CommitRecord = self.pending_commits[expected_commit]
    assert rec.commit_block > 0, "COMMIT_NOT_FOUND"
    assert rec.committer == msg.sender, "WRONG_COMMITTER"
    assert not rec.consumed, "COMMIT_CONSUMED"
    assert block.number >= rec.commit_block + self.min_commit_blocks, "COMMIT_DELAY_NOT_MET"

    rot_nonce: uint256 = self.nonce
    self.pending_commits[expected_commit].consumed = True
    self.current_pq_anchor = next_pq_anchor
    self.nonce = rot_nonce + 1
    log QuantumAnchorRotated(nonce=rot_nonce, new_pq_anchor=next_pq_anchor)


@external
def toggle_pause():
    """
    @notice Emergency circuit breaker halting new commits, reveals, and rotations.
    @dev Owner (recommended 3-of-5 Safe Multisig) can only pause/unpause, never withdraw funds.
    """
    assert msg.sender == self.owner, "ONLY_OWNER"
    self.paused = not self.paused
    log VaultPauseToggled(paused=self.paused)


@external
def propose_owner(new_owner: address):
    """
    @notice Step 1 of 2-step ownership transfer to prevent accidental admin loss.
    @param new_owner Candidate Safe Multisig or governance address.
    """
    assert msg.sender == self.owner, "ONLY_OWNER"
    assert new_owner != empty(address), "ZERO_ADDRESS"
    self.pending_owner = new_owner
    log OwnerProposed(currentOwner=self.owner, pendingOwner=new_owner)


@external
def accept_owner():
    """@notice Step 2 of 2-step ownership transfer; must be called by pending_owner."""
    assert msg.sender == self.pending_owner, "ONLY_PENDING_OWNER"
    old_owner: address = self.owner
    self.owner = msg.sender
    self.pending_owner = empty(address)
    log OwnerTransferred(previousOwner=old_owner, newOwner=msg.sender)
