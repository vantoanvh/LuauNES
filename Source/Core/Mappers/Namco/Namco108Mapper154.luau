--!optimize 2

--[[
	Mapper 154 (Namco 3453), a port of MesenCE's Namco108_154: mapper 88 with one-screen mirroring selected
	by bit 6 of every register write.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")
const Namco108 = require("./Namco108")
const Namco108Mapper88 = require("./Namco108Mapper88")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Namco108.NewCore(Cart)
	Namco108Mapper88.Extend(Core)
	const BaseWriteRegister = Core.WriteRegister

	function Core.WriteRegister(Address: number, Value: number)
		Cart.SetMirroringType(if bit32.btest(Value, 0x40) then Cartridge.ScreenBOnly else Cartridge.ScreenAOnly)
		BaseWriteRegister(Address, Value)
	end

	return Namco108.CreateHooks(Core)
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
