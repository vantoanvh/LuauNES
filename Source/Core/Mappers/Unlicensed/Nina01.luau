--!optimize 2
--!native

--[[
	NINA-001 (mapper 34 with CHR ROM), a port of MesenCE's Nina01: registers at $7FFD-$7FFF select the 32 KB
	PRG bank and two 4 KB CHR banks; the writes also reach the work RAM behind them.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x1000,
		RegisterStart = 0x7FFD,
		RegisterEnd = 0x7FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address == 0x7FFD then
			Cart.SelectPrgPage(0, Value)
		elseif Address == 0x7FFE then
			Cart.SelectChrPage(0, Value)
		elseif Address == 0x7FFF then
			Cart.SelectChrPage(1, Value)
		end

		Cart.WritePrgRam(Address, Value)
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
