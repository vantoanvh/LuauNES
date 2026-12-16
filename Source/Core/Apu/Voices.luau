--!optimize 2

--[[
	The APU's audible channels as plain waveforms, for players that cannot stream samples: pitch, shape and
	loudness at the moment of the call, with the DMC left out.

	Levels come from the nonlinear mix of PcmMixer: channels of a group share the group's output by their part of
	its input.
]]

const Cartridge = require("@Core/Cartridge")
const ClockRates = require("@Core/ClockRates")
const NewNoise = require("./Noise")
const NewSquare = require("./Square")
const NewTriangle = require("./Triangle")

const DutyWidths = { [0] = 2, 4, 8, 4 }
const TriangleHeight = 15
const TriangleWeight = 2.7516713261
const NoiseWeight = 1.8493587125
-- Below this period the triangle is above hearing (games use it to mute the channel)
const MinTrianglePeriod = 2
-- The mix is multiplied by 4 into int16 samples
const OutputScale = 4 / 32768

const function ReportPulse(Report: Cartridge.ReportVoice, Pulse: NewSquare.Square, ClockRate: number, Volume: number, GroupLevel: number, GroupInput: number)
	const Level = if GroupInput > 0 then GroupLevel * Volume / GroupInput else 0

	Report("Pulse", ClockRate / (16 * (Pulse.GetPeriod() + 1)), DutyWidths[Pulse.GetDuty()], Level, Pulse.GetRestarts())
end

const function ReportVoices(Report: Cartridge.ReportVoice, Region: string, Square1: NewSquare.Square, Square2: NewSquare.Square, Triangle: NewTriangle.Triangle, Noise: NewNoise.Noise, DmcLevel: number)
	const ClockRate = ClockRates[Region]
	const Volume1 = if Square1.IsMuted() then 0 else Square1.GetVolume()
	const Volume2 = if Square2.IsMuted() then 0 else Square2.GetVolume()
	const PulseInput = Volume1 + Volume2
	const PulseLevel = (95.88 * 5000) / (8128 / PulseInput + 100) * OutputScale

	ReportPulse(Report, Square1, ClockRate, Volume1, PulseLevel, PulseInput)
	ReportPulse(Report, Square2, ClockRate, Volume2, PulseLevel, PulseInput)

	const TrianglePeriod = Triangle.GetPeriod()
	const TriangleInput = if Triangle.IsActive() and TrianglePeriod >= MinTrianglePeriod then TriangleHeight * TriangleWeight else 0
	const NoiseInput = Noise.GetVolume() * NoiseWeight
	const TndInput = TriangleInput + NoiseInput + DmcLevel
	const TndScale = if TndInput > 0 then (159.79 * 5000) / (22638 / TndInput + 100) * OutputScale / TndInput else 0

	Report("Triangle", ClockRate / (32 * (TrianglePeriod + 1)), 0, TriangleInput * TndScale, 0)
	Report(if Noise.GetMode() then "ShortNoise" else "LongNoise", ClockRate / Noise.GetPeriod(), 0, NoiseInput * TndScale, 0)
end

return ReportVoices
