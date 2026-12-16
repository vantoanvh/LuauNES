--!optimize 2
--!native

--[[
	Collects channel level changes the way MesenCE's NesSoundMixer does (deltas summed per channel per
	cycle within a 10000-cycle block) and logs them as level records when each block ends.

	Log record (16 bytes): f64 absolute CPU cycle, u8 channel, i16 level. Each block starts with a header
	record (channel 255) holding the block's start cycle and, in the level field, its length in cycles.
	Within a block, level records are ordered by cycle, then channel, matching the oracle's level stream.
	A mixer reset record (channel 254) marks MesenCE's NesSoundMixer::Reset (power on, reset, power cycle):
	levels restart at 0 and the consumer's mixer starts over.
]]

const ChannelCount = 11
const CycleLength = 10000
const RecordSize = 16
const BlockEndChannel = 255
const MixerResetChannel = 254

export type AudioLog = {
	AddDelta: (Channel: number, Time: number, Delta: number) -> (),
	EndBlock: (Time: number) -> (),
	Take: () -> (buffer, number),
	-- Drops pending level changes, restarts levels at 0 and logs a mixer reset record
	ResetMixer: () -> (),
	-- The levels and the current block's pending changes; records not yet taken are output, not state, and a
	-- load drops them
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function WrapInt16(Value: number): number
	return (Value + 32768) % 65536 - 32768
end

const function NewAudioLog(GetCycleCount: () -> number): AudioLog
	-- Summed deltas per (channel, cycle) within the block
	const ChannelDeltas = buffer.create(ChannelCount * CycleLength * 2)
	const StampUsed = buffer.create(CycleLength)
	const Stamps: { number } = {}
	const CurrentOutput: { number } = table.create(ChannelCount, 0)
	CurrentOutput[0] = 0

	local Log = buffer.create(RecordSize * 4096)
	local LogCount = 0

	const function AppendRecord(Cycle: number, Channel: number, Level: number)
		if (LogCount + 1) * RecordSize > buffer.len(Log) then
			const Grown = buffer.create(buffer.len(Log) * 2)
			buffer.copy(Grown, 0, Log, 0, LogCount * RecordSize)
			Log = Grown
		end
		const Offset = LogCount * RecordSize
		buffer.writef64(Log, Offset, Cycle)
		buffer.writeu8(Log, Offset + 8, Channel)
		buffer.writei16(Log, Offset + 10, Level)
		LogCount += 1
	end

	const function AddDelta(Channel: number, Time: number, Delta: number)
		if Delta == 0 then
			return
		end
		if buffer.readu8(StampUsed, Time) == 0 then
			buffer.writeu8(StampUsed, Time, 1)
			table.insert(Stamps, Time)
		end
		const Offset = (Channel * CycleLength + Time) * 2
		buffer.writei16(ChannelDeltas, Offset, WrapInt16(buffer.readi16(ChannelDeltas, Offset) + Delta))
	end

	-- MesenCE's NesSoundMixer::EndFrame for the block ending at Time cycles
	const function EndBlock(Time: number)
		table.sort(Stamps)
		const BlockStartCycle = GetCycleCount() - Time
		AppendRecord(BlockStartCycle, BlockEndChannel, Time)

		for _, Stamp in Stamps do
			for Channel = 0, ChannelCount - 1 do
				const Offset = (Channel * CycleLength + Stamp) * 2
				const Delta = buffer.readi16(ChannelDeltas, Offset)
				if Delta ~= 0 then
					const Level = WrapInt16(CurrentOutput[Channel] + Delta)
					CurrentOutput[Channel] = Level
					AppendRecord(BlockStartCycle + Stamp, Channel, Level)
					buffer.writei16(ChannelDeltas, Offset, 0)
				end
			end
			buffer.writeu8(StampUsed, Stamp, 0)
		end
		table.clear(Stamps)
	end

	-- Returns the records logged since the last call
	const function Take(): (buffer, number)
		const Count = LogCount
		LogCount = 0
		return Log, Count
	end

	const function ResetMixer()
		for _, Stamp in Stamps do
			for Channel = 0, ChannelCount - 1 do
				buffer.writei16(ChannelDeltas, (Channel * CycleLength + Stamp) * 2, 0)
			end
			buffer.writeu8(StampUsed, Stamp, 0)
		end
		table.clear(Stamps)
		for Channel = 0, ChannelCount - 1 do
			CurrentOutput[Channel] = 0
		end
		AppendRecord(GetCycleCount(), MixerResetChannel, 0)
	end

	const function Serialize(Write: (Value: number) -> ())
		for Channel = 0, ChannelCount - 1 do
			Write(CurrentOutput[Channel])
		end

		Write(#Stamps)
		for _, Stamp in Stamps do
			Write(Stamp)
			for Channel = 0, ChannelCount - 1 do
				Write(buffer.readi16(ChannelDeltas, (Channel * CycleLength + Stamp) * 2))
			end
		end
	end

	const function Deserialize(Read: () -> number)
		for _, Stamp in Stamps do
			for Channel = 0, ChannelCount - 1 do
				buffer.writei16(ChannelDeltas, (Channel * CycleLength + Stamp) * 2, 0)
			end
			buffer.writeu8(StampUsed, Stamp, 0)
		end
		table.clear(Stamps)

		for Channel = 0, ChannelCount - 1 do
			CurrentOutput[Channel] = Read()
		end

		for _ = 1, Read() do
			const Stamp = Read()
			table.insert(Stamps, Stamp)
			buffer.writeu8(StampUsed, Stamp, 1)
			for Channel = 0, ChannelCount - 1 do
				buffer.writei16(ChannelDeltas, (Channel * CycleLength + Stamp) * 2, Read())
			end
		end

		LogCount = 0
	end

	return {
		AddDelta = AddDelta,
		EndBlock = EndBlock,
		Take = Take,
		ResetMixer = ResetMixer,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewAudioLog
