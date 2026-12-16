--!optimize 2
--!native

--[[
	Mappers 21, 22, 23, 25, 27 and 183 (VRC2/VRC4), a port of MesenCE's VRC2_4: 8 KB PRG banks with a
	VRC4 swap mode, eight 1 KB CHR banks from nibble register pairs, mirroring, the VRC4 IRQ counter, the
	VRC2 microwire latch at $6000-$6FFF and mapper 183's switchable PRG ROM at $6000-$7FFF.

	Design Notes
		The board variant follows the mapper and submapper; submapper 0 of mappers 21, 23 and 25 uses
		MesenCE's heuristics, which OR the address lines of the variants sharing the mapper number.
		The CPU clock hook is left out when MesenCE's clock hook would never run the IRQ counter.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewVrcIrq = require("./VrcIrq")

-- MesenCE's VRCVariant order (comparisons use it)
const Vrc2a = 0
const Vrc2b = 1
const Vrc2c = 2
const Vrc4a = 3
const Vrc4b = 4
const Vrc4c = 5
const Vrc4d = 6
const Vrc4e = 7
const Vrc4f = 8
const Vrc4Mapper27 = 9
const Vrc4Mapper183 = 10

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
		AllowRegisterRead = true,
	}
end

const function DetectVariant(MapperId: number, SubMapperId: number): number
	if MapperId == 22 then
		return Vrc2a
	elseif MapperId == 23 then
		if SubMapperId == 1 then
			return Vrc4f
		elseif SubMapperId == 2 then
			return Vrc4e
		end
		return Vrc2b
	elseif MapperId == 25 then
		if SubMapperId == 2 then
			return Vrc4d
		elseif SubMapperId == 3 then
			return Vrc2c
		end
		return Vrc4b
	elseif MapperId == 27 then
		return Vrc4Mapper27
	elseif MapperId == 183 then
		return Vrc4Mapper183
	end
	-- Mapper 21 (and MesenCE's default)
	return if SubMapperId == 2 then Vrc4c else Vrc4a
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Info = Cart.Info
	const Variant = DetectVariant(Info.MapperId, Info.SubMapperId)
	const UseHeuristics = Info.SubMapperId == 0 and Info.MapperId ~= 22 and Info.MapperId ~= 27 and Info.MapperId ~= 183
	-- Only VRC4 has IRQs
	const HasIrq = (UseHeuristics and Info.MapperId ~= 22) or Variant >= Vrc4a
	const HasMicrowire = not UseHeuristics and Variant <= Vrc2c and Cart.WorkRamSize == 0 and Cart.SaveRamSize == 0
	const Irq = NewVrcIrq(Cart)

	local PrgReg0 = 0
	local PrgReg1 = 0
	local PrgMode = 0
	local Latch = 0
	const HiChrRegs: { number } = table.create(8, 0)
	HiChrRegs[0] = 0
	const LoChrRegs: { number } = table.create(8, 0)
	LoChrRegs[0] = 0

	const function UpdateState()
		for Index = 0, 7 do
			local Page = LoChrRegs[Index] + HiChrRegs[Index] * 0x10
			if Variant == Vrc2a then
				-- VRC2a ignores the low bit of the CHR registers
				Page = bit32.rshift(Page, 1)
			end
			Cart.SelectChrPage(Index, Page)
		end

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

	-- The register address with the variant's A0/A1 lines moved to bits 0 and 1
	const function TranslateAddress(Address: number): number
		local A0: number
		local A1: number

		if UseHeuristics then
			if Variant == Vrc2c or Variant == Vrc4b or Variant == Vrc4d then
				-- Mapper 25: VRC2c/VRC4b ORed with VRC4d
				A0 = bit32.bor(bit32.rshift(Address, 1) % 0x2, bit32.rshift(Address, 3) % 0x2)
				A1 = bit32.bor(Address % 0x2, bit32.rshift(Address, 2) % 0x2)
			elseif Variant == Vrc4a or Variant == Vrc4c then
				-- Mapper 21: VRC4a ORed with VRC4c
				A0 = bit32.bor(bit32.rshift(Address, 1) % 0x2, bit32.rshift(Address, 6) % 0x2)
				A1 = bit32.bor(bit32.rshift(Address, 2) % 0x2, bit32.rshift(Address, 7) % 0x2)
			else
				-- Mapper 23: VRC2b/VRC4f ORed with VRC4e
				A0 = bit32.bor(Address % 0x2, bit32.rshift(Address, 2) % 0x2)
				A1 = bit32.bor(bit32.rshift(Address, 1) % 0x2, bit32.rshift(Address, 3) % 0x2)
			end
		elseif Variant == Vrc2a or Variant == Vrc2c or Variant == Vrc4b then
			A0 = bit32.rshift(Address, 1) % 0x2
			A1 = Address % 0x2
		elseif Variant == Vrc4Mapper27 or Variant == Vrc2b or Variant == Vrc4f then
			A0 = Address % 0x2
			A1 = bit32.rshift(Address, 1) % 0x2
		elseif Variant == Vrc4d then
			A0 = bit32.rshift(Address, 3) % 0x2
			A1 = bit32.rshift(Address, 2) % 0x2
		elseif Variant == Vrc4a then
			A0 = bit32.rshift(Address, 1) % 0x2
			A1 = bit32.rshift(Address, 2) % 0x2
		elseif Variant == Vrc4c then
			A0 = bit32.rshift(Address, 6) % 0x2
			A1 = bit32.rshift(Address, 7) % 0x2
		else
			-- VRC4e and mapper 183
			A0 = bit32.rshift(Address, 2) % 0x2
			A1 = bit32.rshift(Address, 3) % 0x2
		end

		return bit32.band(Address, 0xFF00) + A1 * 2 + A0
	end

	const function Init()
		const PowerOn = Cart.GetPowerOnByte
		-- PRG mode only exists on VRC4
		PrgMode = if Variant >= Vrc4a then PowerOn() % 0x2 else 0
		PrgReg0 = PowerOn() % 0x20
		PrgReg1 = PowerOn() % 0x20
		Latch = 0

		for Index = 0, 7 do
			LoChrRegs[Index] = PowerOn() % 0x10
			HiChrRegs[Index] = PowerOn() % 0x20
		end

		UpdateState()

		Cart.RemoveRegisterRange(0, 0xFFFF, Cartridge.RegisterRead)
		if HasMicrowire then
			Cart.AddRegisterRange(0x6000, 0x6FFF, Cartridge.RegisterAny)
		elseif Variant == Vrc4Mapper183 then
			Cart.AddRegisterRange(0x6000, 0x7FFF, Cartridge.RegisterWrite)
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, PowerOn() % 0x10, Cartridge.PrgRom, Cartridge.Read)
		end
	end

	-- Microwire interface ($6000-$6FFF, VRC2 only)
	const function ReadRegister(_Address: number): number
		return Latch + bit32.band(Cart.GetOpenBus(), 0xFE)
	end

	const function IsReadPlain(Address: number): boolean
		return not HasMicrowire or Address >= 0x7000
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if Variant == Vrc4Mapper183 then
				Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, Address % 0x10, Cartridge.PrgRom, Cartridge.Read)
			else
				-- Microwire interface ($6000-$6FFF, VRC2 only)
				Latch = Value % 0x2
			end
			return
		end

		const Register = bit32.band(TranslateAddress(Address), 0xF00F)

		if Register >= 0x8000 and Register <= 0x8006 then
			PrgReg0 = Value % 0x20
		elseif (Variant <= Vrc2c and Register >= 0x9000 and Register <= 0x9003) or (Variant >= Vrc4a and Register >= 0x9000 and Register <= 0x9001) then
			-- Certain VRC2 games only use the first bit for mirroring
			const Mirroring = if not UseHeuristics and Variant <= Vrc2c then Value % 0x2 else Value % 0x4
			if Mirroring == 0 then
				Cart.SetMirroringType(Cartridge.Vertical)
			elseif Mirroring == 1 then
				Cart.SetMirroringType(Cartridge.Horizontal)
			elseif Mirroring == 2 then
				Cart.SetMirroringType(Cartridge.ScreenAOnly)
			else
				Cart.SetMirroringType(Cartridge.ScreenBOnly)
			end
		elseif Variant >= Vrc4a and Register >= 0x9002 and Register <= 0x9003 then
			PrgMode = bit32.rshift(Value, 1) % 0x2
		elseif Register >= 0xA000 and Register <= 0xA006 then
			PrgReg1 = Value % 0x20
		elseif Register >= 0xB000 and Register <= 0xE006 then
			const RegNumber = (bit32.rshift(Register, 12) % 0x8 - 3) * 2 + bit32.rshift(Register, 1) % 0x2
			if Register % 0x2 == 0 then
				LoChrRegs[RegNumber] = Value % 0x10
			else
				HiChrRegs[RegNumber] = Value % 0x20
			end
		elseif Register == 0xF000 then
			Irq.SetReloadValueNibble(Value, false)
		elseif Register == 0xF001 then
			Irq.SetReloadValueNibble(Value, true)
		elseif Register == 0xF002 then
			Irq.SetControlValue(Value)
		elseif Register == 0xF003 then
			Irq.AcknowledgeIrq()
		end

		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(LoChrRegs[Index])
		end
		for Index = 0, 7 do
			Write(HiChrRegs[Index])
		end
		Write(PrgReg0)
		Write(PrgReg1)
		Write(PrgMode)
		Write(Latch)
		Irq.Serialize(Write)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			LoChrRegs[Index] = Read()
		end
		for Index = 0, 7 do
			HiChrRegs[Index] = Read()
		end
		PrgReg0 = Read()
		PrgReg1 = Read()
		PrgMode = Read()
		Latch = Read()
		Irq.Deserialize(Read)
	end

	return {
		Init = Init,
		CpuClock = if HasIrq then Irq.ProcessCpuClock else nil,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		IsReadPlain = IsReadPlain,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
