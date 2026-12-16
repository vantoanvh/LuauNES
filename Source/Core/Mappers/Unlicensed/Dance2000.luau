--!optimize 2
--!native

--[[
	Mapper 518 (Dance 2000), a port of MesenCE's Dance2000: PRG and mode registers at $5000/$5200, and a
	mode that switches the first 4 KB CHR bank by the nametable the PPU fetches from.

	Design Notes
		The nametable-driven CHR switch only affects the PPU and raises no IRQ, so GetDotsUntilIrq is
		math.huge and the PPU runs batched.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x1000,
		AllowRegisterRead = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const PrgPage = Cart.PrgPage
	const Memory = Cart.Memory

	local PrgReg = 0
	local Mode = 0
	local LastNt = 0

	-- MesenCE's InternalReadRam: the mapped byte, 0 when unmapped
	const function InternalReadRam(Address: number): number
		const Base = PrgPage[Address // 256]
		return if Base >= 0 then buffer.readu8(Memory, Base + Address % 256) else 0
	end

	const function UpdateState()
		Cart.SelectChrPage(0, LastNt)
		Cart.SelectChrPage(1, 1)
		if bit32.btest(Mode, 0x04) then
			Cart.SelectPrgPage2x(0, PrgReg % 0x8 * 2)
		else
			Cart.SelectPrgPage(0, PrgReg % 0x10)
			Cart.SelectPrgPage(1, 0)
		end
		Cart.SetMirroringType(if bit32.btest(Mode, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		PrgReg = 0
		Mode = 0
		LastNt = 0
		Cart.AddRegisterRange(0x5000, 0x5FFF, Cartridge.RegisterWrite)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterWrite)
		UpdateState()
	end

	const function VramAddressChange(Address: number)
		if bit32.btest(Mode, 0x02) then
			if bit32.band(Address, 0x3000) == 0x2000 then
				const CurrentNametable = bit32.rshift(Address, 11) % 0x2
				if CurrentNametable ~= LastNt then
					LastNt = CurrentNametable
					Cart.SelectChrPage(0, LastNt)
				end
			end
		elseif LastNt ~= 0 then
			LastNt = 0
			Cart.SelectChrPage(0, LastNt)
		end
	end

	const function GetDotsUntilIrq(): number
		return math.huge
	end

	const function ReadRegister(Address: number): number
		return if bit32.btest(PrgReg, 0x40) then Cart.GetOpenBus() else InternalReadRam(Address)
	end

	const function IsReadPlain(Address: number): boolean
		return Address < 0x8000 or not bit32.btest(PrgReg, 0x40)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address == 0x5000 then
			PrgReg = Value
			UpdateState()
		elseif Address == 0x5200 then
			Mode = Value
			if bit32.btest(Mode, 0x04) then
				UpdateState()
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Mode)
		Write(PrgReg)
		Write(LastNt)
	end

	const function Deserialize(Read: () -> number)
		Mode = Read()
		PrgReg = Read()
		LastNt = Read()
	end

	return {
		Init = Init,
		VramAddressChange = VramAddressChange,
		GetDotsUntilIrq = GetDotsUntilIrq,
		ReadRegister = ReadRegister,
		IsReadPlain = IsReadPlain,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
