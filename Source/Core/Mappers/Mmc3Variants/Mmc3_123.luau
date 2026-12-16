--!optimize 2
--!native

--[[
	Mapper 123, a port of MesenCE's MMC3_123: MMC3 with a scrambled register index and a $5800-$5FFF
	16/32 KB PRG override register.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

-- Register index scramble of $8000 writes
const Security = { [0] = 0, 3, 1, 5, 6, 7, 2, 4 }

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseUpdatePrgMapping = Core.UpdatePrgMapping
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ExReg0 = 0
	local ExReg1 = 0

	function Core.UpdatePrgMapping()
		if bit32.btest(ExReg0, 0x40) then
			const Bank = bit32.bor(bit32.band(ExReg0, 0x05), bit32.rshift(bit32.band(ExReg0, 0x08), 2), bit32.rshift(bit32.band(ExReg0, 0x20), 2))
			if bit32.btest(ExReg0, 0x02) then
				Cart.SelectPrgPage4x(0, bit32.band(Bank, 0xFE) * 2)
			else
				Cart.SelectPrgPage2x(0, Bank * 2)
				Cart.SelectPrgPage2x(1, Bank * 2)
			end
		else
			BaseUpdatePrgMapping()
		end
	end

	function Core.Init()
		BaseInit()
		ExReg0 = 0
		ExReg1 = 0
		Cart.AddRegisterRange(0x5001, 0x5FFF, Cartridge.RegisterWrite)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 and bit32.btest(Address, 0x0800) then
			-- MesenCE's _exReg[1] is only serialized
			if Address % 2 == 0 then
				ExReg0 = Value
			else
				ExReg1 = Value
			end
			Core.UpdatePrgMapping()
		elseif Address < 0xA000 then
			const Register = bit32.band(Address, 0x8001)
			if Register == 0x8000 then
				BaseWriteRegister(0x8000, bit32.band(Value, 0xC0) + Security[Value % 8])
			elseif Register == 0x8001 then
				BaseWriteRegister(0x8001, Value)
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ExReg0)
		Write(ExReg1)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ExReg0 = Read()
		ExReg1 = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
