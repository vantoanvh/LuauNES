--!optimize 2
--!native

--[[
	Mapper 366 (BMC-GN-45), a port of MesenCE's BmcGn45: MMC3 multicart whose block is set by the
	$6000-$6FFF write address or the $7000-$7FFF value until address bit 7 locks it (then those writes
	reach work RAM).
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
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local SelectedBlock = 0
	-- BmcGn45's own flag (MesenCE shadows MMC3's _wramEnabled with it)
	local WramEnabled = false

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		Cart.SelectChrPage(Slot, bit32.bor(bit32.band(Page, 0x7F), SelectedBlock * 0x08), ChrType)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		Cart.SelectPrgPage(Slot, bit32.bor(bit32.band(Page, 0x0F), SelectedBlock), MemoryType)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x7000 then
			if not WramEnabled then
				SelectedBlock = bit32.band(Address, 0x30)
				WramEnabled = bit32.btest(Address, 0x80)
				Core.UpdateState()
			else
				Cart.WritePrgRam(Address, Value)
			end
		elseif Address < 0x8000 then
			if not WramEnabled then
				SelectedBlock = bit32.band(Value, 0x30)
				Core.UpdateState()
			else
				Cart.WritePrgRam(Address, Value)
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(SelectedBlock)
		Write(if WramEnabled then 1 else 0)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		SelectedBlock = Read()
		WramEnabled = Read() ~= 0
	end

	const function Reset(SoftReset: boolean)
		if SoftReset then
			SelectedBlock = 0
			WramEnabled = false
			Core.ResetMmc3()
			Core.UpdateState()
		end
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	return Hooks
end

return {
	Configure = Configure,
	Create = Create,
}
