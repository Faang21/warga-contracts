"""
Warga Network L1 - Official Titanoboa (v0.2.8) + Vyper (v0.4.3) Security & Invariant Audit Suite (v2.2.0).
Covers all 14 production Vyper 0.4.3 smart contracts + 17,500 live property-based invariant fuzz iterations:
  - 10,000-iteration adversarial fuzz on WrgVault.vy
  - 5,000-iteration compromised-ECDSA quantum attacker fuzz on QuantumGuardVault.vy
  - 1,000-iteration M-of-N oracle, swap & LP share conservation fuzz on WargaMultiCurrencyVault.vy (v2.2)
  - 500-iteration constant-product (x * y >= k) AMM fuzz on WargaSwapV3Pool.vy
  - 500-iteration M-of-N multi-relayer, optimistic challenge & Guardian veto fuzz on WargaBridgeVault.vy (v2.2)
  - 500-iteration partial split & 14-day abandoned-dispute failsafe fuzz on MerchantEscrow.vy (v2.2)
  - Full v2.2 hardening checks: Escrow expiry/dispute freeze/evidence/split/14d failsafe, 24h custodial
    daily mint cap, complete WargaCoin pause, AMM & MultiCurrencyVault guaranteed LP exit, 2-step handovers,
    and stray-token recovery guards.
"""
import glob
import hashlib
import os
import random
import re
import subprocess
import boa
import pytest

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
CONTRACTS_DIR = (
    os.path.join(REPO_ROOT, "vyper")
    if os.path.isdir(os.path.join(REPO_ROOT, "vyper"))
    and glob.glob(os.path.join(REPO_ROOT, "vyper", "*.vy"))
    else REPO_ROOT
)
ZERO_ADDR = "0x0000000000000000000000000000000000000000"


def test_all_14_contracts_compile_clean_and_zero_dangerous_opcodes():
    """Verify all 14 Vyper 0.4.3 contracts compile with 0 warnings, 0 SELFDESTRUCT, 0 DELEGATECALL."""
    files = sorted(glob.glob(os.path.join(CONTRACTS_DIR, "*.vy")))
    assert len(files) == 14, f"Expected 14 contracts in {CONTRACTS_DIR}, found {len(files)}"
    total_runtime_bytes = 0
    for f in files:
        p_rt = subprocess.run(["vyper", "-f", "bytecode_runtime", f], capture_output=True, text=True)
        p_asm = subprocess.run(["vyper", "-f", "asm", f], capture_output=True, text=True)
        assert p_rt.returncode == 0 and p_asm.returncode == 0, f"Compilation failed for {f}: {p_rt.stderr}"
        assert p_rt.stderr.strip() == "", f"Compiler warning in {f}: {p_rt.stderr}"
        bc = bytes.fromhex(p_rt.stdout.strip().removeprefix("0x"))
        total_runtime_bytes += len(bc)
        asm_tokens = re.findall(r"\b[A-Z0-9_]+\b", p_asm.stdout)
        assert "SELFDESTRUCT" not in asm_tokens, f"SELFDESTRUCT found in {os.path.basename(f)}"
        assert "DELEGATECALL" not in asm_tokens, f"DELEGATECALL found in {os.path.basename(f)}"
    assert total_runtime_bytes > 35000


def test_wargacoin_v2_fixed_supply_full_pause_and_2step_governance():
    """WargaCoin.vy v2: 1B fixed genesis supply, zero mint(), full pause (incl. approve & burn), 2-step gov."""
    deployer = boa.env.generate_address("wrg_deployer")
    poc = boa.env.generate_address("wrg_poc")
    treasury = boa.env.generate_address("wrg_treasury")
    val_t = boa.env.generate_address("wrg_val_t")
    core = boa.env.generate_address("wrg_core")
    gov = boa.env.generate_address("wrg_gov")
    new_gov = boa.env.generate_address("wrg_new_gov")
    attacker = boa.env.generate_address("wrg_attacker")

    with boa.env.prank(deployer):
        wrg = boa.load(f"{CONTRACTS_DIR}/WargaCoin.vy", poc, treasury, val_t, core, gov)

    assert wrg.totalSupply() == 1_000_000_000 * 10**18
    assert wrg.balanceOf(poc) == 400_000_000 * 10**18
    assert wrg.balanceOf(treasury) == 200_000_000 * 10**18
    assert not hasattr(wrg, "mint"), "Post-genesis mint() MUST NOT exist"

    # Burn reduces totalSupply permanently
    wrg.burn(1_000 * 10**18, sender=treasury)
    assert wrg.totalSupply() == (1_000_000_000 - 1_000) * 10**18

    # Unauthorized pause rejected
    with boa.reverts():
        wrg.toggle_pause(sender=attacker)

    # Full pause halts transfer, approve, AND burn
    wrg.toggle_pause(sender=gov)
    with boa.reverts():
        wrg.transfer(attacker, 100, sender=treasury)
    with boa.reverts():
        wrg.approve(attacker, 100, sender=treasury)
    with boa.reverts():
        wrg.burn(100, sender=treasury)

    # 2-step governance handover
    with boa.reverts():
        wrg.propose_governance_multisig(attacker, sender=attacker)
    wrg.propose_governance_multisig(new_gov, sender=gov)
    assert wrg.governance_multisig() == gov  # unchanged until accepted
    with boa.reverts():
        wrg.accept_governance_multisig(sender=attacker)
    wrg.accept_governance_multisig(sender=new_gov)
    assert wrg.governance_multisig() == new_gov


def test_custodial_tokens_v2_daily_mint_cap_pause_and_2step_owner():
    """IDR/USDT/JPYToken.vy v2: rolling 24h daily mint cap circuit breaker, full pause, 2-step custodian."""
    owner = boa.env.generate_address("st_owner")
    new_owner = boa.env.generate_address("st_new_owner")
    treasury = boa.env.generate_address("st_treasury")
    attacker = boa.env.generate_address("st_attacker")

    with boa.env.prank(owner):
        idr = boa.load(f"{CONTRACTS_DIR}/IDRToken.vy", owner, treasury, 1_000_000 * 10**18)
        usdt = boa.load(f"{CONTRACTS_DIR}/USDTToken.vy", owner, treasury, 1_000_000 * 10**18)
        jpy = boa.load(f"{CONTRACTS_DIR}/JPYToken.vy", owner, treasury, 1_000_000 * 10**18)

    for tok in (idr, usdt, jpy):
        with boa.reverts():
            tok.mint(attacker, 1000, sender=attacker)
        with boa.reverts():
            tok.toggle_pause(sender=attacker)

        # Rolling 24h daily mint cap circuit breaker (default 10M)
        tok.set_daily_mint_limit(500_000 * 10**18, sender=owner)
        tok.mint(treasury, 300_000 * 10**18, sender=owner)
        with boa.reverts():
            tok.mint(treasury, 250_000 * 10**18, sender=owner)  # exceeds 500k daily cap!

        # Advance 24h -> rolling window resets cleanly
        boa.env.time_travel(seconds=86_401)
        tok.mint(treasury, 250_000 * 10**18, sender=owner)

        # Pause blocks approve & mint
        tok.toggle_pause(sender=owner)
        with boa.reverts():
            tok.approve(attacker, 100, sender=treasury)
        with boa.reverts():
            tok.mint(treasury, 1, sender=owner)
        tok.toggle_pause(sender=owner)

        # 2-step custodian handover
        tok.propose_owner(new_owner, sender=owner)
        assert tok.owner() == owner
        with boa.reverts():
            tok.accept_owner(sender=attacker)
        tok.accept_owner(sender=new_owner)
        assert tok.owner() == new_owner


def test_merchant_kyc_badge_nft_v2_erc5192_soulbound_and_2step_owner():
    """MerchantKYCBadgeNFT.vy v2: ERC-5192 locked Soulbound NFT, revoke, and 2-step ownership."""
    owner = boa.env.generate_address("sbt_owner")
    new_owner = boa.env.generate_address("sbt_new_owner")
    merchant = boa.env.generate_address("sbt_merchant")
    attacker = boa.env.generate_address("sbt_attacker")

    with boa.env.prank(owner):
        sbt = boa.load(f"{CONTRACTS_DIR}/MerchantKYCBadgeNFT.vy")
        assert sbt.supportsInterface(bytes.fromhex("b45a3c0e")) is True
        tid = sbt.mintBadge(merchant, "UMKM-001", "Warung Berkah", "0x" + "aa" * 32, "ipfs://kyc-001")

    assert sbt.ownerOf(tid) == merchant
    assert sbt.locked(tid) is True

    with boa.reverts():
        sbt.transferFrom(merchant, attacker, tid, sender=merchant)
    with boa.reverts():
        sbt.approve(attacker, tid, sender=merchant)
    with boa.reverts():
        sbt.mintBadge(attacker, "FAKE", "Fake", "0x" + "bb" * 32, "ipfs://fake", sender=attacker)

    # Revoke badge cleanly
    sbt.revokeBadge(tid, sender=owner)
    assert sbt.is_store_verified("UMKM-001") is False

    # 2-step ownership handover
    sbt.proposeOwnership(new_owner, sender=owner)
    with boa.reverts():
        sbt.acceptOwnership(sender=attacker)
    sbt.acceptOwnership(sender=new_owner)
    assert sbt.owner() == new_owner


def test_merchant_escrow_v2_timeout_dispute_2step_and_stray_recovery():
    """MerchantEscrow.vy v2: timeout auto-refund, dispute freeze, 2-step operator, stray-token guard."""
    operator = boa.env.generate_address("esc_op")
    new_op = boa.env.generate_address("esc_new_op")
    buyer = boa.env.generate_address("esc_buyer")
    merchant = boa.env.generate_address("esc_merchant")
    attacker = boa.env.generate_address("esc_attacker")

    with boa.env.prank(operator):
        idr = boa.load(f"{CONTRACTS_DIR}/IDRToken.vy", operator, buyer, 20_000 * 10**18)
        stray = boa.load(f"{CONTRACTS_DIR}/JPYToken.vy", operator, buyer, 5_000 * 10**18)
        escrow = boa.load(f"{CONTRACTS_DIR}/MerchantEscrow.vy", idr.address, operator)

    idr.approve(escrow.address, 20_000 * 10**18, sender=buyer)

    # 1. Self-escrow rejected
    with boa.reverts():
        escrow.lock_order(b"\x01" * 32, buyer, 100 * 10**18, sender=buyer)

    # 2. Normal buyer direct delivery confirmation — OPERATOR CANNOT TOUCH UNDISPUTED ORDER!
    oid1 = b"\x11" * 32
    escrow.lock_order(oid1, merchant, 1_000 * 10**18, sender=buyer)
    with boa.reverts():
        escrow.release_escrow(oid1, sender=attacker)
    with boa.reverts():
        escrow.release_escrow(oid1, sender=operator)  # operator blocked on normal order!
    with boa.reverts():
        escrow.refund_escrow(oid1, "unauthorized op refund", sender=operator)  # operator blocked!
    with boa.reverts():
        escrow.resolve_dispute(oid1, False, "not disputed", sender=operator)  # not disputed!
    escrow.release_escrow(oid1, sender=buyer)  # buyer confirms directly without operator!
    assert idr.balanceOf(merchant) == 1_000 * 10**18
    with boa.reverts():
        escrow.release_escrow(oid1, sender=buyer)  # anti-replay

    # 3. Permissionless buyer timeout self-refund (eliminates permanent fund lockup!)
    oid2 = b"\x22" * 32
    escrow.lock_order_with_timeout(oid2, merchant, 2_000 * 10**18, 3_600, sender=buyer)
    with boa.reverts():
        escrow.claim_expired_order(oid2, sender=buyer)  # too early
    boa.env.time_travel(seconds=3_601)
    before_buyer = idr.balanceOf(buyer)
    escrow.claim_expired_order(oid2, sender=buyer)
    assert idr.balanceOf(buyer) == before_buyer + 2_000 * 10**18

    # 4. On-chain dispute freezes expiry AND enforces mandatory 24h timelock before operator resolves!
    oid3 = b"\x33" * 32
    escrow.lock_order_with_timeout(oid3, merchant, 1_500 * 10**18, 3_600, sender=buyer)
    escrow.open_dispute(oid3, "Barang rusak saat pengiriman", sender=buyer)
    boa.env.time_travel(seconds=4_000)
    with boa.reverts():
        escrow.claim_expired_order(oid3, sender=buyer)  # frozen by dispute!
    with boa.reverts():
        escrow.resolve_dispute(oid3, False, "Too early before 24h timelock", sender=operator)  # 24h timelock active!
    boa.env.time_travel(seconds=86_400)
    before_buyer_dispute = idr.balanceOf(buyer)
    escrow.resolve_dispute(oid3, False, "Mediasi selesai setelah 24h: refund penuh ke pembeli", sender=operator)
    assert idr.balanceOf(buyer) == before_buyer_dispute + 1_500 * 10**18

    # 5. Stray token recovery: blocks settlement_token, recovers unrelated token
    stray.transfer(escrow.address, 500 * 10**18, sender=buyer)
    with boa.reverts():
        escrow.recover_stray_token(idr.address, operator, 100 * 10**18, sender=operator)
    escrow.recover_stray_token(stray.address, buyer, 500 * 10**18, sender=operator)

    # 6. 2-step operator handover
    escrow.propose_operator(new_op, sender=operator)
    with boa.reverts():
        escrow.accept_operator(sender=attacker)
    escrow.accept_operator(sender=new_op)
    assert escrow.operator() == new_op


def test_validator_registry_governance_only():
    """ValidatorRegistry.vy: only governance can register or slash validators."""
    gov = boa.env.generate_address("vreg_gov")
    attacker = boa.env.generate_address("vreg_attacker")
    n1 = boa.env.generate_address("vreg_n1")
    v1 = boa.env.generate_address("vreg_v1")
    t1 = boa.env.generate_address("vreg_t1")

    with boa.env.prank(gov):
        reg = boa.load(f"{CONTRACTS_DIR}/ValidatorRegistry.vy", gov)

    vid = b"\x44" * 32
    with boa.reverts():
        reg.register_validator(vid, n1, v1, t1, "CORE", "ID-JKT-DC1", 1000, sender=attacker)

    reg.register_validator(vid, n1, v1, t1, "CORE", "ID-JKT-DC1", 1000, sender=gov)

    with boa.reverts():
        reg.slash_validator(vid, 100, "fake", sender=attacker)
    reg.slash_validator(vid, 100, "downtime_drill", sender=gov)


def test_wargaswap_v3_pool_v2_emergency_pause_lp_always_exit_and_500_fuzz():
    """WargaSwapV3Pool.vy v2: emergency pause halts swap/deposit while remove_liquidity stays ALWAYS open + 500 fuzz."""
    owner = boa.env.generate_address("amm_owner")
    lp = boa.env.generate_address("amm_lp")
    trader = boa.env.generate_address("amm_trader")

    with boa.env.prank(owner):
        t0 = boa.load(f"{CONTRACTS_DIR}/IDRToken.vy", owner, lp, 10_000_000 * 10**18)
        t1 = boa.load(f"{CONTRACTS_DIR}/JPYToken.vy", owner, lp, 10_000_000 * 10**18)
        stray = boa.load(f"{CONTRACTS_DIR}/USDTToken.vy", owner, lp, 1_000 * 10**18)
        pool = boa.load(f"{CONTRACTS_DIR}/WargaSwapV3Pool.vy", t0.address, t1.address)

    t0.transfer(trader, 2_000_000 * 10**18, sender=lp)
    t1.transfer(trader, 2_000_000 * 10**18, sender=lp)
    t0.approve(pool.address, 10**30, sender=lp)
    t1.approve(pool.address, 10**30, sender=lp)
    t0.approve(pool.address, 10**30, sender=trader)
    t1.approve(pool.address, 10**30, sender=trader)

    _, _, lp_minted = pool.add_liquidity(1_000_000 * 10**18, 1_000_000 * 10**18, 0, 0, lp, sender=lp)
    assert pool.symbol() == "WRG-LP"
    assert pool.decimals() == 18
    assert pool.balanceOf(lp) == lp_minted
    assert pool.totalSupply() == lp_minted + 1000  # MINIMUM_LIQUIDITY locked to DEAD_ADDRESS

    # Standard ERC-20 LP Token transfer & approve/transferFrom composability test
    lp_friend = boa.env.generate_address("amm_lp_friend")
    transfer_lp = lp_minted // 4
    pool.transfer(lp_friend, transfer_lp, sender=lp)
    assert pool.balanceOf(lp_friend) == transfer_lp
    pool.approve(trader, transfer_lp, sender=lp_friend)
    pool.transferFrom(lp_friend, lp, transfer_lp, sender=trader)
    assert pool.balanceOf(lp) == lp_minted

    r0, r1 = pool.get_reserves()
    k_prev = r0 * r1

    # 500-iteration constant-product invariant fuzz
    rng = random.Random(882026)
    for _ in range(500):
        tok_in = t0.address if rng.random() < 0.5 else t1.address
        amt_in = rng.randint(1, 5000) * 10**18
        quote = pool.get_amount_out(tok_in, amt_in)
        assert quote > 0
        if rng.random() < 0.04:
            with boa.reverts():
                pool.swap(tok_in, amt_in, quote + 1, trader, sender=trader)
            continue
        out = pool.swap(tok_in, amt_in, quote, trader, sender=trader)
        assert out == quote
        nr0, nr1 = pool.get_reserves()
        k_new = nr0 * nr1
        assert k_new >= k_prev, "AMM constant-product invariant k decreased!"
        k_prev = k_new

    # Emergency pause halts swap & add_liquidity, while remove_liquidity MUST still succeed!
    pool.toggle_pause(sender=owner)
    with boa.reverts():
        pool.swap(t0.address, 10 * 10**18, 0, trader, sender=trader)
    with boa.reverts():
        pool.add_liquidity(100 * 10**18, 100 * 10**18, 0, 0, lp, sender=lp)
    # Extreme slippage guard on remove_liquidity MUST revert
    with boa.reverts():
        pool.remove_liquidity(lp_minted // 2, 10**30, 0, lp, sender=lp)
    out0, out1 = pool.remove_liquidity(lp_minted // 2, 0, 0, lp, sender=lp)
    assert out0 > 0 and out1 > 0

    # Stray token recovery forbids pool reserves, allows unrelated stray tokens
    stray.transfer(pool.address, 100 * 10**18, sender=lp)
    with boa.reverts():
        pool.recover_stray_token(t0.address, owner, 1, sender=owner)
    pool.recover_stray_token(stray.address, lp, 100 * 10**18, sender=owner)

    # 2-step ownership transfer on WargaSwapV3Pool
    new_owner = boa.env.generate_address("amm_new_owner")
    pool.propose_owner(new_owner, sender=owner)
    with boa.reverts():
        pool.accept_owner(sender=trader)
    pool.accept_owner(sender=new_owner)
    assert pool.owner() == new_owner

    # Tiny initial liquidity (<= MINIMUM_LIQUIDITY) and Fee-on-Transfer token MUST revert!
    with boa.env.prank(owner):
        tiny_pool = boa.load(f"{CONTRACTS_DIR}/WargaSwapV3Pool.vy", t0.address, t1.address)
    t0.approve(tiny_pool.address, 10**30, sender=lp)
    t1.approve(tiny_pool.address, 10**30, sender=lp)
    with boa.reverts():
        tiny_pool.add_liquidity(500, 500, 0, 0, lp, sender=lp)  # sqrt(250000)=500 <= 1000

    fot_src = """
# pragma version ^0.4.3
balanceOf: public(HashMap[address, uint256])
allowance: public(HashMap[address, HashMap[address, uint256]])
@deploy
def __init__(holder: address):
    self.balanceOf[holder] = 1_000_000 * 10**18
@external
def approve(spender: address, amount: uint256) -> bool:
    self.allowance[msg.sender][spender] = amount
    return True
@external
def transfer(to: address, amount: uint256) -> bool:
    fee: uint256 = amount // 100
    self.balanceOf[msg.sender] -= amount
    self.balanceOf[to] += (amount - fee)
    return True
@external
def transferFrom(src: address, dst: address, amount: uint256) -> bool:
    fee: uint256 = amount // 100
    self.allowance[src][msg.sender] -= amount
    self.balanceOf[src] -= amount
    self.balanceOf[dst] += (amount - fee)
    return True
"""
    with boa.env.prank(owner):
        fot_token = boa.loads(fot_src, lp)
        fot_pool = boa.load(f"{CONTRACTS_DIR}/WargaSwapV3Pool.vy", fot_token.address, t1.address)
    fot_token.approve(fot_pool.address, 10**30, sender=lp)
    t1.approve(fot_pool.address, 10**30, sender=lp)
    with boa.reverts():
        fot_pool.add_liquidity(10_000 * 10**18, 10_000 * 10**18, 0, 0, lp, sender=lp)


def test_wrg_vault_10000_iteration_property_based_invariant_fuzz():
    """WrgVault.vy: 10,000-iteration Titanoboa Property-Based Invariant Fuzzing."""
    s1 = boa.env.generate_address("vs1")
    s2 = boa.env.generate_address("vs2")
    s3 = boa.env.generate_address("vs3")
    attacker1 = boa.env.generate_address("vatt1")
    attacker2 = boa.env.generate_address("vatt2")
    treasury_dest = boa.env.generate_address("vdest")

    with boa.reverts():
        boa.load(f"{CONTRACTS_DIR}/WrgVault.vy", [s1, s1, s2], 2)

    vault = boa.load(f"{CONTRACTS_DIR}/WrgVault.vy", [s1, s2, s3], 2)
    initial_bal = 10_000 * 10**18
    boa.env.set_balance(vault.address, initial_bal)

    pid_done = vault.propose_transfer(treasury_dest, ZERO_ADDR, 1 * 10**18, "init_valid", sender=s1)
    vault.confirm_proposal(pid_done, sender=s2)
    vault.execute_proposal(pid_done, sender=s1)
    legit_disbursed = 1 * 10**18

    pid_subquorum = vault.propose_transfer(treasury_dest, ZERO_ADDR, 2 * 10**18, "subquorum", sender=s1)

    rng = random.Random(20261203)
    unauth_blocked = subquorum_blocked = replay_blocked = mutation_blocked = 0

    for _ in range(10_000):
        mode = rng.random()
        if mode < 0.49:
            att = attacker1 if rng.random() < 0.5 else attacker2
            sub = rng.randint(0, 2)
            with boa.reverts():
                if sub == 0:
                    vault.propose_transfer(att, ZERO_ADDR, rng.randint(1, 10**18), "drain", sender=att)
                elif sub == 1:
                    vault.confirm_proposal(pid_subquorum, sender=att)
                else:
                    vault.execute_proposal(pid_subquorum, sender=att)
            unauth_blocked += 1
        elif mode < 0.66:
            with boa.reverts():
                vault.execute_proposal(pid_subquorum, sender=s1)
            subquorum_blocked += 1
        elif mode < 0.83:
            with boa.reverts():
                vault.execute_proposal(pid_done, sender=s1)
            replay_blocked += 1
        else:
            sub = rng.randint(0, 2)
            with boa.reverts():
                if sub == 0:
                    vault.confirm_proposal(pid_subquorum, sender=s1)
                elif sub == 1:
                    vault.propose_transfer(treasury_dest, ZERO_ADDR, 0, "zero", sender=s1)
                else:
                    vault.execute_proposal(999999, sender=s1)
            mutation_blocked += 1

    total_blocked = unauth_blocked + subquorum_blocked + replay_blocked + mutation_blocked
    assert total_blocked == 10_000
    assert boa.env.get_balance(vault.address) + legit_disbursed == initial_bal
    print(
        f"\n  [TITANOBOA 10K FUZZ] total={total_blocked} | unauth={unauth_blocked} "
        f"| subquorum={subquorum_blocked} | replay={replay_blocked} | mutation={mutation_blocked} | INVARIANT=OK"
    )


def test_quantum_guard_vault_shor_resistant_commit_reveal_and_5k_fuzz():
    """QuantumGuardVault.vy: Shor-resistant Two-Phase SHA-256 Commit-Reveal + 5,000 compromised-ECDSA fuzz."""
    owner = boa.env.generate_address("q_owner")
    recipient = boa.env.generate_address("q_recipient")
    quantum_attacker = boa.env.generate_address("q_attacker")

    secret1 = hashlib.sha256(b"warga_pq_secret_1").digest()
    anchor1 = hashlib.sha256(secret1).digest()
    secret2 = hashlib.sha256(b"warga_pq_secret_2").digest()
    anchor2 = hashlib.sha256(secret2).digest()
    secret3 = hashlib.sha256(b"warga_pq_secret_3").digest()
    anchor3 = hashlib.sha256(secret3).digest()

    with boa.env.prank(owner):
        with boa.reverts():
            boa.load(f"{CONTRACTS_DIR}/QuantumGuardVault.vy", anchor1, 1)
        qvault = boa.load(f"{CONTRACTS_DIR}/QuantumGuardVault.vy", anchor1, 2)

    initial_bal = 1_000 * 10**18
    boa.env.set_balance(qvault.address, initial_bal)

    c1 = qvault.compute_commit_hash(secret1, anchor2, recipient, ZERO_ADDR, 10 * 10**18, owner, 0)
    qvault.commit_withdrawal(c1, sender=owner)

    with boa.reverts():
        qvault.reveal_and_execute(secret1, anchor2, recipient, ZERO_ADDR, 10 * 10**18, sender=owner)

    boa.env.time_travel(blocks=2)
    before_r = boa.env.get_balance(recipient)
    qvault.reveal_and_execute(secret1, anchor2, recipient, ZERO_ADDR, 10 * 10**18, sender=owner)
    assert boa.env.get_balance(recipient) == before_r + 10 * 10**18
    assert qvault.current_pq_anchor() == anchor2
    assert qvault.nonce() == 1

    c_replay = qvault.compute_commit_hash(secret1, anchor3, quantum_attacker, ZERO_ADDR, 10 * 10**18, owner, 1)
    qvault.commit_withdrawal(c_replay, sender=owner)
    boa.env.time_travel(blocks=2)
    with boa.reverts():
        qvault.reveal_and_execute(secret1, anchor3, quantum_attacker, ZERO_ADDR, 10 * 10**18, sender=owner)

    # Anti-frontrun two-phase commit-reveal for rotate_anchor() (v2.0.0-rc2)
    attacker_anchor = hashlib.sha256(b"attacker_hijack_anchor").digest()
    # Direct uncommited rotate_anchor (mempool front-run attempt) MUST revert!
    with boa.reverts():
        qvault.rotate_anchor(secret2, attacker_anchor, sender=quantum_attacker)
    with boa.reverts():
        qvault.rotate_anchor(secret2, anchor3, sender=owner)

    # Proper 2-phase commit -> >=2 block delay -> reveal rotate_anchor succeeds
    rot_commit = qvault.compute_rotate_commit_hash(secret2, anchor3, owner, 1)
    qvault.commit_withdrawal(rot_commit, sender=owner)
    with boa.reverts():
        qvault.rotate_anchor(secret2, anchor3, sender=owner)  # too early
    boa.env.time_travel(blocks=2)
    # Front-runner stealing secret2 in mempool still CANNOT substitute attacker_anchor!
    with boa.reverts():
        qvault.rotate_anchor(secret2, attacker_anchor, sender=quantum_attacker)
    qvault.rotate_anchor(secret2, anchor3, sender=owner)
    assert qvault.current_pq_anchor() == anchor3
    assert qvault.nonce() == 2

    # 2-step ownership transfer & pause circuit breaker on QuantumGuardVault
    new_q_owner = boa.env.generate_address("q_new_owner")
    qvault.propose_owner(new_q_owner, sender=owner)
    with boa.reverts():
        qvault.accept_owner(sender=quantum_attacker)
    qvault.accept_owner(sender=new_q_owner)
    assert qvault.owner() == new_q_owner
    qvault.toggle_pause(sender=new_q_owner)
    with boa.reverts():
        qvault.commit_withdrawal(hashlib.sha256(b"paused_commit").digest(), sender=new_q_owner)
    qvault.toggle_pause(sender=new_q_owner)

    rng = random.Random(20260204)
    for i in range(5_000):
        fake_secret = rng.randbytes(32)
        fake_next = hashlib.sha256(fake_secret + b"next").digest()
        caller = new_q_owner if i % 2 == 0 else quantum_attacker
        with boa.reverts():
            qvault.reveal_and_execute(fake_secret, fake_next, quantum_attacker, ZERO_ADDR, 10**18, sender=caller)

    assert boa.env.get_balance(qvault.address) == initial_bal - 10 * 10**18
    print("\n  [QUANTUM-GUARD 5K FUZZ] 5,000/5,000 compromised-ECDSA + rotate frontrun attacks blocked | INVARIANT=OK")


def test_warga_regional_token_and_registry_v21():
    """WargaRegionalToken.vy + WargaTokenRegistry.vy: on-chain logo/flag metadata, cap, pause, 2-step governance."""
    gov = boa.env.generate_address("reg_gov")
    new_gov = boa.env.generate_address("reg_new_gov")
    alice = boa.env.generate_address("reg_alice")
    bob = boa.env.generate_address("reg_bob")

    with boa.env.prank(gov):
        myr = boa.load(
            f"{CONTRACTS_DIR}/WargaRegionalToken.vy",
            "Warga Ringgit Malaysia",
            "MYR",
            "MY",
            18,
            "https://warganetwork.org/assets/tokens/myr.png",
            "https://warganetwork.org/assets/tokens/myr.png",
            10_000_000 * 10**18,
            gov,
            alice,
            1_000 * 10**18,
        )
        registry = boa.load(f"{CONTRACTS_DIR}/WargaTokenRegistry.vy", gov)
        registry.register_token(
            myr.address,
            "MYR",
            "Warga Ringgit Malaysia",
            "MY",
            "https://warganetwork.org/assets/tokens/myr.png",
            "https://warganetwork.org/assets/tokens/myr.png",
            18,
        )

    assert myr.symbol() == "MYR"
    assert myr.country_code() == "MY"
    assert "myr.png" in myr.token_uri()
    assert registry.token_count() == 1
    meta = registry.get_token_by_symbol("MYR")
    assert meta[0] == myr.address and meta[7] is True

    # Supply cap enforcement
    with boa.env.prank(gov), boa.reverts("Exceeds supply cap"):
        myr.mint(bob, 10_000_000 * 10**18)

    # 2-step ownership handover on Registry
    with boa.env.prank(gov):
        registry.propose_governance(new_gov)
    with boa.env.prank(alice), boa.reverts("Not pending governance"):
        registry.accept_governance()
    with boa.env.prank(new_gov):
        registry.accept_governance()
    assert registry.governance() == new_gov


def test_warga_multi_currency_vault_slippage_oracle_and_quantum_v21():
    """WargaMultiCurrencyVault.vy v2.2: M-of-N Multi-Oracle quorum, LP shares + unpausable withdraw, slippage & staleness."""
    gov = boa.env.generate_address("mcv_gov")
    oracle1 = boa.env.generate_address("mcv_oracle1")
    oracle2 = boa.env.generate_address("mcv_oracle2")
    oracle3 = boa.env.generate_address("mcv_oracle3")
    treasury = boa.env.generate_address("mcv_treasury")
    lp = boa.env.generate_address("mcv_lp")
    trader = boa.env.generate_address("mcv_trader")

    with boa.env.prank(gov):
        usdc = boa.load(
            f"{CONTRACTS_DIR}/WargaRegionalToken.vy",
            "Warga USD Coin", "USDC", "US", 6,
            "https://warganetwork.org/assets/tokens/usdc.png",
            "https://warganetwork.org/assets/tokens/usdc.png",
            0, gov, lp, 1_000_000 * 10**6,
        )
        myr = boa.load(
            f"{CONTRACTS_DIR}/WargaRegionalToken.vy",
            "Warga Ringgit", "MYR", "MY", 18,
            "https://warganetwork.org/assets/tokens/myr.png",
            "https://warganetwork.org/assets/tokens/myr.png",
            0, gov, lp, 1_000_000 * 10**18,
        )
        usdc.mint(trader, 5_000 * 10**6)
        # 2-of-3 Multi-Oracle Quorum
        vault = boa.load(
            f"{CONTRACTS_DIR}/WargaMultiCurrencyVault.vy",
            gov, [oracle1, oracle2, oracle3], 2, treasury, 300, 500
        )
        vault.configure_token(usdc.address, 6, 100_000_000, 500_000 * 10**6)   # $1.00
        vault.configure_token(myr.address, 18, 24_000_000, 500_000 * 10**18)   # $0.24

    with boa.env.prank(lp):
        usdc.approve(vault.address, 500_000 * 10**6)
        myr.approve(vault.address, 500_000 * 10**18)
        usdc_shares = vault.deposit_liquidity(usdc.address, 500_000 * 10**6)
        myr_shares = vault.deposit_liquidity(myr.address, 500_000 * 10**18)
    assert usdc_shares == 500_000 * 10**6
    assert myr_shares == 500_000 * 10**18

    # Single oracle CANNOT unilaterally change price (2-of-3 quorum required)
    with boa.env.prank(oracle1):
        committed_1 = vault.submit_oracle_price(myr.address, 1, 24_500_000)
    assert committed_1 is False
    assert vault.price_usd_e8(myr.address) == 24_000_000
    # Same oracle cannot double-vote in same round
    with boa.env.prank(oracle1), boa.reverts("Oracle already voted in round"):
        vault.submit_oracle_price(myr.address, 1, 24_500_000)
    # 5% Oracle Deviation Circuit Breaker must revert on 20% jump
    with boa.env.prank(oracle2), boa.reverts("Oracle deviation breaker triggered"):
        vault.submit_oracle_price(myr.address, 1, 30_000_000)
    # Second distinct oracle completes 2-of-3 quorum -> price commits!
    with boa.env.prank(oracle2):
        committed_2 = vault.submit_oracle_price(myr.address, 1, 24_500_000)
    assert committed_2 is True
    assert vault.price_usd_e8(myr.address) == 24_500_000

    # Slippage min_amount_out must revert if unrealistic min requested
    amt_in = 100 * 10**6
    net_out, _, _ = vault.quote_swap(usdc.address, myr.address, amt_in)
    assert net_out > 400 * 10**18
    deadline = boa.env.evm.patch.timestamp + 600

    with boa.env.prank(trader):
        usdc.approve(vault.address, amt_in * 2)
        with boa.reverts("Slippage exceeded: output below min_amount_out"):
            vault.swap_exact_in(usdc.address, myr.address, amt_in, net_out + 10**18, trader, deadline)
        out = vault.swap_exact_in(usdc.address, myr.address, amt_in, net_out, trader, deadline)
    assert out == net_out
    assert myr.balanceOf(trader) == net_out

    # ALWAYS-OPEN LP withdrawal: even if vault is paused, LP can ALWAYS withdraw liquidity + accrued fees!
    with boa.env.prank(gov):
        vault.set_global_paused(True)
    with boa.env.prank(lp):
        withdrawn_usdc = vault.withdraw_liquidity(usdc.address, usdc_shares // 10, 1)
    assert withdrawn_usdc > 50_000 * 10**6  # Principal (50,000) + swap inflow share!
    with boa.env.prank(gov):
        vault.set_global_paused(False)

    # Staleness guard: advance time > 300s -> swap must revert
    boa.env.time_travel(seconds=350)
    with boa.env.prank(trader), boa.reverts("Stale input oracle"):
        vault.swap_exact_in(usdc.address, myr.address, amt_in, 1, trader, boa.env.evm.patch.timestamp + 600)

    # Permanent governance renunciation
    with boa.env.prank(gov):
        vault.renounce_governance()
    assert vault.governance() == ZERO_ADDR


def test_warga_bridge_vault_autonomous_1to1_and_anti_replay_v21():
    """WargaBridgeVault.vy v2.2: M-of-N Multi-Relayer quorum, Optimistic Challenge Window + Guardian Veto, anti-replay."""
    gov = boa.env.generate_address("br_gov")
    guardian = boa.env.generate_address("br_guardian")
    rel1 = boa.env.generate_address("br_rel1")
    rel2 = boa.env.generate_address("br_rel2")
    rel3 = boa.env.generate_address("br_rel3")
    treasury = boa.env.generate_address("br_treasury")
    user = boa.env.generate_address("br_user")
    attacker = boa.env.generate_address("br_attacker")

    with boa.env.prank(gov):
        usdc = boa.load(
            f"{CONTRACTS_DIR}/WargaRegionalToken.vy",
            "Warga USD Coin", "USDC", "US", 6,
            "https://warganetwork.org/assets/tokens/usdc.png",
            "https://warganetwork.org/assets/tokens/usdc.png",
            0, gov, user, 20_000 * 10**6,
        )
        # 2-of-3 Multi-Relayer Quorum + 1-hour optimistic challenge window for large releases (>= 2,000 USDC)
        bridge = boa.load(
            f"{CONTRACTS_DIR}/WargaBridgeVault.vy",
            gov, guardian, treasury, [rel1, rel2, rel3], 2, 3600
        )
        bridge.configure_bridge_token(usdc.address, True, 10_000 * 10**6, 2_000 * 10**6)

    with boa.env.prank(user):
        usdc.approve(bridge.address, 10_000 * 10**6)
        dep_small = bridge.lock_for_bridge(usdc.address, 1_000 * 10**6, 882026, user)
        dep_large = bridge.lock_for_bridge(usdc.address, 3_000 * 10**6, 882026, user)
        dep_fraud = bridge.lock_for_bridge(usdc.address, 2_500 * 10**6, 882026, user)

    pqc_hash = hashlib.sha256(b"ML-DSA-65-BRIDGE-ATTESTATION").digest()

    # Unauthorized attacker cannot attest
    with boa.env.prank(attacker), boa.reverts("Only authorized relayer"):
        bridge.attest_release(dep_small, usdc.address, attacker, 1_000 * 10**6, 42161, pqc_hash)

    # Small release (< 2,000 USDC): 1 relayer is NOT enough; 2nd relayer completes 2-of-3 quorum and executes immediately!
    bal_before = usdc.balanceOf(user)
    with boa.env.prank(rel1):
        done1 = bridge.attest_release(dep_small, usdc.address, user, 1_000 * 10**6, 42161, pqc_hash)
    assert done1 is False
    assert usdc.balanceOf(user) == bal_before
    with boa.env.prank(rel2):
        done2 = bridge.attest_release(dep_small, usdc.address, user, 1_000 * 10**6, 42161, pqc_hash)
    assert done2 is True
    assert usdc.balanceOf(user) - bal_before == 999 * 10**6
    assert usdc.balanceOf(treasury) == 1 * 10**6

    # Replay of same deposit_id MUST revert forever
    with boa.env.prank(rel3), boa.reverts("Deposit already processed"):
        bridge.attest_release(dep_small, usdc.address, user, 1_000 * 10**6, 42161, pqc_hash)

    # Large release (>= 2,000 USDC): enters 1-hour optimistic challenge window after 2-of-3 quorum
    with boa.env.prank(rel1):
        bridge.attest_release(dep_large, usdc.address, user, 3_000 * 10**6, 42161, pqc_hash)
    with boa.env.prank(rel2):
        queued = bridge.attest_release(dep_large, usdc.address, user, 3_000 * 10**6, 42161, pqc_hash)
    assert queued is False  # Queued for challenge, NOT executed yet!
    with boa.reverts("Challenge window active"):
        bridge.finalize_release(dep_large)
    boa.env.time_travel(seconds=3601)
    bal_pre_large = usdc.balanceOf(user)
    bridge.finalize_release(dep_large)
    assert usdc.balanceOf(user) - bal_pre_large == 2_997 * 10**6

    # Compromised relayers attempting fraudulent large release -> Guardian VETOES during challenge window!
    with boa.env.prank(rel1):
        bridge.attest_release(dep_fraud, usdc.address, attacker, 2_500 * 10**6, 42161, pqc_hash)
    with boa.env.prank(rel2):
        bridge.attest_release(dep_fraud, usdc.address, attacker, 2_500 * 10**6, 42161, pqc_hash)
    with boa.env.prank(guardian):
        bridge.veto_release(dep_fraud, "Fraudulent relayer attestation detected")
    boa.env.time_travel(seconds=4000)
    with boa.reverts("Release vetoed"):
        bridge.finalize_release(dep_fraud)
    assert usdc.balanceOf(attacker) == 0


def test_merchant_escrow_v22_abandoned_dispute_failsafe_evidence_and_split():
    """MerchantEscrow.vy v2.2: 14-day abandoned dispute reclaim failsafe, evidence hashes & partial split resolution."""
    buyer = boa.env.generate_address("e22_buyer")
    merchant = boa.env.generate_address("e22_merchant")
    operator = boa.env.generate_address("e22_operator")
    custodian = boa.env.generate_address("e22_custodian")

    with boa.env.prank(custodian):
        idr = boa.load(f"{CONTRACTS_DIR}/IDRToken.vy", custodian, buyer, 500_000 * 10**18)
        escrow = boa.load(f"{CONTRACTS_DIR}/MerchantEscrow.vy", idr.address, operator)

    # 1. Partial split resolution + evidence hash anchoring
    oid1 = hashlib.sha256(b"ORD-SPLIT-001").digest()
    with boa.env.prank(buyer):
        idr.approve(escrow.address, 200_000 * 10**18)
        escrow.lock_order(oid1, merchant, 100_000 * 10**18)
        escrow.open_dispute(oid1, "Partial delivery received")
        ev_b = hashlib.sha256(b"ipfs://buyer-photo-proof").digest()
        escrow.submit_dispute_evidence(oid1, ev_b)
    with boa.env.prank(merchant):
        ev_m = hashlib.sha256(b"ipfs://merchant-receipt-proof").digest()
        escrow.submit_dispute_evidence(oid1, ev_m)
    assert escrow.buyer_evidence(oid1) == ev_b
    assert escrow.merchant_evidence(oid1) == ev_m

    boa.env.time_travel(seconds=86_401)
    with boa.env.prank(operator):
        escrow.resolve_dispute_split(oid1, 60_000 * 10**18, "60% delivered, 40% refunded")
    assert idr.balanceOf(merchant) == 60_000 * 10**18

    # 2. Abandoned dispute 14-day failsafe (operator disappears -> buyer reclaims 100% permissionlessly!)
    oid2 = hashlib.sha256(b"ORD-HANG-002").digest()
    with boa.env.prank(buyer):
        escrow.lock_order(oid2, merchant, 100_000 * 10**18)
        escrow.open_dispute(oid2, "Item never arrived")
        with boa.reverts("Dispute timeout not reached"):
            escrow.claim_abandoned_dispute(oid2)
    bal_before_reclaim = idr.balanceOf(buyer)
    boa.env.time_travel(seconds=1_209_601)
    with boa.env.prank(buyer):
        escrow.claim_abandoned_dispute(oid2)
    assert idr.balanceOf(buyer) - bal_before_reclaim == 100_000 * 10**18


def test_warga_multi_currency_vault_v22_1000_iteration_invariant_fuzz():
    """WargaMultiCurrencyVault.vy v2.2: 1,000-iteration fuzz of M-of-N oracle, swaps, LP shares & balance conservation."""
    gov = boa.env.generate_address("mcvf_gov")
    o1 = boa.env.generate_address("mcvf_o1")
    o2 = boa.env.generate_address("mcvf_o2")
    o3 = boa.env.generate_address("mcvf_o3")
    attacker = boa.env.generate_address("mcvf_att")
    treasury = boa.env.generate_address("mcvf_treasury")
    lp1 = boa.env.generate_address("mcvf_lp1")
    lp2 = boa.env.generate_address("mcvf_lp2")
    trader = boa.env.generate_address("mcvf_trader")

    with boa.env.prank(gov):
        usdc = boa.load(
            f"{CONTRACTS_DIR}/WargaRegionalToken.vy",
            "Warga USD Coin", "USDC", "US", 6,
            "https://warganetwork.org/assets/tokens/usdc.png",
            "https://warganetwork.org/assets/tokens/usdc.png",
            0, gov, lp1, 50_000_000 * 10**6,
        )
        myr = boa.load(
            f"{CONTRACTS_DIR}/WargaRegionalToken.vy",
            "Warga Ringgit", "MYR", "MY", 18,
            "https://warganetwork.org/assets/tokens/myr.png",
            "https://warganetwork.org/assets/tokens/myr.png",
            0, gov, lp1, 200_000_000 * 10**18,
        )
        usdc.mint(lp2, 10_000_000 * 10**6)
        myr.mint(lp2, 40_000_000 * 10**18)
        usdc.mint(trader, 5_000_000 * 10**6)
        myr.mint(trader, 20_000_000 * 10**18)

        vault = boa.load(
            f"{CONTRACTS_DIR}/WargaMultiCurrencyVault.vy",
            gov, [o1, o2, o3], 2, treasury, 3600, 500
        )
        vault.configure_token(usdc.address, 6, 100_000_000, 20_000_000 * 10**6)
        vault.configure_token(myr.address, 18, 24_000_000, 80_000_000 * 10**18)

    for acct in (lp1, lp2, trader):
        usdc.approve(vault.address, 10**30, sender=acct)
        myr.approve(vault.address, 10**30, sender=acct)

    vault.deposit_liquidity(usdc.address, 5_000_000 * 10**6, sender=lp1)
    vault.deposit_liquidity(myr.address, 20_000_000 * 10**18, sender=lp1)

    rng = random.Random(88202622)
    round_id = 1
    swaps_ok = oracle_ok = attacks_blocked = lp_ops = 0

    for i in range(1_000):
        action = rng.random()
        if action < 0.55:
            # Bidirectional swaps with strict slippage & reserve conservation check
            deadline = boa.env.evm.patch.timestamp + 600
            if rng.random() < 0.5:
                amt = rng.randint(10, 2_000) * 10**6
                net_out, _, _ = vault.quote_swap(usdc.address, myr.address, amt)
                out = vault.swap_exact_in(usdc.address, myr.address, amt, net_out, trader, deadline, sender=trader)
            else:
                amt = rng.randint(40, 8_000) * 10**18
                net_out, _, _ = vault.quote_swap(myr.address, usdc.address, amt)
                out = vault.swap_exact_in(myr.address, usdc.address, amt, net_out, trader, deadline, sender=trader)
            assert out == net_out and out > 0
            swaps_ok += 1
        elif action < 0.75:
            # M-of-N Oracle fuzz: valid <=3% update vs >6% deviation attack vs unauthorized oracle
            cur_p = vault.price_usd_e8(myr.address)
            if rng.random() < 0.5:
                delta_bps = rng.randint(-200, 200)
                new_p = max(15_000_000, min(35_000_000, (cur_p * (10000 + delta_bps)) // 10000))
                oracles = [o1, o2, o3]
                rng.shuffle(oracles)
                c1 = vault.submit_oracle_price(myr.address, round_id, new_p, sender=oracles[0])
                assert c1 is False
                # Duplicate vote by same oracle MUST revert
                with boa.reverts():
                    vault.submit_oracle_price(myr.address, round_id, new_p, sender=oracles[0])
                c2 = vault.submit_oracle_price(myr.address, round_id, new_p, sender=oracles[1])
                assert c2 is True and vault.price_usd_e8(myr.address) == new_p
                round_id += 1
                oracle_ok += 1
            else:
                if rng.random() < 0.5:
                    # Unauthorized oracle attack
                    with boa.reverts():
                        vault.submit_oracle_price(myr.address, round_id, cur_p, sender=attacker)
                else:
                    # >5% deviation breaker attack
                    bad_p = (cur_p * 112) // 100
                    with boa.reverts():
                        vault.submit_oracle_price(myr.address, round_id, bad_p, sender=o1)
                attacks_blocked += 1
        else:
            # LP deposit / withdraw fuzz (including guaranteed withdrawal while paused!)
            actor = lp2 if rng.random() < 0.6 else lp1
            tok = usdc if rng.random() < 0.5 else myr
            unit = 10**6 if tok == usdc else 10**18
            cur_shares = vault.lp_shares(tok.address, actor)
            if cur_shares > 1_000 * unit and rng.random() < 0.5:
                burn_sh = rng.randint(10, 500) * unit
                burn_sh = min(burn_sh, cur_shares // 4)
                paused_test = (i % 17 == 0)
                if paused_test:
                    vault.set_global_paused(True, sender=gov)
                got = vault.withdraw_liquidity(tok.address, burn_sh, 1, sender=actor)
                assert got > 0
                if paused_test:
                    vault.set_global_paused(False, sender=gov)
            else:
                dep = rng.randint(100, 2_000) * unit
                minted = vault.deposit_liquidity(tok.address, dep, sender=actor)
                assert minted > 0
            lp_ops += 1

        # Strict accounting & solvency invariants on EVERY iteration!
        assert usdc.balanceOf(vault.address) >= vault.token_reserves(usdc.address) + vault.treasury_fees(usdc.address)
        assert myr.balanceOf(vault.address) >= vault.token_reserves(myr.address) + vault.treasury_fees(myr.address)
        assert vault.lp_shares(usdc.address, lp1) + vault.lp_shares(usdc.address, lp2) == vault.total_lp_shares(usdc.address)
        assert vault.lp_shares(myr.address, lp1) + vault.lp_shares(myr.address, lp2) == vault.total_lp_shares(myr.address)

    assert swaps_ok + oracle_ok + attacks_blocked + lp_ops == 1_000
    print(
        f"\n  [MULTI-CURRENCY VAULT 1K FUZZ] swaps={swaps_ok} | oracle_quorum={oracle_ok} "
        f"| attacks_blocked={attacks_blocked} | lp_ops={lp_ops} | SOLVENCY_INVARIANT=OK"
    )


def test_warga_bridge_vault_v22_500_iteration_invariant_fuzz():
    """WargaBridgeVault.vy v2.2: 500-iteration fuzz of M-of-N multi-relayer, optimistic challenge, veto & conservation."""
    gov = boa.env.generate_address("brf_gov")
    guardian = boa.env.generate_address("brf_guardian")
    r1 = boa.env.generate_address("brf_r1")
    r2 = boa.env.generate_address("brf_r2")
    r3 = boa.env.generate_address("brf_r3")
    treasury = boa.env.generate_address("brf_treasury")
    user = boa.env.generate_address("brf_user")
    attacker = boa.env.generate_address("brf_att")

    with boa.env.prank(gov):
        usdc = boa.load(
            f"{CONTRACTS_DIR}/WargaRegionalToken.vy",
            "Warga USD Coin", "USDC", "US", 6,
            "https://warganetwork.org/assets/tokens/usdc.png",
            "https://warganetwork.org/assets/tokens/usdc.png",
            0, gov, user, 100_000_000 * 10**6,
        )
        bridge = boa.load(
            f"{CONTRACTS_DIR}/WargaBridgeVault.vy",
            gov, guardian, treasury, [r1, r2, r3], 2, 1800
        )
        bridge.configure_bridge_token(usdc.address, True, 50_000_000 * 10**6, 5_000 * 10**6)

    usdc.approve(bridge.address, 10**30, sender=user)
    rng = random.Random(20261204)
    pqc_hash = hashlib.sha256(b"ML-DSA-65-FUZZ-BRIDGE").digest()

    total_locked = 0
    total_released_net = 0
    total_fees = 0
    small_ok = large_ok = vetoed_ok = attacks_blocked = 0

    for i in range(500):
        mode = rng.random()
        if mode < 0.45:
            # Small release (< 5,000 USDC): 2-of-3 quorum executes immediately + replay blocked forever
            amt = rng.randint(100, 4_500) * 10**6
            dep_id = bridge.lock_for_bridge(usdc.address, amt, 42161, user, sender=user)
            total_locked += amt
            rels = [r1, r2, r3]
            rng.shuffle(rels)
            assert bridge.attest_release(dep_id, usdc.address, user, amt, 42161, pqc_hash, sender=rels[0]) is False
            # Duplicate attestation by same relayer MUST revert
            with boa.reverts():
                bridge.attest_release(dep_id, usdc.address, user, amt, 42161, pqc_hash, sender=rels[0])
            assert bridge.attest_release(dep_id, usdc.address, user, amt, 42161, pqc_hash, sender=rels[1]) is True
            # Replay MUST revert
            with boa.reverts():
                bridge.attest_release(dep_id, usdc.address, user, amt, 42161, pqc_hash, sender=rels[2])
            fee = (amt * 10) // 10000
            total_fees += fee
            total_released_net += (amt - fee)
            small_ok += 1
        elif mode < 0.70:
            # Large release (>= 5,000 USDC): optimistic challenge window enforced!
            amt = rng.randint(5_000, 12_000) * 10**6
            dep_id = bridge.lock_for_bridge(usdc.address, amt, 42161, user, sender=user)
            total_locked += amt
            bridge.attest_release(dep_id, usdc.address, user, amt, 42161, pqc_hash, sender=r1)
            assert bridge.attest_release(dep_id, usdc.address, user, amt, 42161, pqc_hash, sender=r2) is False
            with boa.reverts("Challenge window active"):
                bridge.finalize_release(dep_id)
            if rng.random() < 0.35:
                # Guardian veto blocks fraudulent release permanently!
                bridge.veto_release(dep_id, "Fuzz fraud veto", sender=guardian)
                boa.env.time_travel(seconds=1801)
                with boa.reverts("Release vetoed"):
                    bridge.finalize_release(dep_id)
                vetoed_ok += 1
            else:
                boa.env.time_travel(seconds=1801)
                bridge.finalize_release(dep_id)
                fee = (amt * 10) // 10000
                total_fees += fee
                total_released_net += (amt - fee)
                large_ok += 1
        else:
            # Adversarial unauthorized relayer / unauthorized guardian veto attempt
            fake_id = hashlib.sha256(f"fake-{i}".encode()).digest()
            with boa.reverts():
                bridge.attest_release(fake_id, usdc.address, attacker, 1_000 * 10**6, 42161, pqc_hash, sender=attacker)
            attacks_blocked += 1

        # Strict bridge token conservation invariant on EVERY iteration!
        assert usdc.balanceOf(bridge.address) + total_released_net + total_fees == total_locked
        assert usdc.balanceOf(treasury) == total_fees
        assert usdc.balanceOf(attacker) == 0

    assert small_ok + large_ok + vetoed_ok + attacks_blocked == 500
    print(
        f"\n  [BRIDGE VAULT 500 FUZZ] small={small_ok} | large_challenge={large_ok} "
        f"| guardian_veto={vetoed_ok} | attacks_blocked={attacks_blocked} | CONSERVATION=OK"
    )


def test_merchant_escrow_v22_500_iteration_split_and_failsafe_fuzz():
    """MerchantEscrow.vy v2.2: 500-iteration fuzz of partial splits, 14d abandoned-dispute failsafe & zero residual lockup."""
    buyer = boa.env.generate_address("ef_buyer")
    merchant = boa.env.generate_address("ef_merchant")
    operator = boa.env.generate_address("ef_op")
    attacker = boa.env.generate_address("ef_att")
    custodian = boa.env.generate_address("ef_cust")

    with boa.env.prank(custodian):
        idr = boa.load(f"{CONTRACTS_DIR}/IDRToken.vy", custodian, buyer, 500_000_000 * 10**18)
        escrow = boa.load(f"{CONTRACTS_DIR}/MerchantEscrow.vy", idr.address, operator)

    idr.approve(escrow.address, 10**30, sender=buyer)
    rng = random.Random(20260412)
    splits_ok = abandoned_ok = normal_ok = 0

    for i in range(500):
        oid = hashlib.sha256(f"ESC-FUZZ-{i}".encode()).digest()
        amt = rng.randint(10, 5_000) * 10**18
        b_pre = idr.balanceOf(buyer)
        m_pre = idr.balanceOf(merchant)
        escrow.lock_order(oid, merchant, amt, sender=buyer)

        mode = rng.random()
        if mode < 0.45:
            # Disputed order -> partial split resolution with exact conservation & over-payout rejection
            escrow.open_dispute(oid, "Fuzz dispute", sender=buyer)
            ev = hashlib.sha256(f"ev-{i}".encode()).digest()
            escrow.submit_dispute_evidence(oid, ev, sender=buyer)
            # Pre-24h resolution MUST revert
            with boa.reverts():
                escrow.resolve_dispute_split(oid, amt // 2, "too early", sender=operator)
            boa.env.time_travel(seconds=86_401)
            # Payout > order amount MUST revert
            with boa.reverts():
                escrow.resolve_dispute_split(oid, amt + 1, "overflow", sender=operator)
            # Unauthorized attacker CANNOT resolve
            with boa.reverts():
                escrow.resolve_dispute_split(oid, amt // 2, "hijack", sender=attacker)
            m_payout = rng.randint(0, amt)
            escrow.resolve_dispute_split(oid, m_payout, "fair split", sender=operator)
            assert idr.balanceOf(merchant) - m_pre == m_payout
            assert b_pre - idr.balanceOf(buyer) == m_payout
            splits_ok += 1
        elif mode < 0.80:
            # Abandoned dispute -> 14-day permissionless buyer reclaim failsafe!
            escrow.open_dispute(oid, "Operator silent", sender=buyer)
            boa.env.time_travel(seconds=1_000_000)  # < 14 days (1,209,600s)
            with boa.reverts("Dispute timeout not reached"):
                escrow.claim_abandoned_dispute(oid, sender=buyer)
            boa.env.time_travel(seconds=209_601)    # >= 14 days
            escrow.claim_abandoned_dispute(oid, sender=buyer)
            assert idr.balanceOf(buyer) == b_pre
            assert idr.balanceOf(merchant) == m_pre
            abandoned_ok += 1
        else:
            # Normal undisputed order: operator BLOCKED, buyer releases directly
            with boa.reverts():
                escrow.release_escrow(oid, sender=operator)
            escrow.release_escrow(oid, sender=buyer)
            assert idr.balanceOf(merchant) - m_pre == amt
            normal_ok += 1

        # Zero stray residual lockup in escrow after every settled order!
        assert idr.balanceOf(escrow.address) == 0

    assert splits_ok + abandoned_ok + normal_ok == 500
    print(
        f"\n  [ESCROW v2.2 500 FUZZ] partial_splits={splits_ok} | abandoned_14d_failsafe={abandoned_ok} "
        f"| direct_release={normal_ok} | ZERO_LOCKUP_INVARIANT=OK"
    )


def test_warga_multi_currency_vault_v23_median_oracle_and_utilization_surcharge():
    """WargaMultiCurrencyVault.vy v2.3: Tolerance-bounded M-of-N median oracle + outlier filtering + dynamic utilization fee."""
    gov = boa.env.generate_address("mcv23_gov")
    o1 = boa.env.generate_address("mcv23_o1")
    o2 = boa.env.generate_address("mcv23_o2")
    o3 = boa.env.generate_address("mcv23_o3")
    treasury = boa.env.generate_address("mcv23_treasury")
    lp = boa.env.generate_address("mcv23_lp")
    trader = boa.env.generate_address("mcv23_trader")

    with boa.env.prank(gov):
        usdc = boa.load(
            f"{CONTRACTS_DIR}/WargaRegionalToken.vy",
            "Warga USD Coin", "USDC", "US", 6,
            "https://warganetwork.org/assets/tokens/usdc.png",
            "https://warganetwork.org/assets/tokens/usdc.png",
            0, gov, lp, 2_000_000 * 10**6,
        )
        myr = boa.load(
            f"{CONTRACTS_DIR}/WargaRegionalToken.vy",
            "Warga Ringgit", "MYR", "MY", 18,
            "https://warganetwork.org/assets/tokens/myr.png",
            "https://warganetwork.org/assets/tokens/myr.png",
            0, gov, lp, 2_000_000 * 10**18,
        )
        usdc.mint(trader, 500_000 * 10**6)
        vault = boa.load(
            f"{CONTRACTS_DIR}/WargaMultiCurrencyVault.vy",
            gov, [o1, o2, o3], 2, treasury, 600, 500
        )
        vault.configure_token(usdc.address, 6, 100_000_000, 1_000_000 * 10**6)
        vault.configure_token(myr.address, 18, 25_000_000, 2_000_000 * 10**18)

    with boa.env.prank(lp):
        usdc.approve(vault.address, 1_000_000 * 10**6)
        myr.approve(vault.address, 400_000 * 10**18)
        vault.deposit_liquidity(usdc.address, 1_000_000 * 10**6)
        vault.deposit_liquidity(myr.address, 400_000 * 10**18)

    # 1. Minor feed rounding jitter (0.20% apart <= 2.00% spread) commits exact median without deadlock!
    assert vault.submit_oracle_price(myr.address, 1, 25_000_000, sender=o1) is False
    assert vault.submit_oracle_price(myr.address, 1, 25_050_000, sender=o2) is True
    assert vault.price_usd_e8(myr.address) == 25_025_000

    # 2. Rogue outlier within 5% breaker (+4.7% vs honest) cannot corrupt or DoS round 2
    assert vault.submit_oracle_price(myr.address, 2, 26_200_000, sender=o1) is False  # rogue high vote
    assert vault.submit_oracle_price(myr.address, 2, 25_000_000, sender=o2) is False  # honest 1 (spread > 2% vs rogue)
    assert vault.submit_oracle_price(myr.address, 2, 25_020_000, sender=o3) is True   # honest 2 forms tight cluster!
    assert vault.price_usd_e8(myr.address) == 25_010_000

    # 3. Dynamic utilization anti-drain fee: normal micro swap pays 0.30% vs heavy drain >5% pays surcharge!
    small_net, small_fee, _ = vault.quote_swap(usdc.address, myr.address, 500 * 10**6)
    large_net, large_fee, _ = vault.quote_swap(usdc.address, myr.address, 60_000 * 10**6)
    small_eff_bps = (small_fee * 10_000) // (small_net + small_fee)
    large_eff_bps = (large_fee * 10_000) // (large_net + large_fee)
    assert small_eff_bps == 30 or small_eff_bps == 29
    assert large_eff_bps > 50  # Heavy drain pays progressive anti-drain fee to LPs!


def test_warga_bridge_vault_v23_anti_smurfing_velocity_and_timelocked_unveto():
    """WargaBridgeVault.vy v2.3: 1h small-release anti-smurfing velocity breaker + 2-step guardian rotation + 48h unveto timelock."""
    gov = boa.env.generate_address("br23_gov")
    guardian = boa.env.generate_address("br23_g1")
    new_guardian = boa.env.generate_address("br23_g2")
    r1 = boa.env.generate_address("br23_r1")
    r2 = boa.env.generate_address("br23_r2")
    r3 = boa.env.generate_address("br23_r3")
    treasury = boa.env.generate_address("br23_treasury")
    user = boa.env.generate_address("br23_user")
    attacker = boa.env.generate_address("br23_att")

    with boa.env.prank(gov):
        usdc = boa.load(
            f"{CONTRACTS_DIR}/WargaRegionalToken.vy",
            "Warga USD Coin", "USDC", "US", 6,
            "https://warganetwork.org/assets/tokens/usdc.png",
            "https://warganetwork.org/assets/tokens/usdc.png",
            0, gov, user, 50_000 * 10**6,
        )
        bridge = boa.load(
            f"{CONTRACTS_DIR}/WargaBridgeVault.vy",
            gov, guardian, treasury, [r1, r2, r3], 2, 3600
        )
        bridge.configure_bridge_token(usdc.address, True, 50_000 * 10**6, 1_500 * 10**6)
        bridge.configure_velocity_limit(usdc.address, 2_000 * 10**6)

    with boa.env.prank(user):
        usdc.approve(bridge.address, 50_000 * 10**6)
        d1 = bridge.lock_for_bridge(usdc.address, 1_000 * 10**6, 882026, user)
        d2 = bridge.lock_for_bridge(usdc.address, 1_000 * 10**6, 882026, user)
        d3_smurf = bridge.lock_for_bridge(usdc.address, 1_000 * 10**6, 882026, user)
        d4_after_win = bridge.lock_for_bridge(usdc.address, 1_000 * 10**6, 882026, user)
        d5_legit_vetoed = bridge.lock_for_bridge(usdc.address, 2_000 * 10**6, 882026, user)

    pqc_hash = hashlib.sha256(b"ML-DSA-65-BRIDGE-V23").digest()

    # Deposits 1 & 2 (1,000 + 1,000 <= 2,000 hourly cap): execute immediately
    bridge.attest_release(d1, usdc.address, user, 1_000 * 10**6, 42161, pqc_hash, sender=r1)
    assert bridge.attest_release(d1, usdc.address, user, 1_000 * 10**6, 42161, pqc_hash, sender=r2) is True
    bridge.attest_release(d2, usdc.address, user, 1_000 * 10**6, 42161, pqc_hash, sender=r1)
    assert bridge.attest_release(d2, usdc.address, user, 1_000 * 10**6, 42161, pqc_hash, sender=r2) is True
    assert bridge.hourly_small_released(usdc.address) == 2_000 * 10**6

    # Deposit 3 (smurfing burst exceeding 2,000 USDC/hr cap!): auto-forced into Optimistic Challenge Window!
    bridge.attest_release(d3_smurf, usdc.address, attacker, 1_000 * 10**6, 42161, pqc_hash, sender=r1)
    assert bridge.attest_release(d3_smurf, usdc.address, attacker, 1_000 * 10**6, 42161, pqc_hash, sender=r2) is False
    bridge.veto_release(d3_smurf, "Anti-smurfing velocity cap tripped", sender=guardian)
    assert usdc.balanceOf(attacker) == 0

    # Rolling 1h velocity window resets cleanly after 3,601s
    boa.env.time_travel(seconds=3601)
    bridge.attest_release(d4_after_win, usdc.address, user, 1_000 * 10**6, 42161, pqc_hash, sender=r1)
    assert bridge.attest_release(d4_after_win, usdc.address, user, 1_000 * 10**6, 42161, pqc_hash, sender=r2) is True

    # Guardian griefing defense: compromised guardian vetoes d5; gov rotates guardian & overrides after 48h timelock
    bridge.attest_release(d5_legit_vetoed, usdc.address, user, 2_000 * 10**6, 42161, pqc_hash, sender=r1)
    assert bridge.attest_release(d5_legit_vetoed, usdc.address, user, 2_000 * 10**6, 42161, pqc_hash, sender=r2) is False
    bridge.veto_release(d5_legit_vetoed, "Compromised guardian censorship", sender=guardian)

    with boa.env.prank(gov):
        bridge.propose_guardian(new_guardian)
    bridge.accept_guardian(sender=new_guardian)
    assert bridge.guardian() == new_guardian

    with boa.env.prank(gov):
        bridge.queue_unveto(d5_legit_vetoed)
        with boa.reverts("Unveto timelock active"):
            bridge.execute_unveto(d5_legit_vetoed)
    boa.env.time_travel(seconds=172_801)
    with boa.env.prank(gov):
        bridge.execute_unveto(d5_legit_vetoed)

    with boa.reverts("Challenge window active"):
        bridge.finalize_release(d5_legit_vetoed)
    boa.env.time_travel(seconds=3601)
    user_pre = usdc.balanceOf(user)
    bridge.finalize_release(d5_legit_vetoed)
    assert usdc.balanceOf(user) - user_pre == 1_998 * 10**6
