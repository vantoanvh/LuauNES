--!optimize 2
--!native

--[[
	Mapper 49, a port of MesenCE's MMC3_49: MMC3 multicart with a $6000-$7FFF outer register (writable
	while work RAM is enabled and unprotected): 4 blocks of 128 KB, or a fixed 32 KB PRG bank.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.RegisterStart = 0x6000
	Config.RegisterEnd = 0xFFFF
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local SelectedBlock = 0
	local PrgReg = 0
	-- MMC3_49's own PRG mode (MesenCE shadows MMC3's _prgMode with it)
	local PrgMode = 0

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		Page = bit32.band(Page, 0x7F)
		Page = bit32.bor(Page, 0x80 * SelectedBlock)
		Cart.SelectChrPage(Slot, Page, ChrType)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		if PrgMode ~= 0 then
			Page = bit32.band(Page, 0x0F)
			Page = bit32.bor(Page, 0x10 * SelectedBlock)
		else
			Page = PrgReg * 4 + Slot
		end
		Cart.SelectPrgPage(Slot, Page, MemoryType)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if State.WramEnabled and not State.WramWriteProtected then
				SelectedBlock = bit32.rshift(Value, 6) % 4
				PrgReg = bit32.rshift(Value, 4) % 4
				PrgMode = Value % 2
				Core.UpdateState()
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(SelectedBlock)
		Write(PrgReg)
		Write(PrgMode)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		SelectedBlock = Read()
		PrgReg = Read()
		PrgMode = Read()
	end

	const function Reset(_SoftReset: boolean)
		PrgReg = 0
		PrgMode = 0
		SelectedBlock = 0
		Core.UpdateState()
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	return Hooks
end

return {
	Configure = Configure,
	Create = Create,
}
