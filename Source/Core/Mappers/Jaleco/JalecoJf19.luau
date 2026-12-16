--!optimize 2

--[[
	Mapper 92 (Jaleco JF-19): MesenCE's JalecoJf17_19 in JF-19 mode.
]]

const Cartridge = require("@Core/Cartridge")
const JalecoJf17And19 = require("./JalecoJf17And19")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return JalecoJf17And19.New(Cart, true)
end

return {
	Configure = JalecoJf17And19.Configure,
	Create = Create,
}
