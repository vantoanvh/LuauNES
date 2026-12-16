--!optimize 2
--!native

--[[
	Mapper 236 (70-in-1 / 800-in-1 multicarts), a port of MesenCE's Bmc70in1: address-latched bank mode,
	PRG bank and outer bank (CHR RAM boards) or CHR bank (CHR ROM boards); one mode reads the DIP
	switches into the low address bits.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		AllowRegisterRead = true,
		DipSwitchCount = 4,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const PrgPage = Cart.PrgPage
	const Memory = Cart.Memory

	local BankMode = 0
	local OuterBank = 0
	local PrgReg = 0
	local ChrReg = 0
	local UseOuterBank = false

	-- MesenCE's InternalReadRam: the mapped byte, 0 when unmapped
	const function InternalReadRam(Address: number): number
		const Base = PrgPage[Address // 256]
		return if Base >= 0 then buffer.readu8(Memory, Base + Address % 256) else 0
	end

	const function UpdateState()
		const Bank = bit32.bor(OuterBank, PrgReg)
		if BankMode == 0x00 or BankMode == 0x10 then
			Cart.SelectPrgPage(0, Bank)
			Cart.SelectPrgPage(1, bit32.bor(OuterBank, 7))
		elseif BankMode == 0x20 then
			Cart.SelectPrgPage2x(0, bit32.band(Bank, 0xFE))
		elseif BankMode == 0x30 then
			Cart.SelectPrgPage(0, Bank)
			Cart.SelectPrgPage(1, Bank)
		end

		if not UseOuterBank then
			Cart.SelectChrPage(0, ChrReg)
		end
	end

	const function Init()
		PrgReg = 0
		ChrReg = 0
		UseOuterBank = not Cart.HasChrRom()

		Cart.SelectChrPage(0, 0)
		UpdateState()
	end

	const function Reset(_SoftReset: boolean)
		BankMode = 0
		OuterBank = 0
	end

	const function ReadRegister(Address: number): number
		if BankMode == 0x10 then
			return InternalReadRam(bit32.bor(bit32.band(Address, 0xFFF0), Cart.GetDipSwitches()))
		end
		return InternalReadRam(Address)
	end

	const function IsReadPlain(Address: number): boolean
		return Address < 0x8000 or BankMode ~= 0x10
	end

	const function WriteRegister(Address: number, _Value: number)
		if bit32.btest(Address, 0x4000) then
			BankMode = bit32.band(Address, 0x30)
			PrgReg = Address % 0x8
		else
			Cart.SetMirroringType(if bit32.btest(Address, 0x20) then Cartridge.Horizontal else Cartridge.Vertical)
			if UseOuterBank then
				OuterBank = Address % 0x4 * 8
			else
				ChrReg = Address % 0x8
			end
		end

		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(BankMode)
		Write(OuterBank)
		Write(PrgReg)
		Write(ChrReg)
	end

	const function Deserialize(Read: () -> number)
		BankMode = Read()
		OuterBank = Read()
		PrgReg = Read()
		ChrReg = Read()
	end

	return {
		Init = Init,
		Reset = Reset,
		ReadRegister = ReadRegister,
		IsReadPlain = IsReadPlain,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
