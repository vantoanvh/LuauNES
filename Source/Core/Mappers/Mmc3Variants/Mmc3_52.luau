--!optimize 2
--!native

--[[
	Mapper 52, a port of MesenCE's MMC3_52: MMC3 multicart with a $6000-$7FFF outer register (writable
	while work RAM is enabled and unprotected, locked by its bit 7) selecting PRG/CHR blocks and sizes.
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

	local ExtraReg = 0

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		if bit32.btest(ExtraReg, 0x40) then
			Page = bit32.band(Page, 0x7F)
			Page = bit32.bor(Page, bit32.bor(bit32.band(ExtraReg, 0x04), bit32.rshift(ExtraReg, 4) % 4) * 0x80)
		else
			Page = bit32.band(Page, 0xFF)
			Page = bit32.bor(Page, bit32.bor(bit32.band(ExtraReg, 0x04), bit32.band(bit32.rshift(ExtraReg, 4), 0x02)) * 0x80)
		end
		Cart.SelectChrPage(Slot, Page, ChrType)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		if bit32.btest(ExtraReg, 0x08) then
			Page = bit32.band(Page, 0x0F)
			Page = bit32.bor(Page, bit32.band(ExtraReg, 0x07) * 0x10)
		else
			Page = bit32.band(Page, 0x1F)
			Page = bit32.bor(Page, bit32.band(ExtraReg, 0x06) * 0x10)
		end
		Cart.SelectPrgPage(Slot, Page, MemoryType)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if State.WramEnabled and not State.WramWriteProtected then
				if not bit32.btest(ExtraReg, 0x80) then
					ExtraReg = Value
					Core.UpdateState()
				else
					Cart.WritePrgRam(Address, Value)
				end
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ExtraReg)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ExtraReg = Read()
	end

	const function Reset(_SoftReset: boolean)
		ExtraReg = 0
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
