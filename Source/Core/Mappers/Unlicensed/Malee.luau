--!optimize 2
--!native

--[[
	UNIF MALEE, a port of MesenCE's Malee: fixed PRG in 2 KB pages, with page 16 mapped at $6000-$67FF;
	no registers.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x800,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage4x(0, 0)
		Cart.SelectPrgPage4x(1, 4)
		Cart.SelectPrgPage4x(2, 8)
		Cart.SelectPrgPage4x(3, 12)

		Cart.SelectChrPage(0, 0)

		Cart.SetCpuMemoryMapping(0x6000, 0x67FF, 16, Cartridge.PrgRom)
	end

	return {
		Init = Init,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
