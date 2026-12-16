--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Unlicensed folder (part A) (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const UnifBoards = require("@Core/UnifBoards")

const Boards = UnifBoards.Boards

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 6 or Id == 8 or Id == 17 then
		return require("./FrontFareast")
	elseif Id == 11 or Id == 144 then
		return require("./ColorDreams")
	elseif Id == 46 then
		return require("./ColorDreams46")
	elseif Id == 51 then
		return require("./Bmc51")
	elseif Id == 103 then
		return require("./Mapper103")
	elseif Id == 106 then
		return require("./Mapper106")
	elseif Id == 108 then
		return require("./Bb")
	elseif Id == 156 then
		return require("./DaouInfosys")
	elseif Id == 177 then
		return require("./Henggedianzi177")
	elseif Id == 179 then
		return require("./Henggedianzi179")
	elseif Id == 190 then
		return require("./MagicKidGooGoo")
	elseif Id == 228 then
		return require("./ActionEnterprises")
	elseif Id == 235 then
		return require("./Bmc235")
	elseif Id == 236 then
		return require("./Bmc70in1")
	elseif Id == 255 then
		return require("./Bmc255")
	elseif Id == 261 then
		return require("./Bmc810544CA1")
	elseif Id == 266 then
		return require("./CityFighter")
	elseif Id == 274 then
		return require("./Bmc80013B")
	elseif Id == 283 then
		return require("./Gs2004")
	elseif Id == 285 then
		return require("./A65As")
	elseif Id == 288 then
		return require("./Gkcx1")
	elseif Id == 289 then
		return require("./Bmc60311C")
	elseif Id == 300 then
		return require("./Bmc190in1")
	elseif Id == 301 then
		return require("./Bmc8157")
	elseif Id == 314 then
		return require("./Bmc64in1NoRepeat")
	elseif Id == 319 then
		return require("./Hp898f")
	elseif Id == 320 then
		return require("./Bmc830425C4391T")
	elseif Id == 329 then
		return require("./Edu2000")
	elseif Id == 331 then
		return require("./Bmc12in1")
	elseif Id == 336 then
		return require("./BmcK3046")
	elseif Id == 349 then
		return require("./BmcG146")
	elseif Id == 518 then
		return require("./Dance2000")
	elseif Id == 519 then
		return require("./Eh8813A")
	elseif Id == 521 then
		return require("./DreamTech01")
	elseif Id == 530 then
		return require("./Ax5705")
	elseif Id == Boards.Ac08 then
		return require("./Ac08")
	elseif Id == Boards.Cc21 then
		return require("./Cc21")
	elseif Id == Boards.Ghostbusters63in1 then
		return require("./Ghostbusters63in1")
	elseif Id == Boards.Gs2013 then
		return require("./Gs2013")
	elseif Id == Boards.Malee then
		return require("./Malee")
	end

	return nil
end

return Resolve
