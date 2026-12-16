# Movie format (version 1)

Binary, little-endian. One file drives both the MesenCE oracle and the Luau core.

## Header (36 bytes)

| Offset | Size | Field |
|---|---|---|
| 0 | 4 | Magic `NESM` |
| 4 | 1 | Version, `1` |
| 5 | 1 | Region: 0 auto, 1 NTSC, 2 PAL, 3 Dendy |
| 6 | 1 | Port 1 device |
| 7 | 1 | Port 2 device |
| 8 | 1 | Expansion port device |
| 9 | 3 | Reserved, zero |
| 12 | 4 | Row count |
| 16 | 20 | SHA1 of the ROM file |

## Devices

| Id | Device | Record bytes |
|---|---|---|
| 0 | None | 0 |
| 1 | Standard controller | 1: bit 0 A, 1 B, 2 Select, 3 Start, 4 Up, 5 Down, 6 Left, 7 Right |
| 2 | Zapper | 3: X (0-255), Y (0-239; 240-255 aims off-screen), flags (bit 0 trigger) |
| 3 | Arkanoid | 3: movement (signed 16-bit, applied to the paddle position at the next strobe, which clamps it to $54-$F4), flags (bit 0 button) |
| 4 | Four Score (port 1 only, port 2 must be None) | 4: one controller byte per player |

The expansion port takes a Zapper or an Arkanoid paddle (the Famicom versions, read at $4017).

## Rows

Each row is one input poll, in the same order MesenCE counts polls (row 0 is the power-on poll, then one per frame at the input scanline). A row is:

1. System byte: bit 0 reset, bit 1 power cycle.
2. Port 1 record, port 2 record, expansion record, sized by device.

Polls past the last row read no input.

A reset or power cycle happens after the frame whose last poll set it, and polls once more right away (the next row), as MesenCE's emulator does. A power cycle keeps the battery-backed memory and any ROM the game rewrote (flash saves), and the poll count.

An NSF that crashes the CPU resets the console at once, in the middle of the frame, and also polls the next row; that frame ends right there (unless it is the first one since the power on or last reset).
