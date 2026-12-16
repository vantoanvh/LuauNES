--!optimize 2
--!native

--[[
	Mappers 75 and 151 (VRC1), a port of MesenCE's VRC1: three 8 KB switchable PRG banks, two 4 KB CHR
	banks with a fifth bit in $9000, and mirroring (ignored on 4-screen boards).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x1000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local ChrBank0 = 0
	local ChrBank1 = 0

	const function UpdateChrBanks()
		Cart.SelectChrPage(0, ChrBank0)
		Cart.SelectChrPage(1, ChrBank1)
	end

	const function Init()
		Cart.SelectPrgPage(3, -1)
	end

	-- MesenCE allows oversized PRG: the PRG registers keep all 8 bits
	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF000)
		if Register == 0x8000 then
			Cart.SelectPrgPage(0, Value)
		elseif Register == 0x9000 then
			if Cart.GetMirroringType() ~= Cartridge.FourScreens then
				Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
			end
			ChrBank0 = ChrBank0 % 0x10 + bit32.band(Value, 0x02) * 0x08
			ChrBank1 = ChrBank1 % 0x10 + bit32.band(Value, 0x04) * 0x04
			UpdateChrBanks()
		elseif Register == 0xA000 then
			Cart.SelectPrgPage(1, Value)
		elseif Register == 0xC000 then
			Cart.SelectPrgPage(2, Value)
		elseif Register == 0xE000 then
			ChrBank0 = bit32.band(ChrBank0, 0x10) + Value % 0x10
			UpdateChrBanks()
		elseif Register == 0xF000 then
			ChrBank1 = bit32.band(ChrBank1, 0x10) + Value % 0x10
			UpdateChrBanks()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(ChrBank0)
		Write(ChrBank1)
	end

	const function Deserialize(Read: () -> number)
		ChrBank0 = Read()
		ChrBank1 = Read()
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
