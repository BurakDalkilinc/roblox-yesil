--!strict
-- Genel oyun sabitleri.

local GameConfig = {
	PourRange = 6, -- karakterin bölge sınırına mesafe toleransı (stud)
	CompletionBonusRatio = 0.5, -- bölge tamamlanınca ihtiyacın bu oranı kadar bonus Yaprak
	AutosaveInterval = 120, -- saniye
	PourCooldown = 0.3, -- saniye, dökme isteği spam koruması
	StartingContainer = "Spoon",

	-- Harita (G09)
	ZoneCellSize = 80, -- bir bölge hücresinin kenarı (stud)
	ZoneTileSize = 4, -- karo kenarı (stud); hücre / karo = kenar başına karo sayısı
	ZoneSignMaxDistance = 90, -- bölge tabelasının görünme mesafesi (stud)

	-- Karo yeşillenmesi (G04, istemcide çizilir)
	SandColor = Color3.fromRGB(237, 203, 137),
	GrassColors = {
		Color3.fromRGB(96, 200, 70),
		Color3.fromRGB(80, 184, 62),
		Color3.fromRGB(112, 214, 84),
		Color3.fromRGB(64, 170, 72),
		Color3.fromRGB(130, 222, 92),
	},
	TileTweenTime = 0.4, -- bir karonun renk geçişi (sn)
	TilePopHeight = 0.8, -- karonun "pop" yüksekliği (stud)
	TileStagger = 0.07, -- ardışık karolar arası bekleme (sn)
	TileStaggerMaxTotal = 1.5, -- toplu boyamada en uzun toplam süre (sn)

	-- Bitkiler (G04, sunucuda oluşur)
	PlantsPerZone = { Min = 12, Max = 19 },
	PlantMargin = 5, -- bölge kenarından uzaklık (stud)
	PlantMinSpacing = 7, -- bitkiler arası en az mesafe (stud)
	TrunkColor = Color3.fromRGB(139, 94, 60),
	LeafColors = {
		Color3.fromRGB(70, 180, 60),
		Color3.fromRGB(46, 150, 66),
		Color3.fromRGB(104, 205, 80),
	},
	FlowerColors = {
		Color3.fromRGB(255, 50, 120),
		Color3.fromRGB(255, 200, 0),
		Color3.fromRGB(170, 70, 255),
		Color3.fromRGB(255, 120, 20),
		Color3.fromRGB(40, 170, 255),
	},
	FlowerBloomSize = 1.4, -- çiçek başı çapı (Ball şekli tek çap kullanır; G07'de 0.7 -> 1.4)
	FlowerStemHeight = { Min = 2.2, Max = 3.4 },
	FlowerStemWidth = 0.35,
}

return table.freeze(GameConfig)
