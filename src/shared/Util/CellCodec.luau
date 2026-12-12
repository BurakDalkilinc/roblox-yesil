--!strict
-- CellCodec (G39): su hücrelerinin (2 stud, bölge başına 40x40 = 1.600) doluluk kodlaması. Sunucu ve istemci ortak kullanır.
-- TileCodec'in (G10, 4 stud karo) yerini aldı. Eski kayıt metnini (v3, karo başına 2 karakter) hücrelere çevirir.
-- Alfabe base64url (A-Z a-z 0-9 - _): JSON'da kaçış gerektirmez, attribute ve DataStore'da güvenlidir.
--
-- Hücre Index'i satır-sütun sırasıdır (1..G*G): satır dünya Z'si, sütun dünya X'i boyunca artar.
-- Yayın: bölge ChunkSize x ChunkSize'lık parçalara bölünür, her parça bir bölge attribute'udur
-- ("Cells1".."CellsK"), hücre başına 1 karakter (64 seviye).
-- Kayıt: hücre başına 1 bayt seviye (0..255), base64url (1.600 bayt -> 2.134 karakter).

local Config = script.Parent.Parent:WaitForChild("Config")
local GameConfig = require(Config:WaitForChild("GameConfig"))
local ZonesConfig = require(Config:WaitForChild("ZonesConfig"))

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local EPS = 1e-6

local CellCodec = {}

CellCodec.FULL_LEVEL = 63 -- yayın seviyesi: 0 = kuru, 1..62 = kısmi, 63 = dolu
CellCodec.PARTIAL_LEVELS = 62
local SAVE_MAX = 255 -- kayıt seviyesi: 0 kuru, 1..254 kısmi, 255 dolu
local V3_MAX = 4095 -- eski (v3) karo kaydının dolu seviyesi

local CHAR: { [number]: string } = {} -- [0..63] = karakter
local CODE: { [number]: number } = {} -- [0..63] = karakterin baytı
local VALUE: { [number]: number } = {} -- [bayt] = 0..63
for i = 0, 63 do
	local c = string.sub(ALPHABET, i + 1, i + 1)
	CHAR[i] = c
	CODE[i] = string.byte(c)
	VALUE[string.byte(c)] = i
end

local G = ZonesConfig.GetCellGridSize()
local C = GameConfig.ZoneCellChunkSize
local PER_SIDE = math.ceil(G / C)
local N = G * G

CellCodec.GridSize = G
CellCodec.CellCount = N
CellCodec.ChunkCount = PER_SIDE * PER_SIDE
CellCodec.SaveLength = math.ceil(N / 3) * 4 - (if N % 3 == 0 then 0 else 3 - N % 3) -- dolgusuz base64 uzunluğu

CellCodec.ChunkOf = table.create(N) :: { number } -- [index] = parça no
CellCodec.ChunkCells = {} :: { { number } } -- [parça] = parçadaki hücre Index'leri (kodlama sırası)
CellCodec.AttrNames = {} :: { string }
for k = 1, PER_SIDE * PER_SIDE do
	CellCodec.ChunkCells[k] = {}
	CellCodec.AttrNames[k] = "Cells" .. k
end
for index = 1, N do
	local row, col = (index - 1) // G, (index - 1) % G
	local k = (row // C) * PER_SIDE + col // C + 1
	CellCodec.ChunkOf[index] = k
	table.insert(CellCodec.ChunkCells[k], index)
end

function CellCodec.IsFull(r: number): boolean
	return r >= 1 - EPS
end

-- Oran -> yayın seviyesi. Çok az ıslak hücre de en az 1 olur, dolu olmayan hücre 63 olmaz.
function CellCodec.ToLevel(r: number): number
	if r <= 0 then
		return 0
	elseif r >= 1 - EPS then
		return CellCodec.FULL_LEVEL
	end
	return math.clamp(math.ceil(r * CellCodec.PARTIAL_LEVELS), 1, CellCodec.PARTIAL_LEVELS)
end

-- Seviye -> görsel oran (istemci).
function CellCodec.LevelRatio(level: number): number
	if level >= CellCodec.FULL_LEVEL then
		return 1
	end
	return level / CellCodec.PARTIAL_LEVELS
end

-- Bir parçanın yayın metni. Parça tamamen kuruysa nil (attribute silinir, ağa bir şey gitmez).
function CellCodec.EncodeChunk(fill: { number }, chunk: number): string?
	local list = CellCodec.ChunkCells[chunk]
	local out = table.create(#list)
	local any = false
	for i, index in list do
		local level = CellCodec.ToLevel(fill[index])
		if level > 0 then
			any = true
		end
		out[i] = CHAR[level]
	end
	return if any then table.concat(out) else nil
end

-- Yayın metnini çözer, levels[index] alanlarına yazar. Eksik/bozuk metin = kuru.
function CellCodec.DecodeChunk(text: any, chunk: number, levels: { number })
	local list = CellCodec.ChunkCells[chunk]
	local valid = type(text) == "string" and #text == #list
	for i, index in list do
		levels[index] = if valid then (VALUE[string.byte(text, i)] or 0) else 0
	end
end

local function saveByte(r: number): number
	if r <= 0 then
		return 0
	elseif r >= 1 - EPS then
		return SAVE_MAX
	end
	return math.clamp(math.floor(r * SAVE_MAX + 0.5), 1, SAVE_MAX - 1)
end

-- Kayıt metni: hücre başına 1 bayt, base64url (dolgusuz).
function CellCodec.EncodeSave(fill: { number }): string
	local out = buffer.create(CellCodec.SaveLength)
	local o = 0
	local i = 1
	while i <= N do
		local b1 = saveByte(fill[i])
		local b2 = if i + 1 <= N then saveByte(fill[i + 1]) else 0
		local b3 = if i + 2 <= N then saveByte(fill[i + 2]) else 0
		local v = b1 * 65536 + b2 * 256 + b3
		local left = N - i + 1 -- bu grupta kalan bayt
		buffer.writeu8(out, o, CODE[v // 262144])
		buffer.writeu8(out, o + 1, CODE[(v // 4096) % 64])
		o += 2
		if left >= 2 then
			buffer.writeu8(out, o, CODE[(v // 64) % 64])
			o += 1
		end
		if left >= 3 then
			buffer.writeu8(out, o, CODE[v % 64])
			o += 1
		end
		i += 3
	end
	return buffer.tostring(out)
end

-- Kayıt metnini oranlara çevirir. Uzunluk/karakter uyuşmazsa nil (veri yok sayılır).
function CellCodec.DecodeSave(text: any): { number }?
	if type(text) ~= "string" or #text ~= CellCodec.SaveLength then
		return nil
	end
	local fill = table.create(N, 0)
	local p = 1
	local i = 1
	while i <= N do
		local left = N - i + 1
		local chars = if left >= 3 then 4 else left + 1
		local v = 0
		for k = 0, 3 do
			local d = 0
			if k < chars then
				local x = VALUE[string.byte(text, p + k)]
				if not x then
					return nil
				end
				d = x
			end
			v = v * 64 + d
		end
		p += chars
		local bytes = { v // 65536, (v // 256) % 256, v % 256 }
		for k = 1, math.min(3, left) do
			local b = bytes[k]
			fill[i + k - 1] = if b >= SAVE_MAX then 1 else b / SAVE_MAX
		end
		i += 3
	end
	return fill
end

-- G39 göçü: eski (v3) karo kayıt metni (4 stud karo, karo başına 2 karakter, 4.096 seviye) -> hücre oranları.
-- Her karonun oranı içindeki (TILE / CELL)^2 hücreye aynen yazılır, yani su miktarı aynı kalır.
-- Uzunluk/karakter uyuşmazsa nil.
function CellCodec.TilesV3ToCells(text: any): { number }?
	local tileG = GameConfig.ZoneCellSize // GameConfig.ZoneTileSize
	local per = GameConfig.ZoneTileSize // GameConfig.ZoneWaterCellSize -- karo kenarında kaç hücre (2)
	if type(text) ~= "string" or #text ~= tileG * tileG * 2 then
		return nil
	end
	local fill = table.create(N, 0)
	for t = 1, tileG * tileG do
		local hi = VALUE[string.byte(text, t * 2 - 1)]
		local lo = VALUE[string.byte(text, t * 2)]
		if not hi or not lo then
			return nil
		end
		local v = hi * 64 + lo
		local r = if v >= V3_MAX then 1 else v / V3_MAX
		local trow, tcol = (t - 1) // tileG, (t - 1) % tileG
		for dr = 0, per - 1 do
			for dc = 0, per - 1 do
				fill[(trow * per + dr) * G + tcol * per + dc + 1] = r
			end
		end
	end
	return fill
end

return CellCodec
