--!optimize 2
--!native

--[[
	Mapper 32 (Irem G-101), a port of MesenCE's IremG101: two switchable 8 KB PRG banks with a swap mode,
	eight 1 KB CHR banks and mirroring; submapper 1 (Major League) has fixed one-screen mirroring and PRG
	mode.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const IsMajorLeague = Cart.Info.SubMapperId == 1

	local PrgReg0 = 0
	local PrgReg1 = 0
	local PrgMode = 0

	const function UpdatePrgMode()
		if PrgMode == 0 then
			Cart.SelectPrgPage(0, PrgReg0)
			Cart.SelectPrgPage(1, PrgReg1)
			Cart.SelectPrgPage(2, -2)
			Cart.SelectPrgPage(3, -1)
		else
			Cart.SelectPrgPage(0, -2)
			Cart.SelectPrgPage(1, PrgReg1)
			Cart.SelectPrgPage(2, PrgReg0)
			Cart.SelectPrgPage(3, -1)
		end
	end

	const function Init()
		PrgReg0 = 0
		PrgReg1 = 0
		PrgMode = 0

		Cart.SelectPrgPage(2, -2)
		Cart.SelectPrgPage(3, -1)

		if IsMajorLeague then
			-- CIRAM A10 is tied high
			Cart.SetMirroringType(Cartridge.ScreenAOnly)
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF000)
		if Register == 0x8000 then
			PrgReg0 = Value % 0x20
			Cart.SelectPrgPage(if PrgMode == 0 then 0 else 2, PrgReg0)
		elseif Register == 0x9000 then
			PrgMode = if IsMajorLeague then 0 else bit32.rshift(bit32.band(Value, 0x02), 1)
			UpdatePrgMode()
			Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif Register == 0xA000 then
			PrgReg1 = Value % 0x20
			Cart.SelectPrgPage(1, PrgReg1)
		elseif Register == 0xB000 then
			Cart.SelectChrPage(Address % 0x8, Value)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgMode)
		Write(PrgReg0)
		Write(PrgReg1)
	end

	const function Deserialize(Read: () -> number)
		PrgMode = Read()
		PrgReg0 = Read()
		PrgReg1 = Read()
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
