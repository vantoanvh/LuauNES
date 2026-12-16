--!optimize 2

--[[
	Builds a binary movie from a text movie script (format in docs/movie-format.md).

	Usage: lute run Tools/MakeMovie.luau <script.txt> <out.nesm>
]]

const Crypto = require("@lute/crypto")
const Process = require("@lute/process")
const Fs = require("@lute/fs")

const Movie = require("@Core/Movie")

const ButtonBits = {
	["A"] = 0x01,
	["B"] = 0x02,
	["s"] = 0x04,
	["S"] = 0x08,
	["U"] = 0x10,
	["D"] = 0x20,
	["L"] = 0x40,
	["R"] = 0x80,
}

const RegionIds = {
	["auto"] = 0,
	["ntsc"] = 1,
	["pal"] = 2,
	["dendy"] = 3,
}

const DeviceIds = {
	["none"] = Movie.Devices.None,
	["controller"] = Movie.Devices.Controller,
	["zapper"] = Movie.Devices.Zapper,
	["arkanoid"] = Movie.Devices.Arkanoid,
	["fourscore"] = Movie.Devices.FourScore,
}

type Event = {
	Row: number,
	Target: string,
	State: string,
}

const function ReadFile(Path: string): string
	const Handle = Fs.open(Path, "r")
	const Contents = Fs.read(Handle)

	Fs.close(Handle)

	return Contents
end

const function ParseButtons(State: string): number
	if State == "." then
		return 0
	end

	local Mask = 0

	for Index = 1, #State do
		const Letter = string.sub(State, Index, Index)
		const Bit = ButtonBits[Letter]

		if Bit == nil then
			error(`unknown button '{Letter}' in '{State}' (use A B s S U D L R or .)`)
		end

		Mask = bit32.bor(Mask, Bit)
	end

	return Mask
end

const function ParseNumbers(State: string, Count: number): { number }
	const Numbers: { number } = {}

	for Part in string.gmatch(State, "[^,]+") do
		table.insert(Numbers, tonumber(Part) or error(`bad number '{Part}' in '{State}'`))
	end

	if #Numbers ~= Count then
		error(`expected {Count} comma-separated numbers in '{State}'`)
	end

	return Numbers
end

-- Writes one device record for a held state string at Offset
const function WriteRecord(Data: buffer, Offset: number, Device: number, Player: number, State: string)
	if Device == Movie.Devices.Controller then
		buffer.writeu8(Data, Offset, ParseButtons(State))
	elseif Device == Movie.Devices.FourScore then
		buffer.writeu8(Data, Offset + Player, ParseButtons(State))
	elseif Device == Movie.Devices.Zapper then
		const Numbers = ParseNumbers(State, 3)

		buffer.writeu8(Data, Offset, Numbers[1])
		buffer.writeu8(Data, Offset + 1, Numbers[2])
		buffer.writeu8(Data, Offset + 2, Numbers[3])
	elseif Device == Movie.Devices.Arkanoid then
		const Numbers = ParseNumbers(State, 2)

		buffer.writeu8(Data, Offset, Numbers[1])
		buffer.writeu8(Data, Offset + 1, Numbers[2])
	end
end

const Arguments = Process.args

if #Arguments < 3 then
	error("usage: lute run Tools/MakeMovie.luau <script.txt> <out.nesm>")
end

const ScriptPath = Arguments[2]
const OutputPath = Arguments[3]

local Region = RegionIds.auto
local RomPath: string? = nil
local RowCount: number? = nil
const Ports = { Movie.Devices.Controller, Movie.Devices.Controller, Movie.Devices.None }
const Events: { Event } = {}

for Line in string.gmatch(ReadFile(ScriptPath), "[^\r\n]+") do
	const Content = string.match(Line, "^%s*(.-)%s*$") :: string

	if Content == "" or string.sub(Content, 1, 1) == "#" then
		continue
	end

	const Words: { string } = {}

	for Word in string.gmatch(Content, "%S+") do
		table.insert(Words, Word)
	end

	const Keyword = Words[1]

	if Keyword == "region" then
		Region = RegionIds[Words[2]] or error(`unknown region '{Words[2]}'`)
	elseif Keyword == "rom" then
		RomPath = Words[2]
	elseif Keyword == "rows" then
		RowCount = tonumber(Words[2])
	elseif Keyword == "port1" or Keyword == "port2" or Keyword == "expansion" then
		const Device = DeviceIds[Words[2]] or error(`unknown device '{Words[2]}'`)
		const Slot = if Keyword == "port1" then 1 elseif Keyword == "port2" then 2 else 3

		Ports[Slot] = Device
	elseif tonumber(Keyword) then
		table.insert(Events, { Row = tonumber(Keyword) :: number, Target = Words[2], State = Words[3] or "" })
	else
		error(`unknown line '{Content}'`)
	end
end

if RomPath == nil or RowCount == nil then
	error("script needs 'rom <path>' and 'rows <count>' lines")
end

table.sort(Events, function(Left: Event, Right: Event): boolean
	return Left.Row < Right.Row
end)

const Port1Size = Movie.RecordSize(Ports[1])
const Port2Size = Movie.RecordSize(Ports[2])
const RowSize = 1 + Port1Size + Port2Size + Movie.RecordSize(Ports[3])
const Data = buffer.create(Movie.HeaderSize + RowSize * RowCount)
const RomDigest = Crypto.digest(Crypto.hash.sha1, ReadFile(RomPath))

buffer.writestring(Data, 0, "NESM")
buffer.writeu8(Data, 4, 1)
buffer.writeu8(Data, 5, Region)
buffer.writeu8(Data, 6, Ports[1])
buffer.writeu8(Data, 7, Ports[2])
buffer.writeu8(Data, 8, Ports[3])
buffer.writeu32(Data, 12, RowCount)
buffer.copy(Data, 16, RomDigest, 0, 20)

-- Held states per target; system actions are momentary
const Held: { [string]: string } = {}
const SlotOffsets = { 1, 1 + Port1Size, 1 + Port1Size + Port2Size }
local EventIndex = 1

for Row = 0, RowCount - 1 do
	const RowOffset = Movie.HeaderSize + Row * RowSize
	local System = 0

	while Events[EventIndex] and Events[EventIndex].Row == Row do
		const Event = Events[EventIndex]

		if Event.Target == "reset" then
			System = bit32.bor(System, Movie.SystemReset)
		elseif Event.Target == "power" then
			System = bit32.bor(System, Movie.SystemPower)
		else
			Held[Event.Target] = Event.State
		end

		EventIndex += 1
	end

	buffer.writeu8(Data, RowOffset, System)

	for Target, State in Held do
		if Target == "exp" then
			WriteRecord(Data, RowOffset + SlotOffsets[3], Ports[3], 0, State)

			continue
		end

		const Player = tonumber(string.match(Target, "^p(%d)$")) or error(`unknown target '{Target}' (use p1-p4, exp, reset or power)`)

		if Ports[1] == Movie.Devices.FourScore then
			WriteRecord(Data, RowOffset + SlotOffsets[1], Ports[1], Player - 1, State)
		elseif Player <= 2 then
			WriteRecord(Data, RowOffset + SlotOffsets[Player], Ports[Player], 0, State)
		else
			error(`target '{Target}' needs a Four Score on port 1`)
		end
	end
end

if Events[EventIndex] then
	error(`event at row {Events[EventIndex].Row} is past the last row`)
end

const Handle = Fs.open(OutputPath, "w")

Fs.write(Handle, buffer.tostring(Data))
Fs.close(Handle)
