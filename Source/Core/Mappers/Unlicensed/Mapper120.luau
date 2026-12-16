--!optimize 2
--!native

--[[
	Mapper 120, a port of MesenCE's Mapper120: fixed 32 KB PRG at $8000 (pages 8-11) and an 8 KB PRG ROM
	bank at $6000-$7FFF selected through $41FF.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x41FF,
		RegisterEnd = 0x41FF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local PrgReg = 0

	const function UpdatePrg()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, PrgReg, Cartridge.PrgRom)
	end

	const function Init()
		PrgReg = 0
		UpdatePrg()
		Cart.SelectPrgPage4x(0, 8)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		PrgReg = Value
		UpdatePrg()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgReg)
	end

	const function Deserialize(Read: () -> number)
		PrgReg = Read()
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
