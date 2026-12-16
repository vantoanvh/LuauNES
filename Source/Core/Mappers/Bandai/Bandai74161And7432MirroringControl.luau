--!optimize 2

--[[
	Mapper 152: MesenCE's Bandai74161_7432 constructed with mirroring control enabled.
]]

const Cartridge = require("@Core/Cartridge")
const Bandai74161And7432 = require("./Bandai74161And7432")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return Bandai74161And7432.New(Cart, true)
end

return {
	Configure = Bandai74161And7432.Configure,
	Create = Create,
}
