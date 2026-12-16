--!optimize 2
--!native

--[[
	Mapper 1 (MMC1), a port of MesenCE's MMC1: serial 5-bit register writes (consecutive-cycle writes
	ignored), PRG/CHR banking modes, SUROM 512 KB PRG and SOROM/SXROM work RAM banking.

	NewCore builds the MMC1 state and behavior for reuse by MMC1-based mappers (MesenCE subclasses
	MMC1): State holds the registers, and the Core's functions can be replaced before CreateHooks
	(SelectPrgPage, SelectChrPage, UpdateState, Init, WriteRegister, Serialize, Deserialize), as MesenCE's
	virtual overrides. SelectPrgPage and SelectChrPage are BaseMapper's virtual single-page selects
	(UpdateState's 2x selects stay non-virtual, as MesenCE's).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

export type State = {
	WriteBuffer: number,
	ShiftCount: number,
	WramDisable: boolean,
	ChrMode: boolean,
	PrgMode: boolean,
	SlotSelect: boolean,
	ChrReg0: number,
	ChrReg1: number,
	PrgReg: number,
	LastWriteCycle: number,
	ForceWramOn: boolean,
	LastChrReg: number,
}

export type Core = {
	Cart: Cartridge.Cart,
	State: State,
	SelectPrgPage: (Slot: number, Page: number, MemoryType: number?) -> (),
	SelectChrPage: (Slot: number, Page: number, ChrType: number?) -> (),
	ProcessRegisterWrite: (Address: number, Value: number) -> (),
	UpdateState: () -> (),
	Init: () -> (),
	WriteRegister: (Address: number, Value: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
	CreateHooks: () -> Cartridge.Hooks,
}

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x1000,
	}
end

const function NewCore(Cart: Cartridge.Cart): Core
	const Info = Cart.Info

	const Mmc1State = {
		WriteBuffer = 0,
		ShiftCount = 0,
		WramDisable = false,
		ChrMode = false,
		PrgMode = false,
		SlotSelect = false,
		ChrReg0 = 0,
		ChrReg1 = 0,
		PrgReg = 0,
		LastWriteCycle = 0,
		ForceWramOn = false,
		LastChrReg = 0,
	}

	const Core = {} :: Core
	Core.Cart = Cart
	Core.State = Mmc1State
	Core.SelectPrgPage = Cart.SelectPrgPage
	Core.SelectChrPage = Cart.SelectChrPage

	function Core.UpdateState()
		const ExtraReg = if Mmc1State.LastChrReg == 0xC000 and Mmc1State.ChrMode then Mmc1State.ChrReg1 else Mmc1State.ChrReg0
		-- 512 KB carts (SUROM) select the PRG half with bit 4 of the CHR register
		const PrgBankSelect = if Cart.PrgSize == 0x80000 then bit32.band(ExtraReg, 0x10) else 0

		const Access = if Mmc1State.WramDisable and not Mmc1State.ForceWramOn then Cartridge.NoAccess else Cartridge.ReadWrite
		const MemoryType = if Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam
		const RamSize = Cart.SaveRamSize + Cart.WorkRamSize
		if RamSize > 0x4000 then
			-- SXROM: 32 KB of save RAM
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, bit32.rshift(ExtraReg, 2) % 0x4, MemoryType, Access)
		elseif RamSize > 0x2000 then
			if Cart.SaveRamSize == 0x2000 and Cart.WorkRamSize == 0x2000 then
				-- SOROM: half of the 16 KB is battery backed
				Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, if bit32.btest(bit32.rshift(ExtraReg, 3), 0x01) then Cartridge.WorkRam else Cartridge.SaveRam, Access)
			else
				Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, bit32.rshift(ExtraReg, 2) % 0x2, MemoryType, Access)
			end
		elseif RamSize == 0 then
			Cart.RemoveCpuMemoryMapping(0x6000, 0x7FFF)
		else
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, MemoryType, Access)
		end

		const PrgReg = Mmc1State.PrgReg
		if Info.SubMapperId == 5 then
			-- SEROM/SHROM/SH1ROM: fixed 32 KB PRG
			Cart.SelectPrgPage2x(0, 0)
		elseif Mmc1State.PrgMode then
			if Mmc1State.SlotSelect then
				Core.SelectPrgPage(0, bit32.bor(PrgReg, PrgBankSelect))
				Core.SelectPrgPage(1, bit32.bor(0x0F, PrgBankSelect))
			else
				Core.SelectPrgPage(0, PrgBankSelect)
				Core.SelectPrgPage(1, bit32.bor(PrgReg, PrgBankSelect))
			end
		else
			Cart.SelectPrgPage2x(0, bit32.bor(bit32.band(PrgReg, 0xFE), PrgBankSelect))
		end

		const ChrReg0 = Mmc1State.ChrReg0
		if Mmc1State.ChrMode then
			Core.SelectChrPage(0, ChrReg0)
			Core.SelectChrPage(1, Mmc1State.ChrReg1)
		else
			Core.SelectChrPage(0, bit32.band(ChrReg0, 0x1E))
			Core.SelectChrPage(1, bit32.band(ChrReg0, 0x1E) + 1)
		end
	end

	function Core.ProcessRegisterWrite(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE000)
		if Register == 0x8000 then
			const Mirroring = Value % 0x4
			if Mirroring == 0 then
				Cart.SetMirroringType(Cartridge.ScreenAOnly)
			elseif Mirroring == 1 then
				Cart.SetMirroringType(Cartridge.ScreenBOnly)
			elseif Mirroring == 2 then
				Cart.SetMirroringType(Cartridge.Vertical)
			else
				Cart.SetMirroringType(Cartridge.Horizontal)
			end
			Mmc1State.SlotSelect = bit32.btest(Value, 0x04)
			Mmc1State.PrgMode = bit32.btest(Value, 0x08)
			Mmc1State.ChrMode = bit32.btest(Value, 0x10)
		elseif Register == 0xA000 then
			Mmc1State.LastChrReg = Address
			Mmc1State.ChrReg0 = Value % 0x20
		elseif Register == 0xC000 then
			Mmc1State.LastChrReg = Address
			Mmc1State.ChrReg1 = Value % 0x20
		else
			Mmc1State.PrgReg = Value % 0x10
			Mmc1State.WramDisable = bit32.btest(Value, 0x10)
		end
	end

	const function ProcessBitWrite(Address: number, Value: number)
		if bit32.btest(Value, 0x80) then
			-- Reset: clear the shift register and set bits 2-3 of $8000 (16 KB PRG mode, $8000 swappable)
			Mmc1State.ShiftCount = 0
			Mmc1State.WriteBuffer = 0
			Mmc1State.PrgMode = true
			Mmc1State.SlotSelect = true
			Core.UpdateState()
			return
		end

		Mmc1State.WriteBuffer = bit32.bor(bit32.rshift(Mmc1State.WriteBuffer, 1), bit32.band(bit32.lshift(Value, 4), 0x10))
		Mmc1State.ShiftCount += 1
		if Mmc1State.ShiftCount == 5 then
			Core.ProcessRegisterWrite(Address, Mmc1State.WriteBuffer)
			Core.UpdateState()
			Mmc1State.ShiftCount = 0
			Mmc1State.WriteBuffer = 0
		end
	end

	function Core.Init()
		-- At power on bits 2-3 of $8000 are set ($8000 is bank 0 and $C000 the last bank)
		Core.ProcessRegisterWrite(0x8000, bit32.bor(Cart.GetPowerOnByte(), 0x0C))
		Core.ProcessRegisterWrite(0xA000, Cart.GetPowerOnByte())
		Core.ProcessRegisterWrite(0xC000, Cart.GetPowerOnByte())
		-- MMC1B boards power on with work RAM disabled
		Core.ProcessRegisterWrite(0xE000, if string.find(Info.Board, "MMC1B", 1, true) then 0x10 else 0x00)
		-- MMC1A: work RAM is always enabled
		Mmc1State.ForceWramOn = Info.Board == "MMC1A"
		Mmc1State.LastChrReg = 0xA000
		Core.UpdateState()
	end

	function Core.WriteRegister(Address: number, Value: number)
		const CurrentCycle = Cart.GetCycleCount()
		-- Writes within 2 cycles of the previous one are ignored (the real write after a dummy write), except resets.
		-- After a soft reset restarts the cycle count, MesenCE's unsigned difference wraps: the write counts.
		const LastWriteCycle = Mmc1State.LastWriteCycle
		if bit32.btest(Value, 0x80) or CurrentCycle < LastWriteCycle or CurrentCycle - LastWriteCycle >= 2 then
			ProcessBitWrite(Address, Value)
		end
		Mmc1State.LastWriteCycle = CurrentCycle
	end

	function Core.Serialize(Write: (Value: number) -> ())
		Write(Mmc1State.WriteBuffer)
		Write(Mmc1State.ShiftCount)
		Write(if Mmc1State.WramDisable then 1 else 0)
		Write(if Mmc1State.ChrMode then 1 else 0)
		Write(if Mmc1State.PrgMode then 1 else 0)
		Write(if Mmc1State.SlotSelect then 1 else 0)
		Write(Mmc1State.ChrReg0)
		Write(Mmc1State.ChrReg1)
		Write(Mmc1State.PrgReg)
		Write(Mmc1State.LastWriteCycle)
		Write(Mmc1State.LastChrReg)
	end

	function Core.Deserialize(Read: () -> number)
		Mmc1State.WriteBuffer = Read()
		Mmc1State.ShiftCount = Read()
		Mmc1State.WramDisable = Read() ~= 0
		Mmc1State.ChrMode = Read() ~= 0
		Mmc1State.PrgMode = Read() ~= 0
		Mmc1State.SlotSelect = Read() ~= 0
		Mmc1State.ChrReg0 = Read()
		Mmc1State.ChrReg1 = Read()
		Mmc1State.PrgReg = Read()
		Mmc1State.LastWriteCycle = Read()
		Mmc1State.LastChrReg = Read()
	end

	function Core.CreateHooks(): Cartridge.Hooks
		const function Init()
			Core.Init()
		end
		return {
			Init = Init,
			WriteRegister = Core.WriteRegister,
			Serialize = Core.Serialize,
			Deserialize = Core.Deserialize,
		}
	end

	return Core
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return NewCore(Cart).CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
	NewCore = NewCore,
}
