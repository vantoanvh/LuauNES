--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Sachen folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 133 then
		return require("./Sachen133")
	elseif Id == 136 then
		return require("./Sachen136")
	elseif Id == 137 then
		return require("./Sachen8259D")
	elseif Id == 138 then
		return require("./Sachen8259B")
	elseif Id == 139 then
		return require("./Sachen8259C")
	elseif Id == 141 then
		return require("./Sachen8259A")
	elseif Id == 143 then
		return require("./Sachen143")
	elseif Id == 145 then
		return require("./Sachen145")
	elseif Id == 147 then
		return require("./Sachen147")
	elseif Id == 148 then
		return require("./Sachen148")
	elseif Id == 149 then
		return require("./Sachen149")
	elseif Id == 150 or Id == 243 then
		return require("./Sachen74Ls374N")
	elseif Id == 513 then
		return require("./Sachen9602")
	end

	return nil
end

return Resolve
