--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Ntdec folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 41 then
		return require("./Caltron41")
	elseif Id == 63 then
		return require("./Bmc63")
	elseif Id == 112 then
		return require("./Mapper112")
	elseif Id == 174 then
		return require("./Mapper174")
	elseif Id == 193 then
		return require("./NtdecTc112")
	elseif Id == 221 then
		return require("./Mapper221")
	elseif Id == 290 then
		return require("./BmcNtd03")
	elseif Id == 298 then
		return require("./Tf1201")
	end

	return nil
end

return Resolve
