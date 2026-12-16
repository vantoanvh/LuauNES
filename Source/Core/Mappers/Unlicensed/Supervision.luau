--!optimize 2
--!native

--[[
	Mapper 53 (Supervision 16-in-1), a port of MesenCE's Supervision: an outer bank register at $6000-$7FFF
	and an inner bank register at $8000-$FFFF; PRG ROM is mapped at $6000-$7FFF, and ROMs that start with
	the 32 KB menu EPROM (recognized by its CRC32) shift every bank.
]]

const Cartridge = require("@Core/Cartridge")
const Crc32 = require("@Core/Crc32")
const RomLoader = require("@Core/RomLoader")

const EpromCrc = 0x63794E25

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x6000,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local Reg0 = 0
	local Reg1 = 0
	local EpromFirst = false

	const function UpdateState()
		const Outer = bit32.band(Reg0 * 8, 0x78)

		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, Outer * 2 + 0x0F + (if EpromFirst then 0x04 else 0x00), Cartridge.PrgRom)

		if bit32.btest(Reg0, 0x10) then
			Cart.SelectPrgPage2x(0, (Outer + Reg1 % 0x8 + (if EpromFirst then 0x02 else 0x00)) * 2)
			Cart.SelectPrgPage2x(1, (Outer + 0x07 + (if EpromFirst then 0x02 else 0x00)) * 2)
		else
			Cart.SelectPrgPage2x(0, (if EpromFirst then 0x00 else 0x80) * 2)
			Cart.SelectPrgPage2x(1, (if EpromFirst then 0x01 else 0x80) * 2)
		end

		Cart.SetMirroringType(if bit32.btest(Reg0, 0x20) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		EpromFirst = Cart.PrgSize >= 0x8000 and Crc32(Cart.Memory, Cart.PrgRomBase, 0x8000) == EpromCrc
		Reg0 = 0
		Reg1 = 0

		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			Reg0 = Value
		else
			Reg1 = Value
		end

		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Reg0)
		Write(Reg1)
	end

	const function Deserialize(Read: () -> number)
		Reg0 = Read()
		Reg1 = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
