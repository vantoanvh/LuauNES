--!optimize 2
--!native

--[[
	ADPCM-A of the YMF288 (the six rhythm channels that play from the 8 KB sample ROM), a port of ymfm's
	adpcm_a_engine, adpcm_a_registers and adpcm_a_channel with the YMF288's configuration: no address shift
	and the fixed start and end addresses of ymf288::reset (only the registers 0-0x0F are writable, so the
	address registers stay as reset set them).
]]

const ChannelCount = 6
const RegisterCount = 0x30

-- s_steps
const Steps = {
	[0] = 16, 17, 19, 21, 23, 25, 28,
	31, 34, 37, 41, 45, 50, 55,
	60, 66, 73, 80, 88, 97, 107,
	118, 130, 143, 157, 173, 190, 209,
	230, 253, 279, 307, 337, 371, 408,
	449, 494, 544, 598, 658, 724, 796,
	876, 963, 1060, 1166, 1282, 1411, 1552,
}

-- s_step_inc by the low 3 bits of a sample
const StepIncrements = { [0] = -1, -1, -1, -1, 2, 5, 7, 9 }

-- The percussion samples of ymf288::reset: start and end address of each channel
const Starts = { [0] = 0x0000, 0x01C0, 0x0440, 0x1B80, 0x1D00, 0x1F80 }
const Ends = { [0] = 0x01BF, 0x043F, 0x1B7F, 0x1CFF, 0x1F7F, 0x1FFF }

-- The output shift of a channel's volume: 1 << (5 + (volume >> 3))
const OutputDivisors = { [0] = 32, 64, 128, 256, 512, 1024, 2048, 4096 }

export type AdpcmA = {
	Reset: () -> (),
	Write: (RegisterNumber: number, Value: number) -> (),
	-- Clocks the channels in ChannelMask (bit N = channel N)
	Clock: (ChannelMask: number) -> (),
	-- Adds the channels' outputs to the left and right sums
	Output: (Left: number, Right: number) -> (number, number),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewAdpcmA(Rom: buffer): AdpcmA
	const Reg: { number } = table.create(RegisterCount, 0)
	Reg[0] = 0

	-- Channels are indexed 0-5 like their registers
	const Playing = { [0] = false, false, false, false, false, false }
	const CurrentNibble = { [0] = 0, 0, 0, 0, 0, 0 }
	const CurrentByte = { [0] = 0, 0, 0, 0, 0, 0 }
	const CurrentAddress = { [0] = 0, 0, 0, 0, 0, 0 }
	const Accumulator = { [0] = 0, 0, 0, 0, 0, 0 }
	const StepIndex = { [0] = 0, 0, 0, 0, 0, 0 }

	-- adpcm_a_channel::keyonoff
	const function KeyOnOff(Channel: number, On: boolean)
		Playing[Channel] = On
		if On then
			CurrentAddress[Channel] = Reg[0x10 + Channel] + Reg[0x18 + Channel] * 256
			CurrentNibble[Channel] = 0
			CurrentByte[Channel] = 0
			Accumulator[Channel] = 0
			StepIndex[Channel] = 0
		end
	end

	-- adpcm_a_channel::clock
	const function ClockChannel(Channel: number)
		if not Playing[Channel] then
			Accumulator[Channel] = 0
			return
		end

		local Data = 0
		if CurrentNibble[Channel] == 0 then
			-- The end address is inclusive: stop when about to fetch the sample just after it
			const End = Reg[0x20 + Channel] + Reg[0x28 + Channel] * 256 + 1
			if CurrentAddress[Channel] % 0x100000 == End % 0x100000 then
				Playing[Channel] = false
				Accumulator[Channel] = 0
				return
			end

			const Byte = buffer.readu8(Rom, CurrentAddress[Channel])
			CurrentAddress[Channel] += 1
			CurrentByte[Channel] = Byte
			Data = Byte // 16
			CurrentNibble[Channel] = 1
		else
			Data = CurrentByte[Channel] % 16
			CurrentNibble[Channel] = 0
		end

		const Magnitude = Data % 8
		local Delta = (2 * Magnitude + 1) * Steps[StepIndex[Channel]] // 8
		if Data >= 8 then
			Delta = -Delta
		end

		-- The 12-bit accumulator wraps
		Accumulator[Channel] = (Accumulator[Channel] + Delta) % 0x1000
		StepIndex[Channel] = math.clamp(StepIndex[Channel] + StepIncrements[Magnitude], 0, 48)
	end

	const function Clock(ChannelMask: number)
		for Channel = 0, ChannelCount - 1 do
			if bit32.btest(ChannelMask, bit32.lshift(1, Channel)) then
				ClockChannel(Channel)
			end
		end
	end

	-- adpcm_a_channel::output for every channel
	const function Output(Left: number, Right: number): (number, number)
		const TotalLevel = Reg[1] % 64
		for Channel = 0, ChannelCount - 1 do
			const Control = Reg[0x08 + Channel]
			-- Volume combines the instrument and total levels; the maximum adds nothing
			const Volume = (31 - Control % 32) + (63 - TotalLevel)
			if Volume >= 63 then
				continue
			end

			-- The 12-bit accumulator sign-extended through bit 15 (it is shifted up by 4)
			local Signed = Accumulator[Channel] * 16
			if Signed >= 0x8000 then
				Signed -= 0x10000
			end
			local Value = Signed * (15 - Volume % 8) // OutputDivisors[Volume // 8]
			-- & ~3
			Value -= Value % 4

			if Control >= 128 then
				Left += Value
			end
			if Control // 64 % 2 == 1 then
				Right += Value
			end
		end
		return Left, Right
	end

	-- adpcm_a_registers::reset, then ymf288::reset's start and end addresses
	const function Reset()
		for Index = 0, RegisterCount - 1 do
			Reg[Index] = 0
		end
		for Channel = 0, ChannelCount - 1 do
			Reg[0x08 + Channel] = 0xDF
			Playing[Channel] = false
			CurrentNibble[Channel] = 0
			CurrentByte[Channel] = 0
			CurrentAddress[Channel] = 0
			Accumulator[Channel] = 0
			StepIndex[Channel] = 0

			Reg[0x10 + Channel] = Starts[Channel] % 0x100
			Reg[0x18 + Channel] = Starts[Channel] // 0x100
			Reg[0x20 + Channel] = Ends[Channel] % 0x100
			Reg[0x28 + Channel] = Ends[Channel] // 0x100
		end
	end

	-- adpcm_a_engine::write
	const function Write(RegisterNumber: number, Value: number)
		Reg[RegisterNumber] = Value

		-- The control register keys channels on (bit 7 clear) or off (dump, bit 7 set)
		if RegisterNumber == 0 then
			for Channel = 0, ChannelCount - 1 do
				if bit32.btest(Value, bit32.lshift(1, Channel)) then
					KeyOnOff(Channel, Value < 128)
				end
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, RegisterCount - 1 do
			Write(Reg[Index])
		end
		for Channel = 0, ChannelCount - 1 do
			Write(if Playing[Channel] then 1 else 0)
			Write(CurrentNibble[Channel])
			Write(CurrentByte[Channel])
			Write(CurrentAddress[Channel])
			Write(Accumulator[Channel])
			Write(StepIndex[Channel])
		end
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, RegisterCount - 1 do
			Reg[Index] = Read()
		end
		for Channel = 0, ChannelCount - 1 do
			Playing[Channel] = Read() ~= 0
			CurrentNibble[Channel] = Read()
			CurrentByte[Channel] = Read()
			CurrentAddress[Channel] = Read()
			Accumulator[Channel] = Read()
			StepIndex[Channel] = Read()
		end
	end

	return {
		Reset = Reset,
		Write = Write,
		Clock = Clock,
		Output = Output,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewAdpcmA
