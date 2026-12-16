--!optimize 2
--!native

--[[
	Mapper 250, a port of MesenCE's MMC3_250: MMC3 whose register and value come from the write address
	(A10 selects the odd register, A0-A7 are the value).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseWriteRegister = Core.WriteRegister

	function Core.WriteRegister(Address: number, _Value: number)
		BaseWriteRegister(bit32.band(Address, 0xE000) + bit32.rshift(bit32.band(Address, 0x0400), 10), Address % 0x100)
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
