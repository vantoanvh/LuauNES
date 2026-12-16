--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Codemasters folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 71 then
		return require("./Bf909x")
	elseif Id == 104 then
		return require("./GoldenFive")
	elseif Id == 232 then
		return require("./Bf9096")
	end

	return nil
end

return Resolve
