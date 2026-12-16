--!optimize 2
--!native

--[[
	Mapper 77 (Irem LROG017, Napoleon Senki), a port of MesenCE's IremLrog017: 32 KB PRG and 2 KB CHR ROM
	banks from one register (with bus conflicts), 6 KB of CHR RAM fixed at $0800-$1FFF, four-screen
	mirroring.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x0800,
		ChrRamSize = 0x1800,
		ChrRamPageSize = 0x0800,
		HasBusConflicts = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
		Cart.SetMirroringType(Cartridge.FourScreens)

		Cart.SelectChrPage(1, 0, Cartridge.ChrRam)
		Cart.SelectChrPage(2, 1, Cartridge.ChrRam)
		Cart.SelectChrPage(3, 2, Cartridge.ChrRam)
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, Value % 0x10)
		Cart.SelectChrPage(0, bit32.rshift(Value, 4) % 0x10)
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
