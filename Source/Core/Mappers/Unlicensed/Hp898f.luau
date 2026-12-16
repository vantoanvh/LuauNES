--!optimize 2
--!native

--[[
	Mapper 319 (HP-898F multicart), a port of MesenCE's Hp898f: CHR and PRG/mirroring registers at
	$6000-$7FFF (mirrored through $E000-$FFFF), with 16 KB or 32 KB PRG banking.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x6000,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local Reg0 = 0
	local Reg1 = 0

	const function UpdateState()
		const PrgReg = Reg1 // 8 % 0x8
		const PrgMask = bit32.band(Reg1 // 0x10, 0x04)
		const ChrMask = Reg0 % 0x2 * 4 + bit32.band(Reg0, 0x02)

		Cart.SelectChrPage(0, bit32.band(Reg0 // 0x10 % 0x8, bit32.bnot(ChrMask)))
		Cart.SelectPrgPage(0, bit32.band(PrgReg, bit32.bnot(PrgMask)))
		Cart.SelectPrgPage(1, bit32.bor(PrgReg, PrgMask))
		Cart.SetMirroringType(if bit32.btest(Reg1, 0x80) then Cartridge.Vertical else Cartridge.Horizontal)
	end

	const function Init()
		Reg0 = 0
		Reg1 = 0
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		if bit32.band(Address, 0x6000) == 0x6000 then
			if bit32.btest(Address, 0x04) then
				Reg1 = Value
			else
				Reg0 = Value
			end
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
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
