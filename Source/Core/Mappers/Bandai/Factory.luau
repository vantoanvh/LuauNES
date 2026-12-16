--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Bandai folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 16 or Id == 153 or Id == 157 or Id == 159 then
		return require("./BandaiFcg")
	elseif Id == 70 then
		return require("./Bandai74161And7432")
	elseif Id == 96 then
		return require("./OekaKids")
	elseif Id == 152 then
		return require("./Bandai74161And7432MirroringControl")
	elseif Id == 188 then
		return require("./BandaiKaraoke")
	end

	return nil
end

return Resolve
