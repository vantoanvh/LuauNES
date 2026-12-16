--!optimize 2

--[[
	Plays a console's sound through Roblox's audio graph: exactly, by streaming samples, where AudioStreamWriter
	works; elsewhere as an approximation from looped waveforms (LoopAudio), which needs the waveform file.

	Design Notes
		AudioStreamWriter only works in Studio, outside Team Create (December 2026). It is usable once it offers
		buffer space, which takes a moment after it is wired, so the choice is made on every frame: loops play
		until then, and published games will stream by themselves once Roblox allows it.
]]

const Nes = require("@Core/Console")
const NewLoopAudio = require("@self/LoopAudio")
const NewStreamAudio = require("@self/StreamAudio")

export type Audio = {
	-- The end of the sound's chain, to change its volume or to wire it somewhere else
	Output: AudioFader,
	-- Plays the sound of the console's last frame; call once after every RunFrame
	Play: () -> (),
	-- Play in two halves, for a player that emulates in a parallel phase (Player's Parallel option).
	-- Capture: the sound of the console's last frame; call after every RunFrame, even in a parallel phase.
	Capture: () -> (),
	-- Present: plays the captured sound; main thread only, once after the frames captured since the last Present
	Present: () -> (),
	-- How fast the console should run compared to real time to keep the sound from running dry
	GetSpeed: () -> number,
	Destroy: () -> (),
}

const function Connect(Source: Instance, Target: Instance)
	const Connection = Instance.new("Wire")
	Connection.SourceInstance = Source
	Connection.TargetInstance = Target
	Connection.Parent = Source
end

-- Parent: where the audio instances go, such as SoundService. WaveformAsset: the asset id of the uploaded
-- NesWaveforms.wav (Tools/MakeWaveforms.luau); without it there is no sound where streaming does not work.
-- LoopsOnly: never streams, to hear in Studio what a published game sounds like.
const function NewAudio(Console: Nes.Console, Parent: Instance, WaveformAsset: string?, LoopsOnly: boolean?): Audio
	const Output = Instance.new("AudioFader")
	Output.Name = "NesAudio"
	const Device = Instance.new("AudioDeviceOutput")
	Device.Parent = Output
	Connect(Output, Device)
	Output.Parent = Parent

	const function NewPlayer(): AudioPlayer
		const Player = Instance.new("AudioPlayer")
		Player.Parent = Output
		Connect(Player, Output)

		return Player
	end

	const function NewWriter(): AudioStreamWriter
		const Writer = Instance.new("AudioStreamWriter")
		Writer.Layout = Enum.AudioChannelLayout.Stereo
		Writer.WindowSize = Enum.AudioWindowSize.Large
		Writer.Parent = Output
		Connect(Writer, Output)

		return Writer
	end

	local Stream: NewStreamAudio.StreamAudio? = nil

	if not LoopsOnly then
		const HasWriter, Writer = pcall(NewWriter)
		Stream = if HasWriter then NewStreamAudio(Console, Writer) else nil
	end

	const Loops = if WaveformAsset then NewLoopAudio(Console, WaveformAsset, NewPlayer) else nil

	-- Whether the frames being captured are streamed; Present decides for the next ones
	local Streaming = false

	const function Capture()
		if Streaming and Stream then
			Stream.Capture()
		else
			Console.DropAudio()
		end
	end

	const function Present()
		if Streaming and Stream then
			if Loops then
				Loops.Mute()
			end

			Stream.Flush()
		elseif Loops then
			Loops.Play()
		end

		Streaming = Stream ~= nil and Stream.IsReady()
	end

	const function Play()
		Streaming = Stream ~= nil and Stream.IsReady()
		Capture()
		Present()
	end

	const function GetSpeed(): number
		return if Stream and Stream.IsReady() then Stream.GetSpeed() else 1
	end

	const function Destroy()
		Output:Destroy()
	end

	return {
		Output = Output,
		Play = Play,
		Capture = Capture,
		Present = Present,
		GetSpeed = GetSpeed,
		Destroy = Destroy,
	}
end

return NewAudio
