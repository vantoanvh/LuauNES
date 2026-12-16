--!optimize 2
--!native

--[[
	Mapper 323 (Farid's SLROM 8-in-1), a port of MesenCE's FaridSlrom (an MMC1 subclass): an outer 128 KB
	PRG / 128 KB CHR bank written at $6000-$7FFF while work RAM is enabled, until the lock bit is set;
	every single-page MMC1 bank select goes through the outer bank (the 2x selects do not, as in MesenCE).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc1 = require("@Core/Mappers/Nintendo/Mmc1")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc1.NewCore(Cart)
	const State = Core.State
	const BaseSelectPrgPage = Core.SelectPrgPage
	const BaseSelectChrPage = Core.SelectChrPage
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local OuterBank = 0
	local Locked = false

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		BaseSelectPrgPage(Slot, bit32.bor(OuterBank, Page % 0x8), MemoryType)
	end

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		BaseSelectChrPage(Slot, bit32.bor(OuterBank * 4, Page % 0x20), ChrType)
	end

	function Core.Init()
		Cart.AddRegisterRange(0x6000, 0x7FFF, Cartridge.RegisterWrite)
		BaseInit()
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if not State.WramDisable and not Locked then
				OuterBank = bit32.rshift(bit32.band(Value, 0x70), 1)
				Locked = bit32.btest(Value, 0x08)
				Core.UpdateState()
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(OuterBank)
		Write(if Locked then 1 else 0)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		OuterBank = Read()
		Locked = Read() ~= 0
	end

	const function Reset(_SoftReset: boolean)
		OuterBank = 0
		Locked = false
		Core.UpdateState()
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	return Hooks
end

return {
	Configure = Mmc1.Configure,
	Create = Create,
}
