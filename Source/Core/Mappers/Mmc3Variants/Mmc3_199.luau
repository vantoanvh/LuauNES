--!optimize 2
--!native

--[[
	Mapper 199, a port of MesenCE's MMC3_199: MMC3 with 4 extra registers (the last two PRG pages, CHR
	pages 1 and 3), CHR pages 0-7 in 8 KB of CHR RAM, and 1-screen mirroring options.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.ChrRamSize = 0x2000
	Config.ChrRamPageSize = 0x400
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const Registers = State.Registers
	const BaseInit = Core.Init
	const BaseUpdatePrgMapping = Core.UpdatePrgMapping
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	const ExRegs: { number } = table.create(4, 0)
	ExRegs[0] = 0

	function Core.Init()
		ExRegs[0] = 0xFE
		ExRegs[1] = 0xFF
		ExRegs[2] = 1
		ExRegs[3] = 3
		BaseInit()
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address == 0x8001 and bit32.btest(State.Reg8000, 0x08) then
			ExRegs[State.Reg8000 % 4] = Value
			Core.UpdatePrgMapping()
			Core.UpdateChrMapping()
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.UpdateMirroring()
		const Mirroring = State.RegA000 % 4
		if Mirroring == 0 then
			Cart.SetMirroringType(Cartridge.Vertical)
		elseif Mirroring == 1 then
			Cart.SetMirroringType(Cartridge.Horizontal)
		elseif Mirroring == 2 then
			Cart.SetMirroringType(Cartridge.ScreenAOnly)
		else
			Cart.SetMirroringType(Cartridge.ScreenBOnly)
		end
	end

	function Core.UpdatePrgMapping()
		BaseUpdatePrgMapping()
		Cart.SelectPrgPage(2, ExRegs[0])
		Cart.SelectPrgPage(3, ExRegs[1])
	end

	-- Pages below 8 are CHR RAM; slots 0-3 are remapped after every select
	function Core.SelectChrPage(Slot: number, Page: number, _ChrType: number?)
		Cart.SelectChrPage(Slot, Page, if Page < 8 then Cartridge.ChrRam else Cartridge.ChrRom)

		Cart.SelectChrPage(0, Registers[0], if Registers[0] < 8 then Cartridge.ChrRam else Cartridge.ChrRom)
		Cart.SelectChrPage(1, ExRegs[2], if ExRegs[2] < 8 then Cartridge.ChrRam else Cartridge.ChrRom)
		Cart.SelectChrPage(2, Registers[1], if Registers[1] < 8 then Cartridge.ChrRam else Cartridge.ChrRom)
		Cart.SelectChrPage(3, ExRegs[3], if ExRegs[3] < 8 then Cartridge.ChrRam else Cartridge.ChrRom)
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
