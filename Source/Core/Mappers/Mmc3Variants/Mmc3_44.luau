--!optimize 2
--!native

--[[
	Mapper 44, a port of MesenCE's MMC3_44: MMC3 multicart whose $A001 writes select one of 7 blocks
	(128 KB PRG / 128 KB CHR, the last block 256 KB).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local SelectedBlock = 0

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		Page = bit32.band(Page, if SelectedBlock <= 5 then 0x7F else 0xFF)
		Page = bit32.bor(Page, SelectedBlock * 0x80)
		Cart.SelectChrPage(Slot, Page, ChrType)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		Page = bit32.band(Page, if SelectedBlock <= 5 then 0x0F else 0x1F)
		Page = bit32.bor(Page, SelectedBlock * 0x10)
		Cart.SelectPrgPage(Slot, Page, MemoryType)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if bit32.band(Address, 0xE001) == 0xA001 then
			SelectedBlock = Value % 8
			if SelectedBlock == 7 then
				SelectedBlock = 6
			end
		end
		BaseWriteRegister(Address, Value)
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(SelectedBlock)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		SelectedBlock = Read()
	end

	const function Reset(_SoftReset: boolean)
		SelectedBlock = 0
		Core.UpdateState()
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	return Hooks
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
