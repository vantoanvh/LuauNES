--!optimize 2

--[[
	Mapper 172 (TXC 01-22211 with JV001), a port of MesenCE's Txc22211B: data bits D0-D5 reach the
	JV001 chip reversed; its output selects the 8 KB CHR bank and its invert flag the mirroring.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewTxcChip = require("./TxcChip")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x8000,
		RegisterEnd = 0xFFFF,
		AllowRegisterRead = true,
	}
end

-- Reverses bits 0-5
const function ConvertValue(Value: number): number
	return bit32.band(Value, 0x01) * 32 + bit32.band(Value, 0x02) * 8 + bit32.band(Value, 0x04) * 2 + bit32.rshift(bit32.band(Value, 0x08), 1) + bit32.rshift(bit32.band(Value, 0x10), 3) + bit32.rshift(bit32.band(Value, 0x20), 5)
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Txc = NewTxcChip(true)

	const function UpdateState()
		Cart.SelectChrPage(0, Txc.GetOutput())
		Cart.SetMirroringType(if Txc.GetInvertFlag() then Cartridge.Vertical else Cartridge.Horizontal)
	end

	const function ReadRegister(Address: number): number
		const OpenBus = Cart.GetOpenBus()

		local Value = OpenBus

		if bit32.band(Address, 0x103) == 0x100 then
			Value = bit32.bor(bit32.band(OpenBus, 0xC0), ConvertValue(Txc.Read()))
		end
		UpdateState()
		return Value
	end

	const function WriteRegister(Address: number, Value: number)
		Txc.Write(Address, ConvertValue(Value))
		if Address >= 0x8000 then
			UpdateState()
		end
	end

	-- Registers end at $5FFF (reads of $8000-$FFFF are plain)
	const function IsReadPlain(_Address: number): boolean
		return true
	end

	-- InitMapper
	Cart.AddRegisterRange(0x4020, 0x5FFF, Cartridge.RegisterAny)
	Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	Cart.SelectPrgPage(0, 0)
	Cart.SelectChrPage(0, 0)

	return {
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		IsReadPlain = IsReadPlain,
		Serialize = Txc.Serialize,
		Deserialize = Txc.Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
