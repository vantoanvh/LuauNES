--!optimize 2

--[[
	Parses the project movie format (docs/movie-format.md) into a view over the original buffer.

	Invariants
		Rows are fixed-size: one system byte, then the port 1, port 2 and expansion records.
]]

const HeaderSize = 36
const Magic = "NESM"
const Version = 1

const RecordSizes = {
	[0] = 0,
	[1] = 1,
	[2] = 3,
	[3] = 3,
	[4] = 4,
}

export type Movie = {
	Data: buffer,
	Region: number,
	Port1: number,
	Port2: number,
	Expansion: number,
	RomSha1: string,
	RowCount: number,
	RowSize: number,
	Port1Offset: number,
	Port2Offset: number,
	ExpansionOffset: number,
}

const Devices = {
	None = 0,
	Controller = 1,
	Zapper = 2,
	Arkanoid = 3,
	FourScore = 4,
}

const function RecordSize(Device: number): number
	const Size = RecordSizes[Device]

	if Size == nil then
		error(`unknown movie device {Device}`)
	end

	return Size
end

const function Parse(Data: buffer): Movie
	if buffer.len(Data) < HeaderSize or buffer.readstring(Data, 0, 4) ~= Magic or buffer.readu8(Data, 4) ~= Version then
		error("not a version 1 movie")
	end

	const Port1 = buffer.readu8(Data, 6)
	const Port2 = buffer.readu8(Data, 7)
	const Expansion = buffer.readu8(Data, 8)
	const RowCount = buffer.readu32(Data, 12)
	const Port1Offset = 1
	const Port2Offset = Port1Offset + RecordSize(Port1)
	const ExpansionOffset = Port2Offset + RecordSize(Port2)
	const RowSize = ExpansionOffset + RecordSize(Expansion)

	if buffer.len(Data) ~= HeaderSize + RowSize * RowCount then
		error("movie size does not match its row count")
	end

	if Port1 == Devices.FourScore and Port2 ~= Devices.None then
		error("a Four Score on port 1 requires port 2 to be empty")
	end

	return {
		Data = Data,
		Region = buffer.readu8(Data, 5),
		Port1 = Port1,
		Port2 = Port2,
		Expansion = Expansion,
		RomSha1 = buffer.readstring(Data, 16, 20),
		RowCount = RowCount,
		RowSize = RowSize,
		Port1Offset = Port1Offset,
		Port2Offset = Port2Offset,
		ExpansionOffset = ExpansionOffset,
	}
end

-- Byte offset of a row in Data
const function RowOffset(Parsed: Movie, Row: number): number
	return HeaderSize + Row * Parsed.RowSize
end

return {
	HeaderSize = HeaderSize,
	SystemReset = 0x01,
	SystemPower = 0x02,
	Devices = Devices,
	RecordSize = RecordSize,
	Parse = Parse,
	RowOffset = RowOffset,
}
