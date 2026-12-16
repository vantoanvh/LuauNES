--!optimize 2

--[[
	Mapper 33 (Taito TC0190/TC0350), a port of MesenCE's TaitoTc0190: two switchable 8 KB PRG banks, two
	2 KB and four 1 KB CHR banks, and mirroring control.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xA003)
		if Register == 0x8000 then
			Cart.SelectPrgPage(0, Value % 0x40)
			Cart.SetMirroringType(if bit32.btest(Value, 0x40) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif Register == 0x8001 then
			Cart.SelectPrgPage(1, Value % 0x40)
		elseif Register == 0x8002 then
			Cart.SelectChrPage(0, Value * 2)
			Cart.SelectChrPage(1, Value * 2 + 1)
		elseif Register == 0x8003 then
			Cart.SelectChrPage(2, Value * 2)
			Cart.SelectChrPage(3, Value * 2 + 1)
		elseif Register >= 0xA000 then
			Cart.SelectChrPage(4 + Address % 0x4, Value)
		end
	end

	-- InitMapper
	Cart.SelectPrgPage(2, -2)
	Cart.SelectPrgPage(3, -1)

	return {
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
