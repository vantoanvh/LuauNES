--!optimize 2
--!native

--[[
	UNIF GS-2013, a port of MesenCE's Gs2013: a 32 KB PRG bank register and PRG ROM page $1F (8 KB)
	fixed at $6000.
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
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0x1F, Cartridge.PrgRom)
		Cart.SelectPrgPage4x(0, 0x0F * 4)
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage4x(0, Value % 0x10 * 4)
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
