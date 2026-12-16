--!optimize 2
--!native

--[[
	Mapper 4 (MMC3/MMC6, and the MC-ACC clone on submapper 3), a port of MesenCE's MMC3 and McAcc.

	NewCore builds the MMC3 state and behavior for reuse by MMC3-based mappers (MesenCE subclasses
	MMC3): State holds the registers, and the Core's functions can be replaced before CreateHooks
	(SelectPrgPage, SelectChrPage, UpdatePrgMapping, UpdateChrMapping, UpdateMirroring, UpdateState,
	WriteRegister, TriggerIrq, VramAddressChange, Serialize, Deserialize), as MesenCE's virtual overrides.
	SelectPrgPage and SelectChrPage are BaseMapper's virtual single-page selects (the 2x/4x/8x selects stay
	non-virtual); the PRG pages -2 and -1 they receive are MesenCE's uint16 0xFFFE and 0xFFFF.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

export type State = {
	Registers: { number },
	Reg8000: number,
	RegA000: number,
	RegA001: number,
	CurrentRegister: number,
	PrgMode: number,
	ChrMode: number,
	IrqReloadValue: number,
	IrqCounter: number,
	IrqReload: boolean,
	IrqEnabled: boolean,
	WramEnabled: boolean,
	WramWriteProtected: boolean,
	A12LowClock: number,
	ForceRevAIrqs: boolean,
}

export type Core = {
	Cart: Cartridge.Cart,
	State: State,
	SelectPrgPage: (Slot: number, Page: number, MemoryType: number?) -> (),
	SelectChrPage: (Slot: number, Page: number, ChrType: number?) -> (),
	ResetMmc3: () -> (),
	UpdateMirroring: () -> (),
	UpdateChrMapping: () -> (),
	UpdatePrgMapping: () -> (),
	UpdateState: () -> (),
	Init: () -> (),
	WriteRegister: (Address: number, Value: number) -> (),
	TriggerIrq: () -> (),
	ClockIrqCounter: () -> (),
	IsA12RisingEdge: (Address: number) -> boolean,
	VramAddressChange: (Address: number) -> (),
	GetDotsUntilIrq: (() -> number)?,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
	CreateHooks: () -> Cartridge.Hooks,
}

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const IsMmc6 = Info.SubMapperId == 1
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
		SaveRamPageSize = if IsMmc6 then 0x200 else 0x2000,
		SaveRamSize = if IsMmc6 then 0x400 else 0x2000,
		VramHookA12Only = true,
	}
end

const function NewCore(Cart: Cartridge.Cart): Core
	const Info = Cart.Info
	const Registers: { number } = table.create(8, 0)
	Registers[0] = 0

	const Mmc3State = {
		Registers = Registers,
		Reg8000 = 0,
		RegA000 = 0,
		RegA001 = 0,
		CurrentRegister = 0,
		PrgMode = 0,
		ChrMode = 0,
		IrqReloadValue = 0,
		IrqCounter = 0,
		IrqReload = false,
		IrqEnabled = false,
		WramEnabled = false,
		WramWriteProtected = false,
		A12LowClock = 0,
		ForceRevAIrqs = false,
	}

	const Core = {} :: Core
	Core.Cart = Cart
	Core.State = Mmc3State
	Core.SelectPrgPage = Cart.SelectPrgPage
	Core.SelectChrPage = Cart.SelectChrPage

	function Core.ResetMmc3()
		const PowerOn = Cart.GetPowerOnByte
		Mmc3State.Reg8000 = PowerOn()
		Mmc3State.RegA000 = PowerOn()
		Mmc3State.RegA001 = PowerOn()
		Mmc3State.ChrMode = PowerOn() % 0x2
		Mmc3State.PrgMode = PowerOn() % 0x2
		Mmc3State.CurrentRegister = PowerOn()
		Registers[0] = PowerOn(0)
		Registers[1] = PowerOn(2)
		Registers[2] = PowerOn(4)
		Registers[3] = PowerOn(5)
		Registers[4] = PowerOn(6)
		Registers[5] = PowerOn(7)
		Registers[6] = PowerOn(0)
		Registers[7] = PowerOn(1)
		Mmc3State.IrqCounter = PowerOn()
		Mmc3State.IrqReloadValue = PowerOn()
		Mmc3State.IrqReload = bit32.btest(PowerOn(), 0x01)
		Mmc3State.IrqEnabled = bit32.btest(PowerOn(), 0x01)
		Mmc3State.WramEnabled = bit32.btest(PowerOn(), 0x01)
		Mmc3State.WramWriteProtected = bit32.btest(PowerOn(), 0x01)
	end

	function Core.UpdateMirroring()
		if Cart.GetMirroringType() ~= Cartridge.FourScreens then
			Cart.SetMirroringType(if bit32.btest(Mmc3State.RegA000, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
		end
	end

	function Core.UpdateChrMapping()
		const SelectChrPage = Core.SelectChrPage
		if Mmc3State.ChrMode == 0 then
			SelectChrPage(0, bit32.band(Registers[0], 0xFE))
			SelectChrPage(1, bit32.bor(Registers[0], 0x01))
			SelectChrPage(2, bit32.band(Registers[1], 0xFE))
			SelectChrPage(3, bit32.bor(Registers[1], 0x01))
			SelectChrPage(4, Registers[2])
			SelectChrPage(5, Registers[3])
			SelectChrPage(6, Registers[4])
			SelectChrPage(7, Registers[5])
		elseif Mmc3State.ChrMode == 1 then
			SelectChrPage(0, Registers[2])
			SelectChrPage(1, Registers[3])
			SelectChrPage(2, Registers[4])
			SelectChrPage(3, Registers[5])
			SelectChrPage(4, bit32.band(Registers[0], 0xFE))
			SelectChrPage(5, bit32.bor(Registers[0], 0x01))
			SelectChrPage(6, bit32.band(Registers[1], 0xFE))
			SelectChrPage(7, bit32.bor(Registers[1], 0x01))
		end
	end

	function Core.UpdatePrgMapping()
		const SelectPrgPage = Core.SelectPrgPage
		if Mmc3State.PrgMode == 0 then
			SelectPrgPage(0, Registers[6])
			SelectPrgPage(1, Registers[7])
			SelectPrgPage(2, -2)
			SelectPrgPage(3, -1)
		elseif Mmc3State.PrgMode == 1 then
			SelectPrgPage(0, -2)
			SelectPrgPage(1, Registers[7])
			SelectPrgPage(2, Registers[6])
			SelectPrgPage(3, -1)
		end
	end

	function Core.UpdateState()
		Mmc3State.CurrentRegister = Mmc3State.Reg8000 % 0x8
		Mmc3State.ChrMode = bit32.rshift(bit32.band(Mmc3State.Reg8000, 0x80), 7)
		Mmc3State.PrgMode = bit32.rshift(bit32.band(Mmc3State.Reg8000, 0x40), 6)

		if Info.MapperId == 4 and Info.SubMapperId == 1 then
			-- MMC6: two 512-byte RAM banks with separate read/write enables
			const RegA001 = Mmc3State.RegA001
			local FirstBankAccess = bit32.bor(if bit32.btest(RegA001, 0x10) then Cartridge.Write else 0, if bit32.btest(RegA001, 0x20) then Cartridge.Read else 0)
			local LastBankAccess = bit32.bor(if bit32.btest(RegA001, 0x40) then Cartridge.Write else 0, if bit32.btest(RegA001, 0x80) then Cartridge.Read else 0)
			if not bit32.btest(Mmc3State.Reg8000, 0x20) then
				FirstBankAccess = Cartridge.NoAccess
				LastBankAccess = Cartridge.NoAccess
			end
			for Index = 0, 3 do
				Cart.SetCpuMemoryMapping(0x7000 + Index * 0x400, 0x71FF + Index * 0x400, 0, Cartridge.SaveRam, FirstBankAccess)
				Cart.SetCpuMemoryMapping(0x7200 + Index * 0x400, 0x73FF + Index * 0x400, 1, Cartridge.SaveRam, LastBankAccess)
			end
		else
			Mmc3State.WramEnabled = bit32.btest(Mmc3State.RegA001, 0x80)
			Mmc3State.WramWriteProtected = bit32.btest(Mmc3State.RegA001, 0x40)

			if Info.SubMapperId == 0 then
				local Access = Cartridge.NoAccess
				if Mmc3State.WramEnabled then
					Access = if not Mmc3State.WramWriteProtected then Cartridge.ReadWrite else Cartridge.Read
				end
				if (Info.HasBattery and Cart.SaveRamSize > 0) or (not Info.HasBattery and Cart.WorkRamSize > 0) then
					Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, if Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam, Access)
				else
					Cart.RemoveCpuMemoryMapping(0x6000, 0x7FFF)
				end
			end
		end

		Core.UpdatePrgMapping()
		Core.UpdateChrMapping()
	end

	function Core.Init()
		-- Boards known to use the MMC3A revision get its IRQ behavior
		Mmc3State.ForceRevAIrqs = string.sub(Info.Chip, 1, 5) == "MMC3A"
		Core.ResetMmc3()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, if Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam)
		Core.UpdateState()
		Core.UpdateMirroring()
	end

	function Core.WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE001)
		if Register == 0x8000 then
			Mmc3State.Reg8000 = Value
			Core.UpdateState()
		elseif Register == 0x8001 then
			-- Registers 0 and 1 ignore bit 0
			Registers[Mmc3State.CurrentRegister] = if Mmc3State.CurrentRegister <= 1 then bit32.band(Value, 0xFE) else Value
			Core.UpdateState()
		elseif Register == 0xA000 then
			Mmc3State.RegA000 = Value
			Core.UpdateMirroring()
		elseif Register == 0xA001 then
			Mmc3State.RegA001 = Value
			Core.UpdateState()
		elseif Register == 0xC000 then
			Cart.SyncPpuForWrite()
			Mmc3State.IrqReloadValue = Value
		elseif Register == 0xC001 then
			Cart.SyncPpuForWrite()
			Mmc3State.IrqCounter = 0
			Mmc3State.IrqReload = true
		elseif Register == 0xE000 then
			Cart.SyncPpuForWrite()
			Mmc3State.IrqEnabled = false
			Cart.ClearIrqSource(ExternalIrq)
		else
			Cart.SyncPpuForWrite()
			Mmc3State.IrqEnabled = true
		end
	end

	function Core.TriggerIrq()
		Cart.SetIrqSource(ExternalIrq)
	end

	-- One counter clock: reload when 0 or flagged, else decrement; IRQ when it reaches 0
	function Core.ClockIrqCounter()
		const Previous = Mmc3State.IrqCounter
		if Previous == 0 or Mmc3State.IrqReload then
			Mmc3State.IrqCounter = Mmc3State.IrqReloadValue
		else
			Mmc3State.IrqCounter = Previous - 1
		end

		if Mmc3State.ForceRevAIrqs then
			-- MMC3 revision A: no IRQ when reloading 0 from a counter that was already 0
			if (Previous > 0 or Mmc3State.IrqReload) and Mmc3State.IrqCounter == 0 and Mmc3State.IrqEnabled then
				Core.TriggerIrq()
			end
		elseif Mmc3State.IrqCounter == 0 and Mmc3State.IrqEnabled then
			Core.TriggerIrq()
		end
		Mmc3State.IrqReload = false
	end

	-- A12 rises count only after A12 was low for at least 3 CPU cycles (MesenCE's IsA12RisingEdge)
	function Core.IsA12RisingEdge(Address: number): boolean
		if bit32.btest(Address, 0x1000) then
			const IsRisingEdge = Mmc3State.A12LowClock > 0 and Cart.GetPpuCycleCount() - Mmc3State.A12LowClock >= 3
			Mmc3State.A12LowClock = 0
			return IsRisingEdge
		elseif Mmc3State.A12LowClock == 0 then
			Mmc3State.A12LowClock = Cart.GetPpuCycleCount()
		end
		return false
	end

	function Core.VramAddressChange(Address: number)
		if Core.IsA12RisingEdge(Address) then
			Core.ClockIrqCounter()
		end
	end
	const BaseVramAddressChange = Core.VramAddressChange

	-- Counter clocks still needed for an IRQ, counting as revision B (which fires no later than A)
	function Core.GetDotsUntilIrq(): number
		if not Mmc3State.IrqEnabled then
			return math.huge
		end
		const Clocks = if Mmc3State.IrqCounter == 0 or Mmc3State.IrqReload then Mmc3State.IrqReloadValue + 1 else Mmc3State.IrqCounter
		return Cart.GetDotsUntilA12Rises(Clocks)
	end

	function Core.Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(Registers[Index])
		end
		Write(Mmc3State.A12LowClock)
		Write(Mmc3State.Reg8000)
		Write(Mmc3State.RegA000)
		Write(Mmc3State.RegA001)
		Write(Mmc3State.CurrentRegister)
		Write(Mmc3State.ChrMode)
		Write(Mmc3State.PrgMode)
		Write(Mmc3State.IrqReloadValue)
		Write(Mmc3State.IrqCounter)
		Write(if Mmc3State.IrqReload then 1 else 0)
		Write(if Mmc3State.IrqEnabled then 1 else 0)
		Write(if Mmc3State.WramEnabled then 1 else 0)
		Write(if Mmc3State.WramWriteProtected then 1 else 0)
	end

	function Core.Deserialize(Read: () -> number)
		for Index = 0, 7 do
			Registers[Index] = Read()
		end
		Mmc3State.A12LowClock = Read()
		Mmc3State.Reg8000 = Read()
		Mmc3State.RegA000 = Read()
		Mmc3State.RegA001 = Read()
		Mmc3State.CurrentRegister = Read()
		Mmc3State.ChrMode = Read()
		Mmc3State.PrgMode = Read()
		Mmc3State.IrqReloadValue = Read()
		Mmc3State.IrqCounter = Read()
		Mmc3State.IrqReload = Read() ~= 0
		Mmc3State.IrqEnabled = Read() ~= 0
		Mmc3State.WramEnabled = Read() ~= 0
		Mmc3State.WramWriteProtected = Read() ~= 0
	end

	function Core.CreateHooks(): Cartridge.Hooks
		const WriteRegister = Core.WriteRegister
		const function Init()
			Core.Init()
		end
		return {
			Init = Init,
			WriteRegister = WriteRegister,
			VramAddressChange = Core.VramAddressChange,
			GetDotsUntilIrq = Core.GetDotsUntilIrq,
			-- The base bus hook reads nothing but the IRQ counter's state
			DefersWriteSync = Core.VramAddressChange == BaseVramAddressChange,
			Serialize = Core.Serialize,
			Deserialize = Core.Deserialize,
		}
	end

	return Core
end

-- MC-ACC (submapper 3): clocks once per 8 A12 falling edges, on the first, with no low-time filter
const function MakeMcAcc(Core: Core)
	local PulseCounter = 0
	local PreviousAddress = 0
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize
	-- MC-ACC IRQ timing is not predicted: the PPU stays in step with the CPU
	Core.GetDotsUntilIrq = nil

	function Core.WriteRegister(Address: number, Value: number)
		if bit32.band(Address, 0xE001) == 0xC001 then
			PulseCounter = 0
		end
		BaseWriteRegister(Address, Value)
	end

	function Core.VramAddressChange(Address: number)
		if not bit32.btest(Address, 0x1000) and bit32.btest(PreviousAddress, 0x1000) then
			PulseCounter += 1
			if PulseCounter == 1 then
				const State = Core.State
				if State.IrqCounter == 0 or State.IrqReload then
					State.IrqCounter = State.IrqReloadValue
				else
					State.IrqCounter -= 1
				end
				if State.IrqCounter == 0 and State.IrqEnabled then
					Core.Cart.SetIrqSource(ExternalIrq)
				end
				State.IrqReload = false
			elseif PulseCounter == 8 then
				PulseCounter = 0
			end
		end
		PreviousAddress = Address
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(PulseCounter)
		Write(PreviousAddress)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		PulseCounter = Read()
		PreviousAddress = Read()
	end
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = NewCore(Cart)
	if Cart.Info.SubMapperId == 3 then
		MakeMcAcc(Core)
	end
	return Core.CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
	NewCore = NewCore,
}
