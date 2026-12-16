--!optimize 2
--!native

--[[
	Mapper 57 (GK multicarts), a port of MesenCE's Mapper57: two registers ($8000 and $8800) select the PRG
	bank (16 KB or 32 KB), the 8 KB CHR bank and the mirroring.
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
	local Reg0 = 0
	local Reg1 = 0

	const function UpdateState()
		Cart.SetMirroringType(if bit32.btest(Reg1, 0x08) then Cartridge.Horizontal else Cartridge.Vertical)

		Cart.SelectChrPage(0, bit32.rshift(bit32.band(Reg0, 0x40), 3) + bit32.bor(Reg0, Reg1) % 0x8)

		if bit32.btest(Reg1, 0x10) then
			Cart.SelectPrgPage(0, bit32.band(bit32.rshift(Reg1, 5), 0x06))
			Cart.SelectPrgPage(1, bit32.band(bit32.rshift(Reg1, 5), 0x06) + 1)
		else
			Cart.SelectPrgPage(0, bit32.rshift(Reg1, 5) % 0x8)
			Cart.SelectPrgPage(1, bit32.rshift(Reg1, 5) % 0x8)
		end
	end

	const function Init()
		Reg0 = 0
		Reg1 = 0

		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0x8800)

		if Register == 0x8000 then
			Reg0 = Value
		elseif Register == 0x8800 then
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
