--!optimize 2
--!native

--[[
	Mappers 19 and 210 (Namco 163/175/340), a port of MesenCE's Namco163: three 8 KB PRG banks, eight 1 KB
	CHR banks plus four nametable banks (CHR ROM or CIRAM), work RAM write protection, a 15-bit CPU cycle
	IRQ counter and the Namco 163 expansion audio. Mapper 210 submapper 0 and unknown mapper 19 boards
	detect the variant from the registers written, as MesenCE does.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewNamco163Audio = require("@Core/Mappers/Audio/Namco163Audio")

const ExternalIrq = 1

-- MesenCE's NamcoVariant
const Namco163Variant = 0
const Namco175Variant = 1
const Namco340Variant = 2
const UnknownVariant = 3

const AudioRamSize = 0x80

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
		SaveRamPageSize = 0x800,
		WorkRamPageSize = 0x800,
		AllowRegisterRead = true,
		MapperRamSize = AudioRamSize,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Info = Cart.Info
	const RamType = if Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam
	const Audio = NewNamco163Audio(Cart, Cart.MapperRamBase)
	const AudioClock = Audio.Clock
	const SetIrqSource = Cart.SetIrqSource

	-- With a battery, MesenCE keeps the save RAM and the 128 bytes of audio RAM in one file (the audio RAM
	-- also without save RAM); the CHR RAM is not saved
	const BatteryRegions: { Cartridge.BatteryRegion } = if Info.HasBattery then {
		{ Source = Cart.Memory, Base = Cart.SaveRamBase, Size = Cart.SaveRamSize },
		{ Source = Cart.Memory, Base = Cart.MapperRamBase, Size = AudioRamSize },
	} else {}

	local Variant = UnknownVariant
	local AutoDetectVariant = false
	if Info.MapperId == 19 then
		Variant = Namco163Variant
		AutoDetectVariant = not Info.IsInDatabase and not Info.IsNes20
	elseif Info.SubMapperId == 0 then
		AutoDetectVariant = true
	elseif Info.SubMapperId == 1 then
		Variant = Namco175Variant
	elseif Info.SubMapperId == 2 then
		Variant = Namco340Variant
	end

	local NotNamco340 = false
	local WriteProtect = 0
	local LowChrNtMode = false
	local HighChrNtMode = false
	local IrqCounter = 0

	const function SetVariant(NewVariant: number)
		if AutoDetectVariant and (not NotNamco340 or NewVariant ~= Namco340Variant) then
			Variant = NewVariant
		end
	end

	const function UpdateSaveRamAccess()
		if Variant == Namco163Variant then
			const GlobalWriteEnable = bit32.btest(WriteProtect, 0x40)
			for Page = 0, 3 do
				const Writable = GlobalWriteEnable and not bit32.btest(WriteProtect, 2 ^ Page)
				const Start = 0x6000 + Page * 0x800
				Cart.SetCpuMemoryMapping(Start, Start + 0x7FF, Page, RamType, if Writable then Cartridge.ReadWrite else Cartridge.Read)
			end
		elseif Variant == Namco175Variant then
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, RamType, if WriteProtect % 2 == 1 then Cartridge.ReadWrite else Cartridge.Read)
		else
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, RamType, Cartridge.NoAccess)
		end
	end

	const function Init()
		Cart.AddRegisterRange(0x4800, 0x5FFF, Cartridge.RegisterAny)
		Cart.RemoveRegisterRange(0x6000, 0xFFFF, Cartridge.RegisterRead)
		Cart.SelectPrgPage(3, -1)
		UpdateSaveRamAccess()
	end

	const function CpuClock()
		if IrqCounter >= 0x8000 and IrqCounter ~= 0xFFFF then
			IrqCounter += 1
			if IrqCounter == 0xFFFF then
				SetIrqSource(ExternalIrq)
			end
		end

		if Variant == Namco163Variant then
			AudioClock()
		end
	end

	const function WriteRam(Address: number, Value: number)
		if Address >= 0x6000 and Address <= 0x7FFF then
			NotNamco340 = true
			if Variant == Namco340Variant then
				SetVariant(UnknownVariant)
			end
		end
		Cart.InternalWriteRam(Address, Value)
	end

	const function ReadRegister(Address: number): number
		const Group = bit32.band(Address, 0xF800)
		if Group == 0x4800 then
			return Audio.ReadRegister(Address)
		elseif Group == 0x5000 then
			return IrqCounter % 0x100
		elseif Group == 0x5800 then
			return IrqCounter // 0x100
		end
		return Cart.GetOpenBus()
	end

	-- CHR bank Bank (0-11): CIRAM for values >= $E0 when the bank allows nametables
	const function SelectChrBank(Bank: number, Value: number, AllowNametable: boolean)
		if AllowNametable and Value >= 0xE0 then
			Cart.SelectChrPage(Bank, Value % 2, Cartridge.NametableRam)
		else
			Cart.SelectChrPage(Bank, Value)
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF800)

		if Register == 0x4800 then
			SetVariant(Namco163Variant)
			Audio.WriteRegister(Register, Value)
		elseif Register == 0x5000 then
			SetVariant(Namco163Variant)
			IrqCounter = IrqCounter - IrqCounter % 0x100 + Value
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0x5800 then
			SetVariant(Namco163Variant)
			IrqCounter = IrqCounter % 0x100 + Value * 0x100
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register <= 0x9800 then
			SelectChrBank((Register - 0x8000) // 0x800, Value, not LowChrNtMode and Variant == Namco163Variant)
		elseif Register <= 0xB800 then
			SelectChrBank((Register - 0xA000) // 0x800 + 4, Value, not HighChrNtMode and Variant == Namco163Variant)
		elseif Register <= 0xD800 then
			if Register >= 0xC800 then
				SetVariant(Namco163Variant)
			elseif Variant ~= Namco163Variant then
				SetVariant(Namco175Variant)
			end

			if Variant == Namco175Variant then
				WriteProtect = Value
				UpdateSaveRamAccess()
			else
				SelectChrBank((Register - 0xC000) // 0x800 + 8, Value, true)
			end
		elseif Register == 0xE000 then
			if Value >= 0x80 then
				SetVariant(Namco340Variant)
			elseif bit32.btest(Value, 0x40) and Variant ~= Namco163Variant then
				SetVariant(Namco340Variant)
			end

			Cart.SelectPrgPage(0, Value % 0x40)

			if Variant == Namco340Variant then
				const Mode = Value // 0x40
				if Mode == 0 then
					Cart.SetMirroringType(Cartridge.ScreenAOnly)
				elseif Mode == 1 then
					Cart.SetMirroringType(Cartridge.Vertical)
				elseif Mode == 2 then
					Cart.SetMirroringType(Cartridge.ScreenBOnly)
				else
					Cart.SetMirroringType(Cartridge.Horizontal)
				end
			elseif Variant == Namco163Variant then
				Audio.WriteRegister(Register, Value)
			end
		elseif Register == 0xE800 then
			Cart.SelectPrgPage(1, Value % 0x40)
			if Variant == Namco163Variant then
				LowChrNtMode = bit32.btest(Value, 0x40)
				HighChrNtMode = Value >= 0x80
			end
		elseif Register == 0xF000 then
			Cart.SelectPrgPage(2, Value % 0x40)
		elseif Register == 0xF800 then
			SetVariant(Namco163Variant)
			if Variant == Namco163Variant then
				WriteProtect = Value
				UpdateSaveRamAccess()
				Audio.WriteRegister(Register, Value)
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Audio.Serialize(Write)
		Write(Variant)
		Write(if NotNamco340 then 1 else 0)
		Write(if AutoDetectVariant then 1 else 0)
		Write(WriteProtect)
		Write(if LowChrNtMode then 1 else 0)
		Write(if HighChrNtMode then 1 else 0)
		Write(IrqCounter)
	end

	const function Deserialize(Read: () -> number)
		Audio.Deserialize(Read)
		Variant = Read()
		NotNamco340 = Read() ~= 0
		AutoDetectVariant = Read() ~= 0
		WriteProtect = Read()
		LowChrNtMode = Read() ~= 0
		HighChrNtMode = Read() ~= 0
		IrqCounter = Read()
	end

	return {
		Init = Init,
		CpuClock = CpuClock,
		WriteRam = if AutoDetectVariant then WriteRam else nil,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		BatteryRegions = BatteryRegions,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
