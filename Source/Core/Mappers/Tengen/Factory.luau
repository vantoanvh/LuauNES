--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Tengen folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 64 then
		return require("./Rambo1")
	elseif Id == 158 then
		return require("./Rambo1Mapper158")
	end

	return nil
end

return Resolve
