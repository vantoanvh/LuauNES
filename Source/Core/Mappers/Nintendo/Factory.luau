--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Nintendo folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const UnifBoards = require("@Core/UnifBoards")

-- MesenCE's MapperFactory::FamicomNetworkSystemMapperID, which its iNES loader assigns to Famicom Network
-- System ROMs
const FamicomNetworkSystemMapperId = 65532

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 0 then
		return require("./Nrom")
	elseif Id == 1 then
		return require("./Mmc1")
	elseif Id == 2 then
		return require("./Uxrom")
	elseif Id == 3 then
		return require("./Cnrom")
	elseif Id == 4 then
		-- Submapper 3 (MC-ACC) is a variant inside the MMC3 module
		return require("./Mmc3")
	elseif Id == 5 then
		return require("./Mmc5")
	elseif Id == 7 then
		return require("./Axrom")
	elseif Id == 9 then
		return require("./Mmc2")
	elseif Id == 10 then
		return require("./Mmc4")
	elseif Id == 13 then
		return require("./CpRom")
	elseif Id == 37 then
		return require("./Mmc3Mapper37")
	elseif Id == 47 then
		return require("./Mmc3Mapper47")
	elseif Id == 66 then
		return require("./GxRom")
	elseif Id == 94 then
		return require("./UnRomMapper94")
	elseif Id == 105 then
		return require("./Mmc1Mapper105")
	elseif Id == 118 then
		return require("./TxSRom")
	elseif Id == 155 then
		return require("./Mmc1Mapper155")
	elseif Id == 180 then
		return require("./UnRomMapper180")
	elseif Id == 185 then
		return require("./CnromProtect")
	elseif Id == UnifBoards.Boards.SssNrom256 then
		return require("./FamicomBox")
	elseif Id == FamicomNetworkSystemMapperId then
		return require("./FnsMmc1")
	end

	return nil
end

return Resolve
