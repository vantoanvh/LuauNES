--!optimize 2

--[[
	Mapper 206 (Namco 108 / DxROM), a port of MesenCE's Namco108 on the MMC3 core: only $8000/$8001
	(PRG mode 0 and CHR mode 0 forced), hardwired mirroring, no IRQ and no PPU bus hook. Submapper 1 has
	unbanked 32 KB PRG.

	NewCore returns the MMC3 core with the Namco 108 overrides for the variant modules (mappers 76, 88,
	95, 154); CreateHooks builds their hooks.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function NewCore(Cart: Cartridge.Cart): Mmc3.Core
	const Core = Mmc3.NewCore(Cart)
	const Info = Cart.Info
	const State = Core.State
	const Registers = State.Registers
	const Mmc3WriteRegister = Core.WriteRegister
	const Mmc3UpdateState = Core.UpdateState

	function Core.UpdateMirroring()
		-- Hardwired mirroring (Gauntlet uses 4-screen)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address >= 0xA000 then
			return
		end

		const Register = bit32.band(Address, 0x8001)
		-- PRG mode 0 and CHR mode 0 only
		Mmc3WriteRegister(Register, if Register == 0x8000 then Value % 0x8 else Value)
	end

	function Core.UpdateState()
		Mmc3UpdateState()
		if Info.MapperId == 206 and Info.SubMapperId == 1 then
			-- Namcot 3407, 3417 and 3451: unbanked 32 KB PRG
			Cart.SelectPrgPage4x(0, 0)
		end
	end

	-- InitMapper (ResetNamco108, then the work RAM mapping); the mirroring is left to the header
	function Core.Init()
		const PowerOn = Cart.GetPowerOnByte
		Mmc3WriteRegister(0x8000, PowerOn() % 0x8)
		Mmc3WriteRegister(0xA000, 0)
		Mmc3WriteRegister(0xA001, 0x80)

		Registers[0] = PowerOn(0)
		Registers[1] = PowerOn(2)
		Registers[2] = PowerOn(4)
		Registers[3] = PowerOn(5)
		Registers[4] = PowerOn(6)
		Registers[5] = PowerOn(7)
		Registers[6] = PowerOn(0)
		Registers[7] = PowerOn(1)

		State.IrqCounter = 0
		State.IrqReloadValue = 0
		State.IrqReload = false
		State.IrqEnabled = false

		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, if Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam)
		Core.UpdateState()
	end

	return Core
end

-- The MMC3 hooks without the PPU bus hook (MesenCE's empty NotifyVramAddressChange)
const function CreateHooks(Core: Mmc3.Core): Cartridge.Hooks
	const Hooks = Core.CreateHooks()
	Hooks.VramAddressChange = nil
	Hooks.GetDotsUntilIrq = nil
	return Hooks
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return CreateHooks(NewCore(Cart))
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
	NewCore = NewCore,
	CreateHooks = CreateHooks,
}
