--!optimize 2

--[[
	Factory entries for the mappers ported from MesenCE's Mappers/Mmc3Variants folder (MapperFactory cases).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const UnifBoards = require("@Core/UnifBoards")

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	const Id = Info.MapperId

	if Id == 12 then
		return require("./Mmc3_12")
	elseif Id == 14 then
		return require("./Mmc3_14")
	elseif Id == 44 then
		return require("./Mmc3_44")
	elseif Id == 45 then
		return require("./Mmc3_45")
	elseif Id == 49 then
		return require("./Mmc3_49")
	elseif Id == 52 then
		return require("./Mmc3_52")
	elseif Id == 74 then
		return require("./Mmc3_ChrRam74")
	elseif Id == 114 then
		return require("./Mmc3_114")
	elseif Id == 115 then
		return require("./Mmc3_115")
	elseif Id == 119 then
		return require("./Mmc3_ChrRam119")
	elseif Id == 121 then
		return require("./Mmc3_121")
	elseif Id == 123 then
		return require("./Mmc3_123")
	elseif Id == 126 then
		return require("./Mmc3_126")
	elseif Id == 134 then
		return require("./Mmc3_134")
	elseif Id == 165 then
		return require("./Mmc3_165")
	elseif Id == 182 then
		return require("./Mmc3_182")
	elseif Id == 187 then
		return require("./Mmc3_187")
	elseif Id == 191 then
		return require("./Mmc3_ChrRam191")
	elseif Id == 192 then
		return require("./Mmc3_ChrRam192")
	elseif Id == 194 then
		return require("./Mmc3_ChrRam194")
	elseif Id == 195 then
		return require("./Mmc3_ChrRam195")
	elseif Id == 196 then
		return require("./Mmc3_196")
	elseif Id == 197 then
		return require("./Mmc3_197")
	elseif Id == 198 then
		return require("./Mmc3_198")
	elseif Id == 199 then
		return require("./Mmc3_199")
	elseif Id == 205 then
		return require("./Mmc3_205")
	elseif Id == 208 then
		return require("./Mmc3_208")
	elseif Id == 215 then
		return require("./Mmc3_215")
	elseif Id == 217 then
		return require("./Mmc3_217")
	elseif Id == 219 then
		return require("./Mmc3_219")
	elseif Id == 224 then
		return require("./Mmc3_224")
	elseif Id == 238 then
		return require("./Mmc3_238")
	elseif Id == 245 then
		return require("./Mmc3_245")
	elseif Id == 249 then
		return require("./Mmc3_249")
	elseif Id == 250 then
		return require("./Mmc3_250")
	elseif Id == 254 then
		return require("./Mmc3_254")
	elseif Id == 258 then
		return require("./Unl158B")
	elseif Id == 259 then
		return require("./Mmc3_BmcF15")
	elseif Id == 260 then
		return require("./BmcHpxx")
	elseif Id == 262 then
		return require("./Mmc3_StreetHeroes")
	elseif Id == 263 then
		return require("./Mmc3_Kof97")
	elseif Id == 268 then
		return require("./Mmc3_Coolboy")
	elseif Id == 287 then
		-- Also K-3088
		return require("./Mmc3_Bmc411120C")
	elseif Id == 313 then
		return require("./ResetTxrom")
	elseif Id == 325 then
		return require("./Mmc3_MaliSB")
	elseif Id == 333 then
		-- Also NEWSTAR-GRM070-8IN1
		return require("./Bmc8in1")
	elseif Id == 348 then
		return require("./Bmc830118C")
	elseif Id == 292 then
		return require("./DragonFighter")
	elseif Id == 366 then
		return require("./BmcGn45")
	elseif Id == UnifBoards.Boards.Unl8237A then
		return require("./Unl8237A")
	end

	return nil
end

return Resolve
