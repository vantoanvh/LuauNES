--!optimize 2

--[[
	MesenCE game database lookup by PRG+CHR CRC32 (rows from Generated/GameDatabaseData).
	Values follow MesenCE's GameDatabase parsing: sizes in bytes ("b<n>" is bytes, otherwise KB),
	empty numeric fields read as 0, empty strings stay empty.
]]

const Data = require("@Core/Generated/GameDatabaseData")

export type Entry = {
	System: string,
	Board: string,
	Chip: string,
	MapperId: number,
	PrgRomSize: number,
	ChrRomSize: number,
	ChrRamSize: number,
	WorkRamSize: number,
	SaveRamSize: number,
	HasBattery: boolean,
	Mirroring: string,
	InputType: number,
	BusConflicts: string,
	SubMapper: string,
	VsType: number,
	PpuModel: number,
}

const function ToInt(Value: string): number
	return tonumber(Value) or 0
end

const function ToSize(Value: string): number
	if Value == "" then
		return 0
	elseif string.sub(Value, 1, 1) == "b" then
		return tonumber(string.sub(Value, 2)) or 0
	end
	return (tonumber(Value) or 0) * 1024
end

const function Find(Crc: number): Entry?
	const Key = `\n{string.format("%08X", Crc)},`
	const Start = string.find(Data, Key, 1, true)
	if Start == nil then
		return nil
	end

	const LineEnd = string.find(Data, "\n", Start + 1, true) :: number
	const Line = string.sub(Data, Start + #Key, LineEnd - 1)
	const Fields: { string } = {}
	for Field in string.gmatch(`{Line},`, "([^,]*),") do
		table.insert(Fields, Field)
	end

	return {
		System = Fields[1],
		Board = Fields[2],
		Chip = Fields[3],
		MapperId = ToInt(Fields[4]),
		PrgRomSize = ToSize(Fields[5]),
		ChrRomSize = ToSize(Fields[6]),
		ChrRamSize = ToSize(Fields[7]),
		WorkRamSize = ToSize(Fields[8]),
		SaveRamSize = ToSize(Fields[9]),
		HasBattery = ToInt(Fields[10]) ~= 0,
		Mirroring = Fields[11],
		InputType = ToInt(Fields[12]),
		BusConflicts = Fields[13],
		SubMapper = Fields[14],
		VsType = ToInt(Fields[15] or ""),
		PpuModel = ToInt(Fields[16] or ""),
	}
end

return Find
