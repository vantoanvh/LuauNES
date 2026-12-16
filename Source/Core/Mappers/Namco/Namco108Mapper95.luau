--!optimize 2

--[[
	Mapper 95 (Namco 3425), a port of MesenCE's Namco108_95: Namco 108 with the nametables selected by
	bit 5 of CHR registers 0 (top) and 1 (bottom).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")
const Namco108 = require("./Namco108")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Namco108.NewCore(Cart)
	const Registers = Core.State.Registers
	const BaseWriteRegister = Core.WriteRegister

	function Core.WriteRegister(Address: number, Value: number)
		BaseWriteRegister(Address, Value)

		if bit32.btest(Address, 0x01) then
			const TopNametable = bit32.rshift(Registers[0], 5) % 0x2
			const BottomNametable = bit32.rshift(Registers[1], 5) % 0x2
			Cart.SetNametables(TopNametable, TopNametable, BottomNametable, BottomNametable)
		end
	end

	return Namco108.CreateHooks(Core)
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
