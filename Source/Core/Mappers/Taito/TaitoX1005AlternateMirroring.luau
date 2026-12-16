--!optimize 2

--[[
	Mapper 207: MesenCE's TaitoX1005 constructed with alternate mirroring (nametables from CHR bit 7).
]]

const Cartridge = require("@Core/Cartridge")
const TaitoX1005 = require("./TaitoX1005")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return TaitoX1005.New(Cart, true)
end

return {
	Configure = TaitoX1005.Configure,
	Create = Create,
}
