--!optimize 2
--!native

--[[
	RT-01 (mapper 328), a port of MesenCE's Rt01: fixed banks; reads of $CE80-$CEFF and $FE80-$FEFF return
	0xF2 with random bits 0, 2 and 3 (copy protection).

	Design Notes
		MesenCE uses C rand() without srand; this reproduces the MSVC CRT generator from its initial seed 1
		(assumes nothing else in the emulation thread calls rand()).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x800,
		AllowRegisterRead = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Memory = Cart.Memory
	const PrgPage = Cart.PrgPage

	local RandSeed = 1

	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, 0)
		Cart.SelectChrPage(0, 0)
		Cart.SelectChrPage(1, 0)
		Cart.SelectChrPage(2, 0)
		Cart.SelectChrPage(3, 0)
	end

	const function ReadRegister(Address: number): number
		if (Address >= 0xCE80 and Address < 0xCF00) or (Address >= 0xFE80 and Address < 0xFF00) then
			-- MSVC rand(): seed * 214013 + 2531011, result bits 16-30
			RandSeed = (RandSeed * 214013 + 2531011) % 0x100000000

			return bit32.bor(0xF2, bit32.band(bit32.rshift(RandSeed, 16), 0x0D))
		end

		-- InternalReadRam: the mapped byte, 0 when unmapped
		const Base = PrgPage[bit32.rshift(Address, 8)]

		return if Base >= 0 then buffer.readu8(Memory, Base + Address % 0x100) else 0
	end

	const function IsReadPlain(Address: number): boolean
		return not ((Address >= 0xCE80 and Address < 0xCF00) or (Address >= 0xFE80 and Address < 0xFF00))
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(RandSeed)
	end

	const function Deserialize(Read: () -> number)
		RandSeed = Read()
	end

	return {
		Init = Init,
		ReadRegister = ReadRegister,
		IsReadPlain = IsReadPlain,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
