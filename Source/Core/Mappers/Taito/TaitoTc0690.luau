--!optimize 2
--!native

--[[
	Mapper 48 (Taito TC0690), a port of MesenCE's TaitoTc0690 on the MMC3 core: TC0190 banking with the
	MMC3 A12 scanline counter, whose IRQ fires a few CPU cycles late (6 on submapper 1, else 22).

	Design Notes
		The delayed IRQ is counted down by the CPU clock hook from the PPU-side counter trigger; its timing
		is not predicted, so the PPU stays in step with the CPU (no GetDotsUntilIrq).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const ExternalIrq = 1

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize
	const IsSubmapper1 = Cart.Info.SubMapperId == 1
	-- 6 cycles remove the shaking in The Jetsons, 21-22 suit The Flintstones and Captain Saver
	const IrqDelayCycles = if IsSubmapper1 then 6 else 22
	const ReloadAdjust = if IsSubmapper1 then 1 else 0

	local IrqDelay = 0

	function Core.TriggerIrq()
		IrqDelay = IrqDelayCycles
	end

	const function CpuClock()
		if IrqDelay > 0 then
			IrqDelay -= 1
			if IrqDelay == 0 then
				Cart.SetIrqSource(ExternalIrq)
			end
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE003)
		if Register == 0x8000 then
			Cart.SelectPrgPage(0, Value % 0x40)
		elseif Register == 0x8001 then
			Cart.SelectPrgPage(1, Value % 0x40)
		elseif Register == 0x8002 then
			Cart.SelectChrPage(0, Value * 2)
			Cart.SelectChrPage(1, Value * 2 + 1)
		elseif Register == 0x8003 then
			Cart.SelectChrPage(2, Value * 2)
			Cart.SelectChrPage(3, Value * 2 + 1)
		elseif Register >= 0xA000 and Register <= 0xA003 then
			Cart.SelectChrPage(4 + Address % 0x4, Value)
		elseif Register == 0xC000 then
			-- The Flintstones expects $C000 or $C001 to acknowledge the IRQ
			Cart.ClearIrqSource(ExternalIrq)
			State.IrqReloadValue = (bit32.bxor(Value, 0xFF) + ReloadAdjust) % 0x100
		elseif Register == 0xC001 then
			Cart.ClearIrqSource(ExternalIrq)
			State.IrqCounter = 0
			State.IrqReload = true
		elseif Register == 0xC002 then
			State.IrqEnabled = true
		elseif Register == 0xC003 then
			State.IrqEnabled = false
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0xE000 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x40) then Cartridge.Horizontal else Cartridge.Vertical)
		end
	end

	-- InitMapper (replaces the MMC3's)
	function Core.Init()
		IrqDelay = 0
		Cart.SelectPrgPage(2, -2)
		Cart.SelectPrgPage(3, -1)
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(IrqDelay)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		IrqDelay = Read()
	end

	const Hooks = Core.CreateHooks()
	Hooks.CpuClock = CpuClock
	Hooks.GetDotsUntilIrq = nil
	return Hooks
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
