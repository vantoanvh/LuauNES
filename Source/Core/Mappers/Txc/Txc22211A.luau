--!optimize 2

--[[
	Mapper 132 (TXC 01-22211), a port of MesenCE's Txc22211A: a TXC chip selects the 32 KB PRG and 8 KB
	CHR banks; reads of $4100 return the chip's accumulator on D0-D3.

	CreateWith builds the board around a bank update (Txc22211C replaces it, as MesenCE's subclass).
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

const function CreateWith(Cart: Cartridge.Cart, UpdateBanks: (Txc: NewTxcChip.TxcChip) -> ()): Cartridge.Hooks
	const Txc = NewTxcChip(false)

	const function ReadRegister(Address: number): number
		const OpenBus = Cart.GetOpenBus()

		local Value = OpenBus

		if bit32.btest(Address, 0x100) then
			Value = bit32.bor(bit32.band(OpenBus, 0xF0), bit32.band(Txc.Read(), 0x0F))
		end
		UpdateBanks(Txc)
		return Value
	end

	const function WriteRegister(Address: number, Value: number)
		Txc.Write(Address, bit32.band(Value, 0x0F))
		UpdateBanks(Txc)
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

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function UpdateBanks(Txc: NewTxcChip.TxcChip)
		Cart.SelectPrgPage(0, bit32.rshift(Txc.GetOutput(), 2) % 0x2)
		Cart.SelectChrPage(0, bit32.band(Txc.GetOutput(), 0x03))
	end

	return CreateWith(Cart, UpdateBanks)
end

return {
	Configure = Configure,
	Create = Create,
	CreateWith = CreateWith,
}
