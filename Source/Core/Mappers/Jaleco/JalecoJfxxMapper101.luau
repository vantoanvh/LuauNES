--!optimize 2

--[[
	Mapper 101: MesenCE's JalecoJfxx with the CHR bank bits in order.
]]

const Cartridge = require("@Core/Cartridge")
const JalecoJfxx = require("./JalecoJfxx")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return JalecoJfxx.New(Cart, true)
end

return {
	Configure = JalecoJfxx.Configure,
	Create = Create,
}
