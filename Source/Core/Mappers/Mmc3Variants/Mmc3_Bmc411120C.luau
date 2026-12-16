--!optimize 2
--!native

--[[
	Mapper 287 (BMC-411120-C / K-3088), a port of MesenCE's MMC3_Bmc411120C: MMC3 multicart whose
	$6000-$7FFF write address selects 128 KB PRG/CHR blocks or a fixed 32 KB PRG bank.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.DipSwitchCount = 1
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ExReg = 0

	function Core.Init()
		Cart.AddRegisterRange(0x6000, 0xFFFF, Cartridge.RegisterWrite)
		ExReg = 0
		BaseInit()
	end

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		Cart.SelectChrPage(Slot, bit32.bor(Page, bit32.band(ExReg, 0x03) * 0x80), ChrType)
	end

	-- MesenCE drops the memory type here
	function Core.SelectPrgPage(Slot: number, Page: number, _MemoryType: number?)
		if bit32.btest(ExReg, bit32.bor(0x08, Cart.GetDipSwitches() * 4)) then
			Cart.SelectPrgPage4x(0, bit32.bor(bit32.band(bit32.rshift(ExReg, 4), 0x03), 0x0C) * 4)
		else
			Cart.SelectPrgPage(Slot, bit32.band(Page, 0x0F) + bit32.band(ExReg, 0x03) * 0x10)
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			ExReg = Address % 0x100
			Core.UpdateState()
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ExReg)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ExReg = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
}
