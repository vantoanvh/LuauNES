--!optimize 2

--[[
	Mapper 93 (Sunsoft-2 on Sunsoft-3R board), a port of MesenCE's Sunsoft93: 16 KB PRG banking; bit 0
	enables CHR (unmapped when clear).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, bit32.rshift(Value, 4) % 0x8)
		if bit32.btest(Value, 0x01) then
			Cart.SelectChrPage(0, 0)
		else
			Cart.RemovePpuMemoryMapping(0x0000, 0x1FFF)
		end
	end

	-- InitMapper
	Cart.SelectPrgPage(1, -1)

	return {
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
