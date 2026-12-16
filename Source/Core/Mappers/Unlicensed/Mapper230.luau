--!optimize 2
--!native

--[[
	Mapper 230 (22-in-1), a port of MesenCE's Mapper230: each soft reset toggles between the Contra mode
	(UNROM-like in the first 128 KB) and the multicart menu mode (NROM-like banks above it).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local ContraMode = false

	const function Reset(SoftReset: boolean)
		if SoftReset then
			ContraMode = not ContraMode

			if ContraMode then
				Cart.SelectPrgPage(0, 0)
				Cart.SelectPrgPage(1, 7)
				Cart.SetMirroringType(Cartridge.Vertical)
			else
				Cart.SelectPrgPage(0, 8)
				Cart.SelectPrgPage(1, 9)
				Cart.SetMirroringType(Cartridge.Horizontal)
			end
		end
	end

	const function Init()
		Cart.SelectChrPage(0, 0)
		Reset(true)
	end

	const function WriteRegister(_Address: number, Value: number)
		if ContraMode then
			Cart.SelectPrgPage(0, Value % 0x8)
		else
			if bit32.btest(Value, 0x20) then
				Cart.SelectPrgPage(0, Value % 0x20 + 8)
				Cart.SelectPrgPage(1, Value % 0x20 + 8)
			else
				Cart.SelectPrgPage(0, bit32.band(Value, 0x1E) + 8)
				Cart.SelectPrgPage(1, bit32.band(Value, 0x1E) + 9)
			end

			Cart.SetMirroringType(if bit32.btest(Value, 0x40) then Cartridge.Vertical else Cartridge.Horizontal)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if ContraMode then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		ContraMode = Read() ~= 0
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
