--!optimize 2

--[[
	Mapper 76 (Namco 3446), a port of MesenCE's Namco108_76: Namco 108 with four 2 KB CHR banks from
	registers 2-5.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")
const Namco108 = require("./Namco108")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.ChrPageSize = 0x800
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Namco108.NewCore(Cart)
	const Registers = Core.State.Registers

	function Core.UpdateChrMapping()
		Cart.SelectChrPage(0, Registers[2])
		Cart.SelectChrPage(1, Registers[3])
		Cart.SelectChrPage(2, Registers[4])
		Cart.SelectChrPage(3, Registers[5])
	end

	return Namco108.CreateHooks(Core)
end

return {
	Configure = Configure,
	Create = Create,
}
