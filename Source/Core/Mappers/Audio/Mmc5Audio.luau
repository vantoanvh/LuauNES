--!optimize 2
--!native

--[[
	MMC5 expansion audio, a port of MesenCE's Mmc5Audio: two pulse channels without sweep, clocked every
	CPU cycle with a ~240 Hz envelope/length clock, and the 8-bit PCM channel (write or read mode). The
	output is inverted relative to the APU and reported as level changes at the cycle that made them.

	Owned State
		ClockedCycle: the last CPU cycle MesenCE's per-cycle Clock has been applied for. Clocking is lazy:
		CatchUp runs the cycles before a register access, a PCM change or an audio block end, advancing
		whole stretches without a sequencer step or envelope tick at once (nothing observable happens in
		them) and running the other cycles exactly.
]]

const Cartridge = require("@Core/Cartridge")
const NewSquare = require("@Core/Apu/Square")

const Mmc5Channel = 6
-- 3 times the pulse's volume, at PcmMixer's weight of this channel, in int16 samples scaled to 1
const VoiceScale = 3 * 14 * 4 / 32768
const DutyWidths = { [0] = 2, 4, 8, 4 }

export type Mmc5Audio = {
	CatchUp: (CpuCycle: number) -> (),
	ShiftCycles: (Delta: number) -> (),
	ReadRegister: (Address: number) -> number,
	WriteRegister: (Address: number, Value: number) -> (),
	IsPcmReadMode: () -> boolean,
	HandlePcmRead: (Address: number, Value: number) -> (),
	ReportVoices: (Report: Cartridge.ReportVoice) -> (),
	-- After CatchUp to the current cycle
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

-- The pulses never report levels themselves (their output goes through the cycle clock)
const function IgnoreDelta(_Channel: number, _Time: number, _Delta: number)
	return
end

-- MesenCE's MMC5 length counters flag the main APU to run, which changes nothing observable
const function IgnoreNeedToRun()
	return
end

const function NewMmc5Audio(Cart: Cartridge.Cart): Mmc5Audio
	const Square1 = NewSquare(Mmc5Channel, false, true, IgnoreDelta, IgnoreNeedToRun)
	const Square2 = NewSquare(Mmc5Channel, false, true, IgnoreDelta, IgnoreNeedToRun)
	Square1.Reset(false)
	Square2.Reset(false)

	const AddExpansionAudioDelta = Cart.AddExpansionAudioDelta
	const EnvelopePeriod = Cart.CpuClockRate // 240

	-- The CPU is reset (cycle count -1) after the mapper is created and clocks from cycle 0
	local ClockedCycle = -1
	-- The next cycle must run exactly: a register write may have queued a length reload or halt change
	-- (applied at a cycle's end) or the PCM level changed (reported at the next cycle)
	local ExactCyclePending = false

	local AudioCounter = 0
	local LastOutput = 0
	local PcmReadMode = false
	local PcmOutput = 0

	-- MesenCE's Mmc5Audio::Clock for CPU cycle Cycle
	const function ClockCycle(Cycle: number)
		AudioCounter -= 1
		const Output1 = Square1.RunMmc5()
		const Output2 = Square2.RunMmc5()
		if AudioCounter <= 0 then
			-- ~240 Hz envelope and length counter clock
			AudioCounter = EnvelopePeriod
			Square1.TickLengthCounter()
			Square1.TickEnvelope()
			Square2.TickLengthCounter()
			Square2.TickEnvelope()
		end

		-- Same volume as the APU pulses, opposite polarity
		const Output = -(Output1 + Output2 + PcmOutput)
		if Output ~= LastOutput then
			AddExpansionAudioDelta(Mmc5Channel, Cycle, Output - LastOutput)
			LastOutput = Output
		end

		Square1.ReloadLengthCounter()
		Square2.ReloadLengthCounter()
	end

	const function CatchUp(CpuCycle: number)
		while ClockedCycle < CpuCycle do
			if not ExactCyclePending then
				-- Cycles before the next sequencer step of an audible pulse or the next envelope tick change
				-- nothing but the counters
				const Steps1 = if Square1.IsMmc5Silent() then math.huge else Square1.GetMmc5CyclesUntilStep()
				const Steps2 = if Square2.IsMmc5Silent() then math.huge else Square2.GetMmc5CyclesUntilStep()
				const Quiet = math.min(Steps1, Steps2, math.max(AudioCounter, 1), CpuCycle - ClockedCycle + 1) - 1
				if Quiet > 0 then
					Square1.SkipMmc5Cycles(Quiet)
					Square2.SkipMmc5Cycles(Quiet)
					AudioCounter -= Quiet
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
	const function CatchUpNow()
		CatchUp(Cart.GetCycleCount())
	end

	const function ReadRegister(Address: number): number
		if Address == 0x5010 then
			-- PCM IRQs are not emulated by MesenCE
			return 0
		elseif Address == 0x5015 then
			CatchUpNow()
			return bit32.bor(if Square1.GetStatus() then 0x01 else 0, if Square2.GetStatus() then 0x02 else 0)
		end
		return Cart.GetOpenBus()
	end

	const function WriteRegister(Address: number, Value: number)
		CatchUpNow()
		if Address <= 0x5003 then
			Square1.WriteRegister(Address, Value)
			ExactCyclePending = true
		elseif Address <= 0x5007 then
			Square2.WriteRegister(Address, Value)
			ExactCyclePending = true
		elseif Address == 0x5010 then
			-- Bit 7 (PCM IRQ enable) has no effect in MesenCE
			PcmReadMode = bit32.btest(Value, 0x01)
		elseif Address == 0x5011 then
			-- Writing 0 has no effect
			if not PcmReadMode and Value ~= 0 then
				PcmOutput = Value
				ExactCyclePending = true
			end
		elseif Address == 0x5015 then
			Square1.SetEnabled(bit32.btest(Value, 0x01))
			Square2.SetEnabled(bit32.btest(Value, 0x02))
		end
	end

	const function IsPcmReadMode(): boolean
		return PcmReadMode
	end

	-- In read mode, nonzero bytes the CPU reads from $8000-$BFFF become the PCM output
	const function HandlePcmRead(Address: number, Value: number)
		if bit32.band(Address, 0xC000) == 0x8000 and Value ~= 0 then
			CatchUpNow()
			PcmOutput = Value
			ExactCyclePending = true
		end
	end

	const function ReportVoice(Report: Cartridge.ReportVoice, Pulse: NewSquare.Square)
		Report("Pulse", Cart.CpuClockRate / (16 * (Pulse.GetPeriod() + 1)), DutyWidths[Pulse.GetDuty()], Pulse.GetVolume() * VoiceScale, Pulse.GetRestarts())
	end

	const function ReportVoices(Report: Cartridge.ReportVoice)
		ReportVoice(Report, Square1)
		ReportVoice(Report, Square2)
	end

	const function ShiftCycles(Delta: number)
		ClockedCycle += Delta
	end

	const function Serialize(Write: (Value: number) -> ())
		Square1.Serialize(Write)
		Square2.Serialize(Write)
		Write(ClockedCycle)
		Write(if ExactCyclePending then 1 else 0)
		Write(AudioCounter)
		Write(LastOutput)
		Write(if PcmReadMode then 1 else 0)
		Write(PcmOutput)
	end

	const function Deserialize(Read: () -> number)
		Square1.Deserialize(Read)
		Square2.Deserialize(Read)
		ClockedCycle = Read()
		ExactCyclePending = Read() ~= 0
		AudioCounter = Read()
		LastOutput = Read()
		PcmReadMode = Read() ~= 0
		PcmOutput = Read()
	end

	return {
		CatchUp = CatchUp,
		ShiftCycles = ShiftCycles,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		IsPcmReadMode = IsPcmReadMode,
		HandlePcmRead = HandlePcmRead,
		ReportVoices = ReportVoices,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewMmc5Audio
