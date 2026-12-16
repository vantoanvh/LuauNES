--!optimize 2
--!native

--[[
	APU frame counter, a port of MesenCE's ApuFrameCounter: quarter/half frame clocks, the 4-step
	IRQ and the delayed effect of $4017 writes. The owner runs the APU up to date before $4017 writes.
]]

const QuarterFrame = 1
const HalfFrame = 2
const FrameCounterIrq = 2

const StepCyclesNtsc = {
	[0] = { [0] = 7457, 14913, 22371, 29828, 29829, 29830 },
	{ [0] = 7457, 14913, 22371, 29829, 37281, 37282 },
}
const StepCyclesPal = {
	[0] = { [0] = 8313, 16627, 24939, 33252, 33253, 33254 },
	{ [0] = 8313, 16627, 24939, 33253, 41565, 41566 },
}
const FrameTypes = { [0] = QuarterFrame, HalfFrame, QuarterFrame, 0, HalfFrame, 0 }

export type Environment = {
	IsNtscApu: boolean,
	FrameCounterTick: (Type: number) -> (),
	SetIrqSource: (Source: number) -> (),
	ClearIrqSource: (Source: number) -> (),
	GetCycleCount: () -> number,
}

export type FrameCounter = {
	Reset: (SoftReset: boolean) -> (),
	Run: (CyclesToRun: number) -> (number, number),
	NeedToRun: (CyclesToRun: number) -> boolean,
	GetCyclesUntilNeedToRun: () -> number,
	WriteRegister: (Value: number) -> (),
	GetIrqFlag: () -> boolean,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewFrameCounter(Env: Environment): FrameCounter
	const StepCycles = if Env.IsNtscApu then StepCyclesNtsc else StepCyclesPal
	const FrameCounterTick = Env.FrameCounterTick

	local PreviousCycle = 0
	local CurrentStep = 0
	local StepMode = 0
	local InhibitIrq = false
	local BlockFrameCounterTick = 0
	local NewValue = 0
	local WriteDelayCounter = 0
	local IrqFlag = false
	local IrqFlagClearClock = 0

	const function Reset(SoftReset: boolean)
		PreviousCycle = 0
		IrqFlag = false
		IrqFlagClearClock = 0
		-- The step mode is kept on soft reset
		if not SoftReset then
			StepMode = 0
		end
		CurrentStep = 0
		-- Reset acts as a $4017 write (of $00, or the current mode) 9-12 clocks before the first instruction
		NewValue = if StepMode ~= 0 then 0x80 else 0x00
		WriteDelayCounter = 3
		InhibitIrq = false
		BlockFrameCounterTick = 0
	end

	-- Runs up to CyclesToRun cycles (stopping at the next step); returns (cycles run, cycles left)
	const function Run(CyclesToRun: number): (number, number)
		local CyclesRan: number
		local Remaining = CyclesToRun
		const StepCycle = StepCycles[StepMode][CurrentStep]

		if PreviousCycle + Remaining >= StepCycle then
			if StepMode == 0 and CurrentStep >= 3 then
				-- The IRQ flag is set on the last 3 cycles of 4-step mode
				IrqFlag = true
				IrqFlagClearClock = 0
				if not InhibitIrq then
					Env.SetIrqSource(FrameCounterIrq)
				elseif CurrentStep == 5 then
					IrqFlag = false
					IrqFlagClearClock = 0
				end
			end

			const Type = FrameTypes[CurrentStep]
			if Type ~= 0 and BlockFrameCounterTick == 0 then
				FrameCounterTick(Type)
				-- $4017 writes cannot clock the frame counter on the next cycle
				BlockFrameCounterTick = 2
			end

			CyclesRan = if StepCycle < PreviousCycle then 0 else StepCycle - PreviousCycle
			Remaining -= CyclesRan

			CurrentStep += 1
			if CurrentStep == 6 then
				CurrentStep = 0
				PreviousCycle = 0
			else
				PreviousCycle += CyclesRan
			end
		else
			CyclesRan = Remaining
			Remaining = 0
			PreviousCycle += CyclesRan
		end

		if NewValue >= 0 then
			WriteDelayCounter -= 1
			if WriteDelayCounter == 0 then
				-- Apply the $4017 value after the delay
				StepMode = if bit32.btest(NewValue, 0x80) then 1 else 0
				WriteDelayCounter = -1
				CurrentStep = 0
				PreviousCycle = 0
				NewValue = -1
				if StepMode ~= 0 and BlockFrameCounterTick == 0 then
					-- Writing $4017 with bit 7 set clocks the quarter and half frame units immediately
					FrameCounterTick(HalfFrame)
					BlockFrameCounterTick = 2
				end
			end
		end

		if BlockFrameCounterTick > 0 then
			BlockFrameCounterTick -= 1
		end

		return CyclesRan, Remaining
	end

	const function NeedToRun(CyclesToRun: number): boolean
		-- A pending write, a blocked tick, or the cycle before/at the next step
		return NewValue >= 0 or BlockFrameCounterTick > 0 or PreviousCycle + CyclesToRun >= StepCycles[StepMode][CurrentStep] - 1
	end

	-- The smallest CyclesToRun for which NeedToRun becomes true (with no register access in between)
	const function GetCyclesUntilNeedToRun(): number
		if NewValue >= 0 or BlockFrameCounterTick > 0 then
			return 0
		end
		return StepCycles[StepMode][CurrentStep] - 1 - PreviousCycle
	end

	const function WriteRegister(Value: number)
		NewValue = Value
		-- The write takes effect 3 CPU cycles later during an APU cycle, 4 between APU cycles
		WriteDelayCounter = if bit32.btest(Env.GetCycleCount(), 0x01) then 4 else 3

		InhibitIrq = bit32.btest(Value, 0x40)
		if InhibitIrq then
			Env.ClearIrqSource(FrameCounterIrq)
			IrqFlag = false
			IrqFlagClearClock = 0
		end
	end

	-- Reading the flag schedules its clear at the start of the next APU cycle (AccuracyCoin)
	const function GetIrqFlag(): boolean
		if IrqFlag then
			const Clock = Env.GetCycleCount()
			if IrqFlagClearClock == 0 then
				IrqFlagClearClock = Clock + (if bit32.btest(Clock, 0x01) then 2 else 1)
			elseif Clock >= IrqFlagClearClock then
				IrqFlagClearClock = 0
				IrqFlag = false
			end
		end
		return IrqFlag
	end

	-- Everything is saved (cycle values are absolute CPU cycles, restored with the CPU's cycle count);
	-- the step table follows the region
	const function Serialize(Write: (Value: number) -> ())
		Write(PreviousCycle)
		Write(CurrentStep)
		Write(StepMode)
		Write(if InhibitIrq then 1 else 0)
		Write(BlockFrameCounterTick)
		Write(NewValue)
		Write(WriteDelayCounter)
		Write(if IrqFlag then 1 else 0)
		Write(IrqFlagClearClock)
	end

	const function Deserialize(Read: () -> number)
		PreviousCycle = Read()
		CurrentStep = Read()
		StepMode = Read()
		InhibitIrq = Read() ~= 0
		BlockFrameCounterTick = Read()
		NewValue = Read()
		WriteDelayCounter = Read()
		IrqFlag = Read() ~= 0
		IrqFlagClearClock = Read()
	end

	return {
		Reset = Reset,
		Run = Run,
		NeedToRun = NeedToRun,
		GetCyclesUntilNeedToRun = GetCyclesUntilNeedToRun,
		WriteRegister = WriteRegister,
		GetIrqFlag = GetIrqFlag,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewFrameCounter
