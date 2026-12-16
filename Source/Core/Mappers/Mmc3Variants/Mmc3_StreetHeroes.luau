--!optimize 2
--!native

--[[
	Mapper 262 (Street Heroes), a port of MesenCE's MMC3_StreetHeroes: MMC3 with a $4100 register adding
	256 to the CHR pages of each 2 KB quarter (or mapping 8 KB of CHR RAM), and a reset switch read at
	$4100 that each soft reset toggles.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.ChrRamPageSize = 0x2000
	Config.ChrRamSize = 0x2000
	Config.AllowRegisterRead = true
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ExReg = 0
	local ResetSwitch = 0

	function Core.Init()
		ExReg = 0
		ResetSwitch = 0
		BaseInit()
		Cart.AddRegisterRange(0x4100, 0x4100, Cartridge.RegisterAny)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	end

	-- MesenCE drops the memory type here
	function Core.SelectChrPage(Slot: number, Page: number, _ChrType: number?)
		if bit32.btest(ExReg, 0x40) then
			Cart.SelectChrPage(0, 0, Cartridge.ChrRam)
		elseif Slot <= 1 then
			Cart.SelectChrPage(Slot, bit32.bor(Page, bit32.band(ExReg, 0x08) * 0x20))
		elseif Slot <= 3 then
			Cart.SelectChrPage(Slot, bit32.bor(Page, bit32.band(ExReg, 0x04) * 0x40))
		elseif Slot <= 5 then
			Cart.SelectChrPage(Slot, bit32.bor(Page, bit32.band(ExReg, 0x01) * 0x100))
		else
			Cart.SelectChrPage(Slot, bit32.bor(Page, bit32.band(ExReg, 0x02) * 0x80))
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address == 0x4100 then
			ExReg = Value
			Core.UpdateState()
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ExReg)
		Write(ResetSwitch)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ExReg = Read()
		ResetSwitch = Read()
	end

	const function Reset(SoftReset: boolean)
		if SoftReset then
			ResetSwitch = bit32.bxor(ResetSwitch, 0xFF)
		end
		Core.UpdateState()
	end

	const function ReadRegister(_Address: number): number
		return ResetSwitch
	end

	-- The register read is below $6000
	const function IsReadPlain(_Address: number): boolean
		return true
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	Hooks.ReadRegister = ReadRegister
	Hooks.IsReadPlain = IsReadPlain
	return Hooks
end

return {
	Configure = Configure,
	Create = Create,
}
