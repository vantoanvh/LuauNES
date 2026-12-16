--!optimize 2
--!native

--[[
	Mapper 46 (Rumble Station), a port of MesenCE's ColorDreams46: an outer register at $6000-$7FFF and a
	Color Dreams-like inner register at $8000-$FFFF combine into the 32 KB PRG and 8 KB CHR banks.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x6000,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local Reg0 = 0
	local Reg1 = 0

	const function UpdateState()
		Cart.SelectPrgPage(0, Reg0 % 0x10 * 2 + Reg1 % 0x2)
		Cart.SelectChrPage(0, bit32.band(Reg0, 0xF0) // 2 + bit32.band(Reg1, 0x70) // 0x10)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			Reg0 = Value
		else
			Reg1 = Value
		end
		UpdateState()
	end

	const function Init()
		WriteRegister(0x6000, 0)
		WriteRegister(0x8000, 0)
	end

	const function Reset(_SoftReset: boolean)
		WriteRegister(0x6000, 0)
		WriteRegister(0x8000, 0)
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Reg0)
		Write(Reg1)
	end

	const function Deserialize(Read: () -> number)
		Reg0 = Read()
		Reg1 = Read()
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
