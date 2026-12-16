--!optimize 2
--!native

--[[
	Mapper 5 (MMC5), a port of MesenCE's MMC5: PRG/CHR banking modes with RAM banks, separate CHR sets
	for 8x16 sprites and backgrounds, ExRAM (nametable, extended attributes, CPU RAM), fill mode, the
	vertical split, the scanline IRQ (detected from the PPU's nametable fetch pattern), the multiplier
	and the expansion audio. MesenCE watches CPU writes to $2000-$2007 for the sprite size.

	Owned State
		PpuInFrame/NeedInFrame: in-frame detection from 3 identical nametable reads; cleared after 3 CPU
		cycles without a PPU read. SplitTileNumber counts nametable fetches since the line start (0-33
		background, 34+ sprite phase) and decides which CHR set the PPU sees.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewMmc5Audio = require("@Core/Mappers/Audio/Mmc5Audio")

const ExternalIrq = 1
const NametableSize = 0x400
-- Fewer dots than a line (341): margin for the once-per-line scanline detection
const MinimumScanlineDots = 256
-- 2 CPU cycles of master clocks in the fastest region (NTSC: 12 per cycle)
const IdleCheckClocks = 24

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	local SaveRamSize: number
	local WorkRamSize: number

	if Info.IsNes20 then
		SaveRamSize = Info.HeaderSaveRamSize
		WorkRamSize = Info.HeaderWorkRamSize
	elseif Info.IsInDatabase then
		SaveRamSize = Info.DatabaseSaveRamSize
		WorkRamSize = Info.DatabaseWorkRamSize
	else
		-- Unknown boards get a single 64 KB block of work or save RAM
		SaveRamSize = if Info.HasBattery then 0x10000 else 0
		WorkRamSize = if Info.HasBattery then 0 else 0x10000
	end

	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
		MapperRamSize = 0x400,
		RegisterStart = 0x5000,
		RegisterEnd = 0x5206,
		SaveRamSize = SaveRamSize,
		SaveRamPageSize = 0x2000,
		WorkRamSize = WorkRamSize,
		WorkRamPageSize = 0x2000,
		ForceSaveRamSize = true,
		ForceWorkRamSize = true,
		AllowRegisterRead = true,
		-- The empty nametable, then the fill-mode nametable
		ScratchSize = NametableSize * 2,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Info = Cart.Info
	const Memory = Cart.Memory
	const MapperRamBase = Cart.MapperRamBase
	const EmptyNametableBase = Cart.ScratchBase
	const FillNametableBase = Cart.ScratchBase + NametableSize
	const InternalRead = Cart.InternalRead
	const ChrReadable = Cart.ChrReadable
	const ChrWritable = Cart.ChrWritable
	const InternalWriteVram = Cart.InternalWriteVram
	-- Pattern table page bases (32 slots of 256 bytes) of CHR sets A and B, and of the set in use
	const SetAReadable: { number } = table.create(32, -1)
	SetAReadable[0] = -1
	const SetAWritable: { number } = table.create(32, -1)
	SetAWritable[0] = -1
	const SetBReadable: { number } = table.create(32, -1)
	SetBReadable[0] = -1
	const SetBWritable: { number } = table.create(32, -1)
	SetBWritable[0] = -1
	local PatternReadable = SetAReadable
	local PatternWritable = SetAWritable
	const InternalWriteRam = Cart.InternalWriteRam
	const Audio = NewMmc5Audio(Cart)

	-- MesenCE keeps the save RAM and ExRAM in one file, loaded only with save RAM; the CHR RAM is not saved
	const BatteryRegions: { Cartridge.BatteryRegion } = if Info.HasBattery and Cart.SaveRamSize > 0 then {
		{ Source = Memory, Base = Cart.SaveRamBase, Size = Cart.SaveRamSize },
		{ Source = Memory, Base = MapperRamBase, Size = Cart.MapperRamSize },
	} else {}

	-- Direct CHR reads (split screen and extended attributes) bypass the banking
	const UseChrRom = Cart.ChrRomSize > 0 or Cart.ChrRamSize == 0
	const ChrBase = if UseChrRom then Cart.ChrRomBase else Cart.ChrRamBase
	const ChrSize = if UseChrRom then Cart.ChrRomSize else Cart.ChrRamSize

	-- The last value written to $2000
	local PpuControl = 0

	local PrgRamProtect1 = 0
	local PrgRamProtect2 = 0

	local VerticalSplitEnabled = false
	local VerticalSplitRightSide = false
	local VerticalSplitDelimiterTile = 0
	local VerticalSplitScroll = 0
	local VerticalSplitBank = 0

	local SplitInSplitRegion = false
	local SplitTile = 0
	local SplitTileNumber = 0

	local MultiplierValue1 = 0
	local MultiplierValue2 = 0

	local NametableMapping = 0
	local ExtendedRamMode = 0

	-- Extended attribute mode (ExtendedRamMode 1)
	local ExAttributeLastNametableFetch = 0
	local ExAttrLastFetchCounter = 0
	local ExAttrSelectedChrBank = 0

	local PrgMode = 0
	const PrgBanks: { number } = table.create(5, 0)

	PrgBanks[0] = 0

	local ChrMode = 0
	local ChrUpperBits = 0
	const ChrBanks: { number } = table.create(12, 0)

	ChrBanks[0] = 0

	local LastChrReg = 0
	local PrevChrA = false

	local IrqCounterTarget = 0
	local IrqEnabled = false
	local ScanlineCounter = 0
	local IrqPending = false

	local NeedInFrame = false
	local PpuInFrame = false
	-- MesenCE clears "in frame" when its idle counter, set to 3 on each PPU read, counts down to 0 over the
	-- next 3 CPU cycles. With the PPU running behind the CPU this is evaluated lazily: the timeout falls at
	-- the start of cycle LastPpuReadCycle + 3 (the read's cycle as MesenCE's CPU had it).
	local LastPpuReadClock = 0
	local IdleTimeoutPending = false
	local LastPpuReadAddress = 0
	local NametableReadCounter = 0

	const function ReadFromChr(Position: number): number
		if ChrSize == 0 then
			return 0
		end

		return buffer.readu8(Memory, ChrBase + bit32.band(Position, ChrSize - 1))
	end

	-- Bank number, memory type and access for PRG register $5113-$5117
	const function GetCpuBankInfo(Register: number): (number, number, number)
		local BankNumber = PrgBanks[Register - 0x5113]
		local MemoryType = Cartridge.PrgRom
		local Access: number

		if (not bit32.btest(BankNumber, 0x80) and Register ~= 0x5117) or Register == 0x5113 then
			Access = Cartridge.Read

			if PrgRamProtect1 == 0x02 and PrgRamProtect2 == 0x01 then
				Access = Cartridge.ReadWrite
			end

			if Info.IsNes20 and (Cart.WorkRamSize >= 0x10000 or Cart.SaveRamSize >= 0x10000) then
				-- A single 64/128 KB block of save or work RAM (no licensed game does this)
				BankNumber %= 0x10
				MemoryType = if Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam
			else
				BankNumber %= 0x8

				-- Mirroring of the known boards: 1x 8 KB (banks 0-3), 2x 8 KB (0-3, 4-7), 1x 32 KB (0-3)
				if Info.IsNes20 or Info.IsInDatabase then
					MemoryType = Cartridge.WorkRam

					if Info.HasBattery and (BankNumber <= 3 or Cart.SaveRamSize > 0x2000) then
						MemoryType = Cartridge.SaveRam
					end

					if Cart.SaveRamSize + Cart.WorkRamSize ~= 0x4000 and BankNumber >= 4 then
						-- Banks 4-7 select the empty socket (open bus) unless there are 2x 8 KB
						Access = Cartridge.NoAccess
					end
				else
					MemoryType = if Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam
				end
			end
		else
			Access = Cartridge.Read
			BankNumber %= 0x80
		end

		return BankNumber, MemoryType, Access
	end

	const function UpdatePrgBanks()
		local Bank, MemoryType, Access = GetCpuBankInfo(0x5113)

		if Access == Cartridge.NoAccess then
			Cart.RemoveCpuMemoryMapping(0x6000, 0x7FFF)
		else
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, Bank, MemoryType, Access)
		end

		-- $5114: 8 KB at $8000 in mode 3
		if PrgMode == 3 then
			Bank, MemoryType, Access = GetCpuBankInfo(0x5114)
			Cart.SetCpuMemoryMapping(0x8000, 0x9FFF, Bank, MemoryType, Access)
		end

		-- $5115: 16 KB at $8000 in modes 1-2, 8 KB at $A000 in mode 3
		Bank, MemoryType, Access = GetCpuBankInfo(0x5115)

		if PrgMode == 1 or PrgMode == 2 then
			Cart.SetCpuMemoryMapping(0x8000, 0xBFFF, bit32.band(Bank, 0xFE), MemoryType, Access)
		elseif PrgMode == 3 then
			Cart.SetCpuMemoryMapping(0xA000, 0xBFFF, Bank, MemoryType, Access)
		end

		-- $5116: 8 KB at $C000 in modes 2-3
		if PrgMode == 2 or PrgMode == 3 then
			Bank, MemoryType, Access = GetCpuBankInfo(0x5116)
			Cart.SetCpuMemoryMapping(0xC000, 0xDFFF, Bank, MemoryType, Access)
		end

		-- $5117: 32 KB at $8000 (mode 0), 16 KB at $C000 (mode 1), 8 KB at $E000 (modes 2-3)
		Bank, MemoryType, Access = GetCpuBankInfo(0x5117)

		if PrgMode == 0 then
			Cart.SetCpuMemoryMapping(0x8000, 0xFFFF, bit32.band(Bank, 0x7C), MemoryType, Access)
		elseif PrgMode == 1 then
			Cart.SetCpuMemoryMapping(0xC000, 0xFFFF, bit32.band(Bank, 0x7E), MemoryType, Access)
		else
			Cart.SetCpuMemoryMapping(0xE000, 0xFFFF, Bank % 0x80, MemoryType, Access)
		end
	end

	-- CHR set A ($5120-$5127) serves 8x8 sprites and, with 8x16 sprites, the sprite fetches; set B
	-- ($5128-$512B) serves 8x16-mode backgrounds
	-- Maps CHR set A ($5120-$5127) or B ($5128-$512B); each mode covers all of $0000-$1FFF
	const function MapChrSet(ChrA: boolean)
		if ChrMode == 0 then
			Cart.SelectChrPage8x(0, bit32.lshift(ChrBanks[if ChrA then 0x07 else 0x0B], 3))
		elseif ChrMode == 1 then
			Cart.SelectChrPage4x(0, bit32.lshift(ChrBanks[if ChrA then 0x03 else 0x0B], 2))
			Cart.SelectChrPage4x(1, bit32.lshift(ChrBanks[if ChrA then 0x07 else 0x0B], 2))
		elseif ChrMode == 2 then
			Cart.SelectChrPage2x(0, bit32.lshift(ChrBanks[if ChrA then 0x01 else 0x09], 1))
			Cart.SelectChrPage2x(1, bit32.lshift(ChrBanks[if ChrA then 0x03 else 0x0B], 1))
			Cart.SelectChrPage2x(2, bit32.lshift(ChrBanks[if ChrA then 0x05 else 0x09], 1))
			Cart.SelectChrPage2x(3, bit32.lshift(ChrBanks[if ChrA then 0x07 else 0x0B], 1))
		else
			Cart.SelectChrPage(0, ChrBanks[if ChrA then 0x00 else 0x08])
			Cart.SelectChrPage(1, ChrBanks[if ChrA then 0x01 else 0x09])
			Cart.SelectChrPage(2, ChrBanks[if ChrA then 0x02 else 0x0A])
			Cart.SelectChrPage(3, ChrBanks[if ChrA then 0x03 else 0x0B])
			Cart.SelectChrPage(4, ChrBanks[if ChrA then 0x04 else 0x08])
			Cart.SelectChrPage(5, ChrBanks[if ChrA then 0x05 else 0x09])
			Cart.SelectChrPage(6, ChrBanks[if ChrA then 0x06 else 0x0A])
			Cart.SelectChrPage(7, ChrBanks[if ChrA then 0x07 else 0x0B])
		end
	end

	const function CaptureChrSet(Readable: { number }, Writable: { number })
		for Slot = 0, 31 do
			Readable[Slot] = ChrReadable[Slot]
			Writable[Slot] = ChrWritable[Slot]
		end
		Cart.ChrMapVersion += 1
	end

	-- MesenCE remaps the pattern tables each time the PPU moves between the background and the sprite
	-- fetches (with 8x16 sprites, twice per line). Both sets' page tables are captured when a bank register
	-- changes, and pattern accesses go through the current set's table.
	const function UpdateChrBanks(ForceUpdate: boolean)
		const LargeSprites = bit32.btest(PpuControl, 0x20)

		if not LargeSprites then
			-- 8x8 sprites reset the last written register logic
			LastChrReg = 0
		end

		const ChrA = not LargeSprites or (SplitTileNumber >= 32 and SplitTileNumber < 48) or (not PpuInFrame and LastChrReg <= 0x5127)

		if not ForceUpdate and ChrA == PrevChrA then
			return
		end

		PrevChrA = ChrA

		if ForceUpdate then
			MapChrSet(not ChrA)
			if ChrA then
				CaptureChrSet(SetBReadable, SetBWritable)
			else
				CaptureChrSet(SetAReadable, SetAWritable)
			end
			MapChrSet(ChrA)
			if ChrA then
				CaptureChrSet(SetAReadable, SetAWritable)
			else
				CaptureChrSet(SetBReadable, SetBWritable)
			end
		end

		PatternReadable = if ChrA then SetAReadable else SetBReadable
		PatternWritable = if ChrA then SetAWritable else SetBWritable
	end

	const function SwitchChrBank(Register: number, Value: number)
		const NewValue = bit32.bor(Value, bit32.lshift(ChrUpperBits, 8))

		if NewValue ~= ChrBanks[Register - 0x5120] or LastChrReg ~= Register then
			ChrBanks[Register - 0x5120] = NewValue
			LastChrReg = Register
			UpdateChrBanks(true)
		end
	end

	-- Applies the idle timeout if it fell at or before the start of cycle Cycle
	const function ApplyIdleTimeout(Cycle: number)
		if IdleTimeoutPending and Cycle >= Cart.GetCycleAtPpuDot(LastPpuReadClock) + 3 then
			-- Not rendering: 3 CPU cycles passed without a PPU read
			IdleTimeoutPending = false
			PpuInFrame = false
			UpdateChrBanks(true)
		end
	end

	-- Before CPU accesses (the PPU is caught up to the access)
	const function ApplyIdleTimeoutNow()
		if IdleTimeoutPending then
			ApplyIdleTimeout(Cart.GetCycleCount())
		end
	end

	const function SetNametableMapping(Value: number)
		NametableMapping = Value

		for Index = 0, 3 do
			const StartAddress = 0x2000 + Index * NametableSize
			const NametableId = bit32.rshift(Value, Index * 2) % 0x4

			if NametableId <= 1 then
				Cart.SetNametable(Index, NametableId)
			elseif NametableId == 2 then
				if ExtendedRamMode <= 1 then
					Cart.SetPpuMemoryMappingOffset(StartAddress, StartAddress + 0x3FF, Cartridge.ChrMapperRam, 0, Cartridge.ReadWrite)
				else
					Cart.SetPpuMemoryMappingSource(StartAddress, StartAddress + 0x3FF, EmptyNametableBase, 0, NametableSize, Cartridge.Read)
				end
			else
				Cart.SetPpuMemoryMappingSource(StartAddress, StartAddress + 0x3FF, FillNametableBase, 0, NametableSize, Cartridge.Read)
			end
		end
	end

	const function SetExtendedRamMode(Mode: number)
		ExtendedRamMode = Mode

		-- Modes 0-1: write-only (written as 0 outside of rendering, see WriteRam); 2: read/write; 3: read-only
		const Access = if Mode <= 1 then Cartridge.Write elseif Mode == 2 then Cartridge.ReadWrite else Cartridge.Read

		Cart.SetCpuMemoryMappingOffset(0x5C00, 0x5FFF, Cartridge.PrgMapperRam, 0, Access)

		SetNametableMapping(NametableMapping)
	end

	const function SetFillModeTile(Tile: number)
		buffer.fill(Memory, FillNametableBase, Tile, 32 * 30)
	end

	const function SetFillModeColor(Color: number)
		buffer.fill(Memory, FillNametableBase + 32 * 30, bit32.bor(Color, bit32.lshift(Color, 2), bit32.lshift(Color, 4), bit32.lshift(Color, 6)), 64)
	end

	const function ReadRam(Address: number): number
		const Value = InternalRead(Address)

		if Audio.IsPcmReadMode() then
			Audio.HandlePcmRead(Address, Value)
		end

		return Value
	end

	const function WriteRam(Address: number, Value: number)
		ApplyIdleTimeoutNow()
		if Address >= 0x5C00 and Address <= 0x5FFF and ExtendedRamMode <= 1 and not PpuInFrame then
			-- ExRAM modes 0-1 can only be written while the PPU renders (otherwise 0 is written)
			InternalWriteRam(Address, 0)
		else
			InternalWriteRam(Address, Value)
		end
	end

	-- A line starts at the read after 3 identical nametable reads (its first attribute read)
	const function StartLine()
		if not PpuInFrame and not NeedInFrame then
			NeedInFrame = true
			ScanlineCounter = 0
		else
			ScanlineCounter = (ScanlineCounter + 1) % 0x100

			if IrqCounterTarget == ScanlineCounter then
				IrqPending = true

				if IrqEnabled then
					Cart.SetIrqSource(ExternalIrq)
				end
			end
		end
	end

	-- Every PPU read comes here (hot): in-frame tracking and CHR set switching are written out
	-- in place
	const function ReadVram(Address: number, _OperationType: number): number
		-- Reads less than 2 CPU cycles' worth of master clocks apart are at most 2 cycles apart (no timeout
		-- between them); only longer gaps need the reads' cycles
		const DotClock = Cart.GetPpuDotClock()
		if IdleTimeoutPending and DotClock - LastPpuReadClock >= IdleCheckClocks then
			ApplyIdleTimeout(Cart.GetCycleAtPpuDot(DotClock))
		end
		const IsNametableRange = Address >= 0x2000 and Address <= 0x2FFF
		const IsNametableFetch = IsNametableRange and Address % 0x400 < 0x3C0

		if IsNametableFetch then
			SplitTileNumber += 1

			if NeedInFrame and not PpuInFrame then
				NeedInFrame = false
				PpuInFrame = true
			end
			if PpuInFrame then
				-- UpdateChrBanks(false): with 8x8 sprites set A stays selected (and the last register resets)
				if PrevChrA and not bit32.btest(PpuControl, 0x20) then
					LastChrReg = 0
				else
					UpdateChrBanks(false)
				end
			end
		end

		if NametableReadCounter >= 2 then
			StartLine()
		end
		if LastPpuReadAddress == Address then
			if NametableReadCounter < 2 and IsNametableRange then
				-- Count consecutive identical reads
				NametableReadCounter += 1

				if NametableReadCounter >= 2 then
					SplitTileNumber = 0
				end
			end
		else
			NametableReadCounter = 0
		end

		LastPpuReadClock = DotClock
		IdleTimeoutPending = true
		LastPpuReadAddress = Address

		if ExtendedRamMode <= 1 and PpuInFrame then
			if VerticalSplitEnabled then
				const Scanline = if SplitTileNumber >= 49 then (ScanlineCounter + 1) % 0x100 else ScanlineCounter
				const SplitScroll = (Scanline + VerticalSplitScroll) % 240
				const Column = (SplitTileNumber + 2) % 50

				if Address >= 0x2000 then
					if IsNametableFetch then
						if Column == 0 then
							SplitInSplitRegion = not VerticalSplitRightSide
						end

						if Column == VerticalSplitDelimiterTile and SplitTileNumber < 50 then
							-- Enter/exit the split at the column written to $5200
							SplitInSplitRegion = not SplitInSplitRegion
						elseif Column > 32 then
							-- Outside of the split region (or sprite fetches); ExRAM mode 1 may still apply
							SplitInSplitRegion = false
						end

						if SplitInSplitRegion then
							-- The split region's tiles come from ExRAM
							SplitTile = bit32.bor(bit32.lshift(bit32.band(SplitScroll, 0xF8), 2), Column)

							return buffer.readu8(Memory, MapperRamBase + SplitTile)
						end
					elseif SplitInSplitRegion then
						const Shift = bit32.bor(bit32.band(bit32.rshift(SplitTile, 4), 0x04), bit32.band(SplitTile, 0x02))
						const AttributeAddress = bit32.bor(0x3C0, bit32.rshift(bit32.band(SplitTile, 0x380), 4), bit32.rshift(SplitTile % 0x20, 2))
						const Palette = bit32.rshift(buffer.readu8(Memory, MapperRamBase + AttributeAddress), Shift) % 0x4
						-- The palette in all four positions
						return Palette * 0x55
					end
				elseif SplitInSplitRegion then
					-- The split region's pattern fetches use the $5202 bank and the split's fine scroll
					return ReadFromChr(bit32.lshift(VerticalSplitBank, 12) + bit32.bor(bit32.band(Address, 0xFFF8), SplitScroll % 0x8) % 0x1000)
				end
			end

			if ExtendedRamMode == 1 and (SplitTileNumber < 32 or SplitTileNumber >= 48) then
				-- Mode 1: each ExRAM byte replaces the attribute and the 4 KB CHR bank of its tile, in every
				-- nametable. The 3 fetches after a nametable fetch are altered.
				if IsNametableFetch then
					ExAttributeLastNametableFetch = Address % 0x400
					ExAttrLastFetchCounter = 3
				elseif ExAttrLastFetchCounter > 0 then
					ExAttrLastFetchCounter -= 1

					if ExAttrLastFetchCounter == 2 then
						-- The attribute fetch (ExRAM is read even though it is write-only to the CPU)
						const Value = buffer.readu8(Memory, MapperRamBase + ExAttributeLastNametableFetch)
						-- The top two bits of $5130 and the low 6 bits of ExRAM select the 4 KB bank
						ExAttrSelectedChrBank = bit32.bor(Value % 0x40, bit32.lshift(ChrUpperBits, 6))

						return bit32.rshift(bit32.band(Value, 0xC0), 6) * 0x55
					end
					-- The pattern fetches (low, then high)
					return ReadFromChr(bit32.lshift(ExAttrSelectedChrBank, 12) + Address % 0x1000)
				end
			end
		end

		-- InternalReadVram
		const Base = (if Address < 0x2000 then PatternReadable else ChrReadable)[Address // 256]
		return if Base >= 0 then buffer.readu8(Memory, Base + Address % 256) else Address % 256
	end

	-- Whole tile or sprite fetches (reads 1-2 dots apart) after a pattern read, or after two reads of the
	-- first nametable address (they start a line): their nametable reads only count in SplitTileNumber, unless
	-- the split screen, extended attributes, a CHR set change after the first one or the in-frame detection is
	-- involved
	const function GetFetchPages(NametableReads: number, FirstAddress: number, FirstDotClock: number): { number }?
		const StartsLine = NametableReadCounter == 1 and LastPpuReadAddress == FirstAddress

		if
			not PpuInFrame
			or (LastPpuReadAddress >= 0x2000 and not StartsLine)
			or (ExtendedRamMode <= 1 and (ExtendedRamMode == 1 or VerticalSplitEnabled))
			or (IdleTimeoutPending and FirstDotClock - LastPpuReadClock >= IdleCheckClocks)
		then
			return nil
		end

		local ChrA = true

		if bit32.btest(PpuControl, 0x20) then
			-- 8x16 sprites: set A serves reads 32-47 (the sprite fetches), set B the others
			ChrA = SplitTileNumber >= 31 and SplitTileNumber < 47

			-- The count restarts with the first read of a line
			const FirstTileNumber = if StartsLine then 0 else SplitTileNumber + 1
			const LastTileNumber = FirstTileNumber + NametableReads - 1

			if (StartsLine and ChrA) or (LastTileNumber >= 48 and FirstTileNumber < 48) or (LastTileNumber >= 32 and FirstTileNumber < 32) then
				return nil
			end
		end

		-- The set the first nametable read switches to (the reads follow, batched or not)
		if ChrA ~= PrevChrA then
			PrevChrA = ChrA
			PatternReadable = if ChrA then SetAReadable else SetBReadable
			PatternWritable = if ChrA then SetAWritable else SetBWritable
		end

		return PatternReadable
	end

	const function FinishFetches(NametableReads: number, LastAddress: number, LastDotClock: number)
		if not bit32.btest(PpuControl, 0x20) then
			LastChrReg = 0
		end

		if LastPpuReadAddress >= 0x2000 then
			StartLine()
			SplitTileNumber = NametableReads - 1
		else
			SplitTileNumber += NametableReads
		end

		NametableReadCounter = 0
		LastPpuReadClock = LastDotClock
		IdleTimeoutPending = true
		LastPpuReadAddress = LastAddress
	end

	-- CHR RAM writes go through the set in use (InternalWriteVram)
	const function WriteVram(Address: number, Value: number)
		if Address < 0x2000 then
			const Base = PatternWritable[Address // 256]
			if Base >= 0 then
				Cart.WriteVramPage(Base + Address % 256, Value)
			end
		else
			InternalWriteVram(Address, Value)
		end
	end

	const function WriteRegister(Address: number, Value: number)
		ApplyIdleTimeoutNow()
		if Address >= 0x5113 and Address <= 0x5117 then
			PrgBanks[Address - 0x5113] = Value
			UpdatePrgBanks()
		elseif Address >= 0x5120 and Address <= 0x512B then
			SwitchChrBank(Address, Value)
		elseif Address <= 0x5007 or Address == 0x5010 or Address == 0x5011 or Address == 0x5015 then
			Audio.WriteRegister(Address, Value)

			if Address == 0x5010 then
				Cart.UpdateReadHooks()
			end
		elseif Address == 0x5100 then
			PrgMode = Value % 0x4
			UpdatePrgBanks()
		elseif Address == 0x5101 then
			ChrMode = Value % 0x4
			UpdateChrBanks(true)
		elseif Address == 0x5102 then
			PrgRamProtect1 = Value % 0x4
			UpdatePrgBanks()
		elseif Address == 0x5103 then
			PrgRamProtect2 = Value % 0x4
			UpdatePrgBanks()
		elseif Address == 0x5104 then
			SetExtendedRamMode(Value % 0x4)
		elseif Address == 0x5105 then
			SetNametableMapping(Value)
		elseif Address == 0x5106 then
			SetFillModeTile(Value)
		elseif Address == 0x5107 then
			SetFillModeColor(Value % 0x4)
		elseif Address == 0x5130 then
			ChrUpperBits = Value % 0x4
		elseif Address == 0x5200 then
			VerticalSplitEnabled = bit32.btest(Value, 0x80)
			VerticalSplitRightSide = bit32.btest(Value, 0x40)
			VerticalSplitDelimiterTile = Value % 0x20
		elseif Address == 0x5201 then
			VerticalSplitScroll = Value
		elseif Address == 0x5202 then
			VerticalSplitBank = Value
		elseif Address == 0x5203 then
			IrqCounterTarget = Value
		elseif Address == 0x5204 then
			IrqEnabled = bit32.btest(Value, 0x80)

			if not IrqEnabled then
				Cart.ClearIrqSource(ExternalIrq)
			elseif IrqPending then
				Cart.SetIrqSource(ExternalIrq)
			end
		elseif Address == 0x5205 then
			MultiplierValue1 = Value
		elseif Address == 0x5206 then
			MultiplierValue2 = Value
		end
	end

	const function ReadRegister(Address: number): number
		ApplyIdleTimeoutNow()
		if Address == 0x5010 or Address == 0x5015 then
			return Audio.ReadRegister(Address)
		elseif Address == 0x5204 then
			const Value = bit32.bor(if PpuInFrame then 0x40 else 0, if IrqPending then 0x80 else 0)

			IrqPending = false
			Cart.ClearIrqSource(ExternalIrq)

			return Value
		elseif Address == 0x5205 then
			return (MultiplierValue1 * MultiplierValue2) % 0x100
		elseif Address == 0x5206 then
			return bit32.rshift(MultiplierValue1 * MultiplierValue2, 8)
		elseif Address == 0xFFFA or Address == 0xFFFB then
			-- NMI vector reads end the frame
			PpuInFrame = false
			UpdateChrBanks(true)
			LastPpuReadAddress = 0
			ScanlineCounter = 0
			IrqPending = false
			Cart.ClearIrqSource(ExternalIrq)

			-- MesenCE's DebugReadRam
			const Base = Cart.PrgReadable[bit32.rshift(Address, 8)]

			return if Base >= 0 then buffer.readu8(Memory, Base + Address % 0x100) else bit32.rshift(Address, 8)
		end

		return Cart.GetOpenBus()
	end

	-- MesenCE's Mmc5MemoryHandler: only the sprite size bit of $2000 is used
	const function WritePpuRegister(Address: number, Value: number)
		if Address % 0x8 == 0 then
			PpuControl = Value
		end
	end

	-- Register reads ($FFFA/$FFFB end the frame) and PCM read-mode reads have side effects
	const function IsReadPlain(Address: number): boolean
		return Address ~= 0xFFFA and Address ~= 0xFFFB and not (Address < 0xC000 and Audio.IsPcmReadMode())
	end

	-- ReadRam only adds the PCM read mode to the plain reads
	const function HooksPageReads(Page: number): boolean
		return Page >= 0x80 and Page < 0xC0 and Audio.IsPcmReadMode()
	end

	-- InitMapper
	Cart.AddRegisterRange(0xFFFA, 0xFFFB, Cartridge.RegisterRead)
	SplitTileNumber = 0
	SetExtendedRamMode(0)
	-- Romance of the Three Kingdoms II expects 8 KB PRG mode, games expect the last PRG bank at $E000
	WriteRegister(0x5100, 0x03)
	WriteRegister(0x5117, 0xFF)
	UpdateChrBanks(true)

	-- Lower bound on PPU dots until the scanline IRQ: the counter steps once per rendered line (on the read
	-- after three identical nametable reads, at the line start); a new frame resets it to 0, after which the
	-- target takes as many steps
	const function GetDotsUntilIrq(HasPendingEffect: boolean): number
		if not IrqEnabled then
			return math.huge
		end
		local Lines = (IrqCounterTarget - ScanlineCounter) % 256
		if Lines == 0 then
			Lines = 256
		end
		if IrqCounterTarget >= 1 then
			Lines = math.min(Lines, IrqCounterTarget)
		end

		const Dot = Cart.GetPpuFrameCycle() % 341

		if not HasPendingEffect and NametableReadCounter == 0 and Dot >= 4 and Dot <= 336 then
			-- Only the PPU's own fetches follow: the first identical reads are the ones at the end of this line
			return Lines * 341 - Dot
		end

		return (Lines - 1) * MinimumScanlineDots + 1
	end

	-- The soft reset's 8 CPU cycles run with rendering off: a pending idle timeout (at most 3 cycles away)
	-- falls during them, with the state it would see now
	const function ShiftCycles(Delta: number)
		Audio.ShiftCycles(Delta)
		if IdleTimeoutPending then
			IdleTimeoutPending = false
			PpuInFrame = false
			UpdateChrBanks(true)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PpuControl)
		Write(PrgRamProtect1)
		Write(PrgRamProtect2)
		Write(if VerticalSplitEnabled then 1 else 0)
		Write(if VerticalSplitRightSide then 1 else 0)
		Write(VerticalSplitDelimiterTile)
		Write(VerticalSplitScroll)
		Write(VerticalSplitBank)
		Write(if SplitInSplitRegion then 1 else 0)
		Write(SplitTile)
		Write(SplitTileNumber)
		Write(MultiplierValue1)
		Write(MultiplierValue2)
		Write(NametableMapping)
		Write(ExtendedRamMode)
		Write(ExAttributeLastNametableFetch)
		Write(ExAttrLastFetchCounter)
		Write(ExAttrSelectedChrBank)
		Write(PrgMode)
		for Index = 0, 4 do
			Write(PrgBanks[Index])
		end
		Write(ChrMode)
		Write(ChrUpperBits)
		for Index = 0, 11 do
			Write(ChrBanks[Index])
		end
		Write(LastChrReg)
		Write(IrqCounterTarget)
		Write(if IrqEnabled then 1 else 0)
		Write(ScanlineCounter)
		Write(if IrqPending then 1 else 0)
		Write(if NeedInFrame then 1 else 0)
		Write(if PpuInFrame then 1 else 0)
		Write(LastPpuReadClock)
		Write(if IdleTimeoutPending then 1 else 0)
		Write(LastPpuReadAddress)
		Write(NametableReadCounter)

		-- The captured CHR sets: the mapped slots only follow the set in use at the last bank update
		Write(if PrevChrA then 1 else 0)
		for Slot = 0, 31 do
			Write(SetAReadable[Slot])
			Write(SetAWritable[Slot])
			Write(SetBReadable[Slot])
			Write(SetBWritable[Slot])
		end

		Audio.Serialize(Write)
	end

	const function Deserialize(Read: () -> number)
		PpuControl = Read()
		PrgRamProtect1 = Read()
		PrgRamProtect2 = Read()
		VerticalSplitEnabled = Read() ~= 0
		VerticalSplitRightSide = Read() ~= 0
		VerticalSplitDelimiterTile = Read()
		VerticalSplitScroll = Read()
		VerticalSplitBank = Read()
		SplitInSplitRegion = Read() ~= 0
		SplitTile = Read()
		SplitTileNumber = Read()
		MultiplierValue1 = Read()
		MultiplierValue2 = Read()
		NametableMapping = Read()
		ExtendedRamMode = Read()
		ExAttributeLastNametableFetch = Read()
		ExAttrLastFetchCounter = Read()
		ExAttrSelectedChrBank = Read()
		PrgMode = Read()
		for Index = 0, 4 do
			PrgBanks[Index] = Read()
		end
		ChrMode = Read()
		ChrUpperBits = Read()
		for Index = 0, 11 do
			ChrBanks[Index] = Read()
		end
		LastChrReg = Read()
		IrqCounterTarget = Read()
		IrqEnabled = Read() ~= 0
		ScanlineCounter = Read()
		IrqPending = Read() ~= 0
		NeedInFrame = Read() ~= 0
		PpuInFrame = Read() ~= 0
		LastPpuReadClock = Read()
		IdleTimeoutPending = Read() ~= 0
		LastPpuReadAddress = Read()
		NametableReadCounter = Read()

		PrevChrA = Read() ~= 0
		for Slot = 0, 31 do
			SetAReadable[Slot] = Read()
			SetAWritable[Slot] = Read()
			SetBReadable[Slot] = Read()
			SetBWritable[Slot] = Read()
		end
		PatternReadable = if PrevChrA then SetAReadable else SetBReadable
		PatternWritable = if PrevChrA then SetAWritable else SetBWritable

		Audio.Deserialize(Read)
	end

	return {
		WriteRegister = WriteRegister,
		ReadRegister = ReadRegister,
		ReadRam = ReadRam,
		WriteRam = WriteRam,
		ReadVram = ReadVram,
		GetFetchPages = GetFetchPages,
		FinishFetches = FinishFetches,
		WriteVram = WriteVram,
		WritePpuRegister = WritePpuRegister,
		GetDotsUntilIrq = GetDotsUntilIrq,
		CatchUpAudio = Audio.CatchUp,
		ReportVoices = Audio.ReportVoices,
		ShiftCycles = ShiftCycles,
		IsReadPlain = IsReadPlain,
		HooksPageReads = HooksPageReads,
		BatteryRegions = BatteryRegions,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
