--!optimize 2
--!native

--[[
	MesenCE's MMC3_ChrRam(firstRamBank, lastRamBank, chrRamSize): MMC3 whose CHR pages FirstRamBank to
	LastRamBank select 1 KB pages of CHR RAM (ChrRamBanks KB) instead of CHR ROM. Each mapper id using it
	has a module calling this constructor with its arguments.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function New(FirstRamBank: number, LastRamBank: number, ChrRamBanks: number): Cartridge.Mapper
	const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
		const Config = Mmc3.Configure(Info)
		Config.ChrRamPageSize = 0x400
		Config.ChrRamSize = ChrRamBanks * 0x400
		return Config
	end

	const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
		const Core = Mmc3.NewCore(Cart)

		function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
			if Page >= FirstRamBank and Page <= LastRamBank then
				Cart.SelectChrPage(Slot, Page - FirstRamBank, Cartridge.ChrRam)
			else
				Cart.SelectChrPage(Slot, Page, ChrType)
			end
		end

		return Core.CreateHooks()
	end

	return {
		Configure = Configure,
		Create = Create,
	}
end

return New
