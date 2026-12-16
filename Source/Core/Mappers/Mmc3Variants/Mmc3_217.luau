--!optimize 2
--!native

--[[
	Mapper 217, a port of MesenCE's MMC3_217: MMC3 with outer PRG/CHR banks at $5001, a 32 KB PRG override
	at $5000, and a $5007 mode that scrambles the register addresses and index.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const IndexLut = { [0] = 0, 6, 3, 7, 5, 2, 4, 1 }

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	const ExRegs: { number } = table.create(4, 0)
	ExRegs[0] = 0

	function Core.Init()
		Cart.AddRegisterRange(0x5000, 0x5001, Cartridge.RegisterWrite)
		Cart.AddRegisterRange(0x5007, 0x5007, Cartridge.RegisterWrite)
		BaseInit()
	end

	-- MesenCE drops the memory type here
	function Core.SelectChrPage(Slot: number, Page: number, _ChrType: number?)
		if not bit32.btest(ExRegs[1], 0x08) then
			Page = bit32.bor(bit32.band(ExRegs[1] * 0x08, 0x80), bit32.band(Page, 0x7F))
		end
		Cart.SelectChrPage(Slot, bit32.bor(bit32.band(ExRegs[1] * 0x100, 0x0300), Page))
	end

	-- MesenCE drops the memory type here
	function Core.SelectPrgPage(Slot: number, Page: number, _MemoryType: number?)
		if bit32.btest(ExRegs[1], 0x08) then
			Page = bit32.band(Page, 0x1F)
		else
			Page = bit32.bor(bit32.band(Page, 0x0F), bit32.band(ExRegs[1], 0x10))
		end
		Cart.SelectPrgPage(Slot, bit32.bor(bit32.band(ExRegs[1] * 0x20, 0x60), Page))
	end

	const function SetMirroring(Value: number)
		Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if Address == 0x5000 then
				ExRegs[0] = Value

				if bit32.btest(Value, 0x80) then
					const Bank = bit32.bor(Value % 0x10, bit32.band(ExRegs[1] * 0x10, 0x30)) * 2
					Core.SelectPrgPage(0, Bank)
					Core.SelectPrgPage(1, Bank + 1)
					Core.SelectPrgPage(2, Bank)
					Core.SelectPrgPage(3, Bank + 1)
				else
					Core.UpdatePrgMapping()
				end
			elseif Address == 0x5001 then
				if ExRegs[1] ~= Value then
					ExRegs[1] = Value
					Core.UpdatePrgMapping()
				end
			elseif Address == 0x5007 then
				ExRegs[2] = Value
			end
			return
		end

		const Register = bit32.band(Address, 0xE001)
		if Register == 0x8000 then
			BaseWriteRegister(if ExRegs[2] ~= 0 then 0xC000 else 0x8000, Value)
		elseif Register == 0x8001 then
			if ExRegs[2] ~= 0 then
				ExRegs[3] = 1
				BaseWriteRegister(0x8000, bit32.band(Value, 0xC0) + IndexLut[Value % 8])
			else
				BaseWriteRegister(0x8001, Value)
			end
		elseif Register == 0xA000 then
			if ExRegs[2] ~= 0 then
				if ExRegs[3] ~= 0 and (not bit32.btest(ExRegs[0], 0x80) or State.CurrentRegister < 6) then
					ExRegs[3] = 0
					BaseWriteRegister(0x8001, Value)
				end
			else
				SetMirroring(Value)
			end
		elseif Register == 0xA001 then
			if ExRegs[2] ~= 0 then
				SetMirroring(Value)
			else
				BaseWriteRegister(0xA001, Value)
			end
		else
			BaseWriteRegister(Address, Value)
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

	const function Reset(_SoftReset: boolean)
		ExRegs[0] = 0
		ExRegs[1] = 0xFF
		ExRegs[2] = 0x03
		ExRegs[3] = 0
		Core.UpdateState()
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	return Hooks
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
