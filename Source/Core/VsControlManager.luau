--!optimize 2

--[[
	VS. System controls, a port of MesenCE's VsControlManager and VsInputButtons on top of the NES control
	manager: $4016/$4017 reads with the coin, service and DIP switch inputs (no open bus bits), the
	$4020-$5FFF expansion port with the copy protection of RBI Baseball, TKO Boxing and Super Xevious, Start
	and Select swapped (and the controllers swapped for VsSystemSwapped games), and the $4016 write bits:
	bit 2 selects the PRG/CHR bank (read by mapper 99), bit 1 is the DualSystem's main/sub line.

	DualSystem: both consoles' managers share a Link. Driving the main/sub line low raises the other CPU's
	IRQ; the main console's line also gives the shared work RAM to the main (high) or sub (low) console.
	Each cartridge keeps its own copy of that RAM; the copy moves to the console gaining access, so the
	console with access always sees the RAM's current contents. The sub console's controllers are the main
	console's ports 3 and 4, its coin slots 1 and 2 are the main's slots 3 and 4.

	Owned State
		CoinFrames: polls left that each coin slot (1-4) reads as inserted (MesenCE holds a coin 4 polls).
		ServiceHeld: the service buttons (main console's 1 and 2).
		Inputs: the coin and service button bits as of the last poll.
]]

const Cartridge = require("./Cartridge")
const NewControlManager = require("./ControlManager")

-- VsSystemType
const RbiBaseballProtection = 1
const TkoBoxingProtection = 2
const SuperXeviousProtection = 3
const IceClimberProtection = 4
const RaidOnBungelingBayProtection = 6

-- GameInputType
const VsSystemSwapped = 5

const ExternalIrq = 1

-- Controller report bits
const SelectButton = 0x04
const StartButton = 0x08

-- VsInputButtons bits
const InsertCoin1 = 0x04
const InsertCoin2 = 0x08
const ServiceButton = 0x10
const InsertCoin3 = 0x20
const InsertCoin4 = 0x40
const ServiceButton2 = 0x80
const CoinBits = { InsertCoin1, InsertCoin2, InsertCoin3, InsertCoin4 }
const InsertCoinPolls = 4

const ProtectionData = {
	[TkoBoxingProtection] = {
		0xFF, 0xBF, 0xB7, 0x97, 0x97, 0x17, 0x57, 0x4F, 0x6F, 0x6B, 0xEB, 0xA9, 0xB1, 0x90, 0x94, 0x14,
		0x56, 0x4E, 0x6F, 0x6B, 0xEB, 0xA9, 0xB1, 0x90, 0xD4, 0x5C, 0x3E, 0x26, 0x87, 0x83, 0x13, 0x00,
	},
	[RbiBaseballProtection] = {
		0x00, 0x00, 0x00, 0x00, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x6F, 0x00, 0x00, 0x00, 0x00, 0x94, 0x00,
		0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	},
	[SuperXeviousProtection] = {
		0x05, 0x01, 0x89, 0x37, 0x05, 0x00, 0xD1, 0x3E, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	},
}

-- One console of a DualSystem, as the other console's manager sees it
export type Endpoint = {
	Cart: Cartridge.Cart,
	SetIrqSource: (Source: number) -> (),
	ClearIrqSource: (Source: number) -> (),
	GetPolledButtons: (Port: number) -> number,
	GetInputs: () -> number,
}

export type Link = {
	-- Registered as each console is built (the sub console first)
	Main: Endpoint?,
	Sub: Endpoint?,
	-- Whose cartridge holds the shared RAM's current contents
	MainOwnsRam: boolean,
}

export type Environment = {
	Ports: { string },
	GetCycleCount: () -> number,
	GetOpenBus: () -> number,
	DetectLight: (X: number, Y: number) -> boolean,
	WriteEpsm: ((DataBus: number, OutPins: number) -> ())?,
	-- The mapper's VS type and the game's input type
	VsType: number,
	InputType: number,
	-- MesenCE's game config DIP switches: bits 0-7 for the main console, 8-15 for the sub console
	DipSwitches: number,
	IsSubConsole: boolean,
	-- DualSystem only
	Link: Link?,
}

export type VsControlManager = NewControlManager.ControlManager & {
	Reset: () -> (),
	ReadExpansion: (Address: number) -> number,
	WriteExpansion: (Address: number, Value: number) -> (),
	GetPrgChrSelectBit: () -> number,
	GetInputs: () -> number,
	-- Registers this console in the DualSystem link
	Connect: (Self: Endpoint) -> (),
	-- Coin slot 1-4 (3 and 4 feed the DualSystem's sub console)
	InsertCoin: (Slot: number) -> (),
	-- Service button 1 or 2 (2 is the DualSystem's sub console)
	SetServiceButton: (Index: number, Pressed: boolean) -> (),
	-- DualSystem main console: brings its copy of the shared RAM up to date (MesenCE's one shared memory is
	-- its save or work RAM), for reading it while the sub console owns the live copy
	FlushSharedRam: () -> (),
}

const function SwapStartSelect(Mask: number): number
	return bit32.bor(
		bit32.band(Mask, bit32.bnot(SelectButton + StartButton)),
		if bit32.btest(Mask, SelectButton) then StartButton else 0,
		if bit32.btest(Mask, StartButton) then SelectButton else 0
	)
end

const function NewVsControlManager(Env: Environment): VsControlManager
	const VsType = Env.VsType
	const IsSub = Env.IsSubConsole
	const Link = Env.Link
	const Dips = if IsSub then bit32.rshift(Env.DipSwitches, 8) % 0x100 else Env.DipSwitches % 0x100
	const Swapped = Env.InputType == VsSystemSwapped
	const ForceStart = VsType == RaidOnBungelingBayProtection or VsType == IceClimberProtection

	const CoinFrames = { 0, 0, 0, 0 }
	const ServiceHeld = { false, false }
	local Inputs = 0
	local PrgChrSelectBit = 0
	local MainSubBit = 0
	local ProtectionCounter = 0

	-- MesenCE's RemapControllerButtons (the base manager calls it when both ports have controllers)
	const function RemapButtons(Buttons: { [number]: number })
		if Swapped then
			-- Swap the controllers but not their Start/Select buttons
			const First, Second = Buttons[0], Buttons[1]
			const Kept = SelectButton + StartButton
			Buttons[0] = bit32.bor(bit32.band(Second, bit32.bnot(Kept)), bit32.band(First, Kept))
			Buttons[1] = bit32.bor(bit32.band(First, bit32.bnot(Kept)), bit32.band(Second, Kept))
		end
		for Port = 0, 1 do
			local Mask = SwapStartSelect(Buttons[Port])
			if ForceStart then
				-- Bit 3 of the input status must always be on
				Mask = bit32.bor(Mask, StartButton)
			end
			Buttons[Port] = Mask
		end
	end

	-- The sub console's controllers are the main console's ports 3 and 4
	const function ReadMainInput(Port: number): number
		const Main = (Link :: Link).Main
		return if Main and Port < 2 then Main.GetPolledButtons(Port + 2) else 0
	end

	const Base = NewControlManager({
		Ports = Env.Ports,
		GetCycleCount = Env.GetCycleCount,
		GetOpenBus = Env.GetOpenBus,
		DetectLight = Env.DetectLight,
		VsZapper = true,
		WriteEpsm = Env.WriteEpsm,
		OpenBusMask = 0,
		ReadInput = if IsSub then ReadMainInput else nil,
		RemapButtons = RemapButtons,
		ResetDevicesOnPoll = Link ~= nil,
	})
	const BasePoll = Base.Poll
	const BaseRead = Base.Read
	const BaseWrite = Base.Write

	-- VsInputButtons: cleared on each poll, then the coins being held and the service buttons
	const function Poll()
		BasePoll()
		Inputs = 0
		for Slot = 1, 4 do
			if CoinFrames[Slot] > 0 then
				CoinFrames[Slot] -= 1
				Inputs = bit32.bor(Inputs, CoinBits[Slot])
			end
		end
		if ServiceHeld[1] then
			Inputs = bit32.bor(Inputs, ServiceButton)
		end
		if ServiceHeld[2] then
			Inputs = bit32.bor(Inputs, ServiceButton2)
		end
	end

	-- The $4016 coin and service bits; the sub console reads the main console's slots 3 and 4
	const function ReadButtonBits(): number
		local Bits = Inputs
		if IsSub then
			const Main = (Link :: Link).Main
			const MainInputs = if Main then Main.GetInputs() else 0
			Bits = bit32.bor(
				bit32.band(Bits, bit32.bnot(InsertCoin1 + InsertCoin2 + ServiceButton)),
				if bit32.btest(MainInputs, InsertCoin3) then InsertCoin1 else 0,
				if bit32.btest(MainInputs, InsertCoin4) then InsertCoin2 else 0,
				if bit32.btest(MainInputs, ServiceButton2) then ServiceButton else 0
			)
		end
		return bit32.bor(
			if bit32.btest(Bits, InsertCoin1) then 0x20 else 0,
			if bit32.btest(Bits, InsertCoin2) then 0x40 else 0,
			if bit32.btest(Bits, ServiceButton) then 0x04 else 0
		)
	end

	const function Read(Address: number): number
		if Address == 0x4016 then
			local Value = bit32.band(bit32.bor(BaseRead(Address), ReadButtonBits()), 0x65)
			Value = bit32.bor(Value, if bit32.btest(Dips, 0x01) then 0x08 else 0, if bit32.btest(Dips, 0x02) then 0x10 else 0)
			return bit32.bor(Value, if IsSub then 0x80 else 0)
		end
		-- $4017: DIP switches 3-8 in bits 2-7
		return bit32.bor(bit32.band(BaseRead(Address), 0x01), bit32.band(Dips, 0xFC))
	end

	const function ReadExpansion(Address: number): number
		if Address == 0x5E00 then
			ProtectionCounter = 0
			return 0
		end
		if Address == 0x5E01 then
			if VsType == TkoBoxingProtection or VsType == RbiBaseballProtection then
				const Value = ProtectionData[VsType][ProtectionCounter % 0x20 + 1]
				ProtectionCounter += 1
				return Value
			end
			return 0
		end
		if VsType == SuperXeviousProtection then
			const Value = ProtectionData[VsType][ProtectionCounter % 0x20 + 1]
			ProtectionCounter += 1
			return Value
		end
		return 0
	end

	-- MesenCE's SwapMemoryAccess, with the RAM contents following the access
	const function UpdateMemoryAccess(Shared: Link, Main: Endpoint, Sub: Endpoint)
		const MainHasAccess = MainSubBit ~= 0
		if MainHasAccess ~= Shared.MainOwnsRam then
			const From = if MainHasAccess then Sub.Cart else Main.Cart
			const To = if MainHasAccess then Main.Cart else Sub.Cart
			buffer.copy(To.Memory, To.SharedRamBase, From.Memory, From.SharedRamBase, math.min(From.SharedRamSize, To.SharedRamSize))
			Shared.MainOwnsRam = MainHasAccess
		end
		Main.Cart.SetSharedRamAccess(MainHasAccess)
		Sub.Cart.SetSharedRamAccess(not MainHasAccess)
	end

	const function UpdateMainSubBit(Bit: number)
		MainSubBit = Bit
		if not Link then
			return
		end
		const Main = Link.Main
		const Sub = Link.Sub
		const Other = if IsSub then Main else Sub
		if not Other then
			return
		end
		if Main and Sub and not IsSub then
			UpdateMemoryAccess(Link, Main, Sub)
		end
		-- Low asserts /IRQ on the other CPU
		if Bit ~= 0 then
			Other.ClearIrqSource(ExternalIrq)
		else
			Other.SetIrqSource(ExternalIrq)
		end
	end

	const function Write(Address: number, Value: number)
		BaseWrite(Address, Value)
		if Address == 0x4016 then
			PrgChrSelectBit = bit32.extract(Value, 2)
			const Bit = bit32.band(Value, 0x02)
			if Bit ~= MainSubBit then
				UpdateMainSubBit(Bit)
			end
		end
	end

	-- $4020-$5FFF writes reach the controllers' OUT pins like $4016 writes
	const function WriteExpansion(Address: number, Value: number)
		BaseWrite(Address, Value)
	end

	const function Reset()
		ProtectionCounter = 0
		UpdateMainSubBit(if IsSub then 0x02 else 0x00)
	end

	const function GetPrgChrSelectBit(): number
		return PrgChrSelectBit
	end

	const function GetInputs(): number
		return Inputs
	end

	const function Connect(Self: Endpoint)
		const Shared = Link or error("not a VS DualSystem console")
		if IsSub then
			Shared.Sub = Self
		else
			Shared.Main = Self
		end
	end

	const function InsertCoin(Slot: number)
		if Slot >= 1 and Slot <= 4 then
			CoinFrames[Slot] = InsertCoinPolls
		end
	end

	const function SetServiceButton(Index: number, Pressed: boolean)
		if Index == 1 or Index == 2 then
			ServiceHeld[Index] = Pressed
		end
	end

	const function FlushSharedRam()
		const Shared = Link
		if Shared and not IsSub and not Shared.MainOwnsRam then
			const Main = Shared.Main
			const Sub = Shared.Sub
			if Main and Sub then
				const From = Sub.Cart
				const To = Main.Cart
				buffer.copy(To.Memory, To.SharedRamBase, From.Memory, From.SharedRamBase, math.min(From.SharedRamSize, To.SharedRamSize))
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Base.Serialize(Write)
		for Slot = 1, 4 do
			Write(CoinFrames[Slot])
		end
		Write(Inputs)
		Write(PrgChrSelectBit)
		Write(MainSubBit)
		Write(ProtectionCounter)
	end

	-- The shared RAM's access follows from the main/sub line (the main console's Deserialize restores it)
	const function Deserialize(Read: () -> number)
		Base.Deserialize(Read)
		for Slot = 1, 4 do
			CoinFrames[Slot] = Read()
		end
		Inputs = Read()
		PrgChrSelectBit = Read()
		MainSubBit = Read()
		ProtectionCounter = Read()
	end

	return {
		Poll = Poll,
		Read = Read,
		Write = Write,
		HasPendingWrites = Base.HasPendingWrites,
		ProcessWrites = Base.ProcessWrites,
		GetJoypadOpenBusMask = Base.GetJoypadOpenBusMask,
		SetButtons = Base.SetButtons,
		GetButtons = Base.GetButtons,
		SetZapper = Base.SetZapper,
		SetArkanoid = Base.SetArkanoid,
		PlayMovie = Base.PlayMovie,
		GetPollCounter = Base.GetPollCounter,
		SetPollCounter = Base.SetPollCounter,
		GetPolledButtons = Base.GetPolledButtons,
		GetSystemActions = Base.GetSystemActions,
		Serialize = Serialize,
		Deserialize = Deserialize,
		Reset = Reset,
		ReadExpansion = ReadExpansion,
		WriteExpansion = WriteExpansion,
		GetPrgChrSelectBit = GetPrgChrSelectBit,
		GetInputs = GetInputs,
		Connect = Connect,
		InsertCoin = InsertCoin,
		SetServiceButton = SetServiceButton,
		FlushSharedRam = FlushSharedRam,
	}
end

return NewVsControlManager
