--!optimize 2
--!native

--[[
	Mapper 238, a port of MesenCE's MMC3_238: MMC3 with a protection register at $4020-$7FFF (written
	through a lookup table, read back as is).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const SecurityLut = { [0] = 0x00, 0x02, 0x02, 0x03 }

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

	local ExReg = 0

	function Core.Init()
		BaseInit()
		ExReg = 0
		Cart.AddRegisterRange(0x4020, 0x7FFF, Cartridge.RegisterAny)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			ExReg = SecurityLut[Value % 4]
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

	const function ReadRegister(_Address: number): number
		return ExReg
	end

	-- $6000-$7FFF reads return the protection register
	const function IsReadPlain(Address: number): boolean
		return Address >= 0x8000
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
