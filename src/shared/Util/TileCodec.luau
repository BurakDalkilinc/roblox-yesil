--!strict
-- TileCodec (G10): karo doluluk oranlarının (0..1) metin kodlaması. Sunucu ve istemci ortak kullanır.
-- Alfabe base64url (A-Z a-z 0-9 - _): JSON'da kaçış gerektirmez, attribute ve DataStore'da güvenlidir.
--
-- Karo Index'i satır-sütun sırasıdır (1..G*G). Bölge, ChunkSize x ChunkSize'lık parçalara bölünür.
-- Yayın: her parça bir bölge attribute'udur ("Tiles1".."TilesK"), karo başına 1 karakter (64 seviye).
-- Kayıt: karo başına 2 karakter (4096 seviye).

local Config = script.Parent.Parent:WaitForChild("Config")
local GameConfig = require(Config:WaitForChild("GameConfig"))
local ZonesConfig = require(Config:WaitForChild("ZonesConfig"))

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local EPS = 1e-6

local TileCodec = {}

TileCodec.FULL_LEVEL = 63 -- yayın seviyesi: 0 = kuru, 1..62 = kısmi, 63 = dolu
TileCodec.PARTIAL_LEVELS = 62
local SAVE_MAX = 4095

local CHAR: { [number]: string } = {} -- [0..63] = karakter
local VALUE: { [number]: number } = {} -- [byte] = 0..63
for i = 0, 63 do
	local c = string.sub(ALPHABET, i + 1, i + 1)
	CHAR[i] = c
	VALUE[string.byte(c)] = i
end
local SAVE_PAIR: { [number]: string } = {} -- [0..4095] = 2 karakter
for v = 0, SAVE_MAX do
	SAVE_PAIR[v] = CHAR[v // 64] .. CHAR[v % 64]
end

local G = ZonesConfig.GetGridSize()
local C = GameConfig.ZoneTileChunkSize
local PER_SIDE = math.ceil(G / C)

TileCodec.GridSize = G
TileCodec.TileCount = G * G
TileCodec.ChunkCount = PER_SIDE * PER_SIDE

TileCodec.ChunkOf = table.create(G * G) :: { number } -- [index] = parça no
TileCodec.ChunkTiles = {} :: { { number } } -- [parça] = parçadaki karo Index'leri (kodlama sırası)
TileCodec.AttrNames = {} :: { string }
for k = 1, PER_SIDE * PER_SIDE do
	TileCodec.ChunkTiles[k] = {}
	TileCodec.AttrNames[k] = "Tiles" .. k
end
for index = 1, G * G do
	local row, col = (index - 1) // G, (index - 1) % G
	local k = (row // C) * PER_SIDE + col // C + 1
	TileCodec.ChunkOf[index] = k
	table.insert(TileCodec.ChunkTiles[k], index)
end

function TileCodec.IsFull(r: number): boolean
	return r >= 1 - EPS
end

-- Oran -> yayın seviyesi. Çok az ıslak karo da en az 1 olur, dolu olmayan karo 63 olmaz.
function TileCodec.ToLevel(r: number): number
	if r <= 0 then
		return 0
	elseif r >= 1 - EPS then
		return TileCodec.FULL_LEVEL
	end
	return math.clamp(math.ceil(r * TileCodec.PARTIAL_LEVELS), 1, TileCodec.PARTIAL_LEVELS)
end

-- Seviye -> görsel oran (istemci).
function TileCodec.LevelRatio(level: number): number
	if level >= TileCodec.FULL_LEVEL then
		return 1
	end
	return level / TileCodec.PARTIAL_LEVELS
end

-- Bir parçanın yayın metni. Parça tamamen kuruysa nil (attribute silinir, ağa bir şey gitmez).
function TileCodec.EncodeChunk(fill: { number }, chunk: number): string?
	local list = TileCodec.ChunkTiles[chunk]
	local out = table.create(#list)
	local any = false
	for i, index in list do
		local level = TileCodec.ToLevel(fill[index])
		if level > 0 then
			any = true
		end
		out[i] = CHAR[level]
	end
	return if any then table.concat(out) else nil
end

-- Yayın metnini çözer, levels[index] alanlarına yazar. Eksik/bozuk metin = kuru.
function TileCodec.DecodeChunk(text: any, chunk: number, levels: { number })
	local list = TileCodec.ChunkTiles[chunk]
	local valid = type(text) == "string" and #text == #list
	for i, index in list do
		levels[index] = if valid then (VALUE[string.byte(text, i)] or 0) else 0
	end
end

-- Kayıt metni: karo başına 2 karakter.
function TileCodec.EncodeSave(fill: { number }): string
	local n = TileCodec.TileCount
	local out = table.create(n)
	for i = 1, n do
		local r = fill[i]
		local v
		if r <= 0 then
			v = 0
		elseif r >= 1 - EPS then
			v = SAVE_MAX
		else
			v = math.clamp(math.floor(r * SAVE_MAX + 0.5), 1, SAVE_MAX - 1)
		end
		out[i] = SAVE_PAIR[v]
	end
	return table.concat(out)
end

-- Kayıt metnini oranlara çevirir. Uzunluk/karakter uyuşmazsa nil (veri yok sayılır).
function TileCodec.DecodeSave(text: any): { number }?
	local n = TileCodec.TileCount
	if type(text) ~= "string" or #text ~= n * 2 then
		return nil
	end
	local fill = table.create(n)
	for i = 1, n do
		local hi = VALUE[string.byte(text, i * 2 - 1)]
		local lo = VALUE[string.byte(text, i * 2)]
		if not hi or not lo then
			return nil
		end
		local v = hi * 64 + lo
		fill[i] = if v >= SAVE_MAX then 1 else v / SAVE_MAX
	end
	return fill
end

return TileCodec
