--!optimize 2
--!native

--[[
	Mapper 111 (Cheapocabra/GTROM), a port of MesenCE's Cheapocabra: one register at $5000-$5FFF and
	$7000-$7FFF selecting a 32 KB PRG bank, an 8 KB CHR RAM bank and one of two 8 KB nametable RAM sets;
	the PRG ROM is a self-flashable SST39SF040.

	Design Notes
		Reading the register writes the open bus value to it (as hardware does).
		The battery is the whole PRG ROM as the flash left it, in place of MesenCE's .ips patch of it (the
		CHR RAM is not saved).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewFlash = require("./FlashSst39Sf040")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		WorkRamSize = 0,
		SaveRamSize = 0,
		RegisterStart = 0x5000,
		RegisterEnd = 0x5FFF,
		ChrRamSize = 0x4000,
		NametableCount = 16,
		AllowRegisterRead = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Flash = NewFlash(Cart.Memory, Cart.PrgRomBase, Cart.PrgSize)
	const FlashRead = Flash.Read
	const FlashWrite = Flash.Write
	const PrgPage = Cart.PrgPage
	const Memory = Cart.Memory

	local PrgRegister = 0

	-- MesenCE applies the saved patch in InitMapper, before anything reads PRG ROM
	const BatteryRegions = { { Source = Memory, Base = Cart.PrgRomBase, Size = Cart.PrgSize, Original = Cart.Info.Prg } }

	const function UpdateRegister(Value: number)
		PrgRegister = Value % 0x10
		Cart.SelectPrgPage(0, PrgRegister)

		Cart.SelectChrPage(0, bit32.rshift(Value, 4) % 0x2)
		const NametableSet = if bit32.btest(Value, 0x20) then 8 else 0
		for Index = 0, 7 do
			Cart.SetNametable(Index, NametableSet + Index)
		end
	end

	const function ReadRegister(Address: number): number
		if Address < 0x8000 then
			UpdateRegister(Cart.GetOpenBus())
		else
			const Value = FlashRead(Address)
			if Value >= 0 then
				return Value
			end
		end

		-- BaseMapper::InternalReadRam
		const Base = PrgPage[Address // 256]
		return if Base >= 0 then buffer.readu8(Memory, Base + Address % 256) else 0
	end

	const function IsReadPlain(Address: number): boolean
		if Address < 0x8000 then
			return Address < 0x7000
		end
		return not Flash.IsSoftwareIdMode()
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			UpdateRegister(Value)
		else
			FlashWrite(PrgRegister * 0x8000 + Address % 0x8000, Value)
		end
	end

	const function Init()
		Cart.AddRegisterRange(0x7000, 0x7FFF, Cartridge.RegisterAny)
		Cart.AddRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterAny)

		WriteRegister(0x5000, Cart.GetPowerOnByte())
	end

	const function Serialize(Write: (Value: number) -> ())
		Flash.Serialize(Write)
		Write(PrgRegister)
	end

	const function Deserialize(Read: () -> number)
		Flash.Deserialize(Read)
		PrgRegister = Read()
	end

	return {
		Init = Init,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		IsReadPlain = IsReadPlain,
		BatteryRegions = BatteryRegions,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
