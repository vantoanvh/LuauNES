--!optimize 2

--[[
	Factory entry for MesenCE's Mappers/VsSystem folder: mapper 99 (VS. System).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	if Info.MapperId == 99 then
		return require("./VsSystem")
	end
	return nil
end

return Resolve
