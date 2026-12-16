--!optimize 2

--[[
	Mapper 71 (Codemasters BF909x), a port of MesenCE's BF909x: 16 KB PRG at $8000 with the last bank at
	$C000. BF9097 boards (submapper 1, or detected by a write to $9000 as Fire Hawk does) select
	one-screen mirroring at $8000-$BFFF instead.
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
	local Bf9097Mode = false

	const function WriteRegister(Address: number, Value: number)
		if Address == 0x9000 then
			Bf9097Mode = true
		end

		if Address >= 0xC000 or not Bf9097Mode then
			Cart.SelectPrgPage(0, Value)
		else
			Cart.SetMirroringType(if bit32.btest(Value, 0x10) then Cartridge.ScreenAOnly else Cartridge.ScreenBOnly)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if Bf9097Mode then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		Bf9097Mode = Read() ~= 0
	end

	-- InitMapper
	if Cart.Info.SubMapperId == 1 then
		Bf9097Mode = true
	end
	Cart.SelectPrgPage(0, 0)
	Cart.SelectPrgPage(1, -1)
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
