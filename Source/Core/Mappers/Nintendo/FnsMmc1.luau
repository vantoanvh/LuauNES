--!optimize 2
--!native

--[[
	Famicom Network System (MesenCE's special mapper id 65532), a port of MesenCE's FnsMmc1: MMC1 with
	the $40AE/$40B0/$40C0 registers (work RAM enables, CHR RAM bank, kanji ROM bank) and the kanji ROM
	read port at $5000-$5FFF.

	Design Notes
		MesenCE loads the kanji ROM from the firmware file lh5323m1.bin and falls back to 256 KB of zeros;
		firmware files are not loaded here, so kanji reads return the fallback's zeros.
		$40AD (mirroring select) lies outside the registered $40AE-$40C0 range and is never reached, as in
		MesenCE.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc1 = require("./Mmc1")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc1.Configure(Info)
	Config.AllowRegisterRead = true
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc1.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseUpdateState = Core.UpdateState
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local MirroringSelect = Cartridge.Vertical
	local KanjiRomPos = 0
	local KanjiRomBank = 0
	local ChrRamBank = 0
	local WorkRamEnable1 = true
	local WorkRamEnable2 = false

	function Core.UpdateState()
		BaseUpdateState()
		Cart.SetMirroringType(MirroringSelect)
		Cart.SetPpuMemoryMappingOffset(0x0000, 0x1FFF, Cartridge.ChrRam, if ChrRamBank ~= 0 then 0x2000 else 0, Cartridge.ReadWrite)
		if WorkRamEnable1 and WorkRamEnable2 then
			Cart.SetCpuMemoryMappingOffset(0x6000, 0x7FFF, Cartridge.WorkRam, 0, Cartridge.ReadWrite)
		end
	end

	function Core.Init()
		BaseInit()
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
		Cart.AddRegisterRange(0x40AE, 0x40C0, Cartridge.RegisterAny)
		Cart.AddRegisterRange(0x5000, 0x5FFF, Cartridge.RegisterRead)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address >= 0x6000 then
			BaseWriteRegister(Address, Value)
		elseif Address == 0x40AE then
			WorkRamEnable1 = bit32.btest(Value, 0x01)
			Core.UpdateState()
		elseif Address == 0x40B0 then
			KanjiRomBank = Value % 0x2
		elseif Address == 0x40C0 then
			WorkRamEnable2 = bit32.btest(Value, 0x01)
			ChrRamBank = bit32.rshift(bit32.band(Value, 0x08), 3)
			Core.UpdateState()
		elseif Address == 0x40AD then
			MirroringSelect = if bit32.btest(Value, 0x80) then Cartridge.Horizontal else Cartridge.Vertical
			Core.UpdateState()
		end
	end

	const function ReadRegister(Address: number): number
		if Address < 0x5000 then
			if Address == 0x40B0 then
				KanjiRomPos = 0
			elseif Address == 0x40C0 then
				return 0x80
			end
			return Cart.GetOpenBus()
		elseif Address < 0x6000 then
			-- The kanji ROM byte at (bank ? $20000 : 0) | (Address & $FFF) << 5 | KanjiRomPos is zero (see Design Notes)
			KanjiRomPos = (KanjiRomPos + 1) % 0x20
		end
		-- Kanji ROM, or MesenCE's base ReadRegister from $6000 up
		return 0
	end

	-- Register reads end below $6000
	const function IsReadPlain(_Address: number): boolean
		return true
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(MirroringSelect)
		Write(KanjiRomPos)
		Write(KanjiRomBank)
		Write(ChrRamBank)
		Write(if WorkRamEnable1 then 1 else 0)
		Write(if WorkRamEnable2 then 1 else 0)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		MirroringSelect = Read()
		KanjiRomPos = Read()
		KanjiRomBank = Read()
		ChrRamBank = Read()
		WorkRamEnable1 = Read() ~= 0
		WorkRamEnable2 = Read() ~= 0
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
