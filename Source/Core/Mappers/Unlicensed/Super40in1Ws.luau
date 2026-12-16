--!optimize 2
--!native

--[[
	Super 40-in-1 (mapper 332), a port of MesenCE's Super40in1Ws: registers at $6000-$6FFF select the PRG
	bank (16 KB or 32 KB, by bit 3), the 8 KB CHR bank and the mirroring, until bit 5 locks them.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x6000,
		RegisterEnd = 0x6FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local RegLock = false

	const function WriteRegister(Address: number, Value: number)
		if not RegLock then
			if bit32.btest(Address, 0x01) then
				Cart.SelectChrPage(0, Value)
			else
				-- MesenCE's (~value >> 3 & 0x01): 1 when bit 3 is clear (32 KB mode)
				const Mode32k = if bit32.btest(Value, 0x08) then 0 else 1

				RegLock = bit32.btest(Value, 0x20)

				Cart.SelectPrgPage(0, Value - bit32.band(Value, Mode32k))
				Cart.SelectPrgPage(1, bit32.bor(Value, Mode32k))
				Cart.SetMirroringType(if bit32.btest(Value, 0x10) then Cartridge.Horizontal else Cartridge.Vertical)
			end
		end
	end

	const function Init()
		RegLock = false
		WriteRegister(0x6000, 0)
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if RegLock then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		RegLock = Read() ~= 0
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
