--!optimize 2

--[[
	Mapper 191: MMC3 with CHR pages $80-$FF in 2 KB of CHR RAM (MesenCE's MMC3_ChrRam(0x80, 0xFF, 2)).
]]

const NewMmc3ChrRam = require("./Mmc3_ChrRam")

return NewMmc3ChrRam(0x80, 0xFF, 2)
