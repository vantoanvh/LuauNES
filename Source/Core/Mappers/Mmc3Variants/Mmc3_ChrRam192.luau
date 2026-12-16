--!optimize 2

--[[
	Mapper 192: MMC3 with CHR pages $08-$0B in 4 KB of CHR RAM (MesenCE's MMC3_ChrRam(0x08, 0x0B, 4)).
]]

const NewMmc3ChrRam = require("./Mmc3_ChrRam")

return NewMmc3ChrRam(0x08, 0x0B, 4)
