--!optimize 2
--!native

--[[
	Mapper 292 (Dragon Fighter), a port of MesenCE's DragonFighter: MMC3 with a $6000-$6FFF PRG register and
	CHR banks loaded from CPU RAM ($006A or $00FF) on even $6000-$6FFF reads.

	Not registered in the factory: the cartridge has no access to the CPU's internal RAM, which MesenCE
	reads here through its memory manager (DebugRead).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.AllowRegisterRead = true
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	const ExRegs: { number } = table.create(3, 0)
	ExRegs[0] = 0

	function Core.Init()
		for Index = 0, 2 do
			ExRegs[Index] = 0
		end

		BaseInit()
		Cart.AddRegisterRange(0x6000, 0x6FFF, Cartridge.RegisterAny)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	end

	-- MesenCE drops the memory type here
	function Core.SelectChrPage(Slot: number, Page: number, _ChrType: number?)
		if Slot == 0 then
			Cart.SelectChrPage2x(0, bit32.bxor(bit32.rshift(Page, 1), ExRegs[1]) * 2)
		elseif Slot == 2 then
			Cart.SelectChrPage2x(1, bit32.bor(bit32.rshift(Page, 1), bit32.band(ExRegs[2], 0x40) * 2) * 2)
		elseif Slot == 4 then
			Cart.SelectChrPage4x(1, bit32.band(ExRegs[2], 0x3F) * 4)
		end
	end

	-- MesenCE drops the memory type here
	function Core.SelectPrgPage(Slot: number, Page: number, _MemoryType: number?)
		if Slot == 0 then
			Cart.SelectPrgPage(Slot, ExRegs[0] % 0x20)
		else
			Cart.SelectPrgPage(Slot, Page)
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if Address % 2 == 0 then
				ExRegs[0] = Value
				Core.UpdateState()
			end
		else
			BaseWriteRegister(Address, Value)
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

	const function ReadRegister(Address: number): number
		if Address % 2 == 0 then
			if bit32.band(ExRegs[0], 0xE0) == 0xC0 then
				ExRegs[1] = Cart.PeekInternalRam(0x6A)
			else
				ExRegs[2] = Cart.PeekInternalRam(0xFF)
			end
			Core.UpdateState()
		end
		return 0
	end

	-- $6000-$6FFF reads load CHR banks
	const function IsReadPlain(Address: number): boolean
		return Address >= 0x7000
	end

	const Hooks = Core.CreateHooks()
	Hooks.ReadRegister = ReadRegister
	Hooks.IsReadPlain = IsReadPlain
	return Hooks
end

return {
	Configure = Configure,
	Create = Create,
}
