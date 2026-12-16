--!optimize 2
--!native

--[[
	Famicom Disk System expansion audio, a port of MesenCE's FdsAudio, BaseFdsChannel and ModChannel: a
	64-step wavetable channel with a volume envelope, pitch-modulated by a 64-entry modulation table with
	its own envelope, clocked every CPU cycle; the output level is reported as changes.

	Owned State
		The volume channel (Volume*) and the modulator (Mod*) share MesenCE's BaseFdsChannel fields; the
		envelope timers are uint32 (a tick at 0 wraps to 2^32 - 1, as in MesenCE).
]]

const Cartridge = require("@Core/Cartridge")

const FdsChannel = 5
const ModReset = 0xFF
const WaveVolumeTable = { [0] = 36, 24, 17, 14 }
const ModLut = { [0] = 0, 1, 2, 4, ModReset, -4, -2, -1 }

export type FdsAudio = {
	Clock: () -> (),
	ReadRegister: (Address: number) -> number,
	WriteRegister: (Address: number, Value: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewFdsAudio(Cart: Cartridge.Cart): FdsAudio
	const AddExpansionAudioDelta = Cart.AddExpansionAudioDelta
	const GetCycleCount = Cart.GetCycleCount

	-- WaveTable[0..63], ModTable[0..63]
	const WaveTable = table.create(64, 0)
	WaveTable[0] = 0
	const ModTable = table.create(64, 0)
	ModTable[0] = 0

	-- Volume channel (BaseFdsChannel)
	local VolumeSpeed = 0
	local VolumeGain = 0
	local VolumeEnvelopeOff = false
	local VolumeIncrease = false
	local VolumeFrequency = 0
	local VolumeTimer = 0
	local VolumeMasterSpeed = 0xE8

	-- Modulator (ModChannel)
	local ModSpeed = 0
	local ModGain = 0
	local ModEnvelopeOff = false
	local ModIncrease = false
	local ModFrequency = 0
	local ModTimer = 0
	local ModMasterSpeed = 0xE8
	local ModCounter = 0
	local ModulationDisabled = false
	local ModTablePosition = 0
	local ModOverflowCounter = 0
	local ModOutput = 0

	local WaveWriteEnabled = false
	local DisableEnvelopes = false
	local HaltWaveform = false
	local MasterVolume = 0
	local WaveOverflowCounter = 0
	local WavePitch = 0
	local WavePosition = 0
	local LastOutput = 0

	-- ModChannel::UpdateCounter (an int8 argument)
	const function UpdateCounter(Value: number)
		local Counter = (Value + 0x80) % 0x100 - 0x80
		if Counter >= 64 then
			Counter -= 128
		elseif Counter < -64 then
			Counter += 128
		end
		ModCounter = Counter
	end

	-- ModChannel::UpdateOutput (NesDev wiki algorithm)
	const function UpdateModOutput(VolumePitch: number)
		-- 1. multiply counter by gain, lose the lowest 4 bits but "round" in a strange way
		local Temp = ModCounter * ModGain
		const Remainder = Temp % 16
		Temp //= 16
		if Remainder > 0 and Temp // 0x80 % 2 == 0 then
			Temp += if ModCounter < 0 then -1 else 2
		end
		-- 2. wrap if a certain range is exceeded
		if Temp >= 192 then
			Temp -= 256
		elseif Temp < -64 then
			Temp += 256
		end
		-- 3. multiply by pitch, then round to nearest while dropping 6 bits
		Temp *= VolumePitch
		const Low = Temp % 64
		Temp //= 64
		if Low >= 32 then
			Temp += 1
		end
		ModOutput = Temp
	end

	const function ResetVolumeTimer()
		VolumeTimer = 8 * (VolumeSpeed + 1) * (VolumeMasterSpeed + 1)
	end

	const function ResetModTimer()
		ModTimer = 8 * (ModSpeed + 1) * (ModMasterSpeed + 1)
	end

	const function UpdateOutput()
		if WaveWriteEnabled then
			return
		end

		const Level = math.min(VolumeGain, 32) * WaveVolumeTable[MasterVolume]
		const Output = WaveTable[WavePosition] * Level // 1152
		if Output ~= LastOutput then
			AddExpansionAudioDelta(FdsChannel, GetCycleCount(), Output - LastOutput)
			LastOutput = Output
		end
	end

	const function Clock()
		const Frequency = VolumeFrequency
		if not HaltWaveform and not DisableEnvelopes then
			-- Volume envelope
			if not VolumeEnvelopeOff and VolumeMasterSpeed > 0 then
				VolumeTimer = (VolumeTimer - 1) % 0x100000000
				if VolumeTimer == 0 then
					ResetVolumeTimer()
					if VolumeIncrease and VolumeGain < 32 then
						VolumeGain += 1
					elseif not VolumeIncrease and VolumeGain > 0 then
						VolumeGain -= 1
					end
				end
			end

			-- Modulator envelope
			if not ModEnvelopeOff and ModMasterSpeed > 0 then
				ModTimer = (ModTimer - 1) % 0x100000000
				if ModTimer == 0 then
					ResetModTimer()
					if ModIncrease and ModGain < 32 then
						ModGain += 1
					elseif not ModIncrease and ModGain > 0 then
						ModGain -= 1
					end
					UpdateModOutput(Frequency)
				end
			end
		end

		-- Modulator unit
		if not ModulationDisabled and ModFrequency > 0 then
			ModOverflowCounter += ModFrequency
			if ModOverflowCounter >= 0x10000 then
				ModOverflowCounter -= 0x10000
				const Offset = ModLut[ModTable[ModTablePosition]]
				UpdateCounter(if Offset == ModReset then 0 else ModCounter + Offset)
				ModTablePosition = (ModTablePosition + 1) % 64
				UpdateModOutput(Frequency)
			end
		end

		UpdateOutput()

		const Pitch = Frequency + ModOutput
		if not HaltWaveform and Pitch > 0 then
			-- uint16 accumulator: overflow when the sum wraps
			WaveOverflowCounter += Pitch
			if WaveOverflowCounter >= 0x10000 then
				WaveOverflowCounter %= 0x10000
				if WaveOverflowCounter < Pitch then
					WavePosition = (WavePosition + 1) % 64
				end
			end
		end
	end

	-- BaseFdsChannel::WriteReg for the volume channel
	const function WriteVolume(Address: number, Value: number)
		const Register = Address % 4
		if Register == 0 then
			VolumeSpeed = Value % 0x40
			VolumeIncrease = bit32.btest(Value, 0x40)
			VolumeEnvelopeOff = Value >= 0x80
			ResetVolumeTimer()
			if VolumeEnvelopeOff then
				VolumeGain = VolumeSpeed
			end
		elseif Register == 2 then
			VolumeFrequency = VolumeFrequency - VolumeFrequency % 0x100 + Value
		elseif Register == 3 then
			VolumeFrequency = VolumeFrequency % 0x100 + Value % 0x10 * 0x100
		end
	end

	-- BaseFdsChannel::WriteReg for the modulator
	const function WriteMod(Address: number, Value: number)
		const Register = Address % 4
		if Register == 0 then
			ModSpeed = Value % 0x40
			ModIncrease = bit32.btest(Value, 0x40)
			ModEnvelopeOff = Value >= 0x80
			ResetModTimer()
			if ModEnvelopeOff then
				ModGain = ModSpeed
			end
		elseif Register == 2 then
			ModFrequency = ModFrequency - ModFrequency % 0x100 + Value
		elseif Register == 3 then
			ModFrequency = ModFrequency % 0x100 + Value % 0x10 * 0x100
		end
	end

	const function ReadRegister(Address: number): number
		local Value = Cart.GetOpenBus()
		if Address <= 0x407F then
			Value = bit32.band(Value, 0xC0) + (if WaveWriteEnabled then WaveTable[Address % 64] else WaveTable[WavePosition])
		elseif Address == 0x4090 then
			Value = bit32.band(Value, 0xC0) + VolumeGain % 0x40
		elseif Address == 0x4091 then
			-- Wave accumulator (bits 12-19)
			Value = (WavePosition * 0x40000 + WaveOverflowCounter) // 0x1000 % 0x100
		elseif Address == 0x4092 then
			Value = bit32.band(Value, 0xC0) + ModGain % 0x40
		elseif Address == 0x4093 then
			-- Mod accumulator (bits 5-11)
			Value = bit32.band(Value, 0x80) + (ModTablePosition * 0x1000 + ModOverflowCounter) // 0x20 % 0x80
		elseif Address == 0x4094 then
			-- Mod counter * gain intermediate result (bits 4-11)
			Value = ModCounter * ModGain // 16 % 0x100
		elseif Address == 0x4095 then
			const Offset = ModLut[ModTable[ModTablePosition]]
			Value = bit32.band(Value, 0xC0) + (if Offset == ModReset then 0x0C else Offset % 0x10)
		elseif Address == 0x4096 then
			Value = bit32.band(Value, 0xC0) + WaveTable[WavePosition] % 0x40
		elseif Address == 0x4097 then
			Value = bit32.band(Value, 0x80) + ModCounter % 0x80
		end
		return Value
	end

	const function WriteRegister(Address: number, Value: number)
		if Address <= 0x407F then
			if WaveWriteEnabled then
				WaveTable[Address % 64] = Value % 0x40
			end
		elseif Address == 0x4080 or Address == 0x4082 then
			WriteVolume(Address, Value)
			-- The frequency may have changed
			UpdateModOutput(VolumeFrequency)
		elseif Address == 0x4083 then
			DisableEnvelopes = bit32.btest(Value, 0x40)
			HaltWaveform = Value >= 0x80
			if HaltWaveform then
				WavePosition = 0
			end
			if DisableEnvelopes then
				ResetVolumeTimer()
				ResetModTimer()
			end
			WriteVolume(Address, Value)
			UpdateModOutput(VolumeFrequency)
		elseif Address == 0x4084 then
			WriteMod(Address, Value)
			UpdateModOutput(VolumeFrequency)
		elseif Address == 0x4085 then
			UpdateCounter(Value % 0x80)
			UpdateModOutput(VolumeFrequency)
		elseif Address == 0x4086 then
			WriteMod(Address, Value)
		elseif Address == 0x4087 then
			WriteMod(Address, Value)
			ModulationDisabled = Value >= 0x80
			if ModulationDisabled then
				ModOverflowCounter = 0
			end
		elseif Address == 0x4088 then
			-- No effect unless the mod unit is disabled
			if ModulationDisabled then
				ModTable[ModTablePosition] = Value % 8
				ModTable[(ModTablePosition + 1) % 64] = Value % 8
				ModTablePosition = (ModTablePosition + 2) % 64
			end
		elseif Address == 0x4089 then
			MasterVolume = Value % 4
			WaveWriteEnabled = Value >= 0x80
		elseif Address == 0x408A then
			VolumeMasterSpeed = Value
			ModMasterSpeed = Value
		end
	end

	const function WriteBool(Write: (Value: number) -> (), Value: boolean)
		Write(if Value then 1 else 0)
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 63 do
			Write(WaveTable[Index])
		end
		Write(VolumeSpeed)
		Write(VolumeGain)
		WriteBool(Write, VolumeEnvelopeOff)
		WriteBool(Write, VolumeIncrease)
		Write(VolumeFrequency)
		Write(VolumeTimer)
		Write(VolumeMasterSpeed)
		Write(ModSpeed)
		Write(ModGain)
		WriteBool(Write, ModEnvelopeOff)
		WriteBool(Write, ModIncrease)
		Write(ModFrequency)
		Write(ModTimer)
		Write(ModMasterSpeed)
		for Index = 0, 63 do
			Write(ModTable[Index])
		end
		Write(ModCounter)
		WriteBool(Write, ModulationDisabled)
		Write(ModTablePosition)
		Write(ModOverflowCounter)
		Write(ModOutput)
		WriteBool(Write, WaveWriteEnabled)
		WriteBool(Write, DisableEnvelopes)
		WriteBool(Write, HaltWaveform)
		Write(MasterVolume)
		Write(WaveOverflowCounter)
		Write(WavePitch)
		Write(WavePosition)
		Write(LastOutput)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 63 do
			WaveTable[Index] = Read()
		end
		VolumeSpeed = Read()
		VolumeGain = Read()
		VolumeEnvelopeOff = Read() ~= 0
		VolumeIncrease = Read() ~= 0
		VolumeFrequency = Read()
		VolumeTimer = Read()
		VolumeMasterSpeed = Read()
		ModSpeed = Read()
		ModGain = Read()
		ModEnvelopeOff = Read() ~= 0
		ModIncrease = Read() ~= 0
		ModFrequency = Read()
		ModTimer = Read()
		ModMasterSpeed = Read()
		for Index = 0, 63 do
			ModTable[Index] = Read()
		end
		ModCounter = Read()
		ModulationDisabled = Read() ~= 0
		ModTablePosition = Read()
		ModOverflowCounter = Read()
		ModOutput = Read()
		WaveWriteEnabled = Read() ~= 0
		DisableEnvelopes = Read() ~= 0
		HaltWaveform = Read() ~= 0
		MasterVolume = Read()
		WaveOverflowCounter = Read()
		WavePitch = Read()
		WavePosition = Read()
		LastOutput = Read()
	end

	return {
		Clock = Clock,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewFdsAudio
