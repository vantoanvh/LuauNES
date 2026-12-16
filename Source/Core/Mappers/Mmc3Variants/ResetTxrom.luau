--!optimize 2
--!native

--[[
	Mapper 313 (reset-based TxROM multicart), a port of MesenCE's ResetTxrom: MMC3 whose 128 KB PRG /
	128 KB CHR block advances on each soft reset.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ResetCounter = 0

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		Cart.SelectChrPage(Slot, ResetCounter * 0x80 + bit32.band(Page, 0x7F), ChrType)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		Cart.SelectPrgPage(Slot, ResetCounter * 0x10 + bit32.band(Page, 0x0F), MemoryType)
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ResetCounter)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ResetCounter = Read()
	end

	const function Reset(SoftReset: boolean)
		if SoftReset then
			ResetCounter = (ResetCounter + 1) % 4
			Core.UpdateState()
		else
			ResetCounter = 0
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
