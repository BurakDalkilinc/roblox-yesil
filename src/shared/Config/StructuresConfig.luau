--!strict
-- Otomasyon yapıları (PLAN.md 4.4, 9.2, 9.4; G17, G19). Tür tanımları, seviyeler, fiyatlar, etkiler ve
-- serbest yerleştirme kuralları. Sunucu (StructureService) ve istemci (ShopController, PlacementController,
-- StructureController) aynı fonksiyonları kullanır.
--
-- !!! Fiyat ve etki sayıları GEÇİCİ, G22 kesinleştirecek. !!!
-- Fiyat ölçeği: M2 sonunda oyuncunun elinde ~256K Leaves, gelir ~31.500/dk (PLAN 5.5.9).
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
StructuresConfig.CostGrowth = 1.8 -- seviye başına fiyat çarpanı (geçici, G22)
StructuresConfig.RefundRatio = 0.5 -- kaldırınca harcananın bu oranı geri verilir (geçici, G22)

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

-- Pompa küçük ve ucuz (küçük daire, düşük hız), fıskiye büyük ve pahalı (büyük daire, yüksek hız).
-- Hız G18'deki pompa hızıyla aynı ölçekte (geçici, G22).
StructuresConfig.List = {
	{
		Id = "Pump",
		DisplayName = "Pump",
		Order = 1,
		MaxLevel = 5,
		BaseCost = 50_000,
		Footprint = 3.5,
		MaxCount = 12,
		StatSpecs = {
			{ Key = "Radius", Label = "Radius", Format = "Number" },
			{ Key = "WaterPerSecond", Label = "Water per second", Format = "Number" },
		},
		Levels = {
			{ Radius = 10, WaterPerSecond = 20 },
			{ Radius = 12, WaterPerSecond = 32 },
			{ Radius = 14, WaterPerSecond = 50 },
			{ Radius = 16, WaterPerSecond = 80 },
			{ Radius = 18, WaterPerSecond = 125 },
		},
	},
	{
		Id = "Sprinkler",
		DisplayName = "Sprinkler",
		Order = 2,
		MaxLevel = 5,
		BaseCost = 400_000,
		Footprint = 3,
		MaxCount = 8,
		StatSpecs = {
			{ Key = "Radius", Label = "Radius", Format = "Number" },
			{ Key = "WaterPerSecond", Label = "Water per second", Format = "Number" },
		},
		Levels = {
			{ Radius = 18, WaterPerSecond = 40 },
			{ Radius = 21, WaterPerSecond = 64 },
			{ Radius = 24, WaterPerSecond = 100 },
			{ Radius = 27, WaterPerSecond = 150 },
			{ Radius = 30, WaterPerSecond = 200 },
		},
	},
	{
		-- Davranışı G21'de gelir (boruya bağlı dolum havuzu). Levels şimdilik G17'deki gibi.
		Id = "Canal",
		DisplayName = "Canal",
		Order = 3,
		MaxLevel = 5,
		BaseCost = 250_000,
		Footprint = 5,
		MaxCount = 4,
		StatSpecs = { { Key = "FillBonus", Label = "Fill speed", Format = "Percent" } },
		Levels = {
			{ FillBonus = 0 },
			{ FillBonus = 0.25 },
			{ FillBonus = 0.5 },
			{ FillBonus = 0.75 },
			{ FillBonus = 1 },
		},
	},
} :: { Kind }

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

return table.freeze(StructuresConfig)
