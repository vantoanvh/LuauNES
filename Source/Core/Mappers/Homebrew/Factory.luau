--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Homebrew folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 28 then
		return require("./Action53")
	elseif Id == 29 then
		return require("./SealieComputing")
	elseif Id == 30 then
		return require("./UnRom512")
	elseif Id == 31 then
		return require("./NsfCart31")
	elseif Id == 111 then
		return require("./Cheapocabra")
	elseif Id == 218 then
		return require("./MagicFloor218")
	elseif Id == 284 then
		return require("./UnlDripGame")
	elseif Id == 323 then
		return require("./FaridSlrom")
	elseif Id == 324 then
		return require("./FaridUnrom")
	elseif Id == 682 then
		return require("./Rainbow")
	end

	return nil
end

return Resolve
