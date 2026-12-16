--!optimize 2

--[[
	Mapper 513 (Sachen SA-9602B), a port of MesenCE's Sachen9602 (an MMC3 subclass): MMC3 with 32 KB of
	battery-backed CHR RAM; bits 6-7 of the PRG/CHR bank data form an outer 512 KB PRG bank, and the
	last two 8 KB banks of the outer bank are fixed.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.ForceChrBattery = true
	Config.ChrRamSize = 0x8000
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const Registers = State.Registers
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local Reg0 = 0
	local Reg1 = 0

	-- MesenCE's SelectPrgPage override: every MMC3 PRG selection also fixes the last two banks
	const function SelectPrgPage(Slot: number, Page: number)
		Cart.SelectPrgPage(Slot, bit32.band(Page, 0x3F) + Reg1 * 64)
		Cart.SelectPrgPage(if State.PrgMode ~= 0 then 0 else 2, 0x3E)
		Cart.SelectPrgPage(3, 0x3F)
	end

	function Core.UpdatePrgMapping()
		if State.PrgMode == 0 then
			SelectPrgPage(0, Registers[6])
			SelectPrgPage(1, Registers[7])
			SelectPrgPage(2, -2)
			SelectPrgPage(3, -1)
		elseif State.PrgMode == 1 then
			SelectPrgPage(0, -2)
			SelectPrgPage(1, Registers[7])
			SelectPrgPage(2, Registers[6])
			SelectPrgPage(3, -1)
		end
	end

	function Core.Init()
		Reg0 = 0
		Reg1 = 0
		BaseInit()
	end

	function Core.WriteRegister(Address: number, Value: number)
		local Data = Value
		const Register = bit32.band(Address, 0xE001)
		if Register == 0x8000 then
			Reg0 = Data
		elseif Register == 0x8001 then
			if Reg0 % 0x8 < 6 then
				Reg1 = bit32.rshift(Data, 6)
				Data = bit32.band(Data, 0x1F)
				Core.UpdatePrgMapping()
			end
		end
		BaseWriteRegister(Address, Data)
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(Reg0)
		Write(Reg1)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		Reg0 = Read()
		Reg1 = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
}
