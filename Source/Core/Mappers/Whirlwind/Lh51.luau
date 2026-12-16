--!optimize 2

--[[
	Mapper 309 (LH51), a port of MesenCE's Lh51: $8000 selects the first 8 KB PRG bank (the others are
	fixed to 13-15), $E000 the mirroring.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE000)
		if Register == 0x8000 then
			Cart.SelectPrgPage(0, Value % 0x10)
		elseif Register == 0xE000 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x08) then Cartridge.Horizontal else Cartridge.Vertical)
		end
	end

	-- InitMapper
	Cart.SelectPrgPage(0, 0)
	Cart.SelectPrgPage(1, 13)
	Cart.SelectPrgPage(2, 14)
	Cart.SelectPrgPage(3, 15)
	Cart.SelectChrPage(0, 0)

	return {
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
