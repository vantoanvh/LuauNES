--!optimize 2

--[[
	Approximates a console's sound where samples cannot be streamed: one AudioPlayer per sound channel loops the
	channel's waveform from the uploaded waveform file (layout in Waveforms), and follows the channel's pitch
	and loudness once per frame.

	Not heard: the DMC, and expansion chips other than the MMC5's and VRC6's and the Sunsoft 5B (see
	Console.ReportVoices); changes within a frame.

	Design Notes
		A channel keeps its region while the playback speed stays within MinSpeed and MaxSpeed, so a vibrato
		around the border of two regions does not restart the loop on every swing.
		Silent channels keep looping at volume 0, which costs no property changes.
]]

const Nes = require("@Core/Console")
const Waveforms = require("./Waveforms")

const MinSpeed = 0.6
const MaxSpeed = 1.6

type Voice = {
	Player: AudioPlayer,
	Region: Waveforms.Region?,
	Speed: number,
	Volume: number,
	Restarts: number,
}

export type LoopAudio = {
	Play: () -> (),
	Mute: () -> (),
}

-- The region whose pitch is the closest to Frequency, in octaves
const function FindRegion(Waveform: string, Width: number, Frequency: number): Waveforms.Region
	const Regions = Waveforms.GetRegions(Waveform, Width)
	local Nearest = Regions[1]

	for _, Region in Regions do
		-- Past the geometric mean of the two pitches
		if Frequency * Frequency > Nearest.Frequency * Region.Frequency then
			Nearest = Region
		end
	end

	return Nearest
end

-- Asset: the uploaded waveform file; NewPlayer returns a wired AudioPlayer
const function NewLoopAudio(Console: Nes.Console, Asset: string, NewPlayer: () -> AudioPlayer): LoopAudio
	const Voices: { Voice } = {}
	local VoiceCount = 0

	const function AddVoice(): Voice
		const Player = NewPlayer()
		Player.Asset = Asset
		Player.Looping = true
		Player.Volume = 0
		const Voice = {
			Player = Player,
			Region = nil :: Waveforms.Region?,
			Speed = 1,
			Volume = 0,
			Restarts = 0,
		}
		table.insert(Voices, Voice)

		return Voice
	end

	const function SetVolume(Voice: Voice, Volume: number)
		if Voice.Volume ~= Volume then
			Voice.Volume = Volume
			Voice.Player.Volume = Volume
		end
	end

	const function StartRegion(Voice: Voice, Region: Waveforms.Region)
		const Player = Voice.Player
		const Start = Region.Start / Waveforms.SampleRate

		if Voice.Region ~= Region then
			Player.LoopRegion = NumberRange.new(Start, Start + Region.Length / Waveforms.SampleRate)
			Voice.Region = Region
		end

		Player.TimePosition = Start

		if not Player.IsPlaying then
			Player:Play()
		end
	end

	const function ReportVoice(Waveform: string, Frequency: number, Width: number, Level: number, Restarts: number)
		VoiceCount += 1
		const Voice = Voices[VoiceCount] or AddVoice()

		if Level == 0 then
			SetVolume(Voice, 0)
			return
		end

		const Current = Voice.Region
		const CurrentSpeed = if Current then Frequency / Current.Frequency else 0
		const KeepsRegion = Current and Current.Waveform == Waveform and Current.Width == Width and CurrentSpeed >= MinSpeed and CurrentSpeed <= MaxSpeed
		const Region = if KeepsRegion then Current :: Waveforms.Region else FindRegion(Waveform, Width, Frequency)
		const Speed = Frequency / Region.Frequency

		if Voice.Speed ~= Speed then
			Voice.Speed = Speed
			Voice.Player.PlaybackSpeed = Speed
		end

		if Region ~= Current or Voice.Restarts ~= Restarts or not Voice.Player.IsPlaying then
			Voice.Restarts = Restarts
			StartRegion(Voice, Region)
		end

		SetVolume(Voice, Level / Waveforms.Height)
	end

	const function Play()
		VoiceCount = 0
		Console.ReportVoices(ReportVoice)
	end

	const function Mute()
		for _, Voice in Voices do
			SetVolume(Voice, 0)
		end
	end

	return {
		Play = Play,
		Mute = Mute,
	}
end

return NewLoopAudio
