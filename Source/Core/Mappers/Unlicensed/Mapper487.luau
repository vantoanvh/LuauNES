--!optimize 2
--!native

--[[
	Mapper 487, a port of MesenCE's Mapper487: an outer bank register ($4180-style) and a NINA-03-style
	inner register at $4100-$5FFF, or a Color Dreams-style inner register at $8000-$FFFF when the second
	PRG/CHR set is selected.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x4100,
		RegisterEnd = 0x5FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local Reg0 = 0
	local Reg1 = 0

	const function UpdateState()
		local Prg = bit32.band(Reg1, 0x1E)
		local Chr = bit32.band(Reg1, 0x1E) * 4 + Reg0 % 0x4

		if bit32.btest(Reg1, 0x40) then
			-- 64 KB banks: the inner bank gives A15
			Prg += bit32.rshift(bit32.band(Reg0, 0x08), 3)
			Chr = bit32.bor(Chr, bit32.band(Reg0, 0x04))
		else
			-- 32 KB banks: the outer bank's LSB gives A15
			Prg += Reg1 % 0x2
			Chr = bit32.bor(Chr, Reg1 % 0x2 * 4)
		end

		if bit32.btest(Reg1, 0x20) then
			-- The second PRG/CHR set skips the first 512 KB
			Prg += 0x10
			Chr += 0x40
		end

		Cart.SelectPrgPage(0, Prg)
		Cart.SelectChrPage(0, Chr)

		Cart.SetMirroringType(if bit32.btest(Reg1, 0x80) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		Cart.AddRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterWrite)
		UpdateState()
	end

	const function Reset(_SoftReset: boolean)
		Reg0 = 0
		Reg1 = 0
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x6000 then
			if bit32.btest(Address, 0x100) then
				if bit32.btest(Address, 0x80) then
					Reg1 = Value
				elseif not bit32.btest(Reg1, 0x20) then
					-- NINA-03-style register
					Reg0 = Value % 0x10
				end

				UpdateState()
			end
		elseif bit32.btest(Reg1, 0x20) then
			-- Color Dreams-style register
			Reg0 = Value % 0x2 * 8 + bit32.rshift(bit32.band(Value, 0x70), 4)
			UpdateState()
		end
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
