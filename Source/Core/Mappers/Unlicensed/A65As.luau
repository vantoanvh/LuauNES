--!optimize 2
--!native

--[[
	Mapper 285 (A65AS multicart), a port of MesenCE's A65AS: one register selecting 32 KB or UNROM-like
	16 KB PRG banking and the mirroring.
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
	const function WriteRegister(_Address: number, Value: number)
		if bit32.btest(Value, 0x40) then
			Cart.SelectPrgPage2x(0, bit32.band(Value, 0x1E))
		else
			const Outer = bit32.band(Value, 0x30) // 2
			Cart.SelectPrgPage(0, Outer + Value % 0x8)
			Cart.SelectPrgPage(1, Outer + 0x07)
		end

		if bit32.btest(Value, 0x80) then
			Cart.SetMirroringType(if bit32.btest(Value, 0x20) then Cartridge.ScreenBOnly else Cartridge.ScreenAOnly)
		else
			Cart.SetMirroringType(if bit32.btest(Value, 0x08) then Cartridge.Horizontal else Cartridge.Vertical)
		end
	end

	const function Init()
		Cart.SelectChrPage(0, 0)
		WriteRegister(0x8000, 0)
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
