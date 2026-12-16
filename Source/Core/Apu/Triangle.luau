--!optimize 2
--!native

--[[
	APU triangle channel, a port of MesenCE's TriangleChannel (with its ApuTimer).
	The owner runs the APU up to date before forwarding register writes.
]]

const NewLengthCounter = require("./LengthCounter")

const Sequence = { [0] = 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }
const TriangleChannel = 2

export type Triangle = {
	Run: (TargetCycle: number) -> (),
	Reset: (SoftReset: boolean) -> (),
	WriteRegister: (Address: number, Value: number) -> (),
	TickLinearCounter: () -> (),
	TickLengthCounter: () -> (),
	ReloadLengthCounter: () -> (),
	EndFrame: () -> (),
	SetEnabled: (Enabled: boolean) -> (),
	GetStatus: () -> boolean,
	GetOutput: () -> number,
	GetPeriod: () -> number,
	IsActive: () -> boolean,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewTriangle(AddDelta: (Channel: number, Time: number, Delta: number) -> (), SetNeedToRun: () -> ()): Triangle
	const Length = NewLengthCounter(true, SetNeedToRun)

	local PreviousCycle = 0
	local Timer = 0
	local Period = 0
	local LastOutput = 0

	local LinearCounter = 0
	local LinearCounterReload = 0
	local LinearReloadFlag = false
	local LinearControlFlag = false
	local SequencePosition = 0

	const function Run(TargetCycle: number)
		-- A stopped sequencer makes timer ticks invisible
		if not (Length.GetStatus() and LinearCounter > 0) then
			const CyclesToRun = TargetCycle - PreviousCycle
			if CyclesToRun > Timer then
				const Remaining = CyclesToRun - Timer - 1
				Timer = Period - Remaining % (Period + 1)
			else
				Timer -= CyclesToRun
			end
			PreviousCycle = TargetCycle
			return
		end

		while true do
			const CyclesToRun = TargetCycle - PreviousCycle
			if CyclesToRun <= Timer then
				Timer -= CyclesToRun
				PreviousCycle = TargetCycle
				return
			end
			PreviousCycle += Timer + 1
			Timer = Period

			-- The sequencer runs while both the linear and the length counter are nonzero
			if Length.GetStatus() and LinearCounter > 0 then
				SequencePosition = (SequencePosition + 1) % 0x20
				const Output = Sequence[SequencePosition]
				if Output ~= LastOutput then
					AddDelta(TriangleChannel, PreviousCycle, Output - LastOutput)
					LastOutput = Output
				end
			end
		end
	end

	const function Reset(SoftReset: boolean)
		Timer = 0
		Period = 0
		PreviousCycle = 0
		LastOutput = 0
		Length.Reset(SoftReset)
		LinearCounter = 0
		LinearCounterReload = 0
		LinearReloadFlag = false
		LinearControlFlag = false
		SequencePosition = 0
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = Address % 0x4
		if Register == 0 then
			LinearControlFlag = bit32.btest(Value, 0x80)
			LinearCounterReload = Value % 0x80
			Length.Initialize(LinearControlFlag)
		elseif Register == 2 then
			Period = bit32.bor(bit32.band(Period, 0xFF00), Value)
		elseif Register == 3 then
			Length.Load(bit32.rshift(Value, 3))
			Period = bit32.bor(Period % 0x100, bit32.lshift(Value % 0x8, 8))
			LinearReloadFlag = true
		end
	end

	const function TickLinearCounter()
		if LinearReloadFlag then
			LinearCounter = LinearCounterReload
		elseif LinearCounter > 0 then
			LinearCounter -= 1
		end
		if not LinearControlFlag then
			LinearReloadFlag = false
		end
	end

	const function EndFrame()
		PreviousCycle = 0
	end

	const function GetOutput(): number
		return LastOutput
	end

	const function GetPeriod(): number
		return Period
	end

	const function IsActive(): boolean
		return Length.GetStatus() and LinearCounter > 0
	end

	-- The length counter, then the timer, linear counter and sequencer; everything is saved
	const function Serialize(Write: (Value: number) -> ())
		Length.Serialize(Write)
		Write(PreviousCycle)
		Write(Timer)
		Write(Period)
		Write(LastOutput)
		Write(LinearCounter)
		Write(LinearCounterReload)
		Write(if LinearReloadFlag then 1 else 0)
		Write(if LinearControlFlag then 1 else 0)
		Write(SequencePosition)
	end

	const function Deserialize(Read: () -> number)
		Length.Deserialize(Read)
		PreviousCycle = Read()
		Timer = Read()
		Period = Read()
		LastOutput = Read()
		LinearCounter = Read()
		LinearCounterReload = Read()
		LinearReloadFlag = Read() ~= 0
		LinearControlFlag = Read() ~= 0
		SequencePosition = Read()
	end

	return {
		Run = Run,
		Reset = Reset,
		WriteRegister = WriteRegister,
		TickLinearCounter = TickLinearCounter,
		TickLengthCounter = Length.Tick,
		ReloadLengthCounter = Length.Reload,
		EndFrame = EndFrame,
		SetEnabled = Length.SetEnabled,
		GetStatus = Length.GetStatus,
		GetOutput = GetOutput,
		GetPeriod = GetPeriod,
		IsActive = IsActive,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewTriangle
