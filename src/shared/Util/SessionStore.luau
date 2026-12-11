-- SessionStore (G30): lobi ile çöl sunucuları arasındaki oturum kayıtları (MemoryStore hash map). Sadece sunucuda kullanılır.
--   * Sessions["<ReservedServerId>"] = { HostUserId, Invited = { UserId... }, CreatedAt }
--       Lobi ışınlamadan ÖNCE yazar. Çöl açılınca game.PrivateServerId ile okur: host'un tek güvenilir kaynağı.
--       TeleportData istemciden geçtiği için host için kullanılmaz.
--   * Active["<HostUserId>"] = { ServerId, Players = { UserId... }, Count, UpdatedAt }
--       Çöl sunucusu yazar, ActiveHeartbeat'te yeniler, kapanırken siler. Lobi bununla aynı host'un açık çölünü bulur
--       (oturum kilidi) ve arkadaşların çöllerini listeler (Join friend).
-- Yayınlanmamış place'te (PlaceId == 0 veya "UnpublishedPlace" hatası) bellek içi mock kullanılır (TTL taklit edilir).
-- Tüm çağrılar pcall'lıdır: dönüş her zaman (ok, sonuç). ok = false bir hata demektir, "kayıt yok" değil.

local MemoryStoreService = game:GetService("MemoryStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local LobbyConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("LobbyConfig"))

-- Teknik sabitler (denge değil)
local SESSIONS_MAP = "DesertSessions_v1"
local ACTIVE_MAP = "ActiveDeserts_v1"
local CALL_ATTEMPTS = 3
local LIST_PAGE_SIZE = 100
local LIST_MAX_PAGES = 5

local SessionStore = {}

local usingMock = game.PlaceId == 0
local mockMaps = {} -- [ad] = { [key] = { Value, ExpiresAt } }
local realMaps = {}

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

local function switchToMock(reason)
	if not usingMock then
		usingMock = true
		warn("[SessionStore] MOCK kullanılıyor (MemoryStore yok):", reason)
	end
end

local function isUnavailableError(err)
	local msg = tostring(err)
	return msg:find("UnpublishedPlace") ~= nil or msg:find("publish") ~= nil or msg:find("StudioAccess") ~= nil
end

-- Mock hash map: SetAsync / GetAsync / UpdateAsync / RemoveAsync / liste
local function mockMap(name)
	local entries = mockMaps[name]
	if not entries then
		entries = {}
		mockMaps[name] = entries
	end
	local function alive(key)
		local e = entries[key]
		if e and os.clock() >= e.ExpiresAt then
			entries[key] = nil
			e = nil
		end
		return e
	end
	local map = {}
	function map:SetAsync(key, value, ttl)
		entries[key] = { Value = deepCopy(value), ExpiresAt = os.clock() + ttl }
		return true
	end
	function map:GetAsync(key)
		local e = alive(key)
		return if e then deepCopy(e.Value) else nil
	end
	function map:RemoveAsync(key)
		entries[key] = nil
	end
	function map:List()
		local out = {}
		for key in entries do
			local e = alive(key)
			if e then
				out[key] = deepCopy(e.Value)
			end
		end
		return out
	end
	return map
end

local function getMap(name)
	if usingMock then
		return mockMap(name), true
	end
	local map = realMaps[name]
	if not map then
		local ok, result = pcall(function()
			return MemoryStoreService:GetHashMap(name)
		end)
		if not ok then
			switchToMock(result)
			return mockMap(name), true
		end
		map = result
		realMaps[name] = map
	end
	return map, false
end

-- fn(map, isMock) en fazla CALL_ATTEMPTS kez denenir (üstel bekleme). Hepsi idempotent çağrılardır.
local function call(name, fn)
	local lastErr
	for attempt = 1, CALL_ATTEMPTS do
		local map, isMock = getMap(name)
		local ok, result = pcall(fn, map, isMock)
		if ok then
			return true, result
		end
		lastErr = result
		if not isMock and isUnavailableError(result) then
			switchToMock(result)
		elseif attempt < CALL_ATTEMPTS then
			task.wait(2 ^ (attempt - 1) * 0.5 + math.random() * 0.25)
		end
	end
	warn("[SessionStore] çağrı başarısız:", name, lastErr)
	return false, lastErr
end

local function isValidUserId(value)
	return type(value) == "number" and value == value and value > 0 and value < 2 ^ 53 and value == math.floor(value)
end
SessionStore.IsValidUserId = isValidUserId

local function cleanIdList(list)
	local out = {}
	if type(list) == "table" then
		for _, id in list do
			if isValidUserId(id) and not table.find(out, id) then
				table.insert(out, id)
			end
		end
	end
	return out
end

-- Okunan kaydı doğrular; bozuksa nil.
local function cleanSession(value)
	if type(value) ~= "table" or not isValidUserId(value.HostUserId) then
		return nil
	end
	return { HostUserId = value.HostUserId, Invited = cleanIdList(value.Invited), CreatedAt = tonumber(value.CreatedAt) or 0 }
end

local function cleanActive(value)
	if type(value) ~= "table" or type(value.ServerId) ~= "string" or value.ServerId == "" then
		return nil
	end
	local players = cleanIdList(value.Players)
	return { ServerId = value.ServerId, Players = players, Count = #players, UpdatedAt = tonumber(value.UpdatedAt) or 0 }
end

function SessionStore.IsMock()
	return usingMock
end

-- Testler için (Studio): mock'u zorla ve temizle.
function SessionStore.ResetMock()
	if RunService:IsStudio() then
		usingMock = true
		table.clear(mockMaps)
	end
end

------------------------------------------------------------------------
-- Sessions (reserved sunucu -> host)
------------------------------------------------------------------------

function SessionStore.SetSession(serverId: string, hostUserId: number, invited: { number })
	local record = { HostUserId = hostUserId, Invited = cleanIdList(invited), CreatedAt = os.time() }
	return call(SESSIONS_MAP, function(map)
		map:SetAsync(serverId, record, LobbyConfig.SessionTtl)
		return true
	end)
end

-- Dönüş: ok, kayıt | nil (kayıt yok)
function SessionStore.GetSession(serverId: string)
	local ok, value = call(SESSIONS_MAP, function(map)
		return map:GetAsync(serverId)
	end)
	if not ok then
		return false, nil
	end
	return true, cleanSession(value)
end

-- Çöl açıkken süresini yeniler (aynı kaydı yeniden yazar).
function SessionStore.TouchSession(serverId: string, session)
	return call(SESSIONS_MAP, function(map)
		map:SetAsync(serverId, session, LobbyConfig.SessionTtl)
		return true
	end)
end

function SessionStore.RemoveSession(serverId: string)
	return call(SESSIONS_MAP, function(map)
		map:RemoveAsync(serverId)
		return true
	end)
end

------------------------------------------------------------------------
-- Active (host -> açık çöl)
------------------------------------------------------------------------

function SessionStore.SetActive(hostUserId: number, serverId: string, players: { number })
	local list = cleanIdList(players)
	local record = { ServerId = serverId, Players = list, Count = #list, UpdatedAt = os.time() }
	return call(ACTIVE_MAP, function(map)
		map:SetAsync(tostring(hostUserId), record, LobbyConfig.ActiveTtl)
		return true
	end)
end

function SessionStore.GetActive(hostUserId: number)
	local ok, value = call(ACTIVE_MAP, function(map)
		return map:GetAsync(tostring(hostUserId))
	end)
	if not ok then
		return false, nil
	end
	return true, cleanActive(value)
end

-- Sadece kayıt hâlâ bu sunucuya aitse siler (aynı host için daha yeni bir çöl açıldıysa ona dokunmaz).
function SessionStore.RemoveActive(hostUserId: number, serverId: string)
	return call(ACTIVE_MAP, function(map, isMock)
		local key = tostring(hostUserId)
		local current = cleanActive(map:GetAsync(key))
		if current and current.ServerId == serverId then
			map:RemoveAsync(key)
		end
		return true
	end)
end

-- Dönüş: ok, { [HostUserId] = kayıt }
function SessionStore.ListActive()
	return call(ACTIVE_MAP, function(map, isMock)
		local out = {}
		if isMock then
			for key, value in map:List() do
				local id = tonumber(key)
				local rec = cleanActive(value)
				if id and isValidUserId(id) and rec then
					out[id] = rec
				end
			end
			return out
		end
		local pages = map:ListItemsAsync(LIST_PAGE_SIZE)
		for _ = 1, LIST_MAX_PAGES do
			for _, entry in pages:GetCurrentPage() do
				local id = tonumber(entry.key)
				local rec = cleanActive(entry.value)
				if id and isValidUserId(id) and rec then
					out[id] = rec
				end
			end
			if pages.IsFinished then
				break
			end
			pages:AdvanceToNextPageAsync()
		end
		return out
	end)
end

return SessionStore
