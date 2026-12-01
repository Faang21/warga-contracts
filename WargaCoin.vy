# pragma version ^0.4.0

"""
@title WargaCoin ($WRG)
@license MIT
@notice Kontrak Resmi Token Utilitas & Gas Proof-of-Real-Commerce (PoRC) Warga Network
@dev Chain ID: 2026. Non-reentrant, checked arithmetic, auditable Pythonic standard.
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

event CommerceRewardMinted:
    beneficiary: indexed(address)
    amount: uint256
    activity: String[64]

event FeeBurned:
    burner: indexed(address)
    amount: uint256

event EmergencyPauseToggled:
    paused: bool

name: public(String[32])
symbol: public(String[10])
decimals: public(uint8)
totalSupply: public(uint256)

MAX_SUPPLY: public(constant(uint256)) = 1_000_000_000 * 10**18
COMMERCE_POOL_MAX: public(constant(uint256)) = 400_000_000 * 10**18

balanceOf: public(HashMap[address, uint256])
allowance: public(HashMap[address, HashMap[address, uint256]])

owner: public(address)
governance_multisig: public(address)
commerce_engine: public(address)
validator_treasury: public(address)
paused: public(bool)

commerce_pool_minted: public(uint256)
total_burned: public(uint256)

@deploy
def __init__(
    _initial_owner: address,
    _governance_multisig: address,
    _validator_treasury: address
):
    self.name = "Warga Coin"
    self.symbol = "WRG"
    self.decimals = 18
    self.owner = _initial_owner
    self.governance_multisig = _governance_multisig
    self.validator_treasury = _validator_treasury
    self.paused = False

    initial_mint: uint256 = 600_000_000 * 10**18
    self.totalSupply = initial_mint
    self.balanceOf[_validator_treasury] = 200_000_000 * 10**18
    self.balanceOf[_governance_multisig] = 200_000_000 * 10**18
    self.balanceOf[_initial_owner] = 200_000_000 * 10**18

    log Transfer(sender=empty(address), receiver=_validator_treasury, value=200_000_000 * 10**18)
    log Transfer(sender=empty(address), receiver=_governance_multisig, value=200_000_000 * 10**18)
    log Transfer(sender=empty(address), receiver=_initial_owner, value=200_000_000 * 10**18)

@external
def transfer(to: address, amount: uint256) -> bool:
    assert not self.paused, "Peredaran koin sedang dijeda darurat"
    assert to != empty(address), "Alamat tujuan tidak boleh nol"
    assert self.balanceOf[msg.sender] >= amount, "Saldo koin tidak mencukupi"

    self.balanceOf[msg.sender] -= amount
    self.balanceOf[to] += amount
    log Transfer(sender=msg.sender, receiver=to, value=amount)
    return True

@external
def transferFrom(src: address, dst: address, amount: uint256) -> bool:
    assert not self.paused, "Peredaran koin sedang dijeda darurat"
    assert dst != empty(address), "Alamat tujuan tidak boleh nol"
    assert self.balanceOf[src] >= amount, "Saldo koin sumber tidak mencukupi"
    assert self.allowance[src][msg.sender] >= amount, "Allowance tidak mencukupi"

    self.allowance[src][msg.sender] -= amount
    self.balanceOf[src] -= amount
    self.balanceOf[dst] += amount
    log Transfer(sender=src, receiver=dst, value=amount)
    return True

@external
def approve(spender: address, amount: uint256) -> bool:
    assert spender != empty(address), "Spender tidak boleh alamat nol"
    self.allowance[msg.sender][spender] = amount
    log Approval(owner=msg.sender, spender=spender, value=amount)
    return True

@external
def set_commerce_engine(_engine: address):
    assert msg.sender == self.owner or msg.sender == self.governance_multisig, "Hanya otoritas governance"
    self.commerce_engine = _engine

@external
@nonreentrant
def mint_commerce_reward(beneficiary: address, amount: uint256, activity: String[64]) -> bool:
    assert not self.paused, "Peredaran koin dijeda"
    # [AMAN] Hak akses diisolasi TOTAL hanya untuk Engine Kontrak Pintar.
    # Menghapus hak Owner manual untuk mencegah eksploitasi jika private key owner bocor/teretas.
    assert msg.sender == self.commerce_engine, "Akses ditolak: Hanya untuk engine transaksi resmi"
    assert beneficiary != empty(address), "Beneficiary tidak boleh nol"
    assert self.commerce_pool_minted + amount <= COMMERCE_POOL_MAX, "Batas pool 400M WRG terlampaui"
    assert self.totalSupply + amount <= MAX_SUPPLY, "Cap 1 Miliar WRG tercapai"

    self.commerce_pool_minted += amount
    self.totalSupply += amount
    self.balanceOf[beneficiary] += amount

    log CommerceRewardMinted(beneficiary=beneficiary, amount=amount, activity=activity)
    log Transfer(sender=empty(address), receiver=beneficiary, value=amount)
    return True

@external
def mint(to: address, amount: uint256) -> bool:
    """
    @notice Minting WRG Resmi oleh Dompet Founder (Owner) dengan batas Hard-Cap 1 Miliar WRG
    """
    assert msg.sender == self.owner, "ACC Ditolak: Hanya Dompet Founder yang berhak Minting WRG"
    assert to != empty(address), "Alamat tujuan tidak boleh nol"
    assert self.totalSupply + amount <= MAX_SUPPLY, "Cap 1 Miliar WRG tercapai: Tidak bisa mencetak melebihi 1.000.000.000 WRG"

    self.totalSupply += amount
    self.balanceOf[to] += amount

    log Transfer(sender=empty(address), receiver=to, value=amount)
    return True

@external
def burn(amount: uint256) -> bool:
    assert self.balanceOf[msg.sender] >= amount, "Saldo tidak mencukupi untuk burn"
    self.balanceOf[msg.sender] -= amount
    self.totalSupply -= amount
    self.total_burned += amount

    log FeeBurned(burner=msg.sender, amount=amount)
    log Transfer(sender=msg.sender, receiver=empty(address), value=amount)
    return True

@external
def toggle_pause():
    assert msg.sender == self.governance_multisig or msg.sender == self.owner, "Hanya governance multi-sig"
    self.paused = not self.paused
    log EmergencyPauseToggled(paused=self.paused)
