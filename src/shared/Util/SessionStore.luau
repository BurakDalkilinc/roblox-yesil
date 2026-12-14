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
local PENDING_MAP = "PendingDeserts_v1"
local PENDING_TTL = 120 -- sn; lobi -> çöl ışınlanma yedeği (PrivateServerId biçimi fark ederse)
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

local function isValidSlot(value)
	return type(value) == "number"
		and value == value
		and value == math.floor(value)
		and value >= 1
		and value <= LobbyConfig.MaxSaveSlots
end
SessionStore.IsValidSlot = isValidSlot

local function clampSlot(value): number
	if isValidSlot(value) then
		return value
	end
	return 1
end
SessionStore.ClampSlot = clampSlot

-- MemoryStore anahtarları harf duyarlıdır: GenerateGUID ile PrivateServerId arasındaki büyük/küçük harf ve {} farklarını temizle
local function normalizeServerId(id: string): string
	return string.lower(string.gsub(id, "[{}]", ""))
end
SessionStore.NormalizeServerId = normalizeServerId

local function activeKey(hostUserId: number, slot: number): string
	return tostring(hostUserId) .. "_" .. tostring(clampSlot(slot))
end

local function parseActiveKey(key: string): (number?, number)
	local idStr, slotStr = string.match(key, "^(%d+)_(%d+)$")
	if idStr and slotStr then
		return tonumber(idStr), clampSlot(tonumber(slotStr))
	end
	local legacyId = tonumber(key)
	if legacyId then
		return legacyId, 1
	end
	return nil, 1
end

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
	return {
		HostUserId = value.HostUserId,
		Slot = clampSlot(value.Slot),
		Invited = cleanIdList(value.Invited),
		CreatedAt = tonumber(value.CreatedAt) or 0,
	}
end

local function cleanActive(value, fallbackHost: number?, fallbackSlot: number?)
	if type(value) ~= "table" or type(value.ServerId) ~= "string" or value.ServerId == "" then
		return nil
	end
	local players = cleanIdList(value.Players)
	local hostId = if isValidUserId(value.HostUserId) then value.HostUserId else fallbackHost
	local slot = if isValidSlot(value.Slot) then value.Slot else clampSlot(fallbackSlot)
	return {
		HostUserId = hostId,
		Slot = slot,
		ServerId = value.ServerId,
		Players = players,
		Count = #players,
		UpdatedAt = tonumber(value.UpdatedAt) or 0,
	}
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
-- Sessions (reserved sunucu -> host + slot)
------------------------------------------------------------------------

function SessionStore.SetSession(serverId: string, hostUserId: number, slot: number, invited: { number })
	local normId = normalizeServerId(serverId)
	local safeSlot = clampSlot(slot)
	local record = {
		HostUserId = hostUserId,
		Slot = safeSlot,
		Invited = cleanIdList(invited),
		CreatedAt = os.time(),
	}
	return call(SESSIONS_MAP, function(map)
		map:SetAsync(normId, record, LobbyConfig.SessionTtl)
		return true
	end)
end

-- Dönüş: ok, kayıt | nil (kayıt yok)
function SessionStore.GetSession(serverId: string)
	local normId = normalizeServerId(serverId)
	local ok, value = call(SESSIONS_MAP, function(map)
		return map:GetAsync(normId)
	end)
	if not ok then
		return false, nil
	end
	return true, cleanSession(value)
end

-- Çöl açıkken süresini yeniler (aynı kaydı yeniden yazar).
function SessionStore.TouchSession(serverId: string, session)
	local normId = normalizeServerId(serverId)
	return call(SESSIONS_MAP, function(map)
		map:SetAsync(normId, session, LobbyConfig.SessionTtl)
		return true
	end)
end

function SessionStore.RemoveSession(serverId: string)
	local normId = normalizeServerId(serverId)
	return call(SESSIONS_MAP, function(map)
		map:RemoveAsync(normId)
		return true
	end)
end

------------------------------------------------------------------------
-- Pending (lobi -> çöl ışınlama yedeği: PrivateServerId farklı gelse bile host+slot kaybolmaz)
------------------------------------------------------------------------

function SessionStore.SetPending(hostUserId: number, slot: number, serverId: string, invited: { number })
	local safeSlot = clampSlot(slot)
	local record = {
		HostUserId = hostUserId,
		Slot = safeSlot,
		ServerId = normalizeServerId(serverId),
		Invited = cleanIdList(invited),
		CreatedAt = os.time(),
	}
	return call(PENDING_MAP, function(map)
		map:SetAsync(tostring(hostUserId), record, PENDING_TTL)
		return true
	end)
end

function SessionStore.ConsumePending(hostUserId: number)
	local ok, value = call(PENDING_MAP, function(map)
		local key = tostring(hostUserId)
		local v = map:GetAsync(key)
		if v ~= nil then
			pcall(function()
				map:RemoveAsync(key)
			end)
		end
		return v
	end)
	if not ok then
		return false, nil
	end
	return true, cleanSession(value)
end

------------------------------------------------------------------------
-- Active (host + slot -> açık çöl)
------------------------------------------------------------------------

function SessionStore.SetActive(hostUserId: number, slot: number, serverId: string, players: { number })
	local normId = normalizeServerId(serverId)
	local safeSlot = clampSlot(slot)
	local list = cleanIdList(players)
	local record = {
		HostUserId = hostUserId,
		Slot = safeSlot,
		ServerId = normId,
		Players = list,
		Count = #list,
		UpdatedAt = os.time(),
	}
	return call(ACTIVE_MAP, function(map)
		map:SetAsync(activeKey(hostUserId, safeSlot), record, LobbyConfig.ActiveTtl)
		return true
	end)
end

function SessionStore.GetActive(hostUserId: number, slot: number)
	local safeSlot = clampSlot(slot)
	local ok, value = call(ACTIVE_MAP, function(map)
		local v = map:GetAsync(activeKey(hostUserId, safeSlot))
		if v == nil and safeSlot == 1 then
			-- Eski tek-slotlu sürümün canlı kaydı varsa onu da gör
			v = map:GetAsync(tostring(hostUserId))
		end
		return v
	end)
	if not ok then
		return false, nil
	end
	return true, cleanActive(value, hostUserId, safeSlot)
end

-- Sadece kayıt hâlâ bu sunucuya aitse siler (aynı host/slot için daha yeni bir çöl açıldıysa ona dokunmaz).
function SessionStore.RemoveActive(hostUserId: number, slot: number, serverId: string)
	local normId = normalizeServerId(serverId)
	local safeSlot = clampSlot(slot)
	return call(ACTIVE_MAP, function(map)
		local key = activeKey(hostUserId, safeSlot)
		local current = cleanActive(map:GetAsync(key), hostUserId, safeSlot)
		if current and normalizeServerId(current.ServerId) == normId then
			map:RemoveAsync(key)
		end
		return true
	end)
end

-- Dönüş: ok, { [activeKey] = kayıt }
function SessionStore.ListActive()
	return call(ACTIVE_MAP, function(map, isMock)
		local out = {}
		if isMock then
			for key, value in map:List() do
				local id, slot = parseActiveKey(key)
				local rec = cleanActive(value, id, slot)
				if id and isValidUserId(id) and rec then
					out[key] = rec
				end
			end
			return out
		end
		local pages = map:ListItemsAsync(LIST_PAGE_SIZE)
		for _ = 1, LIST_MAX_PAGES do
			for _, entry in pages:GetCurrentPage() do
				local id, slot = parseActiveKey(entry.key)
				local rec = cleanActive(entry.value, id, slot)
				if id and isValidUserId(id) and rec then
					out[entry.key] = rec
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
