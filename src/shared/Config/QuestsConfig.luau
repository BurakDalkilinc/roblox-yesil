--!strict
-- Görevler (G40, PLAN 11.2): hikaye zinciri ve günlük görev havuzu. Tüm görev sayıları burada durur.
-- Metinler İngilizce ve kısa, sayı içermez (hedef ve ödül ayrı etikette gösterilir, kural 4b).
--
-- Hikaye adımı Goal türleri (QuestService değerlendirir, ilerleme sadece sunucuda):
--   Event      { Event = "Fill" | "Ride" }            olay sayısı (adımın Count'u)
--   Stat       { Stat = "TotalPoured" }               oyuncu istatistiği >= Target
--   Container  { Id = "Cup" }                         kaba sahip
--   Upgrades   {}                                     geliştirme seviyeleri toplamı >= Target
--   Zones      { Ring = n? }                          çölde tamamlanmış bölge (halka verilmezse hepsi); Target yoksa halkanın bölge sayısı
--   Structure  { Kind = "Pump" }                      oyuncunun kurduğu bu türden yapı çölde var
--   Connected  {}                                     oyuncunun kurduğu bir yapı boruyla vahaya bağlı
-- SkipIf: oyuncu görev sistemine ilk geldiğinde (eski kayıt) bu koşul doğruysa adım sessizce, ödülsüz atlanır.
-- Guide: istemcideki hafif işaret: "Oasis" | "Shop" | "Zone" (adımın halkasındaki en yakın bitmemiş bölge).
--
-- Günlük görevler: Scope = "Player" (G40) | "Server" (G45: çöldeki herkesin toplamıyla ilerler, burada henüz yok).
-- Hedef = Base + PerCapacity x (en iyi kabın kapasitesi) + PerTier x (kap sırası) + PerCamel x (deve seviyesi), Round'a yuvarlanır.
-- Ödül = (RewardBase + RewardPerTier x kap sırası) x RewardScale.

export type StoryStep = {
	Id: string,
	Text: string,
	Goal: { Type: string, [string]: any },
	Target: number?,
	Reward: number,
	SkipIf: string?,
	Guide: string?,
}

export type DailyDef = {
	Id: string,
	Text: string,
	Scope: string,
	Event: string,
	Weight: number,
	Requires: string?,
	Base: number,
	PerCapacity: number?,
	PerTier: number?,
	PerCamel: number?,
	Round: number?,
	RewardScale: number?,
}

local QuestsConfig = {}

-- Hikaye zinciri: oyunun doğal sırası (PLAN 4, 5.5.21 fiyat sırası). Ödüller toplamı 450 Leaves.
QuestsConfig.Story = {
	{ Id = "FillSpoon", Text = "Fill your spoon at the oasis", Goal = { Type = "Event", Event = "Fill" }, Target = 1, Reward = 5, SkipIf = "HasPoured", Guide = "Oasis" },
	{ Id = "FirstPour", Text = "Pour water on the sand", Goal = { Type = "Stat", Stat = "TotalPoured" }, Target = 10, Reward = 5, Guide = "Zone" },
	{ Id = "BuyCup", Text = "Buy a cup", Goal = { Type = "Container", Id = "Cup" }, Reward = 5, Guide = "Shop" },
	{ Id = "BuyUpgrade", Text = "Buy an upgrade", Goal = { Type = "Upgrades" }, Target = 1, Reward = 10, Guide = "Shop" },
	{ Id = "FirstZone", Text = "Turn a zone green", Goal = { Type = "Zones" }, Target = 1, Reward = 10, Guide = "Zone" },
	{ Id = "Ring1", Text = "Green the first ring", Goal = { Type = "Zones", Ring = 1 }, Reward = 20, Guide = "Zone" },
	{ Id = "PlacePump", Text = "Place a pump", Goal = { Type = "Structure", Kind = "Pump" }, Reward = 20, Guide = "Shop" },
	{ Id = "ConnectPipe", Text = "Connect it to the oasis with a pipe", Goal = { Type = "Connected" }, Reward = 20, Guide = "Shop" },
	{ Id = "BuyBucket", Text = "Buy a bucket", Goal = { Type = "Container", Id = "Bucket" }, Reward = 20, Guide = "Shop" },
	{ Id = "RideCamel", Text = "Get a camel and ride it", Goal = { Type = "Event", Event = "Ride" }, Target = 1, Reward = 25, SkipIf = "HasCamel", Guide = "Shop" },
	{ Id = "PlaceSprinkler", Text = "Place a sprinkler", Goal = { Type = "Structure", Kind = "Sprinkler" }, Reward = 30, Guide = "Shop" },
	{ Id = "Ring2", Text = "Green the second ring", Goal = { Type = "Zones", Ring = 2 }, Reward = 40, Guide = "Zone" },
	{ Id = "Ring3", Text = "Green the third ring", Goal = { Type = "Zones", Ring = 3 }, Reward = 50, Guide = "Zone" },
	{ Id = "Ring4", Text = "Green the fourth ring", Goal = { Type = "Zones", Ring = 4 }, Reward = 60, Guide = "Zone" },
	{ Id = "TankCart", Text = "Get the Tank Cart", Goal = { Type = "Container", Id = "TankCart" }, Reward = 50, Guide = "Shop" },
	{ Id = "AllZones", Text = "Green the whole desert", Goal = { Type = "Zones" }, Reward = 80, Guide = "Zone" },
} :: { StoryStep }

QuestsConfig.StoryDoneText = "The desert is green!" -- zincir bitince kartta

-- Günlük görevler
QuestsConfig.DailyCount = 3 -- günde kaç görev
QuestsConfig.DayLength = 86400 -- sn; gün sınırı UTC gece yarısı
QuestsConfig.RewardBase = 10
QuestsConfig.RewardPerTier = 4 -- kap sırası (Spoon 1 ... Tank Cart 8) başına; 3 görev günde ~42–126 Leaves
QuestsConfig.RideSampleInterval = 0.5 -- sn; deve yolu bu aralıkla ölçülür
QuestsConfig.RideMaxStep = 40 -- stud; bir örnekte bundan uzun sıçrama (ışınlanma) sayılmaz

QuestsConfig.Daily = {
	{ Id = "PourWater", Text = "Pour water", Scope = "Player", Event = "Pour", Weight = 3, Requires = "OpenZones", Base = 10, PerCapacity = 10, Round = 10 },
	{ Id = "FillUp", Text = "Fill your container", Scope = "Player", Event = "Fill", Weight = 2, Requires = "OpenZones", Base = 5, PerTier = 1 },
	{ Id = "EarnLeaves", Text = "Earn Leaves", Scope = "Player", Event = "Earn", Weight = 2, Base = 30, PerCapacity = 12, Round = 10 },
	{ Id = "PlayTime", Text = "Play for a while", Scope = "Player", Event = "Minute", Weight = 1, Base = 10, RewardScale = 0.75 },
	{ Id = "GreenZone", Text = "Help turn a zone green", Scope = "Player", Event = "ZoneDone", Weight = 1, Requires = "ZoneReady", Base = 1, RewardScale = 1.5 },
	{ Id = "PourZones", Text = "Pour water in different zones", Scope = "Player", Event = "PourZone", Weight = 1, Requires = "ThreeOpenZones", Base = 3 },
	{ Id = "RideCamel", Text = "Ride your camel", Scope = "Player", Event = "RideStuds", Weight = 1, Requires = "HasCamel", Base = 200, PerCamel = 100, Round = 50 },
	{ Id = "ShopBuy", Text = "Buy something in the shop", Scope = "Player", Event = "Buy", Weight = 1, Requires = "CanBuy", Base = 1 },
	{ Id = "Build", Text = "Place or upgrade a structure", Scope = "Player", Event = "Build", Weight = 1, Requires = "KnowsBuilding", Base = 1 },
	{ Id = "CanalFill", Text = "Fill up at a canal", Scope = "Player", Event = "CanalFill", Weight = 1, Requires = "HasCanal", Base = 3 },
} :: { DailyDef }

-- Yol gösterme işareti (istemci)
QuestsConfig.Guide = {
	HideDistance = 30, -- stud; hedefe bu kadar yakınken işaret gizlenir
	Height = 8, -- stud; işaretin hedefin üstündeki yüksekliği
}

QuestsConfig.StoryById = {} :: { [string]: StoryStep }
for i, step in QuestsConfig.Story do
	QuestsConfig.StoryById[step.Id] = step
	assert(step.Reward >= 0, "QuestsConfig: ödül eksi olamaz: " .. step.Id)
end

QuestsConfig.DailyById = {} :: { [string]: DailyDef }
for _, def in QuestsConfig.Daily do
	QuestsConfig.DailyById[def.Id] = def
end

-- Günlük hedef: oyuncunun ilerlemesine göre (capacity = en iyi kabın Config kapasitesi, tier = kap sırası).
function QuestsConfig.DailyTarget(def: DailyDef, capacity: number, tier: number, camel: number): number
	local raw = def.Base + (def.PerCapacity or 0) * capacity + (def.PerTier or 0) * tier + (def.PerCamel or 0) * camel
	local round = def.Round or 1
	return math.max(1, math.floor(raw / round + 0.5) * round)
end

function QuestsConfig.DailyReward(def: DailyDef, tier: number): number
	return math.max(1, math.floor((QuestsConfig.RewardBase + QuestsConfig.RewardPerTier * tier) * (def.RewardScale or 1) + 0.5))
end

-- Toplam hikaye ödülü (rapor ve test için)
function QuestsConfig.StoryRewardTotal(): number
	local total = 0
	for _, step in QuestsConfig.Story do
		total += step.Reward
	end
	return total
end

return QuestsConfig
