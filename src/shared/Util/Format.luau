--!strict
-- Sayı biçimleme: 1500 -> "1.5K", 2300000 -> "2.3M"

local Format = {}

local SUFFIXES = { "K", "M", "B", "T", "Qa", "Qi" }

function Format.Number(n: number): string
	local sign = if n < 0 then "-" else ""
	local v = math.abs(n)
	if v < 1000 then
		return sign .. tostring(math.floor(v))
	end
	local i = 0
	while v >= 1000 and i < #SUFFIXES do
		v /= 1000
		i += 1
	end
	-- bir ondalığa aşağı yuvarla (999.95K -> "999.9K", "1000K" olmasın)
	v = math.floor(v * 10) / 10
	local text = if v == math.floor(v) then string.format("%d", v) else string.format("%.1f", v)
	return sign .. text .. SUFFIXES[i]
end

return Format
