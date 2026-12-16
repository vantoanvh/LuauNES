--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Whirlwind folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 40 then
		return require("./Mapper40")
	elseif Id == 125 then
		return require("./Lh32")
	elseif Id == 304 then
		return require("./Smb2j")
	elseif Id == 309 then
		return require("./Lh51")
	elseif Id == 522 then
		return require("./Lh10")
	end

	return nil
end

return Resolve
