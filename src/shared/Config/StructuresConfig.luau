--!strict
-- Otomasyon yapıları (PLAN.md 4.4, 9.2; G17). Tür tanımları, seviyeler, fiyatlar, etkiler ve yuva kuralı.
-- Sunucu (StructureService) ve istemci (StructureController) aynı fonksiyonları kullanır.
--
-- !!! Fiyat ve etki sayıları GEÇİCİ, G22 kesinleştirecek. !!!
-- Fiyat ölçeği: M2 sonunda oyuncunun elinde ~256K Leaves, gelir ~31.500/dk (PLAN 5.5.9).
-- Pompa 1. seviye M2 sonunda alınabilir. Pompanın suyu (~20/sn) oyuncunun M2 sonu elle hızının kabaca yarısı.
--
-- Yuva kuralı (Slot), haritadaki Workspace/Map/StructureSlots buna göre kuruldu (G17):
--   ZoneEdge   Her bölgede bir yuva. Bölgenin vahaya (dünya merkezi) en yakın noktası alınır ve bölge
--              kutusunun SlotInset kadar içe çekilmiş haline sıkıştırılır (= çapa). Pompa ve kanal bu
--              çapadan, "içeri" yönüne dik doğrultuda ±SlotSpread uzağa konur (Side = +1 / -1) ve yine
--              içe çekilmiş kutuya sıkıştırılır. SlotId: "<Kind>_<ZoneId>".
--   ZoneCenter Her bölgenin ortasında bir yuva. SlotId: "Sprinkler_<ZoneId>". Bölge Completed olmalı.
--   Stable     Vahanın yanındaki ahırda StableSlots konumları. SlotId: "Camel_1".."Camel_N". ZoneId yok.
-- SlotId'ler kalıcıdır: kayıt (desert.Structures) bunlara bağlıdır, değiştirilmez.

export type StatSpec = {
	Key: string, -- Stats(level) tablosundaki alan
	Label: string, -- oyuncuya görünen kısa ad (İngilizce)
	Format: string, -- "Number" | "Percent" | "Speed"
}

export type Kind = {
	Id: string,
	DisplayName: string,
	Order: number,
	MaxLevel: number,
	BaseCost: number, -- 1. seviye (kurma) fiyatı
	Slot: string, -- "ZoneEdge" | "ZoneCenter" | "Stable"
	Side: number?, -- ZoneEdge için: +1 / -1
	RequiresCompleted: boolean?, -- yuvanın bölgesi tamamlanmış olmalı
	StatSpecs: { StatSpec },
	Levels: { { [string]: number } }, -- Levels[L] = L. seviyenin etkileri
}

local StructuresConfig = {}

StructuresConfig.TickInterval = 1 -- sn; otomasyon döngüsünün aralığı
StructuresConfig.CostGrowth = 1.8 -- seviye başına fiyat çarpanı (geçici, G22)

-- Etkileşim (teknik): istemcideki ProximityPrompt mesafesi; sunucu bu + InteractSlack ile kontrol eder.
StructuresConfig.PromptDistance = 10
StructuresConfig.InteractSlack = 4

-- Yuva yerleşimi (harita kurulumunda kullanıldı, bkz. dosya başı)
StructuresConfig.SlotInset = 6 -- bölge kenarından içeri (stud)
StructuresConfig.SlotSpread = 8 -- pompa / kanal çapadan bu kadar yana (stud)
StructuresConfig.StableSlots = { -- develer: vahanın kuzeydoğusu (Zone 2'ye bakan kenar)
	Vector3.new(14, 0, 33),
	Vector3.new(22, 0, 33),
	Vector3.new(30, 0, 33),
}
StructuresConfig.PlantClearance = 6 -- tamamlanan bölgenin bitkileri yuvaya bu kadar yaklaşmaz (stud)

-- Görünüm (yer tutucu modeller, G18–G20 iyileştirebilir)
StructuresConfig.Visual = {
	LevelScaleStep = 0.08, -- seviye başına boyut artışı
	LevelColors = { -- seviye göstergesi (bayrak / şerit) rengi
		Color3.fromRGB(200, 200, 200),
		Color3.fromRGB(110, 200, 90),
		Color3.fromRGB(80, 160, 240),
		Color3.fromRGB(180, 100, 240),
		Color3.fromRGB(255, 190, 40),
	},
	SlotColor = Color3.fromRGB(150, 112, 74),
}

StructuresConfig.List = {
	{
		Id = "Pump",
		DisplayName = "Pump",
		Order = 1,
		MaxLevel = 5,
		BaseCost = 50_000,
		Slot = "ZoneEdge",
		Side = 1,
		StatSpecs = { { Key = "WaterPerSecond", Label = "Water per second", Format = "Number" } },
		Levels = {
			{ WaterPerSecond = 20 },
			{ WaterPerSecond = 32 },
			{ WaterPerSecond = 50 },
			{ WaterPerSecond = 80 },
			{ WaterPerSecond = 125 },
		},
	},
	{
		Id = "Camel",
		DisplayName = "Camel",
		Order = 2,
		MaxLevel = 5,
		BaseCost = 150_000,
		Slot = "Stable",
		StatSpecs = {
			{ Key = "Capacity", Label = "Capacity", Format = "Number" },
			{ Key = "Speed", Label = "Speed", Format = "Speed" },
		},
		Levels = {
			{ Capacity = 2_000, Speed = 12 },
			{ Capacity = 3_000, Speed = 14 },
			{ Capacity = 4_500, Speed = 16 },
			{ Capacity = 7_000, Speed = 18 },
			{ Capacity = 10_000, Speed = 20 },
		},
	},
	{
		Id = "Canal",
		DisplayName = "Canal",
		Order = 3,
		MaxLevel = 5,
		BaseCost = 250_000,
		Slot = "ZoneEdge",
		Side = -1,
		StatSpecs = { { Key = "FillBonus", Label = "Fill speed", Format = "Percent" } },
		Levels = {
			{ FillBonus = 0 },
			{ FillBonus = 0.25 },
			{ FillBonus = 0.5 },
			{ FillBonus = 0.75 },
			{ FillBonus = 1 },
		},
	},
	{
		Id = "Sprinkler",
		DisplayName = "Sprinkler",
		Order = 4,
		MaxLevel = 5,
		BaseCost = 400_000,
		Slot = "ZoneCenter",
		RequiresCompleted = true,
		StatSpecs = { { Key = "WaterPerSecond", Label = "Water per second", Format = "Number" } },
		Levels = {
			{ WaterPerSecond = 10 },
			{ WaterPerSecond = 16 },
			{ WaterPerSecond = 25 },
			{ WaterPerSecond = 40 },
			{ WaterPerSecond = 60 },
		},
	},
} :: { Kind }

StructuresConfig.ById = {} :: { [string]: Kind }
for _, k in StructuresConfig.List do
	assert(#k.Levels == k.MaxLevel, "StructuresConfig: Levels sayısı MaxLevel ile aynı olmalı: " .. k.Id)
	StructuresConfig.ById[k.Id] = k
end

-- Seviyeyi 0..MaxLevel arası tam sayıya kısar; bozuk değer 0 olur.
function StructuresConfig.ClampLevel(kindId: string, level: any): number
	local def = StructuresConfig.ById[kindId]
	if not def or type(level) ~= "number" or level ~= level or level == math.huge or level == -math.huge then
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

-- Yuva konumları (sadece harita kurulumu ve belgeleme için; oyun yuvaları haritadan okur).
-- zoneCenter: bölge merkezi (Y = 0), half: bölge kenarının yarısı. Dönüş: (Pump/Canal konumu).
function StructuresConfig.EdgeSlotPosition(zoneCenter: Vector3, half: number, side: number): Vector3
	local inner = half - StructuresConfig.SlotInset
	local function clampIn(p: Vector3): Vector3
		return Vector3.new(
			math.clamp(p.X, zoneCenter.X - inner, zoneCenter.X + inner),
			0,
			math.clamp(p.Z, zoneCenter.Z - inner, zoneCenter.Z + inner)
		)
	end
	-- Bölge kutusunun vahaya (0,0) en yakın noktası, içe çekilmiş kutuya sıkıştırılmış hali = çapa
	local anchor = clampIn(Vector3.zero)
	local inward = zoneCenter - anchor
	inward = if inward.Magnitude > 1e-6 then inward.Unit else Vector3.new(1, 0, 0)
	-- İçeri yönüne dik (Y ekseni etrafında +90 derece)
	local tangent = Vector3.new(-inward.Z, 0, inward.X)
	return clampIn(anchor + tangent * (StructuresConfig.SlotSpread * side))
end

return table.freeze(StructuresConfig)
