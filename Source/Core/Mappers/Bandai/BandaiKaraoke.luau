--!optimize 2

--[[
	Mapper 188 (Bandai Karaoke Studio), a port of MesenCE's BandaiKaraoke: 16 KB PRG banking between the
	internal ROM and the expansion ROM (open bus when absent), and the microphone read at $6000-$7FFF.

	Design Notes
		The microphone gets no input: its buttons read as released (bits 0-1 set, bit 2 clear).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

-- BandaiMicrophone::ReadRam with A, B and the microphone released
const MicrophoneIdle = 0x03

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		AllowRegisterRead = true,
		HasBusConflicts = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function ReadRegister(_Address: number): number
		return bit32.bor(MicrophoneIdle, bit32.band(Cart.GetOpenBus(), 0xF8))
	end

	const function WriteRegister(_Address: number, Value: number)
		if bit32.btest(Value, 0x10) then
			-- Internal ROM
			Cart.SelectPrgPage(0, Value % 0x8)
		elseif Cart.PrgSize >= 0x40000 then
			-- Expansion ROM
			Cart.SelectPrgPage(0, bit32.bor(Value % 0x8, 0x08))
		else
			-- Open bus without the expansion ROM
			Cart.RemoveCpuMemoryMapping(0x8000, 0xBFFF)
		end

		Cart.SetMirroringType(if bit32.btest(Value, 0x20) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	-- Only the microphone reads ($6000-$7FFF) are not plain
	const function IsReadPlain(Address: number): boolean
		return Address >= 0x8000
	end

	-- InitMapper
	Cart.AddRegisterRange(0x6000, 0x7FFF, Cartridge.RegisterRead)
	Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	Cart.SelectPrgPage(0, 0)
	Cart.SelectPrgPage(1, 0x07)
	Cart.SelectChrPage(0, 0)

	return {
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		IsReadPlain = IsReadPlain,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
