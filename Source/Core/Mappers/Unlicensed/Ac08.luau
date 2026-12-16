--!optimize 2
--!native

--[[
	UNIF AC08, a port of MesenCE's Ac08: fixed 32 KB PRG at $8000, a switchable 8 KB PRG ROM bank at
	$6000 and the mirroring register at $4025.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local Reg = 0

	const function UpdateState()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, Reg, Cartridge.PrgRom)
	end

	const function Init()
		Cart.AddRegisterRange(0x4025, 0x4025, Cartridge.RegisterWrite)
		Reg = 0
		Cart.SelectPrgPage4x(0, -4)
		Cart.SelectChrPage(0, 0)
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		if Address == 0x4025 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x08) then Cartridge.Horizontal else Cartridge.Vertical)
		else
			if Address == 0x8001 then
				-- Green Beret
				Reg = (Value // 2) % 0x10
			else
				-- Castlevania
				Reg = Value % 0x10
			end
			UpdateState()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Reg)
	end

	const function Deserialize(Read: () -> number)
		Reg = Read()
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
