--!strict
-- Hortum (G44, PLAN 11.5). Mağazadan seviyeli alınır. Vahaya ya da vahaya BAĞLI bir kanala takılır, sınırlı uzunluğa
-- kadar uzanır. Takılıyken kap gerekmez: nişanlı dökme (G35b/G39 kuralları) sınırsız kaynaktan Rate hızıyla akar.
-- Oyuncu takıldığı noktadan Length + Slack'ten uzağa giderse hortum kopar ve kaynağa geri döner (sunucu kontrol eder).
-- Kayıt: player.Hose = seviye (0 = yok), attribute "HoseLevel". Takılı olma durumu kayda girmez.
-- Fiyat ve sayılar G44 önerisi (raporda). Sunucu ve istemci aynı fonksiyonları kullanır.

export type Level = {
	Length: number, -- stud; takılma noktasından oyuncuya en çok bu kadar
	Rate: number, -- su/sn; dökme hızı
	BrushDiameter: number, -- stud; hortum ıslatma çapı
}

local HoseConfig = {}

HoseConfig.DisplayName = "Hose"
HoseConfig.Description = "Pour without a container"
HoseConfig.MaxLevel = 5
HoseConfig.BasePrice = 300 -- 1. seviye (satın alma) fiyatı
HoseConfig.PriceGrowth = 1.5 -- seviye başına fiyat çarpanı (deveyle aynı eğri)

-- Hortum seviyesi arttıkça hem erişim hem debi hem fırça genişliği hissedilir biçimde büyür.
HoseConfig.Levels = {
	{ Length = 72, Rate = 3.5, BrushDiameter = 6.8 },
	{ Length = 88, Rate = 4.5, BrushDiameter = 7.6 },
	{ Length = 104, Rate = 5.8, BrushDiameter = 8.4 },
	{ Length = 124, Rate = 7.5, BrushDiameter = 9.4 },
	{ Length = 150, Rate = 9.5, BrushDiameter = 10.6 },
} :: { Level }

assert(#HoseConfig.Levels == HoseConfig.MaxLevel, "HoseConfig: Levels sayısı MaxLevel ile aynı olmalı")

-- Takma ve kopma (sunucu doğrular)
HoseConfig.AttachDistance = 8 -- stud; vaha suyunun kenarına ya da kanalın ayak izine bu kadar yakın olmalı
HoseConfig.Slack = 2 -- stud; Length'in üstüne ağ gecikmesi payı, ötesinde hortum kopar
HoseConfig.RequestCooldown = 0.3 -- sn; takma/çıkarma isteği aralığı (oyuncu başına)
HoseConfig.AttributeName = "HoseLevel"

-- Görünüm (istemci, HoseController). Denge sayısı değil.
HoseConfig.Visual = {
	Segments = 16, -- yerdeki parça sayısı (uzun hortumda da akıcı kıvrım)
	Diameter = 0.35,
	Color = Color3.fromRGB(46, 125, 70),
	TautColor = Color3.fromRGB(200, 90, 60), -- uzunluğun TautFrom oranını geçince renk buna kayar
	TautFrom = 0.85,
	GroundY = 0.35, -- yerdeki hortumun eksen yüksekliği
	Wiggle = 0.18, -- gevşek hortumun yana kıvrılma oranı (fazla uzunluğa göre)
	MaxWiggle = 3, -- stud
	ShowDistance = 240, -- stud; kameradan uzak hortumlar çizilmez
	FarEvery = 4, -- uzaktaki (FarDistance ötesi) hortumlar her N karede bir güncellenir
	FarDistance = 50,
}

-- Seviyeyi 0..MaxLevel arası tam sayıya kısar; bozuk değer 0 olur.
function HoseConfig.ClampLevel(level: any): number
	if type(level) ~= "number" or level ~= level or level == math.huge or level == -math.huge then
		return 0
	end
	return math.clamp(math.floor(level), 0, HoseConfig.MaxLevel)
end

-- Seviyenin etkileri (0 = yok: nil).
function HoseConfig.Stats(level: any): Level?
	local l = HoseConfig.ClampLevel(level)
	if l < 1 then
		return nil
	end
	return HoseConfig.Levels[l]
end

-- L -> L+1 fiyatı. Son seviyede nil.
function HoseConfig.GetPrice(level: any): number?
	local l = HoseConfig.ClampLevel(level)
	if l >= HoseConfig.MaxLevel then
		return nil
	end
	return math.floor(HoseConfig.BasePrice * HoseConfig.PriceGrowth ^ l + 1e-9)
end

return table.freeze(HoseConfig)
