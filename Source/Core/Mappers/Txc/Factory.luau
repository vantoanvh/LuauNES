--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Txc folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 36 then
		return require("./Txc22000")
	elseif Id == 61 then
		return require("./Mapper61")
	elseif Id == 132 then
		return require("./Txc22211A")
	elseif Id == 172 then
		return require("./Txc22211B")
	elseif Id == 173 then
		return require("./Txc22211C")
	elseif Id == 189 then
		return require("./Mmc3189")
	elseif Id == 299 then
		return require("./Bmc11160")
	end

	return nil
end

return Resolve
