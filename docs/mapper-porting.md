# Porting MesenCE mappers

How a MesenCE mapper class (`Reference/Core/NES/Mappers/**`) becomes a Luau mapper module. Results must be
identical to MesenCE: port the behavior exactly, including quirks and bugs. The structure may differ.

## Module shape

One module per MesenCE class, in the folder matching MesenCE's (`Source/Core/Mappers/<Folder>/<Name>.luau`,
PascalCase, e.g. `Mappers/Konami/Vrc2And4.luau`). A module returns:

```luau
return {
	Configure = Configure, -- (Info: RomLoader.RomInfo) -> Cartridge.Config
	Create = Create,       -- (Cart: Cartridge.Cart) -> Cartridge.Hooks
}
```

- `Configure` returns MesenCE's per-mapper sizes and flags (the `Get...Size`, `Get...PageSize`, `Force...`,
  `RegisterStart/EndAddress`, `AllowRegisterRead`, `HasBusConflicts`, `GetDipSwitchCount`,
  `GetNametableCount`, ... overrides). It may depend on `Info` (submapper, sizes) as MesenCE's overrides do.
- `Create` is the constructor plus `InitMapper()`: state lives in locals (upvalues) of `Create`; it runs
  the `InitMapper` code at the end and returns the hooks.
- A class used with constructor arguments (`new VRC6(VRCVariant::VRC6a)`) becomes a shared constructor
  called by one small module per variant (the factory returns modules); a base class shared by several mappers becomes a
  core module with overridable functions (see `Mappers/Nintendo/Mmc3.luau`: `NewCore(Cart)` returns a table
  of functions variants replace before `CreateHooks()`).
- Each module gets a factory entry (see "Registration").

Study `Mappers/Nintendo/Mmc1.luau`, `Mmc3.luau` (core + variants) and `Mmc5.luau` first.

## BaseMapper to Cart

| MesenCE (`BaseMapper`) | Luau |
|---|---|
| `SelectPrgPage/2x/4x(slot, page, type)` | `Cart.SelectPrgPage/2x/4x(Slot, Page, Type?)` |
| `SelectChrPage/2x/4x/8x(slot, page, type)` | `Cart.SelectChrPage/2x/4x/8x(Slot, Page, Type?)` |
| `SetCpuMemoryMapping(start, end, page, type, access)` | `Cart.SetCpuMemoryMapping(Start, End, Page, Type, Access?)` |
| `SetCpuMemoryMapping(start, end, type, offset, access)` | `Cart.SetCpuMemoryMappingOffset(Start, End, Type, Offset, Access)` |
| `SetPpuMemoryMapping(start, end, page, type, access)` | `Cart.SetPpuMemoryMapping(Start, End, Page, Type?, Access?)` |
| `SetPpuMemoryMapping(start, end, type, offset, access)` | `Cart.SetPpuMemoryMappingOffset(Start, End, Type, Offset, Access)` |
| `SetPpuMemoryMapping(start, end, ptr, offset, size, access)` | `Cart.SetPpuMemoryMappingSource(Start, End, Base, Offset, Size, Access)` with `Base` in `Cart.Memory` (own buffers: `Config.ScratchSize` bytes at `Cart.ScratchBase`) |
| `RemoveCpu/PpuMemoryMapping` | `Cart.RemoveCpu/PpuMemoryMapping` |
| `SetMirroringType`, `GetMirroringType`, `SetNametable(s)` | same names on `Cart` |
| `GetNametable(i)` (pointer) | `Cart.GetNametableBase(I)` (position in `Cart.Memory`) |
| `AddRegisterRange/RemoveRegisterRange(start, end, op)` | same; op `Cartridge.RegisterRead/RegisterWrite/RegisterAny` |
| `InternalRead`, `InternalReadRam` | `Cart.InternalRead(Address)`; raw page read: `Cart.PrgPage[Address // 256]` base into `Cart.Memory` (-1 unmapped, MesenCE returns 0) |
| `BaseMapper::WriteRam` / `WritePrgRam` | `Cart.InternalWriteRam(Address, Value)` / `Cart.WritePrgRam` |
| `InternalReadVram` / `InternalWriteVram` | `Cart.InternalReadVram(Address)` / `Cart.InternalWriteVram(Address, Value)` |
| `GetPrgPageCount`, `GetChrRomPageCount`, `GetPowerOnByte`, `GetDipSwitches`, `HasChrRam`, `HasChrRom` | same names on `Cart` |
| `_prgSize`, `_chrRomSize`, `_chrRamSize`, `_saveRamSize`, `_workRamSize`, `_mapperRamSize` | `Cart.PrgSize`, `Cart.ChrRomSize`, ... |
| `_prgRom[i]`, `_chrRom[i]`, `_chrRam[i]`, `_saveRam[i]`, `_workRam[i]`, `_mapperRam[i]` | `buffer.readu8(Cart.Memory, Cart.PrgRomBase + i)` (`ChrRomBase`, `ChrRamBase`, `SaveRamBase`, `WorkRamBase`, `MapperRamBase`) |
| `_romInfo.*`, `IsNes20()`, `HasBattery()` | `Cart.Info.*` (`MapperId`, `SubMapperId`, `IsNes20`, `HasBattery`, `IsInDatabase`, `Board`, `Chip`, `HeaderSaveRamSize`, `DatabaseSaveRamSize`, ...) |
| `_console->GetCpu()->Set/ClearIrqSource(IRQSource::External)` | `Cart.SetIrqSource(1)` / `Cart.ClearIrqSource(1)`, `Cart.HasIrqSource(1)` |
| `_console->GetCpu()->GetCycleCount()` | `Cart.GetCycleCount()`; inside PPU-side hooks use `Cart.GetPpuCycleCount()` |
| `_console->GetPpu()->GetFrameCycle()` | `Cart.GetPpuFrameCycle()` |
| `_console->GetMemoryManager()->GetOpenBus()` | `Cart.GetOpenBus()` |
| `_console->GetMasterClockRate()` (CPU clock rate) | `Cart.CpuClockRate` |
| MesenCE config (`GetNesConfig()`, game config) | MesenCE's defaults, as constants |

Memory types: `Cartridge.PrgRom/SaveRam/WorkRam/PrgMapperRam`, `Cartridge.ChrDefault/ChrRom/ChrRam/NametableRam/ChrMapperRam`;
access: `Cartridge.NoAccess/Read/Write/ReadWrite`; mirroring: `Cartridge.Horizontal/Vertical/ScreenAOnly/ScreenBOnly/FourScreens`.
If something a mapper needs is missing, stop and report it; do not edit shared modules.

## Hooks (overrides)

| MesenCE override | Hook | Notes |
|---|---|---|
| `WriteRegister` / `ReadRegister` | `WriteRegister(Address, Value)` / `ReadRegister(Address): number` | the PPU is caught up before register accesses |
| `WriteRam` / `ReadRam` overrides | `WriteRam(Address, Value)` / `ReadRam(Address): number` | full $4020-$FFFF override; call `Cart.InternalWriteRam`/`Cart.InternalRead` for the base behavior. With a `ReadRam`/`ReadRegister` hook, add `IsReadPlain(Address): boolean` when reads of some addresses >= $6000 have no side effect (idle-loop skipping) |
| `ProcessCpuClock` (`EnableCpuClockHook`) | `CpuClock()` | runs at the start of each CPU cycle, after the cycle counter increments, as MesenCE |
| `NotifyVramAddressChange` (`EnableVramAddressHook`) | `VramAddressChange(Address)` | set `Config.VramHookA12Only = true` when only A12 (bit 12) changes matter |
| `MapperReadVram` (`EnableCustomVramRead`) | `ReadVram(Address, OperationType): number` | every PPU read; `OperationType` 0 = rendering, 1 = `$2007` |
| `MapperWriteVram` | `WriteVram(Address, Value)` | |
| `Reset(softReset)`, `OnAfterResetPowerOn` | `Reset(SoftReset)`, `AfterResetPowerOn()` | |
| `EndFrame` | `EndFrame()` | |
| `Serialize` | `Serialize(Write)` / `Deserialize(Read)` | see below |
| `LoadBattery` / `SaveBattery` | `BatteryRegions` | only when the mapper overrides them; see below |
| (none) | `CatchUpAudio(CpuCycle)`, `ShiftCycles(Delta)` | audio clocked lazily instead of per cycle; `ShiftCycles` moves every CPU cycle number the mapper holds when a soft reset restarts the cycle count |

PPU-side hooks (`VramAddressChange`, `ReadVram`) make the PPU run in step with the CPU (correct, slow) unless the
mapper provides `GetDotsUntilIrq(): number`: a lower bound on PPU dots until its PPU-driven IRQ could fire
(`math.huge` when none can, e.g. CHR latches without IRQs). Provide it only when the bound is certain; MMC3 uses
`Cart.GetDotsUntilA12Rises(N)` for MMC3-style filtered A12 rises. Leave it out otherwise.

Expansion audio is out of scope for M5 (VRC6, VRC7, Namco 163, Sunsoft 5B/FME-7, Rainbow audio, FDS, ...).

## Serialization (save states)

Save every mutable variable the mapper holds in Luau, including those MesenCE's `Serialize` leaves out: a run
continued from a state must equal the uninterrupted run. The cartridge already saves the ROM pages the game
changed, its RAM, the register ranges, the CPU and PPU slots and the mirroring, so a mapper whose only effect is
banking needs no hooks.

```luau
const function Serialize(Write: (Value: number) -> ())
	Write(PrgReg)
	Write(if IrqEnabled then 1 else 0) -- booleans as 0/1
	for I = 0, 7 do Write(ChrRegs[I]) end
end

const function Deserialize(Read: () -> number)
	PrgReg = Read()
	IrqEnabled = Read() ~= 0
	for I = 0, 7 do ChrRegs[I] = Read() end
end
```

`Deserialize` runs on a freshly built cartridge whose slots are already restored: do not bank again (the slots may
differ from what the registers say, e.g. before the first write), only rebuild Luau-side values derived from the
registers. CPU cycle numbers are saved as they are (the cycle count is restored exactly). A variant of a shared
core chains the core's functions. Check with `lute run Tools/Fuzz/Run.luau <ids> --save-state <frame>`, which
continues the run on a new console loaded from that frame's state.

## Battery

By default the battery is the save RAM (with a battery), then the CHR RAM (with a CHR battery). A mapper that
overrides MesenCE's `LoadBattery`/`SaveBattery` returns `BatteryRegions`, the memory to keep in order;
`Cart.DefaultBatteryRegions` holds the default ones to extend. A region with `Original` is a flash-programmed ROM,
kept whole in place of MesenCE's .ips patch.

## Exactness rules

- Reproduce C++ integer widths: `uint8_t`/`uint16_t` arithmetic wraps (`% 0x100`, `% 0x10000`); `int8_t`/`int16_t`
  are signed; implicit promotions follow C++ (an `uint8_t` expression is computed in `int` and truncated on store).
  Shifts of negative or wide values: mind `bit32` semantics (unsigned 32-bit).
- Keep MesenCE's order of side effects (IRQ set before/after bank updates, etc.).
- Do not "fix" MesenCE bugs. Comment surprising behavior briefly.

## Luau and performance

- Hot code (CPU clock hooks, PPU hooks, register writes): locals/upvalues, no table
  allocation, arithmetic (`%`, `//`, `*`, `+` on disjoint bits) instead of `bit32` calls where exact for the
  value range; keep `bit32.btest`.
- No tests. Verification runs ROMs against MesenCE (`lute run Tools/Verify.luau <filter>`) where cases exist.

## Registration

Each MesenCE folder has `Mappers/<Folder>/Factory.luau` (the `Unlicensed` folder: `FactoryA` and `FactoryB`): a
resolver returning the module for the ids whose MesenCE class lives in that folder, following
`MapperFactory::GetMapperFromID` exactly (submapper and ROM-layout choices, constructor arguments as variant
modules). `Mappers/init.luau` chains the folder resolvers. A factory case choosing between classes of different
folders goes in the folder of its default class and requires the other with the `Core` alias. UNIF board ids are
`UnifBoards.Boards.*` (`Source/Core/UnifBoards.luau`).

Requires across folders use the `Core` alias: `require("@Core/Mappers/Nintendo/Mmc3")`, `require("@Core/Cartridge")`.
