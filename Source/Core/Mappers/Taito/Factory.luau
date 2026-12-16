--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Taito folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 33 then
		return require("./TaitoTc0190")
	elseif Id == 48 then
		return require("./TaitoTc0690")
	elseif Id == 80 then
		return require("./TaitoX1005")
	elseif Id == 82 or Id == 552 then
		return require("./TaitoX1017")
	elseif Id == 207 then
		return require("./TaitoX1005AlternateMirroring")
	end

	return nil
end

return Resolve
