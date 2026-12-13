--!strict
-- Binekler (PLAN.md 9.4, G21). Deve oyuncuya aittir: su taşımaz, binince yürüyüş hızı çarpılır.
-- Kayıt: player.Mounts = { Camel = 0 } (0 = yok), attribute "MountCamel". Binme durumu kayda girmez.
-- Fiyat ve çarpanlar G24 simülasyonuyla kesinleşti. Sunucu ve istemci aynı fonksiyonları kullanır.

export type Mount = {
	Id: string,
	DisplayName: string,
	Description: string,
	MaxLevel: number,
	BasePrice: number, -- 1. seviye (satın alma) fiyatı
	PriceGrowth: number, -- seviye başına fiyat çarpanı
	SpeedMultipliers: { number }, -- SpeedMultipliers[L] = L. seviyedeki yürüyüş hızı çarpanı
	Order: number,
}

local MountsConfig = {}

MountsConfig.List = {
	{
		Id = "Camel",
		DisplayName = "Camel",
		Description = "Ride it to go faster",
		MaxLevel = 5,
		BasePrice = 300,
		PriceGrowth = 1.5,
		SpeedMultipliers = { 1.25, 1.4, 1.55, 1.7, 1.85 },
		Order = 1,
	},
} :: { Mount }

MountsConfig.ById = {} :: { [string]: Mount }
for _, m in MountsConfig.List do
	assert(#m.SpeedMultipliers == m.MaxLevel, "MountsConfig: SpeedMultipliers sayısı MaxLevel ile aynı olmalı: " .. m.Id)
	MountsConfig.ById[m.Id] = m
end

-- Teknik (denge değil)
MountsConfig.ToggleCooldown = 0.45 -- sn; binme/inme isteği aralığı (oyuncu başına)
MountsConfig.RideHeight = 2.6 -- binince karakter bu kadar yükselir (HipHeight artışı, stud)
MountsConfig.BodyHeight = 2.0 -- deve gövdesinin zeminden yüksekliği (toynaklar zemine basar, stud)
MountsConfig.MountDistance = 10 -- ProximityPrompt (E) etkileşim uzaklığı (stud)
MountsConfig.RecallDistance = 12 -- deve çadırındaki çağırma direği etkileşim uzaklığı (stud)
MountsConfig.RecallCooldown = 1.2 -- sn; kayıp deveyi çadıra ışınlama bekleme süresi
MountsConfig.InteractSlack = 6 -- sunucu uzaklık doğrulama payı (stud)
MountsConfig.DismountSideOffset = 3.4 -- inerken karakterin devenin yanına bırakılma mesafesi (stud)

-- Sahibi deveye sahipken (ilk girişte, satın alınca veya kayıp deveyi çağırınca) devenin çadırda doğduğu noktalar
MountsConfig.OasisSpawnSlots = {
	{ Position = Vector3.new(25.5, 0.1, -29.5), LookAt = Vector3.new(12.0, 0.1, -20.0) }, -- deve çadırı orta gölgelik
	{ Position = Vector3.new(29.2, 0.1, -27.2), LookAt = Vector3.new(14.0, 0.1, -18.0) }, -- deve çadırı sağ bölme
	{ Position = Vector3.new(22.0, 0.1, -31.8), LookAt = Vector3.new(10.0, 0.1, -21.0) }, -- deve çadırı sol bölme
	{ Position = Vector3.new(17.5, 0.1, -26.8), LookAt = Vector3.new(6.0, 0.1, -20.0) }, -- çadır önü sol
	{ Position = Vector3.new(31.2, 0.1, -21.5), LookAt = Vector3.new(16.0, 0.1, -16.0) }, -- çadır önü sağ
	{ Position = Vector3.new(14.0, 0.1, -24.5), LookAt = Vector3.new(0, 0.1, -22.0) }, -- vaha tarafı yedek
}
MountsConfig.OasisFallbackRadius = 24.5 -- 6'dan fazla oyuncu olursa vaha çevresinde yedek halka yarıçapı

-- Player attribute adı: "MountCamel" gibi.
function MountsConfig.AttributeName(id: string): string
	return "Mount" .. id
end

-- Seviyeyi 0..MaxLevel arası tam sayıya kısar; bozuk değer 0 olur.
function MountsConfig.ClampLevel(id: string, level: any): number
	local def = MountsConfig.ById[id]
	if not def or type(level) ~= "number" or level ~= level or level == math.huge or level == -math.huge then
		return 0
	end
	return math.clamp(math.floor(level), 0, def.MaxLevel)
end

-- Seviyedeki hız çarpanı. Seviye 0 (yok) = 1.
function MountsConfig.GetSpeedMultiplier(id: string, level: any): number
	local def = MountsConfig.ById[id]
	local l = MountsConfig.ClampLevel(id, level)
	if not def or l < 1 then
		return 1
	end
	return def.SpeedMultipliers[l]
end

-- L -> L+1 fiyatı. Son seviyede nil.
function MountsConfig.GetPrice(id: string, level: any): number?
	local def = MountsConfig.ById[id]
	if not def then
		return nil
	end
	local l = MountsConfig.ClampLevel(id, level)
	if l >= def.MaxLevel then
		return nil
	end
	return math.floor(def.BasePrice * def.PriceGrowth ^ l + 1e-9)
end

return MountsConfig
