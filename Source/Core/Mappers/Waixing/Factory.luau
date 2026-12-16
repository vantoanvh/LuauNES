--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Waixing folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 162 then
		return require("./Waixing162")
	elseif Id == 164 then
		return require("./Waixing164")
	elseif Id == 176 then
		return require("./Fk23C")
	elseif Id == 178 then
		return require("./Waixing178")
	elseif Id == 242 then
		return require("./Mapper242")
	elseif Id == 252 then
		return require("./Waixing252")
	elseif Id == 253 then
		return require("./Mapper253")
	elseif Id == 286 then
		return require("./Bs5")
	end

	return nil
end

return Resolve
