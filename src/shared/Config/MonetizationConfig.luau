--!strict
-- Robux paketleri (G46, PLAN 11.7). Oyunun tek gelir modeli: üç kalıcı game pass.
-- Her pass Leaves kazancını ve kap kapasitesini Multiplier kadar artırır. Sadece sahip olunan EN YÜKSEK
-- pass geçerlidir (çarpılmaz: 2x + 4x = 4x). Oyun içinde sırayla sunulur (4x için 2x, 8x için 4x gerekir);
-- web'den sırasız alınırsa yine en yüksek olan geçerlidir.
-- GamePassId = 0 iken pass "Coming soon" görünür, satın alınamaz ve etkisizdir (oyun bozulmaz).
-- Id'ler Creator Hub > Monetization > Passes'ten (Copy Asset ID) girilir. Fiyatı Creator Hub belirler.

export type Pass = {
	Tier: number, -- 1, 2, 3 (sıra)
	Multiplier: number, -- Leaves ve kap kapasitesi çarpanı (BoostService "GamePass" kaynağı)
	GamePassId: number, -- 0 = henüz oluşturulmadı
	DisplayName: string,
	Description: string,
}

local MonetizationConfig = {}

MonetizationConfig.Passes = {
	{
		Tier = 1,
		Multiplier = 2,
		GamePassId = 0,
		DisplayName = "Leaf Boost",
		Description = "Earn more Leaves and carry more water",
	},
	{
		Tier = 2,
		Multiplier = 4,
		GamePassId = 0,
		DisplayName = "Big Leaf Boost",
		Description = "Upgrades your boost. Boosts do not stack.",
	},
	{
		Tier = 3,
		Multiplier = 8,
		GamePassId = 0,
		DisplayName = "Mega Leaf Boost",
		Description = "Upgrades your boost. Boosts do not stack.",
	},
} :: { Pass }

MonetizationConfig.ByTier = {} :: { [number]: Pass }
MonetizationConfig.ById = {} :: { [number]: Pass }
for i, pass in MonetizationConfig.Passes do
	assert(pass.Tier == i, "MonetizationConfig: Tier sırası 1, 2, 3 olmalı")
	MonetizationConfig.ByTier[pass.Tier] = pass
	if pass.GamePassId ~= 0 and pass.GamePassId == pass.GamePassId then -- NaN anahtar olamaz
		MonetizationConfig.ById[pass.GamePassId] = pass
	end
end

-- Oyuncu attribute'u: sahip olunan en yüksek pass'in Tier'ı (0 = yok). Sadece gösterim içindir,
-- sunucu çarpanı kendi tablosundan okur.
MonetizationConfig.AttributeName = "PassTier"

-- Teknik sabitler (denge sayısı değil)
MonetizationConfig.RequestCooldown = 1 -- sn; oyuncu başına satın alma isteği aralığı
MonetizationConfig.RefreshInterval = 300 -- sn; sahiplik yeniden kontrolü (deneme süresi bitişi, web'den alım)
MonetizationConfig.RetryDelays = { 2, 5, 10 } -- sn; UserOwnsGamePassAsync hata verirse denemeler arası bekleme
MonetizationConfig.FailedRetryDelay = 30 -- sn; denemeler tükenirse bu kadar sonra baştan

-- Etkili çarpan: tier 0 ise 1.
function MonetizationConfig.GetMultiplier(tier: number?): number
	local pass = if tier then MonetizationConfig.ByTier[tier] else nil
	return if pass then pass.Multiplier else 1
end

-- Satışta mı (Id girilmiş mi)?
function MonetizationConfig.IsAvailable(pass: Pass): boolean
	return pass.GamePassId ~= 0
end

return MonetizationConfig
