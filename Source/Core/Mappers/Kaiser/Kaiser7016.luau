--!optimize 2

--[[
	Mapper 306 (Kaiser KS7016), a port of MesenCE's Kaiser7016: fixed 32 KB PRG at $8000 and an 8 KB PRG ROM
	bank at $6000 selected by address-decoded writes.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local PrgRegister = 0

	const function UpdateState()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, PrgRegister, Cartridge.PrgRom)
	end

	const function Init()
		PrgRegister = 8

		Cart.SelectPrgPage(0, 0x0C)
		Cart.SelectPrgPage(1, 0x0D)
		Cart.SelectPrgPage(2, 0x0E)
		Cart.SelectPrgPage(3, 0x0F)
		Cart.SelectChrPage(0, 0)

		UpdateState()
	end

	const function WriteRegister(Address: number, _Value: number)
		const Mode = bit32.band(Address, 0x30) == 0x30
		const Register = bit32.band(Address, 0xD943)
		if Register == 0xD943 then
			PrgRegister = if Mode then 0x0B else bit32.rshift(Address, 2) % 0x10
			UpdateState()
		elseif Register == 0xD903 then
			PrgRegister = if Mode then 0x08 + bit32.rshift(Address, 2) % 0x4 else 0x0B
			UpdateState()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgRegister)
	end

	const function Deserialize(Read: () -> number)
		PrgRegister = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
