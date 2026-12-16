--!optimize 2
--!native

--[[
	Mapper 197, a port of MesenCE's MMC3_197: MMC3 with 4 KB + 2x 2 KB CHR banking.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const Registers = State.Registers

	function Core.UpdateChrMapping()
		if State.ChrMode == 0 then
			Cart.SelectChrPage4x(0, Registers[0] * 2)
			Cart.SelectChrPage2x(2, Registers[2] * 2)
			Cart.SelectChrPage2x(3, Registers[3] * 2)
		elseif State.ChrMode == 1 then
			Cart.SelectChrPage4x(0, Registers[2] * 2)
			Cart.SelectChrPage2x(2, Registers[0] * 2)
			Cart.SelectChrPage2x(3, Registers[0] * 2)
		end
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
