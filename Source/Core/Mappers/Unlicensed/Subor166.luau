--!optimize 2
--!native

--[[
	Mappers 166 and 167 (Subor), a port of MesenCE's Subor166: four registers select 32 KB NROM, inverted
	UNROM or UNROM banking; mapper 167 swaps the NROM halves and fixes bank $20 at $C000.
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
	const AltMode = Cart.Info.MapperId == 167

	local Reg0 = 0
	local Reg1 = 0
	local Reg2 = 0
	local Reg3 = 0

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE000)

		if Register == 0x8000 then
			Reg0 = bit32.band(Value, 0x10)
		elseif Register == 0xA000 then
			Reg1 = bit32.band(Value, 0x1C)
		elseif Register == 0xC000 then
			Reg2 = Value % 0x20
		elseif Register == 0xE000 then
			Reg3 = Value % 0x20
		end

		const OuterBank = bit32.band(bit32.bxor(Reg0, Reg1), 0x10) * 2
		const InnerBank = bit32.bxor(Reg2, Reg3)

		if bit32.btest(Reg1, 0x08) then
			-- 32 KB NROM
			const Bank = bit32.band(bit32.bor(OuterBank, InnerBank), 0xFE)

			Cart.SelectPrgPage(0, if AltMode then Bank + 1 else Bank)
			Cart.SelectPrgPage(1, if AltMode then Bank else Bank + 1)
		elseif bit32.btest(Reg1, 0x04) then
			-- 512 KB inverted UNROM (mapper 180)
			Cart.SelectPrgPage(0, 0x1F)
			Cart.SelectPrgPage(1, bit32.bor(OuterBank, InnerBank))
		else
			-- 512 KB UNROM
			Cart.SelectPrgPage(0, bit32.bor(OuterBank, InnerBank))
			Cart.SelectPrgPage(1, if AltMode then 0x20 else 0x07)
		end
	end

	const function Init()
		Reg0 = 0
		Reg1 = 0
		Reg2 = 0
		Reg3 = 0
		WriteRegister(0x8000, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Reg0)
		Write(Reg1)
		Write(Reg2)
		Write(Reg3)
	end

	const function Deserialize(Read: () -> number)
		Reg0 = Read()
		Reg1 = Read()
		Reg2 = Read()
		Reg3 = Read()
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
