--!optimize 2
--!native

--[[
	APU noise channel, a port of MesenCE's NoiseChannel (with its ApuTimer).
	The owner runs the APU up to date before forwarding register writes.
]]

const NewEnvelope = require("./Envelope")

const PeriodsNtsc = { [0] = 4, 8, 16, 32, 64, 96, 128, 160, 202, 254, 380, 508, 762, 1016, 2034, 4068 }
const PeriodsPal = { [0] = 4, 8, 14, 30, 60, 88, 118, 148, 188, 236, 354, 472, 708, 944, 1890, 3778 }
const NoiseChannel = 3

export type Noise = {
	Run: (TargetCycle: number) -> (),
	Reset: (SoftReset: boolean) -> (),
	WriteRegister: (Address: number, Value: number) -> (),
	TickEnvelope: () -> (),
	TickLengthCounter: () -> (),
	ReloadLengthCounter: () -> (),
	EndFrame: () -> (),
	SetEnabled: (Enabled: boolean) -> (),
	GetStatus: () -> boolean,
	GetOutput: () -> number,
	-- CPU cycles per step of the shift register
	GetPeriod: () -> number,
	GetMode: () -> boolean,
	GetVolume: () -> number,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

-- IsNtscApu: NTSC and Dendy use the NTSC period table
const function NewNoise(IsNtscApu: boolean, AddDelta: (Channel: number, Time: number, Delta: number) -> (), SetNeedToRun: () -> ()): Noise
	const Envelope = NewEnvelope(SetNeedToRun)
	const Length = Envelope.Length
	const Periods = if IsNtscApu then PeriodsNtsc else PeriodsPal

	local PreviousCycle = 0
	local Timer = 0
	local Period = 0
	local LastOutput = 0

	-- The shift register is 1 at power on
	local ShiftRegister = 1
	local ModeFlag = false
	local PeriodIndex = 0

	const function Run(TargetCycle: number)
		-- Only register writes and frame counter ticks change the volume, and they happen between runs
		const Volume = Envelope.GetVolume()
		const FeedbackShift = if ModeFlag then 6 else 1

		while true do
			const CyclesToRun = TargetCycle - PreviousCycle
			if CyclesToRun <= Timer then
				Timer -= CyclesToRun
				PreviousCycle = TargetCycle
				return
			end
			PreviousCycle += Timer + 1
			Timer = Period

			-- Feedback is bit 0 XOR bit 6 (mode set) or bit 1
			ShiftRegister = ShiftRegister // 2 + bit32.bxor(ShiftRegister, bit32.rshift(ShiftRegister, FeedbackShift)) % 0x2 * 0x4000

			const Output = if bit32.btest(ShiftRegister, 0x01) then 0 else Volume
			if Output ~= LastOutput then
				AddDelta(NoiseChannel, PreviousCycle, Output - LastOutput)
				LastOutput = Output
			end

			-- Silent for the rest of this run: only the shift register advances, several ticks at a time (the
			-- feedback of as many ticks as there are bits above the tap is already in the register)
			if Volume == 0 then
				const Ticks = (TargetCycle - PreviousCycle) // (Period + 1)
				const TicksAtOnce = 15 - FeedbackShift
				local Register = ShiftRegister
				for Remaining = Ticks, 1, -TicksAtOnce do
					const Step = math.min(Remaining, TicksAtOnce)
					const Feedback = bit32.extract(bit32.bxor(Register, bit32.rshift(Register, FeedbackShift)), 0, Step)
					Register = bit32.bor(bit32.rshift(Register, Step), bit32.lshift(Feedback, 15 - Step))
				end
				ShiftRegister = Register
				PreviousCycle += Ticks * (Period + 1)
			end
		end
	end

	const function Reset(SoftReset: boolean)
		Envelope.Reset(SoftReset)
		Timer = 0
		PreviousCycle = 0
		LastOutput = 0
		Period = Periods[0] - 1
		PeriodIndex = 0
		ShiftRegister = 1
		ModeFlag = false
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = Address % 0x4
		if Register == 0 then
			Envelope.Initialize(Value)
		elseif Register == 2 then
			PeriodIndex = Value % 0x10
			Period = Periods[PeriodIndex] - 1
			ModeFlag = bit32.btest(Value, 0x80)
		elseif Register == 3 then
			Length.Load(bit32.rshift(Value, 3))
			Envelope.Restart()
		end
	end

	const function EndFrame()
		PreviousCycle = 0
	end

	const function GetOutput(): number
		return LastOutput
	end

	const function GetPeriod(): number
		return Period + 1
	end

	const function GetMode(): boolean
		return ModeFlag
	end

	-- The envelope and length counter, then the timer and shift register; everything is saved
	-- (Period is saved too, so the region's period table is not consulted on load)
	const function Serialize(Write: (Value: number) -> ())
		Envelope.Serialize(Write)
		Write(PreviousCycle)
		Write(Timer)
		Write(Period)
		Write(LastOutput)
		Write(ShiftRegister)
		Write(if ModeFlag then 1 else 0)
		Write(PeriodIndex)
	end

	const function Deserialize(Read: () -> number)
		Envelope.Deserialize(Read)
		PreviousCycle = Read()
		Timer = Read()
		Period = Read()
		LastOutput = Read()
		ShiftRegister = Read()
		ModeFlag = Read() ~= 0
		PeriodIndex = Read()
	end

	return {
		Run = Run,
		Reset = Reset,
		WriteRegister = WriteRegister,
		TickEnvelope = Envelope.Tick,
		TickLengthCounter = Length.Tick,
		ReloadLengthCounter = Length.Reload,
		EndFrame = EndFrame,
		SetEnabled = Length.SetEnabled,
		GetStatus = Length.GetStatus,
		GetOutput = GetOutput,
		GetPeriod = GetPeriod,
		GetMode = GetMode,
		GetVolume = Envelope.GetVolume,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewNoise
