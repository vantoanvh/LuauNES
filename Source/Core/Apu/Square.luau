--!optimize 2
--!native

--[[
	APU pulse channel, a port of MesenCE's SquareChannel (with its ApuTimer). Also used by MMC5's pulses.
	The owner runs the APU up to date before forwarding register writes.
]]

const NewEnvelope = require("./Envelope")

const DutySequences = {
	[0] = { [0] = 0, 0, 0, 0, 0, 0, 0, 1 },
	{ [0] = 0, 0, 0, 0, 0, 0, 1, 1 },
	{ [0] = 0, 0, 0, 0, 1, 1, 1, 1 },
	{ [0] = 1, 1, 1, 1, 1, 1, 0, 0 },
}

export type Square = {
	Run: (TargetCycle: number) -> (),
	Reset: (SoftReset: boolean) -> (),
	WriteRegister: (Address: number, Value: number) -> (),
	TickSweep: () -> (),
	TickEnvelope: () -> (),
	TickLengthCounter: () -> (),
	ReloadLengthCounter: () -> (),
	EndFrame: () -> (),
	SetEnabled: (Enabled: boolean) -> (),
	GetStatus: () -> boolean,
	GetOutput: () -> number,
	GetPeriod: () -> number,
	GetDuty: () -> number,
	GetVolume: () -> number,
	-- Whether the period or the sweep silences the channel (not on the MMC5)
	IsMuted: () -> boolean,
	-- Counts the sequencer restarts ($4003 writes); not part of a save state
	GetRestarts: () -> number,
	RunMmc5: () -> number,
	GetMmc5CyclesUntilStep: () -> number,
	SkipMmc5Cycles: (Cycles: number) -> (),
	IsMmc5Silent: () -> boolean,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

-- Channel: mixer channel; IsChannel1: negative sweeps subtract one more; IsMmc5: register writes do not update the output
const function NewSquare(Channel: number, IsChannel1: boolean, IsMmc5: boolean, AddDelta: (Channel: number, Time: number, Delta: number) -> (), SetNeedToRun: () -> ()): Square
	const Envelope = NewEnvelope(SetNeedToRun)
	const Length = Envelope.Length

	-- ApuTimer
	local PreviousCycle = 0
	local Timer = 0
	local Period = 0
	local LastOutput = 0

	local Duty = 0
	local DutyPosition = 0
	local SweepEnabled = false
	local SweepPeriod = 0
	local SweepNegate = false
	local SweepShift = 0
	local ReloadSweep = false
	local SweepDivider = 0
	local SweepTargetPeriod = 0
	local RealPeriod = 0
	local Restarts = 0

	const function AddOutput(Output: number)
		if Output ~= LastOutput then
			AddDelta(Channel, PreviousCycle, Output - LastOutput)
			LastOutput = Output
		end
	end

	const function UpdateTargetPeriod()
		const ShiftResult = bit32.rshift(RealPeriod, SweepShift)
		if SweepNegate then
			-- A negative sweep on pulse 1 subtracts one more; the target is a uint32
			SweepTargetPeriod = (RealPeriod - ShiftResult - (if IsChannel1 then 1 else 0)) % 0x100000000
		else
			SweepTargetPeriod = RealPeriod + ShiftResult
		end
	end

	const function SetPeriod(NewPeriod: number)
		RealPeriod = NewPeriod
		Period = RealPeriod * 2 + 1
		UpdateTargetPeriod()
	end

	-- A period below 8, or a sweep target above $7FF, silences the channel
	const function UpdateOutput()
		if RealPeriod < 8 or (not SweepNegate and SweepTargetPeriod > 0x7FF) then
			AddOutput(0)
		else
			AddOutput(DutySequences[Duty][DutyPosition] * Envelope.GetVolume())
		end
	end

	const function Run(TargetCycle: number)
		while true do
			const CyclesToRun = TargetCycle - PreviousCycle
			if CyclesToRun <= Timer then
				Timer -= CyclesToRun
				PreviousCycle = TargetCycle
				return
			end
			PreviousCycle += Timer + 1
			Timer = Period
			DutyPosition = (DutyPosition - 1) % 0x8
			UpdateOutput()

			-- Silent for the rest of this run: the remaining ticks only move the sequencer
			if RealPeriod < 8 or (not SweepNegate and SweepTargetPeriod > 0x7FF) or Envelope.GetVolume() == 0 then
				const Ticks = (TargetCycle - PreviousCycle) // (Period + 1)
				PreviousCycle += Ticks * (Period + 1)
				DutyPosition = (DutyPosition - Ticks) % 0x8
			end
		end
	end

	const function Reset(SoftReset: boolean)
		Envelope.Reset(SoftReset)
		Timer = 0
		Period = 0
		PreviousCycle = 0
		LastOutput = 0
		Duty = 0
		DutyPosition = 0
		RealPeriod = 0
		SweepEnabled = false
		SweepPeriod = 0
		SweepNegate = false
		SweepShift = 0
		ReloadSweep = false
		SweepDivider = 0
		SweepTargetPeriod = 0
		UpdateTargetPeriod()
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = Address % 0x4
		if Register == 0 then
			Envelope.Initialize(Value)
			Duty = bit32.rshift(bit32.band(Value, 0xC0), 6)
		elseif Register == 1 then
			-- MMC5 pulses have no sweep unit
			if not IsMmc5 then
				SweepEnabled = bit32.btest(Value, 0x80)
				SweepNegate = bit32.btest(Value, 0x08)
				-- The divider's period is P + 1
				SweepPeriod = bit32.rshift(bit32.band(Value, 0x70), 4) + 1
				SweepShift = Value % 0x8
				UpdateTargetPeriod()
				ReloadSweep = true
			end
		elseif Register == 2 then
			SetPeriod(bit32.bor(bit32.band(RealPeriod, 0x0700), Value))
		else
			Length.Load(bit32.rshift(Value, 3))
			SetPeriod(bit32.bor(RealPeriod % 0x100, bit32.lshift(Value % 0x8, 8)))
			-- The sequencer and the envelope restart
			DutyPosition = 0
			Restarts += 1
			Envelope.Restart()
		end

		if not IsMmc5 then
			UpdateOutput()
		end
	end

	const function TickSweep()
		SweepDivider = (SweepDivider - 1) % 0x100
		if SweepDivider == 0 then
			if SweepShift > 0 and SweepEnabled and RealPeriod >= 8 and SweepTargetPeriod <= 0x7FF then
				SetPeriod(SweepTargetPeriod)
			end
			SweepDivider = SweepPeriod
		end

		if ReloadSweep then
			SweepDivider = SweepPeriod
			ReloadSweep = false
		end
	end

	const function EndFrame()
		PreviousCycle = 0
	end

	const function GetOutput(): number
		return LastOutput
	end

	const function GetPeriod(): number
		return RealPeriod
	end

	const function GetDuty(): number
		return Duty
	end

	const function IsMuted(): boolean
		return RealPeriod < 8 or (not SweepNegate and SweepTargetPeriod > 0x7FF)
	end

	const function GetRestarts(): number
		return Restarts
	end

	-- MMC5 pulse (Mmc5Square::RunChannel): one timer step per CPU cycle; periods below 8 still sound and
	-- the output (3x the APU scale) changes only when the sequencer steps. Returns the output.
	local Mmc5Output = 0

	const function RunMmc5(): number
		if Timer == 0 then
			DutyPosition = (DutyPosition - 1) % 0x8
			Mmc5Output = DutySequences[Duty][DutyPosition] * Envelope.GetVolume() * 3
			Timer = Period
		else
			Timer -= 1
		end
		return Mmc5Output
	end

	-- Cycles until (and including) the next sequencer step
	const function GetMmc5CyclesUntilStep(): number
		return Timer + 1
	end

	-- Cycles before the next step: only the timer counts down
	const function SkipMmc5Cycles(Cycles: number)
		if Cycles <= Timer then
			Timer -= Cycles
			return
		end
		-- Steps of a silent pulse (IsMmc5Silent) only move the sequencer
		const AfterFirstStep = Cycles - Timer - 1
		const Steps = 1 + AfterFirstStep // (Period + 1)
		Timer = Period - AfterFirstStep % (Period + 1)
		DutyPosition = (DutyPosition - Steps) % 8
	end

	-- Output 0 with volume 0: its steps keep the output at 0 until the volume changes (an envelope or
	-- length clock, or a register write)
	const function IsMmc5Silent(): boolean
		return Mmc5Output == 0 and Envelope.GetVolume() == 0
	end

	-- The envelope and length counter, then the timer, sequencer and sweep. Everything is saved,
	-- including the derived periods (a reset leaves Period 0 while RealPeriod is 0).
	const function Serialize(Write: (Value: number) -> ())
		Envelope.Serialize(Write)
		Write(PreviousCycle)
		Write(Timer)
		Write(Period)
		Write(LastOutput)
		Write(Duty)
		Write(DutyPosition)
		Write(if SweepEnabled then 1 else 0)
		Write(SweepPeriod)
		Write(if SweepNegate then 1 else 0)
		Write(SweepShift)
		Write(if ReloadSweep then 1 else 0)
		Write(SweepDivider)
		Write(SweepTargetPeriod)
		Write(RealPeriod)
		Write(Mmc5Output)
	end

	const function Deserialize(Read: () -> number)
		Envelope.Deserialize(Read)
		PreviousCycle = Read()
		Timer = Read()
		Period = Read()
		LastOutput = Read()
		Duty = Read()
		DutyPosition = Read()
		SweepEnabled = Read() ~= 0
		SweepPeriod = Read()
		SweepNegate = Read() ~= 0
		SweepShift = Read()
		ReloadSweep = Read() ~= 0
		SweepDivider = Read()
		SweepTargetPeriod = Read()
		RealPeriod = Read()
		Mmc5Output = Read()
	end

	return {
		Run = Run,
		Reset = Reset,
		WriteRegister = WriteRegister,
		TickSweep = TickSweep,
		TickEnvelope = Envelope.Tick,
		TickLengthCounter = Length.Tick,
		ReloadLengthCounter = Length.Reload,
		EndFrame = EndFrame,
		SetEnabled = Length.SetEnabled,
		GetStatus = Length.GetStatus,
		GetOutput = GetOutput,
		GetPeriod = GetPeriod,
		GetDuty = GetDuty,
		GetVolume = Envelope.GetVolume,
		IsMuted = IsMuted,
		GetRestarts = GetRestarts,
		RunMmc5 = RunMmc5,
		GetMmc5CyclesUntilStep = GetMmc5CyclesUntilStep,
		SkipMmc5Cycles = SkipMmc5Cycles,
		IsMmc5Silent = IsMmc5Silent,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewSquare
