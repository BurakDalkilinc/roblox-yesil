-- SessionService: sunucunun host'unu belirler ve host'un çölünü yükletir (PLAN.md 3, G30).
-- Host bir kez belirlenir:
--   * Reserved sunucu (game.PrivateServerId dolu, PrivateServerOwnerId == 0): lobinin ışınlamadan önce MemoryStore'a
--     yazdığı kayıt (SessionStore.GetSession(PrivateServerId)). Kayıt yoksa / okunamazsa ilk giren oyuncu.
--   * Reserved olmayan sunucu (Studio, çöl place'ine doğrudan giriş): ilk giren oyuncu (G02 davranışı).
--   TeleportData istemciden geçtiği için artık host için kullanılmaz.
-- Reserved sunucuda ayrıca (G30):
--   * Açık çöl kaydı (SessionStore.Active[host]) ActiveHeartbeat'te ve giriş/çıkışta yenilenir, kapanışta silinir.
--     Lobi bununla aynı host'u açık çölüne gönderir (oturum kilidi) ve "Join friend" listesini kurar.
--   * Çöl dolu (MaxPlayersPerDesert) ise yeni gelen lobiye geri gönderilir.
-- Her sunucuda: ReturnToLobby remote'u oyuncuyu lobiye ışınlar (çıkışta DataService'in PlayerRemoving kaydı çalışır).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local SessionStore = require(Shared:WaitForChild("Util"):WaitForChild("SessionStore"))
local SafeTeleport = require(Shared:WaitForChild("Util"):WaitForChild("SafeTeleport"))
local LobbyConfig = require(Shared:WaitForChild("Config"):WaitForChild("LobbyConfig"))

local KICK_FULL = "This desert is full."

local SessionService = {}
SessionService.DesertLoaded = Signal.new()

local DataService
local Notify: RemoteEvent
local hostUserId = nil
local desertSlot = 1
local resolving = false
local session = nil -- reserved sunucuda Sessions kaydı
local serverId = game.PrivateServerId
local isReserved = game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0
local activeDirty = false
local lastLobbyRequest: { [Player]: number } = {}

-- Host ve slot'u bulur. Dönüş: hostUserId, slot, kaynak ("session" | "pending" | "first-slot" | "first" | "first-missing" | "first-error"), record.
-- Test için ayrı fonksiyon: reserved, sunucu kimliği ve ilk oyuncu dışarıdan verilebilir.
function SessionService:_ResolveHost(reserved: boolean, id: string, firstUserId: number, firstPlayer: Player?)
	if not reserved then
		return firstUserId, 1, "first", nil
	end
	local ok, record = SessionStore.GetSession(id)
	if ok and record then
		return record.HostUserId, SessionStore.ClampSlot(record.Slot), "session", record
	end
	-- Yedek 1: lobinin ışınlamadan hemen önce sunucudan yazdığı Pending kaydı (PrivateServerId biçimi fark etse bile güvenilir)
	local okPending, pending = SessionStore.ConsumePending(firstUserId)
	if okPending and pending then
		return pending.HostUserId, SessionStore.ClampSlot(pending.Slot), "pending", pending
	end
	-- Yedek 2: MemoryStore tamamen kaçırdıysa, yalnızca host'un kendi yuva (1..3) seçimini TeleportData'dan oku
	if firstPlayer then
		local okJoin, joinData = pcall(function()
			return firstPlayer:GetJoinData()
		end)
		local td = okJoin and type(joinData) == "table" and joinData.TeleportData
		if type(td) == "table" and td.HostUserId == firstUserId and SessionStore.IsValidSlot(td.Slot) then
			return firstUserId, SessionStore.ClampSlot(td.Slot), "first-slot", nil
		end
	end
	return firstUserId, 1, if ok then "first-missing" else "first-error", nil
end

local function currentUserIds()
	local ids = {}
	for _, p in Players:GetPlayers() do
		table.insert(ids, p.UserId)
	end
	return ids
end

local function publishActive()
	if not isReserved or not hostUserId then
		return
	end
	activeDirty = false
	SessionStore.SetActive(hostUserId, desertSlot, serverId, currentUserIds())
end

local function sendToLobby(player: Player, reason: string?)
	if LobbyConfig.LobbyPlaceId == 0 or game.PlaceId == 0 then
		return false
	end
	local options = Instance.new("TeleportOptions")
	if reason then
		options:SetTeleportData({ Reason = reason })
	end
	local ok = SafeTeleport.Teleport(LobbyConfig.LobbyPlaceId, { player }, options)
	return ok
end

local function onPlayerAdded(player)
	-- Dolu çöl: yeni geleni lobiye geri gönder (host belirlenmeden önce sayılmaz, ilk oyuncu hiçbir zaman fazla değildir)
	if isReserved and #Players:GetPlayers() > LobbyConfig.MaxPlayersPerDesert then
		if not sendToLobby(player, "Full") then
			player:Kick(KICK_FULL)
		end
		return
	end
	activeDirty = true

	if hostUserId or resolving then
		return
	end
	resolving = true
	local host, slot, source, record = SessionService:_ResolveHost(isReserved, serverId, player.UserId, player)
	hostUserId = host
	desertSlot = SessionStore.ClampSlot(slot)
	session = record
	if isReserved then
		print("[SessionService] reserved sunucu, host:", host, "slot:", desertSlot, "kaynak:", source, "serverId:", serverId)
		if not record or source == "pending" then
			-- Kayıt yoktu ya da Pending'den geldi: bu sunucunun gerçek PrivateServerId'sine sabitle
			SessionStore.SetSession(serverId, host, desertSlot, if record then record.Invited else currentUserIds())
			session = { HostUserId = host, Slot = desertSlot, Invited = if record then record.Invited else currentUserIds(), CreatedAt = os.time() }
		end
	end
	workspace:SetAttribute("HostUserId", hostUserId)
	workspace:SetAttribute("DesertSlot", desertSlot)
	publishActive()

	local desertData = DataService:LoadDesert(hostUserId, desertSlot)
	workspace:SetAttribute("DesertLoaded", true)
	SessionService.DesertLoaded:Fire(desertData)
end

local function onReturnToLobby(player: Player)
	local now = os.clock()
	if now - (lastLobbyRequest[player] or -math.huge) < LobbyConfig.ReturnToLobbyCooldown then
		return
	end
	lastLobbyRequest[player] = now
	if LobbyConfig.LobbyPlaceId == 0 or game.PlaceId == 0 then
		Notify:FireClient(player, { Type = "Error", Key = "NoLobby" })
		return
	end
	if not sendToLobby(player, nil) then
		Notify:FireClient(player, { Type = "Error", Key = "TeleportFailed" })
	end
end

function SessionService:GetHostUserId()
	return hostUserId
end

function SessionService:GetDesertSlot()
	return desertSlot
end

function SessionService:IsHost(player)
	return hostUserId ~= nil and player.UserId == hostUserId
end

-- G45: lobiden birlikte gelen davetli sayısı (reserved sunucuda; yoksa 0). Ortak görev hedefi için.
function SessionService:GetInvitedCount(): number
	if session and type(session.Invited) == "table" then
		return #session.Invited
	end
	return 0
end

function SessionService:IsReserved()
	return isReserved
end

function SessionService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	Notify = remotes:WaitForChild("Notify") :: RemoteEvent
end

function SessionService:Start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player)
		lastLobbyRequest[player] = nil
		activeDirty = true
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end

	local returnRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ReturnToLobby") :: RemoteEvent
	returnRemote.OnServerEvent:Connect(onReturnToLobby)
	SafeTeleport.Failed:Connect(function(player)
		if player.Parent == Players then
			Notify:FireClient(player, { Type = "Error", Key = "TeleportFailed" })
		end
	end)

	if isReserved then
		-- Açık çöl kaydı: giriş/çıkışta en geç 1 sn içinde, değişmese de ActiveHeartbeat'te bir yenilenir.
		task.spawn(function()
			local sinceBeat = 0
			while true do
				task.wait(1)
				sinceBeat += 1
				if hostUserId and (activeDirty or sinceBeat >= LobbyConfig.ActiveHeartbeat) then
					local beat = sinceBeat >= LobbyConfig.ActiveHeartbeat
					sinceBeat = if beat then 0 else sinceBeat
					publishActive()
					if beat and session then
						SessionStore.TouchSession(serverId, session)
					end
				end
			end
		end)
		game:BindToClose(function()
			if hostUserId then
				SessionStore.RemoveActive(hostUserId, desertSlot, serverId)
			end
		end)
	end
end

return SessionService
