--!strict
-- Karakter geliştirmeleri (PLAN.md 4.2, 8.2). Formüller ve fiyatlar sadece burada durur:
-- sunucu ve istemci aynı fonksiyonları kullanır. Taban fiyatlar, PriceGrowth, MaxLevel ve etkiler G24 simülasyonuyla kesinleşti.
-- G24: MaxLevel 10 -> 5. Eski kayıttaki fazla seviye yüklemede ClampLevel ile 5'e iner (G11 kuralı).

export type Upgrade = {
	Id: string,
	DisplayName: string,
	Description: string,
	MaxLevel: number,
	BasePrice: number,
	-- Seviye başına etki katsayısı. Walk/Carry/Leaf: çarpan = 1 + Step * L. FillSpeed: çarpan = Step ^ L.
	Step: number,
	Kind: string, -- "Add" (1 + Step * L) veya "Pow" (Step ^ L)
	Order: number,
}

local UpgradesConfig = {}

UpgradesConfig.PriceGrowth = 1.6
-- Kayan nokta payı: 10 * 1.3 gibi çarpımlar 12.999... çıkmasın
local EPSILON = 1e-9

UpgradesConfig.List = {
	{ Id = "WalkSpeed", DisplayName = "Walk Speed", Description = "Walk faster", MaxLevel = 5, BasePrice = 40, Step = 0.12, Kind = "Add", Order = 1 },
	{ Id = "FillSpeed", DisplayName = "Fill Speed", Description = "Fill your container faster", MaxLevel = 5, BasePrice = 40, Step = 0.86, Kind = "Pow", Order = 2 },
	{ Id = "Carry", DisplayName = "Carry Bonus", Description = "Carry more water", MaxLevel = 5, BasePrice = 60, Step = 0.22, Kind = "Add", Order = 3 },
	{ Id = "LeafBonus", DisplayName = "Leaf Bonus", Description = "Earn more Leaves", MaxLevel = 5, BasePrice = 80, Step = 0.20, Kind = "Add", Order = 4 },
} :: { Upgrade }

UpgradesConfig.ById = {} :: { [string]: Upgrade }
for _, u in UpgradesConfig.List do
	UpgradesConfig.ById[u.Id] = u
end

-- Player attribute adı: "UpgradeWalkSpeed" gibi.
function UpgradesConfig.AttributeName(id: string): string
	return "Upgrade" .. id
end

-- Seviyeyi 0..MaxLevel arası tam sayıya kısar; bozuk değer 0 olur.
function UpgradesConfig.ClampLevel(id: string, level: any): number
	local def = UpgradesConfig.ById[id]
	if not def or type(level) ~= "number" or level ~= level or level == math.huge or level == -math.huge then
		return 0
	end
	return math.clamp(math.floor(level), 0, def.MaxLevel)
end

-- L seviyesindeki etki çarpanı. Seviye 0 = 1.
function UpgradesConfig.GetMultiplier(id: string, level: number): number
	local def = UpgradesConfig.ById[id]
	if not def then
		return 1
	end
	level = UpgradesConfig.ClampLevel(id, level)
	if def.Kind == "Pow" then
		return def.Step ^ level
	end
	return 1 + def.Step * level
end

-- L -> L+1 fiyatı. Son seviyede nil.
function UpgradesConfig.GetPrice(id: string, level: number): number?
	local def = UpgradesConfig.ById[id]
	if not def then
		return nil
	end
	level = UpgradesConfig.ClampLevel(id, level)
	if level >= def.MaxLevel then
		return nil
	end
	return math.floor(def.BasePrice * UpgradesConfig.PriceGrowth ^ level + EPSILON)
end

-- Taban değere seviye etkisini uygulayıp tam sayıya indirir (Capacity için).
function UpgradesConfig.FloorScaled(value: number, multiplier: number): number
	return math.floor(value * multiplier + EPSILON)
end

-- Carry geliştirmesi küçük kaplarda bile (Spoon/Cup) seviye başına en az +1 gerçek kapasite sağlar.
function UpgradesConfig.ApplyCarry(baseCapacity: number, carryLevel: number, boostMultiplier: number?): number
	local lvl = UpgradesConfig.ClampLevel("Carry", carryLevel)
	local mult = UpgradesConfig.GetMultiplier("Carry", lvl)
	local scaled = math.max(math.floor(baseCapacity * mult + EPSILON), baseCapacity + lvl)
	local boost = if type(boostMultiplier) == "number" and boostMultiplier > 0 then boostMultiplier else 1
	return math.floor(scaled * boost + EPSILON)
end

-- Kazanılan Leaves'e çarpan uygular. Kesirli kısım ayrı döner: (tamKısım, yeniKesir).
function UpgradesConfig.ApplyLeafBonus(amount: number, level: number, fraction: number): (number, number)
	local total = fraction + amount * UpgradesConfig.GetMultiplier("LeafBonus", level)
	local whole = math.floor(total + EPSILON)
	return whole, math.max(total - whole, 0)
end

return UpgradesConfig
