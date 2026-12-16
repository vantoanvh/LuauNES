--!optimize 2

--[[
	Mapper 158 (Tengen 800037), a port of MesenCE's Rambo1_158: RAMBO-1 with the nametables selected by
	bit 7 of the CHR registers instead of the mirroring register.
]]

const Cartridge = require("@Core/Cartridge")
const Rambo1 = require("./Rambo1")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return Rambo1.New(Cart, true)
end

return {
	Configure = Rambo1.Configure,
	Create = Create,
}
