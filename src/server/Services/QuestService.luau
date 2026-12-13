-- QuestService (G40, PLAN 11.2): hikaye görevleri ve günlük görevler.
-- İlerleme SADECE sunucudaki olaylardan ve sunucu durumundan sayılır; istemci hiçbir şey istemez (remote yok).
-- Ödül otomatik verilir: durum önce "bitti" yapılır, sonra Leaves eklenir (aynı yield'siz adımda), iki kez verilmez.
-- Ödül DataService:AddLeaves ile verilir (Leaf Bonus yok, "Earn Leaves" görevini beslemez).
--
-- Kayıt: data.Quests = { Story = { Step, Count }, Daily = { Day, List = { { Id, Target, Count, Reward, Done, Seen? } } } }
--   Story.Step 0 = oyuncu sisteme ilk kez geliyor: yapılmış adımlar sessizce ve ödülsüz atlanır (catch-up).
--   Story.Step = #Story + 1: zincir bitti.
-- İstemciye Player attribute'larıyla gider (en çok ~0.5 sn'de bir yazılır):
--   QuestStep, QuestProgress, QuestTarget (hikaye), QuestDaily (JSON liste), QuestResetAt (sonraki gün sınırı, unix sn).
-- G45 ortak görev: Scope = "Server" tanımlarından günde 1 tane, ÇÖL kaydında (desert.SharedQuest) durur. Seçim host + gün
-- tohumlu, hedef kurulurken oyuncu sayısına göre sabitlenir. Çöldeki herkesin olayları tek sayaçta toplanır. Bitince o an
-- çöldeki herkes ödül alır (Leaves oyuncunun KENDİ kaydına, çarpansız). Katkı yapıp o an çölde olmayan, aynı gün sonradan
-- aynı çöle girerse ödülünü alır. Oyuncu günde bir ödül alır: kendi kaydındaki Quests.SharedClaimDay ile (başka çölde de
-- ikinci kez alınamaz). Çöl salt okunursa ortak görev kapalıdır (ilerleme ve ödül yok, arayüzde görünmez).
-- İstemciye Player attribute'u QuestShared (JSON) ile gider.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local QuestsConfig = require(Config:WaitForChild("QuestsConfig"))
local ContainersConfig = require(Config:WaitForChild("ContainersConfig"))
local UpgradesConfig = require(Config:WaitForChild("UpgradesConfig"))
local MountsConfig = require(Config:WaitForChild("MountsConfig"))
local HoseConfig = require(Config:WaitForChild("HoseConfig"))
local ZonesConfig = require(Config:WaitForChild("ZonesConfig"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

-- Teknik sabitler (denge sayısı değil)
local PUBLISH_INTERVAL = 0.5 -- sn; görev attribute'ları en çok bu sıklıkla yazılır
local DAY_CHECK_INTERVAL = 15 -- sn; açık oyunda gün dönümü kontrolü
local MINUTE = 60
local MAX_SEEN = 16 -- PourZones görevinde tutulan en çok bölge

local QuestService = {}
QuestService.QuestCompleted = Signal.new() -- (player, kind: "Story" | "Daily", id, reward)

local DataService
local ZoneService
local StructureService
local ShopService
local WaterService
local PipeService
local SessionService

local STORY_COUNT = #QuestsConfig.Story
-- G44: Id -> sıra. G44b: eski zincir sürümlerinin Id kümeleri (bir adım o sürümde yoksa oyuncu için yenidir).
local STORY_INDEX: { [string]: number } = {}
local HISTORY_SET: { [number]: { [string]: boolean } } = {}
for i, step in QuestsConfig.Story do
	STORY_INDEX[step.Id] = i
end
for ver, list in QuestsConfig.StoryHistory do
	local set = {}
	for _, id in list do
		set[id] = true
	end
	HISTORY_SET[ver] = set
end

-- Replay sırasında adım ödül verir mi? G44b: taşımada zaten yapılmış adımların Id'leri Story.ReplaySkip'te durur.
-- (G44'ün v1 -> v2 taşımasından kalan kayıtlarda ReplaySkip yoktur: o zaman v1 zincirinde olmayan adım yenidir.)
local function isNewStep(story, id: string): boolean
	if type(story.ReplaySkip) == "table" then
		return not table.find(story.ReplaySkip, id)
	end
	return not HISTORY_SET[1][id]
end
local PUMP_STEP = 0
for i, step in QuestsConfig.Story do
	if step.Id == "PlacePump" then
		PUMP_STEP = i
	end
end

local timeOffset = 0 -- sadece test (SetTimeOffset); istemciden erişilemez
local ready: { [Player]: boolean } = {} -- görev verisi hazırlandı (çöl yüklendi, catch-up bitti)
local dirty: { [Player]: boolean } = {}
local rideState: { [Player]: { Pos: Vector3?, Acc: number } } = {}

local function nowTime(): number
	return os.time() + timeOffset
end

local function dayNumber(): number
	return math.floor(nowTime() / QuestsConfig.DayLength)
end

local function isFinite(x: any): boolean
	return type(x) == "number" and x == x and x > -math.huge and x < math.huge
end

------------------------------------------------------------------------
-- Durum okuma (sadece sunucu verisi)
------------------------------------------------------------------------

local function bestContainer(data): ContainersConfig.Container
	local best = ContainersConfig.ById[ContainersConfig.List[1].Id]
	for _, id in data.OwnedContainers do
		local def = ContainersConfig.ById[id]
		if def and def.Order > best.Order then
			best = def
		end
	end
	return best
end

local previewing = false -- PreviewCatchUp sırasında çöl yüklü sayılır (sahte bağımlılıklar)

local function desertLoaded(): boolean
	return previewing or workspace:GetAttribute("DesertLoaded") == true
end

-- (tamamlanmış, toplam) halka filtresiyle; çöl yüklü değilse (0, toplam)
local function zoneCounts(ring: number?): (number, number)
	local done, total = 0, 0
	local loaded = desertLoaded()
	for _, def in ZonesConfig.List do
		if ring == nil or def.Ring == ring then
			total += 1
			if loaded then
				local zone = ZoneService:GetZoneById(def.Id)
				if zone and zone:GetAttribute("Completed") == true then
					done += 1
				end
			end
		end
	end
	return done, total
end

local function ownsStructure(player: Player, kind: string?, needConnected: boolean): boolean
	for _, s in StructureService:GetStructures(kind) do
		if s.OwnerUserId == player.UserId and (not needConnected or s.Connected) then
			return true
		end
	end
	return false
end

local function upgradeTotal(data): number
	local total = 0
	for _, u in UpgradesConfig.List do
		total += UpgradesConfig.ClampLevel(u.Id, data.Upgrades[u.Id])
	end
	return total
end

-- Hikaye adımının (ilerleme, hedef) değeri.
local function storyProgress(player: Player, data, step: QuestsConfig.StoryStep): (number, number)
	local goal = step.Goal
	local t = goal.Type
	if t == "Event" then
		return data.Quests.Story.Count, step.Target or 1
	elseif t == "Stat" then
		local v = data.Stats[goal.Stat]
		return if isFinite(v) then v else 0, step.Target or 1
	elseif t == "Container" then
		return if table.find(data.OwnedContainers, goal.Id) then 1 else 0, 1
	elseif t == "Upgrades" then
		return upgradeTotal(data), step.Target or 1
	elseif t == "Zones" then
		local done, total = zoneCounts(goal.Ring)
		return done, step.Target or total
	elseif t == "Structure" then
		return if ownsStructure(player, goal.Kind, false) then 1 else 0, 1
	elseif t == "Connected" then
		return if ownsStructure(player, nil, true) then 1 else 0, 1
	end
	warn("[QuestService] bilinmeyen hedef türü:", t)
	return 0, 1
end

local function skipCondition(data, name: string?): boolean
	if name == "HasPoured" then
		return (data.Stats.TotalPoured or 0) > 0
	elseif name == "HasCamel" then
		return MountsConfig.ClampLevel("Camel", data.Mounts.Camel) >= 1
	end
	return false
end

-- Günlük görev uygunluğu (seçim anında)
local function eligible(player: Player, data, name: string?): boolean
	if name == nil then
		return true
	end
	if name == "OpenZones" or name == "ThreeOpenZones" or name == "ZoneReady" then
		local done, total = zoneCounts(nil)
		local open = total - done
		if name == "OpenZones" then
			return open >= 1
		elseif name == "ThreeOpenZones" then
			return open >= 3
		end
		return open >= 1 and bestContainer(data).Order >= 2
	elseif name == "HasCamel" then
		return MountsConfig.ClampLevel("Camel", data.Mounts.Camel) >= 1
	elseif name == "CanBuy" then
		if ContainersConfig.GetNext(bestContainer(data).Id) then
			return true
		end
		for _, u in UpgradesConfig.List do
			if UpgradesConfig.ClampLevel(u.Id, data.Upgrades[u.Id]) < u.MaxLevel then
				return true
			end
		end
		for _, m in MountsConfig.List do
			if MountsConfig.ClampLevel(m.Id, data.Mounts[m.Id]) < m.MaxLevel then
				return true
			end
		end
		return HoseConfig.ClampLevel(data.Hose) < HoseConfig.MaxLevel -- G44
	elseif name == "KnowsBuilding" then
		return data.Quests.Story.Step > PUMP_STEP
	elseif name == "HasCanal" then
		for _, s in StructureService:GetStructures("Canal") do
			if s.Connected then
				return true
			end
		end
		return false
	end
	warn("[QuestService] bilinmeyen koşul:", name)
	return false
end

------------------------------------------------------------------------
-- Ödül
------------------------------------------------------------------------

local function grant(player: Player, kind: string, id: string, reward: number)
	if reward > 0 then
		DataService:AddLeaves(player, reward)
	end
	DataService:MarkDirty(player)
	QuestService.QuestCompleted:Fire(player, kind, id, reward)
end

------------------------------------------------------------------------
-- Hikaye
------------------------------------------------------------------------

-- Aktif adım tamamlandıysa ödülü verip ilerler (yield yok). Birden çok adım art arda bitebilir.
local function evaluateStory(player: Player)
	if not ready[player] then
		return
	end
	local data = DataService:GetData(player)
	if not data then
		return
	end
	local story = data.Quests.Story
	local gained, advanced = 0, false
	for _ = 1, STORY_COUNT do
		local step = QuestsConfig.Story[story.Step]
		if not step then
			break
		end
		local progress, target = storyProgress(player, data, step)
		if progress < target then
			break
		end
		-- G44: zincir taşınırken geri gelinen oyuncunun zaten yaptığı eski adımları ödülsüz geçilir
		local replaying = story.Replay > 0 and story.Step < story.Replay and not isNewStep(story, step.Id)
		story.Step += 1
		story.Count = 0
		if story.Replay > 0 and story.Step >= story.Replay then
			story.Replay = 0
			story.ReplaySkip = nil
		end
		local reward = if replaying then 0 else step.Reward
		gained += reward
		advanced = true
		grant(player, "Story", step.Id, reward)
	end
	if advanced then
		-- G44b: istemcinin kutlaması gerçek ödülü gösterir (QuestStep'ten önce yazılır, aynı sırayla çoğalır)
		player:SetAttribute("QuestStoryGain", gained)
	end
	dirty[player] = true
end

-- İlk giriş: yapılmış adımlar ödülsüz atlanır. Çöl yüklü olmalı (bölge ve yapı adımları için).
local function catchUpStory(player: Player, data)
	local story = data.Quests.Story
	if story.Step ~= 0 then
		return
	end
	story.Count = 0
	local stepIndex = 1
	for i, step in QuestsConfig.Story do
		local progress, target = storyProgress(player, data, step)
		if progress >= target or skipCondition(data, step.SkipIf) then
			stepIndex = i + 1
		else
			break
		end
	end
	story.Step = stepIndex
	DataService:MarkDirty(player)
end

local function storyEvent(player: Player, data, eventName: string, amount: number)
	local story = data.Quests.Story
	local step = QuestsConfig.Story[story.Step]
	if step and step.Goal.Type == "Event" and step.Goal.Event == eventName then
		story.Count = math.min(story.Count + amount, step.Target or 1)
		DataService:MarkDirty(player)
		evaluateStory(player)
	end
end

------------------------------------------------------------------------
-- Günlük
------------------------------------------------------------------------

local function seededRandom(userId: number, day: number): Random
	return Random.new((math.abs(userId) % 1000003) * 100003 + day)
end

local function generateDaily(player: Player, data, day: number)
	local tier = bestContainer(data).Order
	local capacity = bestContainer(data).Capacity
	local camel = MountsConfig.ClampLevel("Camel", data.Mounts.Camel)
	-- Uygun tanımlar Config sırasıyla (tohumlu seçim sırası sabit kalsın)
	local pool = {}
	for _, def in QuestsConfig.Daily do
		if def.Scope == "Player" and eligible(player, data, def.Requires) then
			table.insert(pool, def)
		end
	end
	local rng = seededRandom(player.UserId, day)
	local list = {}
	while #list < QuestsConfig.DailyCount and #pool > 0 do
		local totalWeight = 0
		for _, def in pool do
			totalWeight += def.Weight
		end
		local roll = rng:NextNumber() * totalWeight
		local pick = #pool
		for i, def in pool do
			roll -= def.Weight
			if roll < 0 then
				pick = i
				break
			end
		end
		local def = table.remove(pool, pick) :: QuestsConfig.DailyDef
		table.insert(list, {
			Id = def.Id,
			Target = QuestsConfig.DailyTarget(def, capacity, tier, camel),
			Count = 0,
			Reward = QuestsConfig.DailyReward(def, tier),
			Done = false,
		})
	end
	data.Quests.Daily.Day = day
	data.Quests.Daily.List = list
	DataService:MarkDirty(player)
	dirty[player] = true
end

-- Kayıttan gelen listeyi doğrular: bilinmeyen / bozuk girdiler atılır.
local function sanitizeDaily(data)
	local daily = data.Quests.Daily
	if not isFinite(daily.Day) then
		daily.Day = 0
	end
	local clean = {}
	for _, e in daily.List do
		if
			type(e) == "table"
			and QuestsConfig.DailyById[e.Id]
			and isFinite(e.Target)
			and e.Target >= 1
			and isFinite(e.Count)
			and isFinite(e.Reward)
			and e.Reward >= 0
			and #clean < QuestsConfig.DailyCount
		then
			e.Count = math.clamp(e.Count, 0, e.Target)
			e.Done = e.Done == true
			if type(e.Seen) ~= "string" then
				e.Seen = nil
			end
			table.insert(clean, e)
		end
	end
	daily.List = clean
end

local function ensureDaily(player: Player, data)
	local day = dayNumber()
	if data.Quests.Daily.Day ~= day then
		generateDaily(player, data, day)
	end
end

-- Günlük olay: aynı Event'li, bitmemiş görevleri ilerletir. extra: PourZone için bölge Id'si.
-- G45: Scope "Server" görevleri burada değil, çöl genelinde tek sayaçta ilerleyecek.
local function dailyEvent(player: Player, data, eventName: string, amount: number, extra: any?)
	for _, e in data.Quests.Daily.List do
		local def = QuestsConfig.DailyById[e.Id]
		if def and not e.Done and def.Event == eventName and def.Scope == "Player" then
			local add = amount
			if eventName == "PourZone" then
				local key = tostring(extra)
				local seen = if type(e.Seen) == "string" and e.Seen ~= "" then string.split(e.Seen, ",") else {}
				if table.find(seen, key) or #seen >= MAX_SEEN then
					add = 0
				else
					table.insert(seen, key)
					e.Seen = table.concat(seen, ",")
				end
			end
			if add > 0 then
				e.Count = math.min(e.Count + add, e.Target)
				DataService:MarkDirty(player)
				dirty[player] = true
				if e.Count >= e.Target then
					e.Done = true
					grant(player, "Daily", e.Id, e.Reward)
				end
			end
		end
	end
end

local function hasDailyEvent(data, eventName: string): boolean
	for _, e in data.Quests.Daily.List do
		local def = QuestsConfig.DailyById[e.Id]
		if def and not e.Done and def.Event == eventName then
			return true
		end
	end
	return false
end

------------------------------------------------------------------------
-- Ortak görev (G45)
------------------------------------------------------------------------

local sharedClean = false -- çöl kaydı bu sunucuda doğrulandı
local sharedWasActive = false
local sharedGain: { [Player]: number } = {} -- bu oturumda verilen ödül (istemci kutlaması için)
local sharedFirstReady: number? = nil -- sunucuda ilk oyuncunun hazır olduğu an (os.clock); yeni görev SettleTime sonra kurulur

local function sharedRecord()
	local d = DataService:GetDesert()
	return d and d.SharedQuest or nil
end

-- Çöl yüklü ve yazılabilir mi? (salt okunur çölde ortak görev kapalı)
local function sharedActive(): boolean
	return not previewing and desertLoaded() and DataService:GetDesert() ~= nil and not DataService:IsDesertReadOnly()
end

local function markSharedDirty()
	for player in ready do
		dirty[player] = true
	end
end

local function countKeys(t): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

-- Kayıttan gelen ortak görevi doğrular (bozuk alanlar sıfırlanır).
local function sanitizeShared(rec)
	if not isFinite(rec.Day) then
		rec.Day = 0
	end
	local def = if type(rec.Id) == "string" then QuestsConfig.DailyById[rec.Id] else nil
	if not def or def.Scope ~= "Server" or not isFinite(rec.Target) or rec.Target < 1 then
		rec.Id, rec.Target, rec.Count, rec.Reward = "", 0, 0, 0
	end
	if not isFinite(rec.Count) or rec.Count < 0 then
		rec.Count = 0
	end
	rec.Count = math.min(rec.Count, rec.Target)
	if not isFinite(rec.Reward) or rec.Reward < 0 then
		rec.Reward = 0
	end
	if not isFinite(rec.Players) or rec.Players < 1 then
		rec.Players = 1
	end
	for _, field in { "Claimed", "Contributors" } do
		local clean = {}
		if type(rec[field]) == "table" then
			for k, v in rec[field] do
				if type(k) == "string" and tonumber(k) ~= nil then
					if field == "Claimed" and v == true then
						clean[k] = true
					elseif field == "Contributors" and isFinite(v) and v > 0 then
						clean[k] = v
					end
				end
			end
		end
		rec[field] = clean
	end
end

-- Ortak görev uygunluğu: çöl durumuna bakar (oyuncuya değil).
local function eligibleShared(name: string?): boolean
	if name == nil then
		return true
	end
	if name == "OpenZones" then
		local done, total = zoneCounts(nil)
		return total - done >= 1
	end
	warn("[QuestService] bilinmeyen ortak koşul:", name)
	return false
end

-- Yeni günün ortak görevini kurar. Seçim host + gün tohumlu; oyuncu sayısı ve kap bu andaki durumdan alınır.
local function generateShared(rec, day: number)
	local players = 0
	local tier, capacity = 1, ContainersConfig.List[1].Capacity
	for _, p in Players:GetPlayers() do
		players += 1
		local data = DataService:GetData(p)
		if data then
			local best = bestContainer(data)
			if best.Order > tier then
				tier = best.Order
			end
			if best.Capacity > capacity then
				capacity = best.Capacity
			end
		end
	end
	-- Lobiden birlikte gelenler sırayla girer: davetli sayısı da hesaba katılır
	players = math.clamp(math.max(players, SessionService:GetInvitedCount()), 1, QuestsConfig.Shared.MaxPlayers)

	local pool = {}
	for _, def in QuestsConfig.Daily do
		if def.Scope == "Server" and eligibleShared(def.Requires) then
			table.insert(pool, def)
		end
	end
	local host = SessionService:GetHostUserId() or 0
	local rng = Random.new((math.abs(host) % 1000003) * 100003 + day + 4513)
	local pick = nil
	if #pool > 0 then
		local totalWeight = 0
		for _, def in pool do
			totalWeight += def.Weight
		end
		local roll = rng:NextNumber() * totalWeight
		pick = pool[#pool]
		for _, def in pool do
			roll -= def.Weight
			if roll < 0 then
				pick = def
				break
			end
		end
	end

	rec.Day = day
	rec.Claimed = {}
	rec.Contributors = {}
	rec.Count = 0
	rec.Players = players
	if pick then
		local shared = QuestsConfig.Shared
		local raw = QuestsConfig.DailyTarget(pick, capacity, tier, 0) * shared.TargetScale * (1 + shared.PerExtraPlayer * (players - 1))
		local round = pick.Round or 1
		rec.Id = pick.Id
		rec.Target = math.max(1, math.floor(raw / round + 0.5) * round)
		rec.Reward = math.max(1, math.floor(QuestsConfig.DailyReward(pick, tier) * shared.RewardScale + 0.5))
	else
		rec.Id, rec.Target, rec.Reward = "", 0, 0
	end
	DataService:MarkDesertDirty()
	markSharedDirty()
end

-- Çöl kaydındaki ortak görevi bugüne getirir (gün dönünce yeniler). Çöldeki oyuncu hazırken çağrılır.
local function ensureShared()
	if not sharedActive() then
		return
	end
	local rec = sharedRecord()
	if not rec then
		return
	end
	if not sharedClean then
		sanitizeShared(rec)
		sharedClean = true
	end
	local day = dayNumber()
	if rec.Day ~= day and next(ready) ~= nil then
		-- Sunucunun ilk dakikasında bekle: lobiden birlikte gelenler sırayla girer (oyuncu sayısı kurulurken sabitlenir)
		local first = sharedFirstReady or os.clock()
		sharedFirstReady = first
		if os.clock() - first >= QuestsConfig.Shared.SettleTime then
			generateShared(rec, day)
		end
	end
end

-- Oyuncunun ödülünü verir (günde bir; çöl kaydında Claimed, oyuncu kaydında SharedClaimDay). Yield yok.
local function claimShared(player: Player, rec)
	local key = tostring(player.UserId)
	local data = DataService:GetData(player)
	if rec.Claimed[key] or not data then
		return
	end
	rec.Claimed[key] = true
	DataService:MarkDesertDirty()
	dirty[player] = true
	if data.Quests.SharedClaimDay == rec.Day then
		sharedGain[player] = 0 -- bugün başka çölde zaten aldı
		return
	end
	data.Quests.SharedClaimDay = rec.Day
	sharedGain[player] = rec.Reward
	grant(player, "Shared", rec.Id, rec.Reward)
end

local function completeShared(rec)
	for player in ready do
		claimShared(player, rec)
	end
	markSharedDirty()
end

-- Ortak sayaca ekler. credit: katkı yazılan oyuncular. Hedef dolunca ödüller verilir.
local function sharedAdd(eventName: string, amount: number, credit: { Player })
	if not sharedActive() then
		return
	end
	ensureShared()
	local rec = sharedRecord()
	if not rec or rec.Id == "" or rec.Day ~= dayNumber() or rec.Count >= rec.Target then
		return
	end
	local def = QuestsConfig.DailyById[rec.Id]
	if not def or def.Event ~= eventName then
		return
	end
	local add = math.min(amount, rec.Target - rec.Count)
	if add <= 0 then
		return
	end
	rec.Count += add
	for _, p in credit do
		local key = tostring(p.UserId)
		rec.Contributors[key] = (rec.Contributors[key] or 0) + add
	end
	DataService:MarkDesertDirty()
	markSharedDirty()
	if rec.Count >= rec.Target then
		completeShared(rec)
	end
end

-- Aynı gün sonradan çöle giren katkıcı ödülünü alır.
local function lateClaimShared(player: Player)
	local rec = sharedRecord()
	if
		sharedActive()
		and rec
		and rec.Id ~= ""
		and rec.Day == dayNumber()
		and rec.Count >= rec.Target
		and rec.Contributors[tostring(player.UserId)]
	then
		claimShared(player, rec)
	end
end

local function sharedJson(player: Player): string
	local rec = sharedRecord()
	if not sharedActive() or not rec or rec.Id == "" or rec.Day ~= dayNumber() then
		return ""
	end
	local key = tostring(player.UserId)
	return HttpService:JSONEncode({
		Id = rec.Id,
		Target = rec.Target,
		Count = math.floor(rec.Count),
		Reward = rec.Reward,
		Players = countKeys(rec.Contributors),
		Mine = math.floor(rec.Contributors[key] or 0),
		Done = rec.Count >= rec.Target,
		Claimed = rec.Claimed[key] == true,
		Gain = sharedGain[player] or 0,
	})
end

------------------------------------------------------------------------
-- Olay girişi
------------------------------------------------------------------------

-- Tek giriş noktası: hem hikaye hem günlük. Sadece sunucu servisleri çağırır.
local function onEvent(player: Player, storyName: string?, dailyName: string?, amount: number, extra: any?)
	if not ready[player] or not isFinite(amount) or amount <= 0 then
		return
	end
	local data = DataService:GetData(player)
	if not data then
		return
	end
	if storyName then
		storyEvent(player, data, storyName, amount)
	end
	if dailyName then
		dailyEvent(player, data, dailyName, amount, extra)
		-- G45: bölge bitişi ayrı sayılır (herkese tek sayaç, ZoneCompleted'da)
		if dailyName ~= "ZoneDone" then
			sharedAdd(dailyName, amount, { player })
		end
	end
end

local function evaluateAll()
	for player in ready do
		evaluateStory(player)
	end
end

------------------------------------------------------------------------
-- Yayın
------------------------------------------------------------------------

local function setIfChanged(player: Player, name: string, value: any)
	if player:GetAttribute(name) ~= value then
		player:SetAttribute(name, value)
	end
end

local function publish(player: Player)
	local data = DataService:GetData(player)
	if not data or not ready[player] then
		return
	end
	local story = data.Quests.Story
	local step = QuestsConfig.Story[story.Step]
	local progress, target = 0, 0
	if step then
		progress, target = storyProgress(player, data, step)
		progress = math.clamp(math.floor(progress), 0, target)
	end
	-- G44b: aktif adımın gerçekten verilecek ödülü (Replay sırasında eski adımlar 0)
	local reward = 0
	if step then
		local replaying = story.Replay > 0 and story.Step < story.Replay and not isNewStep(story, step.Id)
		reward = if replaying then 0 else step.Reward
	end
	setIfChanged(player, "QuestReward", reward)
	setIfChanged(player, "QuestStep", story.Step)
	setIfChanged(player, "QuestProgress", progress)
	setIfChanged(player, "QuestTarget", target)
	local list = {}
	for _, e in data.Quests.Daily.List do
		table.insert(list, { Id = e.Id, Target = e.Target, Count = math.floor(e.Count), Reward = e.Reward, Done = e.Done })
	end
	setIfChanged(player, "QuestDaily", HttpService:JSONEncode(list))
	setIfChanged(player, "QuestShared", sharedJson(player)) -- G45
	setIfChanged(player, "QuestResetAt", (data.Quests.Daily.Day + 1) * QuestsConfig.DayLength - timeOffset)
end

------------------------------------------------------------------------
-- Yaşam döngüsü
------------------------------------------------------------------------

-- G44: zincir sürümü değişince eski sıra numarası Id ile yeni yerine taşınır. Oyuncu bir yeni adımın gerisindeyse
-- (yeni adım eski yerinden önce) o yeni adıma döner; aradaki eski adımlar Replay ile ödülsüz geçilir.
-- G44b: genel hâli (StoryHistory). Zaten yapılmış (ödülü alınmış) adımların Id'leri ReplaySkip'e yazılır: eski
-- zincirde oyuncunun gerisindeki adımlar ve süren bir Replay'in henüz geçilmemiş eski adımları.
local function migrateStory(story)
	local ver = if isFinite(story.Ver) then story.Ver else 1
	if ver >= QuestsConfig.StoryVersion then
		return
	end
	story.Ver = QuestsConfig.StoryVersion
	local list = QuestsConfig.StoryHistory[ver]
	local old = story.Step
	if old <= 0 or not list then
		story.Replay = 0
		story.ReplaySkip = nil
		return -- henüz sisteme girmedi: catch-up yeni zincirle yapılır
	end
	-- zaten ödüllendirilmiş adımlar
	local skip: { string } = {}
	local function add(id: string)
		if not table.find(skip, id) then
			table.insert(skip, id)
		end
	end
	for k = 1, math.min(old - 1, #list) do
		add(list[k])
	end
	if story.Replay > 0 then
		-- süren Replay: eski zincirde oyuncunun önündeki, ödülsüz geçilecek adımlar
		for k = math.max(old, 1), math.min(story.Replay - 1, #list) do
			if not isNewStep(story, list[k]) then
				add(list[k])
			end
		end
	end
	-- yeni zincirde ilk yapılmamış adım ve son yapılmış adımın arkası
	local first, last = nil, 0
	for k, step in QuestsConfig.Story do
		if table.find(skip, step.Id) then
			last = k
		elseif first == nil then
			first = k
		end
	end
	first = first or (STORY_COUNT + 1)
	local mapped = if old <= #list then STORY_INDEX[list[old]] else nil
	if mapped ~= first then
		story.Count = 0 -- başka adıma geçti: eski adımın sayacı taşınmaz
	end
	story.Step = first
	if last + 1 > first then
		story.Replay = last + 1
		story.ReplaySkip = skip
	else
		story.Replay = 0
		story.ReplaySkip = nil
	end
end

local function sanitizeStory(data)
	local story = data.Quests.Story
	if not isFinite(story.Step) then
		story.Step = 0
	end
	if not isFinite(story.Replay) or story.Replay < 0 then
		story.Replay = 0
	end
	if story.ReplaySkip ~= nil then
		-- sadece Id dizisi (kayıttan gelir)
		local clean = {}
		if type(story.ReplaySkip) == "table" then
			for _, id in story.ReplaySkip do
				if type(id) == "string" and QuestsConfig.StoryById[id] then
					table.insert(clean, id)
				end
			end
		end
		story.ReplaySkip = clean
	end
	story.Step = math.clamp(math.floor(story.Step), 0, STORY_COUNT + 1)
	if not isFinite(story.Count) or story.Count < 0 then
		story.Count = 0
	end
	migrateStory(story)
	story.Replay = math.clamp(math.floor(story.Replay), 0, STORY_COUNT + 1)
end

local setting: { [Player]: boolean } = {}

local function setupPlayer(player: Player, data)
	if ready[player] or setting[player] then
		return
	end
	setting[player] = true
	sanitizeStory(data)
	sanitizeDaily(data)
	-- Bölge ve yapı adımları çöle bakar: çöl yüklenmeden catch-up ve günlük seçim yapılmaz.
	while not desertLoaded() and player.Parent == Players do
		task.wait(0.5)
	end
	setting[player] = nil
	if player.Parent ~= Players or DataService:GetData(player) ~= data then
		return
	end
	catchUpStory(player, data)
	ensureDaily(player, data)
	ready[player] = true
	rideState[player] = { Pos = nil, Acc = 0 }
	ensureShared() -- G45
	lateClaimShared(player)
	if sharedFirstReady then
		-- bekleme süresi dolunca görev kurulsun (döngüyü beklemeden)
		task.delay(math.max(0, QuestsConfig.Shared.SettleTime - (os.clock() - sharedFirstReady)) + 0.1, ensureShared)
	end
	evaluateStory(player)
	publish(player)
	dirty[player] = nil
end

local function getRootPosition(player: Player): Vector3?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position
	end
	return nil
end

-- G44: "See the desert come alive" adımı. Oyuncu sıradaki halkanın (Count + 1) tamamlanmış bir bölgesindeyse ilerler.
local function sampleTour()
	for player in ready do
		local data = DataService:GetData(player)
		local story = data and data.Quests.Story
		local step = story and QuestsConfig.Story[story.Step]
		if step and step.Goal.Type == "Event" and step.Goal.Event == "Tour" then
			local pos = getRootPosition(player)
			local zone = pos and ZoneService:GetZoneAt(pos)
			local def = zone and ZonesConfig.ById[zone:GetAttribute("ZoneId")]
			if def and zone:GetAttribute("Completed") == true and def.Ring == story.Count + 1 then
				onEvent(player, "Tour", nil, 1)
			end
		end
	end
end

-- Deve yolu: binmişken yatay yol, ışınlanma sıçramaları sayılmaz.
local function sampleRides()
	for player, st in rideState do
		local data = DataService:GetData(player)
		if data and player:GetAttribute("Mounted") == true and hasDailyEvent(data, "RideStuds") then
			local pos = getRootPosition(player)
			if pos and st.Pos then
				local d = Vector3.new(pos.X - st.Pos.X, 0, pos.Z - st.Pos.Z).Magnitude
				if d <= QuestsConfig.RideMaxStep then
					st.Acc += d
				end
			end
			st.Pos = pos
			if st.Acc >= 1 then
				local whole = math.floor(st.Acc)
				st.Acc -= whole
				onEvent(player, nil, "RideStuds", whole)
			end
		else
			st.Pos = nil
		end
	end
end

function QuestService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	ZoneService = require(script.Parent:WaitForChild("ZoneService"))
	StructureService = require(script.Parent:WaitForChild("StructureService"))
	ShopService = require(script.Parent:WaitForChild("ShopService"))
	WaterService = require(script.Parent:WaitForChild("WaterService"))
	PipeService = require(script.Parent:WaitForChild("PipeService"))
	SessionService = require(script.Parent:WaitForChild("SessionService"))
end

function QuestService:Start()
	DataService.ProfileLoaded:Connect(function(player, data)
		setupPlayer(player, data)
	end)
	for _, player in Players:GetPlayers() do
		local data = DataService:GetData(player)
		if data then
			task.spawn(setupPlayer, player, data)
		end
	end
	Players.PlayerRemoving:Connect(function(player)
		ready[player] = nil
		dirty[player] = nil
		rideState[player] = nil
		sharedGain[player] = nil
	end)

	-- Olaylar (hepsi sunucu kaynaklı)
	WaterService.Filled:Connect(function(player, atCanal)
		onEvent(player, "Fill", "Fill", 1)
		if atCanal then
			onEvent(player, nil, "CanalFill", 1)
		end
	end)
	WaterService.Poured:Connect(function(player, charged, zoneId)
		onEvent(player, nil, "Pour", charged)
		onEvent(player, nil, "PourZone", 1, zoneId)
		evaluateStory(player) -- TotalPoured adımı
	end)
	DataService.LeavesAwarded:Connect(function(player, whole)
		onEvent(player, nil, "Earn", whole)
	end)
	ShopService.Purchased:Connect(function(player)
		onEvent(player, nil, "Buy", 1)
		evaluateStory(player)
	end)
	StructureService.PlayerBuilt:Connect(function(player)
		onEvent(player, nil, "Build", 1)
		evaluateStory(player)
	end)
	StructureService.StructureRemoved:Connect(evaluateAll)
	PipeService.NetworkChanged:Connect(evaluateAll)
	ZoneService.ZoneCompleted:Connect(function()
		-- Bölge bitince o an çöldeki herkes "yardım etti" sayılır (bonus da herkese gider)
		local present = {}
		for player in ready do
			onEvent(player, nil, "ZoneDone", 1)
			table.insert(present, player)
		end
		sharedAdd("ZoneDone", 1, present) -- G45: çöl için bir bölge (katkı: o an çöldekiler)
		evaluateAll()
	end)

	-- Deveye binme (Mounted attribute'unu MountService yazar; istemci yazamaz)
	local function watchMount(player: Player)
		player:GetAttributeChangedSignal("Mounted"):Connect(function()
			if player:GetAttribute("Mounted") == true then
				onEvent(player, "Ride", nil, 1)
			end
		end)
	end
	-- G44: hortum takıldı
	WaterService.HoseAttached:Connect(function(player)
		onEvent(player, "Hose", nil, 1)
	end)
	Players.PlayerAdded:Connect(watchMount)
	for _, player in Players:GetPlayers() do
		watchMount(player)
	end

	-- Seyrek yayın
	task.spawn(function()
		while true do
			task.wait(PUBLISH_INTERVAL)
			for player in dirty do
				dirty[player] = nil
				publish(player)
			end
		end
	end)

	-- Deve yolu örnekleme
	task.spawn(function()
		while true do
			task.wait(QuestsConfig.RideSampleInterval)
			sampleRides()
			sampleTour()
		end
	end)

	-- Oyun süresi ve gün dönümü
	task.spawn(function()
		local minuteAcc = 0
		while true do
			task.wait(DAY_CHECK_INTERVAL)
			minuteAcc += DAY_CHECK_INTERVAL
			local minute = minuteAcc >= MINUTE
			if minute then
				minuteAcc -= MINUTE
			end
			for player in ready do
				local data = DataService:GetData(player)
				if data then
					if minute then
						onEvent(player, nil, "Minute", 1)
					end
					ensureDaily(player, data)
				end
			end
			ensureShared() -- G45: gün dönümü
			for player in ready do
				lateClaimShared(player) -- görev bitmişken geri dönen katkıcı
			end
			local active = sharedActive()
			if active ~= sharedWasActive then
				sharedWasActive = active
				markSharedDirty() -- salt okunur olma / açılma
			end
		end
	end)
end

-- Test yardımcıları (sadece sunucu kodu çağırabilir; remote yok) ------------------

-- Gün değişimini denemek için saati öne alır (sn). 0 = gerçek saat.
function QuestService:SetTimeOffset(seconds: number)
	timeOffset = if isFinite(seconds) then seconds else 0
	for player in ready do
		local data = DataService:GetData(player)
		if data then
			ensureDaily(player, data)
			dirty[player] = true
		end
	end
	ensureShared()
	markSharedDirty()
end

-- G48: UTC gün numarası ve sonraki gün sınırı (unix sn, gerçek saat). DailyLoginService aynı gün hesabını kullanır.
function QuestService:GetDay(): number
	return dayNumber()
end

function QuestService:GetDayEndsAt(day: number): number
	return (day + 1) * QuestsConfig.DayLength - timeOffset
end

function QuestService:IsReady(player: Player): boolean
	return ready[player] == true
end

-- Kopya testi (G40): ilk giriş atlamasını verilen veri kopyası üzerinde çalıştırır, hiçbir şey kaydetmez.
-- deps: { ZoneService, StructureService, DataService } sahte bağımlılıklar (Edit'te gerçek servisler çalışmaz).
-- Dönüş: atlamadan sonraki adım ve ilk 3 günlük görev.
function QuestService:PreviewCatchUp(fakePlayer: any, data: any, deps: any)
	local saved = { DataService, ZoneService, StructureService }
	DataService, ZoneService, StructureService = deps.DataService, deps.ZoneService, deps.StructureService
	previewing = true
	local ok, result = pcall(function()
		sanitizeStory(data)
		sanitizeDaily(data)
		catchUpStory(fakePlayer, data)
		generateDaily(fakePlayer, data, dayNumber())
		return { Step = data.Quests.Story.Step, Daily = data.Quests.Daily.List }
	end)
	DataService, ZoneService, StructureService = saved[1], saved[2], saved[3]
	previewing = false
	dirty[fakePlayer] = nil
	if not ok then
		error(result)
	end
	return result
end

return QuestService
