--!optimize 2
--!native

--[[
	Mapper 224 (Jncota KT-008), a port of MesenCE's MMC3_224: MMC3 with a $5000 outer bank bit for 1 MB of
	PRG (its PRG mode 1 swaps registers 6 and 7 compared to MMC3's).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const Registers = State.Registers
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local OuterBank = 0

	function Core.Init()
		OuterBank = 0
		Cart.AddRegisterRange(0x5000, 0x5003, Cartridge.RegisterWrite)
		BaseInit()
	end

	function Core.UpdatePrgMapping()
		const Outer = OuterBank * 0x40
		if State.PrgMode == 0 then
			Cart.SelectPrgPage(0, bit32.band(Registers[6], 0x3F) + Outer)
			Cart.SelectPrgPage(1, bit32.band(Registers[7], 0x3F) + Outer)
			Cart.SelectPrgPage(2, 0x3E + Outer)
			Cart.SelectPrgPage(3, 0x3F + Outer)
		elseif State.PrgMode == 1 then
			Cart.SelectPrgPage(0, 0x3E + Outer)
			Cart.SelectPrgPage(1, bit32.band(Registers[6], 0x3F) + Outer)
			Cart.SelectPrgPage(2, bit32.band(Registers[7], 0x3F) + Outer)
			Cart.SelectPrgPage(3, 0x3F + Outer)
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if Address == 0x5000 then
				OuterBank = bit32.rshift(Value, 2) % 2
				Core.UpdatePrgMapping()
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(OuterBank)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		OuterBank = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
