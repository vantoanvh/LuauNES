--!optimize 2

--[[
	Mapper 41 (Caltron 6-in-1), a port of MesenCE's Caltron41: writes to $6000-$67FF select the 32 KB PRG
	bank, outer CHR bits and mirroring by address; writes to $8000-$FFFF the inner CHR bank while the PRG bank
	is 4-7.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x8000,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local PrgBank = 0
	local ChrBank = 0

	const function Init()
		Cart.AddRegisterRange(0x6000, 0x67FF, Cartridge.RegisterWrite)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address <= 0x67FF then
			PrgBank = Address % 0x8
			ChrBank = bit32.bor(ChrBank % 0x4, bit32.band(bit32.rshift(Address, 1), 0x0C))
			Cart.SelectPrgPage(0, PrgBank)
			Cart.SelectChrPage(0, ChrBank)
			Cart.SetMirroringType(if bit32.btest(Address, 0x20) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif PrgBank >= 4 then
			-- The inner CHR bank can only be written while the PRG bank is 4-7
			ChrBank = bit32.bor(bit32.band(ChrBank, 0x0C), Value % 0x4)
			Cart.SelectChrPage(0, ChrBank)
		end
	end

	const function Reset(_SoftReset: boolean)
		ChrBank = 0
		PrgBank = 0
		WriteRegister(0x6000, 0)
		WriteRegister(0x8000, 0)
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgBank)
		Write(ChrBank)
	end

	const function Deserialize(Read: () -> number)
		PrgBank = Read()
		ChrBank = Read()
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
