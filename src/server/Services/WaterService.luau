-- WaterService: kap kuşanma, vahada dolum ve dökme (PLAN.md 2, 5.3).
-- Su, kap ve Yaprak hesapları sadece sunucuda. Anlık durum Player attribute'larındadır:
-- Container, Capacity, FillTime, Water. İstemci yalnızca "dök" der, argüman göndermez.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ContainersConfig = require(Shared:WaitForChild("Config"):WaitForChild("ContainersConfig"))
local UpgradesConfig = require(Shared:WaitForChild("Config"):WaitForChild("UpgradesConfig"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local PourRequest = Remotes:WaitForChild("PourRequest") :: RemoteEvent
local Notify = Remotes:WaitForChild("Notify") :: RemoteEvent

-- Teknik sabitler (denge sayısı değil)
local FILL_STEP = 0.2 -- sn; dolum döngüsü aralığı, attribute en fazla 5 kez/sn yazılır
local ERROR_NOTIFY_INTERVAL = 1 -- sn; hata bildirimi oyuncu başına
local SPAM_WINDOW = 1 -- sn
local SPAM_LIMIT = 20 -- bu penceredeki istek sayısı aşılırsa bir kez uyarı

local WaterService = {}

local DataService
local ZoneService

type PlayerState = {
	LastPour: number,
	LastError: number,
	WindowStart: number,
	WindowCount: number,
	SpamWarned: boolean,
}
local states: { [Player]: PlayerState } = {}

local function getState(player: Player): PlayerState
	local state = states[player]
	if not state then
		state = {
			LastPour = -math.huge,
			LastError = -math.huge,
			WindowStart = 0,
			WindowCount = 0,
			SpamWarned = false,
		}
		states[player] = state
	end
	return state
end

local function notifyError(player: Player, state: PlayerState, key: string)
	local now = os.clock()
	if now - state.LastError < ERROR_NOTIFY_INTERVAL then
		return
	end
	state.LastError = now
	Notify:FireClient(player, { Type = "Error", Key = key })
end

local function getRoot(player: Player): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then
		return nil
	end
	return root
end

-- Kap kuşanma ---------------------------------------------------------------

-- Yürüyüş hızı geliştirmesi: Character Controller Library projede seçili değil (Avatar Settings'te
-- kullanıcı seçer), bu yüzden sunucuda Humanoid.WalkSpeed yazılır.
function WaterService:ApplyWalkSpeed(player: Player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	local level = player:GetAttribute(UpgradesConfig.AttributeName("WalkSpeed"))
	humanoid.WalkSpeed = GameConfig.BaseWalkSpeed * UpgradesConfig.GetMultiplier("WalkSpeed", if type(level) == "number" then level else 0)
end

-- Oyuncunun sahip olduğu en yüksek Order'lı kabı kuşanır, Carry ve FillSpeed etkisini uygular
-- ve yürüyüş hızını yeniler. Kaptaki su yeni kapasiteye göre kısılır.
function WaterService:EquipBest(player: Player)
	local data = DataService:GetData(player)
	if not data then
		return
	end
	local best = ContainersConfig.ById[GameConfig.StartingContainer]
	for _, id in data.OwnedContainers do
		local container = ContainersConfig.ById[id]
		if container and (not best or container.Order > best.Order) then
			best = container
		end
	end
	if not best then
		return
	end
	local water = player:GetAttribute("Water")
	if type(water) ~= "number" then
		water = 0
	end
	player:SetAttribute("Container", best.Id)
	local carryLevel = DataService:GetUpgradeLevel(player, "Carry")
	local fillLevel = DataService:GetUpgradeLevel(player, "FillSpeed")
	local capacity = UpgradesConfig.FloorScaled(best.Capacity, UpgradesConfig.GetMultiplier("Carry", carryLevel))
	local fillTime = best.FillTime * UpgradesConfig.GetMultiplier("FillSpeed", fillLevel)
	player:SetAttribute("Capacity", capacity)
	player:SetAttribute("FillTime", fillTime)
	player:SetAttribute("Water", math.min(water, capacity))
	WaterService:ApplyWalkSpeed(player)
end

-- Dolum ---------------------------------------------------------------------

local function fillStep(waterArea: BasePart, dt: number)
	local roots = {}
	local owners: { [Instance]: Player } = {}
	for _, player in Players:GetPlayers() do
		local root = getRoot(player)
		if root and player:GetAttribute("DataLoaded") and player:GetAttribute("Capacity") then
			table.insert(roots, root)
			owners[root] = player
		end
	end
	if #roots == 0 then
		return
	end

	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = roots

	local inside = {}
	for _, part in workspace:GetPartsInPart(waterArea, params) do
		local player = owners[part]
		if player and not inside[player] then
			inside[player] = true
			local capacity = player:GetAttribute("Capacity") :: number
			local fillTime = player:GetAttribute("FillTime") :: number
			local water = player:GetAttribute("Water")
			if type(water) ~= "number" then
				water = 0
			end
			if water < capacity and fillTime > 0 then
				player:SetAttribute("Water", math.min(capacity, water + capacity / fillTime * dt))
			end
		end
	end
end

-- Dökme ---------------------------------------------------------------------

local function onPourRequest(player: Player)
	local now = os.clock()
	local state = getState(player)

	-- Spam sayacı
	if now - state.WindowStart >= SPAM_WINDOW then
		state.WindowStart = now
		state.WindowCount = 0
		state.SpamWarned = false
	end
	state.WindowCount += 1
	if state.WindowCount > SPAM_LIMIT and not state.SpamWarned then
		state.SpamWarned = true
		warn(("[WaterService] %s dökme isteğini spamlıyor"):format(player.Name))
	end

	-- 1. veri yüklendi mi
	if not player:GetAttribute("DataLoaded") or not workspace:GetAttribute("DesertLoaded") then
		return
	end
	-- 2. bekleme süresi (ilk yield'den önce alınır; bu handler hiç yield etmez)
	if now - state.LastPour < GameConfig.PourCooldown then
		return
	end
	state.LastPour = now

	-- 3. karakter
	local root = getRoot(player)
	if not root then
		return
	end

	-- 4. su var mı
	local water = player:GetAttribute("Water")
	if type(water) ~= "number" or water ~= water or math.floor(water) < 1 then
		notifyError(player, state, "Empty")
		return
	end

	-- 5. bölge
	local zone = ZoneService:GetZoneAt(root.Position)
	if not zone then
		notifyError(player, state, "NotInZone")
		return
	end

	-- 6. su ekle
	-- Döküm noktası sunucudaki karakterden alınır, istemciden gelen hiçbir değer kullanılmaz.
	local accepted, point, reason = ZoneService:AddWater(zone, math.floor(water), player, root.Position)
	if accepted <= 0 then
		notifyError(player, state, if reason == "NoDrySand" then "NoDrySand" else "ZoneComplete")
		return
	end

	player:SetAttribute("Water", water - accepted)
	DataService:AwardLeaves(player, accepted)
	DataService:AddPoured(player, accepted)
	Notify:FireClient(player, { Type = "Poured", Amount = accepted, ZoneId = zone:GetAttribute("ZoneId"), Position = point })
end

function WaterService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	ZoneService = require(script.Parent:WaitForChild("ZoneService"))
end

function WaterService:Start()
	DataService.ProfileLoaded:Connect(function(player)
		getState(player)
		WaterService:EquipBest(player)
	end)
	for _, player in Players:GetPlayers() do
		if DataService:GetData(player) then
			getState(player)
			WaterService:EquipBest(player)
		end
	end
	-- Yeniden doğunca yürüyüş hızı korunur
	local function watchCharacters(player: Player)
		player.CharacterAdded:Connect(function(character)
			character:WaitForChild("Humanoid", 10)
			WaterService:ApplyWalkSpeed(player)
		end)
		if player.Character then
			WaterService:ApplyWalkSpeed(player)
		end
	end
	Players.PlayerAdded:Connect(watchCharacters)
	for _, player in Players:GetPlayers() do
		watchCharacters(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)

	PourRequest.OnServerEvent:Connect(onPourRequest) -- istemci argümanları yok sayılır

	task.spawn(function()
		local map = workspace:WaitForChild("Map")
		local oasis = map:WaitForChild("Oasis")
		local waterArea = oasis:WaitForChild("WaterArea") :: BasePart
		local last = os.clock()
		while true do
			task.wait(FILL_STEP)
			local now = os.clock()
			local dt = now - last
			last = now
			local ok, err = pcall(fillStep, waterArea, dt)
			if not ok then
				warn("[WaterService] dolum hatası:", err)
			end
		end
	end)
end

return WaterService
