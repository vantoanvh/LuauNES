--!optimize 2

--[[
	Factory entry for MesenCE's Mappers/NSF folder: the NSF/NSFe player (MapperFactory::NsfMapperID).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const NsfMapperId = 65534

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	if Info.MapperId == NsfMapperId then
		return require("./Nsf")
	end
	return nil
end

return Resolve
