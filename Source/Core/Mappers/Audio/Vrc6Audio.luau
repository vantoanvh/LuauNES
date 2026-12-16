--!optimize 2
--!native

--[[
	VRC6 expansion audio, a port of MesenCE's Vrc6Audio, Vrc6Pulse and Vrc6Saw: two pulse channels with a
	16-step duty sequencer and a 14-step sawtooth accumulator, clocked every CPU cycle, the summed level
	reported (times the output scale: 15 for the VRC6) as changes at the cycle that made them. Rainbow
	(mapper 682) uses the same channels with its own registers and output scale.

	Owned State
		ClockedCycle: the last CPU cycle MesenCE's per-cycle Clock has been applied for. Clocking is lazy:
		CatchUp runs the cycles before a register write or an audio block end, advancing whole stretches in
		which no channel steps at once (only their timers count down) and running the other cycles exactly.
		Channel state lives in flat arrays indexed by channel (1, 2: pulses, 3: saw).
]]

const Cartridge = require("@Core/Cartridge")

const Vrc6Channel = 7
const SawChannel = 3
-- PcmMixer's weight of this channel, in int16 samples scaled to 1
const VoiceScale = 5 * 4 / 32768

export type Vrc6Audio = {
	CatchUp: (CpuCycle: number) -> (),
	ShiftCycles: (Delta: number) -> (),
	WriteRegister: (Address: number, Value: number) -> (),
	-- Register 0-2 of channel 1-2 (pulses) or 3 (saw)
	WriteChannel: (Channel: number, Register: number, Value: number) -> (),
	-- Factor applied to level changes from the next cycle on
	SetOutputScale: (Scale: number) -> (),
	-- The summed channel level after the current cycle's clock
	GetLastOutput: () -> number,
	ReportVoices: (Report: Cartridge.ReportVoice) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
	-- The three channels (without the last output and halt flag)
	SerializeChannels: (Write: (Value: number) -> ()) -> (),
	DeserializeChannels: (Read: () -> number) -> (),
	SetLastOutput: (Output: number) -> (),
}

const function NewVrc6Audio(Cart: Cartridge.Cart): Vrc6Audio
	const AddExpansionAudioDelta = Cart.AddExpansionAudioDelta

	-- Per channel: pulse volume/duty/ignore-duty, saw accumulator rate and accumulator
	const Volume = { 0, 0, 0 }
	const DutyCycle = { 0, 0, 0 }
	const IgnoreDuty = { false, false, false }
	const Frequency = { 1, 1, 1 }
	const Enabled = { false, false, false }
	const Timer = { 1, 1, 1 }
	const Step = { 0, 0, 0 }
	local AccumulatorRate = 0
	local Accumulator = 0
	-- The frequency divisor of the shared 0/4/8-bit frequency shift
	local FrequencyDivisor = 1
	local FrequencyShift = 0

	local HaltAudio = false
	local LastOutput = 0
	local OutputScale = 15
	-- The CPU is reset (cycle count -1) after the mapper is created and clocks from cycle 0
	local ClockedCycle = -1
	-- A register write changed the output: the next cycle must run exactly
	local ExactCyclePending = false

	const function GetOutput(): number
		local Output = 0
		for Channel = 1, 2 do
			if Enabled[Channel] and (IgnoreDuty[Channel] or Step[Channel] <= DutyCycle[Channel]) then
				Output += Volume[Channel]
			end
		end
		if Enabled[SawChannel] then
			Output += Accumulator // 8
		end
		return Output
	end

	-- MesenCE's Vrc6Audio::Clock for CPU cycle Cycle
	const function ClockCycle(Cycle: number)
		if not HaltAudio then
			for Channel = 1, 3 do
				if Enabled[Channel] then
					const Remaining = Timer[Channel] - 1
					if Remaining == 0 then
						Timer[Channel] = Frequency[Channel] // FrequencyDivisor + 1
						if Channel == SawChannel then
							const SawStep = (Step[Channel] + 1) % 14
							Step[Channel] = SawStep
							if SawStep == 0 then
								Accumulator = 0
							elseif SawStep % 2 == 0 then
								Accumulator = (Accumulator + AccumulatorRate) % 0x100
							end
						else
							Step[Channel] = (Step[Channel] + 1) % 0x10
						end
					else
						Timer[Channel] = Remaining
					end
				end
			end
		end

		const Output = GetOutput()
		if Output ~= LastOutput then
			AddExpansionAudioDelta(Vrc6Channel, Cycle, (Output - LastOutput) * OutputScale)
			LastOutput = Output
		end
	end

	const function CatchUp(CpuCycle: number)
		while ClockedCycle < CpuCycle do
			if not ExactCyclePending then
				-- Cycles before the next channel step only count the timers down
				local Quiet = CpuCycle - ClockedCycle
				if not HaltAudio then
					for Channel = 1, 3 do
						if Enabled[Channel] and Timer[Channel] - 1 < Quiet then
							Quiet = Timer[Channel] - 1
						end
					end
				end
				if Quiet > 0 then
					if not HaltAudio then
						for Channel = 1, 3 do
							if Enabled[Channel] then
								Timer[Channel] -= Quiet
							end
						end
					end
					ClockedCycle += Quiet
					continue
				end
			end
			ExactCyclePending = false
			ClockedCycle += 1
			ClockCycle(ClockedCycle)
		end
	end

	-- CPU accesses happen after the mapper clock of their cycle
	const function WriteChannel(Channel: number, Register: number, Value: number)
		CatchUp(Cart.GetCycleCount())
		ExactCyclePending = true

		if Register == 0 then
			if Channel == SawChannel then
				AccumulatorRate = Value % 0x40
			else
				Volume[Channel] = Value % 0x10
				DutyCycle[Channel] = Value // 0x10 % 0x8
				IgnoreDuty[Channel] = Value >= 0x80
			end
		elseif Register == 1 then
			Frequency[Channel] = Frequency[Channel] - Frequency[Channel] % 0x100 + Value
		elseif Register == 2 then
			Frequency[Channel] = Frequency[Channel] % 0x100 + Value % 0x10 * 0x100
			Enabled[Channel] = Value >= 0x80
			if Value < 0x80 then
				Step[Channel] = 0
				if Channel == SawChannel then
					Accumulator = 0
				end
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF003)
		if Register == 0x9003 then
			CatchUp(Cart.GetCycleCount())
			ExactCyclePending = true
			HaltAudio = Value % 2 == 1
			FrequencyShift = if bit32.btest(Value, 0x04) then 8 elseif bit32.btest(Value, 0x02) then 4 else 0
			FrequencyDivisor = 2 ^ FrequencyShift
		elseif Register >= 0x9000 and Register <= 0x9002 then
			WriteChannel(1, Address % 4, Value)
		elseif Register >= 0xA000 and Register <= 0xA002 then
			WriteChannel(2, Address % 4, Value)
		elseif Register >= 0xB000 and Register <= 0xB002 then
			WriteChannel(SawChannel, Address % 4, Value)
		end
	end

	const function SetOutputScale(Scale: number)
		CatchUp(Cart.GetCycleCount())
		OutputScale = Scale
	end

	const function GetLastOutput(): number
		CatchUp(Cart.GetCycleCount())
		return LastOutput
	end

	const function SetLastOutput(Output: number)
		LastOutput = Output
	end

	const function ReportVoices(Report: Cartridge.ReportVoice)
		const Scale = if HaltAudio then 0 else OutputScale * VoiceScale

		for Channel = 1, 2 do
			-- Without duty the output is constant, which is silence
			const Height = if Enabled[Channel] and not IgnoreDuty[Channel] then Volume[Channel] else 0
			const StepRate = Cart.CpuClockRate / (Frequency[Channel] // FrequencyDivisor + 1)
			-- 1-8 sixteenths
			Report("Pulse", StepRate / 16, DutyCycle[Channel] + 1, Height * Scale, 0)
		end

		-- Six additions in the 14 steps of a cycle
		const SawHeight = if Enabled[SawChannel] then math.min(AccumulatorRate * 6, 0xFF) // 8 else 0
		const SawStepRate = Cart.CpuClockRate / (Frequency[SawChannel] // FrequencyDivisor + 1)
		Report("Saw", SawStepRate / 14, 0, SawHeight * Scale, 0)
	end

	const function SerializeChannels(Write: (Value: number) -> ())
		CatchUp(Cart.GetCycleCount())
		for Channel = 1, 2 do
			Write(Volume[Channel])
			Write(DutyCycle[Channel])
			Write(if IgnoreDuty[Channel] then 1 else 0)
			Write(Frequency[Channel])
			Write(if Enabled[Channel] then 1 else 0)
			Write(Timer[Channel])
			Write(Step[Channel])
			Write(FrequencyShift)
		end
		Write(AccumulatorRate)
		Write(Accumulator)
		Write(Frequency[SawChannel])
		Write(if Enabled[SawChannel] then 1 else 0)
		Write(Timer[SawChannel])
		Write(Step[SawChannel])
		Write(FrequencyShift)
		Write(if ExactCyclePending then 1 else 0)
	end

	const function DeserializeChannels(Read: () -> number)
		for Channel = 1, 2 do
			Volume[Channel] = Read()
			DutyCycle[Channel] = Read()
			IgnoreDuty[Channel] = Read() ~= 0
			Frequency[Channel] = Read()
			Enabled[Channel] = Read() ~= 0
			Timer[Channel] = Read()
			Step[Channel] = Read()
			FrequencyShift = Read()
		end
		AccumulatorRate = Read()
		Accumulator = Read()
		Frequency[SawChannel] = Read()
		Enabled[SawChannel] = Read() ~= 0
		Timer[SawChannel] = Read()
		Step[SawChannel] = Read()
		FrequencyShift = Read()
		FrequencyDivisor = 2 ^ FrequencyShift
		ExactCyclePending = Read() ~= 0
		ClockedCycle = Cart.GetCycleCount()
	end

	const function Serialize(Write: (Value: number) -> ())
		SerializeChannels(Write)
		Write(LastOutput)
		Write(if HaltAudio then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		DeserializeChannels(Read)
		LastOutput = Read()
		HaltAudio = Read() ~= 0
	end

	const function ShiftCycles(Delta: number)
		ClockedCycle += Delta
	end

	return {
		CatchUp = CatchUp,
		ShiftCycles = ShiftCycles,
		WriteRegister = WriteRegister,
		WriteChannel = WriteChannel,
		SetOutputScale = SetOutputScale,
		GetLastOutput = GetLastOutput,
		ReportVoices = ReportVoices,
		Serialize = Serialize,
		Deserialize = Deserialize,
		SerializeChannels = SerializeChannels,
		DeserializeChannels = DeserializeChannels,
		SetLastOutput = SetLastOutput,
	}
end

return NewVrc6Audio
