--!optimize 2
--!native

--[[
	Mapper 329 (UNL-EDU2000), a port of MesenCE's Edu2000: one register selecting the 32 KB PRG bank and
	the 8 KB bank of the 32 KB work RAM at $6000.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		WorkRamSize = 0x8000,
		WorkRamPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local Reg = 0

	const function UpdatePrg()
		Cart.SelectPrgPage(0, Reg % 0x20)
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, Reg // 0x40 % 0x4, Cartridge.WorkRam)
	end

	const function Init()
		Reg = 0
		UpdatePrg()
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		Reg = Value
		UpdatePrg()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Reg)
	end

	const function Deserialize(Read: () -> number)
		Reg = Read()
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
