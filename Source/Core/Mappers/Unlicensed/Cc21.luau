--!optimize 2
--!native

--[[
	UNIF CC-21, a port of MesenCE's Cc21: fixed 32 KB PRG, the low address byte (or the value at $8000)
	selects the 4 KB CHR bank and single-screen nametable.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x1000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
		Cart.SelectChrPage(1, 0)
	end

	const function WriteRegister(Address: number, Value: number)
		const Latch = if Address == 0x8000 then Value else Address % 0x100
		const Bank = Latch % 0x2

		if Cart.ChrRomSize == 0x2000 then
			Cart.SelectChrPage(0, Bank)
			Cart.SelectChrPage(1, Bank)
		else
			-- Overdumped ROMs
			Cart.SelectChrPage2x(0, Bank * 2)
		end

		Cart.SetMirroringType(if Bank == 1 then Cartridge.ScreenBOnly else Cartridge.ScreenAOnly)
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
