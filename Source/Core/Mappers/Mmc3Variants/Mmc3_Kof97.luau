--!optimize 2
--!native

--[[
	Mapper 263 (King of Fighters '97), a port of MesenCE's MMC3_Kof97: MMC3 with scrambled register
	values and $9000/$D000/$F000 as the odd registers.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseWriteRegister = Core.WriteRegister

	function Core.WriteRegister(Address: number, Value: number)
		const Scrambled = bit32.bor(
			bit32.band(Value, 0xD8),
			bit32.rshift(bit32.band(Value, 0x20), 4),
			bit32.band(Value, 0x04) * 8,
			bit32.rshift(bit32.band(Value, 0x02), 1),
			bit32.band(Value, 0x01) * 4
		)

		local Register = Address
		if Address == 0x9000 then
			Register = 0x8001
		elseif Address == 0xD000 then
			Register = 0xC001
		elseif Address == 0xF000 then
			Register = 0xE001
		end

		BaseWriteRegister(Register, Scrambled)
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
