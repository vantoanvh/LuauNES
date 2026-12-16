--!optimize 2
--!native

--[[
	Mapper 333 (8-in-1 / NEWSTAR-GRM070-8IN1), a port of MesenCE's Bmc8in1: MMC3 with an outer register at
	writes with A12 set (128 KB PRG/CHR blocks, or a fixed 32 KB PRG bank).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local Reg = 0

	function Core.Init()
		Reg = 0
		BaseInit()
	end

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		Cart.SelectChrPage(Slot, bit32.band(Reg, 0x0C) * 0x20 + bit32.band(Page, 0x7F), ChrType)
	end

	-- MesenCE drops the memory type here
	function Core.SelectPrgPage(Slot: number, Page: number, _MemoryType: number?)
		if bit32.btest(Reg, 0x10) then
			Cart.SelectPrgPage(Slot, bit32.band(Reg, 0x0C) * 4 + bit32.band(Page, 0x0F))
		else
			Cart.SelectPrgPage4x(0, (Reg % 0x10) * 4)
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if bit32.btest(Address, 0x1000) then
			Reg = Value
			Core.UpdateState()
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(Reg)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		Reg = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
