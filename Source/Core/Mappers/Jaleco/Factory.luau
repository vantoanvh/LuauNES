--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Jaleco folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 18 then
		return require("./JalecoSs88006")
	elseif Id == 72 then
		return require("./JalecoJf17")
	elseif Id == 78 then
		return require("./JalecoJf16")
	elseif Id == 86 then
		return require("./JalecoJf13")
	elseif Id == 87 then
		return require("./JalecoJfxxMapper87")
	elseif Id == 92 then
		return require("./JalecoJf19")
	elseif Id == 101 then
		return require("./JalecoJfxxMapper101")
	elseif Id == 140 then
		return require("./JalecoJf11And14")
	end

	return nil
end

return Resolve
