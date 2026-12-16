--!optimize 2
--!native

--[[
	Mapper 121, a port of MesenCE's MMC3_121: MMC3 with protection registers at $5000-$5FFF, extra PRG
	registers loaded through $8001 bit-reversed writes, and the Super 3-in-1 outer bank hack.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const ProtectionLut = { [0] = 0x83, 0x83, 0x42, 0x00 }

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.AllowRegisterRead = true
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	const ExRegs: { number } = table.create(8, 0)
	ExRegs[0] = 0

	function Core.Init()
		BaseInit()
		Cart.AddRegisterRange(0x5000, 0x5FFF, Cartridge.RegisterAny)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		const OrValue = bit32.rshift(bit32.band(ExRegs[3], 0x80), 2)
		Cart.SelectPrgPage(Slot, bit32.bor(bit32.band(Page, 0x1F), OrValue), MemoryType)
		if bit32.btest(ExRegs[5], 0x3F) then
			Cart.SelectPrgPage(1, bit32.bor(ExRegs[2], OrValue), MemoryType)
			Cart.SelectPrgPage(2, bit32.bor(ExRegs[1], OrValue), MemoryType)
			Cart.SelectPrgPage(3, bit32.bor(ExRegs[0], OrValue), MemoryType)
		end
	end

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		if Cart.PrgSize == Cart.ChrRomSize then
			-- Super 3-in-1
			Cart.SelectChrPage(Slot, bit32.bor(Page, bit32.band(ExRegs[3], 0x80) * 2), ChrType)
		else
			if Slot >= 4 then
				Page = bit32.bor(Page, 0x100)
			end
			Cart.SelectChrPage(Slot, Page, ChrType)
		end
	end

	const function UpdateExRegs()
		const Mode = ExRegs[5] % 0x40
		if Mode == 0x20 or Mode == 0x29 or Mode == 0x2B or Mode == 0x3C or Mode == 0x3F then
			ExRegs[7] = 1
			ExRegs[0] = ExRegs[6]
		elseif Mode == 0x26 then
			ExRegs[7] = 0
			ExRegs[0] = ExRegs[6]
		elseif Mode == 0x2C then
			ExRegs[7] = 1
			if ExRegs[6] ~= 0 then
				ExRegs[0] = ExRegs[6]
			end
		elseif Mode == 0x28 then
			ExRegs[7] = 0
			ExRegs[1] = ExRegs[6]
		elseif Mode == 0x2A then
			ExRegs[7] = 0
			ExRegs[2] = ExRegs[6]
		elseif Mode ~= 0x2F then
			ExRegs[5] = 0
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			-- $5000-$5FFF
			ExRegs[4] = ProtectionLut[Value % 4]
			if bit32.band(Address, 0x5180) == 0x5180 then
				-- Super 3-in-1
				ExRegs[3] = Value
				Core.UpdateState()
			end
		elseif Address < 0xA000 then
			if Address % 4 == 3 then
				ExRegs[5] = Value
				UpdateExRegs()
				BaseWriteRegister(0x8000, Value)
			elseif Address % 2 == 1 then
				-- Bits 0-5 reversed
				ExRegs[6] = bit32.bor(
					bit32.band(Value, 0x01) * 0x20,
					bit32.band(Value, 0x02) * 0x08,
					bit32.band(Value, 0x04) * 0x02,
					bit32.rshift(bit32.band(Value, 0x08), 1),
					bit32.rshift(bit32.band(Value, 0x10), 3),
					bit32.rshift(bit32.band(Value, 0x20), 5)
				)
				if ExRegs[7] == 0 then
					UpdateExRegs()
				end
				BaseWriteRegister(0x8001, Value)
			else
				BaseWriteRegister(0x8000, Value)
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		for Index = 0, 7 do
			Write(ExRegs[Index])
		end
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		for Index = 0, 7 do
			ExRegs[Index] = Read()
		end
	end

	const function Reset(_SoftReset: boolean)
		for Index = 0, 7 do
			ExRegs[Index] = 0
		end
		ExRegs[3] = 0x80
	end

	const function ReadRegister(_Address: number): number
		return ExRegs[4]
	end

	-- Register reads are below $6000
	const function IsReadPlain(_Address: number): boolean
		return true
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	Hooks.ReadRegister = ReadRegister
	Hooks.IsReadPlain = IsReadPlain
	return Hooks
end

return {
	Configure = Configure,
	Create = Create,
}
