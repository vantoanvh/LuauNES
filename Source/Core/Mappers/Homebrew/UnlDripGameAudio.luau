--!optimize 2
--!native

--[[
	One UNL-DripGame sound channel, a port of MesenCE's UnlDripGameAudio: a 256-byte sample FIFO played at a
	programmable period, with full/empty status the game polls. Level changes (times 3) go to the VRC7
	expansion channel, as in MesenCE.
]]

const Cartridge = require("@Core/Cartridge")

const Vrc7Channel = 8

export type Channel = {
	Clock: () -> (),
	ReadRegister: () -> number,
	WriteRegister: (Address: number, Value: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function New(Cart: Cartridge.Cart): Channel
	const AddExpansionAudioDelta = Cart.AddExpansionAudioDelta
	const GetCycleCount = Cart.GetCycleCount
	const Samples = buffer.create(256)

	local ReadPosition = 0
	local WritePosition = 0
	local BufferFull = false
	local BufferEmpty = true
	local Frequency = 0
	local Timer = 0
	local Volume = 0
	local PreviousOutput = 0

	-- A change made by the clock of CPU cycle Cycle; a CPU access in cycle C sees MesenCE's APU already at
	-- C, which the mapper clock of C + 1 also sees
	const function SetOutputAt(Output: number, Cycle: number)
		if Output ~= PreviousOutput then
			AddExpansionAudioDelta(Vrc7Channel, Cycle, (Output - PreviousOutput) * 3)
			PreviousOutput = Output
		end
	end

	const function SetOutput(Output: number)
		SetOutputAt(Output, GetCycleCount() + 1)
	end

	const function ResetBuffer()
		buffer.fill(Samples, 0, 0)
		ReadPosition = 0
		WritePosition = 0
		BufferFull = false
		BufferEmpty = true
	end

	const function Clock()
		if BufferEmpty then
			return
		end

		Timer = (Timer - 1) % 0x10000
		if Timer == 0 then
			-- Reload, then output the next FIFO byte (0x80 is the center level) at the channel's volume
			Timer = Frequency

			if ReadPosition == WritePosition then
				BufferFull = false
			end

			ReadPosition = (ReadPosition + 1) % 0x100
			SetOutputAt((buffer.readu8(Samples, ReadPosition) - 0x80) * Volume, GetCycleCount())

			if ReadPosition == WritePosition then
				BufferEmpty = true
			end
		end
	end

	const function ReadRegister(): number
		return (if BufferFull then 0x80 else 0) + (if BufferEmpty then 0x40 else 0)
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = Address % 0x4
		if Register == 0 then
			-- Clear FIFO: silence the channel and reload the timer
			ResetBuffer()
			SetOutput(0)
			Timer = Frequency
		elseif Register == 1 then
			if ReadPosition == WritePosition then
				-- Data written to an empty channel starts playback immediately
				BufferEmpty = false
				SetOutput((Value - 0x80) * Volume)
				Timer = Frequency
			end

			buffer.writeu8(Samples, WritePosition, Value)
			WritePosition = (WritePosition + 1) % 0x100
			if ReadPosition == WritePosition then
				BufferFull = true
			end
		elseif Register == 2 then
			-- Period, low 8 bits
			Frequency = bit32.bor(bit32.band(Frequency, 0x0F00), Value)
		else
			-- Period high bits (0-3) and volume (4-7); the volume applies to the playing sample at once
			Frequency = bit32.bor(Frequency % 0x100, bit32.lshift(Value % 0x10, 8))
			Volume = bit32.rshift(Value, 4)

			if not BufferEmpty then
				SetOutput((buffer.readu8(Samples, ReadPosition) - 0x80) * Volume)
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 255 do
			Write(buffer.readu8(Samples, Index))
		end
		Write(ReadPosition)
		Write(WritePosition)
		Write(if BufferFull then 1 else 0)
		Write(if BufferEmpty then 1 else 0)
		Write(Frequency)
		Write(Timer)
		Write(Volume)
		Write(PreviousOutput)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 255 do
			buffer.writeu8(Samples, Index, Read())
		end
		ReadPosition = Read()
		WritePosition = Read()
		BufferFull = Read() ~= 0
		BufferEmpty = Read() ~= 0
		Frequency = Read()
		Timer = Read()
		Volume = Read()
		PreviousOutput = Read()
	end

	return {
		Clock = Clock,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return New
