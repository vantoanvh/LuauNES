--!optimize 2

--[[
	Builds a movie (docs/movie-format.md) of random input for the given devices (default: a standard
	controller on each port). Each record holds a random value for 1-16 polls before changing: controller
	buttons, Four Score buttons per player, Zapper aim (sometimes off-screen) and trigger, Arkanoid movement
	(mostly small, sometimes past the paddle's range) and button. Rows can carry system actions (reset,
	power cycle). The ROM hash field is left zero (neither the oracle nor the core checks it).
]]

const Filler = require("./Assembler").Filler

const HeaderSize = 36
const DeviceIds = { None = 0, Controller = 1, Zapper = 2, Arkanoid = 3, FourScore = 4 }
const RecordSizes = { [0] = 0, 1, 3, 3, 4 }

export type Options = {
	-- Port 1, port 2 and expansion port devices (missing: "None"); default two controllers
	Devices: { string }?,
	-- System byte (bit 0 reset, bit 1 power cycle) of chosen rows
	SystemRows: { [number]: number }?,
}

const function MakeInputMovie(Seed: number, RowCount: number, Options: Options?): buffer
	const Devices = if Options and Options.Devices then Options.Devices else { "Controller", "Controller" }
	const SystemRows = if Options and Options.SystemRows then Options.SystemRows else {}
	const Ids: { number } = {}
	local RowSize = 1
	for Slot = 1, 3 do
		Ids[Slot] = DeviceIds[Devices[Slot] or "None"] or error(`unknown movie device {Devices[Slot]}`)
		RowSize += RecordSizes[Ids[Slot]]
	end

	const Movie = buffer.create(HeaderSize + RowCount * RowSize)
	buffer.writestring(Movie, 0, "NESM")
	buffer.writeu8(Movie, 4, 1)
	buffer.writeu8(Movie, 6, Ids[1])
	buffer.writeu8(Movie, 7, Ids[2])
	buffer.writeu8(Movie, 8, Ids[3])
	buffer.writeu32(Movie, 12, RowCount)

	local Draw = 0
	const function Random(): number
		Draw += 1
		return Filler(Draw, Seed)
	end

	-- Per slot: the record being held and the polls left
	const Held: { buffer } = {}
	const HoldLeft = { 0, 0, 0 }
	for Slot = 1, 3 do
		Held[Slot] = buffer.create(RecordSizes[Ids[Slot]])
	end

	const function NewRecord(Id: number, Record: buffer)
		if Id == DeviceIds.Controller then
			buffer.writeu8(Record, 0, Random())
		elseif Id == DeviceIds.FourScore then
			for Player = 0, 3 do
				buffer.writeu8(Record, Player, Random())
			end
		elseif Id == DeviceIds.Zapper then
			buffer.writeu8(Record, 0, Random())
			-- Y 0-255: 240-255 aims off-screen
			buffer.writeu8(Record, 1, Random())
			buffer.writeu8(Record, 2, Random() % 2)
		elseif Id == DeviceIds.Arkanoid then
			const Movement = if Random() < 32 then Random() * 2 - 256 else Random() % 41 - 20
			buffer.writei16(Record, 0, Movement)
			buffer.writeu8(Record, 2, Random() % 2)
		end
	end

	for Row = 0, RowCount - 1 do
		local Offset = HeaderSize + Row * RowSize
		buffer.writeu8(Movie, Offset, SystemRows[Row] or 0)
		Offset += 1
		for Slot = 1, 3 do
			const Size = RecordSizes[Ids[Slot]]
			if Size > 0 then
				if HoldLeft[Slot] == 0 then
					NewRecord(Ids[Slot], Held[Slot])
					HoldLeft[Slot] = Random() % 16 + 1
				end
				HoldLeft[Slot] -= 1
				buffer.copy(Movie, Offset, Held[Slot])
				Offset += Size
			end
		end
	end

	return Movie
end

return MakeInputMovie
