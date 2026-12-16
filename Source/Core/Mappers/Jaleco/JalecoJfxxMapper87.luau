--!optimize 2

--[[
	Mapper 87 (Jaleco JF-05..JF-10): MesenCE's JalecoJfxx with swapped CHR bank bits.
]]

const Cartridge = require("@Core/Cartridge")
const JalecoJfxx = require("./JalecoJfxx")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return JalecoJfxx.New(Cart, false)
end

return {
	Configure = JalecoJfxx.Configure,
	Create = Create,
}
