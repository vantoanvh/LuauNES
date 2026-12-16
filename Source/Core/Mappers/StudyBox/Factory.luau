--!optimize 2

--[[
	Factory entry for MesenCE's StudyBox mapper (id 65533, StudyBox tapes).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	if Info.MapperId == 65533 then
		return require("./StudyBox")
	end
	return nil
end

return Resolve
