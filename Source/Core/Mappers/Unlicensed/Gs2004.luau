--!optimize 2
--!native

--[[
	Mapper 283 (GS-2004), a port of MesenCE's Gs2004: a 32 KB PRG bank register and PRG ROM page $20
	(8 KB) fixed at $6000.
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
	const function Init()
		Cart.SelectChrPage(0, 0)
	end

	const function Reset(_SoftReset: boolean)
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0x20, Cartridge.PrgRom)
		Cart.SelectPrgPage4x(0, 0x07 * 4)
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage4x(0, Value % 0x8 * 4)
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
