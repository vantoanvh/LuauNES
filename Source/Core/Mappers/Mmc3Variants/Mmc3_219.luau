--!optimize 2
--!native

--[[
	Mapper 219, a port of MesenCE's MMC3_219: MMC3 IRQ/mirroring/RAM whose PRG/CHR banks are set only by
	an indexed $8000-$9FFF interface with bit-scrambled values.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	const ExRegs: { number } = table.create(3, 0)
	ExRegs[0] = 0

	function Core.Init()
		BaseInit()
		Cart.SelectPrgPage4x(0, -4)
		Cart.SelectChrPage8x(0, 0)
		ExRegs[0] = 0
		ExRegs[1] = 0
		ExRegs[2] = 0
	end

	-- Banks change only through the $8001 writes below
	function Core.UpdatePrgMapping() end

	function Core.UpdateChrMapping() end

	function Core.WriteRegister(Address: number, Value: number)
		if Address >= 0xA000 then
			BaseWriteRegister(Address, Value)
			return
		end

		const Register = bit32.band(Address, 0xE003)
		if Register == 0x8000 then
			ExRegs[0] = 0
			ExRegs[1] = Value
		elseif Register == 0x8001 then
			if ExRegs[0] >= 0x23 and ExRegs[0] <= 0x26 then
				const PrgBank = bit32.bor(
					bit32.rshift(bit32.band(Value, 0x20), 5),
					bit32.rshift(bit32.band(Value, 0x10), 3),
					bit32.rshift(bit32.band(Value, 0x08), 1),
					bit32.band(Value, 0x04) * 2
				)
				Cart.SelectPrgPage(0x26 - ExRegs[0], PrgBank)
			end

			const Index = ExRegs[1]
			const High = bit32.rshift(Value, 1)
			if Index == 0x08 or Index == 0x0A or Index == 0x0E or Index == 0x12 or Index == 0x16 or Index == 0x1A or Index == 0x1E then
				ExRegs[2] = (Value * 0x10) % 0x100
			elseif Index == 0x09 then
				Cart.SelectChrPage(0, bit32.bor(ExRegs[2], bit32.band(High, 0x0E)))
			elseif Index == 0x0B then
				Cart.SelectChrPage(1, bit32.bor(ExRegs[2], High, 0x01))
			elseif Index == 0x0C or Index == 0x0D then
				Cart.SelectChrPage(2, bit32.bor(ExRegs[2], bit32.band(High, 0x0E)))
			elseif Index == 0x0F then
				Cart.SelectChrPage(3, bit32.bor(ExRegs[2], High, 0x01))
			elseif Index == 0x10 or Index == 0x11 then
				Cart.SelectChrPage(4, bit32.bor(ExRegs[2], bit32.band(High, 0x0F)))
			elseif Index == 0x14 or Index == 0x15 then
				Cart.SelectChrPage(5, bit32.bor(ExRegs[2], bit32.band(High, 0x0F)))
			elseif Index == 0x18 or Index == 0x19 then
				Cart.SelectChrPage(6, bit32.bor(ExRegs[2], bit32.band(High, 0x0F)))
			elseif Index == 0x1C or Index == 0x1D then
				Cart.SelectChrPage(7, bit32.bor(ExRegs[2], bit32.band(High, 0x0F)))
			end
		elseif Register == 0x8002 then
			ExRegs[0] = Value
			ExRegs[1] = 0
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		for Index = 0, 2 do
			Write(ExRegs[Index])
		end
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		for Index = 0, 2 do
			ExRegs[Index] = Read()
		end
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
