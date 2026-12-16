--!optimize 2
--!native

--[[
	Turns the console's audio log into PCM exactly as MesenCE's NesSoundMixer at 96 kHz (default volumes,
	no panning): the nonlinear APU mix plus expansion channels, times 4, into blip_buf at the CPU clock,
	read out at every audio block end.

	Any other sample rate runs the same band-limited synthesis at that rate, so players need no resampling
	stage (MesenCE always mixes at 96 kHz and resamples).

	Process returns the left channel as int16 little-endian samples.
	A mixer reset record starts over like MesenCE's NesSoundMixer::Reset: levels and output at 0, blip_buf cleared.
]]

const NewBlipBuf = require("./BlipBuf")
const ClockRates = require("./ClockRates")

const RecordSize = 16
const BlockEndChannel = 255
const MixerResetChannel = 254
const ChannelCount = 11

export type PcmMixer = {
	-- The samples and their size in bytes; the buffer is reused by the next call
	Process: (Log: buffer, Count: number) -> (buffer, number),
}

const function NewPcmMixer(Region: string, SampleRate: number): PcmMixer
	const MaxSamplesPerFrame = SampleRate // 60 * 4 * 2
	const Blip = NewBlipBuf(MaxSamplesPerFrame)
	Blip.SetRates(ClockRates[Region], SampleRate)
	Blip.Clear()

	const Levels: { number } = table.create(ChannelCount, 0)
	Levels[0] = 0
	const Output = buffer.create(MaxSamplesPerFrame * 2)
	local PreviousOutput = 0

	-- MesenCE's GetOutputVolume (double math, uint16 truncation of the APU groups, int16 result)
	const function GetOutputVolume(): number
		const SquareOutput = Levels[0] + Levels[1]
		const TndOutput = Levels[4] + 2.7516713261 * Levels[2] + 1.8493587125 * Levels[3]
		const SquareVolume = math.modf((95.88 * 5000.0) / (8128.0 / SquareOutput + 100.0))
		const TndVolume = math.modf((159.79 * 5000.0) / (22638.0 / TndOutput + 100.0))
		const Mixed = SquareVolume + TndVolume + Levels[5] * 20 + Levels[6] * 14 + Levels[9] * 20 + Levels[10] * 15 + Levels[7] * 5 + Levels[8]
		return (math.modf(Mixed) + 32768) % 65536 - 32768
	end

	-- Consumes Count log records; returns the samples produced and their size in bytes
	const function Process(Log: buffer, Count: number): (buffer, number)
		local SampleCount = 0
		local BlockStart = 0
		local BlockLength = -1
		local Record = 0
		while Record < Count do
			const Offset = Record * RecordSize
			const Cycle = buffer.readf64(Log, Offset)
			const Channel = buffer.readu8(Log, Offset + 8)

			if Channel == BlockEndChannel then
				-- A block header: finish the previous block of this call
				if BlockLength >= 0 then
					Blip.EndFrame(BlockLength)
					SampleCount += Blip.ReadSamples(Output, SampleCount * 2, MaxSamplesPerFrame - SampleCount, 2)
				end
				BlockStart = Cycle
				BlockLength = buffer.readi16(Log, Offset + 10)
				Record += 1
			elseif Channel == MixerResetChannel then
				if BlockLength >= 0 then
					Blip.EndFrame(BlockLength)
					SampleCount += Blip.ReadSamples(Output, SampleCount * 2, MaxSamplesPerFrame - SampleCount, 2)
					BlockLength = -1
				end
				Blip.Clear()
				for Index = 0, ChannelCount - 1 do
					Levels[Index] = 0
				end
				PreviousOutput = 0
				Record += 1
			else
				-- Apply every level change at this cycle, then add one step to blip_buf
				while Record < Count do
					const GroupOffset = Record * RecordSize
					const GroupChannel = buffer.readu8(Log, GroupOffset + 8)
					if GroupChannel >= MixerResetChannel or buffer.readf64(Log, GroupOffset) ~= Cycle then
						break
					end
					Levels[GroupChannel] = buffer.readi16(Log, GroupOffset + 10)
					Record += 1
				end

				const Current = (GetOutputVolume() * 4 + 32768) % 65536 - 32768
				Blip.AddDelta(Cycle - BlockStart, Current - PreviousOutput)
				PreviousOutput = Current
			end
		end

		if BlockLength >= 0 then
			Blip.EndFrame(BlockLength)
			SampleCount += Blip.ReadSamples(Output, SampleCount * 2, MaxSamplesPerFrame - SampleCount, 2)
		end
		return Output, SampleCount * 2
	end

	return {
		Process = Process,
	}
end

return NewPcmMixer
