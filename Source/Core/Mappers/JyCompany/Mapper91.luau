--!optimize 2

--[[
	Mapper 91 (J.Y. Company / Hummer), a port of MesenCE's Mapper91 (an MMC3 subclass): registers at
	$6000-$7FFF select four 2 KB CHR banks and two 8 KB PRG banks; MMC3's IRQ counter is driven through
	$7002/$7003. MMC3's banking (UpdateState) and InitMapper are not used.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.RegisterStart = 0x6000
	Config.RegisterEnd = 0x7FFF
	Config.PrgPageSize = 0x2000
	Config.ChrPageSize = 0x800
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const Mmc3WriteRegister = Core.WriteRegister

	-- Only the MMC3 IRQ is used
	function Core.UpdateState() end

	function Core.Init()
		Cart.SelectPrgPage(2, -2)
		Cart.SelectPrgPage(3, -1)
	end

	function Core.WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0x7003)
		if Register == 0x6000 then
			Cart.SelectChrPage(0, Value)
		elseif Register == 0x6001 then
			Cart.SelectChrPage(1, Value)
		elseif Register == 0x6002 then
			Cart.SelectChrPage(2, Value)
		elseif Register == 0x6003 then
			Cart.SelectChrPage(3, Value)
		elseif Register == 0x7000 then
			Cart.SelectPrgPage(0, Value % 0x10)
		elseif Register == 0x7001 then
			Cart.SelectPrgPage(1, Value % 0x10)
		elseif Register == 0x7002 then
			Mmc3WriteRegister(0xE000, Value)
		elseif Register == 0x7003 then
			Mmc3WriteRegister(0xC000, 0x07)
			Mmc3WriteRegister(0xC001, Value)
			Mmc3WriteRegister(0xE001, Value)
		end
	end

	return Core.CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
}
