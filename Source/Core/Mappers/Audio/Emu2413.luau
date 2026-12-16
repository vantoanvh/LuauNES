--!optimize 2
--!native

--[[
	OPLL sound core of the Konami VRC7, a port of emu2413 v1.5.9 as MesenCE configures it: chip type VRC7 with
	its fifteen preset patches, created with a clock of 72 times the sample rate, so no rate conversion exists and
	every OPLL_calc is exactly one update_output + mix_output step (six FM channels).

	Only what that configuration reaches is ported: no rhythm section, noise or short noise, rate converter,
	panning or channel mask. Their state (and the registers that would drive it, which are still stored) is only
	kept for save states.

	Design Notes
		Slots are 1-based: slot S is MesenCE's slot S - 1 (odd: modulator, even: carrier). Only the six VRC7
		channels (slots 1-12) are stepped; slots 13-18 (channels 7-9) never reach the output, so their state only
		changes through register writes.
		Waveform and exponential tables are merged: WaveTable holds the sine magnitude plus NegativeBase for the
		sign bit, indexed by waveform and phase, and LinearModulator/LinearCarrier map magnitude plus attenuation
		to the final level (the carrier table already holds MesenCE's -x >> 1 channel output; a carrier's slot
		outputs are kept in that domain and converted back for save states).
		Slot parameters derived from the patch (wave table, total level, key scale, envelope rates, phase
		increment, AM, feedback) are cached by Commit, which MesenCE calls update_slots-wide whenever a slot has
		update requests. As in MesenCE the requests are not cleared when the envelope rate is 0, so Commit
		keeps running for those slots; Pending skips the repeats that cannot change anything.
		The EG counter is passed to the envelope as uint16_t, the LFO phases wrap like uint32_t/int32_t.
]]

const Attack = 0
const Decay = 1
const Sustain = 2
const Release = 3
const Damp = 4

const UpdateWs = 1
const UpdateTll = 2
const UpdateRks = 4
const UpdateEg = 8
const UpdateAll = 255

const EgMute = 127
const EgMax = 123

const SlotCount = 18
const SteppedSlots = 12
const ChannelCount = 9
const PatchCount = 32

const RegisterCount = 0x40

-- Wave table entries with the sign bit set are stored offset by this, above any attenuated positive magnitude
const NegativeBase = 0x1800
-- The largest magnitude reachable above NegativeBase: 2137 (fullsin_table[0]) + 127 * 16 (maximum attenuation)
const LinearSize = NegativeBase + 4170

-- (am_phase >> 6) as size_t when am_phase is negative: 2^64 mod 210
const AmWrapOffset = 16

-- exp_table
const ExpTable = {
	0, 3, 6, 8, 11, 14, 17, 20, 22, 25, 28, 31, 34, 37, 40, 42,
	45, 48, 51, 54, 57, 60, 63, 66, 69, 72, 75, 78, 81, 84, 87, 90,
	93, 96, 99, 102, 105, 108, 111, 114, 117, 120, 123, 126, 130, 133, 136, 139,
	142, 145, 148, 152, 155, 158, 161, 164, 168, 171, 174, 177, 181, 184, 187, 190,
	194, 197, 200, 204, 207, 210, 214, 217, 220, 224, 227, 231, 234, 237, 241, 244,
	248, 251, 255, 258, 262, 265, 268, 272, 276, 279, 283, 286, 290, 293, 297, 300,
	304, 308, 311, 315, 318, 322, 326, 329, 333, 337, 340, 344, 348, 352, 355, 359,
	363, 367, 370, 374, 378, 382, 385, 389, 393, 397, 401, 405, 409, 412, 416, 420,
	424, 428, 432, 436, 440, 444, 448, 452, 456, 460, 464, 468, 472, 476, 480, 484,
	488, 492, 496, 501, 505, 509, 513, 517, 521, 526, 530, 534, 538, 542, 547, 551,
	555, 560, 564, 568, 572, 577, 581, 585, 590, 594, 599, 603, 607, 612, 616, 621,
	625, 630, 634, 639, 643, 648, 652, 657, 661, 666, 670, 675, 680, 684, 689, 693,
	698, 703, 708, 712, 717, 722, 726, 731, 736, 741, 745, 750, 755, 760, 765, 770,
	774, 779, 784, 789, 794, 799, 804, 809, 814, 819, 824, 829, 834, 839, 844, 849,
	854, 859, 864, 869, 874, 880, 885, 890, 895, 900, 906, 911, 916, 921, 927, 932,
	937, 942, 948, 953, 959, 964, 969, 975, 980, 986, 991, 996, 1002, 1007, 1013, 1018,
}

-- fullsin_table[0..255], the first quarter of the sine
const SineQuarter = {
	2137, 1731, 1543, 1419, 1326, 1252, 1190, 1137, 1091, 1050, 1013, 979, 949, 920, 894, 869,
	846, 825, 804, 785, 767, 749, 732, 717, 701, 687, 672, 659, 646, 633, 621, 609,
	598, 587, 576, 566, 556, 546, 536, 527, 518, 509, 501, 492, 484, 476, 468, 461,
	453, 446, 439, 432, 425, 418, 411, 405, 399, 392, 386, 380, 375, 369, 363, 358,
	352, 347, 341, 336, 331, 326, 321, 316, 311, 307, 302, 297, 293, 289, 284, 280,
	276, 271, 267, 263, 259, 255, 251, 248, 244, 240, 236, 233, 229, 226, 222, 219,
	215, 212, 209, 205, 202, 199, 196, 193, 190, 187, 184, 181, 178, 175, 172, 169,
	167, 164, 161, 159, 156, 153, 151, 148, 146, 143, 141, 138, 136, 134, 131, 129,
	127, 125, 122, 120, 118, 116, 114, 112, 110, 108, 106, 104, 102, 100, 98, 96,
	94, 92, 91, 89, 87, 85, 83, 82, 80, 78, 77, 75, 74, 72, 70, 69,
	67, 66, 64, 63, 62, 60, 59, 57, 56, 55, 53, 52, 51, 49, 48, 47,
	46, 45, 43, 42, 41, 40, 39, 38, 37, 36, 35, 34, 33, 32, 31, 30,
	29, 28, 27, 26, 25, 24, 23, 23, 22, 21, 20, 20, 19, 18, 17, 17,
	16, 15, 15, 14, 13, 13, 12, 12, 11, 10, 10, 9, 9, 8, 8, 7,
	7, 7, 6, 6, 5, 5, 5, 4, 4, 4, 3, 3, 3, 2, 2, 2,
	2, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0,
}

-- VRC7 presets (Nuke.YKT): eight register bytes for each of the sixteen patches
const Vrc7Presets = {
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x03, 0x21, 0x05, 0x06, 0xE8, 0x81, 0x42, 0x27,
	0x13, 0x41, 0x14, 0x0D, 0xD8, 0xF6, 0x23, 0x12,
	0x11, 0x11, 0x08, 0x08, 0xFA, 0xB2, 0x20, 0x12,
	0x31, 0x61, 0x0C, 0x07, 0xA8, 0x64, 0x61, 0x27,
	0x32, 0x21, 0x1E, 0x06, 0xE1, 0x76, 0x01, 0x28,
	0x02, 0x01, 0x06, 0x00, 0xA3, 0xE2, 0xF4, 0xF4,
	0x21, 0x61, 0x1D, 0x07, 0x82, 0x81, 0x11, 0x07,
	0x23, 0x21, 0x22, 0x17, 0xA2, 0x72, 0x01, 0x17,
	0x35, 0x11, 0x25, 0x00, 0x40, 0x73, 0x72, 0x01,
	0xB5, 0x01, 0x0F, 0x0F, 0xA8, 0xA5, 0x51, 0x02,
	0x17, 0xC1, 0x24, 0x07, 0xF8, 0xF8, 0x22, 0x12,
	0x71, 0x23, 0x11, 0x06, 0x65, 0x74, 0x18, 0x16,
	0x01, 0x02, 0xD3, 0x05, 0xC9, 0x95, 0x03, 0x02,
	0x61, 0x63, 0x0C, 0x00, 0x94, 0xC0, 0x33, 0xF6,
	0x21, 0x72, 0x0D, 0x00, 0xC1, 0xD5, 0x56, 0x06,
}

-- am_table: each value repeats 8 times (13 three times) up to 13 and down again, ending with seven 0s
const AmTable: { number } = {}
do
	for Value = 0, 12 do
		for _ = 1, 8 do
			table.insert(AmTable, Value)
		end
	end
	for _ = 1, 3 do
		table.insert(AmTable, 13)
	end
	for Value = 12, 1, -1 do
		for _ = 1, 8 do
			table.insert(AmTable, Value)
		end
	end
	for _ = 1, 7 do
		table.insert(AmTable, 0)
	end
end

-- pm_table[row][column] at row * 8 + column + 1: the fnum offset of the pitch LFO, rough 14 cents depth
const PmTable = {
	0, 0, 0, 0, 0, 0, 0, 0,
	0, 0, 1, 0, 0, 0, -1, 0,
	0, 1, 2, 1, 0, -1, -2, -1,
	0, 1, 3, 1, 0, -1, -3, -1,
	0, 2, 4, 2, 0, -2, -4, -2,
	0, 2, 5, 2, 0, -2, -5, -2,
	0, 3, 6, 3, 0, -3, -6, -3,
	0, 3, 7, 3, 0, -3, -7, -3,
}

-- eg_step_tables[rate_l][index] at rate_l * 8 + index + 1
const EgStepTable = {
	0, 1, 0, 1, 0, 1, 0, 1,
	0, 1, 0, 1, 1, 1, 0, 1,
	0, 1, 1, 1, 0, 1, 1, 1,
	0, 1, 1, 1, 1, 1, 1, 1,
}

-- ml_table
const MlTable = { 1, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 20, 24, 24, 30, 30 }

-- The sine as a magnitude (plus NegativeBase for the sign), full wave first, then the half wave: index
-- waveform * 1024 + phase + 1
const WaveTable: { number } = table.create(2048, 0)
do
	const Full: { number } = table.create(1024, 0)
	for Index = 1, 256 do
		Full[Index] = SineQuarter[Index]
		Full[512 - Index + 1] = SineQuarter[Index]
	end
	for Index = 1, 512 do
		Full[512 + Index] = 0x8000 + Full[Index]
	end

	for Index = 1, 1024 do
		const Value = Full[Index]
		const Wave = if Value >= 0x8000 then Value - 0x8000 + NegativeBase else Value
		WaveTable[Index] = Wave
		WaveTable[1024 + Index] = if Index <= 512 then Wave else 0xFFF
	end
end

-- lookup_exp_table for magnitude plus attenuation, indexed Index + 1 (Index >= NegativeBase: negative)
const LinearModulator: { number } = table.create(LinearSize, 0)
const LinearCarrier: { number } = table.create(LinearSize, 0)
for Index = 0, LinearSize - 1 do
	const IsNegative = Index >= NegativeBase
	const Magnitude = if IsNegative then Index - NegativeBase else Index
	const Result = (ExpTable[255 - Magnitude % 256 + 1] + 1024) // 2 ^ (Magnitude // 256)
	if IsNegative then
		-- ~res << 1, then the channel output (-x >> 1)
		LinearModulator[Index + 1] = -Result * 2 - 2
		LinearCarrier[Index + 1] = Result + 1
	else
		LinearModulator[Index + 1] = Result * 2
		LinearCarrier[Index + 1] = 0 - Result
	end
end

-- The key scale level added to the total level (makeTllTable): [(block << 4 | fnum >> 5) * 4 + KL + 1]
const KeyScaleOffset: { number } = table.create(128 * 4, 0)
do
	const KlTable = { 0, 18, 24, 27.75, 30, 32.25, 33.75, 35.25, 36, 37.5, 38.25, 39, 39.75, 40.5, 41.25, 42 }
	for Block = 0, 7 do
		for Fnum = 0, 15 do
			for KeyLevel = 1, 3 do
				-- (int32_t) truncates toward zero, but only positive results are used
				const Attenuation = (KlTable[Fnum + 1] - 6 * (7 - Block)) // 1
				if Attenuation > 0 then
					KeyScaleOffset[(Block * 16 + Fnum) * 4 + KeyLevel + 1] = (Attenuation // 2 ^ (3 - KeyLevel)) / 0.375 // 1
				end
			end
		end
	end
end

-- OPLL_dumpToPatch of the presets: field arrays indexed by patch (slot patch number * 2 + carrier) + 1
const PresetAm: { number } = table.create(PatchCount, 0)
const PresetPm: { number } = table.create(PatchCount, 0)
const PresetEg: { number } = table.create(PatchCount, 0)
const PresetKr: { number } = table.create(PatchCount, 0)
const PresetMl: { number } = table.create(PatchCount, 0)
const PresetKl: { number } = table.create(PatchCount, 0)
const PresetTl: { number } = table.create(PatchCount, 0)
const PresetWs: { number } = table.create(PatchCount, 0)
const PresetFb: { number } = table.create(PatchCount, 0)
const PresetAr: { number } = table.create(PatchCount, 0)
const PresetDr: { number } = table.create(PatchCount, 0)
const PresetSl: { number } = table.create(PatchCount, 0)
const PresetRr: { number } = table.create(PatchCount, 0)
for Preset = 0, 15 do
	const Base = Preset * 8
	const Mod = Preset * 2 + 1
	const Car = Mod + 1
	const D0 = Vrc7Presets[Base + 1]
	const D1 = Vrc7Presets[Base + 2]
	const D2 = Vrc7Presets[Base + 3]
	const D3 = Vrc7Presets[Base + 4]
	const D4 = Vrc7Presets[Base + 5]
	const D5 = Vrc7Presets[Base + 6]
	const D6 = Vrc7Presets[Base + 7]
	const D7 = Vrc7Presets[Base + 8]
	PresetAm[Mod] = D0 // 128 % 2
	PresetAm[Car] = D1 // 128 % 2
	PresetPm[Mod] = D0 // 64 % 2
	PresetPm[Car] = D1 // 64 % 2
	PresetEg[Mod] = D0 // 32 % 2
	PresetEg[Car] = D1 // 32 % 2
	PresetKr[Mod] = D0 // 16 % 2
	PresetKr[Car] = D1 // 16 % 2
	PresetMl[Mod] = D0 % 16
	PresetMl[Car] = D1 % 16
	PresetKl[Mod] = D2 // 64 % 4
	PresetKl[Car] = D3 // 64 % 4
	PresetTl[Mod] = D2 % 64
	PresetTl[Car] = 0
	PresetFb[Mod] = D3 % 8
	PresetFb[Car] = 0
	PresetWs[Mod] = D3 // 8 % 2
	PresetWs[Car] = D3 // 16 % 2
	PresetAr[Mod] = D4 // 16
	PresetAr[Car] = D5 // 16
	PresetDr[Mod] = D4 % 16
	PresetDr[Car] = D5 % 16
	PresetSl[Mod] = D6 // 16
	PresetSl[Car] = D7 // 16
	PresetRr[Mod] = D6 % 16
	PresetRr[Car] = D7 % 16
end

export type Emu2413 = {
	Calc: () -> number,
	WriteReg: (Register: number, Value: number) -> (),
	Reset: () -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewEmu2413(): Emu2413
	-- Patches 1 and 2 are the custom patch registers $00-$07 write to; patches 3-32 are the presets 1-15
	const PatchAm = table.clone(PresetAm)
	const PatchPm = table.clone(PresetPm)
	const PatchEg = table.clone(PresetEg)
	const PatchKr = table.clone(PresetKr)
	const PatchMl = table.clone(PresetMl)
	const PatchKl = table.clone(PresetKl)
	const PatchTl = table.clone(PresetTl)
	const PatchWs = table.clone(PresetWs)
	const PatchFb = table.clone(PresetFb)
	const PatchAr = table.clone(PresetAr)
	const PatchDr = table.clone(PresetDr)
	const PatchSl = table.clone(PresetSl)
	const PatchRr = table.clone(PresetRr)

	-- Slot state, as OPLL_SLOT
	const Output0: { number } = table.create(SlotCount, 0)
	const Output1: { number } = table.create(SlotCount, 0)
	const PgPhase: { number } = table.create(SlotCount, 0)
	const PgOut: { number } = table.create(SlotCount, 0)
	const Fnum: { number } = table.create(SlotCount, 0)
	const Blk: { number } = table.create(SlotCount, 0)
	const EgState: { number } = table.create(SlotCount, 0)
	const Volume: { number } = table.create(SlotCount, 0)
	const KeyFlag: { number } = table.create(SlotCount, 0)
	const SusFlag: { number } = table.create(SlotCount, 0)
	const Tll: { number } = table.create(SlotCount, 0)
	const Rks: { number } = table.create(SlotCount, 0)
	const EgRateH: { number } = table.create(SlotCount, 0)
	const EgRateL: { number } = table.create(SlotCount, 0)
	const EgShift: { number } = table.create(SlotCount, 0)
	const EgOut: { number } = table.create(SlotCount, 0)
	const UpdateRequests: { number } = table.create(SlotCount, 0)

	-- Slot values derived from the state above by Commit
	-- The patch of the slot (patch number * 2 + carrier + 1), 2 ^ EgShift, the wave table's start in WaveTable,
	-- the row of PmTable (the pitch LFO's, or the zero row without PM), the multiplier of the frequency,
	-- the phase increment for the current pitch LFO step, AM (0 or 1) and the feedback multiplier
	const PatchOf: { number } = table.create(SlotCount, 1)
	const EgDiv: { number } = table.create(SlotCount, 1)
	const WaveBase: { number } = table.create(SlotCount, 1)
	const PmRow: { number } = table.create(SlotCount, 1)
	const PhaseMultiplier: { number } = table.create(SlotCount, 0)
	const PhaseIncrement: { number } = table.create(SlotCount, 0)
	const AmMask: { number } = table.create(SlotCount, 0)
	const FeedbackMultiplier: { number } = table.create(SlotCount, 0)
	-- Whether anything a Commit reads changed since the last one
	const Pending: { boolean } = table.create(SlotCount, false)

	const Registers: { number } = table.create(RegisterCount, 0)
	const PatchNumber: { number } = table.create(ChannelCount, 0)

	local TestFlag = 0
	local TestEg = false
	local TestResetLfo = false
	local TestResetPhase = false
	local TestFastLfo = false
	local SlotKeyStatus = 0
	local EgCounter = 0
	local PmPhase = 0
	local AmPhase = 0
	local LfoAm = 0
	local PmStep = 0
	local MixOut = 0

	const function RequestUpdate(Slot: number, Flags: number)
		UpdateRequests[Slot] = bit32.bor(UpdateRequests[Slot], Flags)
		Pending[Slot] = true
	end

	-- AttackStep (lookup_attack_step) for rates 1-11 index the table by the counter shifted by EgShift (Div)
	const function GetAttackStep(RateH: number, RateL: number, Counter: number, Div: number): number
		if RateH >= 12 and RateH <= 14 then
			return 16 - RateH - EgStepTable[RateL * 8 + Counter // 4 % 4 * 2 + 1]
		elseif RateH == 0 or RateH == 15 then
			return 0
		end
		return if EgStepTable[RateL * 8 + Counter // Div % 8 + 1] ~= 0 then 4 else 0
	end

	-- lookup_decay_step
	const function GetDecayStep(RateH: number, RateL: number, Counter: number, Div: number): number
		if RateH == 13 then
			return EgStepTable[RateL * 8 + Counter // 4 % 4 * 2 + Counter % 2 + 1]
		elseif RateH == 14 then
			return EgStepTable[RateL * 8 + Counter // 4 % 4 * 2 + 1] + 1
		elseif RateH == 15 then
			return 2
		elseif RateH == 0 then
			return 0
		end
		return EgStepTable[RateL * 8 + Counter // Div % 8 + 1]
	end

	-- commit_slot_update, plus the caches derived from the patch
	const function Commit(Slot: number)
		const Patch = PatchOf[Slot]
		const Requests = UpdateRequests[Slot]
		const BlkFnum = Blk[Slot] * 512 + Fnum[Slot] % 512
		const IsCarrier = Slot % 2 == 0

		if bit32.btest(Requests, UpdateWs) then
			WaveBase[Slot] = PatchWs[Patch] * 1024 + 1
		end

		if bit32.btest(Requests, UpdateTll) then
			Tll[Slot] = (if IsCarrier then Volume[Slot] else PatchTl[Patch]) * 2 + KeyScaleOffset[BlkFnum // 32 * 4 + PatchKl[Patch] + 1]
		end

		if bit32.btest(Requests, UpdateRks) then
			const Index = BlkFnum // 256
			Rks[Slot] = if PatchKr[Patch] ~= 0 then Index else Index // 4
		end

		PhaseMultiplier[Slot] = MlTable[PatchMl[Patch] + 1] * 2 ^ Blk[Slot]
		PmRow[Slot] = if PatchPm[Patch] ~= 0 then Fnum[Slot] // 64 % 8 * 8 + 1 else 1
		PhaseIncrement[Slot] = (Fnum[Slot] % 512 * 2 + PmTable[PmRow[Slot] + PmStep]) * PhaseMultiplier[Slot] // 4
		AmMask[Slot] = PatchAm[Patch]
		FeedbackMultiplier[Slot] = if PatchFb[Patch] > 0 then 2 ^ PatchFb[Patch] else 0

		if bit32.btest(Requests, UpdateRks + UpdateEg) then
			-- get_parameter_rate
			local ParameterRate = 0
			const State = EgState[Slot]
			if IsCarrier or KeyFlag[Slot] ~= 0 then
				if State == Attack then
					ParameterRate = PatchAr[Patch]
				elseif State == Decay then
					ParameterRate = PatchDr[Patch]
				elseif State == Sustain then
					ParameterRate = if PatchEg[Patch] ~= 0 then 0 else PatchRr[Patch]
				elseif State == Release then
					ParameterRate = if SusFlag[Slot] ~= 0 then 5 elseif PatchEg[Patch] ~= 0 then PatchRr[Patch] else 7
				elseif State == Damp then
					ParameterRate = 12
				end
			end

			if ParameterRate == 0 then
				-- MesenCE returns here without clearing the update requests
				EgShift[Slot] = 0
				EgDiv[Slot] = 1
				EgRateH[Slot] = 0
				EgRateL[Slot] = 0
				Pending[Slot] = false
				return
			end

			const RateH = math.min(15, ParameterRate + Rks[Slot] // 4)
			EgRateH[Slot] = RateH
			EgRateL[Slot] = Rks[Slot] % 4
			local Shift = 0
			if State == Attack then
				if RateH > 0 and RateH < 12 then
					Shift = 13 - RateH
				end
			elseif RateH < 13 then
				Shift = 13 - RateH
			end
			EgShift[Slot] = Shift
			EgDiv[Slot] = 2 ^ Shift
		end

		UpdateRequests[Slot] = 0
		Pending[Slot] = false
	end

	const function SetPatch(Channel: number, Number: number)
		const Mod = Channel * 2 + 1
		PatchNumber[Channel + 1] = Number
		PatchOf[Mod] = Number * 2 + 1
		PatchOf[Mod + 1] = Number * 2 + 2
		RequestUpdate(Mod, UpdateAll)
		RequestUpdate(Mod + 1, UpdateAll)
	end

	const function SlotOn(Slot: number)
		KeyFlag[Slot] = 1
		EgState[Slot] = Damp
		RequestUpdate(Slot, UpdateEg)
	end

	const function SlotOff(Slot: number)
		KeyFlag[Slot] = 0
		if Slot % 2 == 0 then
			EgState[Slot] = Release
			RequestUpdate(Slot, UpdateEg)
		elseif UpdateRequests[Slot] ~= 0 then
			-- A modulator's rate depends on its key flag, which is not requested but is read by the
			-- (still requested) Commit
			Pending[Slot] = true
		end
	end

	-- update_key_status. The rhythm bits of register $0E (ignored by the VRC7 otherwise) still key slots 13-18.
	const function UpdateKeyStatus()
		const Rhythm = Registers[0x0E + 1]
		local NewStatus = 0
		for Channel = 0, 8 do
			if bit32.btest(Registers[0x20 + Channel + 1], 0x10) then
				NewStatus = bit32.bor(NewStatus, bit32.lshift(3, Channel * 2))
			end
		end

		if bit32.btest(Rhythm, 0x20) then
			if bit32.btest(Rhythm, 0x10) then
				NewStatus = bit32.bor(NewStatus, bit32.lshift(3, 12))
			end
			if bit32.btest(Rhythm, 0x01) then
				NewStatus = bit32.bor(NewStatus, bit32.lshift(1, 14))
			end
			if bit32.btest(Rhythm, 0x08) then
				NewStatus = bit32.bor(NewStatus, bit32.lshift(1, 15))
			end
			if bit32.btest(Rhythm, 0x04) then
				NewStatus = bit32.bor(NewStatus, bit32.lshift(1, 16))
			end
			if bit32.btest(Rhythm, 0x02) then
				NewStatus = bit32.bor(NewStatus, bit32.lshift(1, 17))
			end
		end

		const Updated = bit32.bxor(SlotKeyStatus, NewStatus)
		if Updated ~= 0 then
			for Index = 0, 17 do
				const Bit = bit32.lshift(1, Index)
				if bit32.btest(Updated, Bit) then
					if bit32.btest(NewStatus, Bit) then
						SlotOn(Index + 1)
					else
						SlotOff(Index + 1)
					end
				end
			end
		end
		SlotKeyStatus = NewStatus
	end

	-- A write to the modulator (Register 0, 2, 4, 6) or carrier (1, 3, 5, 7) fields of the custom patch
	-- reaches every channel that uses patch 0
	const function RequestCustomPatch(Carrier: number, Flags: number)
		for Channel = 0, 8 do
			if PatchNumber[Channel + 1] == 0 then
				RequestUpdate(Channel * 2 + 1 + Carrier, Flags)
			end
		end
	end

	-- OPLL_writeReg
	const function WriteReg(Register: number, Value: number)
		if Register >= RegisterCount then
			return
		end

		-- Mirror registers
		if (Register >= 0x19 and Register <= 0x1F) or (Register >= 0x29 and Register <= 0x2F) or (Register >= 0x39 and Register <= 0x3F) then
			Register -= 9
		end
		Registers[Register + 1] = Value

		if Register <= 0x01 then
			const Patch = Register + 1
			PatchAm[Patch] = Value // 128 % 2
			PatchPm[Patch] = Value // 64 % 2
			PatchEg[Patch] = Value // 32 % 2
			PatchKr[Patch] = Value // 16 % 2
			PatchMl[Patch] = Value % 16
			RequestCustomPatch(Register, UpdateRks + UpdateEg)
		elseif Register == 0x02 then
			PatchKl[1] = Value // 64 % 4
			PatchTl[1] = Value % 64
			RequestCustomPatch(0, UpdateTll)
		elseif Register == 0x03 then
			PatchKl[2] = Value // 64 % 4
			PatchWs[2] = Value // 16 % 2
			PatchWs[1] = Value // 8 % 2
			PatchFb[1] = Value % 8
			RequestCustomPatch(0, UpdateWs)
			RequestCustomPatch(1, UpdateWs + UpdateTll)
		elseif Register <= 0x05 then
			const Patch = Register - 0x03
			PatchAr[Patch] = Value // 16
			PatchDr[Patch] = Value % 16
			RequestCustomPatch(Register - 0x04, UpdateEg)
		elseif Register <= 0x07 then
			const Patch = Register - 0x05
			PatchSl[Patch] = Value // 16
			PatchRr[Patch] = Value % 16
			RequestCustomPatch(Register - 0x06, UpdateEg)
		elseif Register == 0x0F then
			TestFlag = Value
			TestEg = bit32.btest(Value, 1)
			TestResetLfo = bit32.btest(Value, 2)
			TestResetPhase = bit32.btest(Value, 4)
			TestFastLfo = bit32.btest(Value, 8)
		elseif Register >= 0x10 and Register <= 0x18 then
			-- The VRC7 has six channels
			if Register >= 0x16 then
				return
			end
			const Channel = Register - 0x10
			const NewFnum = Value + Registers[0x20 + Channel + 1] % 2 * 256
			Fnum[Channel * 2 + 1] = NewFnum
			Fnum[Channel * 2 + 2] = NewFnum
			RequestUpdate(Channel * 2 + 1, UpdateEg + UpdateRks + UpdateTll)
			RequestUpdate(Channel * 2 + 2, UpdateEg + UpdateRks + UpdateTll)
		elseif Register >= 0x20 and Register <= 0x28 then
			if Register >= 0x26 then
				return
			end
			const Channel = Register - 0x20
			const NewFnum = Value % 2 * 256 + Registers[0x10 + Channel + 1]
			const NewBlk = Value // 2 % 8
			for Slot = Channel * 2 + 1, Channel * 2 + 2 do
				Fnum[Slot] = NewFnum
				Blk[Slot] = NewBlk
				RequestUpdate(Slot, UpdateEg + UpdateRks + UpdateTll)
			end
			-- set_sus_flag
			SusFlag[Channel * 2 + 2] = Value // 32 % 2
			RequestUpdate(Channel * 2 + 2, UpdateEg)
			UpdateKeyStatus()
		elseif Register >= 0x30 and Register <= 0x38 then
			if Register >= 0x36 then
				return
			end
			const Channel = Register - 0x30
			SetPatch(Channel, Value // 16 % 16)
			-- set_volume
			Volume[Channel * 2 + 2] = Value % 16 * 4
			RequestUpdate(Channel * 2 + 2, UpdateTll)
		end
	end

	-- OPLL_reset
	const function Reset()
		SlotKeyStatus = 0
		EgCounter = 0
		PmPhase = 0
		AmPhase = 0

		-- reset_slot (leaves the envelope rates and the update requests)
		for Slot = 1, SlotCount do
			Output0[Slot] = 0
			Output1[Slot] = 0
			PgPhase[Slot] = 0
			PgOut[Slot] = 0
			Fnum[Slot] = 0
			Blk[Slot] = 0
			EgState[Slot] = Release
			Volume[Slot] = 0
			KeyFlag[Slot] = 0
			SusFlag[Slot] = 0
			Tll[Slot] = 0
			Rks[Slot] = 0
			EgShift[Slot] = 0
			EgDiv[Slot] = 1
			EgOut[Slot] = EgMute
			WaveBase[Slot] = 1
		end

		for Channel = 0, ChannelCount - 1 do
			SetPatch(Channel, 0)
		end
		for Register = 0, RegisterCount - 1 do
			WriteReg(Register, 0)
		end
	end

	-- OPLL_calc: update_output (update_ampm, update_slots and the six channels) and mix_output
	const function Calc(): number
		-- Locals are faster than upvalues in the loops
		const Output0 = Output0
		const Output1 = Output1
		const PgPhase = PgPhase
		const PgOut = PgOut
		const EgOut = EgOut
		const EgState = EgState
		const EgRateH = EgRateH
		const EgRateL = EgRateL
		const EgDiv = EgDiv
		const PhaseIncrement = PhaseIncrement
		const Pending = Pending
		const Tll = Tll
		const AmMask = AmMask
		const FeedbackMultiplier = FeedbackMultiplier
		const WaveBase = WaveBase
		const WaveTable = WaveTable
		const LinearModulator = LinearModulator
		const LinearCarrier = LinearCarrier

		-- update_ampm
		if TestResetLfo then
			PmPhase = 0
			AmPhase = 0
		elseif TestFastLfo then
			PmPhase += 1024
			AmPhase += 64
		else
			PmPhase += 1
			AmPhase += 1
		end
		if PmPhase >= 0x100000000 then
			PmPhase -= 0x100000000
		end
		if AmPhase >= 0x80000000 then
			AmPhase -= 0x100000000
		end
		const AmStep = AmPhase // 64
		LfoAm = AmTable[(if AmStep >= 0 then AmStep % 210 else (AmStep % 210 + AmWrapOffset) % 210) + 1]

		-- The pitch LFO moves the phase increments
		const NewPmStep = PmPhase // 1024 % 8
		if NewPmStep ~= PmStep then
			PmStep = NewPmStep
			for Slot = 1, SteppedSlots do
				PhaseIncrement[Slot] = (Fnum[Slot] % 512 * 2 + PmTable[PmRow[Slot] + NewPmStep]) * PhaseMultiplier[Slot] // 4
			end
		end

		-- update_slots
		EgCounter += 1
		if EgCounter >= 0x100000000 then
			EgCounter = 0
		end
		-- calc_envelope takes the counter as uint16_t
		const Counter = EgCounter % 0x10000

		for Slot = 1, SteppedSlots do
			if Pending[Slot] then
				Commit(Slot)
			end

			-- calc_envelope
			local Out = EgOut[Slot]
			const State = EgState[Slot]
			const RateH = EgRateH[Slot]
			const Div = EgDiv[Slot]
			if State == Attack then
				if Out > 0 and RateH > 0 and Counter % Div < 4 then
					const Step = GetAttackStep(RateH, EgRateL[Slot], Counter, Div)
					if Step > 0 then
						Out = math.max(0, Out - bit32.rshift(Out, Step) - 1)
					end
				end
			elseif RateH > 0 and Counter % Div == 0 then
				Out = math.min(EgMute, Out + GetDecayStep(RateH, EgRateL[Slot], Counter, Div))
			end

			if State == Damp then
				-- DAMP to ATTACK happens when the envelope reaches EG_MAX, in step with its progress
				if Out >= EgMax and Counter % Div == 0 then
					-- start_envelope
					if PatchAr[PatchOf[Slot]] + Rks[Slot] // 4 >= 15 then
						EgState[Slot] = Decay
						Out = 0
					else
						EgState[Slot] = Attack
					end
					RequestUpdate(Slot, UpdateEg)

					-- A carrier restarts the phases of both its slots (no slot keeps its phase on VRC7)
					if Slot % 2 == 0 then
						PgPhase[Slot] = 0
						PgPhase[Slot - 1] = 0
					end
				end
			elseif State == Attack then
				if Out == 0 then
					EgState[Slot] = Decay
					RequestUpdate(Slot, UpdateEg)
				end
			elseif State == Decay then
				-- Checked every cycle, not in step with the envelope
				if Out // 8 == PatchSl[PatchOf[Slot]] then
					EgState[Slot] = Sustain
					RequestUpdate(Slot, UpdateEg)
				end
			end

			EgOut[Slot] = if TestEg then 0 else Out

			-- calc_phase
			const Phase = (if TestResetPhase then PhaseIncrement[Slot] else PgPhase[Slot] + PhaseIncrement[Slot]) % 0x80000
			PgPhase[Slot] = Phase
			PgOut[Slot] = Phase // 512
		end

		-- calc_slot_mod and calc_slot_car of each channel, summed by mix_output
		local Mix = 0
		for Mod = 1, SteppedSlots, 2 do
			const Car = Mod + 1

			const PreviousMod = Output0[Mod]
			const Feedback = (Output1[Mod] + PreviousMod) * FeedbackMultiplier[Mod] // 512
			Output1[Mod] = PreviousMod
			local ModOut = 0
			const ModEg = EgOut[Mod]
			if ModEg <= EgMax then
				const Attenuation = math.min(EgMute, ModEg + Tll[Mod] + AmMask[Mod] * LfoAm) * 16
				ModOut = LinearModulator[WaveTable[WaveBase[Mod] + (PgOut[Mod] + Feedback) % 1024] + Attenuation + 1]
			end
			Output0[Mod] = ModOut

			Output1[Car] = Output0[Car]
			local CarOut = 0
			const CarEg = EgOut[Car]
			if CarEg <= EgMax then
				const Attenuation = math.min(EgMute, CarEg + Tll[Car] + AmMask[Car] * LfoAm) * 16
				CarOut = LinearCarrier[WaveTable[WaveBase[Car] + (PgOut[Car] + ModOut) % 1024] + Attenuation + 1]
			end
			Output0[Car] = CarOut
			Mix += CarOut
		end

		MixOut = Mix
		return Mix
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 1, RegisterCount do
			Write(Registers[Index])
		end
		Write(TestFlag)
		Write(SlotKeyStatus)
		Write(EgCounter)
		Write(PmPhase)
		Write(AmPhase)
		Write(LfoAm)
		for Channel = 1, ChannelCount do
			Write(PatchNumber[Channel])
		end

		for Slot = 1, SlotCount do
			Write(Output0[Slot])
			Write(Output1[Slot])
			Write(PgPhase[Slot])
			Write(PgOut[Slot])
			Write(Fnum[Slot])
			Write(Blk[Slot])
			Write(EgState[Slot])
			Write(Volume[Slot])
			Write(KeyFlag[Slot])
			Write(SusFlag[Slot])
			Write(Tll[Slot])
			Write(Rks[Slot])
			Write(EgRateH[Slot])
			Write(EgRateL[Slot])
			Write(EgShift[Slot])
			Write(EgOut[Slot])
			Write(UpdateRequests[Slot])
		end

		Write(MixOut)

		for Patch = 1, 2 do
			Write(PatchTl[Patch])
			Write(PatchFb[Patch])
			Write(PatchEg[Patch])
			Write(PatchMl[Patch])
			Write(PatchAr[Patch])
			Write(PatchDr[Patch])
			Write(PatchSl[Patch])
			Write(PatchRr[Patch])
			Write(PatchKr[Patch])
			Write(PatchKl[Patch])
			Write(PatchAm[Patch])
			Write(PatchPm[Patch])
			Write(PatchWs[Patch])
		end
	end

	const function Deserialize(Read: () -> number)
		for Index = 1, RegisterCount do
			Registers[Index] = Read()
		end
		TestFlag = Read()
		TestEg = bit32.btest(TestFlag, 1)
		TestResetLfo = bit32.btest(TestFlag, 2)
		TestResetPhase = bit32.btest(TestFlag, 4)
		TestFastLfo = bit32.btest(TestFlag, 8)
		SlotKeyStatus = Read()
		EgCounter = Read()
		PmPhase = Read()
		AmPhase = Read()
		LfoAm = Read()
		for Channel = 1, ChannelCount do
			PatchNumber[Channel] = Read()
		end

		for Slot = 1, SlotCount do
			Output0[Slot] = Read()
			Output1[Slot] = Read()
			PgPhase[Slot] = Read()
			PgOut[Slot] = Read()
			Fnum[Slot] = Read()
			Blk[Slot] = Read()
			EgState[Slot] = Read()
			Volume[Slot] = Read()
			KeyFlag[Slot] = Read()
			SusFlag[Slot] = Read()
			Tll[Slot] = Read()
			Rks[Slot] = Read()
			EgRateH[Slot] = Read()
			EgRateL[Slot] = Read()
			EgShift[Slot] = Read()
			EgDiv[Slot] = 2 ^ EgShift[Slot]
			EgOut[Slot] = Read()
			UpdateRequests[Slot] = Read()
		end

		MixOut = Read()

		for Patch = 1, 2 do
			PatchTl[Patch] = Read()
			PatchFb[Patch] = Read()
			PatchEg[Patch] = Read()
			PatchMl[Patch] = Read()
			PatchAr[Patch] = Read()
			PatchDr[Patch] = Read()
			PatchSl[Patch] = Read()
			PatchRr[Patch] = Read()
			PatchKr[Patch] = Read()
			PatchKl[Patch] = Read()
			PatchAm[Patch] = Read()
			PatchPm[Patch] = Read()
			PatchWs[Patch] = Read()
		end

		-- The per-slot tables derived from the patches and registers (emu2413's OPLL_forceRefresh)
		for Channel = 0, ChannelCount - 1 do
			SetPatch(Channel, PatchNumber[Channel + 1])
		end
		for Slot = 1, SlotCount do
			RequestUpdate(Slot, UpdateAll)
		end
	end

	Reset()

	return {
		Calc = Calc,
		WriteReg = WriteReg,
		Reset = Reset,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewEmu2413
