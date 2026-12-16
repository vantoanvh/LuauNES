--!optimize 2
--!native

--[[
	Mapper 182, a port of MesenCE's MMC3_182: MMC3 with shuffled register addresses and a scrambled
	register index.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

-- Register index scramble of $A000 writes
const IndexLut = { [0] = 0, 3, 1, 5, 6, 7, 2, 4 }

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseWriteRegister = Core.WriteRegister

	function Core.WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE001)
		if Register == 0x8001 then
			BaseWriteRegister(0xA000, Value)
		elseif Register == 0xA000 then
			BaseWriteRegister(0x8000, bit32.band(Value, 0xF8) + IndexLut[Value % 8])
		elseif Register == 0xC000 then
			BaseWriteRegister(0x8001, Value)
		elseif Register == 0xC001 then
			BaseWriteRegister(0xC000, Value)
			BaseWriteRegister(0xC001, Value)
		elseif Register == 0xE000 then
			BaseWriteRegister(0xE000, Value)
		elseif Register == 0xE001 then
			BaseWriteRegister(0xE001, Value)
		end
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
