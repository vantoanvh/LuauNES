--!optimize 2
--!native

--[[
	Mapper 249, a port of MesenCE's MMC3_249: MMC3 whose PRG/CHR page bits are scrambled while $5000 bit 1
	is set.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ExReg = 0

	function Core.Init()
		BaseInit()
		Cart.AddRegisterRange(0x5000, 0x5000, Cartridge.RegisterWrite)
	end

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		if bit32.btest(ExReg, 0x02) then
			Page = bit32.bor(
				bit32.band(Page, 0x03),
				bit32.band(bit32.rshift(Page, 1), 0x04),
				bit32.band(bit32.rshift(Page, 4), 0x08),
				bit32.band(bit32.rshift(Page, 2), 0x10),
				bit32.band(Page * 0x08, 0x20),
				bit32.band(Page * 0x04, 0xC0)
			)
		end
		Cart.SelectChrPage(Slot, Page, ChrType)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		if bit32.btest(ExReg, 0x02) then
			-- MesenCE's page is a uint16 (-2 is 0xFFFE)
			Page %= 0x10000
			if Page < 0x20 then
				Page = bit32.bor(bit32.band(Page, 0x01), bit32.band(bit32.rshift(Page, 3), 0x02), bit32.band(bit32.rshift(Page, 1), 0x04), bit32.band(Page * 0x04, 0x18))
			else
				Page -= 0x20
				Page = bit32.bor(
					bit32.band(Page, 0x03),
					bit32.band(bit32.rshift(Page, 1), 0x04),
					bit32.band(bit32.rshift(Page, 4), 0x08),
					bit32.band(bit32.rshift(Page, 2), 0x10),
					bit32.band(Page * 0x08, 0x20),
					bit32.band(Page * 0x04, 0xC0)
				)
			end
		end
		Cart.SelectPrgPage(Slot, Page, MemoryType)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address == 0x5000 then
			ExReg = Value
			Core.UpdatePrgMapping()
			Core.UpdateChrMapping()
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ExReg)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ExReg = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
