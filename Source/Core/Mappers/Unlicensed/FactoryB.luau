--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Unlicensed folder (part B) (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const UnifBoards = require("@Core/UnifBoards")

const Boards = UnifBoards.Boards

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 15 then
		return require("./Mapper15")
	elseif Id == 38 then
		return require("./UnlPci556")
	elseif Id == 39 then
		return require("./Mapper39")
	elseif Id == 42 then
		return require("./Mapper42")
	elseif Id == 43 then
		return require("./Mapper43")
	elseif Id == 50 then
		return require("./Mapper50")
	elseif Id == 53 then
		return require("./Supervision")
	elseif Id == 54 or Id == 201 then
		return require("./NovelDiamond")
	elseif Id == 57 then
		return require("./Mapper57")
	elseif Id == 58 then
		return require("./Mapper58")
	elseif Id == 59 then
		return require("./UnlD1038")
	elseif Id == 60 then
		return require("./Mapper60")
	elseif Id == 62 then
		return require("./Mapper62")
	elseif Id == 79 or Id == 146 then
		return require("./Nina03_06")
	elseif Id == 83 then
		return require("./Mapper83")
	elseif Id == 107 then
		return require("./Mapper107")
	elseif Id == 113 then
		return require("./Nina03_06Multicart")
	elseif Id == 116 then
		return require("./Mapper116")
	elseif Id == 117 then
		return require("./Mapper117")
	elseif Id == 120 then
		return require("./Mapper120")
	elseif Id == 163 then
		return require("./Nanjing")
	elseif Id == 166 or Id == 167 then
		return require("./Subor166")
	elseif Id == 168 then
		return require("./Racermate")
	elseif Id == 170 then
		return require("./Mapper170")
	elseif Id == 200 then
		return require("./Mapper200")
	elseif Id == 202 then
		return require("./Mapper202")
	elseif Id == 203 then
		return require("./Mapper203")
	elseif Id == 204 then
		return require("./Mapper204")
	elseif Id == 212 then
		return require("./Mapper212")
	elseif Id == 213 then
		return require("./Mapper213")
	elseif Id == 214 then
		return require("./Mapper214")
	elseif Id == 216 then
		return require("./Mapper216")
	elseif Id == 222 then
		return require("./Mapper222")
	elseif Id == 225 then
		return require("./Mapper225")
	elseif Id == 226 then
		return require("./Mapper226")
	elseif Id == 227 then
		return require("./Mapper227")
	elseif Id == 229 then
		return require("./Mapper229")
	elseif Id == 230 then
		return require("./Mapper230")
	elseif Id == 231 then
		return require("./Mapper231")
	elseif Id == 233 then
		return require("./Mapper233")
	elseif Id == 234 then
		return require("./Mapper234")
	elseif Id == 240 then
		return require("./Mapper240")
	elseif Id == 241 then
		return require("./Mapper241")
	elseif Id == 244 then
		return require("./Mapper244")
	elseif Id == 246 then
		return require("./Mapper246")
	elseif Id == 264 then
		return require("./Yoko")
	elseif Id == 265 then
		return require("./T262")
	elseif Id == 328 then
		return require("./Rt01")
	elseif Id == 332 then
		return require("./Super40in1Ws")
	elseif Id == 487 then
		return require("./Mapper487")
	elseif Id == 529 then
		return require("./T230")
	elseif Id == Boards.Unl255in1 then
		return require("./Unl255in1")
	elseif Id == Boards.UnlPuzzle then
		return require("./UnlPuzzle")
	end

	return nil
end

return Resolve
