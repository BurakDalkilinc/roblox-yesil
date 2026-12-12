--!strict
-- Görevler (G40, PLAN 11.2): hikaye zinciri ve günlük görev havuzu. Tüm görev sayıları burada durur.
-- Metinler İngilizce ve kısa, sayı içermez (hedef ve ödül ayrı etikette gösterilir, kural 4b).
--
-- Hikaye adımı Goal türleri (QuestService değerlendirir, ilerleme sadece sunucuda):
--   Event      { Event = "Fill" | "Ride" | "Hose" | "Tour" }  olay sayısı (adımın Count'u)
--              G44: "Hose" = hortum takıldı. "Tour" = sıradaki halkanın (Count + 1) tamamlanmış bir bölgesine girildi.
--   Stat       { Stat = "TotalPoured" }               oyuncu istatistiği >= Target
--   Container  { Id = "Cup" }                         kaba sahip
--   Upgrades   {}                                     geliştirme seviyeleri toplamı >= Target
--   Zones      { Ring = n? }                          çölde tamamlanmış bölge (halka verilmezse hepsi); Target yoksa halkanın bölge sayısı
--   Structure  { Kind = "Pump" }                      oyuncunun kurduğu bu türden yapı çölde var
--   Connected  {}                                     oyuncunun kurduğu bir yapı boruyla vahaya bağlı
-- SkipIf: oyuncu görev sistemine ilk geldiğinde (eski kayıt) bu koşul doğruysa adım sessizce, ödülsüz atlanır.
-- Guide: istemcideki hafif işaret: "Oasis" | "Shop" | "Zone" (adımın halkasındaki en yakın bitmemiş bölge).
--
-- Günlük görevler: Scope = "Player" (G40) | "Server" (G45: çöldeki herkesin toplamıyla ilerler, çöl kaydında durur, günde 1 tane).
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

local ZonesConfig = require(script.Parent:WaitForChild("ZonesConfig"))

local QuestsConfig = {}

-- Hikaye zinciri: oyunun doğal sırası (PLAN 4, 5.5.21 fiyat sırası). Ödüller toplamı 750 Leaves (G40: 450, G44: +170, G44b: +130).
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
	{ Id = "AttachHose", Text = "Buy a hose and attach it at the oasis", Goal = { Type = "Event", Event = "Hose" }, Target = 1, Reward = 30, Guide = "Shop" }, -- G44
	{ Id = "Ring2", Text = "Green the second ring", Goal = { Type = "Zones", Ring = 2 }, Reward = 40, Guide = "Zone" },
	{ Id = "PlaceTower", Text = "Place a water tower", Goal = { Type = "Structure", Kind = "WaterTower" }, Reward = 40, Guide = "Shop" }, -- G44
	{ Id = "Ring3", Text = "Green the third ring", Goal = { Type = "Zones", Ring = 3 }, Reward = 50, Guide = "Zone" },
	{ Id = "Ring4", Text = "Green the fourth ring", Goal = { Type = "Zones", Ring = 4 }, Reward = 60, Guide = "Zone" },
	{ Id = "TankCart", Text = "Get the Tank Cart", Goal = { Type = "Container", Id = "TankCart" }, Reward = 50, Guide = "Shop" },
	-- G44b: halka 6-7 (dış çöl)
	{ Id = "Ring6Zone", Text = "Turn a zone green in the sixth ring", Goal = { Type = "Zones", Ring = 6 }, Target = 1, Reward = 60, Guide = "Zone" },
	{ Id = "Ring7Zone", Text = "Turn a zone green in the seventh ring", Goal = { Type = "Zones", Ring = 7 }, Target = 1, Reward = 70, Guide = "Zone" },
	{ Id = "AllZones", Text = "Green the whole desert", Goal = { Type = "Zones" }, Reward = 80, Guide = "Zone" },
	-- G44: son adım. Yeşil çölü gez: her halkanın (içten dışa) tamamlanmış bir bölgesine gir. Target = halka sayısı (aşağıda).
	{ Id = "DesertAlive", Text = "See the desert come alive", Goal = { Type = "Event", Event = "Tour" }, Reward = 100 },
} :: { StoryStep }

-- G44: zincirin sürümü. Kayıttaki Story.Step bir sıra numarasıdır; adımlar eklenince eski numara Id ile yeni yere taşınır
-- (QuestService.sanitizeStory). Eski zincirlerin Id sırası StoryHistory'de durur. Eklenen adımların gerisinde kalan oyuncu
-- onları normal yapar; aradaki zaten yapılmış eski adımlar ödülsüz geçilir (Story.Replay).
-- G44b: sürüm 3 (halka 6-7 adımları). Zincir değişince yeni sürüm eklenir, eski listeler silinmez.
QuestsConfig.StoryVersion = 3
QuestsConfig.StoryHistory = {
	[1] = {
		"FillSpoon", "FirstPour", "BuyCup", "BuyUpgrade", "FirstZone", "Ring1", "PlacePump", "ConnectPipe",
		"BuyBucket", "RideCamel", "PlaceSprinkler", "Ring2", "Ring3", "Ring4", "TankCart", "AllZones",
	},
	[2] = {
		"FillSpoon", "FirstPour", "BuyCup", "BuyUpgrade", "FirstZone", "Ring1", "PlacePump", "ConnectPipe",
		"BuyBucket", "RideCamel", "PlaceSprinkler", "AttachHose", "Ring2", "PlaceTower", "Ring3", "Ring4",
		"TankCart", "AllZones", "DesertAlive",
	},
}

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
	-- G45: ortak görevler (Scope = "Server"). Hedef = DailyTarget x Shared.TargetScale x oyuncu çarpanı, ödül = DailyReward x Shared.RewardScale.
	{ Id = "TeamPour", Text = "Pour water together", Scope = "Server", Event = "Pour", Weight = 3, Requires = "OpenZones", Base = 10, PerCapacity = 10, Round = 10 },
	{ Id = "TeamZones", Text = "Green zones together", Scope = "Server", Event = "ZoneDone", Weight = 2, Requires = "OpenZones", Base = 1 },
	{ Id = "TeamFill", Text = "Fill containers together", Scope = "Server", Event = "Fill", Weight = 2, Requires = "OpenZones", Base = 5, PerTier = 1 },
	{ Id = "TeamEarn", Text = "Earn Leaves together", Scope = "Server", Event = "Earn", Weight = 2, Base = 30, PerCapacity = 12, Round = 10 },
} :: { DailyDef }

-- G45: ortak görev ayarları (çöl kaydındaki SharedQuest)
QuestsConfig.Shared = {
	TargetScale = 2, -- tek kişilik günlük hedefin katı
	PerExtraPlayer = 0.6, -- hedef x (1 + bu x (oyuncu sayısı - 1)); oyuncu sayısı görev kurulurken sabitlenir
	RewardScale = 1.5, -- tek kişilik günlük ödülün katı (herkese aynı)
	MaxPlayers = 4,
	SettleTime = 12, -- sn; sunucuda ilk oyuncu hazır olunca görev kurulmadan önce beklenir (birlikte gelenler sırayla girer, oyuncu sayısı sabitlenmeden sayılsın)
}

-- Yol gösterme işareti (istemci)
QuestsConfig.Guide = {
	HideDistance = 30, -- stud; hedefe bu kadar yakınken işaret gizlenir
	Height = 8, -- stud; işaretin hedefin üstündeki yüksekliği
}

-- G44b: tur adımı bölgeleri olan her halkayı ister (halka sayısı ZonesConfig'ten)
QuestsConfig.StoryById = {} :: { [string]: StoryStep }
for i, step in QuestsConfig.Story do
	if step.Goal.Type == "Event" and step.Goal.Event == "Tour" and step.Target == nil then
		step.Target = ZonesConfig.RingCount
	end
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
