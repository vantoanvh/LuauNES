--!optimize 2
--!native

--[[
	Software-controlled sound generator (YM2149 style: three square channels, noise, envelope) of the YMF288,
	with ymfm's 2:9 resampler (ssg_resampler<output_data, 2, true> as configured for medium fidelity): a port
	of ssg_engine and that resampler. The registers are written through Write; the I/O ports and the
	read-back are not reachable on the EPSM and are not ported.

	Design Notes
		Generate produces one FM-rate sample (every 144 OPN clocks) from 4.5 SSG clocks: the SSG state is
		stepped 5 times for even sample indices and 4 times for odd ones, with the previous output weighted
		into the sum on odd ones, then the three channels are summed and scaled by 2/27.
]]

-- s_amplitudes: volume to amplitude, biased so that 0 is 0
const Amplitudes = {
	[0] = 0, 32, 78, 141, 178, 222, 262, 306,
	369, 441, 509, 585, 701, 836, 965, 1112,
	1334, 1595, 1853, 2146, 2576, 3081, 3576, 4135,
	5000, 6006, 7023, 8155, 9963, 11976, 14132, 16382,
}

const RegisterCount = 16
const MixerBits = { [0] = 1, 2, 4, 8, 16, 32 }
const TwoPow32 = 4294967296

export type Ssg = {
	Reset: () -> (),
	Write: (RegisterNumber: number, Value: number) -> (),
	-- One output sample: the sum of the three channels
	Generate: () -> number,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewSsg(): Ssg
	const Reg: { number } = table.create(RegisterCount, 0)
	Reg[0] = 0

	-- Channels are indexed 0-2 like their registers
	const ToneCount = { [0] = 0, 0, 0 }
	const ToneState = { [0] = 0, 0, 0 }
	const Last = { [0] = 0, 0, 0 }
	local EnvelopeCount = 0
	local EnvelopeState = 0
	local NoiseCount = 0
	local NoiseState = 1
	-- The resampler's sample index
	local SampleIndex = 0

	-- ssg_engine::clock followed by ssg_engine::output into Last
	const function Step()
		-- Tones toggle at twice the programmed period
		for Channel = 0, 2 do
			const Count = ToneCount[Channel] + 1
			if Count >= Reg[Channel * 2] + Reg[Channel * 2 + 1] % 16 * 256 then
				ToneState[Channel] = 1 - ToneState[Channel]
				ToneCount[Channel] = 0
			else
				ToneCount[Channel] = Count
			end
		end

		-- The noise counter is compared at half rate; a period of 0 acts as 1
		NoiseCount += 1
		if NoiseCount // 2 >= Reg[6] % 32 and NoiseCount ~= 1 then
			NoiseState = (NoiseState + (NoiseState + NoiseState // 8) % 2 * 131072) // 2
			NoiseCount = 0
		end

		EnvelopeCount += 1
		if EnvelopeCount >= Reg[0x0B] + Reg[0x0C] * 256 then
			EnvelopeState += 1
			EnvelopeCount = 0
		end

		-- The envelope volume
		const Shape = Reg[0x0D]
		const Hold = Shape % 2
		const Alternate = Shape // 2 % 2
		const AttackBit = Shape // 4 % 2
		const Continue = Shape // 8 % 2
		local EnvelopeVolume = 0
		if (Hold == 1 or Continue == 0) and EnvelopeState >= 32 then
			EnvelopeState = 32
			EnvelopeVolume = if (AttackBit + Alternate) % 2 == 1 and Continue == 1 then 31 else 0
		else
			local Rising = AttackBit
			if Alternate == 1 then
				Rising = (Rising + EnvelopeState // 32) % 2
			end
			EnvelopeVolume = if Rising == 1 then EnvelopeState % 32 else 31 - EnvelopeState % 32
		end

		-- A channel sounds while its noise and tone are both on; a source disabled in the mixer is always on
		const Mixer = Reg[7]
		const NoiseBit = NoiseState % 2
		for Channel = 0, 2 do
			const NoiseOn = Mixer // MixerBits[3 + Channel] % 2 == 1 or NoiseBit == 1
			const ToneOn = Mixer // MixerBits[Channel] % 2 == 1 or ToneState[Channel] == 1
			local Volume = 0
			if NoiseOn and ToneOn then
				const Level = Reg[8 + Channel]
				if Level // 16 % 2 == 1 then
					Volume = EnvelopeVolume
				else
					-- Amplitude 15 maps to envelope volume 31
					Volume = Level % 16 * 2
					if Volume ~= 0 then
						Volume += 1
					end
				end
			end
			Last[Channel] = Amplitudes[Volume]
		end
	end

	const function Reset()
		for Index = 0, RegisterCount - 1 do
			Reg[Index] = 0
		end
		for Channel = 0, 2 do
			ToneCount[Channel] = 0
			ToneState[Channel] = 0
		end
		EnvelopeCount = 0
		EnvelopeState = 0
		NoiseCount = 0
		NoiseState = 1
	end

	-- ssg_engine::write for the registers 0-13
	const function Write(RegisterNumber: number, Value: number)
		Reg[RegisterNumber] = Value
		-- Writes to the envelope shape register restart the envelope
		if RegisterNumber == 0x0D then
			EnvelopeState = 0
		end
	end

	-- resample_2_9: 9 SSG samples to 2 output samples
	const function Generate(): number
		local Sum = 0
		const IsOdd = SampleIndex % 2 == 1
		if IsOdd then
			Sum += Last[0] + Last[1] + Last[2]
		end
		for _ = 1, 4 do
			Step()
			Sum += 2 * (Last[0] + Last[1] + Last[2])
		end
		if not IsOdd then
			Step()
			Sum += Last[0] + Last[1] + Last[2]
		end
		SampleIndex = (SampleIndex + 1) % TwoPow32
		-- Mixing three channels to one applies a factor of 2/3 against overflow, and the sum covers 9 samples
		return Sum * 2 // 27
	end

	-- ssg_engine::save_restore, then the resampler's
	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, RegisterCount - 1 do
			Write(Reg[Index])
		end
		for Channel = 0, 2 do
			Write(ToneCount[Channel])
		end
		for Channel = 0, 2 do
			Write(ToneState[Channel])
		end
		Write(EnvelopeCount)
		Write(EnvelopeState)
		Write(NoiseCount)
		Write(NoiseState)

		Write(SampleIndex)
		for Channel = 0, 2 do
			Write(Last[Channel])
		end
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, RegisterCount - 1 do
			Reg[Index] = Read()
		end
		for Channel = 0, 2 do
			ToneCount[Channel] = Read()
		end
		for Channel = 0, 2 do
			ToneState[Channel] = Read()
		end
		EnvelopeCount = Read()
		EnvelopeState = Read()
		NoiseCount = Read()
		NoiseState = Read()

		SampleIndex = Read()
		for Channel = 0, 2 do
			Last[Channel] = Read()
		end
	end

	return {
		Reset = Reset,
		Write = Write,
		Generate = Generate,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewSsg
