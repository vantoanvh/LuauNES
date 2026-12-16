--!optimize 2

--[[
	Writes Build/NesWaveforms.wav, the sound that Source/Roblox/Audio/LoopAudio plays in published games. Upload
	it to Roblox and pass its asset id to NewAudio. Its layout is Source/Roblox/Audio/Waveforms.

	Tones are summed from the harmonics of their steps, so they are exactly periodic and free of aliasing;
	noise is the shift register's output through the mixer's band-limited synthesis.

	Usage: lute run Tools/MakeWaveforms.luau
]]

const Fs = require("@lute/fs")

const NewBlipBuf = require("@Core/BlipBuf")
const Waveforms = require("@Roblox/Audio/Waveforms")

const OutputFolder = "Build"
const OutputPath = `{OutputFolder}/NesWaveforms.wav`
const SampleRate = Waveforms.SampleRate
const Amplitude = Waveforms.Height * 32768
-- Regions play up to half an octave faster than recorded; harmonics above this would fold back
const HighestHarmonic = SampleRate / 2 / math.sqrt(2)
const HeaderSize = 44
const NoiseBlock = 2048

-- The levels (0-1) of the equal steps of one cycle
const function GetSteps(Waveform: string, Width: number): { number }
	const Steps: { number } = {}

	if Waveform == "Pulse" then
		for Index = 1, 16 do
			table.insert(Steps, if Index <= Width then 1 else 0)
		end
	elseif Waveform == "Triangle" then
		for Index = 0, 31 do
			table.insert(Steps, math.abs(15.5 - Index) // 1 / 15)
		end
	else
		for Index = 0, 6 do
			table.insert(Steps, Index / 6)
		end
	end

	return Steps
end

-- One cycle of CycleLength samples, without its constant part
const function RenderCycle(Steps: { number }, CycleLength: number): { number }
	const Cycle = table.create(CycleLength, 0)
	const Harmonics = math.max(HighestHarmonic * CycleLength // SampleRate, 1)

	for Harmonic = 1, Harmonics do
		local Cosine = 0
		local Sine = 0

		-- The Fourier integral of each step
		for Index, Level in Steps do
			const Start = math.tau * Harmonic * (Index - 1) / #Steps
			const End = math.tau * Harmonic * Index / #Steps
			Cosine += Level * (math.sin(End) - math.sin(Start))
			Sine += Level * (math.cos(Start) - math.cos(End))
		end

		for Index = 1, CycleLength do
			const Angle = math.tau * Harmonic * (Index - 1) / CycleLength
			Cycle[Index] += (Cosine * math.cos(Angle) + Sine * math.sin(Angle)) / (math.pi * Harmonic)
		end
	end

	return Cycle
end

const File = buffer.create(HeaderSize + Waveforms.FileLength * 2)

const function WriteSample(Position: number, Sample: number)
	buffer.writei16(File, HeaderSize + Position * 2, math.clamp(math.round(Sample), -32768, 32767))
end

const function WriteTone(Region: Waveforms.Region)
	const CycleLength = math.round(SampleRate / Region.Frequency)
	const Cycle = RenderCycle(GetSteps(Region.Waveform, Region.Width), CycleLength)

	for Index = -Waveforms.Margin, Region.Length + Waveforms.Margin - 1 do
		WriteSample(Region.Start + Index, Cycle[Index % CycleLength + 1] * Amplitude)
	end
end

const function WriteNoise(Region: Waveforms.Region)
	const FeedbackShift = if Region.Waveform == "ShortNoise" then 6 else 1
	const Blip = NewBlipBuf(NoiseBlock * 2)
	const Samples = buffer.create(NoiseBlock * 4)
	const StepsPerBlock = NoiseBlock * Region.Frequency // SampleRate
	const Last = Region.Length + Waveforms.Margin
	local Register = 1
	local Level = 0
	-- The first loop settles the high-pass filter and is replaced by the following ones
	local Position = -Region.Length - Waveforms.Margin

	Blip.SetRates(Region.Frequency, SampleRate)
	Blip.Clear()

	while Position < Last do
		for Step = 0, StepsPerBlock - 1 do
			Register = Register // 2 + bit32.bxor(Register, bit32.rshift(Register, FeedbackShift)) % 2 * 0x4000
			const NextLevel = if Register % 2 == 1 then 0 else math.round(Amplitude)

			if NextLevel ~= Level then
				Blip.AddDelta(Step, NextLevel - Level)
				Level = NextLevel
			end
		end

		Blip.EndFrame(StepsPerBlock)

		for Index = 0, Blip.ReadSamples(Samples, 0, NoiseBlock * 2, 2) - 1 do
			if Position >= -Waveforms.Margin and Position < Last then
				WriteSample(Region.Start + Position, buffer.readi16(Samples, Index * 2))
			end

			Position += 1
		end
	end
end

for _, Region in Waveforms.Regions do
	if Region.Waveform == "LongNoise" or Region.Waveform == "ShortNoise" then
		WriteNoise(Region)
	else
		WriteTone(Region)
	end
end

-- 16-bit mono PCM
buffer.writestring(File, 0, "RIFF")
buffer.writeu32(File, 4, buffer.len(File) - 8)
buffer.writestring(File, 8, "WAVEfmt ")
buffer.writeu32(File, 16, 16)
buffer.writeu16(File, 20, 1)
buffer.writeu16(File, 22, 1)
buffer.writeu32(File, 24, SampleRate)
buffer.writeu32(File, 28, SampleRate * 2)
buffer.writeu16(File, 32, 2)
buffer.writeu16(File, 34, 16)
buffer.writestring(File, 36, "data")
buffer.writeu32(File, 40, Waveforms.FileLength * 2)

if not Fs.exists(OutputFolder) then
	Fs.mkdir(OutputFolder)
end

const Handle = Fs.open(OutputPath, "w")
Fs.write(Handle, buffer.tostring(File))
Fs.close(Handle)
print(`{OutputPath}: {#Waveforms.Regions} regions, {Waveforms.FileLength // SampleRate} seconds`)
