--!strict
-- Otomasyon yapıları (PLAN.md 4.4, 9.2, 9.4; G17, G19). Tür tanımları, seviyeler, fiyatlar, etkiler ve
-- serbest yerleştirme kuralları. Sunucu (StructureService) ve istemci (ShopController, PlacementController,
-- StructureController) aynı fonksiyonları kullanır.
--
-- Fiyat ve etki sayıları G24 simülasyonuyla kesinleşti (PLAN 9.7): bütün oyun ~20K Leaves kazandırır, yapılar
-- dış halkalar için yardımdır. Pompa/fıskiye dairesi bir bölgenin büyük kısmını kaplar, hız saniyede birkaç su.
--
-- G19: yapılar mağazadan alınır ve çölde istenen yere konur (yuvalar kalktı). Yerleşim kuralı
-- ValidatePlacement'tadır: ayak izi (Footprint) bir bölgenin içinde, başka yapının ayak iziyle çakışmıyor,
-- oyuncuya PlaceDistance içinde, tür başına MaxCount aşılmıyor.
-- Pompa ve fıskiye konduğu yerin çevresindeki Radius dairesini sular (ZoneService:AddAreaWater).
-- Deve binektir (G21), yerleştirilmez; bu yüzden listede yok.

export type StatSpec = {
	Key: string, -- Stats(level) tablosundaki alan
	Label: string, -- oyuncuya görünen kısa ad (İngilizce)
	Format: string, -- "Number" | "Percent"
}

export type Kind = {
	Id: string,
	DisplayName: string,
	Order: number,
	MaxLevel: number,
	BaseCost: number, -- 1. seviye (kurma) fiyatı
	Footprint: number, -- yerleşim yarıçapı (stud): çakışma ve bölge sınırı kontrolü
	MaxCount: number, -- çöl başına en çok kaç tane (performans)
	StatSpecs: { StatSpec },
	Levels: { { [string]: number } }, -- Levels[L] = L. seviyenin etkileri
}

export type Placed = { Kind: string, X: number, Z: number }

local GameConfig = require(script.Parent:WaitForChild("GameConfig"))
local ZonesConfig = require(script.Parent:WaitForChild("ZonesConfig"))

local StructuresConfig = {}

StructuresConfig.TickInterval = 1 -- sn; otomasyon döngüsünün aralığı
StructuresConfig.CostGrowth = 1.6 -- seviye başına fiyat çarpanı (G24)
-- G24: kaldırınca harcananın tamamı geri verilir (yapı ve boru). Dış halkalarda yapıyı bitmiş bölgeden sonrakine
-- taşımak oyunun parçasıdır, taşıma sadece yeni boru ve zaman ister.
StructuresConfig.RefundRatio = 1

-- Etkileşim (teknik): istemcideki ProximityPrompt mesafesi; sunucu bu + InteractSlack ile kontrol eder.
StructuresConfig.PromptDistance = 10
StructuresConfig.InteractSlack = 4

-- Yerleştirme (G19)
StructuresConfig.PlaceDistance = 60 -- yapı oyuncuya en çok bu kadar uzağa konur (stud)
StructuresConfig.RotateStep = 45 -- döndürme adımı (derece)
StructuresConfig.PlantClearance = 6 -- yapı konunca ayak izinin bu kadar dışına kadarki bitkiler kalkar (stud)
StructuresConfig.GroundY = 0 -- yapının oturduğu zemin (kum, Y = 0)

-- Görünüm
StructuresConfig.Visual = {
	LevelScaleStep = 0.08, -- seviye başına boyut artışı
	LevelColors = { -- seviye göstergesi (bayrak / şerit) rengi
		Color3.fromRGB(200, 200, 200),
		Color3.fromRGB(110, 200, 90),
		Color3.fromRGB(80, 160, 240),
		Color3.fromRGB(180, 100, 240),
		Color3.fromRGB(255, 190, 40),
	},
	AreaColor = Color3.fromRGB(70, 190, 225), -- sulama dairesi önizlemesi
	ValidColor = Color3.fromRGB(90, 220, 110), -- hayalet: geçerli yer
	InvalidColor = Color3.fromRGB(235, 60, 50), -- hayalet: geçersiz yer
}

-- Boru (G20): oyuncu vahadan yapılara parça parça döşer. Bir yapı ancak vahaya bağlı bir boru ağıyla
-- çalışır. Sayılar G24.
StructuresConfig.Pipe = {
	DisplayName = "Pipe",
	MinSegmentLength = 4, -- stud
	MaxSegmentLength = 32, -- stud
	PricePerStud = 2, -- parça fiyatı = ceil(uzunluk × bu) (G24)
	SnapDistance = 1.5, -- iki uç bu kadar yakınsa aynı düğümdür (stud)
	-- Boru ucu yapının ayak izine bu kadar yakınsa yapı ağa bağlıdır (stud). G24: 2 -> 6, yapının yanına bitirilen
	-- boru bağlanır (G22: 6 stud uzakta biten boru bağlanmıyordu). Bağlanma halkası istemcide bu yarıçapla çizilir.
	ConnectDistance = 6,
	SourceRadius = 3, -- vaha suyunun kenarından bu kadar dışarıdaki uç da kaynak sayılır (stud)
	MaxPipes = 150, -- çöl başına en çok parça (performans)
	-- Vaha suyu: Map/Oasis/WaterArea silindiri (merkez 0,0; çap 36). Haritayla aynı tutulmalı;
	-- sunucu açılışta karşılaştırır. İstemci akış (streaming) yüzünden haritayı okumaz.
	OasisX = 0,
	OasisZ = 0,
	OasisWaterRadius = 18,
	-- Görünüm
	Diameter = 0.8,
	Height = 0.55, -- borunun eksen yüksekliği (zemin yüzeyinin biraz üstü)
	ConnectedColor = Color3.fromRGB(60, 170, 230),
	DisconnectedColor = Color3.fromRGB(140, 140, 140),
	JointColor = Color3.fromRGB(95, 110, 125),
}

-- Pompa küçük ve ucuz (küçük daire, düşük hız), fıskiye büyük ve pahalı (büyük daire, yüksek hız).
-- G24: fıskiye bölge ortasında bölgenin ~%87'sini (118 su) kaplar, pompa ~%40'ını. Hızlar saniyede birkaç su.
StructuresConfig.List = {
	{
		Id = "Pump",
		DisplayName = "Pump",
		Order = 1,
		MaxLevel = 5,
		BaseCost = 150,
		Footprint = 3.5,
		MaxCount = 12,
		StatSpecs = {
			{ Key = "Radius", Label = "Radius", Format = "Number" },
			{ Key = "WaterPerSecond", Label = "Water per second", Format = "Number" },
		},
		Levels = {
			{ Radius = 28, WaterPerSecond = 0.3 },
			{ Radius = 31, WaterPerSecond = 0.45 },
			{ Radius = 34, WaterPerSecond = 0.6 },
			{ Radius = 37, WaterPerSecond = 0.8 },
			{ Radius = 40, WaterPerSecond = 1 },
		},
	},
	{
		Id = "Sprinkler",
		DisplayName = "Sprinkler",
		Order = 2,
		MaxLevel = 5,
		BaseCost = 400,
		Footprint = 3,
		MaxCount = 8,
		StatSpecs = {
			{ Key = "Radius", Label = "Radius", Format = "Number" },
			{ Key = "WaterPerSecond", Label = "Water per second", Format = "Number" },
		},
		Levels = {
			{ Radius = 40, WaterPerSecond = 0.7 },
			{ Radius = 42, WaterPerSecond = 1 },
			{ Radius = 44, WaterPerSecond = 1.3 },
			{ Radius = 46, WaterPerSecond = 1.6 },
			{ Radius = 48, WaterPerSecond = 2 },
		},
	},
	{
		-- G21: boruya bağlı dolum havuzu. Oyuncu kabını burada doldurur, hız × (1 + FillBonus). Vahada bonus yok.
		Id = "Canal",
		DisplayName = "Canal",
		Order = 3,
		MaxLevel = 5,
		BaseCost = 500,
		Footprint = 5,
		MaxCount = 4,
		StatSpecs = { { Key = "FillBonus", Label = "Fill speed", Format = "Percent" } },
		Levels = {
			{ FillBonus = 0.1 },
			{ FillBonus = 0.25 },
			{ FillBonus = 0.5 },
			{ FillBonus = 0.75 },
			{ FillBonus = 1 },
		},
	},
	{
		-- G44: su kulesi. Boruyla vahaya bağlıyken FillRate ile dolar, en çok Capacity su tutar (kayıtta Water).
		-- Oyuncu yakınındayken kabını buradan doldurur (vahayla aynı hız), kuledeki su azalır. Hortum takılmaz.
		Id = "WaterTower",
		DisplayName = "Water Tower",
		Order = 4,
		MaxLevel = 5,
		BaseCost = 600,
		Footprint = 4,
		MaxCount = 4,
		StatSpecs = {
			{ Key = "Capacity", Label = "Capacity", Format = "Number" },
			{ Key = "FillRate", Label = "Refill per second", Format = "Number" },
		},
		Levels = {
			{ Capacity = 40, FillRate = 0.3 },
			{ Capacity = 60, FillRate = 0.4 },
			{ Capacity = 80, FillRate = 0.5 },
			{ Capacity = 110, FillRate = 0.65 },
			{ Capacity = 150, FillRate = 0.8 },
		},
	},
	{
		-- Kompakt boru musluğu: ucuz ve küçük ayak iziyle boruya bağlanır; bağlanınca oyuncu kabını buradan doldurur (hortum da takılır).
		Id = "Faucet",
		DisplayName = "Faucet",
		Order = 5,
		MaxLevel = 5,
		BaseCost = 120,
		Footprint = 2.4,
		MaxCount = 8,
		StatSpecs = { { Key = "FillBonus", Label = "Fill speed", Format = "Percent" } },
		Levels = {
			{ FillBonus = 0.05 },
			{ FillBonus = 0.15 },
			{ FillBonus = 0.30 },
			{ FillBonus = 0.50 },
			{ FillBonus = 0.75 },
		},
	},
} :: { Kind }

-- G44: su kulesinden dolum. Oyuncu kule merkezine yatayda bu kadar yakınsa kabı kuleden dolar (stud).
StructuresConfig.TowerFillDistance = 7
-- Kule suyu kayda en çok bu aralıkla işlenir (sn); suyun kendisi her tick güncellenir.
StructuresConfig.TowerSaveInterval = 5

StructuresConfig.ById = {} :: { [string]: Kind }
for _, k in StructuresConfig.List do
	assert(#k.Levels == k.MaxLevel, "StructuresConfig: Levels sayısı MaxLevel ile aynı olmalı: " .. k.Id)
	StructuresConfig.ById[k.Id] = k
end

local function isFinite(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end
StructuresConfig.IsFinite = isFinite

-- Seviyeyi 0..MaxLevel arası tam sayıya kısar; bozuk değer 0 olur.
function StructuresConfig.ClampLevel(kindId: string, level: any): number
	local def = StructuresConfig.ById[kindId]
	if not def or not isFinite(level) then
		return 0
	end
	return math.clamp(math.floor(level), 0, def.MaxLevel)
end

-- level seviyesine çıkma fiyatı (1 = kurma). Geçersiz seviyede nil.
function StructuresConfig.Cost(kindId: string, level: number): number?
	local def = StructuresConfig.ById[kindId]
	if not def or level < 1 or level > def.MaxLevel then
		return nil
	end
	return math.floor(def.BaseCost * StructuresConfig.CostGrowth ^ (level - 1) + 1e-9)
end

-- level seviyesinin etki tablosu (0 = kurulu değil: nil).
function StructuresConfig.Stats(kindId: string, level: number): { [string]: number }?
	local def = StructuresConfig.ById[kindId]
	if not def or level < 1 or level > def.MaxLevel then
		return nil
	end
	return def.Levels[level]
end

-- Açıyı [0, 360) aralığına getirir.
function StructuresConfig.NormalizeYaw(yaw: number): number
	return yaw % 360
end

-- Yapının dünya CFrame'i: zeminde, Y ekseni etrafında yaw derece. Model bunun üstüne kurulur.
function StructuresConfig.BaseCFrame(x: number, z: number, yaw: number): CFrame
	return CFrame.new(x, StructuresConfig.GroundY, z) * CFrame.Angles(0, math.rad(yaw), 0)
end

-- (x, z) bir bölge hücresinin içinde mi (kenar dahil)? Vaha hücresi ve harita dışı nil.
-- Bölge hücreleri ZonesConfig'ten hesaplanır (haritadaki Bounds kutularıyla aynı, 80x80).
function StructuresConfig.ZoneAt(x: number, z: number): ZonesConfig.Zone?
	local size = GameConfig.ZoneCellSize
	local half = size / 2
	for _, def in ZonesConfig.List do
		local cx, cz = def.Cell.X * size, def.Cell.Y * size
		if math.abs(x - cx) <= half and math.abs(z - cz) <= half then
			return def
		end
	end
	return nil
end

-- Yerleşim kuralı (sunucu ve istemci aynısını kullanır). Hata anahtarı veya nil (geçerli) döndürür.
--   "Invalid": tür ya da sayı geçersiz
--   "Outside": ayak izi bölgelerin dışına taşıyor (vaha, harita dışı)
--   "TooFar":  oyuncuya PlaceDistance'tan uzak (playerPos verilirse)
--   "Overlap": başka bir yapının ayak iziyle çakışıyor
--   "Limit":   bu türden MaxCount kadar var
-- existing: çöldeki yapılar ({ Kind, X, Z } listesi). Tamamlanmış bölgeler de geçerlidir.
function StructuresConfig.ValidatePlacement(kindId: any, x: any, z: any, playerPos: Vector3?, existing: { Placed }): string?
	local def = type(kindId) == "string" and StructuresConfig.ById[kindId]
	if not def or not isFinite(x) or not isFinite(z) then
		return "Invalid"
	end
	local fp = def.Footprint
	-- Ayak izinin merkezi ve dört ucu bir bölgede olmalı (bölgeler bitişik, aralarında boşluk yok)
	for _, offset in { { 0, 0 }, { fp, 0 }, { -fp, 0 }, { 0, fp }, { 0, -fp } } do
		if not StructuresConfig.ZoneAt(x + offset[1], z + offset[2]) then
			return "Outside"
		end
	end
	if playerPos then
		local dx, dz = playerPos.X - x, playerPos.Z - z
		if dx * dx + dz * dz > StructuresConfig.PlaceDistance ^ 2 then
			return "TooFar"
		end
	end
	local count = 0
	for _, other in existing do
		local otherDef = StructuresConfig.ById[other.Kind]
		if otherDef then
			local dx, dz = other.X - x, other.Z - z
			local min = fp + otherDef.Footprint
			if dx * dx + dz * dz < min * min then
				return "Overlap"
			end
			if other.Kind == def.Id then
				count += 1
			end
		end
	end
	if count >= def.MaxCount then
		return "Limit"
	end
	return nil
end

-- Boru kuralları (G20) ----------------------------------------------------------------
export type PipeEnd = { X: number, Z: number }

local function dist2(ax: number, az: number, bx: number, bz: number): number
	return (ax - bx) ^ 2 + (az - bz) ^ 2
end

-- (x, z) vaha kaynağında mı (su alanının içi veya kenarından SourceRadius kadar dışarısı)?
function StructuresConfig.IsPipeSource(x: number, z: number): boolean
	local P = StructuresConfig.Pipe
	return dist2(x, z, P.OasisX, P.OasisZ) <= (P.OasisWaterRadius + P.SourceRadius) ^ 2
end

-- En yakın boru ucu SnapDistance içindeyse onun koordinatı.
function StructuresConfig.SnapPipeEnd(x: number, z: number, ends: { PipeEnd }): (number?, number?)
	local best, bestD = nil, StructuresConfig.Pipe.SnapDistance ^ 2
	for _, e in ends do
		local d = dist2(x, z, e.X, e.Z)
		if d <= bestD then
			best, bestD = e, d
		end
	end
	if best then
		return best.X, best.Z
	end
	return nil, nil
end

-- Uç haritada mı: bir bölge hücresinde veya vaha hücresinde.
local function onMap(x: number, z: number): boolean
	local half = GameConfig.ZoneCellSize / 2
	if math.abs(x) <= half and math.abs(z) <= half then
		return true
	end
	return StructuresConfig.ZoneAt(x, z) ~= nil
end

-- Hat vahanın suyundan geçiyor mu? Kaynaktaki uçların SourceRadius kadarlık kısmı hariç.
local function crossesWater(ax: number, az: number, bx: number, bz: number, len: number): boolean
	local P = StructuresConfig.Pipe
	local r = P.OasisWaterRadius
	local t0 = if StructuresConfig.IsPipeSource(ax, az) then P.SourceRadius / len else 0
	local t1 = if StructuresConfig.IsPipeSource(bx, bz) then 1 - P.SourceRadius / len else 1
	if t0 > t1 then
		return false
	end
	local dx, dz = bx - ax, bz - az
	local t = ((P.OasisX - ax) * dx + (P.OasisZ - az) * dz) / (len * len)
	t = math.clamp(t, t0, t1)
	local px, pz = ax + dx * t, az + dz * t
	return dist2(px, pz, P.OasisX, P.OasisZ) < (r - 1e-3) ^ 2
end

function StructuresConfig.PipeCost(length: number): number
	return math.ceil(length * StructuresConfig.Pipe.PricePerStud - 1e-9)
end

-- Boru parçası kuralı (sunucu ve istemci aynısını kullanır). A uca, B serbest uca yapıştırılır.
-- Dönüş: hata anahtarı (veya nil) ve yapıştırılmış A/B, uzunluk.
--   "Invalid": sayı geçersiz          "NoStart": A vahada veya bir boru ucunda değil
--   "Outside": uç harita dışında       "TooShort" / "TooLong": uzunluk sınır dışı
--   "TooFar":  oyuncu iki uca da PlaceDistance'tan uzak (playerPos verilirse)
--   "Water":   hat vahanın suyunun içinden geçiyor   "Limit": MaxPipes dolu
-- ends: mevcut boru uçları. count: mevcut parça sayısı.
function StructuresConfig.ResolvePipe(ax: any, az: any, bx: any, bz: any, playerPos: Vector3?, ends: { PipeEnd }, count: number): (string?, number, number, number, number, number)
	if not isFinite(ax) or not isFinite(az) or not isFinite(bx) or not isFinite(bz) then
		return "Invalid", 0, 0, 0, 0, 0
	end
	local P = StructuresConfig.Pipe
	local sx, sz = StructuresConfig.SnapPipeEnd(ax, az, ends)
	if sx and sz then
		ax, az = sx, sz
	elseif not StructuresConfig.IsPipeSource(ax, az) then
		return "NoStart", ax, az, bx, bz, 0
	end
	local tx, tz = StructuresConfig.SnapPipeEnd(bx, bz, ends)
	if tx and tz then
		bx, bz = tx, tz
	end
	local len = math.sqrt(dist2(ax, az, bx, bz))
	if not onMap(ax, az) or not onMap(bx, bz) then
		return "Outside", ax, az, bx, bz, len
	end
	if len < P.MinSegmentLength - 1e-6 then
		return "TooShort", ax, az, bx, bz, len
	end
	if len > P.MaxSegmentLength + 1e-6 then
		return "TooLong", ax, az, bx, bz, len
	end
	if playerPos then
		local reach = StructuresConfig.PlaceDistance ^ 2
		if dist2(playerPos.X, playerPos.Z, ax, az) > reach and dist2(playerPos.X, playerPos.Z, bx, bz) > reach then
			return "TooFar", ax, az, bx, bz, len
		end
	end
	if crossesWater(ax, az, bx, bz, len) then
		return "Water", ax, az, bx, bz, len
	end
	if count >= P.MaxPipes then
		return "Limit", ax, az, bx, bz, len
	end
	return nil, ax, az, bx, bz, len
end

-- Kayıttaki parça biçimce geçerli mi (sonlu sayılar, uzunluk sınırlar içinde)? Bağlantıya bakmaz.
function StructuresConfig.IsPipeShapeValid(ax: any, az: any, bx: any, bz: any): boolean
	if not isFinite(ax) or not isFinite(az) or not isFinite(bx) or not isFinite(bz) then
		return false
	end
	local P = StructuresConfig.Pipe
	local len = math.sqrt(dist2(ax, az, bx, bz))
	return len >= P.MinSegmentLength - 1e-3 and len <= P.MaxSegmentLength + 1e-3
end

-- Boru ucu yapıya bağlanıyor mu (ayak izinin içi veya kenarına ConnectDistance kadar)?
function StructuresConfig.PipeEndTouches(kindId: string, sx: number, sz: number, ex: number, ez: number): boolean
	local def = StructuresConfig.ById[kindId]
	if not def then
		return false
	end
	return dist2(sx, sz, ex, ez) <= (def.Footprint + StructuresConfig.Pipe.ConnectDistance) ^ 2
end

return table.freeze(StructuresConfig)
