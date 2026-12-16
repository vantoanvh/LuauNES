--!optimize 2
--!native

--[[
	Mapper 113, MesenCE's Nina03_06 in multicart mode (new Nina03_06(true)).
]]

const Cartridge = require("@Core/Cartridge")
const Nina0306 = require("./Nina03_06")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return Nina0306.New(Cart, true)
end

return {
	Configure = Nina0306.Configure,
	Create = Create,
}
