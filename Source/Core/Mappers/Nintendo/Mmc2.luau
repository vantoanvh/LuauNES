--!optimize 2
--!native

--[[
	Mapper 9 (MMC2), a port of MesenCE's MMC2: 8 KB switchable PRG, two 4 KB CHR halves each picking one
	of two banks through a latch the PPU sets by fetching tiles $FD/$FE ($0FD8/$0FE8, $1FD8-$1FDF/$1FE8-$1FEF).

	New also builds MMC4 (mapper 10, MesenCE's MMC4 subclass): 16 KB PRG banks and a left latch that
	reacts to $0FD8-$0FDF/$0FE8-$0FEF.

	Design Notes
		A latch change takes effect on the next VRAM address change, as in MesenCE. The latches raise no
		IRQ, so the PPU runs batched (GetDotsUntilIrq is infinite).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x1000,
	}
end

const function GetDotsUntilIrq(): number
	return math.huge
end

const function New(Cart: Cartridge.Cart, IsMmc4: boolean): Cartridge.Hooks
	const SelectChrPage = Cart.SelectChrPage

	local LeftLatch = 0
	local RightLatch = 0
	local PrgPage = 0
	local LeftChrPage0 = 0
	local LeftChrPage1 = 0
	local RightChrPage0 = 0
	local RightChrPage1 = 0
	local NeedChrUpdate = false

	const function Init()
		LeftLatch = 1
		RightLatch = 1
		LeftChrPage0 = Cart.GetPowerOnByte() % 0x20
		LeftChrPage1 = Cart.GetPowerOnByte() % 0x20
		RightChrPage0 = Cart.GetPowerOnByte() % 0x20
		RightChrPage1 = Cart.GetPowerOnByte() % 0x20
		NeedChrUpdate = false

		if IsMmc4 then
			Cart.SelectPrgPage(1, -1)
		else
			Cart.SelectPrgPage(1, -3)
			Cart.SelectPrgPage(2, -2)
			Cart.SelectPrgPage(3, -1)
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.rshift(Address, 12)
		if Register == 0xA then
			PrgPage = Value % 0x10
			Cart.SelectPrgPage(0, PrgPage)
		elseif Register == 0xB then
			LeftChrPage0 = Value % 0x20
			SelectChrPage(0, if LeftLatch == 0 then LeftChrPage0 else LeftChrPage1)
		elseif Register == 0xC then
			LeftChrPage1 = Value % 0x20
			SelectChrPage(0, if LeftLatch == 0 then LeftChrPage0 else LeftChrPage1)
		elseif Register == 0xD then
			RightChrPage0 = Value % 0x20
			SelectChrPage(1, if RightLatch == 0 then RightChrPage0 else RightChrPage1)
		elseif Register == 0xE then
			RightChrPage1 = Value % 0x20
			SelectChrPage(1, if RightLatch == 0 then RightChrPage0 else RightChrPage1)
		elseif Register == 0xF then
			Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
		end
	end

	-- MMC2's left latch only reacts to $0FD8 and $0FE8 exactly; MMC4's to $0FD8-$0FDF and $0FE8-$0FEF
	const LeftLatchMask = if IsMmc4 then 0xFFF8 else 0xFFFF

	const function VramAddressChange(Address: number)
		if NeedChrUpdate then
			SelectChrPage(0, if LeftLatch == 0 then LeftChrPage0 else LeftChrPage1)
			SelectChrPage(1, if RightLatch == 0 then RightChrPage0 else RightChrPage1)
			NeedChrUpdate = false
		end

		const LeftAddress = bit32.band(Address, LeftLatchMask)
		if LeftAddress == 0x0FD8 then
			LeftLatch = 0
			NeedChrUpdate = true
		elseif LeftAddress == 0x0FE8 then
			LeftLatch = 1
			NeedChrUpdate = true
		elseif Address >= 0x1FD8 and Address <= 0x1FDF then
			RightLatch = 0
			NeedChrUpdate = true
		elseif Address >= 0x1FE8 and Address <= 0x1FEF then
			RightLatch = 1
			NeedChrUpdate = true
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgPage)
		Write(LeftLatch)
		Write(RightLatch)
		Write(if NeedChrUpdate then 1 else 0)
		Write(LeftChrPage0)
		Write(LeftChrPage1)
		Write(RightChrPage0)
		Write(RightChrPage1)
	end

	const function Deserialize(Read: () -> number)
		PrgPage = Read()
		LeftLatch = Read()
		RightLatch = Read()
		NeedChrUpdate = Read() ~= 0
		LeftChrPage0 = Read()
		LeftChrPage1 = Read()
		RightChrPage0 = Read()
		RightChrPage1 = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		VramAddressChange = VramAddressChange,
		GetDotsUntilIrq = GetDotsUntilIrq,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return New(Cart, false)
end

return {
	Configure = Configure,
	Create = Create,
	New = New,
}
