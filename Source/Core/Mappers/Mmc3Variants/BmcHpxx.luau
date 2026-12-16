--!optimize 2
--!native

--[[
	Mapper 260 (BMC-HPxx), a port of MesenCE's BmcHpxx: MMC3 multicart with outer registers at $5000-$5FFF
	(locked by bit 7) selecting MMC3 blocks or NROM/CNROM-like modes, and DIP switches read at
	$5000-$5FFF.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.DipSwitchCount = 4
	Config.AllowRegisterRead = true
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseUpdateMirroring = Core.UpdateMirroring
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	const ExRegs: { number } = table.create(5, 0)
	ExRegs[0] = 0
	local Locked = false

	function Core.Init()
		for Index = 0, 4 do
			ExRegs[Index] = 0
		end
		Locked = false

		BaseInit()
		Cart.AddRegisterRange(0x5000, 0x5FFF, Cartridge.RegisterAny)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	end

	-- MesenCE drops the memory type here
	function Core.SelectChrPage(Slot: number, Page: number, _ChrType: number?)
		if bit32.btest(ExRegs[0], 0x04) then
			const Mode = ExRegs[0] % 4
			if Mode <= 1 then
				Cart.SelectChrPage8x(0, bit32.band(ExRegs[2], 0x3F) * 8)
			elseif Mode == 2 then
				Cart.SelectChrPage8x(0, bit32.bor(bit32.band(ExRegs[2], 0x3E), ExRegs[4] % 2) * 8)
			else
				Cart.SelectChrPage8x(0, bit32.bor(bit32.band(ExRegs[2], 0x3C), ExRegs[4] % 4) * 8)
			end
		else
			local BankBase: number
			local Mask: number
			if bit32.btest(ExRegs[0], 0x01) then
				BankBase = bit32.band(ExRegs[2], 0x30)
				Mask = 0x7F
			else
				BankBase = bit32.band(ExRegs[2], 0x20)
				Mask = 0xFF
			end
			Cart.SelectChrPage(Slot, bit32.bor(bit32.band(Page, Mask), BankBase * 8))
		end
	end

	-- MesenCE drops the memory type here
	function Core.SelectPrgPage(Slot: number, Page: number, _MemoryType: number?)
		if bit32.btest(ExRegs[0], 0x04) then
			if ExRegs[0] % 0x10 == 0x04 then
				Cart.SelectPrgPage2x(0, bit32.band(ExRegs[1], 0x1F) * 2)
				Cart.SelectPrgPage2x(1, bit32.band(ExRegs[1], 0x1F) * 2)
			else
				Cart.SelectPrgPage4x(0, bit32.band(ExRegs[1], 0x1E) * 2)
			end
		else
			local BankBase: number
			local Mask: number
			if bit32.btest(ExRegs[0], 0x02) then
				BankBase = bit32.band(ExRegs[1], 0x18)
				Mask = 0x0F
			else
				BankBase = bit32.band(ExRegs[1], 0x10)
				Mask = 0x1F
			end
			Cart.SelectPrgPage(Slot, bit32.bor(bit32.band(Page, Mask), BankBase * 2))
		end
	end

	function Core.UpdateMirroring()
		if bit32.btest(ExRegs[0], 0x04) then
			Cart.SetMirroringType(if bit32.btest(ExRegs[4], 0x04) then Cartridge.Vertical else Cartridge.Horizontal)
		else
			BaseUpdateMirroring()
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if not Locked then
				ExRegs[Address % 4] = Value
				Locked = bit32.btest(Value, 0x80)
				Core.UpdatePrgMapping()
				Core.UpdateChrMapping()
			end
		elseif bit32.btest(ExRegs[0], 0x04) then
			ExRegs[4] = Value
			Core.UpdateChrMapping()
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		for Index = 0, 4 do
			Write(ExRegs[Index])
		end
		Write(if Locked then 1 else 0)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		for Index = 0, 4 do
			ExRegs[Index] = Read()
		end
		Locked = Read() ~= 0
	end

	const function Reset(_SoftReset: boolean)
		for Index = 0, 4 do
			ExRegs[Index] = 0
		end
		Locked = false
		Core.ResetMmc3()
		Core.UpdateState()
	end

	const function ReadRegister(_Address: number): number
		return Cart.GetDipSwitches()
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
