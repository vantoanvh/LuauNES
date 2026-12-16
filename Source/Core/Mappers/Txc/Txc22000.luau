--!optimize 2

--[[
	Mapper 36 (TXC 01-22000-400), a port of MesenCE's Txc22000: a TXC chip selects the 32 KB PRG bank,
	$4200 writes the 8 KB CHR bank; reads of $4100 return the chip's accumulator on D4-D5.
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

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Txc = NewTxcChip(false)

	local ChrBank = 0

	const function UpdateState()
		Cart.SelectPrgPage(0, bit32.band(Txc.GetOutput(), 0x03))
		Cart.SelectChrPage(0, ChrBank)
	end

	const function ReadRegister(Address: number): number
		const OpenBus = Cart.GetOpenBus()

		local Value = OpenBus

		if bit32.band(Address, 0x103) == 0x100 then
			Value = bit32.bor(bit32.band(OpenBus, 0xCF), bit32.band(Txc.Read() * 16, 0x30))
		end
		UpdateState()
		return Value
	end

	const function WriteRegister(Address: number, Value: number)
		if bit32.band(Address, 0xF200) == 0x4200 then
			ChrBank = Value
		end
		Txc.Write(Address, bit32.rshift(Value, 4) % 0x4)
		UpdateState()
	end

	-- Registers end at $5FFF (reads of $8000-$FFFF are plain)
	const function IsReadPlain(_Address: number): boolean
		return true
	end

	const function Serialize(Write: (Value: number) -> ())
		Txc.Serialize(Write)
		Write(ChrBank)
	end

	const function Deserialize(Read: () -> number)
		Txc.Deserialize(Read)
		ChrBank = Read()
	end

	-- InitMapper
	Cart.AddRegisterRange(0x4100, 0x5FFF, Cartridge.RegisterAny)
	Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	ChrBank = 0
	Cart.SelectPrgPage(0, 0)
	Cart.SelectChrPage(0, 0)

	return {
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		IsReadPlain = IsReadPlain,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
