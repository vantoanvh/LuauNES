--!optimize 2

--[[
	Mapper 10 (MMC4), a port of MesenCE's MMC4: MMC2 with 16 KB PRG banks and a wider left CHR latch range.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc2 = require("./Mmc2")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x1000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return Mmc2.New(Cart, true)
end

return {
	Configure = Configure,
	Create = Create,
}
