--!optimize 2
--!native

--[[
	Mapper 348 (BMC-830118C), a port of MesenCE's Bmc830118C: MMC3 multicart with a $6800-$68FF outer
	register (128 KB PRG/CHR blocks; the last block mirrors its 16 KB banks into $C000-$FFFF).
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
		Cart.AddRegisterRange(0x6800, 0x68FF, Cartridge.RegisterWrite)
	end

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		Cart.SelectChrPage(Slot, bit32.band(Reg, 0x0C) * 0x20 + bit32.band(Page, 0x7F), ChrType)
	end

	-- MesenCE drops the memory type here
	function Core.SelectPrgPage(Slot: number, Page: number, _MemoryType: number?)
		const InnerPage = bit32.band(Page, 0x0F)
		const OuterPage = bit32.band(Reg, 0x0C) * 4
		if OuterPage == 0x30 then
			if Slot == 0 then
				Cart.SelectPrgPage(0, OuterPage + InnerPage)
				Cart.SelectPrgPage(2, bit32.bor(0x32, InnerPage))
			elseif Slot == 1 then
				Cart.SelectPrgPage(1, OuterPage + InnerPage)
				Cart.SelectPrgPage(3, bit32.bor(0x32, InnerPage))
			end
		else
			Cart.SelectPrgPage(Slot, OuterPage + InnerPage)
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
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

	-- MesenCE does not remap the banks here
	const function Reset(_SoftReset: boolean)
		Reg = 0
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	return Hooks
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
