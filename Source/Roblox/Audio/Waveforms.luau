--!optimize 2

--[[
	The layout of the waveform file that LoopAudio plays and Tools/MakeWaveforms.luau writes: one mono sound
	holding every waveform in a region of its own, which loops without a seam.

	Design Notes
		Tones: one region per octave, because a waveform's harmonics must stay below half the sample rate at the
		region's fastest playback and reach high enough at its slowest. Playback is within about half an octave
		of the region's pitch, far from PlaybackSpeed's limit of 20.
		Noise: one region per period of the NTSC noise channel and length of its shift register.
		Regions continue their loop for Margin samples on both sides, so that a loop point may be slightly off.
		This module runs in Studio and in lute, so it uses no Roblox types.
]]

const ClockRates = require("@Core/ClockRates")

const SampleRate = 48000
const Margin = 2048
const ToneLength = 8192
const OctaveCount = 9
-- Samples per cycle in the lowest octave (23.4 Hz)
const LongestCycle = 2048
const PulseWidths = 8
const NoisePeriods = { 4, 8, 16, 32, 64, 96, 128, 160, 202, 254, 380, 508, 762, 1016, 2034, 4068 }
const LongNoiseLength = 48000
-- The 93-step pattern of the short shift register repeats as often as fits in about this length
const ShortNoiseLength = 24000
const ShortPattern = 93

export type Region = {
	-- "Pulse", "Triangle", "Saw", "LongNoise" or "ShortNoise"
	Waveform: string,
	-- Pulse: the high part of a cycle in sixteenths; otherwise 0
	Width: number,
	-- At normal speed: cycles per second; for noise, shift register steps per second
	Frequency: number,
	-- The loop in samples
	Start: number,
	Length: number,
}

-- By waveform, then for pulses by width, from the lowest to the highest frequency
const Pulses: { { Region } } = {}
const Triangles: { Region } = {}
const Saws: { Region } = {}
const LongNoises: { Region } = {}
const ShortNoises: { Region } = {}
const Regions: { Region } = {}
local FileLength = 0

const function AddRegion(List: { Region }, Waveform: string, Width: number, Frequency: number, Length: number)
	const Region = {
		Waveform = Waveform,
		Width = Width,
		Frequency = Frequency,
		Start = FileLength + Margin,
		Length = Length,
	}

	table.insert(List, Region)
	table.insert(Regions, Region)
	FileLength += Length + Margin * 2
end

const function AddTone(List: { Region }, Waveform: string, Width: number)
	for Octave = 0, OctaveCount - 1 do
		AddRegion(List, Waveform, Width, SampleRate * 2 ^ Octave / LongestCycle, ToneLength)
	end
end

for Width = 1, PulseWidths do
	const List: { Region } = {}
	AddTone(List, "Pulse", Width)
	table.insert(Pulses, List)
end

AddTone(Triangles, "Triangle", 0)
AddTone(Saws, "Saw", 0)

for Index = #NoisePeriods, 1, -1 do
	const Frequency = ClockRates.Ntsc / NoisePeriods[Index]
	AddRegion(LongNoises, "LongNoise", 0, Frequency, LongNoiseLength)

	-- A whole number of patterns in a whole number of samples, which changes the pitch by a fraction of a cent
	const PatternLength = ShortPattern * SampleRate / Frequency
	const PatternCount = math.ceil(ShortNoiseLength / PatternLength)
	const Length = math.round(PatternCount * PatternLength)
	AddRegion(ShortNoises, "ShortNoise", 0, PatternCount * ShortPattern * SampleRate / Length, Length)
end

-- The regions of a waveform, from the lowest to the highest frequency
const function GetRegions(Waveform: string, Width: number): { Region }
	if Waveform == "Pulse" then
		return Pulses[Width]
	elseif Waveform == "Triangle" then
		return Triangles
	elseif Waveform == "Saw" then
		return Saws
	elseif Waveform == "LongNoise" then
		return LongNoises
	end

	return ShortNoises
end

return {
	SampleRate = SampleRate,
	Margin = Margin,
	FileLength = FileLength,
	-- The height of every waveform from its lowest to its highest level (before band limiting), where 2 is the full
	-- sample range
	Height = 0.8,
	Regions = Regions,
	GetRegions = GetRegions,
}
