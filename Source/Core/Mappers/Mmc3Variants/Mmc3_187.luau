--!optimize 2
--!native

--[[
	Mapper 187, a port of MesenCE's MMC3_187: MMC3 with a $5000/$6000 PRG override register (16/32 KB
	banks), the upper 256 CHR pages at $1000-$1FFF and protection reads at $5000-$5FFF.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const Security = { [0] = 0x83, 0x83, 0x42, 0x00 }

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.AllowRegisterRead = true
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseUpdatePrgMapping = Core.UpdatePrgMapping
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ExRegs0 = 0
	local ExRegs1 = 0

	function Core.Init()
		BaseInit()
		ExRegs0 = 0
		ExRegs1 = 0
		Cart.AddRegisterRange(0x5000, 0x5FFF, Cartridge.RegisterAny)
		Cart.AddRegisterRange(0x6000, 0x6FFF, Cartridge.RegisterWrite)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	end

	-- MesenCE drops the memory type here
	function Core.SelectChrPage(Slot: number, Page: number, _ChrType: number?)
		if Slot >= 4 then
			Page = bit32.bor(Page, 0x100)
		end
		Cart.SelectChrPage(Slot, Page)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		if not bit32.btest(ExRegs0, 0x80) then
			Cart.SelectPrgPage(Slot, bit32.band(Page, 0x3F), MemoryType)
			return
		end

		local ExPage = ExRegs0 % 0x20
		if bit32.btest(ExRegs0, 0x20) then
			if bit32.btest(ExRegs0, 0x40) then
				ExPage = bit32.band(ExPage, 0xFC)
				Cart.SelectPrgPage(0, ExPage)
				Cart.SelectPrgPage(1, ExPage + 1)
				Cart.SelectPrgPage(2, ExPage + 2)
				Cart.SelectPrgPage(3, ExPage + 3)
			else
				ExPage = bit32.band(ExPage, 0xFE)
				Cart.SelectPrgPage(0, ExPage * 2)
				Cart.SelectPrgPage(1, ExPage * 2 + 1)
				Cart.SelectPrgPage(2, ExPage * 2 + 2)
				Cart.SelectPrgPage(3, ExPage * 2 + 3)
			end
		else
			Cart.SelectPrgPage(0, ExPage * 2)
			Cart.SelectPrgPage(1, ExPage * 2 + 1)
			Cart.SelectPrgPage(2, ExPage * 2)
			Cart.SelectPrgPage(3, ExPage * 2 + 1)
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if Address == 0x5000 or Address == 0x6000 then
				ExRegs0 = Value
				BaseUpdatePrgMapping()
			end
		elseif Address == 0x8000 then
			ExRegs1 = 1
			BaseWriteRegister(Address, Value)
		elseif Address == 0x8001 then
			if ExRegs1 == 1 then
				BaseWriteRegister(Address, Value)
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ExRegs0)
		Write(ExRegs1)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ExRegs0 = Read()
		ExRegs1 = Read()
	end

	const function ReadRegister(_Address: number): number
		return Security[ExRegs1 % 4]
	end

	-- Register reads are below $6000
	const function IsReadPlain(_Address: number): boolean
		return true
	end

	const Hooks = Core.CreateHooks()
	Hooks.ReadRegister = ReadRegister
	Hooks.IsReadPlain = IsReadPlain
	return Hooks
end

return {
	Configure = Configure,
	Create = Create,
}
