--!optimize 2

--[[
	Factory entry for MesenCE's Mappers/FDS folder: the Famicom Disk System (MapperFactory::FdsMapperID).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const FdsMapperId = 65535

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	if Info.MapperId == FdsMapperId then
		return require("./Fds")
	end
	return nil
end

return Resolve
