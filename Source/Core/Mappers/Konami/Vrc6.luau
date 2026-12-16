--!optimize 2
--!native

--[[
	Mappers 24 and 26 (VRC6a/VRC6b), a port of MesenCE's VRC6: a 16 KB and an 8 KB switchable PRG bank,
	eight 1 KB CHR registers combined by the banking mode (which also picks CIRAM or CHR ROM nametables),
	work RAM enable, the VRC IRQ counter and the VRC6 expansion audio. VRC6b swaps address lines A0/A1.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewVrc6Audio = require("@Core/Mappers/Audio/Vrc6Audio")
const NewVrcIrq = require("./VrcIrq")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Info = Cart.Info
	const IsVrc6b = Info.MapperId == 26
	const RamType = if Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam
	const Irq = NewVrcIrq(Cart)
	const Audio = NewVrc6Audio(Cart)

	local BankingMode = 0
	const ChrRegisters: { number } = table.create(8, 0)
	ChrRegisters[0] = 0

	const function UpdatePrgRamAccess()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, RamType, if BankingMode >= 0x80 then Cartridge.ReadWrite else Cartridge.NoAccess)
	end

	-- CHR ROM page Page at nametable Bank ($2000 and its $3000 mirror)
	const function SetPpuMapping(Bank: number, Page: number)
		Cart.SetPpuMemoryMapping(0x2000 + Bank * 0x400, 0x23FF + Bank * 0x400, Page)
		Cart.SetPpuMemoryMapping(0x3000 + Bank * 0x400, 0x33FF + Bank * 0x400, Page)
	end

	const function UpdatePpuBanking()
		const Paired = bit32.btest(BankingMode, 0x20)
		const OrMask = if Paired then 1 else 0
		const function Even(Value: number): number
			return if Paired then Value - Value % 2 else Value
		end

		const Mode = BankingMode % 4
		if Mode == 0 then
			for Slot = 0, 7 do
				Cart.SelectChrPage(Slot, ChrRegisters[Slot])
			end
		elseif Mode == 1 then
			for Pair = 0, 3 do
				Cart.SelectChrPage(Pair * 2, Even(ChrRegisters[Pair]))
				Cart.SelectChrPage(Pair * 2 + 1, bit32.bor(Even(ChrRegisters[Pair]), OrMask))
			end
		else
			for Slot = 0, 3 do
				Cart.SelectChrPage(Slot, ChrRegisters[Slot])
			end
			Cart.SelectChrPage(4, Even(ChrRegisters[4]))
			Cart.SelectChrPage(5, bit32.bor(Even(ChrRegisters[4]), OrMask))
			Cart.SelectChrPage(6, Even(ChrRegisters[5]))
			Cart.SelectChrPage(7, bit32.bor(Even(ChrRegisters[5]), OrMask))
		end

		const Register6 = ChrRegisters[6]
		const Register7 = ChrRegisters[7]
		const Low6 = Register6 - Register6 % 2
		const Low7 = Register7 - Register7 % 2
		const Layout = bit32.band(BankingMode, 0x2F)
		const SubMode = BankingMode % 8
		if bit32.btest(BankingMode, 0x10) then
			-- CHR ROM nametables
			if Layout == 0x20 or Layout == 0x27 then
				SetPpuMapping(0, Low6)
				SetPpuMapping(1, Low6 + 1)
				SetPpuMapping(2, Low7)
				SetPpuMapping(3, Low7 + 1)
			elseif Layout == 0x23 or Layout == 0x24 then
				SetPpuMapping(0, Low6)
				SetPpuMapping(1, Low7)
				SetPpuMapping(2, Low6 + 1)
				SetPpuMapping(3, Low7 + 1)
			elseif Layout == 0x28 or Layout == 0x2F then
				SetPpuMapping(0, Low6)
				SetPpuMapping(1, Low6)
				SetPpuMapping(2, Low7)
				SetPpuMapping(3, Low7)
			elseif Layout == 0x2B or Layout == 0x2C then
				SetPpuMapping(0, Low6 + 1)
				SetPpuMapping(1, Low7 + 1)
				SetPpuMapping(2, Low6 + 1)
				SetPpuMapping(3, Low7 + 1)
			elseif SubMode == 0 or SubMode == 6 or SubMode == 7 then
				SetPpuMapping(0, Register6)
				SetPpuMapping(1, Register6)
				SetPpuMapping(2, Register7)
				SetPpuMapping(3, Register7)
			elseif SubMode == 1 or SubMode == 5 then
				SetPpuMapping(0, ChrRegisters[4])
				SetPpuMapping(1, ChrRegisters[5])
				SetPpuMapping(2, Register6)
				SetPpuMapping(3, Register7)
			else
				SetPpuMapping(0, Register6)
				SetPpuMapping(1, Register7)
				SetPpuMapping(2, Register6)
				SetPpuMapping(3, Register7)
			end
		else
			-- Regular nametables (CIRAM)
			if Layout == 0x20 or Layout == 0x27 then
				Cart.SetMirroringType(Cartridge.Vertical)
			elseif Layout == 0x23 or Layout == 0x24 then
				Cart.SetMirroringType(Cartridge.Horizontal)
			elseif Layout == 0x28 or Layout == 0x2F then
				Cart.SetMirroringType(Cartridge.ScreenAOnly)
			elseif Layout == 0x2B or Layout == 0x2C then
				Cart.SetMirroringType(Cartridge.ScreenBOnly)
			elseif SubMode == 0 or SubMode == 6 or SubMode == 7 then
				Cart.SetNametables(Register6 % 2, Register6 % 2, Register7 % 2, Register7 % 2)
			elseif SubMode == 1 or SubMode == 5 then
				Cart.SetNametables(ChrRegisters[4] % 2, ChrRegisters[5] % 2, Register6 % 2, Register7 % 2)
			else
				Cart.SetNametables(Register6 % 2, Register7 % 2, Register6 % 2, Register7 % 2)
			end
		end
		UpdatePrgRamAccess()
	end

	const function Init()
		Irq.Reset()
		Cart.SelectPrgPage(3, -1)
	end

	const function WriteRegister(Address: number, Value: number)
		if IsVrc6b then
			Address = Address - Address % 4 + Address % 2 * 2 + Address // 2 % 2
		end

		const Register = bit32.band(Address, 0xF003)
		const Group = Register // 0x1000
		if Group == 0x8 then
			Cart.SelectPrgPage2x(0, Value % 0x10 * 2)
		elseif Register == 0xB003 then
			BankingMode = Value
			UpdatePpuBanking()
		elseif Group <= 0xB then
			Audio.WriteRegister(Register, Value)
		elseif Group == 0xC then
			Cart.SelectPrgPage(2, Value % 0x20)
		elseif Group == 0xD then
			ChrRegisters[Register % 4] = Value
			UpdatePpuBanking()
		elseif Group == 0xE then
			ChrRegisters[4 + Register % 4] = Value
			UpdatePpuBanking()
		elseif Register == 0xF000 then
			Irq.SetReloadValue(Value)
		elseif Register == 0xF001 then
			Irq.SetControlValue(Value)
		elseif Register == 0xF002 then
			Irq.AcknowledgeIrq()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(ChrRegisters[Index])
		end
		Irq.Serialize(Write)
		Audio.Serialize(Write)
		Write(BankingMode)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			ChrRegisters[Index] = Read()
		end
		Irq.Deserialize(Read)
		Audio.Deserialize(Read)
		BankingMode = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		CpuClock = Irq.ProcessCpuClock,
		CatchUpAudio = Audio.CatchUp,
		ReportVoices = Audio.ReportVoices,
		ShiftCycles = Audio.ShiftCycles,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
