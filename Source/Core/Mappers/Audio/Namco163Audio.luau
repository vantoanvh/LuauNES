--!optimize 2
--!native

--[[
	Namco 163 expansion audio, a port of MesenCE's Namco163Audio: up to eight wavetable channels whose
	registers and 4-bit samples live in the 128-byte audio RAM (the cartridge's mapper RAM), one channel
	updated every 15 CPU cycles, the average of the enabled channels reported as level changes.

	Design Notes
		Clock is called from the mapper's CPU clock hook (MesenCE clocks it every CPU cycle); the RAM is
		read and written in place because the CPU sees phase updates through $4800.
]]

const Cartridge = require("@Core/Cartridge")

const Namco163Channel = 9

export type Namco163Audio = {
	Clock: () -> (),
	ReadRegister: (Address: number) -> number,
	WriteRegister: (Address: number, Value: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

-- RamBase: the position in Cart.Memory of the 128-byte audio RAM
const function NewNamco163Audio(Cart: Cartridge.Cart, RamBase: number): Namco163Audio
	const Memory = Cart.Memory
	const AddExpansionAudioDelta = Cart.AddExpansionAudioDelta
	const GetCycleCount = Cart.GetCycleCount

	-- ChannelOutput[0..7]
	const ChannelOutput = table.create(8, 0)
	ChannelOutput[0] = 0
	local RamPosition = 0
	local AutoIncrement = false
	local UpdateCounter = 0
	local CurrentChannel = 7
	local LastOutput = 0
	local DisableSound = false

	const function GetChannelCount(): number
		return buffer.readu8(Memory, RamBase + 0x7F) // 0x10 % 0x8
	end

	const function UpdateChannel(Channel: number)
		const Base = RamBase + 0x40 + Channel * 8
		const FrequencyHigh = buffer.readu8(Memory, Base + 4)
		const Frequency = FrequencyHigh % 4 * 0x10000 + buffer.readu8(Memory, Base + 2) * 0x100 + buffer.readu8(Memory, Base)
		const Phase = buffer.readu8(Memory, Base + 5) * 0x10000 + buffer.readu8(Memory, Base + 3) * 0x100 + buffer.readu8(Memory, Base + 1)
		const Length = 256 - (FrequencyHigh - FrequencyHigh % 4)
		const Volume = buffer.readu8(Memory, Base + 7) % 0x10

		const NewPhase = (Phase + Frequency) % (Length * 0x10000)
		const SamplePosition = (NewPhase // 0x10000 + buffer.readu8(Memory, Base + 6)) % 0x100
		const SampleByte = buffer.readu8(Memory, RamBase + SamplePosition // 2)
		const Sample = if SamplePosition % 2 == 1 then SampleByte // 0x10 else SampleByte % 0x10
		ChannelOutput[Channel] = (Sample - 8) * Volume

		-- The average of the enabled channels (C division, toward zero)
		const Count = GetChannelCount()
		local Summed = 0
		for Index = 7 - Count, 7 do
			Summed += ChannelOutput[Index]
		end
		Summed = if Summed >= 0 then Summed // (Count + 1) else -(-Summed // (Count + 1))
		if Summed ~= LastOutput then
			AddExpansionAudioDelta(Namco163Channel, GetCycleCount(), Summed - LastOutput)
			LastOutput = Summed
		end

		buffer.writeu8(Memory, Base + 5, NewPhase // 0x10000)
		buffer.writeu8(Memory, Base + 3, NewPhase // 0x100 % 0x100)
		buffer.writeu8(Memory, Base + 1, NewPhase % 0x100)
	end

	const function Clock()
		if DisableSound then
			return
		end

		UpdateCounter += 1
		if UpdateCounter == 15 then
			UpdateChannel(CurrentChannel)
			UpdateCounter = 0
			CurrentChannel -= 1
			if CurrentChannel < 7 - GetChannelCount() then
				CurrentChannel = 7
			end
		end
	end

	const function AdvancePosition()
		if AutoIncrement and RamPosition ~= 0x7F then
			RamPosition += 1
		end
	end

	const function ReadRegister(Address: number): number
		if bit32.band(Address, 0xF800) == 0x4800 then
			const Value = buffer.readu8(Memory, RamBase + RamPosition)
			AdvancePosition()
			return Value
		end
		return 0
	end

	const function WriteRegister(Address: number, Value: number)
		const Group = bit32.band(Address, 0xF800)
		if Group == 0x4800 then
			buffer.writeu8(Memory, RamBase + RamPosition, Value)
			AdvancePosition()
		elseif Group == 0xE000 then
			DisableSound = bit32.btest(Value, 0x40)
		elseif Group == 0xF800 then
			RamPosition = Value % 0x80
			AutoIncrement = Value >= 0x80
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 0x7F do
			Write(buffer.readu8(Memory, RamBase + Index))
		end
		for Index = 0, 7 do
			Write(ChannelOutput[Index])
		end
		Write(RamPosition)
		Write(if AutoIncrement then 1 else 0)
		Write(UpdateCounter)
		Write(CurrentChannel)
		Write(LastOutput)
		Write(if DisableSound then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 0x7F do
			buffer.writeu8(Memory, RamBase + Index, Read())
		end
		for Index = 0, 7 do
			ChannelOutput[Index] = Read()
		end
		RamPosition = Read()
		AutoIncrement = Read() ~= 0
		UpdateCounter = Read()
		CurrentChannel = Read()
		LastOutput = Read()
		DisableSound = Read() ~= 0
	end

	return {
		Clock = Clock,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewNamco163Audio
