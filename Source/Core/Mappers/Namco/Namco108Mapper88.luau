--!optimize 2

--[[
	Mapper 88 (Namco 3433/3443), a port of MesenCE's Namco108_88: Namco 108 with the 2 KB CHR banks in the
	lower 64 KB and the 1 KB banks in the upper 64 KB (CHR A16 follows PPU A12). Extend applies this to a
	Namco 108 core (also used by mapper 154).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")
const Namco108 = require("./Namco108")

const function Extend(Core: Mmc3.Core)
	const Registers = Core.State.Registers
	const BaseUpdateChrMapping = Core.UpdateChrMapping

	-- The registers themselves are masked, as MesenCE does
	function Core.UpdateChrMapping()
		Registers[0] = bit32.band(Registers[0], 0x3F)
		Registers[1] = bit32.band(Registers[1], 0x3F)
		Registers[2] = bit32.bor(Registers[2], 0x40)
		Registers[3] = bit32.bor(Registers[3], 0x40)
		Registers[4] = bit32.bor(Registers[4], 0x40)
		Registers[5] = bit32.bor(Registers[5], 0x40)
		BaseUpdateChrMapping()
	end
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Namco108.NewCore(Cart)
	Extend(Core)
	return Namco108.CreateHooks(Core)
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
	Extend = Extend,
}
