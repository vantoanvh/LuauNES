--!optimize 2

--[[
	Mappers 70 and 152 (Bandai 74161/7432), a port of MesenCE's Bandai74161_7432: 16 KB PRG and 8 KB CHR
	banking from one register. With mirroring control (mapper 152, or mapper 70 once a game sets bit 7,
	MesenCE's hack), bit 7 selects one-screen mirroring. New builds the mapper; Create is mapper 70.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
	}
end

const function New(Cart: Cartridge.Cart, EnableMirroringControl: boolean): Cartridge.Hooks
	local MirroringControl = EnableMirroringControl

	const function WriteRegister(_Address: number, Value: number)
		const MirroringBit = bit32.btest(Value, 0x80)
		if MirroringBit then
			-- A game setting the bit is assumed to use the mirroring control
			MirroringControl = true
		end

		if MirroringControl then
			Cart.SetMirroringType(if MirroringBit then Cartridge.ScreenBOnly else Cartridge.ScreenAOnly)
		end

		Cart.SelectPrgPage(0, bit32.rshift(Value, 4) % 0x8)
		Cart.SelectChrPage(0, Value % 0x10)
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if MirroringControl then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		MirroringControl = Read() ~= 0
	end

	-- InitMapper
	Cart.SelectPrgPage(0, 0)
	Cart.SelectPrgPage(1, -1)
	Cart.SelectChrPage(0, 0)
	-- MesenCE's hack for Kamen Rider Club - Gekitotsu Shocker Land (bad header)
	Cart.SetMirroringType(Cartridge.Vertical)

	return {
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return New(Cart, false)
end

return {
	Configure = Configure,
	Create = Create,
	New = New,
}
