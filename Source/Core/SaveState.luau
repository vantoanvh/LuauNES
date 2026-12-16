--!optimize 2

--[[
	The save state stream: numbers (f64) and memory blocks, written and read back in the same order.

	Design Notes
		Components serialize between frames, once the console has caught every lazily run part up to the CPU
		(the PPU, expansion audio). A state loads into a freshly built console of the same ROM and options:
		what that console derives from the ROM and options is not saved, and caches rebuilt from the loaded
		state are reset rather than saved. Mapper hooks and other leaf parts take the Write/Read closures;
		parts that hold memory take the writer or reader for its blocks.
]]

export type Writer = {
	Write: (Value: number) -> (),
	WriteBlock: (Source: buffer, Offset: number, Size: number) -> (),
	-- The state written so far
	Finish: () -> buffer,
}

export type Reader = {
	Read: () -> number,
	ReadBlock: (Target: buffer, Offset: number, Size: number) -> (),
	-- Errors unless the whole state was read
	Finish: () -> (),
}

const function NewWriter(): Writer
	local Stream = buffer.create(0x10000)
	local Size = 0

	const function Reserve(Count: number)
		if Size + Count > buffer.len(Stream) then
			const Grown = buffer.create(math.max(buffer.len(Stream) * 2, Size + Count))
			buffer.copy(Grown, 0, Stream, 0, Size)
			Stream = Grown
		end
	end

	const function Write(Value: number)
		Reserve(8)
		buffer.writef64(Stream, Size, Value)
		Size += 8
	end

	const function WriteBlock(Source: buffer, Offset: number, Count: number)
		Reserve(Count)
		buffer.copy(Stream, Size, Source, Offset, Count)
		Size += Count
	end

	const function Finish(): buffer
		const State = buffer.create(Size)
		buffer.copy(State, 0, Stream, 0, Size)
		return State
	end

	return {
		Write = Write,
		WriteBlock = WriteBlock,
		Finish = Finish,
	}
end

const function NewReader(State: buffer): Reader
	local Position = 0

	const function Read(): number
		const Value = buffer.readf64(State, Position)
		Position += 8
		return Value
	end

	const function ReadBlock(Target: buffer, Offset: number, Count: number)
		buffer.copy(Target, Offset, State, Position, Count)
		Position += Count
	end

	const function Finish()
		if Position ~= buffer.len(State) then
			error(`save state size mismatch: read {Position} of {buffer.len(State)} bytes`)
		end
	end

	return {
		Read = Read,
		ReadBlock = ReadBlock,
		Finish = Finish,
	}
end

return {
	NewWriter = NewWriter,
	NewReader = NewReader,
}
