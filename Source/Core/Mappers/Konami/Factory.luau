--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Konami folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 21 or Id == 22 or Id == 23 or Id == 25 or Id == 27 or Id == 183 then
		return require("./Vrc2And4")
	elseif Id == 73 then
		return require("./Vrc3")
	elseif Id == 75 or Id == 151 then
		return require("./Vrc1")
	elseif Id == 24 or Id == 26 then
		return require("./Vrc6")
	elseif Id == 85 then
		return require("./Vrc7")
	end

	return nil
end

return Resolve
