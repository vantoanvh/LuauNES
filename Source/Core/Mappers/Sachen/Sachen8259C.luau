--!optimize 2

--[[
	Mapper 139 (Sachen 8259C): MesenCE's Sachen8259 with Sachen8259Variant::Sachen8259C.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Sachen8259 = require("./Sachen8259")

const Variant = 2

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	return Sachen8259.Configure(Info, Variant)
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return Sachen8259.Create(Cart, Variant)
end

return {
	Configure = Configure,
	Create = Create,
}
