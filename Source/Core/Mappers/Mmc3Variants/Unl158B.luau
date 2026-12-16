--!optimize 2
--!native

--[[
	Mapper 258 (UNL-158B), a port of MesenCE's Unl158B: MMC3 with a $5000 16/32 KB PRG override register
	and protection reads at $5000-$5FFF (open bus ORed with a lookup table).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const ProtectionLut = { [0] = 0x00, 0x00, 0x00, 0x01, 0x02, 0x04, 0x0F, 0x00 }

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

	local Reg = 0

	function Core.Init()
		Reg = 0
		Cart.AddRegisterRange(0x5000, 0x5FFF, Cartridge.RegisterAny)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
		BaseInit()
	end

	-- MesenCE drops the memory type here
	function Core.SelectPrgPage(Slot: number, Page: number, _MemoryType: number?)
		if bit32.btest(Reg, 0x80) then
			const Bank = Reg % 8
			if bit32.btest(Reg, 0x20) then
				Cart.SelectPrgPage4x(0, bit32.band(Bank, 0x06) * 2)
			else
				Cart.SelectPrgPage2x(0, Bank * 2)
				Cart.SelectPrgPage2x(1, Bank * 2)
			end
		else
			Cart.SelectPrgPage(Slot, bit32.band(Page, 0x0F))
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address <= 0x5FFF then
			if Address % 8 == 0 then
				Reg = Value
				Core.UpdatePrgMapping()
			end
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
		Core.ResetMmc3()
	end

	const function ReadRegister(Address: number): number
		return bit32.bor(Cart.GetOpenBus(), ProtectionLut[Address % 8])
	end

	-- Register reads are below $6000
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
