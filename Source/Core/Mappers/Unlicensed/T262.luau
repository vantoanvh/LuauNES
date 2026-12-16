--!optimize 2
--!native

--[[
	BMC-T-262 (mapper 265), a port of MesenCE's T262: the address selects the outer bank, the PRG mode and
	the mirroring until address bit 13 locks them; the value selects the inner 16 KB bank.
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
	local Locked = false
	local Base = 0
	local Bank = 0
	local Mode = false

	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, 7)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(Address: number, Value: number)
		if not Locked then
			Base = bit32.bor(bit32.rshift(bit32.band(Address, 0x60), 2), bit32.rshift(bit32.band(Address, 0x100), 3))
			Mode = bit32.btest(Address, 0x80)
			Locked = bit32.btest(Address, 0x2000)

			Cart.SetMirroringType(if bit32.btest(Address, 0x02) then Cartridge.Horizontal else Cartridge.Vertical)
		end

		Bank = Value % 0x8

		Cart.SelectPrgPage(0, bit32.bor(Base, Bank))
		Cart.SelectPrgPage(1, bit32.bor(Base, if Mode then Bank else 7))
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if Locked then 1 else 0)
		Write(Base)
		Write(Bank)
		Write(if Mode then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		Locked = Read() ~= 0
		Base = Read()
		Bank = Read()
		Mode = Read() ~= 0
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
