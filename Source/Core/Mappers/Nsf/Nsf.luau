--!optimize 2

--[[
	NSF/NSFe player (MesenCE mapper id 65534), a port of MesenCE's NsfMapper: the player "BIOS" at $4100
	calls INIT once, then PLAY from the IRQ of a CPU-cycle counter reloaded from the play speed. PRG is
	banked in 4 KB pages through $5FF6-$5FFF; the expansion audio chips the header lists are mapped at
	their usual registers.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewMmc5Audio = require("@Core/Mappers/Audio/Mmc5Audio")
const NewVrc6Audio = require("@Core/Mappers/Audio/Vrc6Audio")
const NewVrc7Audio = require("@Core/Mappers/Audio/Vrc7Audio")
const NewNamco163Audio = require("@Core/Mappers/Audio/Namco163Audio")
const NewSunsoft5bAudio = require("@Core/Mappers/Audio/Sunsoft5bAudio")
const NewFdsAudio = require("@Core/Mappers/Fds/FdsAudio")

const ExternalIrq = 1

-- NsfSoundChips
const Vrc6Chip = 0x01
const Vrc7Chip = 0x02
const FdsChip = 0x04
const Mmc5Chip = 0x08
const NamcoChip = 0x10
const SunsoftChip = 0x20

--[[
	$4100 reset: CLI; JSR INIT; STA $4100 (clear the IRQ); CLI; loop: JMP loop
	$4110 irq:   STA $4100 (clear the IRQ); JSR PLAY; CLI; RTI
]]
const Bios = {
	0x58, 0x20, 0x00, 0x00, 0x8D, 0x00, 0x41, 0x58, 0x4C, 0x08, 0x41, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x8D, 0x00, 0x41, 0x20, 0x00, 0x00, 0x58, 0x40,
}

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x1000,
		ChrPageSize = 0x2000,
		WorkRamSize = 0x4000,
		WorkRamPageSize = 0x1000,
		AllowRegisterRead = true,
		-- The first 0x100 bytes hold the BIOS, the next 0x80 the Namco 163 audio RAM
		MapperRamSize = 0x180,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Header = Cart.Info.Nsf or error("NSF mapper without an NSF header")
	const Chips = Header.SoundChips
	const HasMmc5 = bit32.btest(Chips, Mmc5Chip)
	const HasVrc6 = bit32.btest(Chips, Vrc6Chip)
	const HasVrc7 = bit32.btest(Chips, Vrc7Chip)
	const HasNamco = bit32.btest(Chips, NamcoChip)
	const HasSunsoft = bit32.btest(Chips, SunsoftChip)
	const HasFds = bit32.btest(Chips, FdsChip)
	const Memory = Cart.Memory
	const MapperRamBase = Cart.MapperRamBase
	const SetIrqSource = Cart.SetIrqSource
	const ClearIrqSource = Cart.ClearIrqSource
	-- MesenCE changes the header's bank setup when it has none; this copy is the mapper's
	const BankSetup = table.clone(Header.BankSetup)

	-- MesenCE's (uint16_t)(play speed * clock rate / 1000000.0)
	const PlaySpeed = if Cart.Region == "Ntsc" then Header.PlaySpeedNtsc else Header.PlaySpeedPal
	const IrqReloadValue = PlaySpeed * (Cart.CpuClockRate / 1000000) // 1 % 0x10000

	-- Created on every reset, as in MesenCE (so a soft reset needs no ShiftCycles hook)
	local Mmc5Audio: NewMmc5Audio.Mmc5Audio
	local Vrc6Audio: NewVrc6Audio.Vrc6Audio
	local Vrc7Audio: NewVrc7Audio.Vrc7Audio
	local NamcoAudio: NewNamco163Audio.Namco163Audio
	local SunsoftAudio: NewSunsoft5bAudio.Sunsoft5bAudio
	local FdsAudio: NewFdsAudio.FdsAudio

	local SongNumber = Header.StartingSong - 1
	local IrqCounter = 0
	local MultiplierA = 0
	local MultiplierB = 0

	const function Init()
		Cart.SetCpuMemoryMappingOffset(0x4100, 0x41FF, Cartridge.PrgMapperRam, 0, Cartridge.Read)
		Cart.RemoveRegisterRange(0x0000, 0xFFFF, Cartridge.RegisterAny)
		Cart.AddRegisterRange(0x4100, 0x4100, Cartridge.RegisterWrite)
		Cart.AddRegisterRange(0x5FF6, 0x5FFF, Cartridge.RegisterWrite)

		if HasMmc5 then
			Cart.AddRegisterRange(0x5000, 0x5015, Cartridge.RegisterWrite)
			Cart.AddRegisterRange(0x5205, 0x5206, Cartridge.RegisterAny)
			-- ExRAM
			Cart.SetCpuMemoryMappingOffset(0x5C00, 0x5FFF, Cartridge.WorkRam, 0x3000, Cartridge.ReadWrite)
		end
		if HasVrc6 then
			Cart.AddRegisterRange(0x9000, 0x9003, Cartridge.RegisterWrite)
			Cart.AddRegisterRange(0xA000, 0xA002, Cartridge.RegisterWrite)
			Cart.AddRegisterRange(0xB000, 0xB002, Cartridge.RegisterWrite)
		end
		if HasVrc7 then
			Cart.AddRegisterRange(0x9010, 0x9010, Cartridge.RegisterWrite)
			Cart.AddRegisterRange(0x9030, 0x9030, Cartridge.RegisterWrite)
		end
		if HasNamco then
			Cart.AddRegisterRange(0x4800, 0x4FFF, Cartridge.RegisterAny)
			Cart.AddRegisterRange(0xF800, 0xFFFF, Cartridge.RegisterWrite)
		end
		if HasSunsoft then
			Cart.AddRegisterRange(0xC000, 0xFFFF, Cartridge.RegisterWrite)
		end
		if HasFds then
			Cart.AddRegisterRange(0x4040, 0x4097, Cartridge.RegisterAny)
		end
		-- Reset/IRQ vectors
		Cart.AddRegisterRange(0xFFFC, 0xFFFF, Cartridge.RegisterRead)

		buffer.fill(Memory, MapperRamBase, 0, 0x100)
		for Index, Value in Bios do
			buffer.writeu8(Memory, MapperRamBase + Index - 1, Value)
		end
		buffer.writeu16(Memory, MapperRamBase + 0x02, Header.InitAddress)
		buffer.writeu16(Memory, MapperRamBase + 0x14, Header.PlayAddress)
	end

	const function Reset(SoftReset: boolean)
		if not SoftReset then
			SongNumber = Header.StartingSong - 1
		end
		Mmc5Audio = NewMmc5Audio(Cart)
		Vrc6Audio = NewVrc6Audio(Cart)
		Vrc7Audio = NewVrc7Audio(Cart)
		FdsAudio = NewFdsAudio(Cart)
		SunsoftAudio = NewSunsoft5bAudio(Cart)
		NamcoAudio = NewNamco163Audio(Cart, MapperRamBase + 0x100)
	end

	const function WriteRegister(Address: number, Value: number)
		if HasFds and Address >= 0x4040 and Address <= 0x408A then
			FdsAudio.WriteRegister(Address, Value)
		elseif HasMmc5 and Address >= 0x5000 and Address <= 0x5015 then
			Mmc5Audio.WriteRegister(Address, Value)
		elseif HasNamco and ((Address >= 0x4800 and Address <= 0x4FFF) or Address >= 0xF800) then
			NamcoAudio.WriteRegister(Address, Value)
		elseif HasSunsoft and Address >= 0xC000 then
			SunsoftAudio.WriteRegister(Address, Value)
		elseif Address == 0x4100 then
			IrqCounter = IrqReloadValue
			ClearIrqSource(ExternalIrq)
		elseif Address == 0x5205 then
			MultiplierA = Value
		elseif Address == 0x5206 then
			MultiplierB = Value
		elseif Address == 0x5FF6 then
			Cart.SetCpuMemoryMapping(0x6000, 0x6FFF, Value, Cartridge.PrgRom, Cartridge.ReadWrite)
		elseif Address == 0x5FF7 then
			Cart.SetCpuMemoryMapping(0x7000, 0x7FFF, Value, Cartridge.PrgRom, Cartridge.ReadWrite)
		elseif Address >= 0x5FF8 and Address <= 0x5FFF then
			const Start = 0x8000 + (Address - 0x5FF8) * 0x1000
			-- FDS NSFs can write to $8000-$DFFF
			const Access = if Address <= 0x5FFD and HasFds then Cartridge.ReadWrite else Cartridge.Read
			Cart.SetCpuMemoryMapping(Start, Start + 0xFFF, Value, Cartridge.PrgRom, Access)
		elseif
			(Address >= 0x9000 and Address <= 0x9003)
			or (Address >= 0xA000 and Address <= 0xA002)
			or (Address >= 0xB000 and Address <= 0xB002)
		then
			Vrc6Audio.WriteRegister(Address, Value)
		elseif Address == 0x9010 or Address == 0x9030 then
			Vrc7Audio.WriteRegister(Address, Value)
		end
	end

	const function ReadRegister(Address: number): number
		if HasFds and Address >= 0x4040 and Address <= 0x4097 then
			return FdsAudio.ReadRegister(Address)
		elseif HasNamco and Address >= 0x4800 and Address <= 0x4FFF then
			return NamcoAudio.ReadRegister(Address)
		elseif Address == 0x5205 then
			return MultiplierA * MultiplierB % 0x100
		elseif Address == 0x5206 then
			return MultiplierA * MultiplierB // 0x100
		elseif Address == 0xFFFC then
			return 0x00
		elseif Address == 0xFFFD or Address == 0xFFFF then
			return 0x41
		elseif Address == 0xFFFE then
			return 0x10
		end
		return Cart.GetOpenBus()
	end

	-- INIT (after the power-on sequence, whose CPU reset would undo it)
	const function AfterResetPowerOn()
		Cart.ClearInternalRam()
		buffer.fill(Memory, Cart.WorkRamBase, 0, Cart.WorkRamSize)

		const WriteCpuBus = Cart.WriteCpuBus
		for Address = 0x4000, 0x4012 do
			WriteCpuBus(Address, 0)
		end
		WriteCpuBus(0x4015, 0)
		WriteCpuBus(0x4015, 0x0F)
		WriteCpuBus(0x4017, 0x40)
		WriteCpuBus(0x2000, 0)
		WriteCpuBus(0x2001, 0)

		-- Without a bank setup, the data is mapped from its load address
		local HasBankSwitching = false
		for _, Value in BankSetup do
			if Value ~= 0 then
				HasBankSwitching = true
			end
		end
		if not HasBankSwitching then
			const StartBank = Header.LoadAddress // 0x1000
			for Page = 0, Cart.GetPrgPageCount() - 1 do
				if StartBank + Page > 0x0F then
					break
				end
				if StartBank + Page - 8 >= 0 then
					BankSetup[StartBank + Page - 8 + 1] = Page
				end
			end
		end

		for Index = 0, 7 do
			WriteRegister(0x5FF8 + Index, BankSetup[Index + 1])
		end
		if HasFds then
			WriteRegister(0x5FF6, BankSetup[7])
			WriteRegister(0x5FF7, BankSetup[8])
		end

		Cart.SetCpuRegisters(SongNumber, if Cart.Region == "Pal" then 1 else 0, 0, 0xFD)
		-- Only the player's IRQ (no frame counter or DMC IRQs)
		Cart.SetCpuIrqMask(ExternalIrq)
		IrqCounter = 0
	end

	const function CpuClock()
		if IrqCounter > 0 then
			IrqCounter -= 1
			if IrqCounter == 0 then
				IrqCounter = IrqReloadValue
				SetIrqSource(ExternalIrq)
			end
		end
		if HasNamco then
			NamcoAudio.Clock()
		end
		if HasFds then
			FdsAudio.Clock()
		end
	end

	const function CatchUpAudio(CpuCycle: number)
		if HasMmc5 then
			Mmc5Audio.CatchUp(CpuCycle)
		end
		if HasVrc6 then
			Vrc6Audio.CatchUp(CpuCycle)
		end
		if HasVrc7 then
			Vrc7Audio.CatchUp(CpuCycle)
		end
		if HasSunsoft then
			SunsoftAudio.CatchUp(CpuCycle)
		end
	end

	const function ReportVoices(Report: Cartridge.ReportVoice)
		if HasMmc5 then
			Mmc5Audio.ReportVoices(Report)
		end
		if HasVrc6 then
			Vrc6Audio.ReportVoices(Report)
		end
		if HasSunsoft then
			SunsoftAudio.ReportVoices(Report)
		end
	end

	-- The bank setup and player code are rebuilt identically at power on; the banks themselves are CPU slots
	const function Serialize(Write: (Value: number) -> ())
		Write(SongNumber)
		Write(IrqCounter)
		Write(MultiplierA)
		Write(MultiplierB)

		if HasMmc5 then
			Mmc5Audio.Serialize(Write)
		end
		if HasVrc6 then
			Vrc6Audio.Serialize(Write)
		end
		if HasVrc7 then
			Vrc7Audio.Serialize(Write)
		end
		if HasNamco then
			NamcoAudio.Serialize(Write)
		end
		if HasSunsoft then
			SunsoftAudio.Serialize(Write)
		end
		if HasFds then
			FdsAudio.Serialize(Write)
		end
	end

	const function Deserialize(Read: () -> number)
		SongNumber = Read()
		IrqCounter = Read()
		MultiplierA = Read()
		MultiplierB = Read()

		if HasMmc5 then
			Mmc5Audio.Deserialize(Read)
		end
		if HasVrc6 then
			Vrc6Audio.Deserialize(Read)
		end
		if HasVrc7 then
			Vrc7Audio.Deserialize(Read)
		end
		if HasNamco then
			NamcoAudio.Deserialize(Read)
		end
		if HasSunsoft then
			SunsoftAudio.Deserialize(Read)
		end
		if HasFds then
			FdsAudio.Deserialize(Read)
		end
	end

	return {
		Init = Init,
		Reset = Reset,
		AfterResetPowerOn = AfterResetPowerOn,
		WriteRegister = WriteRegister,
		ReadRegister = ReadRegister,
		CpuClock = CpuClock,
		CatchUpAudio = CatchUpAudio,
		ReportVoices = ReportVoices,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
