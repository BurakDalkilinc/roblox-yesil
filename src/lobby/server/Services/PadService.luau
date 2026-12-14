-- PadService (lobi, G30): parti pedleri. Ped = workspace.Lobby.Pads.Pad_<N> (Part).
--   * Pedin üstünde duran oyuncu pede katılır (en çok PadCapacity). Pedden inen çıkar. Host = ilk katılan (Members[1]);
--     host inerse sıradaki ilk katılan host olur.
--   * Pede ilk katılınca geri sayım (Countdown) başlar, yeni gelen sıfırlamaz. Süre bitince veya host "Start" deyince
--     pedin üstündekiler birlikte ışınlanır (LobbyTeleportService:SendGroup).
--   * Ped durumu ped Part'ının attribute'larıyla yayınlanır: State ("Idle" | "Counting" | "Teleporting"), Count, Capacity,
--     EndsAt (workspace:GetServerTimeNow() cinsinden), HostUserId, Members (virgüllü UserId listesi).
--     Oyuncunun pedi Player attribute'u PadId'dedir (yoksa nil).
--   * PadAction (RemoteEvent, istemci -> sunucu): "Start" (sadece pedin host'u, geri sayımda) | "Leave".
--     Tip, değer ve sıklık sunucuda doğrulanır.
--   * Party (Player.PartyId): lobiye gelen oyuncu, aynı partiden birinin beklediği pedde yer varsa o pede konur.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SocialService = game:GetService("SocialService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LobbyConfig = require(Shared:WaitForChild("Config"):WaitForChild("LobbyConfig"))
local SessionStore = require(Shared:WaitForChild("Util"):WaitForChild("SessionStore"))

local PadService = {}

local LobbyTeleportService
local Notify: RemoteEvent
local PadAction: RemoteEvent
local spawnPart: BasePart?

type Pad = {
	Part: BasePart,
	Id: number,
	Members: { Player },
	State: string, -- "Idle" | "Selecting" | "Counting" | "Teleporting"
	Slot: number, -- 0 = seçilmedi, 1..MaxSaveSlots = host'un seçtiği dünya yuvası
	EndsAt: number,
	Token: number,
}

local pads: { Pad } = {}
local padOf: { [Player]: Pad } = {}
local blocked: { [Player]: Pad } = {} -- Leave / ışınlama sonrası: pedden inene kadar yeniden katılmaz
local teleporting: { [Player]: boolean } = {}
local fullNotified: { [Player]: Pad } = {}
local lastAction: { [Player]: number } = {}

local function now()
	return workspace:GetServerTimeNow()
end

local function getRoot(player: Player): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then
		return nil
	end
	return root
end

local function standingPad(player: Player): Pad?
	local root = getRoot(player)
	if not root then
		return nil
	end
	local pos = root.Position
	for _, pad in pads do
		local center = pad.Part.Position
		local flat = Vector3.new(pos.X - center.X, 0, pos.Z - center.Z)
		local dy = pos.Y - center.Y
		if flat.Magnitude <= LobbyConfig.PadRadius and dy >= 0 and dy <= LobbyConfig.PadHeight then
			return pad
		end
	end
	return nil
end

local function publish(pad: Pad)
	local ids = {}
	for _, m in pad.Members do
		table.insert(ids, tostring(m.UserId))
	end
	local part = pad.Part
	part:SetAttribute("State", pad.State)
	part:SetAttribute("Slot", pad.Slot)
	part:SetAttribute("Count", #pad.Members)
	part:SetAttribute("Capacity", LobbyConfig.PadCapacity)
	part:SetAttribute("EndsAt", pad.EndsAt)
	part:SetAttribute("HostUserId", if pad.Members[1] then pad.Members[1].UserId else 0)
	part:SetAttribute("Members", table.concat(ids, ","))
end

local function removeMember(pad: Pad, player: Player)
	local index = table.find(pad.Members, player)
	if index then
		table.remove(pad.Members, index)
	end
	if padOf[player] == pad then
		padOf[player] = nil
		if player.Parent == Players then
			player:SetAttribute("PadId", nil)
		end
	end
end

local function addMember(pad: Pad, player: Player)
	table.insert(pad.Members, player)
	padOf[player] = pad
	player:SetAttribute("PadId", pad.Id)
end

-- Oyuncuyu pedin dışına (lobi merkezine doğru) taşır ve pedden inene kadar yeniden katılmasını engeller.
local function moveOff(player: Player, pad: Pad)
	blocked[player] = pad
	local root = getRoot(player)
	local character = player.Character
	if not root or not character then
		return
	end
	local center = pad.Part.Position
	local target = if spawnPart then spawnPart.Position else Vector3.zero
	local dir = Vector3.new(target.X - center.X, 0, target.Z - center.Z)
	dir = if dir.Magnitude > 0.01 then dir.Unit else Vector3.new(0, 0, 1)
	local pos = center + dir * (LobbyConfig.PadRadius + 5) + Vector3.new(0, 4, 0)
	character:PivotTo(CFrame.lookAt(pos, pos + dir))
end

local function resetPad(pad: Pad)
	for _, m in table.clone(pad.Members) do
		removeMember(pad, m)
	end
	pad.State = "Idle"
	pad.Slot = 0
	pad.EndsAt = 0
	pad.Token += 1
	publish(pad)
end

-- Üye ayrılınca veya host değişince ped durumunu tutarlı tutar.
local function syncPadAfterLeave(pad: Pad, prevHost: Player?)
	if #pad.Members == 0 then
		pad.State = "Idle"
		pad.Slot = 0
		pad.EndsAt = 0
	elseif pad.Members[1] ~= prevHost then
		-- Yeni host kendi dünya yuvasını seçsin
		pad.State = "Selecting"
		pad.Slot = 0
		pad.EndsAt = 0
	end
end

local function launch(pad: Pad)
	if pad.State ~= "Counting" or #pad.Members == 0 or not SessionStore.IsValidSlot(pad.Slot) then
		return
	end
	pad.State = "Teleporting"
	pad.Token += 1
	local token = pad.Token
	local group = table.clone(pad.Members)
	local host = group[1]
	local slot = pad.Slot
	for _, m in group do
		teleporting[m] = true
	end
	publish(pad)

	task.spawn(function()
		local status = LobbyTeleportService:SendGroup(host, group, slot)
		if status == "ok" then
			-- Işınlanma başladı: oyuncular sunucudan çıkınca biter. Süre dolarsa kalanlar serbest kalır.
			local deadline = os.clock() + LobbyConfig.TeleportTimeout
			while os.clock() < deadline do
				local anyLeft = false
				for _, m in group do
					if m.Parent == Players and teleporting[m] then
						anyLeft = true
						break
					end
				end
				if not anyLeft then
					break
				end
				task.wait(0.5)
			end
		end
		for _, m in group do
			if m.Parent == Players and teleporting[m] then
				teleporting[m] = nil
				if status ~= "studio" and status ~= "ok" then
					Notify:FireClient(m, { Type = "Error", Key = status })
				elseif status == "ok" then
					Notify:FireClient(m, { Type = "Error", Key = "TeleportFailed" })
				end
				moveOff(m, pad)
			end
		end
		if pad.Token == token then
			resetPad(pad)
		end
	end)
end

local function poll()
	local standing: { [Player]: Pad } = {}
	for _, player in Players:GetPlayers() do
		if teleporting[player] then
			continue
		end
		local pad = standingPad(player)
		if blocked[player] then
			if pad ~= blocked[player] then
				blocked[player] = nil
			else
				continue
			end
		end
		if pad then
			standing[player] = pad
		elseif fullNotified[player] then
			fullNotified[player] = nil
		end
	end

	local t = now()
	for _, pad in pads do
		local changed = false
		if pad.State ~= "Teleporting" then
			local prevHost = pad.Members[1]
			for i = #pad.Members, 1, -1 do
				local m = pad.Members[i]
				if m.Parent ~= Players or standing[m] ~= pad then
					removeMember(pad, m)
					changed = true
				end
			end
			for player, p in standing do
				if p == pad and padOf[player] ~= pad then
					if #pad.Members < LobbyConfig.PadCapacity then
						addMember(pad, player)
						changed = true
					elseif fullNotified[player] ~= pad then
						fullNotified[player] = pad
						Notify:FireClient(player, { Type = "Error", Key = "PadFull" })
					end
				end
			end
			if #pad.Members == 0 and pad.State ~= "Idle" then
				pad.State = "Idle"
				pad.Slot = 0
				pad.EndsAt = 0
				changed = true
			elseif #pad.Members > 0 and pad.State == "Idle" then
				-- İlk oyuncu gelince host slot seçene kadar bekle
				pad.State = "Selecting"
				pad.Slot = 0
				pad.EndsAt = 0
				changed = true
			elseif #pad.Members > 0 and prevHost ~= nil and pad.Members[1] ~= prevHost then
				-- Host ayrıldı, sıradaki yeni host kendi dünya yuvasını seçsin
				pad.State = "Selecting"
				pad.Slot = 0
				pad.EndsAt = 0
				changed = true
			end
		end
		if changed then
			publish(pad)
		end
		if pad.State == "Counting" and t >= pad.EndsAt then
			launch(pad)
		end
	end
end

local function onPadAction(player: Player, action: unknown, arg: unknown)
	local clock = os.clock()
	if clock - (lastAction[player] or -math.huge) < LobbyConfig.PadActionCooldown then
		return
	end
	lastAction[player] = clock
	if type(action) ~= "string" then
		return
	end
	local pad = padOf[player]
	if not pad or (pad.State ~= "Selecting" and pad.State ~= "Counting") then
		return
	end
	if action == "SelectSlot" then
		if pad.Members[1] == player and SessionStore.IsValidSlot(arg) then
			pad.Slot = arg :: number
			pad.State = "Counting"
			pad.EndsAt = now() + LobbyConfig.Countdown
			publish(pad)
		end
	elseif action == "ChangeSlot" then
		if pad.Members[1] == player and pad.State == "Counting" then
			pad.State = "Selecting"
			pad.Slot = 0
			pad.EndsAt = 0
			publish(pad)
		end
	elseif action == "Start" then
		if pad.Members[1] == player and pad.State == "Counting" then
			launch(pad)
		end
	elseif action == "Leave" then
		local prevHost = pad.Members[1]
		removeMember(pad, player)
		moveOff(player, pad)
		syncPadAfterLeave(pad, prevHost)
		publish(pad)
	end
end

-- Party: aynı partiden birinin beklediği pedde yer varsa oyuncuyu o pede koyar.
local function routeParty(player: Player)
	local partyId = player.PartyId
	if partyId == "" then
		return
	end
	local ok, mates = pcall(function()
		return SocialService:GetPlayersByPartyId(partyId)
	end)
	if not ok or type(mates) ~= "table" then
		return
	end
	for _, mate in mates do
		local pad = padOf[mate]
		if
			mate ~= player
			and pad
			and (pad.State == "Selecting" or pad.State == "Counting")
			and #pad.Members < LobbyConfig.PadCapacity
		then
			local character = player.Character
			if character then
				local pos = pad.Part.Position + Vector3.new(0, 4, 0)
				character:PivotTo(CFrame.new(pos))
			end
			return
		end
	end
end

local function onPlayerAdded(player: Player)
	player.CharacterAdded:Once(function(character)
		character:WaitForChild("HumanoidRootPart", 10)
		task.wait(0.5)
		if player.Parent == Players then
			routeParty(player)
		end
	end)
end

-- Arayüz -----------------------------------------------------------------

-- Oyuncuyu bulunduğu pedden çıkarır (ör. "Join friend" ile tek başına ışınlanırken).
function PadService:RemovePlayer(player: Player)
	local pad = padOf[player]
	if pad and pad.State ~= "Teleporting" then
		local prevHost = pad.Members[1]
		removeMember(pad, player)
		blocked[player] = pad
		syncPadAfterLeave(pad, prevHost)
		publish(pad)
	end
end

function PadService:SetTeleporting(player: Player, value: boolean)
	teleporting[player] = if value then true else nil
end

function PadService:IsTeleporting(player: Player): boolean
	return teleporting[player] == true
end

-- Test için: ped durumunun özeti.
function PadService:_Snapshot()
	local out = {}
	for _, pad in pads do
		local names = {}
		for _, m in pad.Members do
			table.insert(names, m.Name)
		end
		table.insert(out, { Id = pad.Id, State = pad.State, Slot = pad.Slot, Members = names, EndsAt = pad.EndsAt })
	end
	return out
end

function PadService:Init()
	LobbyTeleportService = require(script.Parent:WaitForChild("LobbyTeleportService"))
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	Notify = remotes:WaitForChild("Notify") :: RemoteEvent
	PadAction = remotes:WaitForChild("PadAction") :: RemoteEvent
	local lobby = workspace:WaitForChild("Lobby")
	local folder = lobby:WaitForChild("Pads")
	for i = 1, LobbyConfig.PadCount do
		local part = folder:WaitForChild("Pad_" .. i) :: BasePart
		table.insert(pads, { Part = part, Id = i, Members = {}, State = "Idle", Slot = 0, EndsAt = 0, Token = 0 })
	end
	spawnPart = lobby:FindFirstChild("SpawnLocation") :: BasePart?
end

function PadService:Start()
	for _, pad in pads do
		publish(pad)
	end
	PadAction.OnServerEvent:Connect(onPadAction)
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		local pad = padOf[player]
		if pad then
			local prevHost = pad.Members[1]
			removeMember(pad, player)
			if pad.State ~= "Teleporting" then
				syncPadAfterLeave(pad, prevHost)
			end
			publish(pad)
		end
		blocked[player] = nil
		teleporting[player] = nil
		fullNotified[player] = nil
		lastAction[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(LobbyConfig.PadPollInterval)
			local ok, err = pcall(poll)
			if not ok then
				warn("[PadService] poll hatası:", err)
			end
		end
	end)
end

return PadService
