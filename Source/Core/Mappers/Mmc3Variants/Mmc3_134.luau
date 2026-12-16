--!optimize 2
--!native

--[[
	Mapper 134, a port of MesenCE's MMC3_134: MMC3 with a $6001 outer register (256 KB PRG / 256 KB CHR
	blocks), cleared on soft reset.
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

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		Cart.SelectChrPage(Slot, bit32.band(Page, 0xFF) + bit32.band(ExReg, 0x20) * 0x08, ChrType)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		Cart.SelectPrgPage(Slot, bit32.band(Page, 0x1F) + bit32.band(ExReg, 0x02) * 0x10, MemoryType)
	end

	function Core.Init()
		BaseInit()
		Cart.AddRegisterRange(0x6001, 0x6001, Cartridge.RegisterWrite)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address == 0x6001 then
			ExReg = Value
			Core.UpdateState()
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

	const function Reset(SoftReset: boolean)
		if SoftReset then
			ExReg = 0
			Core.UpdateState()
		end
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	return Hooks
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
