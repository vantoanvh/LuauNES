--!optimize 2

--[[
	Mapper 136 (Sachen SA-002), a port of MesenCE's Sachen_136: a JV001 chip selects the 8 KB CHR bank;
	reads of $4100 return its accumulator on D0-D5.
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
		Cart.SelectChrPage(0, Txc.GetOutput())
	end

	const function ReadRegister(Address: number): number
		const OpenBus = Cart.GetOpenBus()

		local Value: number

		if bit32.band(Address, 0x103) == 0x100 then
			Value = bit32.bor(bit32.band(OpenBus, 0xC0), bit32.band(Txc.Read(), 0x3F))
		else
			Value = OpenBus
		end
		UpdateState()
		return Value
	end

	const function WriteRegister(Address: number, Value: number)
		Txc.Write(Address, bit32.band(Value, 0x3F))
		UpdateState()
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
