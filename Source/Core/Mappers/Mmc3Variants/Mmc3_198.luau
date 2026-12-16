--!optimize 2
--!native

--[[
	Mapper 198, a port of MesenCE's MMC3_198: MMC3 with 4 KB of work RAM mirrored at $5000-$7FFF, PRG
	pages from the last $8001 writes to registers 6-9, and CHR RAM while all CHR registers are 0.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.WorkRamSize = 0x1000
	Config.WorkRamPageSize = 0x1000
	Config.ChrRamPageSize = 0x400
	Config.ForceWorkRamSize = true
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const Registers = State.Registers
	const BaseInit = Core.Init
	const BaseUpdateChrMapping = Core.UpdateChrMapping
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	const ExRegs: { number } = table.create(4, 0)
	ExRegs[0] = 0

	function Core.Init()
		ExRegs[0] = 0
		ExRegs[1] = 1
		ExRegs[2] = (Cart.GetPrgPageCount() - 2) % 0x100
		ExRegs[3] = (Cart.GetPrgPageCount() - 1) % 0x100

		-- 4 KB of work RAM at $5000, mirrored
		Cart.SetCpuMemoryMapping(0x5000, 0x7FFF, 0, Cartridge.WorkRam)

		BaseInit()
		-- MesenCE maps it again when GetSaveRamSize() is 0, which MMC3's override never returns
	end

	function Core.WriteRegister(Address: number, Value: number)
		const Register = State.Reg8000 % 8
		if Address == 0x8001 and Register >= 6 then
			ExRegs[Register - 6] = bit32.band(Value, if Value >= 0x40 then 0x4F else 0x3F)
		end
		BaseWriteRegister(Address, Value)
	end

	function Core.SelectPrgPage(Slot: number, _Page: number, MemoryType: number?)
		Cart.SelectPrgPage(Slot, ExRegs[Slot], MemoryType)
	end

	function Core.UpdateChrMapping()
		if Cart.ChrRamSize > 0 and Registers[0] == 0 and Registers[1] == 0 and Registers[2] == 0 and Registers[3] == 0 and Registers[4] == 0 and Registers[5] == 0 then
			Cart.SelectChrPage8x(0, 0, Cartridge.ChrRam)
		else
			BaseUpdateChrMapping()
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		for Index = 0, 3 do
			Write(ExRegs[Index])
		end
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		for Index = 0, 3 do
			ExRegs[Index] = Read()
		end
	end

	return Core.CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
}
