--!optimize 2
--!native

--[[
	Mapper 115, a port of MesenCE's MMC3_115: MMC3 with a $4100-$7FFF outer register (16/32 KB PRG
	override, upper CHR 256 KB) and a protection register readable at $5000-$5FFF.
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
	const BaseUpdateState = Core.UpdateState
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local PrgReg = 0
	local ChrReg = 0
	local ProtectionReg = 0

	function Core.Init()
		Cart.AddRegisterRange(0x4100, 0x7FFF, Cartridge.RegisterWrite)
		Cart.AddRegisterRange(0x5000, 0x5FFF, Cartridge.RegisterRead)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
		BaseInit()
	end

	-- MesenCE drops the memory type here
	function Core.SelectChrPage(Slot: number, Page: number, _ChrType: number?)
		Cart.SelectChrPage(Slot, bit32.bor(Page, ChrReg * 0x100))
	end

	function Core.UpdateState()
		BaseUpdateState()

		if bit32.btest(PrgReg, 0x80) then
			if bit32.btest(PrgReg, 0x20) then
				Cart.SelectPrgPage4x(0, bit32.rshift(PrgReg % 0x10, 1) * 4)
			else
				Cart.SelectPrgPage2x(0, (PrgReg % 0x10) * 2)
				Cart.SelectPrgPage2x(1, (PrgReg % 0x10) * 2)
			end
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if Address == 0x5080 then
				ProtectionReg = Value
			else
				if Address % 2 == 1 then
					ChrReg = Value % 2
				else
					PrgReg = Value
				end
				Core.UpdateState()
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(PrgReg)
		Write(ChrReg)
		Write(ProtectionReg)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		PrgReg = Read()
		ChrReg = Read()
		ProtectionReg = Read()
	end

	const function ReadRegister(_Address: number): number
		return ProtectionReg
	end

	-- Register reads are below $6000
	const function IsReadPlain(_Address: number): boolean
		return true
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
