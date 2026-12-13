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
MountsConfig.InteractSlack = 6 -- sunucu uzaklık doğrulama payı (stud)
MountsConfig.DismountSideOffset = 3.4 -- inerken karakterin devenin yanına bırakılma mesafesi (stud)

-- Sahibi deveye sahipken (ilk girişte veya satın alınca) devenin vahada doğduğu açık noktalar
MountsConfig.OasisSpawnSlots = {
	{ Position = Vector3.new(7.5, 0.1, -23.5), LookAt = Vector3.new(0, 0.1, -22.0) },
	{ Position = Vector3.new(-7.5, 0.1, -23.5), LookAt = Vector3.new(0, 0.1, -22.0) },
	{ Position = Vector3.new(14.5, 0.1, -25.5), LookAt = Vector3.new(0, 0.1, -22.0) },
	{ Position = Vector3.new(-14.5, 0.1, -25.5), LookAt = Vector3.new(0, 0.1, -22.0) },
	{ Position = Vector3.new(23.5, 0.1, -8.0), LookAt = Vector3.new(0, 0.1, 0) },
	{ Position = Vector3.new(-23.5, 0.1, -8.0), LookAt = Vector3.new(0, 0.1, 0) },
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
