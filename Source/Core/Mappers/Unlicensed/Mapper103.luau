--!optimize 2
--!native

--[[
	Mapper 103 (Doki Doki Panic FDS conversion), a port of MesenCE's Mapper103: fixed 32 KB PRG with
	16 KB work RAM overlaid at $6000 and $B800-$D7FF, or a switchable PRG ROM bank at $6000; the work RAM
	stays writable while PRG ROM is mapped over it.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

-- MesenCE's EndStartAddress is not an override: the register range ends at the default $FFFF
const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
		WorkRamSize = 0x4000,
		WorkRamPageSize = 0x2000,
		RegisterStart = 0x6000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const WorkRamBase = Cart.WorkRamBase
	const Memory = Cart.Memory

	local PrgRamDisabled = false
	local PrgReg = 0

	const function UpdateState()
		Cart.SelectPrgPage4x(0, -4)
		if PrgRamDisabled then
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, PrgReg, Cartridge.PrgRom)
		else
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, Cartridge.WorkRam)
			Cart.SetCpuMemoryMapping(0xB800, 0xD7FF, 1, Cartridge.WorkRam)
		end
	end

	const function Init()
		PrgRamDisabled = false
		PrgReg = 0
		Cart.SelectChrPage(0, 0)
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF000)
		if Register == 0x6000 or Register == 0x7000 then
			-- Work RAM is always writable, even when PRG ROM is mapped at $6000
			buffer.writeu8(Memory, WorkRamBase + Address - 0x6000, Value)
		elseif Register == 0x8000 then
			PrgReg = Value % 0x10
			UpdateState()
		elseif Register == 0xB000 or Register == 0xC000 or Register == 0xD000 then
			-- Work RAM is always writable, even when PRG ROM is mapped at $B800-$D7FF
			if Address >= 0xB800 and Address < 0xD800 then
				-- MesenCE writes past a work RAM smaller than 16 KB (undefined behavior); such writes are dropped
				const Offset = 0x2000 + Address - 0xB800
				if Offset < Cart.WorkRamSize then
					buffer.writeu8(Memory, WorkRamBase + Offset, Value)
				end
			end
		elseif Register == 0xE000 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x08) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif Register == 0xF000 then
			PrgRamDisabled = bit32.btest(Value, 0x10)
			UpdateState()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if PrgRamDisabled then 1 else 0)
		Write(PrgReg)
	end

	const function Deserialize(Read: () -> number)
		PrgRamDisabled = Read() ~= 0
		PrgReg = Read()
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
