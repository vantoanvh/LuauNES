--!optimize 2

--[[
	Sachen 8259 A/B/C/D boards, a port of MesenCE's Sachen8259 (constructed with a variant): an indexed
	register file at $4100/$4101 (mask $C101) selects the 32 KB PRG bank, four CHR banks and the
	mirroring. The variant modules (Sachen8259A-D) pass their variant to Configure and Create.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

-- Sachen8259Variant
const VariantD = 3

-- CHR bank shift and the OR values of banks 1-3, per variant (A, B, C; D does not use them)
const ChrShifts = { [0] = 1, 0, 2, 0 }
const ChrOrs = {
	[0] = { [0] = 1, 0, 1 },
	{ [0] = 0, 0, 0 },
	{ [0] = 1, 2, 3 },
	{ [0] = 0, 0, 0 },
}

const function Configure(_Info: RomLoader.RomInfo, Variant: number): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = if Variant == VariantD then 0x400 else 0x800,
		RegisterStart = 0x4100,
		RegisterEnd = 0x7FFF,
	}
end

const function Create(Cart: Cartridge.Cart, Variant: number): Cartridge.Hooks
	const IsVariantD = Variant == VariantD
	const Shift = ChrShifts[Variant]
	const ChrOr = ChrOrs[Variant]
	const Regs: { number } = table.create(8, 0)
	Regs[0] = 0

	local CurrentReg = 0

	const function UpdateState()
		const SimpleMode = bit32.btest(Regs[7], 0x01)
		const Mirroring = bit32.rshift(Regs[7], 1) % 0x4
		if Mirroring == 0 then
			Cart.SetMirroringType(if IsVariantD then Cartridge.Horizontal else Cartridge.Vertical)
		elseif Mirroring == 1 then
			Cart.SetMirroringType(if IsVariantD then Cartridge.Vertical else Cartridge.Horizontal)
		elseif Mirroring == 2 then
			Cart.SetNametables(0, 1, 1, 1)
		else
			Cart.SetMirroringType(Cartridge.ScreenAOnly)
		end

		if SimpleMode then
			-- "Simple" mode: fixed mirroring, and banks 1-3 use register 0
			Cart.SetMirroringType(if IsVariantD then Cartridge.Horizontal else Cartridge.Vertical)
		end

		Cart.SelectPrgPage(0, Regs[5])

		if IsVariantD then
			Cart.SelectChrPage(0, Regs[0])
			Cart.SelectChrPage(1, bit32.band(Regs[4], 0x01) * 16 + Regs[if SimpleMode then 0 else 1])
			Cart.SelectChrPage(2, bit32.band(Regs[4], 0x02) * 8 + Regs[if SimpleMode then 0 else 2])
			Cart.SelectChrPage(3, bit32.band(Regs[4], 0x04) * 4 + bit32.band(Regs[6], 0x01) * 8 + Regs[if SimpleMode then 0 else 3])
			Cart.SelectChrPage4x(1, -4)
		elseif not Cart.HasChrRam() then
			const ChrHigh = Regs[4] * 8
			Cart.SelectChrPage(0, bit32.lshift(bit32.bor(ChrHigh, Regs[0]), Shift))
			Cart.SelectChrPage(1, bit32.bor(bit32.lshift(bit32.bor(ChrHigh, Regs[if SimpleMode then 0 else 1]), Shift), ChrOr[0]))
			Cart.SelectChrPage(2, bit32.bor(bit32.lshift(bit32.bor(ChrHigh, Regs[if SimpleMode then 0 else 2]), Shift), ChrOr[1]))
			Cart.SelectChrPage(3, bit32.bor(bit32.lshift(bit32.bor(ChrHigh, Regs[if SimpleMode then 0 else 3]), Shift), ChrOr[2]))
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xC101)
		if Register == 0x4100 then
			CurrentReg = bit32.band(Value, 0x07)
		elseif Register == 0x4101 then
			Regs[CurrentReg] = bit32.band(Value, 0x07)
			UpdateState()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(Regs[Index])
		end
		Write(CurrentReg)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			Regs[Index] = Read()
		end
		CurrentReg = Read()
	end

	-- InitMapper
	Cart.SelectPrgPage(0, 0)

	return {
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
