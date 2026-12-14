--!strict
-- AdminService: sunucu yetkili admin işlemleri (ReplicatedStorage.Remotes.AdminAction).
-- Yetkilendirme yalnızca sunucuda UserId + game.CreatorId ile yapılır; Player attribute'u (IsAdmin)
-- sadece istemci UI görünürlüğü içindir ve asla yetki kontrolünde kullanılmaz.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local AdminConfig = require(Config:WaitForChild("AdminConfig"))
local GameConfig = require(Config:WaitForChild("GameConfig"))
local ContainersConfig = require(Config:WaitForChild("ContainersConfig"))
local UpgradesConfig = require(Config:WaitForChild("UpgradesConfig"))
local MountsConfig = require(Config:WaitForChild("MountsConfig"))
local HoseConfig = require(Config:WaitForChild("HoseConfig"))
local ZonesConfig = require(Config:WaitForChild("ZonesConfig"))

local AdminService = {}

local DataService: any
local WaterService: any
local WeatherService: any
local ZoneService: any
local BoostService: any
local MountService: any

local AdminAction: RemoteFunction
local Notify: RemoteEvent

type AbuseRecord = {
	WindowStart: number,
	Count: number,
}

local lastAction: { [Player]: number } = {}
local inFlight: { [Player]: boolean } = {}
local unauthorizedTrack: { [Player]: AbuseRecord } = {}
local adminSpeed: { [Player]: number } = {}

------------------------------------------------------------------------
-- Doğrulama yardımcıları
------------------------------------------------------------------------

local function isFiniteNumber(value: unknown): boolean
	return type(value) == "number"
		and value == value
		and value ~= math.huge
		and value ~= -math.huge
end

local function isSafeInteger(value: unknown): boolean
	return isFiniteNumber(value) and math.floor(value :: number) == value
end

local function truncateInt(value: number): number
	if value >= 0 then
		return math.floor(value)
	end
	return math.ceil(value)
end

-- Saf sunucu yetki kontrolü (UserId üzerinden). Attribute asla okunmaz.
local function isAuthorizedUserId(userId: unknown): boolean
	return AdminConfig.IsAuthorizedUserId(userId)
end

local function isAuthorized(player: unknown): boolean
	if typeof(player) ~= "Instance" or not (player :: Instance):IsA("Player") then
		return false
	end
	local p = player :: Player
	if p.Parent ~= Players then
		return false
	end
	return AdminConfig.IsAdmin(p)
end

local function fail(code: string): { Ok: boolean, Error: string }
	return { Ok = false, Error = code }
end

local function trimControlText(raw: string): string
	local cleaned = string.gsub(raw, "%c", " ")
	return string.match(cleaned, "^%s*(.-)%s*$") or ""
end

local function sanitizeActionForLog(action: unknown): string
	if type(action) == "string" then
		local clean = trimControlText(string.sub(action, 1, 64))
		if #clean == 0 then
			return "<empty>"
		end
		return string.sub(clean, 1, 40)
	end
	return typeof(action)
end

local function recordUnauthorized(player: unknown, action: unknown)
	if typeof(player) ~= "Instance" or not (player :: Instance):IsA("Player") then
		return
	end
	local p = player :: Player
	if p.Parent ~= Players then
		return
	end
	local now = os.clock()
	local rec = unauthorizedTrack[p]
	if not rec or now - rec.WindowStart >= AdminConfig.UnauthorizedWindow then
		rec = { WindowStart = now, Count = 0 }
		unauthorizedTrack[p] = rec
	end
	rec.Count += 1
	warn(
		string.format(
			"[AdminAudit] UNAUTHORIZED %s (%d) count=%d action=%s",
			p.Name,
			p.UserId,
			rec.Count,
			sanitizeActionForLog(action)
		)
	)
	if rec.Count >= AdminConfig.UnauthorizedKickThreshold then
		p:Kick(AdminConfig.UnauthorizedKickReason)
	end
end

local function resolveTargetPlayer(admin: Player, rawTargetId: unknown, required: boolean): (Player?, string?)
	if rawTargetId == nil then
		if required then
			return nil, "InvalidTarget"
		end
		return admin, nil
	end
	if not isSafeInteger(rawTargetId) or (rawTargetId :: number) <= 0 then
		return nil, "InvalidTarget"
	end
	local target = Players:GetPlayerByUserId(rawTargetId :: number)
	if not target or target.Parent ~= Players then
		return nil, "PlayerNotFound"
	end
	return target, nil
end

local function getAliveCharacter(player: Player): (Model?, BasePart?)
	local character = player.Character
	if not character then
		return nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then
		return nil, nil
	end
	return character, root
end

local function safePivot(target: Player, destCFrame: CFrame): boolean
	local character, root = getAliveCharacter(target)
	if not character or not root then
		return false
	end
	if MountService and MountService:IsMounted(target) then
		MountService:Dismount(target, true)
	end
	if WaterService and WaterService:IsHoseAttached(target) then
		WaterService:DetachHose(target)
	end
	-- Dismount sonrası karakteri tekrar doğrula
	character, root = getAliveCharacter(target)
	if not character or not root then
		return false
	end
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	character:PivotTo(destCFrame)
	return true
end

------------------------------------------------------------------------
-- İşlem işleyicileri (yalnızca doğrulanmış admin çağırır)
------------------------------------------------------------------------

local handlers: { [string]: (Player, { [string]: any }) -> { [string]: any } } = {}

handlers.GetPlayers = function(_admin: Player, _payload: { [string]: any })
	local list = {}
	for _, p in Players:GetPlayers() do
		local data = DataService:GetData(p)
		local leaves = if data and type(data.Leaves) == "number"
			then data.Leaves
			else (if type(p:GetAttribute("Leaves")) == "number" then p:GetAttribute("Leaves") :: number else 0)
		local container = p:GetAttribute("Container")
		if type(container) ~= "string" or #container == 0 then
			container = GameConfig.StartingContainer
		end
		table.insert(list, {
			UserId = p.UserId,
			Name = p.Name,
			DisplayName = p.DisplayName,
			Leaves = leaves,
			Container = container,
		})
	end
	table.sort(list, function(a, b)
		if a.Name ~= b.Name then
			return a.Name < b.Name
		end
		return a.UserId < b.UserId
	end)
	return { Ok = true, Players = list }
end

handlers.AddLeaves = function(admin: Player, payload: { [string]: any })
	local rawAmount = payload.Amount
	if not isFiniteNumber(rawAmount) then
		return fail("InvalidAmount")
	end
	local target, err = resolveTargetPlayer(admin, payload.TargetUserId, false)
	if not target then
		return fail(err or "InvalidTarget")
	end
	local data = DataService:GetData(target)
	if not data then
		return fail("DataNotLoaded")
	end

	local amount = math.clamp(truncateInt(rawAmount :: number), -AdminConfig.MaxLeavesDelta, AdminConfig.MaxLeavesDelta)
	local applied = 0
	if amount > 0 then
		if not DataService:AddLeaves(target, amount) then
			return fail("Failed")
		end
		applied = amount
	elseif amount < 0 then
		local current = math.max(0, math.floor(data.Leaves))
		local spend = math.min(-amount, current)
		if spend > 0 then
			if not DataService:TrySpendLeaves(target, spend) then
				return fail("Failed")
			end
			applied = -spend
		end
	end

	return {
		Ok = true,
		TargetUserId = target.UserId,
		Delta = applied,
		Leaves = data.Leaves,
	}
end

handlers.RefillWater = function(admin: Player, payload: { [string]: any })
	local target, err = resolveTargetPlayer(admin, payload.TargetUserId, false)
	if not target then
		return fail(err or "InvalidTarget")
	end
	if not DataService:GetData(target) then
		return fail("DataNotLoaded")
	end
	local cap = target:GetAttribute("Capacity")
	if not isFiniteNumber(cap) or (cap :: number) <= 0 then
		WaterService:EquipBest(target)
		cap = target:GetAttribute("Capacity")
	end
	if not isFiniteNumber(cap) or (cap :: number) <= 0 then
		return fail("DataNotLoaded")
	end
	local capacity = cap :: number
	target:SetAttribute("Water", capacity)
	return {
		Ok = true,
		TargetUserId = target.UserId,
		Water = capacity,
		Capacity = capacity,
	}
end

handlers.UnlockAllContainers = function(admin: Player, payload: { [string]: any })
	local target, err = resolveTargetPlayer(admin, payload.TargetUserId, false)
	if not target then
		return fail(err or "InvalidTarget")
	end
	local data = DataService:GetData(target)
	if not data then
		return fail("DataNotLoaded")
	end
	for _, def in ContainersConfig.List do
		if not table.find(data.OwnedContainers, def.Id) then
			table.insert(data.OwnedContainers, def.Id)
		end
	end
	DataService:MarkDirty(target)
	DataService:PublishOwned(target)
	WaterService:EquipBest(target)
	return {
		Ok = true,
		TargetUserId = target.UserId,
		Container = target:GetAttribute("Container") or GameConfig.StartingContainer,
	}
end

handlers.MaxUpgrades = function(admin: Player, payload: { [string]: any })
	local target, err = resolveTargetPlayer(admin, payload.TargetUserId, false)
	if not target then
		return fail(err or "InvalidTarget")
	end
	local data = DataService:GetData(target)
	if not data then
		return fail("DataNotLoaded")
	end
	for _, u in UpgradesConfig.List do
		DataService:SetUpgradeLevel(target, u.Id, u.MaxLevel)
	end
	for _, m in MountsConfig.List do
		DataService:SetMountLevel(target, m.Id, m.MaxLevel)
	end
	DataService:SetHoseLevel(target, HoseConfig.MaxLevel)
	WaterService:EquipBest(target)
	return {
		Ok = true,
		TargetUserId = target.UserId,
	}
end

handlers.StartRain = function(_admin: Player, payload: { [string]: any })
	local duration = AdminConfig.RainDuration.Default
	if payload.Duration ~= nil then
		if not isFiniteNumber(payload.Duration) then
			return fail("InvalidDuration")
		end
		duration = math.clamp(math.floor(payload.Duration :: number), AdminConfig.RainDuration.Min, AdminConfig.RainDuration.Max)
	end
	if workspace:GetAttribute("StormState") ~= "Clear" then
		WeatherService:StopStorm()
	end
	local started = WeatherService:StartRain(0, duration)
	if not started then
		return fail("WeatherBusy")
	end
	return { Ok = true, Duration = duration }
end

handlers.StartStorm = function(_admin: Player, payload: { [string]: any })
	local duration = AdminConfig.StormDuration.Default
	if payload.Duration ~= nil then
		if not isFiniteNumber(payload.Duration) then
			return fail("InvalidDuration")
		end
		duration = math.clamp(math.floor(payload.Duration :: number), AdminConfig.StormDuration.Min, AdminConfig.StormDuration.Max)
	end
	if workspace:GetAttribute("RainState") ~= "Clear" then
		WeatherService:StopRain()
	end
	if workspace:GetAttribute("StormState") ~= "Clear" then
		WeatherService:StopStorm()
	end
	local started = WeatherService:StartStorm(0, duration)
	if not started then
		return fail("WeatherBusy")
	end
	return { Ok = true, Duration = duration }
end

handlers.ClearWeather = function(_admin: Player, _payload: { [string]: any })
	WeatherService:StopRain()
	WeatherService:StopStorm()
	return { Ok = true }
end

handlers.SetTime = function(_admin: Player, payload: { [string]: any })
	if not isFiniteNumber(payload.Hour) then
		return fail("InvalidHour")
	end
	local hour = math.clamp(payload.Hour :: number, 0, 24)
	if not WeatherService:SetTimeOfDay(hour) then
		return fail("InvalidHour")
	end
	return { Ok = true, Hour = hour }
end

handlers.CompleteZone = function(admin: Player, payload: { [string]: any })
	local zone: Model? = nil
	if payload.ZoneId ~= nil then
		if not isSafeInteger(payload.ZoneId) then
			return fail("InvalidZone")
		end
		local zoneId = payload.ZoneId :: number
		if not ZonesConfig.ById[zoneId] then
			return fail("InvalidZone")
		end
		zone = ZoneService:GetZoneById(zoneId)
	else
		local _, root = getAliveCharacter(admin)
		if not root then
			return fail("NoCharacter")
		end
		zone = ZoneService:GetZoneAt(root.Position)
		if not zone then
			return fail("NotInZone")
		end
	end

	if not zone or not zone.Parent then
		return fail("ZoneNotFound")
	end
	if zone:GetAttribute("Completed") == true then
		return fail("AlreadyCompleted")
	end

	local zoneId = zone:GetAttribute("ZoneId")
	local def = if type(zoneId) == "number" then ZonesConfig.ById[zoneId] else nil
	if not def then
		return fail("ZoneNotFound")
	end
	local required = zone:GetAttribute("Required")
	local reqNum = if type(required) == "number" and required > 0 then required else def.Required
	local target = ZonesConfig.GetTarget(reqNum)
	local progress = zone:GetAttribute("Progress")
	local progNum = if type(progress) == "number" then progress else 0
	local needed = math.max(1, target - progNum)
	local center = ZonesConfig.GetCenter(def)

	local accepted, reason = ZoneService:AddAutoWater(zone, needed, center, false)
	if accepted <= 0 and zone:GetAttribute("Completed") ~= true then
		return fail(reason or "Failed")
	end
	return {
		Ok = true,
		ZoneId = zoneId,
		Accepted = accepted,
	}
end

handlers.Teleport = function(admin: Player, payload: { [string]: any })
	local mode = payload.Mode
	if type(mode) ~= "string" then
		return fail("InvalidMode")
	end
	local _, adminRoot = getAliveCharacter(admin)
	if not adminRoot then
		return fail("NoCharacter")
	end

	local destCF: CFrame
	if mode == "Oasis" then
		local pos = AdminConfig.TeleportOasisPos
		destCF = CFrame.lookAt(pos, Vector3.new(0, pos.Y, 0))
	elseif mode == "Zone" then
		if not isSafeInteger(payload.ZoneId) then
			return fail("InvalidZone")
		end
		local def = ZonesConfig.ById[payload.ZoneId :: number]
		if not def then
			return fail("InvalidZone")
		end
		local center = ZonesConfig.GetCenter(def)
		destCF = CFrame.new(center.X, AdminConfig.TeleportZoneY, center.Z)
	elseif mode == "Player" then
		local target, err = resolveTargetPlayer(admin, payload.TargetUserId, true)
		if not target then
			return fail(err or "InvalidTarget")
		end
		if target == admin then
			return fail("CannotTargetSelf")
		end
		local _, targetRoot = getAliveCharacter(target)
		if not targetRoot then
			return fail("TargetNoCharacter")
		end
		local right = Vector3.new(targetRoot.CFrame.RightVector.X, 0, targetRoot.CFrame.RightVector.Z)
		local dir = if right.Magnitude > 1e-3 then right.Unit else Vector3.xAxis
		local pos = targetRoot.Position + dir * AdminConfig.TeleportSideOffset + Vector3.new(0, 0.5, 0)
		destCF = CFrame.lookAt(pos, Vector3.new(targetRoot.Position.X, pos.Y, targetRoot.Position.Z))
	else
		return fail("InvalidMode")
	end

	if not safePivot(admin, destCF) then
		return fail("NoCharacter")
	end
	return { Ok = true, Mode = mode }
end

handlers.BringPlayer = function(admin: Player, payload: { [string]: any })
	local target, err = resolveTargetPlayer(admin, payload.TargetUserId, true)
	if not target then
		return fail(err or "InvalidTarget")
	end
	if target == admin then
		return fail("CannotTargetSelf")
	end
	local _, adminRoot = getAliveCharacter(admin)
	if not adminRoot then
		return fail("NoCharacter")
	end
	local _, targetRoot = getAliveCharacter(target)
	if not targetRoot then
		return fail("TargetNoCharacter")
	end

	local right = Vector3.new(adminRoot.CFrame.RightVector.X, 0, adminRoot.CFrame.RightVector.Z)
	local dir = if right.Magnitude > 1e-3 then right.Unit else Vector3.xAxis
	local pos = adminRoot.Position + dir * AdminConfig.TeleportSideOffset + Vector3.new(0, 0.5, 0)
	local destCF = CFrame.lookAt(pos, Vector3.new(adminRoot.Position.X, pos.Y, adminRoot.Position.Z))

	if not safePivot(target, destCF) then
		return fail("TargetNoCharacter")
	end
	return { Ok = true, TargetUserId = target.UserId }
end

handlers.SetSpeed = function(admin: Player, payload: { [string]: any })
	if not isFiniteNumber(payload.Multiplier) then
		return fail("InvalidMultiplier")
	end
	local mult = math.clamp(payload.Multiplier :: number, AdminConfig.MinSpeedMultiplier, AdminConfig.MaxSpeedMultiplier)
	if mult <= 1 then
		adminSpeed[admin] = nil
	else
		adminSpeed[admin] = mult
	end
	BoostService:NotifyChanged()
	WaterService:ApplyWalkSpeed(admin)
	return { Ok = true, Multiplier = mult }
end

handlers.KickPlayer = function(admin: Player, payload: { [string]: any })
	local target, err = resolveTargetPlayer(admin, payload.TargetUserId, true)
	if not target then
		return fail(err or "InvalidTarget")
	end
	if target == admin then
		return fail("CannotKickSelf")
	end
	if isAuthorized(target) then
		return fail("CannotKickAdmin")
	end

	local reason = AdminConfig.DefaultKickReason
	if payload.Reason ~= nil then
		if type(payload.Reason) ~= "string" then
			return fail("InvalidReason")
		end
		local rawReason = payload.Reason :: string
		if #rawReason > AdminConfig.MaxKickReasonLen * 4 then
			return fail("InvalidReason")
		end
		local trimmed = trimControlText(rawReason)
		if #trimmed > 0 then
			if #trimmed > AdminConfig.MaxKickReasonLen then
				trimmed = string.sub(trimmed, 1, AdminConfig.MaxKickReasonLen)
			end
			reason = trimmed
		end
	end

	target:Kick(reason)
	return { Ok = true, TargetUserId = target.UserId }
end

handlers.Announce = function(admin: Player, payload: { [string]: any })
	if type(payload.Text) ~= "string" then
		return fail("InvalidText")
	end
	local rawText = payload.Text :: string
	if #rawText > AdminConfig.MaxAnnouncementLen * 4 then
		return fail("InvalidText")
	end
	local clean = trimControlText(rawText)
	if #clean == 0 or #clean > AdminConfig.MaxAnnouncementLen then
		return fail("InvalidText")
	end

	-- Metin asla filtrelenmeden yayınlanmaz (TextService:FilterStringAsync)
	local okFilter, filtered = pcall(function()
		local filterResult = TextService:FilterStringAsync(clean, admin.UserId)
		return filterResult:GetNonChatStringForBroadcastAsync()
	end)
	if not okFilter or type(filtered) ~= "string" or #filtered == 0 then
		warn("[AdminService] TextService filter failed:", filtered)
		return fail("FilterFailed")
	end

	Notify:FireAllClients({
		Type = "AdminAnnouncement",
		Text = filtered,
	})
	return { Ok = true, Text = filtered }
end

------------------------------------------------------------------------
-- Ana istek yönlendiricisi
------------------------------------------------------------------------

local function handleInvoke(player: unknown, action: unknown, payload: unknown): { [string]: any }
	-- 1. Yetki kontrolü her şeyden ÖNCE (attribute asla okunmaz)
	if not isAuthorized(player) then
		recordUnauthorized(player, action)
		return fail("Unauthorized")
	end
	local admin = player :: Player

	-- 2. Hız sınırı ve eşzamanlılık kilidi (ilk yield'den ÖNCE alınır)
	local now = os.clock()
	if inFlight[admin] or now - (lastAction[admin] or -math.huge) < AdminConfig.ActionCooldown then
		return fail("Cooldown")
	end
	lastAction[admin] = now
	inFlight[admin] = true

	-- 3. İşlem adı ve payload şekli doğrulaması
	if type(action) ~= "string" or AdminConfig.AllowedActions[action] ~= true then
		inFlight[admin] = nil
		return fail("InvalidAction")
	end
	local actionName = action :: string
	local handler = handlers[actionName]
	if not handler then
		inFlight[admin] = nil
		return fail("InvalidAction")
	end
	if payload ~= nil and type(payload) ~= "table" then
		inFlight[admin] = nil
		return fail("InvalidPayload")
	end
	local safePayload = if type(payload) == "table" then payload :: { [string]: any } else {}

	-- 4. Denetim günlüğü ve korumalı çalıştırma
	print("[AdminAudit] " .. admin.Name .. " (" .. tostring(admin.UserId) .. ") -> " .. actionName)

	local ok, result = pcall(handler, admin, safePayload)
	inFlight[admin] = nil

	if not ok then
		warn("[AdminService] action error:", actionName, result)
		return fail("InternalError")
	end
	if type(result) ~= "table" then
		return fail("InternalError")
	end
	return result
end

------------------------------------------------------------------------
-- Yaşam döngüsü (Init / Start)
------------------------------------------------------------------------

local function onPlayerAdded(player: Player)
	-- Sadece istemci UI görünürlüğü için; sunucu yetki kontrolünde asla okunmaz
	player:SetAttribute("IsAdmin", isAuthorized(player))
end

local function onPlayerRemoving(player: Player)
	lastAction[player] = nil
	inFlight[player] = nil
	unauthorizedTrack[player] = nil
	adminSpeed[player] = nil
end

function AdminService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	WaterService = require(script.Parent:WaitForChild("WaterService"))
	WeatherService = require(script.Parent:WaitForChild("WeatherService"))
	ZoneService = require(script.Parent:WaitForChild("ZoneService"))
	BoostService = require(script.Parent:WaitForChild("BoostService"))
	MountService = require(script.Parent:WaitForChild("MountService"))

	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	Notify = remotes:WaitForChild("Notify") :: RemoteEvent

	local existing = remotes:FindFirstChild("AdminAction")
	if existing and existing:IsA("RemoteFunction") then
		AdminAction = existing
	else
		local rf = Instance.new("RemoteFunction")
		rf.Name = "AdminAction"
		rf.Parent = remotes
		AdminAction = rf
	end
end

function AdminService:Start()
	BoostService:RegisterSource("AdminSpeed", function(player: Player)
		local mult = adminSpeed[player]
		if mult and mult > 1 then
			return { Speed = mult }
		end
		return nil
	end)

	AdminAction.OnServerInvoke = function(player: Player, action: any, payload: any)
		return handleInvoke(player, action, payload)
	end

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

-- Test kancaları (yalnızca sunucu içi doğrulama / security-qa)
function AdminService:_TestInvoke(player: any, action: any, payload: any): { [string]: any }
	return handleInvoke(player, action, payload)
end

function AdminService:_IsAuthorizedUserId(userId: any): boolean
	return isAuthorizedUserId(userId)
end

return AdminService
