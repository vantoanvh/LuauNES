--!optimize 2
--!native

--[[
	Bit-exact port of blip_buf 1.1.0 (Shay Green) as built in MesenCE: band-limited step synthesis with
	52-bit fixed-point time (64-bit on the original) and its integrator high-pass.

	Design Notes
		64-bit products are computed exactly in doubles by splitting the factor into 26-bit halves.
		Buffer arithmetic wraps to 32 bits like the original's int accumulation.
]]

const TimeBits = 52
const TimeUnit = 2 ^ TimeBits
const FracShift = 2 ^ 20
const Pow26 = 2 ^ 26
const Pow32 = 2 ^ 32
const Pow31 = 2 ^ 31
const HalfWidth = 8
const BufferExtra = HalfWidth * 2 + 2
const DeltaBits = 15
const DeltaUnit = 2 ^ DeltaBits
const BassShift = 9

-- Sinc_Generator(0.9, 0.55, 4.5), 33 phases x 8 taps
const StepTable = {
	[0] = { 43, -115, 350, -488, 1136, -914, 5861, 21022 },
	{ 44, -118, 348, -473, 1076, -799, 5274, 21001 },
	{ 45, -121, 344, -454, 1011, -677, 4706, 20936 },
	{ 46, -122, 336, -431, 942, -549, 4156, 20829 },
	{ 47, -123, 327, -404, 868, -418, 3629, 20679 },
	{ 47, -122, 316, -375, 792, -285, 3124, 20488 },
	{ 47, -120, 303, -344, 714, -151, 2644, 20256 },
	{ 46, -117, 289, -310, 634, -17, 2188, 19985 },
	{ 46, -114, 273, -275, 553, 117, 1758, 19675 },
	{ 44, -108, 255, -237, 471, 247, 1356, 19327 },
	{ 43, -103, 237, -199, 390, 373, 981, 18944 },
	{ 42, -98, 218, -160, 310, 495, 633, 18527 },
	{ 40, -91, 198, -121, 231, 611, 314, 18078 },
	{ 38, -84, 178, -81, 153, 722, 22, 17599 },
	{ 36, -76, 157, -43, 80, 824, -241, 17092 },
	{ 34, -68, 135, -3, 8, 919, -476, 16558 },
	{ 32, -61, 115, 34, -60, 1006, -683, 16001 },
	{ 29, -52, 94, 70, -123, 1083, -862, 15422 },
	{ 27, -44, 73, 106, -184, 1152, -1015, 14824 },
	{ 25, -36, 53, 139, -239, 1211, -1142, 14210 },
	{ 22, -27, 34, 170, -290, 1261, -1244, 13582 },
	{ 20, -20, 16, 199, -335, 1301, -1322, 12942 },
	{ 18, -12, -3, 226, -375, 1331, -1376, 12293 },
	{ 15, -4, -19, 250, -410, 1351, -1408, 11638 },
	{ 13, 3, -35, 272, -439, 1361, -1419, 10979 },
	{ 11, 9, -49, 292, -464, 1362, -1410, 10319 },
	{ 9, 16, -63, 309, -483, 1354, -1383, 9660 },
	{ 7, 22, -75, 322, -496, 1337, -1339, 9005 },
	{ 6, 26, -85, 333, -504, 1312, -1280, 8355 },
	{ 4, 31, -94, 341, -507, 1278, -1205, 7713 },
	{ 3, 35, -102, 347, -506, 1238, -1119, 7082 },
	{ 1, 40, -110, 350, -499, 1190, -1021, 6464 },
	{ 0, 43, -115, 350, -488, 1136, -914, 5861 },
}

export type BlipBuf = {
	SetRates: (ClockRate: number, SampleRate: number) -> (),
	Clear: () -> (),
	EndFrame: (Time: number) -> (),
	AddDelta: (Time: number, Delta: number) -> (),
	ReadSamples: (Output: buffer, OutputOffset: number, Count: number, Step: number) -> number,
}

const function WrapInt32(Value: number): number
	return (Value + Pow31) % Pow32 - Pow31
end

-- Sign-preserving right shift of a 32-bit int
const function ArithmeticShift(Value: number, Shift: number): number
	return Value // 2 ^ Shift
end

const function NewBlipBuf(Size: number): BlipBuf
	const Samples: { number } = table.create(Size + BufferExtra, 0)

	local FactorHigh = 0
	local FactorLow = 0
	local Factor = TimeUnit // (2 ^ 20)
	local Offset = 0
	local Available = 0
	local Integrator = 0

	-- Splits Time * Factor + Offset (exact, up to ~2^63) into (value >> 52, value mod 2^52)
	const function FixedTime(Time: number): (number, number)
		const High = Time * FactorHigh
		const Low = (High % Pow26) * Pow26 + Time * FactorLow
		const Sum = Low % TimeUnit + Offset
		return High // Pow26 + Low // TimeUnit + Sum // TimeUnit, Sum % TimeUnit
	end

	const function SetRates(ClockRate: number, SampleRate: number)
		const ExactFactor = TimeUnit * SampleRate / ClockRate
		Factor = ExactFactor // 1
		-- Round up
		if Factor < ExactFactor then
			Factor += 1
		end
		FactorHigh = Factor // Pow26
		FactorLow = Factor % Pow26
	end

	const function Clear()
		Offset = Factor // 2
		Available = 0
		Integrator = 0
		for Index = 1, Size + BufferExtra do
			Samples[Index] = 0
		end
	end

	const function EndFrame(Time: number)
		const Whole, Fraction = FixedTime(Time)
		Available += Whole
		Offset = Fraction
	end

	const function AddDelta(Time: number, Delta: number)
		const Whole, Fraction = FixedTime(Time)
		const Fixed = (Whole * FracShift + Fraction // Pow32) % Pow32
		const Position = Available + bit32.rshift(Fixed, 20) + 1

		const Phase = bit32.rshift(Fixed, 15) % 0x20
		const Interp = bit32.band(Fixed, DeltaUnit - 1)
		const Delta2 = ArithmeticShift(Delta * Interp, DeltaBits)
		const Delta1 = Delta - Delta2

		const Forward = StepTable[Phase]
		const ForwardNext = StepTable[Phase + 1]
		for Tap = 1, 8 do
			const Index = Position + Tap - 1
			Samples[Index] = WrapInt32(Samples[Index] + WrapInt32(Forward[Tap] * Delta1 + ForwardNext[Tap] * Delta2))
		end

		const Reverse = StepTable[32 - Phase]
		const ReversePrevious = StepTable[31 - Phase]
		for Tap = 1, 8 do
			const Index = Position + 7 + Tap
			Samples[Index] = WrapInt32(Samples[Index] + WrapInt32(Reverse[9 - Tap] * Delta1 + ReversePrevious[9 - Tap] * Delta2))
		end
	end

	-- Reads up to Count samples into Output (int16 every Step bytes from Offset); returns the count read
	const function ReadSamples(Output: buffer, OutputOffset: number, Count: number, Step: number): number
		const ReadCount = math.min(Count, Available)
		if ReadCount == 0 then
			return 0
		end

		local Sum = Integrator
		local Position = OutputOffset
		for Index = 1, ReadCount do
			local Sample = ArithmeticShift(Sum, DeltaBits)
			Sum = WrapInt32(Sum + Samples[Index])

			-- Clamp exactly as the original: out of range values become (s >> 16) ^ 0x7FFF
			if Sample < -32768 or Sample > 32767 then
				Sample = WrapInt32(bit32.bxor(ArithmeticShift(Sample, 16) % Pow32, 0x7FFF))
			end
			buffer.writei16(Output, Position, Sample)
			Position += Step

			-- High-pass filter
			Sum = WrapInt32(Sum - Sample * 2 ^ (DeltaBits - BassShift))
		end
		Integrator = Sum

		-- Remove the samples read
		const Remain = Available + BufferExtra - ReadCount
		Available -= ReadCount
		table.move(Samples, ReadCount + 1, ReadCount + Remain, 1)
		for Index = Remain + 1, Remain + ReadCount do
			Samples[Index] = 0
		end

		return ReadCount
	end

	return {
		SetRates = SetRates,
		Clear = Clear,
		EndFrame = EndFrame,
		AddDelta = AddDelta,
		ReadSamples = ReadSamples,
	}
end

return NewBlipBuf
