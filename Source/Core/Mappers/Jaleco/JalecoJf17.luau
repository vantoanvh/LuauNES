--!optimize 2

--[[
	Mapper 72 (Jaleco JF-17): MesenCE's JalecoJf17_19 in JF-17 mode.
]]

const Cartridge = require("@Core/Cartridge")
const JalecoJf17And19 = require("./JalecoJf17And19")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return JalecoJf17And19.New(Cart, false)
end

return {
	Configure = JalecoJf17And19.Configure,
	Create = Create,
}
