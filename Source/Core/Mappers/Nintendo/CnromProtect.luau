--!optimize 2
--!native

--[[
	Mapper 185 (CNROM with CHR copy protection), a port of MesenCE's CnromProtect: fixed 32 KB PRG, CHR
	ROM enabled or disabled by the latch value (heuristic on submapper 0, a fixed key on submappers 4-7).

	Design Notes
		While CHR is disabled, PPU reads of $0000-$1FFF see D0 pulled up (needed by Mighty Bomb Jack).
		The read hook depends only on register state and raises no IRQ, so the PPU runs batched.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		HasBusConflicts = true,
	}
end

const function GetDotsUntilIrq(): number
	return math.huge
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const SubMapperId = Cart.Info.SubMapperId
	const InternalReadVram = Cart.InternalReadVram

	local ChrEnabled = true

	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, Cart.GetPowerOnByte())
	end

	const function WriteRegister(_Address: number, Value: number)
		const Key = Value % 0x4
		ChrEnabled = (SubMapperId == 0 and Value % 0x10 ~= 0 and Value ~= 0x13)
			or (SubMapperId == 4 and Key == 0)
			or (SubMapperId == 5 and Key == 1)
			or (SubMapperId == 6 and Key == 2)
			or (SubMapperId == 7 and Key == 3)

		if ChrEnabled then
			Cart.SelectChrPage(0, 0)
		else
			Cart.RemovePpuMemoryMapping(0x0000, 0x1FFF)
		end
	end

	const function ReadVram(Address: number, _OperationType: number): number
		const Value = InternalReadVram(Address)
		if not ChrEnabled and Address < 0x2000 then
			return bit32.bor(Value, 0x01)
		end
		return Value
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if ChrEnabled then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		ChrEnabled = Read() ~= 0
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		ReadVram = ReadVram,
		GetDotsUntilIrq = GetDotsUntilIrq,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
