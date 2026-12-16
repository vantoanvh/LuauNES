--!optimize 2

--[[
	Mapper factory: MesenCE's MapperFactory::GetMapperFromID, split by MesenCE mapper folder. Each folder's
	Factory module resolves the ids (and submapper/ROM-layout choices) of the classes it holds; modules
	are required on demand.

	A mapper module returns { Configure = function(Info) -> Cartridge.Config, Create = function(Cart) ->
	Cartridge.Hooks }; see docs/mapper-porting.md.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const Factories = {
	require("@self/Nintendo/Factory"),
	require("@self/Mmc3Variants/Factory"),
	require("@self/Konami/Factory"),
	require("@self/Bandai/Factory"),
	require("@self/Codemasters/Factory"),
	require("@self/Fds/Factory"),
	require("@self/Nsf/Factory"),
	require("@self/StudyBox/Factory"),
	require("@self/Homebrew/Factory"),
	require("@self/Irem/Factory"),
	require("@self/Jaleco/Factory"),
	require("@self/JyCompany/Factory"),
	require("@self/Kaiser/Factory"),
	require("@self/Namco/Factory"),
	require("@self/Ntdec/Factory"),
	require("@self/Sachen/Factory"),
	require("@self/Sunsoft/Factory"),
	require("@self/Taito/Factory"),
	require("@self/Tengen/Factory"),
	require("@self/Txc/Factory"),
	require("@self/Unlicensed/FactoryA"),
	require("@self/Unlicensed/FactoryB"),
	require("@self/VsSystem/Factory"),
	require("@self/Waixing/Factory"),
	require("@self/Whirlwind/Factory"),
}

const function Resolve(Info: RomLoader.RomInfo): Cartridge.Mapper?
	for _, Factory in Factories do
		if const Mapper = Factory(Info) then
			return Mapper
		end
	end
	return nil
end

return Resolve
