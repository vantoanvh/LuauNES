--!optimize 2
--!native

--[[
	Mapper 196, a port of MesenCE's MMC3_196: MMC3 with shuffled register address lines and a $6000-$6FFF
	32 KB PRG override register (Master Fighter II, UT1374 PCB).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseUpdatePrgMapping = Core.UpdatePrgMapping
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ExRegs0 = 0
	local ExRegs1 = 0

	function Core.Init()
		BaseInit()
		ExRegs0 = 0
		ExRegs1 = 0
		Cart.AddRegisterRange(0x6000, 0x6FFF, Cartridge.RegisterWrite)
	end

	function Core.UpdatePrgMapping()
		if ExRegs0 ~= 0 then
			Cart.SelectPrgPage4x(0, ExRegs1 * 4)
		else
			BaseUpdatePrgMapping()
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			ExRegs0 = 1
			ExRegs1 = bit32.bor(Value % 0x10, bit32.rshift(Value, 4))
			Core.UpdatePrgMapping()
			return
		end

		local Register: number
		if Address >= 0xC000 then
			Register = bit32.bor(bit32.band(Address, 0xFFFE), bit32.rshift(Address, 2) % 2, bit32.rshift(Address, 3) % 2)
		else
			Register = bit32.bor(bit32.band(Address, 0xFFFE), bit32.rshift(Address, 2) % 2, bit32.rshift(Address, 3) % 2, bit32.rshift(Address, 1) % 2)
		end
		BaseWriteRegister(Register, Value)
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ExRegs0)
		Write(ExRegs1)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ExRegs0 = Read()
		ExRegs1 = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
