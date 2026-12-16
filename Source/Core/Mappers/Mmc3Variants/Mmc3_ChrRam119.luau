--!optimize 2

--[[
	Mapper 119: MMC3 with CHR pages $40-$7F in 8 KB of CHR RAM (MesenCE's MMC3_ChrRam(0x40, 0x7F, 8)).
]]

const NewMmc3ChrRam = require("./Mmc3_ChrRam")

return NewMmc3ChrRam(0x40, 0x7F, 8)
