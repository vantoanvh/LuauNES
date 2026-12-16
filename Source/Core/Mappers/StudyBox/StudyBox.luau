--!optimize 2

--[[
	StudyBox (MesenCE mapper id 65533), a port of MesenCE's StudyBox: the 256 KB BIOS as PRG ROM (16 KB
	pages: $8000 switchable through $4201, $C000 fixed to page 0), 64 KB of work RAM in 4 KB pages
	($4400-$4FFF fixed to page 8; $5000, $6000 and $7000 switchable through $4200), CHR RAM, four-screen
	nametables, and the tape drive at $4200-$4203: 8-bit commands clocked in through $4202 seek pages or
	start the next one, whose lead-in is followed by its bytes at $4200 (one every 3355 CPU cycles, each
	raising an IRQ when enabled).

	The tape audio plays from a page's data start while the motor runs; TakeTapeAudio returns what played
	since the last call, as mono int16 samples at the tape audio's rate. MesenCE mixes it into the final
	output, after the NES audio its hashes cover.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1
const SeekPageDelay = 3000000
const FirstByteDelay = 7820
const ByteDelay = 3355

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		WorkRamSize = 0x10000,
		WorkRamPageSize = 0x1000,
		NametableCount = 4,
		RegisterStart = 0x4200,
		RegisterEnd = 0x4203,
		AllowRegisterRead = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Tape = Cart.Info.StudyBox or error("not a StudyBox tape")
	const Pages = Tape.Pages
	const Audio = Tape.Audio
	const SampleRate = Tape.SampleRate
	const ClockRate = Cart.CpuClockRate
	const SetIrqSource = Cart.SetIrqSource
	const ClearIrqSource = Cart.ClearIrqSource

	local ReadyForBit = false
	local ProcessBitDelay = 0
	local Reg4202 = 0
	local CommandCounter = 0
	local Command = 0
	-- uint8 in MesenCE (wraps), while SeekPage is an int16
	local CurrentPage = 0
	local SeekPage = 0
	local SeekDelay = 0
	local EnableDecoder = false
	local AudioEnabled = false
	local MotorDisabled = true
	local ByteReadDelay = 0
	local IrqEnabled = false
	local PageFound = false
	-- 0-based, as MesenCE's page index
	local PageIndex = 0
	local PagePosition = -1
	local InDataDelay = 0
	local InDataRegion = false

	-- Tape audio: the next sample's byte position in the WAV file (-1 when not playing), and the CPU cycles
	-- played (with the motor running) not yet converted to samples, scaled by the sample rate
	local AudioPosition = -1
	local AudioClockDebt = 0

	const function Init()
		Cart.SelectPrgPage(1, 0)
		Cart.SelectChrPage(0, 0)
		-- The first bank of the second RAM chip (bank 8) is at $4000-$4FFF, without its first 1 KB
		Cart.SetCpuMemoryMapping(0x4000, 0x4FFF, 8, Cartridge.WorkRam)
		Cart.RemoveCpuMemoryMapping(0x4000, 0x43FF)
		Cart.SetMirroringType(Cartridge.FourScreens)
	end

	const function PageData(): buffer
		return Pages[PageIndex + 1].Data
	end

	-- The tape reads through the lead-in before the page's data
	const function ReadLeadInTrack()
		const Page = Pages[PageIndex + 1]
		InDataDelay = (Page.AudioOffset - Page.LeadInOffset) * ClockRate // SampleRate % 0x100000000
		PagePosition = -1
		ByteReadDelay = 0
		MotorDisabled = false
		PageFound = true
	end

	const function CpuClock()
		if ProcessBitDelay > 0 then
			ProcessBitDelay -= 1
			if ProcessBitDelay == 0 then
				ReadyForBit = true
			end
		end

		if MotorDisabled then
			return
		end

		if AudioPosition >= 0 then
			AudioClockDebt += SampleRate
		end

		if SeekPage ~= CurrentPage then
			SeekDelay = (SeekDelay - 1) % 0x100000000
			if SeekDelay == 0 then
				SeekDelay = SeekPageDelay
				CurrentPage = (if SeekPage > CurrentPage then CurrentPage + 1 else CurrentPage - 1) % 0x100
				-- The first page whose header holds the requested page number
				PageIndex = 0
				for Index, Page in Pages do
					if buffer.len(Page.Data) > 5 and buffer.readu8(Page.Data, 5) == CurrentPage - 1 then
						PageIndex = Index - 1
						break
					end
				end
				ReadLeadInTrack()
			end
		elseif InDataDelay > 0 then
			InDataRegion = true
			InDataDelay -= 1
			if InDataDelay == 0 then
				ByteReadDelay = FirstByteDelay
				if Audio then
					AudioPosition = Audio.DataStart + Pages[PageIndex + 1].AudioOffset * 2
					AudioClockDebt = 0
				end
				SetIrqSource(ExternalIrq)
			end
		elseif ByteReadDelay > 0 then
			ByteReadDelay -= 1
			if ByteReadDelay == 0 then
				ByteReadDelay = ByteDelay
				PagePosition += 1
				if PagePosition >= buffer.len(PageData()) then
					PageFound = false
					InDataRegion = false
					MotorDisabled = true
				end
				if IrqEnabled then
					SetIrqSource(ExternalIrq)
				end
			end
		end
	end

	const function ReadRegister(Address: number): number
		if Address == 0x4200 then
			ClearIrqSource(ExternalIrq)
			const Data = PageData()
			if PagePosition >= 0 and PagePosition < buffer.len(Data) then
				return buffer.readu8(Data, PagePosition)
			end
			-- After command $86, games expect one $AA byte before the $C5 header
			return 0xAA
		elseif Address == 0x4201 then
			const Value = bit32.bor(if InDataRegion then 0x20 else 0, if PageFound then 0x40 else 0, if EnableDecoder then 0x80 else 0)
			PageFound = false
			return Value
		elseif Address == 0x4202 then
			return if ReadyForBit then 0x40 else 0
		end
		return 0
	end

	-- A command clocked in through $4202
	const function RunCommand()
		if Command >= 0x01 and Command < 0x40 then
			-- Forward that many pages
			SeekPage = Command + CurrentPage
			SeekDelay = SeekPageDelay
			MotorDisabled = false
		elseif Command > 0x40 and Command < 0x80 then
			-- Back that many pages
			SeekPage = CurrentPage - (Command - 0x40)
			SeekDelay = SeekPageDelay
			MotorDisabled = false
		elseif Command == 0 then
			-- Back to the start of this page
			SeekPage = CurrentPage
			CurrentPage = (CurrentPage - 1) % 0x100
			SeekDelay = SeekPageDelay
			MotorDisabled = false
		elseif Command == 0x86 then
			-- Restart the motor on the next page (back to the first after the last)
			PageIndex = if PageIndex < #Pages - 1 then PageIndex + 1 else 0
			ReadLeadInTrack()
		end
	end

	const function WriteRegister(Address: number, Value: number)
		if Address == 0x4200 then
			const Bank = bit32.rshift(bit32.band(Value, 0xC0), 5)
			Cart.SetCpuMemoryMapping(0x6000, 0x6FFF, Bank, Cartridge.WorkRam)
			Cart.SetCpuMemoryMapping(0x7000, 0x7FFF, Bank + 1, Cartridge.WorkRam)
			Cart.SetCpuMemoryMapping(0x5000, 0x5FFF, bit32.band(Value, 0x07) + 8, Cartridge.WorkRam)
		elseif Address == 0x4201 then
			Cart.SelectPrgPage(0, Value)
		elseif Address == 0x4202 then
			-- Bit 4 falling clocks bit 7 into the command
			if bit32.btest(Reg4202, 0x10) and not bit32.btest(Value, 0x10) then
				Command = bit32.bor(bit32.lshift(Command, 1) % 0x100, bit32.rshift(Value, 7))
				CommandCounter += 1
				if CommandCounter == 8 then
					CommandCounter = 0
					RunCommand()
				end
			end
			if bit32.btest(Value, 0x10) then
				ReadyForBit = false
				ProcessBitDelay = 100
			end
			-- Bit 5 falling resets the drive
			if bit32.btest(Reg4202, 0x20) and not bit32.btest(Value, 0x20) then
				Command = 0
				CommandCounter = 0
				ReadyForBit = true
			end
			if bit32.band(Value, 0x04) ~= bit32.band(Reg4202, 0x04) then
				AudioEnabled = not bit32.btest(Value, 0x04)
			end
			Reg4202 = Value
			EnableDecoder = bit32.btest(Value, 0x01)
			IrqEnabled = bit32.btest(Value, 0x02)
			ClearIrqSource(ExternalIrq)
		end
	end

	const function TakeTapeAudio(): (buffer, number)
		const Wav = Audio
		if not Wav or AudioPosition < 0 then
			AudioClockDebt = 0
			return buffer.create(0), 0
		end
		const File = Wav.File
		const Owed = AudioClockDebt // ClockRate
		AudioClockDebt -= Owed * ClockRate
		const Count = math.max(0, math.min(Owed, (buffer.len(File) - AudioPosition) // 2))
		const Samples = buffer.create(Count * 2)
		buffer.copy(Samples, 0, File, AudioPosition, Count * 2)
		AudioPosition += Count * 2
		if AudioPosition + 2 > buffer.len(File) then
			-- Played to the end of the file
			AudioPosition = -1
		end
		return Samples, Count
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if ReadyForBit then 1 else 0)
		Write(ProcessBitDelay)
		Write(Reg4202)
		Write(CommandCounter)
		Write(Command)
		Write(CurrentPage)
		Write(SeekPage)
		Write(SeekDelay)
		Write(if EnableDecoder then 1 else 0)
		Write(if AudioEnabled then 1 else 0)
		Write(if MotorDisabled then 1 else 0)
		Write(ByteReadDelay)
		Write(if IrqEnabled then 1 else 0)
		Write(if PageFound then 1 else 0)
		Write(PageIndex)
		Write(PagePosition)
		Write(InDataDelay)
		Write(if InDataRegion then 1 else 0)
		Write(AudioPosition)
		Write(AudioClockDebt)
	end

	const function Deserialize(Read: () -> number)
		ReadyForBit = Read() ~= 0
		ProcessBitDelay = Read()
		Reg4202 = Read()
		CommandCounter = Read()
		Command = Read()
		CurrentPage = Read()
		SeekPage = Read()
		SeekDelay = Read()
		EnableDecoder = Read() ~= 0
		AudioEnabled = Read() ~= 0
		MotorDisabled = Read() ~= 0
		ByteReadDelay = Read()
		IrqEnabled = Read() ~= 0
		PageFound = Read() ~= 0
		PageIndex = Read()
		PagePosition = Read()
		InDataDelay = Read()
		InDataRegion = Read() ~= 0
		AudioPosition = Read()
		AudioClockDebt = Read()
	end

	return {
		Init = Init,
		CpuClock = CpuClock,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		TakeTapeAudio = TakeTapeAudio,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
