-- LobbyTeleportService (lobi, G30): çöl sunucularına ışınlama, oturum kilidi ve "Join friend".
--   * SendGroup(host, players): ped grubunu çöle ışınlar.
--       1) Oturum kilidi: host'un açık bir çölü varsa (SessionStore.Active[host]) ve grup sığıyorsa oraya gider.
--          Sığmıyorsa "DesertFull".
--       2) Yoksa yeni ReservedServerId (GUID) üretir, host'u ve davetlileri MemoryStore'a yazar
--          (SessionStore.SetSession) ve ancak yazma başarılıysa ışınlar. Çöl sunucusu host'u buradan okur.
--       3) Tek TeleportAsync (SafeTeleport, yeniden denemeli). TeleportData sadece bilgi içindir, güvenilmez.
--     Dönüş: "ok" | "studio" | "DesertFull" | "TeleportFailed".
--   * Studio modu: PlaceId == 0 veya LobbyConfig.DesertPlaceId == 0 ise ışınlama yapılmaz, gruba
--     "Teleport (Studio)" bilgisi (host ve oyuncular) gönderilir ve "studio" döner.
--   * JoinFriend (RemoteFunction): ("List") -> { { UserId, Name, Count, Full } } arkadaşların açık çölleri;
--     ("Join", userId) -> { Ok, Error? } o arkadaşın çölüne tek başına ışınlar. Doğrulama ve sıklık sınırı sunucuda.
--     Aktif çöl listesi sunucu başına en çok FriendsRefresh sn'de bir okunur, arkadaş listesi oyuncu başına önbellekte.
--   * Çölden "Full" ile geri gönderilen oyuncuya (TeleportData.Reason) bilgi verilir (sadece mesaj, güvenilmez veri).

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LobbyConfig = require(Shared:WaitForChild("Config"):WaitForChild("LobbyConfig"))
local SessionStore = require(Shared:WaitForChild("Util"):WaitForChild("SessionStore"))
local SafeTeleport = require(Shared:WaitForChild("Util"):WaitForChild("SafeTeleport"))

-- Teknik sabitler (denge değil)
local FRIEND_PAGES = 5 -- GetFriendsAsync en çok bu kadar sayfa (sayfa başına 50 arkadaş)

local LobbyTeleportService = {}

local PadService
local Notify: RemoteEvent
local JoinFriend: RemoteFunction

local activeCache = { Time = -math.huge, Data = {} :: { [number]: any }, Loading = false }
local friendCache: { [Player]: { Time: number, Names: { [number]: string } } } = {}
local lastJoinFriend: { [Player]: { [string]: number } } = {}

local function isStudioMode()
	return game.PlaceId == 0 or LobbyConfig.DesertPlaceId == 0
end

local function userIds(players: { Player })
	local ids = {}
	for _, p in players do
		table.insert(ids, p.UserId)
	end
	return ids
end

-- Kayıttaki oyunculardan gruba dahil olmayanların sayısı (host'un eski kaydında kendisi kalmış olabilir).
local function countOthers(record, groupIds: { number })
	local n = 0
	for _, id in record.Players do
		if not table.find(groupIds, id) then
			n += 1
		end
	end
	return n
end

local function teleport(players: { Player }, serverId: string, hostUserId: number, slot: number?)
	local options = Instance.new("TeleportOptions")
	options.ReservedServerId = serverId
	options:SetTeleportData({ HostUserId = hostUserId, Slot = slot or 1 }) -- sadece bilgi; çöl host+slot'u MemoryStore'dan okur
	local ok = SafeTeleport.Teleport(LobbyConfig.DesertPlaceId, players, options)
	return ok
end

function LobbyTeleportService:SendGroup(host: Player, players: { Player }, slot: number?): string
	local safeSlot = SessionStore.ClampSlot(slot)
	local groupIds = userIds(players)
	if isStudioMode() then
		local names = {}
		for _, p in players do
			table.insert(names, p.Name)
		end
		print(("[LobbyTeleportService] Teleport (Studio): host=%s (%d), slot=%d, players=%s"):format(
			host.Name,
			host.UserId,
			safeSlot,
			table.concat(names, ", ")
		))
		for _, p in players do
			if p.Parent == Players then
				Notify:FireClient(p, { Type = "Studio", Host = host.Name, Slot = safeSlot, Players = names })
			end
		end
		return "studio"
	end

	-- 1) Oturum kilidi: host'un bu slot'ta zaten açık bir çölü var mı?
	local serverId
	local okActive, active = SessionStore.GetActive(host.UserId, safeSlot)
	if okActive and active then
		if countOthers(active, groupIds) + #players > LobbyConfig.MaxPlayersPerDesert then
			return "DesertFull"
		end
		serverId = active.ServerId
	else
		-- 2) Yeni reserved sunucu: küçük harfli GUID üret, hem Sessions hem Pending'e yaz, sonra ışınla
		serverId = SessionStore.NormalizeServerId(HttpService:GenerateGUID(false))
		local okSet = SessionStore.SetSession(serverId, host.UserId, safeSlot, groupIds)
		if not okSet then
			return "TeleportFailed"
		end
		SessionStore.SetPending(host.UserId, safeSlot, serverId, groupIds)
	end

	-- 3) Işınlama
	if not teleport(players, serverId, host.UserId, safeSlot) then
		return "TeleportFailed"
	end
	return "ok"
end

------------------------------------------------------------------------
-- Join friend
------------------------------------------------------------------------

local function getActive()
	if os.clock() - activeCache.Time < LobbyConfig.FriendsRefresh then
		return activeCache.Data
	end
	if activeCache.Loading then
		while activeCache.Loading do
			task.wait()
		end
		return activeCache.Data
	end
	activeCache.Loading = true
	local ok, data = SessionStore.ListActive()
	if ok then
		activeCache.Data = data
	end
	activeCache.Time = os.clock()
	activeCache.Loading = false
	return activeCache.Data
end

-- Dönüş: { [UserId] = DisplayName }
local function getFriends(player: Player)
	local cached = friendCache[player]
	if cached and os.clock() - cached.Time < LobbyConfig.FriendsCacheTime then
		return cached.Names
	end
	local names = {}
	local ok, pages = pcall(function()
		return Players:GetFriendsAsync(player.UserId)
	end)
	if ok and pages then
		for _ = 1, FRIEND_PAGES do
			for _, item in pages:GetCurrentPage() do
				if type(item.Id) == "number" then
					names[item.Id] = if type(item.DisplayName) == "string" and item.DisplayName ~= ""
						then item.DisplayName
						else tostring(item.Username)
				end
			end
			if pages.IsFinished then
				break
			end
			local okNext = pcall(function()
				pages:AdvanceToNextPageAsync()
			end)
			if not okNext then
				break
			end
		end
	end
	friendCache[player] = { Time = os.clock(), Names = names }
	return names
end

-- Arkadaşın bulunduğu açık çöl kaydı (arkadaş host da olabilir, misafir de).
local function findFriendDesert(friendId: number)
	for _, record in getActive() do
		if table.find(record.Players, friendId) then
			return record
		end
	end
	return nil
end

local function listFor(player: Player)
	local friends = getFriends(player)
	local out = {}
	for _, record in getActive() do
		for _, id in record.Players do
			local name = friends[id]
			if name and id ~= player.UserId then
				table.insert(out, {
					UserId = id,
					Name = name,
					Count = record.Count,
					Full = record.Count >= LobbyConfig.MaxPlayersPerDesert,
				})
			end
		end
	end
	table.sort(out, function(a, b)
		return a.Name < b.Name
	end)
	return out
end

local function joinFriend(player: Player, friendId: unknown)
	if not SessionStore.IsValidUserId(friendId) then
		return { Ok = false, Error = "Invalid" }
	end
	if PadService:IsTeleporting(player) then
		return { Ok = false, Error = "Busy" }
	end
	if not getFriends(player)[friendId :: number] then
		return { Ok = false, Error = "Invalid" }
	end
	if isStudioMode() then
		return { Ok = false, Error = "NoLobby" }
	end
	local record = findFriendDesert(friendId :: number)
	if not record then
		return { Ok = false, Error = "Gone" }
	end
	if record.Count >= LobbyConfig.MaxPlayersPerDesert then
		return { Ok = false, Error = "DesertFull" }
	end
	PadService:RemovePlayer(player)
	PadService:SetTeleporting(player, true)
	local ok = teleport({ player }, record.ServerId, record.HostUserId or 0, record.Slot)
	if not ok then
		PadService:SetTeleporting(player, false)
		return { Ok = false, Error = "TeleportFailed" }
	end
	return { Ok = true }
end

local function onJoinFriend(player: Player, action: unknown, arg: unknown)
	if action ~= "List" and action ~= "Join" then
		return { Ok = false, Error = "Invalid" }
	end
	-- Sıklık sınırı eylem başına (panel açıkken arka planda yenilenen liste Join'i engellemesin)
	local stamps = lastJoinFriend[player]
	if not stamps then
		stamps = {}
		lastJoinFriend[player] = stamps
	end
	local clock = os.clock()
	if clock - (stamps[action] or -math.huge) < LobbyConfig.JoinFriendCooldown then
		return { Ok = false, Error = "Busy" }
	end
	stamps[action] = clock
	if action == "List" then
		return { Ok = true, List = listFor(player) }
	elseif action == "Join" then
		return joinFriend(player, arg)
	end
	return { Ok = false, Error = "Invalid" }
end

local function onPlayerAdded(player: Player)
	local ok, joinData = pcall(function()
		return player:GetJoinData()
	end)
	local data = ok and type(joinData) == "table" and joinData.TeleportData
	if type(data) == "table" and data.Reason == "Full" then
		task.delay(2, function()
			if player.Parent == Players then
				Notify:FireClient(player, { Type = "Error", Key = "DesertFull" })
			end
		end)
	end
end

-- Test için: Studio'da sahte aktif çöl listesini önbelleğe zorla yeniler.
function LobbyTeleportService:_RefreshActive()
	activeCache.Time = -math.huge
	return getActive()
end

function LobbyTeleportService:_ListFor(player: Player)
	return listFor(player)
end

function LobbyTeleportService:_SetFriendsForTest(player: Player, names: { [number]: string })
	friendCache[player] = { Time = os.clock(), Names = names }
end

function LobbyTeleportService:Init()
	PadService = require(script.Parent:WaitForChild("PadService"))
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	Notify = remotes:WaitForChild("Notify") :: RemoteEvent
	JoinFriend = remotes:WaitForChild("JoinFriend") :: RemoteFunction
end

function LobbyTeleportService:Start()
	JoinFriend.OnServerInvoke = onJoinFriend
	SafeTeleport.Failed:Connect(function(player)
		if player.Parent == Players then
			PadService:SetTeleporting(player, false)
			Notify:FireClient(player, { Type = "Error", Key = "TeleportFailed" })
		end
	end)
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		friendCache[player] = nil
		lastJoinFriend[player] = nil
	end)
end

return LobbyTeleportService
