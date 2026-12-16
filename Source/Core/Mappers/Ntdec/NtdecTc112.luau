--!optimize 2

--[[
	Mapper 193 (NTDEC TC-112), a port of MesenCE's NtdecTc112: registers at $6000-$7FFF select a 4 KB and two
	2 KB CHR banks and the 8 KB PRG bank at $8000; the last three 8 KB banks are fixed.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0800,
		RegisterStart = 0x6000,
		RegisterEnd = 0x7FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(1, -3)
		Cart.SelectPrgPage(2, -2)
		Cart.SelectPrgPage(3, -1)
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = Address % 0x4
		const Page = bit32.rshift(Value, 1)
		if Register == 0 then
			Cart.SelectChrPage(0, Page)
			Cart.SelectChrPage(1, Page + 1)
		elseif Register == 1 then
			Cart.SelectChrPage(2, Page)
		elseif Register == 2 then
			Cart.SelectChrPage(3, Page)
		else
			Cart.SelectPrgPage(0, Value)
		end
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
