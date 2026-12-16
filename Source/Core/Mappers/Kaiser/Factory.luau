--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Kaiser folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 56 or Id == 142 then
		return require("./Kaiser202")
	elseif Id == 171 then
		return require("./Kaiser7058")
	elseif Id == 175 then
		return require("./Kaiser7022")
	elseif Id == 302 then
		return require("./Kaiser7057")
	elseif Id == 303 then
		return require("./Kaiser7017")
	elseif Id == 305 then
		return require("./Kaiser7031")
	elseif Id == 306 then
		return require("./Kaiser7016")
	elseif Id == 307 then
		return require("./Kaiser7037")
	elseif Id == 312 then
		return require("./Kaiser7013B")
	elseif Id == 346 then
		return require("./Kaiser7012")
	end

	return nil
end

return Resolve
