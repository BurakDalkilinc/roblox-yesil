-- DataService: oyuncu ve çöl verisini yükler/kaydeder (PLAN.md 5.4).
-- Oturum kilidi verinin içinde `_lock = { JobId, Time }` olarak tutulur ve hep UpdateAsync ile yazılır.
-- Place yayınlanmamışsa ya da Studio API erişimi kapalıysa bellek içi (mock) depo kullanılır.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")
local GameConfig = require(Config:WaitForChild("GameConfig"))
local LobbyConfig = require(Config:WaitForChild("LobbyConfig"))
local Signal = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("Signal"))
local ZonesConfig = require(Config:WaitForChild("ZonesConfig"))
local UpgradesConfig = require(Config:WaitForChild("UpgradesConfig"))
local MountsConfig = require(Config:WaitForChild("MountsConfig"))
local HoseConfig = require(Config:WaitForChild("HoseConfig"))
local DroneConfig = require(Config:WaitForChild("DroneConfig"))
local CellCodec = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("CellCodec"))
local BoostService = require(script.Parent:WaitForChild("BoostService")) -- G41: Leaves çarpanı

-- Teknik sabitler (denge sayısı değil)
local PLAYER_STORE_NAME = "PlayerData_v1"
local DESERT_STORE_NAME = "DesertData_v1"
local PLAYER_DATA_VERSION = 1
local DESERT_DATA_VERSION = 4 -- G10: bölge kaydına karo verisi (Tiles); G19: yapılar serbest yerleşimli; G39: 2 stud hücre (Cells)
local LOCK_TIMEOUT = 300 -- sn; bu süreden eski kilit sahipsiz sayılır
local LOCK_RETRY_DELAY = 5 -- sn
local LOCK_RETRY_COUNT = 4 -- ilk denemeden sonra; toplam ~20 sn
local CALL_ATTEMPTS = 3
local SHUTDOWN_BUDGET = 25 -- sn
local DESERT_WAIT_TIMEOUT = 30 -- sn; oyuncu profili çölün WorldId'sini bekler

local KICK_LOCKED = "Your data is still open in another server. Please rejoin in a few seconds."
local KICK_LOAD_FAILED = "We could not load your data. Please rejoin."

-- Studio'da game.JobId boş olduğu için yedek olarak GUID kullanılır.
local SESSION_ID = if game.JobId ~= "" then game.JobId else "studio-" .. HttpService:GenerateGUID(false)

------------------------------------------------------------------------
-- Küçük yardımcılar
------------------------------------------------------------------------


local function deepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in value do
		copy[k] = deepCopy(v)
	end
	return copy
end

local function isArray(t)
	return type(t) == "table" and (#t > 0 or next(t) == nil)
end

-- Eksik alanları varsayılanla doldurur; tipi yanlış olan alanı varsayılanla değiştirir.
local function reconcile(data, template)
	for key, default in template do
		local current = data[key]
		if current == nil or type(current) ~= type(default) then
			data[key] = deepCopy(default)
		elseif type(default) == "table" and not isArray(default) then
			reconcile(current, default)
		end
	end
	return data
end

local function isValidAmount(amount)
	return type(amount) == "number" and amount == amount and amount >= 0 and amount < math.huge
end

local function playerTemplate()
	local upgrades = {}
	for _, u in UpgradesConfig.List do
		upgrades[u.Id] = 0
	end
	local mounts = {}
	for _, m in MountsConfig.List do
		mounts[m.Id] = 0
	end
	return {
		Version = PLAYER_DATA_VERSION,
		Leaves = 0,
		LeafFraction = 0, -- G11: Leaf Bonus'tan biriken kesir (0 <= x < 1), kayda girer
		OwnedContainers = { GameConfig.StartingContainer },
		Upgrades = upgrades,
		Mounts = mounts, -- G21: { Camel = seviye }, 0 = yok. reconcile ekler, Version artmaz
		Hose = 0, -- G44: hortum seviyesi, 0 = yok. reconcile ekler, Version artmaz
		Drones = {}, -- G47: { { Level, ZoneId } } dronlar (ZoneId 0 = boşta). reconcile ekler, Version artmaz
		Stats = { TotalPoured = 0 },
		-- G48: günlük giriş ödülü. Day = son alınan seri günü (0 = hiç, 1..7), LastClaimDay = ödülün alındığı son UTC gün
		-- numarası (QuestService gün hesabı). DailyLoginService yazar. reconcile ekler, Version artmaz.
		Login = { Day = 0, LastClaimDay = 0 },
		-- G49: kap ve deve görünümleri. Owned = { [Id] = true } (varsayılanlar yazılmaz), Container / Camel = kuşanılan Id ("" = Classic).
		-- SkinService doğrular. reconcile ekler, Version artmaz.
		Skins = { Owned = {}, Container = "", Camel = "" },
		-- G40: görevler. Story.Step 0 = sisteme henüz girmedi (QuestService ilk girişte yapılmış adımları atlar).
		-- Daily.List = { { Id, Target, Count, Reward, Done } }. reconcile ekler, Version artmaz.
		-- G44: Story.Ver = zincir sürümü (eski kayıtta yok -> 1, QuestService taşır), Story.Replay = bu adım numarasına kadar
		-- eski (zaten yapılmış) adımlar ödülsüz geçilir (0 = yok). G44b: Story.ReplaySkip = o adımların Id'leri
		-- (QuestService yazar, Replay yoksa nil).
		Quests = { Story = { Step = 0, Count = 0, Ver = 1, Replay = 0 }, Daily = { Day = 0, List = {} }, SharedClaimDay = 0 }, -- G45: SharedClaimDay = ortak görev ödülünü aldığı son gün (reconcile ekler)
		RedeemedCodes = {}, -- Kullanılan hediye kodları ({ [CODE] = true }); reconcile ekler, Version artmaz
	}
end

local function desertTemplate()
	local zones = {}
	for _, zone in ZonesConfig.List do
		-- Cells (G39): hücre başına 1 bayt doluluk, base64url (CellCodec). Boş = hücre verisi yok.
		zones[tostring(zone.Id)] = { Progress = 0, Completed = false, Cells = "" }
	end
	return {
		Version = DESERT_DATA_VERSION,
		WorldId = "", -- Her dünya kaydına özel kimlik; slot silinip yeniden kurulunca yeni WorldId üretilir
		UpdatedAt = 0, -- Son kayıt zamanı (lobi slot özeti için)
		Zones = zones,
		Structures = {},
		-- G20: { [Id] = { AX, AZ, BX, BZ, OwnerUserId, Spent } }. Eski kayıtlara reconcile ekler, Version artmaz.
		Pipes = {},
		-- G45: ortak günlük görev. { Day, Id, Target, Count, Reward, Players, Claimed = { ["<UserId>"] = true },
		-- Contributors = { ["<UserId>"] = katkı } }. Id "" = görev yok. Eski kayıtlara reconcile ekler, Version artmaz.
		SharedQuest = { Day = 0, Id = "", Target = 0, Count = 0, Reward = 0, Players = 1, Claimed = {}, Contributors = {} },
	}
end

-- Sürüm yükseltmeleri burada yapılır (data.Version < version).
local function migratePlayer(data)
	if type(data.Version) ~= "number" or data.Version < PLAYER_DATA_VERSION then
		data.Version = PLAYER_DATA_VERSION
	end
	return data
end

local function migrateDesert(data)
	local version = if type(data.Version) == "number" then data.Version else 1
	if version < 2 and type(data.Zones) == "table" then
		-- v1 -> v2: bölgelerde karo verisi yok. Boş Tiles bırakılır; ZoneService yüklerken
		-- Progress kadar suyu bölge merkezinden dışa dağıtır (karo geometrisi orada).
		for _, zone in data.Zones do
			if type(zone) == "table" then
				zone.Tiles = ""
			end
		end
	end
	if version < 3 then
		-- v2 -> v3 (G19): yapılar yuvaya bağlıydı ({ [SlotId] = { Kind, Level } }), artık serbest yerleşimli
		-- ({ [Id] = { Kind, Level, X, Z, Yaw, OwnerUserId, Spent } }). Oyun yayınlanmadığı için eski yuva
		-- kayıtları sessizce atılır (sadece test verisi). Bölgeler aynı kalır.
		data.Structures = {}
	end
	if version < 4 and type(data.Zones) == "table" then
		-- v3 -> v4 (G39): karo (4 stud, 2 karakter/karo) metni hücrelere (2 stud, 1 bayt/hücre) çevrilir.
		-- Her karonun oranı içindeki 4 hücreye aynen yazılır, Progress değişmez (kayıpsız). Bozuk / boş metin
		-- "" olur; ZoneService yüklerken Progress kadar suyu yine dağıtır (normalize).
		for _, zone in data.Zones do
			if type(zone) == "table" then
				local cells = CellCodec.TilesV3ToCells(zone.Tiles)
				zone.Cells = if cells and zone.Completed ~= true then CellCodec.EncodeSave(cells) else ""
				zone.Tiles = nil
			end
		end
	end
	data.Version = math.max(version, DESERT_DATA_VERSION)
	return data
end

local function preparePlayerData(raw)
	local data = if type(raw) == "table" then raw else {}
	data._lock = nil
	migratePlayer(data)
	reconcile(data, playerTemplate())
	if not isValidAmount(data.Leaves) then
		data.Leaves = 0
	end
	data.Leaves = math.floor(data.Leaves)
	if not isValidAmount(data.LeafFraction) or data.LeafFraction >= 1 then
		data.LeafFraction = 0
	end
	-- Geliştirme seviyeleri: bozuk değer 0, fazla değer MaxLevel; bilinmeyen anahtarlar silinir
	for id in data.Upgrades do
		if not UpgradesConfig.ById[id] then
			data.Upgrades[id] = nil
		end
	end
	for _, u in UpgradesConfig.List do
		data.Upgrades[u.Id] = UpgradesConfig.ClampLevel(u.Id, data.Upgrades[u.Id])
	end
	-- Binek seviyeleri (G21): bozuk değer 0, fazla değer MaxLevel; bilinmeyen anahtarlar silinir
	for id in data.Mounts do
		if not MountsConfig.ById[id] then
			data.Mounts[id] = nil
		end
	end
	for _, m in MountsConfig.List do
		data.Mounts[m.Id] = MountsConfig.ClampLevel(m.Id, data.Mounts[m.Id])
	end
	data.Hose = HoseConfig.ClampLevel(data.Hose) -- G44
	-- G47: dron kayıtları. Bozuk giriş atılır, seviye kısılır, sayı MaxCount ile sınırlanır, ZoneId tam sayıya çevrilir.
	local drones = {}
	for _, entry in data.Drones do
		if type(entry) == "table" and #drones < DroneConfig.MaxCount then
			local level = DroneConfig.ClampLevel(entry.Level)
			if level >= 1 then
				local zoneId = entry.ZoneId
				if type(zoneId) ~= "number" or zoneId ~= zoneId or not ZonesConfig.ById[math.floor(zoneId)] then
					zoneId = 0
				end
				table.insert(drones, { Level = level, ZoneId = math.floor(zoneId) })
			end
		end
	end
	data.Drones = drones
	if not table.find(data.OwnedContainers, GameConfig.StartingContainer) then
		table.insert(data.OwnedContainers, 1, GameConfig.StartingContainer)
	end
	return data
end

local function clampSlot(slot): number
	if
		type(slot) == "number"
		and slot == slot
		and slot == math.floor(slot)
		and slot >= 1
		and slot <= LobbyConfig.MaxSaveSlots
	then
		return slot
	end
	return 1
end

-- 16 hex karakterli benzersiz dünya kimliği (DataStore anahtar sınırı 50 karakter: wp_<16>_<UserId> <= 32)
local function generateWorldId(): string
	return string.sub(string.gsub(HttpService:GenerateGUID(false), "-", ""), 1, 16)
end

local function prepareDesertData(raw, hostUserId, slot, readOnly)
	local data = if type(raw) == "table" then raw else {}
	data._lock = nil
	migrateDesert(data)
	reconcile(data, desertTemplate())
	local generated = false
	if type(data.WorldId) ~= "string" or #data.WorldId < 8 then
		if readOnly then
			data.WorldId = "ro_" .. tostring(hostUserId) .. "_s" .. tostring(slot)
		else
			data.WorldId = generateWorldId()
			generated = true
		end
	end
	return data, generated
end

------------------------------------------------------------------------
-- Depo katmanı (gerçek veya mock)
------------------------------------------------------------------------

local function newMockStore()
	local entries = {}
	local store = {}
	function store:GetAsync(key)
		return deepCopy(entries[key])
	end
	function store:UpdateAsync(key, transform)
		local result = transform(deepCopy(entries[key]))
		if result ~= nil then
			entries[key] = deepCopy(result)
		end
		return deepCopy(result)
	end
	return store
end

local usingMock = false
local realConfirmed = false
local stores = {} -- [ad] = gerçek depo
local mockStores = {} -- [ad] = mock depo

local function switchToMock()
	if not usingMock then
		usingMock = true
		warn("[DataService] MOCK depo kullanılıyor, veri kalıcı değil")
	end
end

local function getStore(name)
	if usingMock then
		mockStores[name] = mockStores[name] or newMockStore()
		return mockStores[name]
	end
	if not stores[name] then
		local ok, store = pcall(function()
			return DataStoreService:GetDataStore(name)
		end)
		if not ok then
			switchToMock()
			return getStore(name)
		end
		stores[name] = store
	end
	return stores[name]
end

local function isNoAccessError(err)
	local msg = tostring(err)
	return msg:find("StudioAccessToApisNotAllowed") ~= nil
		or msg:find("publish") ~= nil
		or msg:find("API Services") ~= nil
		or msg:find("403") ~= nil
end

-- Bir depo çağrısını pcall + üstel geri çekilmeyle en fazla CALL_ATTEMPTS kez dener.
-- fn(store) tam durumu yazdığı için tekrar çalıştırmak güvenlidir.
local function callStore(storeName, fn)
	local lastErr
	for attempt = 1, CALL_ATTEMPTS do
		local ok, result = pcall(fn, getStore(storeName))
		if ok then
			if not usingMock then
				realConfirmed = true
			end
			return true, result
		end
		lastErr = result
		if not usingMock and not realConfirmed and isNoAccessError(result) then
			-- İlk çağrıda erişim yok: mock'a geç ve hemen tekrar dene.
			switchToMock()
			local okMock, mockResult = pcall(fn, getStore(storeName))
			if okMock then
				return true, mockResult
			end
			lastErr = mockResult
		end
		if attempt < CALL_ATTEMPTS then
			task.wait(2 ^ attempt + math.random())
		end
	end
	warn("[DataService] depo çağrısı başarısız:", storeName, lastErr)
	return false, lastErr
end

-- Anahtarı bu sunucu adına kilitler. Dönüş: "ok", veri | "locked" | "error"
local function claimKey(storeName, key, userIds)
	for attempt = 0, LOCK_RETRY_COUNT do
		local status, loaded
		local ok = callStore(storeName, function(store)
			return store:UpdateAsync(key, function(old)
				status, loaded = nil, nil -- geri çağırma birden fazla kez çalışabilir
				local record = if type(old) == "table" then old else {}
				local lock = record._lock
				if
					type(lock) == "table"
					and lock.JobId ~= SESSION_ID
					and type(lock.Time) == "number"
					and os.time() - lock.Time < LOCK_TIMEOUT
				then
					status = "locked"
					return nil -- yazmayı iptal et
				end
				loaded = deepCopy(record)
				record._lock = { JobId = SESSION_ID, Time = os.time() }
				status = "ok"
				return record, userIds
			end)
		end)
		if not ok then
			return "error"
		end
		if status == "ok" then
			return "ok", loaded
		end
		if attempt < LOCK_RETRY_COUNT then
			task.wait(LOCK_RETRY_DELAY)
		end
	end
	return "locked"
end

-- Veriyi kilit hala bizdeyse yazar. Dönüş: "ok" | "lost" | "error"
local function writeKey(storeName, key, snapshot, release, userIds)
	local status
	local ok = callStore(storeName, function(store)
		return store:UpdateAsync(key, function(old)
			status = nil
			local lock = type(old) == "table" and old._lock
			if type(lock) ~= "table" or lock.JobId ~= SESSION_ID then
				status = "lost"
				return nil -- sahipliği kaybettik: eski veriyi asla yazma
			end
			snapshot._lock = if release then nil else { JobId = SESSION_ID, Time = os.time() }
			status = "ok"
			return snapshot, userIds
		end)
	end)
	if not ok then
		return "error"
	end
	return status or "error"
end

-- Aynı profil için kayıtları sıraya sokar.
local function exclusive(holder, fn)
	while holder.Saving do
		task.wait()
	end
	holder.Saving = true
	local ok, result = pcall(fn)
	holder.Saving = false
	if not ok then
		warn("[DataService]", result)
		return nil
	end
	return result
end

------------------------------------------------------------------------
-- Servis
------------------------------------------------------------------------

local DataService = {}
DataService.ProfileLoaded = Signal.new()
DataService.LeavesAwarded = Signal.new() -- G40: (player, whole) kazanılan Leaves (AwardLeaves; iade ve görev ödülü değil)

local profiles = {} -- [Player] = { Data, Dirty, LastSave, Saving, Released }
local loading = {} -- [Player] = true
local desert = nil -- { HostUserId, Data, Dirty, ReadOnly, LastSave, Saving, Released }

local function worldPlayerKey(worldId: string, userId: number)
	return "wp_" .. worldId .. "_" .. tostring(userId)
end

-- Slot 1 eski "desert_<hostUserId>" anahtarını korur (geriye uyumlu); Slot 2..3 "_s2", "_s3" kullanır.
local function desertKey(hostUserId: number, slot: number?)
	local safeSlot = clampSlot(slot)
	if safeSlot == 1 then
		return "desert_" .. tostring(hostUserId)
	end
	return "desert_" .. tostring(hostUserId) .. "_s" .. tostring(safeSlot)
end

local function updateLeavesDisplay(player, leaves)
	player:SetAttribute("Leaves", leaves)
	local stats = player:FindFirstChild("leaderstats")
	local value = stats and stats:FindFirstChild("Leaves")
	if value then
		value.Value = leaves
	end
end

-- Sahip olunan kapları istemciye virgüllü liste olarak bildirir ("Spoon,Cup").
local function publishOwned(player, data)
	player:SetAttribute("OwnedContainers", table.concat(data.OwnedContainers, ","))
end

-- Geliştirme seviyelerini Player attribute'una yazar ("UpgradeWalkSpeed" vb.).
local function publishUpgrades(player, data)
	for _, u in UpgradesConfig.List do
		player:SetAttribute(UpgradesConfig.AttributeName(u.Id), data.Upgrades[u.Id])
	end
end

-- Binek seviyelerini Player attribute'una yazar ("MountCamel").
local function publishMounts(player, data)
	for _, m in MountsConfig.List do
		player:SetAttribute(MountsConfig.AttributeName(m.Id), data.Mounts[m.Id])
	end
end

local function savePlayer(userId, profile, release)
	return exclusive(profile, function()
		if profile.Released then
			return "released"
		end
		local wasDirty = profile.Dirty
		profile.Dirty = false
		local snapshot = deepCopy(profile.Data)
		local status = writeKey(PLAYER_STORE_NAME, profile.Key, snapshot, release, { userId })
		if status == "ok" then
			profile.LastSave = os.time()
			if release then
				profile.Released = true
			end
		elseif status == "lost" then
			warn("[DataService] oyuncu kilidi kayboldu, kayıt durduruldu:", userId)
			profile.Released = true
		else
			profile.Dirty = profile.Dirty or wasDirty
		end
		return status
	end)
end

local function onPlayerAdded(player)
	if profiles[player] or loading[player] then
		return
	end
	loading[player] = true
	local userId = player.UserId

	-- Oyuncu kaydı dünyaya özeldir: önce SessionService'in çölü yükleyip WorldId'yi belirlemesini bekle.
	local deadline = os.clock() + DESERT_WAIT_TIMEOUT
	while (not desert or desert.Loading or not desert.WorldId) and player.Parent == Players do
		if os.clock() >= deadline then
			loading[player] = nil
			player:Kick(KICK_LOAD_FAILED)
			return
		end
		task.wait(0.05)
	end
	if player.Parent ~= Players then
		loading[player] = nil
		return
	end

	local worldId = desert.WorldId
	local key = worldPlayerKey(worldId, userId)
	local status, raw = claimKey(PLAYER_STORE_NAME, key, { userId })
	loading[player] = nil

	if status == "locked" then
		player:Kick(KICK_LOCKED)
		return
	elseif status ~= "ok" then
		-- Yükleme hatası yeni oyuncu sayılmaz; varsayılan veri gerçek verinin üzerine yazılmasın.
		player:Kick(KICK_LOAD_FAILED)
		return
	end

	local profile = {
		Key = key,
		WorldId = worldId,
		Data = preparePlayerData(raw),
		Dirty = false,
		LastSave = os.time(),
		Saving = false,
		Released = false,
	}

	if player.Parent ~= Players then
		-- Yükleme sürerken çıktı: kilidi hemen bırak.
		savePlayer(userId, profile, true)
		return
	end

	profiles[player] = profile

	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"
	local leavesValue = Instance.new("IntValue")
	leavesValue.Name = "Leaves"
	leavesValue.Value = profile.Data.Leaves
	leavesValue.Parent = leaderstats
	leaderstats.Parent = player

	player:SetAttribute("WorldId", worldId)
	player:SetAttribute("Leaves", profile.Data.Leaves)
	player:SetAttribute("TotalPoured", profile.Data.Stats.TotalPoured)
	publishOwned(player, profile.Data)
	publishUpgrades(player, profile.Data)
	publishMounts(player, profile.Data)
	player:SetAttribute(HoseConfig.AttributeName, profile.Data.Hose) -- G44
	player:SetAttribute(DroneConfig.AttributeName, DroneConfig.FormatLevels(DataService:GetDroneLevels(player))) -- G47
	player:SetAttribute("DataLoaded", true)
	DataService.ProfileLoaded:Fire(player, profile.Data)
end

local function onPlayerRemoving(player)
	local profile = profiles[player]
	if not profile then
		return
	end
	local userId = player.UserId -- yield'den önce oku
	savePlayer(userId, profile, true)
	if profiles[player] == profile then
		profiles[player] = nil
	end
end

-- Arayuz -----------------------------------------------------------------

function DataService:GetData(player)
	local profile = profiles[player]
	return profile and profile.Data or nil
end

function DataService:WaitForData(player)
	while true do
		local profile = profiles[player]
		if profile then
			return profile.Data
		end
		if player.Parent ~= Players then
			return nil
		end
		task.wait(0.1)
	end
end

function DataService:MarkDirty(player)
	local profile = profiles[player]
	if profile then
		profile.Dirty = true
	end
end

function DataService:AddLeaves(player, amount)
	local profile = profiles[player]
	if not profile or not isValidAmount(amount) then
		return false
	end
	amount = math.floor(amount)
	if amount == 0 then
		return true
	end
	profile.Data.Leaves += amount
	profile.Dirty = true
	updateLeavesDisplay(player, profile.Data.Leaves)
	return true
end

-- Oyuncunun KAZANDIĞI Leaves için tek yol (döküm, bölge bonusu): Leaf Bonus çarpanı uygulanır.
-- Kesirli kısım LeafFraction'da birikir, kaybolmaz. Dönüş: eklenen tam Leaves miktarı.
-- G41: ayrıca BoostService çarpanı uygulanır (yağmur 2x).
function DataService:AwardLeaves(player, amount)
	local profile = profiles[player]
	if not profile or not isValidAmount(amount) then
		return 0
	end
	local level = profile.Data.Upgrades.LeafBonus
	-- G41: BoostService çarpanı (yağmur, ileride Robux paketi) Leaf Bonus ile çarpılır. Görev ödülü ve iadeler buradan geçmez.
	local boost = BoostService:GetLeavesMultiplier(player)
	local whole, fraction = UpgradesConfig.ApplyLeafBonus(math.floor(amount) * boost, level, profile.Data.LeafFraction)
	profile.Data.LeafFraction = fraction
	profile.Dirty = true
	if whole > 0 then
		DataService:AddLeaves(player, whole)
		DataService.LeavesAwarded:Fire(player, whole)
	end
	return whole
end

function DataService:GetUpgradeLevel(player, upgradeId)
	local profile = profiles[player]
	if not profile then
		return 0
	end
	return UpgradesConfig.ClampLevel(upgradeId, profile.Data.Upgrades[upgradeId])
end

-- Seviyeyi yazar ve attribute'u günceller (ShopService çağırır; fiyat/sınır kontrolü orada).
function DataService:SetUpgradeLevel(player, upgradeId, level)
	local profile = profiles[player]
	if not profile or not UpgradesConfig.ById[upgradeId] then
		return false
	end
	level = UpgradesConfig.ClampLevel(upgradeId, level)
	profile.Data.Upgrades[upgradeId] = level
	profile.Dirty = true
	player:SetAttribute(UpgradesConfig.AttributeName(upgradeId), level)
	return true
end

function DataService:GetMountLevel(player, mountId)
	local profile = profiles[player]
	if not profile then
		return 0
	end
	return MountsConfig.ClampLevel(mountId, profile.Data.Mounts[mountId])
end

-- Binek seviyesini yazar ve attribute'u günceller (ShopService çağırır; fiyat/sınır kontrolü orada).
function DataService:SetMountLevel(player, mountId, level)
	local profile = profiles[player]
	if not profile or not MountsConfig.ById[mountId] then
		return false
	end
	level = MountsConfig.ClampLevel(mountId, level)
	profile.Data.Mounts[mountId] = level
	profile.Dirty = true
	player:SetAttribute(MountsConfig.AttributeName(mountId), level)
	return true
end

-- G44: hortum seviyesi.
function DataService:GetHoseLevel(player)
	local profile = profiles[player]
	if not profile then
		return 0
	end
	return HoseConfig.ClampLevel(profile.Data.Hose)
end

-- Hortum seviyesini yazar ve attribute'u günceller (ShopService çağırır; fiyat/sınır kontrolü orada).
function DataService:SetHoseLevel(player, level)
	local profile = profiles[player]
	if not profile then
		return false
	end
	level = HoseConfig.ClampLevel(level)
	profile.Data.Hose = level
	profile.Dirty = true
	player:SetAttribute(HoseConfig.AttributeName, level)
	return true
end

-- G47: dronlar. Kayıt = data.Drones = { { Level, ZoneId } }. Attribute "DroneLevels" seviyeleri virgüllü metin olarak yayınlar.
function DataService:GetDrones(player)
	local profile = profiles[player]
	return profile and profile.Data.Drones or nil
end

function DataService:GetDroneLevels(player)
	local levels = {}
	local drones = DataService:GetDrones(player)
	if drones then
		for _, entry in drones do
			table.insert(levels, entry.Level)
		end
	end
	return levels
end

local function publishDrones(player)
	player:SetAttribute(DroneConfig.AttributeName, DroneConfig.FormatLevels(DataService:GetDroneLevels(player)))
end

-- Yeni dron ekler (ShopService çağırır; fiyat ve sayı kontrolü orada). Dönüş: yeni dronun sırası ya da nil.
function DataService:AddDrone(player)
	local drones = DataService:GetDrones(player)
	if not drones or #drones >= DroneConfig.MaxCount then
		return nil
	end
	table.insert(drones, { Level = 1, ZoneId = 0 })
	profiles[player].Dirty = true
	publishDrones(player)
	return #drones
end

-- Dronun seviyesini yazar (ShopService çağırır; fiyat ve sınır kontrolü orada).
function DataService:SetDroneLevel(player, index, level)
	local drones = DataService:GetDrones(player)
	local entry = drones and drones[index]
	if not entry then
		return false
	end
	entry.Level = math.max(DroneConfig.ClampLevel(level), 1)
	profiles[player].Dirty = true
	publishDrones(player)
	return true
end

-- Dronun atandığı bölgeyi yazar (DroneService çağırır, 0 = boşta).
function DataService:SetDroneZone(player, index, zoneId)
	local drones = DataService:GetDrones(player)
	local entry = drones and drones[index]
	if not entry then
		return false
	end
	if entry.ZoneId ~= zoneId then
		entry.ZoneId = zoneId
		profiles[player].Dirty = true
	end
	return true
end

function DataService:TrySpendLeaves(player, amount)
	local profile = profiles[player]
	if not profile or not isValidAmount(amount) then
		return false
	end
	amount = math.floor(amount)
	if profile.Data.Leaves < amount then
		return false
	end
	if amount == 0 then
		return true
	end
	profile.Data.Leaves -= amount
	profile.Dirty = true
	updateLeavesDisplay(player, profile.Data.Leaves)
	return true
end

-- Sahip olunan kap listesi değişince attribute'u yeniler (ShopService çağırır).
function DataService:PublishOwned(player)
	local profile = profiles[player]
	if profile then
		publishOwned(player, profile.Data)
	end
end

-- Dökülen su istatistiğini artırır ve TotalPoured attribute'unu günceller.
function DataService:AddPoured(player, amount)
	local profile = profiles[player]
	if not profile or not isValidAmount(amount) then
		return false
	end
	profile.Data.Stats.TotalPoured += math.floor(amount)
	profile.Dirty = true
	player:SetAttribute("TotalPoured", profile.Data.Stats.TotalPoured)
	return true
end

function DataService:LoadDesert(hostUserId, slot)
	if desert then
		while desert.Loading do
			task.wait()
		end
		return desert.Data
	end
	local safeSlot = clampSlot(slot)
	local key = desertKey(hostUserId, safeSlot)
	desert = {
		HostUserId = hostUserId,
		Slot = safeSlot,
		Key = key,
		WorldId = nil,
		Data = nil,
		Dirty = false,
		ReadOnly = false,
		LastSave = os.time(),
		Saving = false,
		Released = false,
		Loading = true,
	}
	local status, raw = claimKey(DESERT_STORE_NAME, key, { hostUserId })
	if status ~= "ok" then
		desert.ReadOnly = true
		if status == "locked" then
			warn("[DataService] çöl başka sunucuda açık, salt okunur açıldı ve kaydedilmeyecek:", key)
		else
			warn("[DataService] çöl kilitlenemedi, salt okunur açıldı ve kaydedilmeyecek:", key)
		end
		local ok, current = callStore(DESERT_STORE_NAME, function(store)
			return store:GetAsync(key)
		end)
		raw = if ok then current else nil
	end
	-- G39: kayıt bu sunucunun bilmediği yeni bir sürümdense (yayın sırasında eski sürümde kalmış sunucu)
	-- salt okunur açılır: bilinmeyen biçim eskisiyle yazılıp bozulmasın.
	if type(raw) == "table" and type(raw.Version) == "number" and raw.Version > DESERT_DATA_VERSION then
		if not desert.ReadOnly then
			-- Kilidi aldıysak veriyi aynen geri yazıp bırak (yeni sürüm sunucusu beklemesin).
			writeKey(DESERT_STORE_NAME, key, deepCopy(raw), true, { hostUserId })
		end
		desert.ReadOnly = true
		warn("[DataService] çöl kaydı daha yeni bir sürümde, salt okunur açıldı:", key, raw.Version)
	end
	local data, generatedWorldId = prepareDesertData(raw, hostUserId, safeSlot, desert.ReadOnly)
	desert.Data = data
	desert.WorldId = data.WorldId
	desert.Loading = false
	if generatedWorldId and not desert.ReadOnly then
		-- Yeni oluşturulan / taşınan dünyanın WorldId'sini hemen kalıcı yap (lobi slot özeti de görsün)
		desert.Dirty = true
		task.spawn(DataService.SaveDesert, DataService, false)
	end
	return desert.Data
end

function DataService:GetWorldId(): string?
	if desert and not desert.Loading then
		return desert.WorldId
	end
	return nil
end

function DataService:GetDesert()
	if desert and not desert.Loading then
		return desert.Data
	end
	return nil
end

-- Çöl salt okunur mu (başka sunucuda açık / kilit kayboldu)? Yüklenmemişse de true (G17: yapı kurma kapalı).
function DataService:IsDesertReadOnly()
	return not desert or desert.Loading or desert.ReadOnly == true
end

function DataService:MarkDesertDirty()
	if desert then
		desert.Dirty = true
	end
end

function DataService:SaveDesert(release)
	if not desert or desert.Loading or desert.ReadOnly then
		return false
	end
	local d = desert
	local status = exclusive(d, function()
		if d.Released then
			return "released"
		end
		local wasDirty = d.Dirty
		d.Dirty = false
		d.Data.UpdatedAt = os.time()
		local snapshot = deepCopy(d.Data)
		local result = writeKey(DESERT_STORE_NAME, d.Key, snapshot, release == true, { d.HostUserId })
		if result == "ok" then
			d.LastSave = os.time()
			if release then
				d.Released = true
			end
		elseif result == "lost" then
			warn("[DataService] çöl kilidi kayboldu, kayıt durduruldu")
			d.ReadOnly = true
		else
			d.Dirty = d.Dirty or wasDirty
		end
		return result
	end)
	return status == "ok"
end

-- Yaşam döngüsü ------------------------------------------------------------

-- Kilit süresi dolmasın diye veri değişmese de ara sıra yazılır.
local function needsSave(holder)
	return holder.Dirty or os.time() - holder.LastSave >= LOCK_TIMEOUT / 2
end

local function autosave()
	for player, profile in profiles do
		if needsSave(profile) then
			task.spawn(savePlayer, player.UserId, profile, false)
		end
	end
	if desert and not desert.Loading and not desert.ReadOnly and needsSave(desert) then
		task.spawn(DataService.SaveDesert, DataService, false)
	end
end

local function onClose()
	local pending = 0
	for player, profile in profiles do
		pending += 1
		local userId = player.UserId
		task.spawn(function()
			savePlayer(userId, profile, true)
			pending -= 1
		end)
	end
	if desert then
		pending += 1
		task.spawn(function()
			while desert.Loading do
				task.wait()
			end
			DataService:SaveDesert(true)
			pending -= 1
		end)
	end
	local deadline = os.clock() + SHUTDOWN_BUDGET
	while pending > 0 and os.clock() < deadline do
		task.wait()
	end
	if pending > 0 then
		warn("[DataService] kapanışta", pending, "kayıt zamanında bitmedi")
	end
end

function DataService:Init()
	if game.PlaceId == 0 then
		switchToMock()
	end
end

function DataService:Start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end

	game:BindToClose(onClose)

	task.spawn(function()
		while true do
			task.wait(GameConfig.AutosaveInterval)
			autosave()
		end
	end)
end

return DataService
