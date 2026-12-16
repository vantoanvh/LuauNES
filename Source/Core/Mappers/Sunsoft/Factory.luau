--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Sunsoft folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 67 then
		return require("./Sunsoft3")
	elseif Id == 68 then
		return require("./Sunsoft4")
	elseif Id == 89 then
		return require("./Sunsoft89")
	elseif Id == 93 then
		return require("./Sunsoft93")
	elseif Id == 184 then
		return require("./Sunsoft184")
	elseif Id == 69 then
		return require("./SunsoftFme7")
	end

	return nil
end

return Resolve
