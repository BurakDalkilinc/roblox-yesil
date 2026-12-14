-- WorldSlotsService (lobi): oyuncunun 3 dünya kayıt yuvasını listeler ve siler.
-- DesertData_v1 deposundaki slot anahtarlarını okur:
--   * Slot 1: "desert_<UserId>" (eski kayıtlarla geriye uyumlu)
--   * Slot 2: "desert_<UserId>_s2"
--   * Slot 3: "desert_<UserId>_s3"
-- Bir slot silinince DesertData kaydı kalkar; sonraki açılışta yeni WorldId üretileceği için
-- o dünyaya giren herkes tamamen sıfırdan (Kaşık, 0 Leaves) başlar.
-- Aktif (canlı sunucusu açık) veya kilitli bir slot silinemez.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local LobbyConfig = require(Config:WaitForChild("LobbyConfig"))
local ZonesConfig = require(Config:WaitForChild("ZonesConfig"))
local SessionStore = require(Shared:WaitForChild("Util"):WaitForChild("SessionStore"))

-- Teknik sabitler (DataService ile birebir aynı depo adı ve kilit süresi)
local DESERT_STORE_NAME = "DesertData_v1"
local LOCK_TIMEOUT = 300 -- sn
local CALL_ATTEMPTS = 2

local WorldSlotsService = {}

local PadService
local WorldSlots: RemoteFunction

local usingMock = game.PlaceId == 0
local realConfirmed = false
local realStore = nil
local mockEntries: { [string]: any } = {}
local lastRequest: { [Player]: { [string]: number } } = {}

local totalZones = #ZonesConfig.List
local totalRequired = 0
for _, zone in ZonesConfig.List do
	totalRequired += zone.Required
end

local function desertKey(userId: number, slot: number): string
	if slot == 1 then
		return "desert_" .. tostring(userId)
	end
	return "desert_" .. tostring(userId) .. "_s" .. tostring(slot)
end

local function isNoAccessError(err): boolean
	local msg = tostring(err)
	return msg:find("StudioAccessToApisNotAllowed") ~= nil
		or msg:find("publish") ~= nil
		or msg:find("API Services") ~= nil
		or msg:find("403") ~= nil
end

local function getStore()
	if usingMock then
		return nil
	end
	if not realStore then
		local ok, store = pcall(function()
			return DataStoreService:GetDataStore(DESERT_STORE_NAME)
		end)
		if not ok then
			usingMock = true
			warn("[WorldSlotsService] MOCK depo kullanılıyor:", store)
			return nil
		end
		realStore = store
	end
	return realStore
end

local function callStore(fn)
	local lastErr
	for attempt = 1, CALL_ATTEMPTS do
		if usingMock then
			local okMock, resMock = pcall(fn, nil, true)
			return okMock, resMock
		end
		local store = getStore()
		if not store then
			local okMock, resMock = pcall(fn, nil, true)
			return okMock, resMock
		end
		local ok, res = pcall(fn, store, false)
		if ok then
			realConfirmed = true
			return true, res
		end
		lastErr = res
		if not realConfirmed and isNoAccessError(res) then
			usingMock = true
			warn("[WorldSlotsService] MOCK depoya geçildi:", res)
			local okMock, resMock = pcall(fn, nil, true)
			return okMock, resMock
		end
		if attempt < CALL_ATTEMPTS then
			task.wait(0.6)
		end
	end
	warn("[WorldSlotsService] depo çağrısı başarısız:", lastErr)
	return false, lastErr
end

local function readRaw(key: string)
	return callStore(function(store, isMock)
		if isMock then
			return mockEntries[key]
		end
		return store:GetAsync(key)
	end)
end

local function removeRaw(key: string)
	return callStore(function(store, isMock)
		if isMock then
			mockEntries[key] = nil
			return true
		end
		store:RemoveAsync(key)
		return true
	end)
end

local function summarizeSlot(userId: number, slot: number)
	local key = desertKey(userId, slot)
	local okRead, raw = readRaw(key)
	local okActive, active = SessionStore.GetActive(userId, slot)
	local isActive = okActive and active ~= nil
	local activePlayers = if isActive and active then active.Count else 0

	if not okRead then
		return {
			Slot = slot,
			Empty = true,
			Error = true,
			CompletedZones = 0,
			TotalZones = totalZones,
			Percent = 0,
			Active = isActive,
			ActivePlayers = activePlayers,
			UpdatedAt = 0,
		}
	end

	if type(raw) ~= "table" then
		return {
			Slot = slot,
			Empty = true,
			CompletedZones = 0,
			TotalZones = totalZones,
			Percent = 0,
			Active = isActive,
			ActivePlayers = activePlayers,
			UpdatedAt = 0,
		}
	end

	local completed = 0
	local progressSum = 0
	local zones = if type(raw.Zones) == "table" then raw.Zones else nil
	if zones then
		for _, zone in ZonesConfig.List do
			local saved = zones[tostring(zone.Id)]
			if type(saved) == "table" then
				if saved.Completed == true then
					completed += 1
					progressSum += zone.Required
				elseif type(saved.Progress) == "number" and saved.Progress > 0 then
					progressSum += math.min(saved.Progress, zone.Required)
				end
			end
		end
	end

	local percent = if totalRequired > 0
		then math.clamp(math.floor((progressSum / totalRequired) * 100 + 0.5), 0, 100)
		else 0

	return {
		Slot = slot,
		Empty = false,
		CompletedZones = completed,
		TotalZones = totalZones,
		Percent = percent,
		Active = isActive,
		ActivePlayers = activePlayers,
		UpdatedAt = tonumber(raw.UpdatedAt) or 0,
	}
end

local function listSlots(userId: number)
	local results = table.create(LobbyConfig.MaxSaveSlots)
	local remaining = LobbyConfig.MaxSaveSlots
	for slot = 1, LobbyConfig.MaxSaveSlots do
		task.spawn(function()
			results[slot] = summarizeSlot(userId, slot)
			remaining -= 1
		end)
	end
	while remaining > 0 do
		task.wait()
	end
	return results
end

local function deleteSlot(player: Player, slot: unknown)
	if not SessionStore.IsValidSlot(slot) then
		return { Ok = false, Error = "Invalid" }
	end
	local safeSlot = slot :: number
	if PadService:IsTeleporting(player) then
		return { Ok = false, Error = "Busy" }
	end

	-- Aktif sunucusu açık olan dünya silinemez
	local okActive, active = SessionStore.GetActive(player.UserId, safeSlot)
	if okActive and active then
		return { Ok = false, Error = "WorldActive" }
	end

	local key = desertKey(player.UserId, safeSlot)
	local okRead, raw = readRaw(key)
	if not okRead then
		return { Ok = false, Error = "DeleteFailed" }
	end
	if type(raw) == "table" and type(raw._lock) == "table" and type(raw._lock.Time) == "number" then
		if os.time() - raw._lock.Time < LOCK_TIMEOUT then
			return { Ok = false, Error = "WorldActive" }
		end
	end

	local okDel = removeRaw(key)
	if not okDel then
		return { Ok = false, Error = "DeleteFailed" }
	end
	return { Ok = true, Slots = listSlots(player.UserId) }
end

local function onInvoke(player: Player, action: unknown, arg: unknown)
	if action ~= "List" and action ~= "Delete" then
		return { Ok = false, Error = "Invalid" }
	end
	local stamps = lastRequest[player]
	if not stamps then
		stamps = {}
		lastRequest[player] = stamps
	end
	local now = os.clock()
	if now - (stamps[action] or -math.huge) < LobbyConfig.SlotActionCooldown then
		return { Ok = false, Error = "Busy" }
	end
	stamps[action] = now

	if action == "List" then
		return { Ok = true, Slots = listSlots(player.UserId) }
	elseif action == "Delete" then
		return deleteSlot(player, arg)
	end
	return { Ok = false, Error = "Invalid" }
end

function WorldSlotsService:Init()
	PadService = require(script.Parent:WaitForChild("PadService"))
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	WorldSlots = remotes:WaitForChild("WorldSlots") :: RemoteFunction
end

function WorldSlotsService:Start()
	WorldSlots.OnServerInvoke = onInvoke
	Players.PlayerRemoving:Connect(function(player)
		lastRequest[player] = nil
	end)
end

return WorldSlotsService
