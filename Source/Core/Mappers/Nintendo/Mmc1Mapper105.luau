--!optimize 2
--!native

--[[
	Mapper 105 (NES-EVENT, Nintendo World Championships 1990), a port of MesenCE's MMC1_105: MMC1 with
	a PRG lock-out sequence on the CHR register's I bit, an outer/inner PRG split and a CPU-cycle IRQ
	timer whose period comes from the DIP switches.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc1 = require("./Mmc1")

const ExternalIrq = 1

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc1.Configure(Info)
	Config.DipSwitchCount = 4
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc1.NewCore(Cart)
	const State = Core.State
	const BaseInit = Core.Init
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local InitState = 0
	local IrqCounter = 0
	local IrqEnabled = false

	function Core.UpdateState()
		if InitState == 0 and not bit32.btest(State.ChrReg0, 0x10) then
			InitState = 1
		elseif InitState == 1 and bit32.btest(State.ChrReg0, 0x10) then
			InitState = 2
		end

		if bit32.btest(State.ChrReg0, 0x10) then
			IrqEnabled = false
			IrqCounter = 0
			Cart.ClearIrqSource(ExternalIrq)
		else
			IrqEnabled = true
		end

		const Access = if State.WramDisable then Cartridge.NoAccess else Cartridge.ReadWrite
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, if Cart.Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam, Access)

		if InitState == 2 then
			if bit32.btest(State.ChrReg0, 0x08) then
				-- MMC1 mode: the upper 128 KB
				const PrgReg = State.PrgReg % 0x8 + 0x08
				if State.PrgMode then
					if State.SlotSelect then
						Cart.SelectPrgPage(0, PrgReg)
						Cart.SelectPrgPage(1, 0x0F)
					else
						Cart.SelectPrgPage(0, 0x08)
						Cart.SelectPrgPage(1, PrgReg)
					end
				else
					Cart.SelectPrgPage2x(0, bit32.band(PrgReg, 0xFE))
				end
			else
				Cart.SelectPrgPage2x(0, bit32.band(State.ChrReg0, 0x06))
			end
		else
			Cart.SelectPrgPage2x(0, 0)
		end
	end

	function Core.Init()
		BaseInit()
		InitState = 0
		IrqCounter = 0
		IrqEnabled = false
		-- Set the I bit
		State.ChrReg0 = bit32.bor(State.ChrReg0, 0x10)
		Core.UpdateState()
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(InitState)
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		InitState = Read()
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
	end

	const function CpuClock()
		if IrqEnabled then
			IrqCounter += 1
			if IrqCounter >= 0x20000000 + Cart.GetDipSwitches() * 0x2000000 then
				Cart.SetIrqSource(ExternalIrq)
				IrqEnabled = false
			end
		end
	end

	const Hooks = Core.CreateHooks()
	Hooks.CpuClock = CpuClock
	return Hooks
end

return {
	Configure = Configure,
	Create = Create,
}
