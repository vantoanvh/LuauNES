--!optimize 2

--[[
	Mapper 232 (Codemasters BF9096, Camerica Quattro), a port of MesenCE's BF9096: a 64 KB outer block and
	a 16 KB inner bank at $8000, the block's last bank at $C000. Submapper 1 (Aladdin Deck Enhancer) swaps
	the block bits.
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
	const IsAladdin = Cart.Info.SubMapperId == 1

	local PrgBlock = 0
	local PrgPage = 0

	const function WriteRegister(Address: number, Value: number)
		if Address >= 0xC000 then
			PrgPage = Value % 0x4
		elseif IsAladdin then
			PrgBlock = bit32.rshift(Value, 4) % 0x2 + bit32.band(bit32.rshift(Value, 2), 0x02)
		else
			PrgBlock = bit32.rshift(Value, 3) % 0x4
		end

		Cart.SelectPrgPage(0, PrgBlock * 4 + PrgPage)
		Cart.SelectPrgPage(1, PrgBlock * 4 + 3)
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgBlock)
		Write(PrgPage)
	end

	const function Deserialize(Read: () -> number)
		PrgBlock = Read()
		PrgPage = Read()
	end

	-- InitMapper
	Cart.SelectPrgPage(0, 0)
	Cart.SelectPrgPage(1, 3)
	Cart.SelectChrPage(0, 0)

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
