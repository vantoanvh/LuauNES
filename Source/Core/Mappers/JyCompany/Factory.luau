--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/JyCompany folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 35 then
		return require("./Mapper35")
	elseif Id == 90 or Id == 209 or Id == 211 then
		return require("./JyCompany")
	elseif Id == 91 then
		return require("./Mapper91")
	end

	return nil
end

return Resolve
