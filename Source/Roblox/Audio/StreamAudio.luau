--!optimize 2

--[[
	Plays a console's exact sound through an AudioStreamWriter: the NES mix, plus the EPSM's stereo output and
	the StudyBox tape when the console has them.

	Design Notes
		The mixer synthesizes at the writer's 48 kHz. Write copies the block, so one block is
		reused for every call.
		GetSpeed keeps the writer's buffer near TargetFrames by running the console up to 0.5% faster or
		slower than real time. An empty buffer is refilled with silence first, so that one late frame does not
		leave the sound stuttering.
		The EPSM and the tape have their own sample rates: each frame's samples are stretched linearly over
		the frame's NES samples, which cover the same time.
]]

const Nes = require("@Core/Console")
const NewPcmMixer = require("@Core/PcmMixer")

const SampleRate = 48000
const BlockFrames = 256
const SampleSize = 4
-- 50 ms
const TargetFrames = 2400
const MaxSpeedChange = 0.005

export type StreamAudio = {
	-- Whether the writer has offered buffer space yet
	IsReady: () -> boolean,
	-- Mixes the console's last frame into a queue; safe in a parallel phase (no instance is touched)
	Capture: () -> (),
	-- Writes the queued sound to the writer; main thread only
	Flush: () -> (),
	-- Capture, then Flush
	Play: () -> (),
	GetSpeed: () -> number,
}

-- The value at Index of Count samples stretched over Length, from int16 samples Stride bytes apart
const function ReadStretched(Samples: buffer, Count: number, Stride: number, Offset: number, Index: number, Length: number): number
	const Position = Index * Count / Length
	const Whole = Position // 1
	const Current = buffer.readi16(Samples, Whole * Stride + Offset)
	const Next = buffer.readi16(Samples, math.min(Whole + 1, Count - 1) * Stride + Offset)

	return Current + (Next - Current) * (Position - Whole)
end

const function NewStreamAudio(Console: Nes.Console, Writer: AudioStreamWriter): StreamAudio
	const Mixer = NewPcmMixer(Console.Region, SampleRate)
	const Silence = buffer.create(BlockFrames * SampleSize)
	const Left = buffer.create(BlockFrames * SampleSize)
	const Right = buffer.create(BlockFrames * SampleSize)
	const SilentBlocks = { Silence, Silence }
	const Blocks = { Left, Right }
	local BlockPosition = 0
	-- Finished blocks waiting for Flush, as Left, Right pairs; spare blocks are reused (Write copies them)
	const Queue: { buffer } = {}
	const Spare: { buffer } = {}
	local QueueCount = 0
	-- The most free space seen: all of the writer's buffer
	local Capacity = 0

	const function GetBufferedFrames(): number
		const Space = Writer:Space()
		Capacity = math.max(Capacity, Space)

		return Capacity - Space
	end

	const function IsReady(): boolean
		if Capacity == 0 then
			Capacity = Writer:Space()
		end

		return Capacity > 0
	end

	const function TakeBlock(): buffer
		return table.remove(Spare) or buffer.create(BlockFrames * SampleSize)
	end

	-- Mixes the console's last frame into the queue. Touches no Roblox instance, so it may run in a parallel phase.
	const function Capture()
		const Log, RecordCount = Console.TakeAudioLog()
		const Samples, ByteCount = Mixer.Process(Log, RecordCount)
		const EpsmSamples, EpsmCount = Console.TakeEpsmSamples()
		const SampleCount = ByteCount // 2
		local TapeSamples: buffer? = nil
		local TapeCount = 0

		if const TakeTapeAudio = Console.TakeTapeAudio then
			TapeSamples, TapeCount = TakeTapeAudio()
		end

		for Index = 0, SampleCount - 1 do
			local LeftSample = buffer.readi16(Samples, Index * 2)

			if TapeSamples and TapeCount > 0 then
				LeftSample += ReadStretched(TapeSamples, TapeCount, 2, 0, Index, SampleCount)
			end

			local RightSample = LeftSample

			if EpsmCount > 0 then
				LeftSample += ReadStretched(EpsmSamples, EpsmCount, 4, 0, Index, SampleCount)
				RightSample += ReadStretched(EpsmSamples, EpsmCount, 4, 2, Index, SampleCount)
			end

			buffer.writef32(Left, BlockPosition * SampleSize, LeftSample / 32768)
			buffer.writef32(Right, BlockPosition * SampleSize, RightSample / 32768)
			BlockPosition += 1

			if BlockPosition == BlockFrames then
				const QueuedLeft = TakeBlock()
				const QueuedRight = TakeBlock()
				buffer.copy(QueuedLeft, 0, Left, 0, BlockFrames * SampleSize)
				buffer.copy(QueuedRight, 0, Right, 0, BlockFrames * SampleSize)
				Queue[QueueCount + 1] = QueuedLeft
				Queue[QueueCount + 2] = QueuedRight
				QueueCount += 2
				BlockPosition = 0
			end
		end
	end

	-- Writes the queued blocks to the writer; main thread only
	const function Flush()
		if GetBufferedFrames() < BlockFrames then
			for _ = 1, TargetFrames // BlockFrames do
				Writer:Write(SilentBlocks)
			end
		end

		for Index = 1, QueueCount, 2 do
			const QueuedLeft = Queue[Index]
			const QueuedRight = Queue[Index + 1]
			Blocks[1] = QueuedLeft
			Blocks[2] = QueuedRight
			Writer:Write(Blocks)
			table.insert(Spare, QueuedLeft)
			table.insert(Spare, QueuedRight)
			Queue[Index] = nil
			Queue[Index + 1] = nil
		end

		QueueCount = 0
	end

	const function Play()
		Capture()
		Flush()
	end

	const function GetSpeed(): number
		const Missing = (TargetFrames - GetBufferedFrames()) / TargetFrames

		return 1 + math.clamp(Missing, -1, 1) * MaxSpeedChange
	end

	return {
		IsReady = IsReady,
		Capture = Capture,
		Flush = Flush,
		Play = Play,
		GetSpeed = GetSpeed,
	}
end

return NewStreamAudio
