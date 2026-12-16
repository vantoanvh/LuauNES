--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Irem folder (MapperFactory cases).
	Mapper 34 picks BNROM or NINA-001 (Unlicensed folder) by submapper and CHR ROM.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 32 then
		return require("./IremG101")
	elseif Id == 65 then
		return require("./IremH3001")
	elseif Id == 77 then
		return require("./IremLrog017")
	elseif Id == 97 then
		return require("./IremTamS1")
	elseif Id == 34 then
		const SubMapper = Info.SubMapperId
		if SubMapper == 0 then
			-- BNROM boards use CHR RAM (no CHR ROM in the file)
			return if buffer.len(Info.Chr) > 0 then require("@Core/Mappers/Unlicensed/Nina01") else require("./BnRom")
		elseif SubMapper == 1 then
			return require("@Core/Mappers/Unlicensed/Nina01")
		elseif SubMapper == 2 then
			return require("./BnRom")
		end
	end

	return nil
end

return Resolve
