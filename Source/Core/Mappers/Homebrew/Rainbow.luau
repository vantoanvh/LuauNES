--!optimize 2
--!native

--[[
	Mapper 682 (Rainbow), a port of MesenCE's Rainbow and RainbowAudio: PRG banking of ROM, RAM and FPGA RAM
	(mapper RAM) in 4-32 KB windows, CHR banking from CHR ROM/RAM, FPGA RAM or nametable RAM, per-nametable
	sources with extended attribute/background modes and fill mode, a window split, extended sprites,
	scanline and CPU cycle IRQs, NMI/IRQ vector overrides, generated OAM update code, self-flashable S29
	PRG/CHR ROM and VRC6-style expansion audio (also readable at $4011). The ESP Wi-Fi chip is not
	connected (its registers only hold their flags), as in MesenCE.

	Owned State
		InFrame/ScanlineCounter/NtFetchCounter: rendering position, detected from the PPU's fetch pattern
		(3 identical nametable reads start a line; 3 CPU cycles without a PPU read end the frame).
		Nametable controls are flat arrays indexed 1-4 for the nametables and 5 for the window.

	Design Notes
		Reads of FPGA RAM past its 8 KB through a window bank above 7 (out of MesenCE's buffer) wrap.
		CHR mode 5 selects 32 banks; MesenCE reads registers 16-31 past its 16-entry bank array, from the
		fields after it (MSVC x64 layout: 8 single-byte fields, the nametable banks, the 5-byte nametable
		controls), which ChrBankRegister reproduces.
		The battery is the default one (save RAM, CHR RAM), then the whole PRG ROM and CHR ROM as the flash
		left them, in place of MesenCE's .ips patches of them.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewVrc6Audio = require("@Core/Mappers/Audio/Vrc6Audio")
const NewFlash = require("./FlashS29")

const ExternalIrq = 1
const MapperVersion = 0x21
const FpgaRamSize = 0x2000
const OamCodeSize = 0x506
const Window = 5

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x1000,
		ChrPageSize = 0x200,
		MapperRamSize = FpgaRamSize,
		RegisterStart = 0x4100,
		RegisterEnd = 0x4785,
		AllowRegisterRead = true,
		ExtraReadAddresses = { 0x4011 },
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Memory = Cart.Memory
	const MapperRamBase = Cart.MapperRamBase
	const PrgRomBase = Cart.PrgRomBase
	const PrgSize = Cart.PrgSize
	const ChrRomBase = Cart.ChrRomBase
	const ChrRomSize = Cart.ChrRomSize
	const ChrRamBase = Cart.ChrRamBase
	const ChrRamSize = Cart.ChrRamSize
	const PrgPage = Cart.PrgPage
	const PrgReadable = Cart.PrgReadable
	const ChrPage = Cart.ChrPage
	const InternalReadVram = Cart.InternalReadVram
	const InternalWriteVram = Cart.InternalWriteVram
	const WorkRamType = if Cart.Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam

	const Audio = NewVrc6Audio(Cart)
	const PrgFlash = NewFlash(Memory, PrgRomBase, PrgSize)
	const ChrFlash = NewFlash(Memory, ChrRomBase, ChrRomSize)

	-- MesenCE applies the saved patches in InitMapper, before anything reads the ROM
	const BatteryRegions: { Cartridge.BatteryRegion } = table.clone(Cart.DefaultBatteryRegions)
	table.insert(BatteryRegions, { Source = Memory, Base = PrgRomBase, Size = PrgSize, Original = Cart.Info.Prg })

	if ChrRomSize > 0 then
		table.insert(BatteryRegions, { Source = Memory, Base = ChrRomBase, Size = ChrRomSize, Original = Cart.Info.Chr })
	end

	-- Banking
	const HighBanks = table.create(8, 0)
	const LowBanks = table.create(2, 0)
	const ChrBanks = table.create(16, 0)
	local FpgaRamBank = 0
	local HighMode = 0
	local LowMode = 0
	local ChrMode = 0
	local ChrSource = 0
	local WindowEnabled = false
	local SpriteExtMode = false
	local BgExtModeOffset = 0
	const NtBanks = table.create(4, 0)

	-- Nametable controls (1-4) and the window's (5)
	const AttrExtMode = table.create(5, false)
	const BgExtMode = table.create(5, false)
	const FpgaRamSource = table.create(5, 0)
	const FillMode = table.create(5, false)
	const NtSource = table.create(5, 0)

	local FillModeTileIndex = 0
	local FillModeAttrIndex = 0
	local WindowBank = 0
	local WindowX1 = 0
	local WindowX2 = 0
	local WindowY1 = 0
	local WindowY2 = 0
	local WindowScrollX = 0
	local WindowScrollY = 0
	local InWindow = false

	-- Scanline IRQ and rendering position
	local SlIrqEnabled = false
	local SlIrqPending = false
	local SlIrqScanline = 0
	local SlIrqOffset = 0
	local LastPpuReadAddr = 0
	local ScanlineCounter = 0
	local PpuIdleCounter = 0
	local NtReadCounter = 0
	local PpuReadCounter = 0
	local InFrame = false
	local InHBlank = false
	local JitterCounter = 0
	local ParityCounter = false

	-- CPU cycle IRQ
	local CpuIrqCounter = 0
	local CpuIrqReloadValue = 0
	local CpuIrqEnabled = false
	local CpuIrqPending = false
	local CpuIrqEnableAfterAck = false
	local CpuIrqAckOn4011 = false

	local FpgaRamAddr = 0
	local FpgaRamInc = 0
	local NmiVectorEnabled = false
	local IrqVectorEnabled = false
	local NmiVectorAddr = 0
	local IrqVectorAddr = 0
	local OverrideTileFetch = false
	local ExtData = 0
	local NtFetchCounter = 0

	-- Extended sprites and OAM helpers
	const SpriteExtData = buffer.create(64)
	const OamPosY = buffer.create(64)
	const OamMappings = buffer.create(8)
	local SpriteExtBank = 0
	local LargeSprites = false
	local OamAddr = 0
	local OamSpriteLimit = 0
	local OamExtUpdatePage = 0
	local OamSlowUpdatePage = 0
	const OamCode = buffer.create(OamCodeSize)
	local OamCodeLocked = false

	-- ESP flags (no ESP device)
	local EspEnabled = false
	local WifiIrqEnabled = false
	local WifiIrqPending = false
	local DataSent = false
	local DataReceived = false
	local DataReady = false
	local SendSrcAddr = 0
	local RecvDstAddr = 0

	-- RainbowAudio
	local OutputExpPin6 = false
	local OutputExpPin9 = false
	local OutputTo4011 = false
	local AudioVolume = 0

	const function ReadFpgaRam(Offset: number): number
		return buffer.readu8(Memory, MapperRamBase + Offset % FpgaRamSize)
	end

	-- The PRG ROM offset an address maps to, or -1 (MesenCE's GetAbsoluteAddress)
	const function GetPrgRomOffset(Address: number): number
		const Base = PrgPage[bit32.rshift(Address, 8)]
		if Base < PrgRomBase or Base >= PrgRomBase + PrgSize then
			return -1
		end
		return Base - PrgRomBase + Address % 0x100
	end

	-- The CHR ROM offset a PPU address maps to, or -1 (MesenCE's GetPpuAbsoluteAddress)
	const function GetChrRomOffset(Address: number): number
		if Address >= 0x3F00 then
			return -1
		end
		const Base = ChrPage[bit32.rshift(Address, 8)]
		if Base < ChrRomBase or Base >= ChrRomBase + ChrRomSize then
			return -1
		end
		return Base - ChrRomBase + Address % 0x100
	end

	const function UpdateAudioScale()
		Audio.SetOutputScale(if OutputExpPin6 or OutputExpPin9 then AudioVolume else 0)
	end

	const function WriteAudioRegister(Address: number, Value: number)
		const Register = Address % 0x10
		if Register <= 2 then
			Audio.WriteChannel(1, Register, Value)
		elseif Register <= 5 then
			Audio.WriteChannel(2, Register - 3, Value)
		elseif Register <= 8 then
			Audio.WriteChannel(3, Register - 6, Value)
		elseif Register == 9 then
			OutputExpPin6 = bit32.btest(Value, 0x01)
			OutputExpPin9 = bit32.btest(Value, 0x02)
			OutputTo4011 = bit32.btest(Value, 0x04)
			UpdateAudioScale()
		elseif Register == 10 then
			AudioVolume = Value % 0x10
			UpdateAudioScale()
		end
	end

	const function NtControlByte(Index: number): number
		return (if AttrExtMode[Index] then 0x01 else 0)
			+ (if BgExtMode[Index] then 0x02 else 0)
			+ FpgaRamSource[Index] * 0x04
			+ (if FillMode[Index] then 0x20 else 0)
			+ NtSource[Index] * 0x40
	end

	-- MesenCE swaps the extended mode bits for the window ($412F: bit 0 background, bit 1 attributes; reads
	-- return them in the nametable order)
	const function WriteNtControl(Index: number, Value: number)
		const AttributeBit = if Index == Window then 0x02 else 0x01
		AttrExtMode[Index] = bit32.btest(Value, AttributeBit)
		BgExtMode[Index] = bit32.btest(Value, 0x03 - AttributeBit)
		FpgaRamSource[Index] = bit32.rshift(Value, 2) % 0x4
		FillMode[Index] = bit32.btest(Value, 0x20)
		NtSource[Index] = bit32.rshift(Value, 6)
	end

	const function SelectHighBank(Start: number, Size: number, Register: number)
		const Bank = HighBanks[Register + 1]
		if Bank >= 0x8000 then
			Cart.SetCpuMemoryMappingOffset(Start, Start + Size - 1, WorkRamType, (Bank - 0x8000) * Size, Cartridge.ReadWrite)
		else
			Cart.SetCpuMemoryMappingOffset(Start, Start + Size - 1, Cartridge.PrgRom, Bank * Size, Cartridge.Read)
		end
	end

	const function SelectLowBank(Start: number, Size: number, Register: number)
		const Bank = LowBanks[Register + 1]
		const Kind = bit32.rshift(Bank, 14)
		if Kind <= 1 then
			Cart.SetCpuMemoryMappingOffset(Start, Start + Size - 1, Cartridge.PrgRom, Bank % 0x8000 * Size, Cartridge.Read)
		elseif Kind == 2 then
			Cart.SetCpuMemoryMappingOffset(Start, Start + Size - 1, WorkRamType, Bank % 0x4000 * Size, Cartridge.ReadWrite)
		else
			Cart.SetCpuMemoryMappingOffset(Start, Start + Size - 1, Cartridge.PrgMapperRam, Bank % 0x4000 * Size, Cartridge.ReadWrite)
		end
	end

	-- The byte at Offset of the fields that follow MesenCE's _chrBanks array
	const function OverflowByte(Offset: number): number
		if Offset < 8 then
			if Offset == 0 then
				return FpgaRamBank
			elseif Offset == 1 then
				return HighMode
			elseif Offset == 2 then
				return LowMode
			elseif Offset == 3 then
				return ChrMode
			elseif Offset == 4 then
				return ChrSource
			elseif Offset == 5 then
				return if WindowEnabled then 1 else 0
			elseif Offset == 6 then
				return if SpriteExtMode then 1 else 0
			end
			return BgExtModeOffset
		elseif Offset < 12 then
			return NtBanks[Offset - 8 + 1]
		end
		-- NtControl: AttrExtMode, BgExtMode, FpgaRamSrc, FillMode, Source
		const Index = (Offset - 12) // 5 + 1
		const Field = (Offset - 12) % 5
		if Field == 0 then
			return if AttrExtMode[Index] then 1 else 0
		elseif Field == 1 then
			return if BgExtMode[Index] then 1 else 0
		elseif Field == 2 then
			return FpgaRamSource[Index]
		elseif Field == 3 then
			return if FillMode[Index] then 1 else 0
		end
		return NtSource[Index]
	end

	const function ChrBankRegister(Register: number): number
		if Register < 16 then
			return ChrBanks[Register + 1]
		end
		const Offset = (Register - 16) * 2
		return OverflowByte(Offset) + OverflowByte(Offset + 1) * 0x100
	end

	const function SelectChrBank(Start: number, Size: number, Register: number)
		if ChrSource == 3 then
			Cart.SetPpuMemoryMappingOffset(0x0000, 0x07FF, Cartridge.NametableRam, 0, Cartridge.ReadWrite)
			Cart.SetPpuMemoryMappingOffset(0x0800, 0x0FFF, Cartridge.NametableRam, 0, Cartridge.ReadWrite)
			Cart.SetPpuMemoryMappingOffset(0x1000, 0x17FF, Cartridge.NametableRam, 0, Cartridge.ReadWrite)
			Cart.SetPpuMemoryMappingOffset(0x1800, 0x1FFF, Cartridge.NametableRam, 0, Cartridge.ReadWrite)
		elseif ChrSource == 2 then
			Cart.SetPpuMemoryMappingOffset(0x0000, 0x0FFF, Cartridge.ChrMapperRam, 0, Cartridge.ReadWrite)
			Cart.SetPpuMemoryMappingOffset(0x1000, 0x1FFF, Cartridge.ChrMapperRam, 0, Cartridge.ReadWrite)
		elseif Size < 0x100 then
			-- CHR modes 6-7: MesenCE rejects banks smaller than a page (no mapping change)
			return
		elseif ChrSource == 0 then
			Cart.SetPpuMemoryMappingOffset(Start, Start + Size - 1, Cartridge.ChrRom, ChrBankRegister(Register) * Size, Cartridge.Read)
		else
			Cart.SetPpuMemoryMappingOffset(Start, Start + Size - 1, Cartridge.ChrRam, ChrBankRegister(Register) * Size, Cartridge.ReadWrite)
		end
	end

	const function UpdateState()
		if HighMode == 0 then
			SelectHighBank(0x8000, 0x8000, 0)
		elseif HighMode == 1 then
			SelectHighBank(0x8000, 0x4000, 0)
			SelectHighBank(0xC000, 0x4000, 4)
		elseif HighMode == 2 then
			SelectHighBank(0x8000, 0x4000, 0)
			SelectHighBank(0xC000, 0x2000, 4)
			SelectHighBank(0xE000, 0x2000, 6)
		elseif HighMode == 3 then
			SelectHighBank(0x8000, 0x2000, 0)
			SelectHighBank(0xA000, 0x2000, 2)
			SelectHighBank(0xC000, 0x2000, 4)
			SelectHighBank(0xE000, 0x2000, 6)
		else
			for Index = 0, 7 do
				SelectHighBank(0x8000 + Index * 0x1000, 0x1000, Index)
			end
		end

		if LowMode ~= 0 then
			SelectLowBank(0x6000, 0x1000, 0)
			SelectLowBank(0x7000, 0x1000, 1)
		else
			SelectLowBank(0x6000, 0x2000, 0)
		end

		Cart.SetCpuMemoryMappingOffset(0x5000, 0x5FFF, Cartridge.PrgMapperRam, FpgaRamBank * 0x1000, Cartridge.ReadWrite)
		Cart.SetCpuMemoryMappingOffset(0x4800, 0x4FFF, Cartridge.PrgMapperRam, 0x1800, Cartridge.ReadWrite)

		const ChrBankSize = bit32.rshift(0x2000, ChrMode)
		for Index = 0, bit32.lshift(1, ChrMode) - 1 do
			SelectChrBank(Index * ChrBankSize, ChrBankSize, Index)
		end

		for Index = 0, 3 do
			const Start = 0x2000 + Index * 0x400
			const End = Start + 0x3FF
			const Source = NtSource[Index + 1]
			const Bank = NtBanks[Index + 1]
			if Source == 0 then
				Cart.SetPpuMemoryMappingOffset(Start, End, Cartridge.NametableRam, Bank * 0x400, Cartridge.ReadWrite)
			elseif Source == 1 then
				Cart.SetPpuMemoryMappingOffset(Start, End, Cartridge.ChrRam, Bank * 0x400, Cartridge.ReadWrite)
			elseif Source == 2 then
				Cart.SetPpuMemoryMappingOffset(Start, End, Cartridge.ChrMapperRam, Bank % 0x4 * 0x400, Cartridge.ReadWrite)
			else
				Cart.SetPpuMemoryMappingOffset(Start, End, Cartridge.ChrRom, Bank * 0x400, Cartridge.Read)
			end
		end
	end

	const function UpdateIrqStatus()
		if (CpuIrqEnabled and CpuIrqPending) or (SlIrqEnabled and SlIrqPending) then
			if not Cart.HasIrqSource(ExternalIrq) then
				JitterCounter = 0
			end
			Cart.SetIrqSource(ExternalIrq)
		else
			Cart.ClearIrqSource(ExternalIrq)
		end
	end

	const function AckCpuIrq()
		CpuIrqEnabled = CpuIrqEnableAfterAck
		CpuIrqPending = false
		UpdateIrqStatus()
	end

	const function GenerateExtUpdate()
		if OamCodeLocked then
			return
		end
		OamCodeLocked = true

		local Index = 2
		for Sprite = 0, OamSpriteLimit do
			-- LDA #[FPGA RAM value], STA $42xx
			buffer.writeu8(OamCode, Index, 0xA9)
			buffer.writeu8(OamCode, Index + 1, ReadFpgaRam(0x1800 + OamExtUpdatePage * 0x100 + Sprite * 4))
			buffer.writeu8(OamCode, Index + 2, 0x8D)
			buffer.writeu8(OamCode, Index + 3, Sprite)
			buffer.writeu8(OamCode, Index + 4, 0x42)
			Index += 5
		end
		buffer.writeu8(OamCode, Index, 0x60) -- RTS
	end

	const function GenerateOamSlowUpdate()
		if OamCodeLocked then
			return
		end
		OamCodeLocked = true

		local Index = 0
		for Entry = 0, OamSpriteLimit * 4 + 3 do
			-- LDA #[FPGA RAM value], STA $2004
			buffer.writeu8(OamCode, Index, 0xA9)
			buffer.writeu8(OamCode, Index + 1, ReadFpgaRam(0x1800 + OamSlowUpdatePage * 0x100 + Entry))
			buffer.writeu8(OamCode, Index + 2, 0x8D)
			buffer.writeu8(OamCode, Index + 3, 0x04)
			buffer.writeu8(OamCode, Index + 4, 0x20)
			Index += 5
		end
		buffer.writeu8(OamCode, Index, 0x60) -- RTS
	end

	-- The scanline used by the window and fetches past the line's sprite phase (u8 as in MesenCE)
	const function GetFetchScanline(): number
		return (if NtFetchCounter >= 49 then ScanlineCounter + 1 else ScanlineCounter) % 0x100
	end

	const function UpdateInWindowFlag()
		const Scanline = GetFetchScanline()
		const YMatch = if WindowY1 >= WindowY2
			then Scanline <= WindowY2 or Scanline > WindowY1
			else Scanline >= WindowY1 and Scanline <= WindowY2

		const Column = (NtFetchCounter + 1) % 50
		const XMatch = if WindowX1 >= WindowX2
			then Column <= WindowX2 or Column > WindowX1
			else Column >= WindowX1 and Column <= WindowX2

		InWindow = XMatch and YMatch
	end

	const function ProcessSpriteEval()
		const Height = if LargeSprites then 16 else 8
		local SpriteCount = 0
		buffer.fill(OamMappings, 0, 0)
		for Index = 0, 63 do
			const Y = buffer.readu8(OamPosY, Index)
			if ScanlineCounter >= Y and ScanlineCounter < Y + Height then
				buffer.writeu8(OamMappings, SpriteCount, Index)
				SpriteCount += 1
				if SpriteCount >= 8 then
					break
				end
			end
		end
	end

	const function DetectScanlineStart(Address: number)
		if Address >= 0x2000 and Address <= 0x2FFF and LastPpuReadAddr == Address then
			-- Count consecutive identical reads; the 3rd starts a line
			NtReadCounter += 1
			if NtReadCounter >= 2 then
				if not InFrame then
					InFrame = true
					ScanlineCounter = 0
				else
					ScanlineCounter = (ScanlineCounter + 1 + 0x8000) % 0x10000 - 0x8000
				end
				ProcessSpriteEval()
				NtFetchCounter = 0
				PpuReadCounter = 0
				NtReadCounter = 0
				InHBlank = false
			end
		else
			NtReadCounter = 0
		end
	end

	const function ReadChr(FetchAddress: number, PpuAddress: number): number
		if ChrSource == 0 then
			return if ChrRomSize > 0 then buffer.readu8(Memory, ChrRomBase + bit32.band(FetchAddress, ChrRomSize - 1)) else 0
		elseif ChrSource == 1 then
			return if ChrRamSize > 0 then buffer.readu8(Memory, ChrRamBase + bit32.band(FetchAddress, ChrRamSize - 1)) else 0
		elseif ChrSource == 2 then
			return ReadFpgaRam(bit32.band(FetchAddress, 0x1FFF))
		end
		return buffer.readu8(Memory, Cart.GetNametableBase(bit32.rshift(bit32.band(PpuAddress, 0x400), 10)) + PpuAddress % 0x400)
	end

	-- Every PPU read: rendering position tracking, the scanline IRQ and the extended fetch modes
	const function ReadVram(Address: number, _OperationType: number): number
		if ChrFlash.IsSoftwareIdMode() then
			const Offset = GetChrRomOffset(Address)
			if Offset >= 0 then
				return ChrFlash.Read(Offset)
			end
		end

		PpuReadCounter = (PpuReadCounter + 1) % 0x100
		DetectScanlineStart(Address)

		if SlIrqScanline == ScanlineCounter and SlIrqOffset == PpuReadCounter then
			SlIrqPending = true
			UpdateIrqStatus()
		end

		PpuIdleCounter = 3
		LastPpuReadAddr = Address

		if not InFrame then
			return InternalReadVram(Address)
		end

		if Address >= 0x2000 and Address <= 0x2FFF then
			-- Nametable or attribute fetch
			const IsAttributeFetch = Address % 0x400 >= 0x3C0
			if not IsAttributeFetch then
				-- Nametable fetch: inside or outside the window
				NtFetchCounter = (NtFetchCounter + 1) % 0x100
				if NtFetchCounter == 33 then
					InHBlank = true
				end
				InWindow = false
				if WindowEnabled then
					UpdateInWindowFlag()
				end
			end

			const Control = if InWindow then Window else bit32.rshift(Address, 10) % 0x4 + 1
			local FetchAddress = Address
			local Shift = 0

			if InWindow then
				const WindowScanline = (GetFetchScanline() + WindowScrollY) % 240
				const Column = (NtFetchCounter + 1) % 50
				const WindowColumn = (Column + WindowScrollX) % 0x20
				const NtAddress = WindowScanline // 8 * 32 + WindowColumn
				if not IsAttributeFetch then
					FetchAddress = NtAddress
				else
					FetchAddress = 0x3C0 + bit32.bor(bit32.band(bit32.rshift(WindowScanline, 2), 0xF8), bit32.rshift(WindowColumn, 2))
					Shift = bit32.bor(bit32.band(bit32.rshift(NtAddress, 4), 0x04), bit32.band(NtAddress, 0x02))
				end
			end

			-- Background/attribute extended modes and fill mode
			if not IsAttributeFetch then
				OverrideTileFetch = BgExtMode[Control]
				if AttrExtMode[Control] or BgExtMode[Control] then
					ExtData = ReadFpgaRam(FpgaRamSource[Control] * 0x400 + FetchAddress % 0x400)
				end
				if FillMode[Control] then
					return FillModeTileIndex
				end
			elseif FillMode[Control] then
				return FillModeAttrIndex * 0x55
			elseif AttrExtMode[Control] then
				return bit32.rshift(ExtData, 6) * 0x55
			end

			if InWindow then
				-- The window's own nametable/attributes (without fill/extended modes)
				const Value = ReadFpgaRam(WindowBank * 0x400 + FetchAddress)
				if IsAttributeFetch then
					return bit32.band(bit32.rshift(Value, Shift), 0x03) * 0x55
				end
				return Value
			end
		else
			-- Tile data fetches
			const IsBgFetch = NtFetchCounter < 33 or NtFetchCounter >= 49
			if InWindow and IsBgFetch then
				const WindowScanline = (GetFetchScanline() + WindowScrollY) % 240
				if OverrideTileFetch then
					const FetchAddress = bit32.bor(bit32.band(Address, 0xFF8), WindowScanline % 8, bit32.lshift(ExtData % 0x40, 12), bit32.lshift(BgExtModeOffset, 18))
					return ReadChr(FetchAddress, Address)
				end
				return InternalReadVram(bit32.bor(bit32.band(Address, 0x1FF8), WindowScanline % 8))
			elseif OverrideTileFetch and IsBgFetch then
				const FetchAddress = bit32.bor(bit32.band(Address, 0xFFF), bit32.lshift(ExtData % 0x40, 12), bit32.lshift(BgExtModeOffset, 18))
				return ReadChr(FetchAddress, Address)
			elseif SpriteExtMode and not IsBgFetch then
				const SpriteIndex = buffer.readu8(OamMappings, bit32.rshift(NtFetchCounter - 33, 1))
				const ExtBank = buffer.readu8(SpriteExtData, SpriteIndex)
				const FetchAddress = if LargeSprites
					then bit32.bor(bit32.lshift(SpriteExtBank, 21), bit32.lshift(ExtBank, 13), bit32.band(Address, 0x1FFF))
					else bit32.bor(bit32.lshift(SpriteExtBank, 20), bit32.lshift(ExtBank, 12), bit32.band(Address, 0xFFF))
				return ReadChr(FetchAddress, Address)
			end
		end

		return InternalReadVram(Address)
	end

	const function WriteVram(Address: number, Value: number)
		if Address < 0x2000 then
			const Offset = GetChrRomOffset(Address)
			if Offset >= 0 then
				ChrFlash.Write(Offset, Value)
				return
			end
		end
		InternalWriteVram(Address, Value)
	end

	const function CpuClock()
		JitterCounter = (JitterCounter + 1) % 0x100
		ParityCounter = not ParityCounter

		if CpuIrqEnabled and CpuIrqCounter ~= 0 then
			CpuIrqCounter -= 1
			if CpuIrqCounter == 0 then
				CpuIrqCounter = CpuIrqReloadValue
				CpuIrqPending = true
				UpdateIrqStatus()
			end
		end

		if PpuIdleCounter ~= 0 then
			PpuIdleCounter -= 1
			if PpuIdleCounter == 0 then
				-- 3 CPU cycles without a PPU read: the PPU no longer renders
				InFrame = false
				InHBlank = false
				ScanlineCounter = -1
				NtFetchCounter = 0
				NtReadCounter = 0
				OamAddr = 0
			end
		end
	end

	-- MesenCE's DebugReadRam
	const function DebugRead(Address: number): number
		const Base = PrgReadable[bit32.rshift(Address, 8)]
		return if Base >= 0 then buffer.readu8(Memory, Base + Address % 0x100) else bit32.rshift(Address, 8)
	end

	const function ReadRegister(Address: number): number
		if Address == 0x4100 then
			return HighMode + LowMode * 0x80
		elseif Address == 0x4120 then
			return ChrMode + (if WindowEnabled then 0x10 else 0) + (if SpriteExtMode then 0x20 else 0) + ChrSource * 0x40
		elseif Address >= 0x412A and Address <= 0x412D then
			return NtControlByte(Address - 0x412A + 1)
		elseif Address == 0x412F then
			return NtControlByte(Window)
		elseif Address == 0x4150 then
			return ScanlineCounter % 0x100
		elseif Address == 0x4151 then
			SlIrqPending = false
			UpdateIrqStatus()
			return (if InHBlank then 0x80 else 0) + (if InFrame then 0x40 else 0)
		elseif Address == 0x4154 then
			return JitterCounter
		elseif Address == 0x4157 then
			return if ParityCounter then 0x80 else 0
		elseif Address == 0x415F then
			const Value = ReadFpgaRam(FpgaRamAddr)
			FpgaRamAddr = (FpgaRamAddr + FpgaRamInc) % 0x2000
			return Value
		elseif Address == 0x4160 then
			return MapperVersion
		elseif Address == 0x4161 then
			return (if WifiIrqPending then 0x01 else 0) + (if CpuIrqPending then 0x40 else 0) + (if SlIrqPending then 0x80 else 0)
		elseif Address == 0x4280 then
			GenerateOamSlowUpdate()
		elseif Address == 0x4282 then
			GenerateExtUpdate()
		elseif Address == 0x4190 then
			return (if EspEnabled then 0x01 else 0) + (if WifiIrqEnabled then 0x02 else 0)
		elseif Address == 0x4191 then
			return (if DataReady then 0x40 else 0) + (if DataReceived then 0x80 else 0)
		elseif Address == 0x4192 then
			return if DataSent then 0x80 else 0
		elseif Address == 0xFFFA or Address == 0xFFFB then
			-- NMI vector reads end the frame
			InFrame = false
			LastPpuReadAddr = 0
			ScanlineCounter = 0
			SlIrqPending = false
			UpdateIrqStatus()
			if NmiVectorEnabled then
				return if Address == 0xFFFB then bit32.rshift(NmiVectorAddr, 8) else NmiVectorAddr % 0x100
			end
			return DebugRead(Address)
		elseif Address == 0xFFFE or Address == 0xFFFF then
			if IrqVectorEnabled then
				return if Address == 0xFFFF then bit32.rshift(IrqVectorAddr, 8) else IrqVectorAddr % 0x100
			end
			return DebugRead(Address)
		end

		if Address >= 0x4280 and Address < 0x4800 then
			-- Built-in OAM update code
			if Address >= 0x4282 then
				OamCodeLocked = false
			end
			if Address - 0x4280 < OamCodeSize then
				return buffer.readu8(OamCode, Address - 0x4280)
			end
		end

		if Address >= 0x6000 then
			if PrgFlash.IsSoftwareIdMode() then
				const Offset = GetPrgRomOffset(Address)
				if Offset >= 0 then
					return PrgFlash.Read(Offset)
				end
			end
			-- BaseMapper::InternalReadRam
			const Base = PrgPage[bit32.rshift(Address, 8)]
			return if Base >= 0 then buffer.readu8(Memory, Base + Address % 0x100) else 0
		end

		return Cart.GetOpenBus()
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x6000 then
			if Address == 0x4100 then
				HighMode = Value % 0x8
				LowMode = bit32.rshift(Value, 7)
				UpdateState()
			elseif Address == 0x4115 then
				FpgaRamBank = Value % 0x2
				UpdateState()
			elseif Address == 0x4120 then
				ChrMode = Value % 0x8
				WindowEnabled = bit32.btest(Value, 0x10)
				SpriteExtMode = bit32.btest(Value, 0x20)
				ChrSource = bit32.rshift(Value, 6)
				UpdateState()
			elseif Address == 0x4121 then
				BgExtModeOffset = Value % 0x20
			elseif Address == 0x4124 then
				FillModeTileIndex = Value
			elseif Address == 0x4125 then
				FillModeAttrIndex = Value % 0x4
			elseif Address == 0x412E then
				WindowBank = Value
			elseif Address == 0x412F then
				WriteNtControl(Window, Value)
			elseif Address == 0x4150 then
				SlIrqScanline = Value
			elseif Address == 0x4151 then
				SlIrqEnabled = true
			elseif Address == 0x4152 then
				SlIrqEnabled = false
				SlIrqPending = false
				UpdateIrqStatus()
			elseif Address == 0x4153 then
				SlIrqOffset = math.clamp(Value, 1, 170)
			elseif Address == 0x4157 then
				-- The real cartridge resets the parity a cycle late: the written state is inverted
				ParityCounter = true
			elseif Address == 0x4158 then
				CpuIrqReloadValue = CpuIrqReloadValue % 0x100 + Value * 0x100
			elseif Address == 0x4159 then
				CpuIrqReloadValue = CpuIrqReloadValue - CpuIrqReloadValue % 0x100 + Value
			elseif Address == 0x415A then
				CpuIrqEnabled = bit32.btest(Value, 0x01)
				CpuIrqEnableAfterAck = bit32.btest(Value, 0x02)
				CpuIrqAckOn4011 = bit32.btest(Value, 0x04)
				CpuIrqPending = false
				if CpuIrqEnabled then
					CpuIrqCounter = CpuIrqReloadValue
				end
				UpdateIrqStatus()
			elseif Address == 0x415B then
				AckCpuIrq()
			elseif Address == 0x415C then
				FpgaRamAddr = FpgaRamAddr % 0x100 + Value % 0x20 * 0x100
			elseif Address == 0x415D then
				FpgaRamAddr = FpgaRamAddr - FpgaRamAddr % 0x100 + Value
			elseif Address == 0x415E then
				FpgaRamInc = Value
			elseif Address == 0x415F then
				buffer.writeu8(Memory, MapperRamBase + FpgaRamAddr, Value)
				FpgaRamAddr = (FpgaRamAddr + FpgaRamInc) % 0x2000
			elseif Address == 0x416B then
				NmiVectorEnabled = bit32.btest(Value, 0x01)
				IrqVectorEnabled = bit32.btest(Value, 0x02)
			elseif Address == 0x416C then
				NmiVectorAddr = NmiVectorAddr % 0x100 + Value * 0x100
			elseif Address == 0x416D then
				NmiVectorAddr = NmiVectorAddr - NmiVectorAddr % 0x100 + Value
			elseif Address == 0x416E then
				IrqVectorAddr = IrqVectorAddr % 0x100 + Value * 0x100
			elseif Address == 0x416F then
				IrqVectorAddr = IrqVectorAddr - IrqVectorAddr % 0x100 + Value
			elseif Address == 0x4170 then
				WindowX1 = Value % 0x20
			elseif Address == 0x4171 then
				WindowX2 = Value % 0x20
			elseif Address == 0x4172 then
				WindowY1 = Value
			elseif Address == 0x4173 then
				WindowY2 = Value
			elseif Address == 0x4174 then
				WindowScrollX = Value % 0x20
			elseif Address == 0x4175 then
				WindowScrollY = Value
			elseif Address == 0x4190 then
				EspEnabled = bit32.btest(Value, 0x01)
				WifiIrqEnabled = bit32.btest(Value, 0x02)
			elseif Address == 0x4191 then
				DataReceived = false
			elseif Address == 0x4192 then
				DataSent = false
			elseif Address == 0x4193 then
				RecvDstAddr = Value % 0x8
			elseif Address == 0x4194 then
				SendSrcAddr = Value % 0x8
			elseif Address == 0x4240 then
				SpriteExtBank = Value % 0x8
			elseif Address == 0x4241 then
				OamSlowUpdatePage = Value % 0x8
			elseif Address == 0x4242 then
				OamExtUpdatePage = Value % 0x8
			elseif Address == 0x4243 then
				OamSpriteLimit = Value % 0x40
			elseif Address >= 0x4106 and Address <= 0x4107 then
				const Index = Address - 0x4106 + 1
				LowBanks[Index] = LowBanks[Index] % 0x100 + Value * 0x100
				UpdateState()
			elseif Address >= 0x4116 and Address <= 0x4117 then
				const Index = Address - 0x4116 + 1
				LowBanks[Index] = LowBanks[Index] - LowBanks[Index] % 0x100 + Value
				UpdateState()
			elseif Address >= 0x4108 and Address <= 0x410F then
				const Index = Address - 0x4108 + 1
				HighBanks[Index] = HighBanks[Index] % 0x100 + Value * 0x100
				UpdateState()
			elseif Address >= 0x4118 and Address <= 0x411F then
				const Index = Address - 0x4118 + 1
				HighBanks[Index] = HighBanks[Index] - HighBanks[Index] % 0x100 + Value
				UpdateState()
			elseif Address >= 0x4130 and Address <= 0x413F then
				const Index = Address - 0x4130 + 1
				ChrBanks[Index] = ChrBanks[Index] % 0x100 + Value * 0x100
				UpdateState()
			elseif Address >= 0x4140 and Address <= 0x414F then
				const Index = Address - 0x4140 + 1
				ChrBanks[Index] = ChrBanks[Index] - ChrBanks[Index] % 0x100 + Value
				UpdateState()
			elseif Address >= 0x4126 and Address <= 0x4129 then
				NtBanks[Address - 0x4126 + 1] = Value
				UpdateState()
			elseif Address >= 0x412A and Address <= 0x412D then
				WriteNtControl(Address - 0x412A + 1, Value)
				UpdateState()
			elseif Address >= 0x41A0 and Address <= 0x41AA then
				WriteAudioRegister(Address, Value)
			elseif Address >= 0x4200 and Address <= 0x423F then
				buffer.writeu8(SpriteExtData, Address - 0x4200, Value)
			end
			return
		end

		const Offset = GetPrgRomOffset(Address)
		if Offset >= 0 then
			PrgFlash.Write(Offset, Value)
		else
			Cart.WritePrgRam(Address, Value)
		end
	end

	-- $4011 reads return the audio level (and can acknowledge the CPU cycle IRQ)
	const function ReadRam(Address: number): number
		if Address == 0x4011 then
			if CpuIrqAckOn4011 then
				AckCpuIrq()
			end
			return Audio.GetLastOutput() * 2 % 0x100
		end
		return Cart.InternalRead(Address)
	end

	-- MesenCE's handlers for $2000 (sprite size) and $2003/$2004 (OAM Y positions for sprite evaluation)
	const function WritePpuRegister(Address: number, Value: number)
		if Address == 0x2000 then
			LargeSprites = bit32.btest(Value, 0x20)
		elseif Address == 0x2003 then
			OamAddr = Value
		elseif Address == 0x2004 then
			if OamAddr % 4 == 0 then
				buffer.writeu8(OamPosY, bit32.rshift(OamAddr, 2), Value)
			end
			OamAddr = (OamAddr + 1) % 0x100
		end
	end

	-- Register reads at the vectors and in flash software ID mode have side effects or other values
	const function IsReadPlain(Address: number): boolean
		return Address < 0xFFFA and not PrgFlash.IsSoftwareIdMode() and PrgReadable[bit32.rshift(Address, 8)] >= 0
	end

	const function Init()
		UpdateState()
		Cart.AddRegisterRange(0x6000, 0xFFFF, Cartridge.RegisterAny)
	end

	const function Reset(_SoftReset: boolean)
		WriteRegister(0x4100, 0x00)
		WriteRegister(0x4108, 0x00)
		WriteRegister(0x4118, 0x00)
		WriteRegister(0x4120, 0x00)
		WriteRegister(0x4130, 0x00)
		WriteRegister(0x4140, 0x00)
		WriteRegister(0x4126, 0x00)
		WriteRegister(0x4127, 0x00)
		WriteRegister(0x4128, 0x01)
		WriteRegister(0x4129, 0x01)
		WriteRegister(0x412E, 0x00)
		WriteRegister(0x412A, 0x00)
		WriteRegister(0x412B, 0x00)
		WriteRegister(0x412C, 0x00)
		WriteRegister(0x412D, 0x00)
		WriteRegister(0x412F, 0x80)
		WriteRegister(0x4241, 0x07)
		WriteRegister(0x4242, 0x06)
		WriteRegister(0x4152, 0x00)
		WriteRegister(0x4153, 0x87)
		WriteRegister(0x415A, 0x00)
		WriteRegister(0x416B, 0x00)
		WriteRegister(0x4190, 0x00)
		WriteRegister(0x41A9, 0x00)
		WriteRegister(0x41AA, 0x0F)
	end

	const function WriteFlag(Write: (Value: number) -> (), Flag: boolean)
		Write(if Flag then 1 else 0)
	end

	const function WriteBuffer(Write: (Value: number) -> (), Data: buffer)
		for Index = 0, buffer.len(Data) - 1 do
			Write(buffer.readu8(Data, Index))
		end
	end

	const function ReadBuffer(Read: () -> number, Data: buffer)
		for Index = 0, buffer.len(Data) - 1 do
			buffer.writeu8(Data, Index, Read())
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for _, Bank in HighBanks do
			Write(Bank)
		end
		for _, Bank in LowBanks do
			Write(Bank)
		end
		for _, Bank in ChrBanks do
			Write(Bank)
		end
		Write(FpgaRamBank)
		Write(HighMode)
		Write(LowMode)
		Write(ChrMode)
		Write(ChrSource)
		WriteFlag(Write, WindowEnabled)
		WriteFlag(Write, SpriteExtMode)
		Write(BgExtModeOffset)
		for _, Bank in NtBanks do
			Write(Bank)
		end
		for Index = 1, Window do
			WriteFlag(Write, AttrExtMode[Index])
			WriteFlag(Write, BgExtMode[Index])
			WriteFlag(Write, FillMode[Index])
			Write(FpgaRamSource[Index])
			Write(NtSource[Index])
		end
		Write(FillModeTileIndex)
		Write(FillModeAttrIndex)
		Write(WindowBank)
		Write(WindowX1)
		Write(WindowX2)
		Write(WindowY1)
		Write(WindowY2)
		Write(WindowScrollX)
		Write(WindowScrollY)
		WriteFlag(Write, InWindow)
		WriteFlag(Write, SlIrqEnabled)
		WriteFlag(Write, SlIrqPending)
		Write(SlIrqScanline)
		Write(SlIrqOffset)
		Write(LastPpuReadAddr)
		Write(ScanlineCounter)
		Write(PpuIdleCounter)
		Write(NtReadCounter)
		Write(PpuReadCounter)
		WriteFlag(Write, InFrame)
		WriteFlag(Write, InHBlank)
		Write(JitterCounter)
		WriteFlag(Write, ParityCounter)
		Write(CpuIrqCounter)
		Write(CpuIrqReloadValue)
		WriteFlag(Write, CpuIrqEnabled)
		WriteFlag(Write, CpuIrqPending)
		WriteFlag(Write, CpuIrqEnableAfterAck)
		WriteFlag(Write, CpuIrqAckOn4011)
		Write(FpgaRamAddr)
		Write(FpgaRamInc)
		WriteFlag(Write, NmiVectorEnabled)
		WriteFlag(Write, IrqVectorEnabled)
		Write(NmiVectorAddr)
		Write(IrqVectorAddr)
		WriteFlag(Write, OverrideTileFetch)
		Write(ExtData)
		Write(NtFetchCounter)
		WriteBuffer(Write, SpriteExtData)
		WriteBuffer(Write, OamPosY)
		WriteBuffer(Write, OamMappings)
		Write(SpriteExtBank)
		WriteFlag(Write, LargeSprites)
		Write(OamAddr)
		Write(OamExtUpdatePage)
		Write(OamSlowUpdatePage)
		Write(OamSpriteLimit)
		WriteBuffer(Write, OamCode)
		WriteFlag(Write, OamCodeLocked)
		WriteFlag(Write, EspEnabled)
		WriteFlag(Write, WifiIrqEnabled)
		WriteFlag(Write, WifiIrqPending)
		WriteFlag(Write, DataSent)
		WriteFlag(Write, DataReceived)
		WriteFlag(Write, DataReady)
		Write(SendSrcAddr)
		Write(RecvDstAddr)
		PrgFlash.Serialize(Write)
		ChrFlash.Serialize(Write)
		Audio.SerializeChannels(Write)
		WriteFlag(Write, OutputExpPin6)
		WriteFlag(Write, OutputExpPin9)
		WriteFlag(Write, OutputTo4011)
		Write(AudioVolume)
		Write(Audio.GetLastOutput())
	end

	const function Deserialize(Read: () -> number)
		for Index = 1, 8 do
			HighBanks[Index] = Read()
		end
		for Index = 1, 2 do
			LowBanks[Index] = Read()
		end
		for Index = 1, 16 do
			ChrBanks[Index] = Read()
		end
		FpgaRamBank = Read()
		HighMode = Read()
		LowMode = Read()
		ChrMode = Read()
		ChrSource = Read()
		WindowEnabled = Read() ~= 0
		SpriteExtMode = Read() ~= 0
		BgExtModeOffset = Read()
		for Index = 1, 4 do
			NtBanks[Index] = Read()
		end
		for Index = 1, Window do
			AttrExtMode[Index] = Read() ~= 0
			BgExtMode[Index] = Read() ~= 0
			FillMode[Index] = Read() ~= 0
			FpgaRamSource[Index] = Read()
			NtSource[Index] = Read()
		end
		FillModeTileIndex = Read()
		FillModeAttrIndex = Read()
		WindowBank = Read()
		WindowX1 = Read()
		WindowX2 = Read()
		WindowY1 = Read()
		WindowY2 = Read()
		WindowScrollX = Read()
		WindowScrollY = Read()
		InWindow = Read() ~= 0
		SlIrqEnabled = Read() ~= 0
		SlIrqPending = Read() ~= 0
		SlIrqScanline = Read()
		SlIrqOffset = Read()
		LastPpuReadAddr = Read()
		ScanlineCounter = Read()
		PpuIdleCounter = Read()
		NtReadCounter = Read()
		PpuReadCounter = Read()
		InFrame = Read() ~= 0
		InHBlank = Read() ~= 0
		JitterCounter = Read()
		ParityCounter = Read() ~= 0
		CpuIrqCounter = Read()
		CpuIrqReloadValue = Read()
		CpuIrqEnabled = Read() ~= 0
		CpuIrqPending = Read() ~= 0
		CpuIrqEnableAfterAck = Read() ~= 0
		CpuIrqAckOn4011 = Read() ~= 0
		FpgaRamAddr = Read()
		FpgaRamInc = Read()
		NmiVectorEnabled = Read() ~= 0
		IrqVectorEnabled = Read() ~= 0
		NmiVectorAddr = Read()
		IrqVectorAddr = Read()
		OverrideTileFetch = Read() ~= 0
		ExtData = Read()
		NtFetchCounter = Read()
		ReadBuffer(Read, SpriteExtData)
		ReadBuffer(Read, OamPosY)
		ReadBuffer(Read, OamMappings)
		SpriteExtBank = Read()
		LargeSprites = Read() ~= 0
		OamAddr = Read()
		OamExtUpdatePage = Read()
		OamSlowUpdatePage = Read()
		OamSpriteLimit = Read()
		ReadBuffer(Read, OamCode)
		OamCodeLocked = Read() ~= 0
		EspEnabled = Read() ~= 0
		WifiIrqEnabled = Read() ~= 0
		WifiIrqPending = Read() ~= 0
		DataSent = Read() ~= 0
		DataReceived = Read() ~= 0
		DataReady = Read() ~= 0
		SendSrcAddr = Read()
		RecvDstAddr = Read()
		PrgFlash.Deserialize(Read)
		ChrFlash.Deserialize(Read)
		Audio.DeserializeChannels(Read)
		OutputExpPin6 = Read() ~= 0
		OutputExpPin9 = Read() ~= 0
		OutputTo4011 = Read() ~= 0
		AudioVolume = Read()
		Audio.SetLastOutput(Read())
		UpdateAudioScale()
	end

	return {
		Init = Init,
		Reset = Reset,
		ReadRam = ReadRam,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		ReadVram = ReadVram,
		WriteVram = WriteVram,
		WritePpuRegister = WritePpuRegister,
		CpuClock = CpuClock,
		CatchUpAudio = Audio.CatchUp,
		ReportVoices = Audio.ReportVoices,
		ShiftCycles = Audio.ShiftCycles,
		IsReadPlain = IsReadPlain,
		BatteryRegions = BatteryRegions,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
