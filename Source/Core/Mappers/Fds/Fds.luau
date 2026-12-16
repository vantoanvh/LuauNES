--!optimize 2
--!native

--[[
	Famicom Disk System (MesenCE mapper id 65535), a port of MesenCE's Fds: the BIOS at $E000, 32 KB of
	RAM at $6000-$DFFF, 8 KB of CHR RAM, the timer IRQ, the DRAM refresh watchdog IRQ, the disk drive
	(a byte every 149 CPU cycles once the head has passed the 50000-cycle start delay, with the CRC
	accumulator) and the FDS expansion audio, all clocked every CPU cycle.

	Design Notes
		With MesenCE's default settings disk 1 side A is inserted when the console powers on (its first
		input poll) and nothing is inserted, ejected or fast-forwarded automatically, so the auto-insert
		logic is not ported.
		Disk writes change the loaded sides in place. The battery is the disk file as MesenCE's
		RebuildFdsFile makes it, in place of its .ips patch of the file; it is written only once a disk write
		changed a byte, and until then the battery the console started with stays.
]]

const Cartridge = require("@Core/Cartridge")
const FdsDisk = require("@Core/FdsDisk")
const RomLoader = require("@Core/RomLoader")
const NewFdsAudio = require("./FdsAudio")

const NoDiskInserted = 0xFF
const ExternalIrq = 1
const FdsDiskIrq = 8

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
		WorkRamSize = 0x8000,
		WorkRamPageSize = 0x8000,
		RegisterStart = 0x4020,
		RegisterEnd = 0x4097,
		AllowRegisterRead = true,
		HandlesBattery = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Disk = Cart.Info.Disk or error("FDS image without disk data")
	const Sides = Disk.Sides
	const UseQdFormat = Disk.UseQdFormat

	-- MesenCE patches the original file with the saved changes and loads the disk from that
	if const Battery = Cart.Battery then
		for Index, Side in FdsDisk.Load(Battery, UseQdFormat).Sides do
			Sides[Index] = Side
		end
	end

	const Audio = NewFdsAudio(Cart)
	const AudioClock = Audio.Clock
	const SetIrqSource = Cart.SetIrqSource
	const ClearIrqSource = Cart.ClearIrqSource
	const InternalRead = Cart.InternalRead
	const InternalWriteRam = Cart.InternalWriteRam

	-- Write registers
	local IrqReloadValue = 0
	local IrqCounter = 0
	local IrqEnabled = false
	local IrqRepeatEnabled = false
	local TimerIrqPending = false
	local DiskRegEnabled = true
	local SoundRegEnabled = true
	local WriteDataReg = 0
	local MotorOn = false
	local ResetTransfer = false
	local ReadMode = false
	local CrcControl = false
	local DiskReady = false
	local DiskIrqEnabled = false
	local ExtConWriteReg = 0

	-- MesenCE's _needSave: a disk write changed a byte since the last save
	local NeedSave = false
	local SavedBattery = Cart.Battery

	-- Read registers
	local BadCrc = false
	local EndOfHead = false
	local ReadDataReg = 0

	-- Drive state
	local DiskNumber = NoDiskInserted
	local DiskPosition = 0
	local Delay = 0
	local CrcAccumulator = 0
	local PreviousCrcControlFlag = false
	local GapEnded = true
	local ScanningDisk = false
	local TransferComplete = false

	-- DRAM refresh watchdog
	local WatchdogIrqEnabled = false
	local WatchdogIrqPending = false
	local DramAccessed = false
	local DramRow = 0
	local WatchdogTimer = 4095

	const function UpdateIrqState()
		if TimerIrqPending or WatchdogIrqPending then
			SetIrqSource(ExternalIrq)
		else
			ClearIrqSource(ExternalIrq)
		end
	end

	const function Init()
		-- BIOS, work RAM and CHR RAM
		Cart.SetCpuMemoryMapping(0xE000, 0xFFFF, 0, Cartridge.PrgRom, Cartridge.Read)
		Cart.SetCpuMemoryMapping(0x6000, 0xDFFF, 0, Cartridge.WorkRam, Cartridge.ReadWrite)
		Cart.SelectChrPage(0, 0)

		-- The first input poll inserts disk 1 side A (MesenCE's FdsAutoLoadDisk)
		if #Sides > 0 then
			DiskNumber = 0
		end
	end

	const function ClockIrq()
		-- Timer IRQ
		if IrqEnabled then
			if IrqCounter == 0 then
				TimerIrqPending = true
				IrqCounter = IrqReloadValue
				if not IrqRepeatEnabled then
					IrqEnabled = false
				end
				UpdateIrqState()
			else
				IrqCounter -= 1
			end
		end

		-- DRAM refresh watchdog: the 12-bit timer IRQs on underflow while enabled; the 7-bit refresh row counts
		-- cycles not accessing PRG RAM and reloads the timer with 3245 when it overflows
		if DiskRegEnabled then
			if WatchdogTimer == 0 then
				WatchdogTimer = 4095
				WatchdogIrqPending = WatchdogIrqEnabled
				UpdateIrqState()
			else
				WatchdogTimer -= 1
			end

			if not DramAccessed then
				if DramRow == 0x7F then
					DramRow = 0
					WatchdogTimer = 3245
				else
					DramRow += 1
				end
			end
		end
		DramAccessed = false
	end

	const function UpdateCrc(Value: number)
		local Crc = bit32.bxor(CrcAccumulator, Value)
		for _ = 1, 8 do
			const Carry = Crc % 2
			Crc //= 2
			if Carry == 1 then
				Crc = bit32.bxor(Crc, 0x8408)
			end
		end
		CrcAccumulator = Crc
	end

	const function ProcessDiskByte()
		ScanningDisk = true

		const Side = Sides[DiskNumber + 1]
		local DiskData = 0
		local NeedIrq = DiskIrqEnabled

		if ReadMode then
			DiskData = buffer.readu8(Side, DiskPosition)

			if not PreviousCrcControlFlag then
				UpdateCrc(DiskData)
			end

			if not DiskReady then
				GapEnded = false
				CrcAccumulator = 0
				BadCrc = false
			elseif DiskData ~= 0 and not GapEnded then
				GapEnded = true
				NeedIrq = false
			end

			if GapEnded then
				TransferComplete = true
				ReadDataReg = DiskData
				if NeedIrq then
					SetIrqSource(FdsDiskIrq)
				end
			end

			if not PreviousCrcControlFlag and CrcControl then
				BadCrc = CrcAccumulator ~= 0
			end
		else
			if not CrcControl then
				TransferComplete = true
				DiskData = WriteDataReg
				if NeedIrq then
					SetIrqSource(FdsDiskIrq)
				end
			end

			if not DiskReady then
				DiskData = 0
				CrcAccumulator = 0
			end

			if not CrcControl then
				UpdateCrc(DiskData)
			else
				DiskData = CrcAccumulator % 0x100
				CrcAccumulator //= 0x100
			end

			if buffer.readu8(Side, DiskPosition) ~= DiskData then
				buffer.writeu8(Side, DiskPosition, DiskData)
				NeedSave = true
			end
			GapEnded = false
			BadCrc = false
		end

		PreviousCrcControlFlag = CrcControl

		DiskPosition += 1
		if DiskPosition >= buffer.len(Side) then
			MotorOn = false
			-- "Kosodate Gokko" expects an IRQ around the end of the disk
			if DiskIrqEnabled then
				SetIrqSource(FdsDiskIrq)
			end
		else
			Delay = 149
		end
	end

	const function CpuClock()
		ClockIrq()
		AudioClock()

		if DiskNumber == NoDiskInserted or not MotorOn then
			-- No disk or the motor is stopped
			EndOfHead = true
			ScanningDisk = false
			return
		end

		if ResetTransfer and not ScanningDisk then
			return
		end

		if EndOfHead then
			Delay = 50000
			EndOfHead = false
			DiskPosition = 0
			GapEnded = false
			return
		end

		if Delay > 0 then
			Delay -= 1
		else
			ProcessDiskByte()
		end
	end

	const function ReadRam(Address: number): number
		DramAccessed = Address >= 0x6000 and Address < 0xE000
		return InternalRead(Address)
	end

	const function WriteRam(Address: number, Value: number)
		DramAccessed = Address >= 0x6000 and Address < 0xE000
		InternalWriteRam(Address, Value)
	end

	const function WriteRegister(Address: number, Value: number)
		if not DiskRegEnabled and Address >= 0x4024 and Address <= 0x4026 then
			return
		end
		-- Only these deny writes during the audio reset
		if not SoundRegEnabled and (Address == 0x4080 or Address == 0x4085 or Address == 0x4088) then
			return
		end

		if Address == 0x4020 then
			IrqReloadValue = IrqReloadValue - IrqReloadValue % 0x100 + Value
		elseif Address == 0x4021 then
			IrqReloadValue = IrqReloadValue % 0x100 + Value * 0x100
		elseif Address == 0x4022 then
			IrqRepeatEnabled = Value % 2 == 1
			IrqEnabled = bit32.btest(Value, 0x02) and DiskRegEnabled
			if IrqEnabled then
				IrqCounter = IrqReloadValue
			else
				TimerIrqPending = false
				UpdateIrqState()
			end
		elseif Address == 0x4023 then
			DiskRegEnabled = Value % 2 == 1
			SoundRegEnabled = bit32.btest(Value, 0x02)
			WatchdogIrqEnabled = Value >= 0x80
			if not WatchdogIrqEnabled then
				WatchdogIrqPending = false
			end

			if not DiskRegEnabled then
				IrqEnabled = false
				-- Disabling the disk registers forces $4025 = $06 and $4026 = $7F
				ResetTransfer = true
				MotorOn = false
				ReadMode = true
				Cart.SetMirroringType(Cartridge.Vertical)
				CrcControl = false
				DiskReady = false
				DiskIrqEnabled = false
				ExtConWriteReg = 0x7F

				-- Reset the DRAM refresh watchdog
				DramRow = 0
				WatchdogTimer = 4095

				TimerIrqPending = false
				WatchdogIrqPending = false
				ClearIrqSource(FdsDiskIrq)
			end

			UpdateIrqState()

			if not SoundRegEnabled then
				-- Instant muting, mod counter reset
				Audio.WriteRegister(0x4080, 0x80)
				Audio.WriteRegister(0x4085, 0x00)
			end
		elseif Address == 0x4024 then
			WriteDataReg = Value
			TransferComplete = false
			ClearIrqSource(FdsDiskIrq)
		elseif Address == 0x4025 then
			ResetTransfer = Value % 2 == 0
			MotorOn = not bit32.btest(Value, 0x02)
			ReadMode = bit32.btest(Value, 0x04)
			Cart.SetMirroringType(if bit32.btest(Value, 0x08) then Cartridge.Horizontal else Cartridge.Vertical)
			CrcControl = bit32.btest(Value, 0x10)
			DiskReady = bit32.btest(Value, 0x40)
			DiskIrqEnabled = Value >= 0x80
			ClearIrqSource(FdsDiskIrq)
		elseif Address == 0x4026 then
			-- The external connector only wires 7 bits
			ExtConWriteReg = Value % 0x80
		elseif Address >= 0x4040 then
			Audio.WriteRegister(Address, Value)
		end
	end

	const function ReadRegister(Address: number): number
		if Address >= 0x4040 then
			return Audio.ReadRegister(Address)
		end

		local Value = Cart.GetOpenBus()
		if Address == 0x4030 then
			-- Bits 2 and 5 are open bus
			Value = bit32.band(Value, 0x24)
			if TimerIrqPending then
				Value += 0x01
			end
			if WatchdogIrqPending then
				Value += 0x02
			end
			if Cart.GetMirroringType() == Cartridge.Horizontal then
				Value += 0x08
			end
			if UseQdFormat and BadCrc then
				Value += 0x10
			end
			if TransferComplete then
				Value += 0x80
			end

			-- Acknowledges every FDS IRQ except the byte transfer flag
			TimerIrqPending = false
			WatchdogIrqPending = false
			ClearIrqSource(ExternalIrq)
			return Value
		elseif Address == 0x4031 then
			TransferComplete = false
			ClearIrqSource(FdsDiskIrq)
			return ReadDataReg
		elseif Address == 0x4032 then
			-- Bits 3-7 are open bus; inserted disks are always writable
			const Inserted = DiskNumber ~= NoDiskInserted
			Value = bit32.band(Value, 0xF8)
			if not Inserted then
				Value += 0x01 + 0x04
			end
			if not Inserted or not ScanningDisk then
				Value += 0x02
			end
			return Value
		elseif Address == 0x4033 then
			-- The drive power/battery bit reads as 0 while the motor is off
			return if MotorOn then ExtConWriteReg + 0x80 else ExtConWriteReg
		end
		return Value
	end

	const function WriteBool(Write: (Value: number) -> (), Value: boolean)
		Write(if Value then 1 else 0)
	end

	const function SaveBattery(): buffer?
		if NeedSave then
			SavedBattery = FdsDisk.Rebuild(Disk)
			NeedSave = false
		end

		return SavedBattery
	end

	const function Serialize(Write: (Value: number) -> ())
		Audio.Serialize(Write)
		Write(IrqReloadValue)
		Write(IrqCounter)
		WriteBool(Write, IrqEnabled)
		WriteBool(Write, IrqRepeatEnabled)
		WriteBool(Write, DiskRegEnabled)
		WriteBool(Write, SoundRegEnabled)
		Write(WriteDataReg)
		WriteBool(Write, MotorOn)
		WriteBool(Write, ResetTransfer)
		WriteBool(Write, ReadMode)
		WriteBool(Write, CrcControl)
		WriteBool(Write, DiskReady)
		WriteBool(Write, DiskIrqEnabled)
		Write(ExtConWriteReg)
		WriteBool(Write, BadCrc)
		WriteBool(Write, EndOfHead)
		Write(ReadDataReg)
		Write(DiskNumber)
		Write(DiskPosition)
		Write(Delay)
		WriteBool(Write, PreviousCrcControlFlag)
		WriteBool(Write, GapEnded)
		WriteBool(Write, ScanningDisk)
		WriteBool(Write, TransferComplete)
		Write(CrcAccumulator)
		WriteBool(Write, TimerIrqPending)
		WriteBool(Write, WatchdogIrqPending)
		WriteBool(Write, WatchdogIrqEnabled)
		WriteBool(Write, DramAccessed)
		Write(DramRow)
		Write(WatchdogTimer)
		-- The whole sides, 4 bytes at a time
		for _, Side in Sides do
			const Size = buffer.len(Side)
			Write(Size)
			for Position = 0, Size - 4, 4 do
				Write(buffer.readu32(Side, Position))
			end
			for Position = Size - Size % 4, Size - 1 do
				Write(buffer.readu8(Side, Position))
			end
		end
	end

	const function Deserialize(Read: () -> number)
		Audio.Deserialize(Read)
		IrqReloadValue = Read()
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
		IrqRepeatEnabled = Read() ~= 0
		DiskRegEnabled = Read() ~= 0
		SoundRegEnabled = Read() ~= 0
		WriteDataReg = Read()
		MotorOn = Read() ~= 0
		ResetTransfer = Read() ~= 0
		ReadMode = Read() ~= 0
		CrcControl = Read() ~= 0
		DiskReady = Read() ~= 0
		DiskIrqEnabled = Read() ~= 0
		ExtConWriteReg = Read()
		BadCrc = Read() ~= 0
		EndOfHead = Read() ~= 0
		ReadDataReg = Read()
		DiskNumber = Read()
		DiskPosition = Read()
		Delay = Read()
		PreviousCrcControlFlag = Read() ~= 0
		GapEnded = Read() ~= 0
		ScanningDisk = Read() ~= 0
		TransferComplete = Read() ~= 0
		CrcAccumulator = Read()
		TimerIrqPending = Read() ~= 0
		WatchdogIrqPending = Read() ~= 0
		WatchdogIrqEnabled = Read() ~= 0
		DramAccessed = Read() ~= 0
		DramRow = Read()
		WatchdogTimer = Read()

		-- The battery is not part of the state: it is made again when the sides are not those this console
		-- started with
		NeedSave = false
		for Index, StartSide in Sides do
			const Size = Read()
			const Side = buffer.create(Size)
			for Position = 0, Size - 4, 4 do
				buffer.writeu32(Side, Position, Read())
			end
			for Position = Size - Size % 4, Size - 1 do
				buffer.writeu8(Side, Position, Read())
			end

			if buffer.tostring(Side) ~= buffer.tostring(StartSide) then
				NeedSave = true
			end
			Sides[Index] = Side
		end
	end

	return {
		Init = Init,
		CpuClock = CpuClock,
		ReadRam = ReadRam,
		WriteRam = WriteRam,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		SaveBattery = SaveBattery,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
