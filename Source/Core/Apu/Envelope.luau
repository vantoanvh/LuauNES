--!optimize 2
--!native

--[[
	APU volume envelope with its length counter, a port of MesenCE's ApuEnvelope.
]]

const NewLengthCounter = require("./LengthCounter")

export type Envelope = {
	Length: NewLengthCounter.LengthCounter,
	Initialize: (RegisterValue: number) -> (),
	Restart: () -> (),
	GetVolume: () -> number,
	Reset: (SoftReset: boolean) -> (),
	Tick: () -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewEnvelope(SetNeedToRun: () -> ()): Envelope
	const Length = NewLengthCounter(false, SetNeedToRun)

	local ConstantVolume = false
	local Volume = 0
	local Start = false
	local Divider = 0
	local Counter = 0

	const function Initialize(RegisterValue: number)
		Length.Initialize(bit32.btest(RegisterValue, 0x20))
		ConstantVolume = bit32.btest(RegisterValue, 0x10)
		Volume = RegisterValue % 0x10
	end

	const function Restart()
		Start = true
	end

	const function GetVolume(): number
		if Length.GetStatus() then
			return if ConstantVolume then Volume else Counter
		end
		return 0
	end

	const function Reset(SoftReset: boolean)
		Length.Reset(SoftReset)
		ConstantVolume = false
		Volume = 0
		Start = false
		Divider = 0
		Counter = 0
	end

	const function Tick()
		if Start then
			Start = false
			Counter = 15
			Divider = Volume
			return
		end

		Divider -= 1
		if Divider < 0 then
			Divider = Volume
			if Counter > 0 then
				Counter -= 1
			elseif Length.IsHalted() then
				Counter = 15
			end
		end
	end

	-- The envelope followed by its length counter
	const function Serialize(Write: (Value: number) -> ())
		Write(if ConstantVolume then 1 else 0)
		Write(Volume)
		Write(if Start then 1 else 0)
		Write(Divider)
		Write(Counter)
		Length.Serialize(Write)
	end

	const function Deserialize(Read: () -> number)
		ConstantVolume = Read() ~= 0
		Volume = Read()
		Start = Read() ~= 0
		Divider = Read()
		Counter = Read()
		Length.Deserialize(Read)
	end

	return {
		Length = Length,
		Initialize = Initialize,
		Restart = Restart,
		GetVolume = GetVolume,
		Reset = Reset,
		Tick = Tick,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewEnvelope
