--!optimize 2

--[[
	Mapper 104 (Golden Five / Pegasus 5-in-1), a port of MesenCE's GoldenFive: a 128 KB outer block set at
	$8000-$9FFF (when bit 3 is set) and a 16 KB inner bank at $C000-$FFFF; $C000 maps the block's last bank.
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
	local PrgReg = 0

	const function WriteRegister(Address: number, Value: number)
		if Address >= 0xC000 then
			PrgReg = bit32.band(PrgReg, 0xF0) + Value % 0x10
			Cart.SelectPrgPage(0, PrgReg)
		elseif Address <= 0x9FFF and bit32.btest(Value, 0x08) then
			const Block = (Value * 0x10) % 0x80
			PrgReg = PrgReg % 0x10 + Block
			Cart.SelectPrgPage(0, PrgReg)
			Cart.SelectPrgPage(1, Block + 0x0F)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgReg)
	end

	const function Deserialize(Read: () -> number)
		PrgReg = Read()
	end

	-- InitMapper
	Cart.SelectPrgPage(1, 0x0F)

	return {
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
