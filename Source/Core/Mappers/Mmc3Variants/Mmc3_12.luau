--!optimize 2
--!native

--[[
	Mapper 12, a port of MesenCE's MMC3_12: MMC3 (revision A IRQs) with a $4020-$5FFF register adding
	256 to the CHR pages of each pattern table half.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ChrSelection = 0

	function Core.Init()
		Cart.AddRegisterRange(0x4020, 0x5FFF)
		BaseInit()
		-- MesenCE's ForceMmc3RevAIrqs override
		Core.State.ForceRevAIrqs = true
	end

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		if Slot < 4 and bit32.btest(ChrSelection, 0x01) then
			Page = bit32.bor(Page, 0x100)
		elseif Slot >= 4 and bit32.btest(ChrSelection, 0x10) then
			Page = bit32.bor(Page, 0x100)
		end
		Cart.SelectChrPage(Slot, Page, ChrType)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address <= 0x5FFF then
			ChrSelection = Value
			Core.UpdateState()
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ChrSelection)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ChrSelection = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
