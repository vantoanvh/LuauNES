--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Namco folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 76 then
		return require("./Namco108Mapper76")
	elseif Id == 88 then
		return require("./Namco108Mapper88")
	elseif Id == 95 then
		return require("./Namco108Mapper95")
	elseif Id == 154 then
		return require("./Namco108Mapper154")
	elseif Id == 206 then
		return require("./Namco108")
	elseif Id == 19 or Id == 210 then
		return require("./Namco163")
	end

	return nil
end

return Resolve
