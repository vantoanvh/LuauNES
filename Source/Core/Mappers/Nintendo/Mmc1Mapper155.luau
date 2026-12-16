--!optimize 2

--[[
	Mapper 155 (MMC1A), a port of MesenCE's MMC1_155: MMC1 without the work RAM disable bit.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc1 = require("./Mmc1")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc1.NewCore(Cart)
	const State = Core.State
	const BaseUpdateState = Core.UpdateState

	function Core.UpdateState()
		State.WramDisable = false
		BaseUpdateState()
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc1.Configure,
	Create = Create,
}
