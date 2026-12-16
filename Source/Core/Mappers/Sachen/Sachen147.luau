--!optimize 2

--[[
	Mapper 147 (Sachen TC-U01-1.5M), a port of MesenCE's Sachen_147: a JV001 chip fed with rotated data
	bits selects the 32 KB PRG and 8 KB CHR banks; reads of $4100 return its accumulator rotated back.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewTxcChip = require("@Core/Mappers/Txc/TxcChip")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x8000,
		RegisterEnd = 0xFFFF,
		AllowRegisterRead = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Txc = NewTxcChip(true)

	const function UpdateState()
		const Output = Txc.GetOutput()
		Cart.SelectPrgPage(0, bit32.rshift(bit32.band(Output, 0x20), 4) + bit32.band(Output, 0x01))
		Cart.SelectChrPage(0, bit32.rshift(bit32.band(Output, 0x1E), 1))
	end

	const function ReadRegister(Address: number): number
		local Value = Cart.GetOpenBus()

		if bit32.band(Address, 0x103) == 0x100 then
			const ChipValue = Txc.Read()
			Value = bit32.band(ChipValue, 0x3F) * 4 + bit32.rshift(bit32.band(ChipValue, 0xC0), 6)
		end
		UpdateState()
		return Value
	end

	const function WriteRegister(Address: number, Value: number)
		Txc.Write(Address, bit32.rshift(bit32.band(Value, 0xFC), 2) + bit32.band(Value, 0x03) * 64)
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
