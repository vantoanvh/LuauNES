--!optimize 2
--!native

--[[
	Mapper 30 (UNROM 512), a port of MesenCE's UnRom512: UNROM with 32 KB CHR RAM banking, optional
	one-screen or four-screen mirroring, and with a battery a self-flashable SST39SF040 PRG ROM (writes
	below $C000 go to the flash).

	Design Notes
		With a battery the battery is the whole PRG ROM as the flash left it, in place of MesenCE's .ips patch
		of it (the save RAM and CHR RAM are not saved).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewFlash = require("./FlashSst39Sf040")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const HasBattery = Info.HasBattery
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		WorkRamSize = 0,
		SaveRamSize = 0,
		ChrRamSize = 0x8000,
		HasBusConflicts = (Info.SubMapperId == 0 and not HasBattery) or Info.SubMapperId == 2,
		AllowRegisterRead = HasBattery,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Info = Cart.Info
	const SubMapperId = Info.SubMapperId
	const HasBattery = Info.HasBattery
	const Flash = NewFlash(Cart.Memory, Cart.PrgRomBase, Cart.PrgSize)
	const FlashRead = Flash.Read
	const FlashWrite = Flash.Write
	const PrgPage = Cart.PrgPage
	const Memory = Cart.Memory
	-- Bits 0 and 3 of the raw header byte 6
	const HeaderMirroringBits = bit32.band(Info.HeaderByte6, 0x09)

	local EnableMirroringBit = false
	local PrgBank = 0

	-- MesenCE applies the saved patch in InitMapper, before anything reads PRG ROM
	const BatteryRegions: { Cartridge.BatteryRegion } = if HasBattery then { { Source = Memory, Base = Cart.PrgRomBase, Size = Cart.PrgSize, Original = Info.Prg } } else {}

	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, -1)

		EnableMirroringBit = false
		if SubMapperId == 3 then
			EnableMirroringBit = true
			Cart.SetMirroringType(Cartridge.Vertical)
		else
			const Mirroring = Cart.GetMirroringType()
			if Mirroring == Cartridge.ScreenAOnly or Mirroring == Cartridge.ScreenBOnly then
				Cart.SetMirroringType(Cartridge.ScreenAOnly)
				EnableMirroringBit = true
			elseif HeaderMirroringBits == 0x00 then
				Cart.SetMirroringType(Cartridge.Horizontal)
			elseif HeaderMirroringBits == 0x01 then
				Cart.SetMirroringType(Cartridge.Vertical)
			elseif HeaderMirroringBits == 0x08 then
				Cart.SetMirroringType(Cartridge.ScreenAOnly)
				EnableMirroringBit = true
			else
				Cart.SetMirroringType(Cartridge.FourScreens)
			end
		end

		if Cart.GetMirroringType() == Cartridge.FourScreens and Cart.ChrRamSize >= 0x8000 then
			-- InfiniteNesLives four-screen variant: the last 8 KB of CHR RAM is always at $2000-$3FFF
			Cart.SetPpuMemoryMappingOffset(0x2000, 0x3FFF, Cartridge.ChrRam, 0x6000, Cartridge.ReadWrite)
		end

		if HasBattery then
			Cart.AddRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
		end

		if SubMapperId == 4 then
			-- The LED register at $8000-$BFFF is not emulated
			Cart.RemoveRegisterRange(0x8000, 0xBFFF, Cartridge.RegisterWrite)
		end
	end

	const function ReadRegister(Address: number): number
		const Value = FlashRead(Address)
		if Value >= 0 then
			return Value
		end

		-- BaseMapper::InternalReadRam
		const Base = PrgPage[Address // 256]
		return if Base >= 0 then buffer.readu8(Memory, Base + Address % 256) else 0
	end

	const function IsReadPlain(_Address: number): boolean
		return not Flash.IsSoftwareIdMode()
	end

	const function WriteRegister(Address: number, Value: number)
		if not HasBattery or Address >= 0xC000 then
			Cart.SelectPrgPage(0, Value % 0x20)
			PrgBank = Value % 0x20

			Cart.SelectChrPage(0, bit32.rshift(Value, 5) % 0x4)

			if EnableMirroringBit then
				if SubMapperId == 3 then
					Cart.SetMirroringType(if bit32.btest(Value, 0x80) then Cartridge.Vertical else Cartridge.Horizontal)
				else
					Cart.SetMirroringType(if bit32.btest(Value, 0x80) then Cartridge.ScreenBOnly else Cartridge.ScreenAOnly)
				end
			end
		else
			FlashWrite(Address % 0x4000 + PrgBank * 0x4000, Value)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Flash.Serialize(Write)
		Write(PrgBank)
	end

	const function Deserialize(Read: () -> number)
		Flash.Deserialize(Read)
		PrgBank = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		-- Register reads exist only with the flash (battery) board; without them PRG reads stay unhooked
		ReadRegister = if HasBattery then ReadRegister else nil,
		IsReadPlain = if HasBattery then IsReadPlain else nil,
		BatteryRegions = BatteryRegions,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
