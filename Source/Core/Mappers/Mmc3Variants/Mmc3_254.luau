--!optimize 2
--!native

--[[
	Mapper 254, a port of MesenCE's MMC3_254: MMC3 whose $6000-$7FFF reads are XORed with the last $A001
	value until $8000 is written.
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
	const Memory = Cart.Memory
	const PrgPage = Cart.PrgPage

	local ExRegs0 = 0
	local ExRegs1 = 0

	function Core.Init()
		BaseInit()
		Cart.AddRegisterRange(0x6000, 0x7FFF, Cartridge.RegisterRead)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address == 0x8000 then
			ExRegs0 = 0xFF
		elseif Address == 0xA001 then
			ExRegs1 = Value
		end
		BaseWriteRegister(Address, Value)
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ExRegs0)
		Write(ExRegs1)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ExRegs0 = Read()
		ExRegs1 = Read()
	end

	const function ReadRegister(Address: number): number
		-- MesenCE's InternalReadRam: the mapped byte regardless of access, 0 when unmapped
		const Base = PrgPage[bit32.rshift(Address, 8)]
		const Value = if Base >= 0 then buffer.readu8(Memory, Base + Address % 0x100) else 0
		if ExRegs0 ~= 0 then
			return Value
		end
		return bit32.bxor(Value, ExRegs1)
	end

	-- $6000-$7FFF reads may be XORed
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
