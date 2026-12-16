--!optimize 2
--!native

--[[
	APU length counter, a port of MesenCE's ApuLengthCounter. Reloads are deferred to Reload (run after
	the frame counter) so a write on a clocking cycle loses to the clock, as on hardware.
]]

const LengthTable = { [0] = 10, 254, 20, 2, 40, 4, 80, 6, 160, 8, 60, 10, 14, 12, 26, 14, 12, 16, 24, 18, 48, 20, 96, 22, 192, 24, 72, 26, 16, 28, 32, 30 }

export type LengthCounter = {
	Initialize: (Halt: boolean) -> (),
	Load: (Index: number) -> (),
	Reset: (SoftReset: boolean) -> (),
	GetStatus: () -> boolean,
	IsHalted: () -> boolean,
	Reload: () -> (),
	Tick: () -> (),
	SetEnabled: (Enabled: boolean) -> (),
	IsEnabled: () -> boolean,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

-- IsTriangle: the triangle's counter is unaffected by a soft reset
const function NewLengthCounter(IsTriangle: boolean, SetNeedToRun: () -> ()): LengthCounter
	local Enabled = false
	local Halt = false
	local NewHaltValue = false
	local Counter = 0
	local ReloadValue = 0
	local PreviousValue = 0

	const function Initialize(HaltFlag: boolean)
		SetNeedToRun()
		NewHaltValue = HaltFlag
	end

	const function Load(Index: number)
		if Enabled then
			ReloadValue = LengthTable[Index]
			PreviousValue = Counter
			SetNeedToRun()
		end
	end

	const function Reset(SoftReset: boolean)
		Enabled = false
		if not SoftReset or not IsTriangle then
			Halt = false
			Counter = 0
			NewHaltValue = false
			ReloadValue = 0
			PreviousValue = 0
		end
	end

	const function GetStatus(): boolean
		return Counter > 0
	end

	const function IsHalted(): boolean
		return Halt
	end

	const function Reload()
		if ReloadValue ~= 0 then
			if Counter == PreviousValue then
				Counter = ReloadValue
			end
			ReloadValue = 0
		end
		Halt = NewHaltValue
	end

	const function Tick()
		if Counter > 0 and not Halt then
			Counter -= 1
		end
	end

	const function SetEnabled(Value: boolean)
		if not Value then
			Counter = 0
		end
		Enabled = Value
	end

	const function IsEnabled(): boolean
		return Enabled
	end

	-- Everything is saved: the pending reload and halt change survive between frames
	const function Serialize(Write: (Value: number) -> ())
		Write(if Enabled then 1 else 0)
		Write(if Halt then 1 else 0)
		Write(if NewHaltValue then 1 else 0)
		Write(Counter)
		Write(ReloadValue)
		Write(PreviousValue)
	end

	const function Deserialize(Read: () -> number)
		Enabled = Read() ~= 0
		Halt = Read() ~= 0
		NewHaltValue = Read() ~= 0
		Counter = Read()
		ReloadValue = Read()
		PreviousValue = Read()
	end

	return {
		Initialize = Initialize,
		Load = Load,
		Reset = Reset,
		GetStatus = GetStatus,
		IsHalted = IsHalted,
		Reload = Reload,
		Tick = Tick,
		SetEnabled = SetEnabled,
		IsEnabled = IsEnabled,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewLengthCounter
