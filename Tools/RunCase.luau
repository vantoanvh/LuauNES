--!optimize 2

--[[
	Runs the Luau core on a ROM and compares its per-frame video, audio-level and PCM hashes with a MesenCE
	manifest (an EPSM stream and the VS DualSystem sub console's streams too when the manifest has them).
	Returns the first mismatching frame of each stream ("video@12", "subpcm@3"), or raises when the console
	cannot be created.
]]

const Crypto = require("@lute/crypto")

const Nes = require("@Core")
const Manifest = require("./Manifest")
const NewPcmMixer = require("@Core/PcmMixer")
const BuildRgbaTable = require("@Core/Palette").BuildRgbaTable

const RecordSize = 16
const MixerResetChannel = 254
const PixelCount = 256 * 240
-- MesenCE's mixing rate
const SampleRate = 96000
const RgbaTable = BuildRgbaTable()

export type Options = {
	FileName: string?,
	Region: string?,
	Movie: buffer?,
	FdsBios: buffer?,
	StudyBoxBios: buffer?,
	EpsmAdpcmRom: buffer?,
	Frames: number,
	-- Compare video only (skip the audio streams)
	VideoOnly: boolean?,
	-- Also run the RGBA screen format and check it equals the index frame mapped through the palette
	CheckRgba: boolean?,
	-- After this frame, continue on a new console loaded from a save state of the running one (the audio
	-- hashers, like a frontend's mixer, carry on)
	SaveStateAt: number?,
}

const function Sha1(Data: buffer, Length: number): string
	const Digest = Crypto.digest(Crypto.hash.sha1, if Length == buffer.len(Data) then Data else buffer.readstring(Data, 0, Length))
	const Hex: { string } = {}

	for Index = 0, 19 do
		table.insert(Hex, string.format("%02X", buffer.readu8(Digest, Index)))
	end

	return table.concat(Hex)
end

-- One console's audio: its level stream (the oracle's records) and PCM hashes for a frame's audio log
const function NewAudioHasher(Region: string): (Log: buffer, Count: number) -> (string, string)
	const PcmMixer = NewPcmMixer(Region, SampleRate)
	const LevelStream = buffer.create(RecordSize * 65536)

	return function(Log: buffer, Count: number): (string, string)
		local LevelLength = 0

		for Record = 0, Count - 1 do
			const Offset = Record * RecordSize
			const Channel = buffer.readu8(Log, Offset + 8)

			if Channel < MixerResetChannel then
				const Cycle = buffer.readf64(Log, Offset)
				buffer.writeu32(LevelStream, LevelLength, Cycle % 0x100000000)
				buffer.writeu32(LevelStream, LevelLength + 4, Cycle // 0x100000000)
				buffer.writeu8(LevelStream, LevelLength + 8, Channel)
				buffer.writei16(LevelStream, LevelLength + 9, buffer.readi16(Log, Offset + 10))
				LevelLength += 11
			end
		end

		const Samples, SampleBytes = PcmMixer.Process(Log, Count)

		return Sha1(LevelStream, LevelLength), Sha1(Samples, SampleBytes)
	end
end

const function RunCase(Rom: buffer, Expected: Manifest.Manifest, Options: Options): { string }
	const ConsoleOptions = {
		FileName = Options.FileName,
		Region = Options.Region,
		Movie = Options.Movie,
		FdsBios = Options.FdsBios,
		StudyBoxBios = Options.StudyBoxBios,
		EpsmAdpcmRom = Options.EpsmAdpcmRom,
		ScreenFormat = "Indices",
	}
	local Console = Nes.New(Rom, ConsoleOptions)
	const RgbaConsole = if Options.CheckRgba
		then Nes.New(Rom, {
			FileName = Options.FileName,
			Region = Options.Region,
			Movie = Options.Movie,
			FdsBios = Options.FdsBios,
			StudyBoxBios = Options.StudyBoxBios,
			EpsmAdpcmRom = Options.EpsmAdpcmRom,
		})
		else nil
	const Rgba = buffer.create(PixelCount * 4)
	const HashAudio = NewAudioHasher(Console.Region)
	const HashSubAudio = NewAudioHasher(Console.Region)
	const Mismatches: { string } = {}
	const Found: { [string]: boolean } = {}

	const function Compare(Stream: string, Frame: number, Actual: string, Wanted: string?)
		if not Found[Stream] and Actual ~= Wanted then
			Found[Stream] = true
			table.insert(Mismatches, `{Stream}@{Frame - 1}`)
		end
	end

	for Frame = 1, Options.Frames do
		Console.RunFrame()
		const Want = Expected.Frames[Frame]
		const Sub = Console.Sub
		Compare("video", Frame, Sha1(Console.GetScreenBuffer(), PixelCount * 2), Want.Video)

		if RgbaConsole then
			RgbaConsole.RunFrame()
			RgbaConsole.TakeAudioLog()
			if const RgbaSub = RgbaConsole.Sub then
				RgbaSub.TakeAudioLog()
			end
			const Indices = Console.GetScreenBuffer()

			for Pixel = 0, PixelCount - 1 do
				buffer.writeu32(Rgba, Pixel * 4, buffer.readu32(RgbaTable, buffer.readu16(Indices, Pixel * 2) * 4))
			end

			Compare("rgba", Frame, buffer.tostring(Rgba), buffer.tostring(RgbaConsole.GetScreenBuffer()))
		end

		if not Options.VideoOnly and Want.Epsm then
			const Samples, SampleCount = Console.TakeEpsmSamples()
			Compare("epsm", Frame, Sha1(Samples, SampleCount * 4), Want.Epsm)
		end

		const Log, Count = Console.TakeAudioLog()

		if not Options.VideoOnly then
			const Level, Pcm = HashAudio(Log, Count)
			Compare("level", Frame, Level, Want.Level)
			Compare("pcm", Frame, Pcm, Want.Pcm)
		end

		-- A DualSystem manifest has the sub console's streams; a manifest without them fails a DualSystem run
		if Sub or Want.SubVideo then
			if not Sub then
				Compare("subvideo", Frame, "none", Want.SubVideo)
				continue
			end

			Compare("subvideo", Frame, Sha1(Sub.GetScreenBuffer(), PixelCount * 2), Want.SubVideo)
			const SubLog, SubCount = Sub.TakeAudioLog()

			if not Options.VideoOnly then
				const Level, Pcm = HashSubAudio(SubLog, SubCount)
				Compare("sublevel", Frame, Level, Want.SubLevel)
				Compare("subpcm", Frame, Pcm, Want.SubPcm)
			end
		end

		if Frame == Options.SaveStateAt then
			const State = Console.SaveState()
			Console = Nes.New(Rom, ConsoleOptions)
			Console.LoadState(State)
		end
	end

	return Mismatches
end

return RunCase
