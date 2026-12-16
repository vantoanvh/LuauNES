--!optimize 2
--!native

--[[
	The EPSM expansion (YMF288 on the Famicom expansion port) as a console component, a port of MesenCE's Epsm
	and OpnInterface: the OPN clock of 8 MHz derived from the CPU cycle count, a sample every 144 OPN clocks,
	the two OPN timers that raise the IRQ, and the register accesses at $401C-$401F and through $4016.

	Owned State
		ClockCounter: OPN clocks run so far. MesenCE runs the OPN up to floor(CPU cycle * 8 MHz / CPU clock rate)
		at the start of every CPU cycle; here it runs lazily: before every register access (at the access'
		cycle), when a timer expires (Clock returns the first CPU cycle whose target reaches the expiry, so the
		IRQ line changes in the same CPU cycle as MesenCE) and when the samples are taken. In between nothing is
		observable, because the EPSM maps no reads.
		Timers: OPN clocks left of each timer (0: stopped).
		Samples: the stereo int16 samples generated since the last TakeSamples.
]]

const NewYmf288 = require("@self/Ymf288")

-- IRQSource::Epsm
const IrqSource = 16
const OpnClockRate = 8000000
const ClocksPerSample = 144
const AdpcmRomSize = 0x2000

export type Environment = {
	CpuClockRate: number,
	-- The 8 KB ADPCM-A sample ROM (ymf288_adpcm_rom.bin); MesenCE plays zeros without it
	AdpcmRom: buffer?,
	GetCycleCount: () -> number,
	SetIrqSource: (Source: number) -> (),
	ClearIrqSource: (Source: number) -> (),
	-- Asks the CPU to call Clock on its next cycle (the schedule changed)
	RequestClock: () -> (),
}

export type Epsm = {
	-- Runs what is due at CPU cycle CpuCycle; returns the next CPU cycle that needs a call
	Clock: (CpuCycle: number) -> number,
	-- $401C-$401F writes
	WriteRegister: (Address: number, Value: number) -> (),
	-- The $4016 write protocol, with the open bus value and the written value at the time its OUT pins update
	WriteControl: (DataBus: number, OutPins: number) -> (),
	-- The interleaved left/right int16 samples generated since the last call, and their count
	TakeSamples: () -> (buffer, number),
	-- MesenCE's console reset, after the CPU's: catches up to the cycle the console reset at, then the OPN
	-- clock count restarts with the CPU's
	Reset: (CycleBeforeReset: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function WrapInt16(Value: number): number
	return (Value + 32768) % 65536 - 32768
end

const function NewEpsm(Env: Environment): Epsm
	const AdpcmRom = Env.AdpcmRom or buffer.create(AdpcmRomSize)
	if buffer.len(AdpcmRom) ~= AdpcmRomSize then
		error("the EPSM ADPCM ROM must be 8 KB")
	end
	const GetCycleCount = Env.GetCycleCount
	const RequestClock = Env.RequestClock
	const SetIrqSource = Env.SetIrqSource
	const ClearIrqSource = Env.ClearIrqSource

	-- GetTargetClock: the OPN clocks that fit in the CPU cycles so far, as the double product truncated
	const ClockRatio = OpnClockRate / Env.CpuClockRate

	const function GetTargetClock(CpuCycle: number): number
		return CpuCycle * ClockRatio // 1
	end

	local ClockCounter = 0
	local SampleClockCounter = 0
	local PreviousOutPins = 0
	local Data = 0
	local Address = 0
	local NextCycle = math.huge
	const Timers = { [0] = 0, 0 }

	local Samples = buffer.create(4 * 4096)
	local SampleCount = 0

	const function SetTimer(Timer: number, Duration: number)
		Timers[Timer] = Duration
	end

	const function UpdateIrq(Asserted: boolean)
		if Asserted then
			SetIrqSource(IrqSource)
		else
			ClearIrqSource(IrqSource)
		end
	end

	const Opn = NewYmf288({ AdpcmRom = AdpcmRom, SetTimer = SetTimer, UpdateIrq = UpdateIrq })
	const TimerExpired = Opn.TimerExpired

	-- OpnInterface::GenerateSamples
	const function AddSample()
		const Left, Right, Ssg = Opn.Generate()
		-- The SSG joins both channels at a quarter; the vector keeps the low 16 bits
		const Mixed = Ssg // 4
		if (SampleCount + 1) * 4 > buffer.len(Samples) then
			const Grown = buffer.create(buffer.len(Samples) * 2)
			buffer.copy(Grown, 0, Samples, 0, SampleCount * 4)
			Samples = Grown
		end
		buffer.writei16(Samples, SampleCount * 4, WrapInt16(Left + Mixed))
		buffer.writei16(Samples, SampleCount * 4 + 2, WrapInt16(Right + Mixed))
		SampleCount += 1
	end

	-- Runs the OPN clocks up to Target in steps that end at the next sample or timer expiry, which is
	-- what MesenCE's one-clock-at-a-time loop does (timers first, then the sample)
	const function RunTo(Target: number)
		while ClockCounter < Target do
			local Step = math.min(Target - ClockCounter, ClocksPerSample - SampleClockCounter)
			const TimerA = Timers[0]
			const TimerB = Timers[1]
			if TimerA ~= 0 and TimerA < Step then
				Step = TimerA
			end
			if TimerB ~= 0 and TimerB < Step then
				Step = TimerB
			end

			ClockCounter += Step
			SampleClockCounter += Step

			if TimerA ~= 0 then
				Timers[0] = TimerA - Step
				if TimerA == Step then
					TimerExpired(0)
				end
			end
			if TimerB ~= 0 then
				Timers[1] = TimerB - Step
				if TimerB == Step then
					TimerExpired(1)
				end
			end

			if SampleClockCounter == ClocksPerSample then
				SampleClockCounter = 0
				AddSample()
			end
		end
	end

	-- The first CPU cycle whose target reaches the earliest timer expiry
	const function FindNextCycle(): number
		const Remaining = math.min(if Timers[0] ~= 0 then Timers[0] else math.huge, if Timers[1] ~= 0 then Timers[1] else math.huge)
		if Remaining == math.huge then
			return math.huge
		end

		const Expiry = ClockCounter + Remaining
		local Cycle = math.ceil(Expiry / ClockRatio)
		while GetTargetClock(Cycle) < Expiry do
			Cycle += 1
		end
		while Cycle > 0 and GetTargetClock(Cycle - 1) >= Expiry do
			Cycle -= 1
		end
		return Cycle
	end

	const function Clock(CpuCycle: number): number
		if CpuCycle >= NextCycle then
			RunTo(GetTargetClock(CpuCycle))
			NextCycle = FindNextCycle()
		end
		return NextCycle
	end

	-- A register access happens after the clock of its CPU cycle
	const function WriteOpn(Port: number, Value: number)
		RunTo(GetTargetClock(GetCycleCount()))
		Opn.Write(Port, Value)

		const Previous = NextCycle
		NextCycle = FindNextCycle()
		if NextCycle ~= Previous then
			RequestClock()
		end
	end

	const function WriteRegister(RegisterAddress: number, Value: number)
		WriteOpn(RegisterAddress % 4, Value)
	end

	-- Epsm::Write: the data bus supplies the high nibble at the rising edge of OUT1 (with the port), the low
	-- nibble at the falling edge, which writes
	const function WriteControl(DataBus: number, OutPins: number)
		const IsHigh = bit32.btest(OutPins, 0x02)
		const WasHigh = bit32.btest(PreviousOutPins, 0x02)

		if IsHigh and not WasHigh then
			Data = DataBus - DataBus % 16 + Data % 16
			Address = DataBus // 4 % 2 * 2 + DataBus // 8 % 2
		elseif not IsHigh and WasHigh then
			Data = Data - Data % 16 + DataBus // 16 % 16
			WriteOpn(Address, Data)
		end

		PreviousOutPins = OutPins
	end

	const function TakeSamples(): (buffer, number)
		RunTo(GetTargetClock(GetCycleCount()))
		const Count = SampleCount
		SampleCount = 0
		return Samples, Count
	end

	-- Called after the CPU's reset; MesenCE's EPSM had run every cycle before it
	const function Reset(CycleBeforeReset: number)
		RunTo(GetTargetClock(CycleBeforeReset))
		ClockCounter = 0
		NextCycle = FindNextCycle()
		RequestClock()
	end

	-- MesenCE's field order: the clocks, the $4016 protocol latches, the sample divider, the OPN interface's
	-- timers, then the chip. The busy counter is not kept (it cannot be read) and the clock rate is the
	-- console's.
	const function Serialize(Write: (Value: number) -> ())
		RunTo(GetTargetClock(GetCycleCount()))
		Write(ClockCounter)
		Write(PreviousOutPins)
		Write(Address)
		Write(Data)
		Write(SampleClockCounter)
		Write(Timers[0])
		Write(Timers[1])
		Opn.Serialize(Write)
	end

	const function Deserialize(Read: () -> number)
		ClockCounter = Read()
		PreviousOutPins = Read()
		Address = Read()
		Data = Read()
		SampleClockCounter = Read()
		Timers[0] = Read()
		Timers[1] = Read()
		Opn.Deserialize(Read)

		NextCycle = FindNextCycle()
		RequestClock()
	end

	return {
		Clock = Clock,
		WriteRegister = WriteRegister,
		WriteControl = WriteControl,
		TakeSamples = TakeSamples,
		Reset = Reset,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewEpsm
