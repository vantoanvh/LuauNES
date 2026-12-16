--!optimize 2
--!native

--[[
	Mapper 530 (AX5705), a port of MesenCE's Ax5705: two switchable 8 KB PRG banks and eight 1 KB CHR
	banks written a nibble at a time, with scrambled data lines on the PRG and CHR high bits.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

-- Register (address & $F00E) to CHR bank index
const ChrRegisterIndex = {
	[0xA008] = 0,
	[0xA00A] = 1,
	[0xC000] = 2,
	[0xC002] = 3,
	[0xC008] = 4,
	[0xC00A] = 5,
	[0xE000] = 6,
	[0xE002] = 7,
}

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
	}
end

-- The dump mixes PRG data lines: bits 1 and 3 are swapped
const function UnscramblePrg(Value: number): number
	return bit32.band(Value, 0x02) * 4 + bit32.band(Value, 0x08) // 4 + bit32.band(Value, 0x05)
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const ChrReg: { number } = table.create(8, 0)
	ChrReg[0] = 0

	const function UpdateChrReg(Index: number, Value: number, Low: boolean)
		if Low then
			ChrReg[Index] = bit32.band(ChrReg[Index], 0xF0) + Value % 0x10
		else
			-- Bits 1 and 2 of the high nibble are swapped
			const High = bit32.band(Value, 0x04) // 2 + bit32.band(Value, 0x02) * 2 + bit32.band(Value, 0x09)
			ChrReg[Index] = ChrReg[Index] % 0x10 + High * 0x10
		end
		Cart.SelectChrPage(Index, ChrReg[Index])
	end

	const function Init()
		for Index = 0, 7 do
			ChrReg[Index] = 0
		end

		Cart.SelectPrgPage(2, -2)
		Cart.SelectPrgPage(3, -1)

		for Index = 0, 7 do
			Cart.SelectChrPage(Index, ChrReg[Index])
		end
	end

	const function WriteRegister(Address: number, Value: number)
		if Address >= 0xA008 then
			if const Index = ChrRegisterIndex[bit32.band(Address, 0xF00E)] then
				UpdateChrReg(Index, Value, Address % 0x2 == 0)
			end
		else
			const Register = bit32.band(Address, 0xF00F)
			if Register == 0x8000 then
				Cart.SelectPrgPage(0, UnscramblePrg(Value))
			elseif Register == 0x8008 then
				Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
			elseif Register == 0xA000 then
				Cart.SelectPrgPage(1, UnscramblePrg(Value))
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(ChrReg[Index])
		end
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			ChrReg[Index] = Read()
		end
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
