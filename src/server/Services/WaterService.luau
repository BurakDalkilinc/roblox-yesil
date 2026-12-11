-- WaterService: kap kuşanma, vahada dolum ve dökme (PLAN.md 2, 5.3).
-- Su, kap ve Yaprak hesapları sadece sunucuda. Anlık durum Player attribute'larındadır:
-- Container, Capacity, FillTime, Water. İstemci yalnızca "dök" der, argüman göndermez.
-- G32: Pour basılı tutuldukça istemci her PourTick'te bir istek yollar. Sunucu oyuncu başına bir "dökme hakkı"
-- biriktirir (PourRate x geçen süre, en çok PourRate x PourTick x 2) ve her istekte en çok bu hakkın tam kısmını
-- döker. İstek sıklığını artırmak fazla su döktürmez. Döküm noktası her istekte karakterin o anki konumudur.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ContainersConfig = require(Shared:WaitForChild("Config"):WaitForChild("ContainersConfig"))
local UpgradesConfig = require(Shared:WaitForChild("Config"):WaitForChild("UpgradesConfig"))
local MountsConfig = require(Shared:WaitForChild("Config"):WaitForChild("MountsConfig"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local PourRequest = Remotes:WaitForChild("PourRequest") :: RemoteEvent
local Notify = Remotes:WaitForChild("Notify") :: RemoteEvent

-- Teknik sabitler (denge sayısı değil)
local FILL_STEP = 0.2 -- sn; dolum döngüsü aralığı, attribute en fazla 5 kez/sn yazılır
local ERROR_NOTIFY_INTERVAL = 1.5 -- sn; hata bildirimi oyuncu başına (G32: basılı dökümde NoDrySand tekrarlanmasın)
local MIN_REQUEST_GAP = 0.1 -- sn; bundan sık gelen dökme istekleri işlenmeden atılır (spam koruması, G32)
local STREAM_GAP = 0.6 -- sn; bundan uzun süre kabul edilmiş döküm yoksa yeni döküm başlar (G32)
local SPAM_WINDOW = 1 -- sn
local SPAM_LIMIT = 20 -- bu penceredeki istek sayısı aşılırsa bir kez uyarı

local WaterService = {}

local DataService
local ZoneService
local StructureService

type PlayerState = {
	LastPour: number, -- son işlenen istek
	LastAccepted: number, -- son kabul edilen döküm
	HoldPoured: boolean, -- bu basılı tutuşta (kesintisiz istekler) su döküldü mü (G32)
	Credit: number, -- birikmiş dökme hakkı (su, kesirli)
	CreditTime: number, -- hakkın son güncellendiği an
	StreamZone: Model?, -- süren dökümün bölgesi (G32)
	StreamAnchor: Vector3, -- süren dökümün başladığı nokta
	StreamPoured: number, -- süren dökümde dökülen su (kuru yer yarıçapını büyütür)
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
			LastAccepted = -math.huge,
			HoldPoured = false,
			Credit = 0,
			CreditTime = -math.huge,
			StreamZone = nil,
			StreamAnchor = Vector3.zero,
			StreamPoured = 0,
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
	local speed = GameConfig.BaseWalkSpeed * UpgradesConfig.GetMultiplier("WalkSpeed", if type(level) == "number" then level else 0)
	-- G21: binmişse deve çarpanı (Mounted attribute'unu MountService yazar)
	if player:GetAttribute("Mounted") == true then
		speed *= MountsConfig.GetSpeedMultiplier("Camel", player:GetAttribute(MountsConfig.AttributeName("Camel")))
	end
	humanoid.WalkSpeed = speed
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

-- G21: dolum kaynakları vahanın WaterArea'sı (bonus 0) ve vahaya BAĞLI kanalların FillArea'ları.
-- Kanal listesi sunucudaki StructureService'ten gelir, istemciden hiçbir şey okunmaz. Kanalda hız × (1 + FillBonus).
-- Kanal başına GetPartsInPart yalnızca yakınında oyuncu varsa çağrılır (en çok MaxCount = 4 kanal).
local CANAL_NEAR = 12 -- stud; kanal merkezine bu kadar yakın oyuncu yoksa kanal sorgulanmaz

local function collectSources(waterArea: BasePart, roots: { BasePart }): { { Part: BasePart, Bonus: number } }
	local sources = { { Part = waterArea, Bonus = 0 } }
	for _, structure in StructureService:GetStructures("Canal") do
		if structure.Connected then
			local visual = structure.Model:FindFirstChild("Visual")
			local area = visual and visual:FindFirstChild("FillArea")
			if area and area:IsA("BasePart") then
				local near = false
				for _, root in roots do
					if (root.Position - structure.Position).Magnitude <= CANAL_NEAR then
						near = true
						break
					end
				end
				if near then
					local bonus = structure.Stats.FillBonus
					table.insert(sources, { Part = area, Bonus = if type(bonus) == "number" then bonus else 0 })
				end
			end
		end
	end
	return sources
end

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

	-- Oyuncu başına en yüksek bonus (kaynaklar üst üste binse de bonuslar toplanmaz)
	local inside: { [Player]: number } = {}
	for _, source in collectSources(waterArea, roots) do
		for _, part in workspace:GetPartsInPart(source.Part, params) do
			local player = owners[part]
			if player and (inside[player] == nil or source.Bonus > inside[player]) then
				inside[player] = source.Bonus
			end
		end
	end
	for player, bonus in inside do
		local capacity = player:GetAttribute("Capacity") :: number
		local fillTime = player:GetAttribute("FillTime") :: number
		local water = player:GetAttribute("Water")
		if type(water) ~= "number" then
			water = 0
		end
		if water < capacity and fillTime > 0 then
			player:SetAttribute("Water", math.min(capacity, water + capacity / fillTime * (1 + bonus) * dt))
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
	-- 2. sıklık sınırı (ilk yield'den önce alınır; bu handler hiç yield etmez)
	if now - state.LastPour < MIN_REQUEST_GAP then
		return
	end
	-- İstekler PourTick aralıkla kesintisiz geliyorsa aynı basılı tutuştur, uzun aradan sonra yeni basış.
	if now - state.LastPour > GameConfig.PourTick * 2 then
		state.HoldPoured = false
	end
	state.LastPour = now

	-- 2b. dökme hakkı (G32). Uzun aradan sonra (yeni basış) hak bir tiklik miktarla başlar: kısa basış da
	-- hemen döker, art arda bas-bırak da PourRate'i geçemez.
	local rate = GameConfig.PourRate
	local tick = GameConfig.PourTick
	local elapsed = now - state.CreditTime
	if elapsed > tick * 2 then
		state.Credit = math.max(state.Credit, rate * tick)
	else
		state.Credit = math.min(state.Credit + rate * elapsed, rate * tick * 2)
	end
	state.CreditTime = now

	-- 3. karakter
	local root = getRoot(player)
	if not root then
		return
	end

	-- 4. su var mı
	local water = player:GetAttribute("Water")
	if type(water) ~= "number" or water ~= water or math.floor(water) < 1 then
		-- Kap bu basılı tutuşta boşaldıysa uyarı yok, akış sessizce biter. Boş kapla yeni basışta uyarı çıkar.
		if not state.HoldPoured then
			notifyError(player, state, "Empty")
		end
		return
	end
	local amount = math.min(math.floor(state.Credit + 1e-6), math.floor(water))
	if amount < 1 then
		return -- hak henüz birikmedi (istek çok sık)
	end

	-- 5. bölge
	local zone = ZoneService:GetZoneAt(root.Position)
	if not zone then
		notifyError(player, state, "NotInZone")
		return
	end

	-- 6. süren döküm (G32): aynı bölgede, kısa aralıkla ve dökümün kapladığı diskin içinde kalan istekler
	-- aynı dökümdür; kuru yer yarıçapı dökülen suyla büyür. Aksi halde yeni döküm başlar.
	local position = root.Position
	if
		state.StreamZone ~= zone
		or now - state.LastAccepted > STREAM_GAP
		or (Vector3.new(position.X, 0, position.Z) - state.StreamAnchor).Magnitude
			> ZoneService:GetDryCheckRadius(zone, state.StreamPoured)
	then
		state.StreamZone = zone
		state.StreamAnchor = Vector3.new(position.X, 0, position.Z)
		state.StreamPoured = 0
	end

	-- 7. su ekle
	-- Döküm noktası sunucudaki karakterden alınır, istemciden gelen hiçbir değer kullanılmaz.
	local accepted, point, reason = ZoneService:AddWater(zone, amount, player, position, state.StreamPoured)
	if accepted <= 0 then
		notifyError(player, state, if reason == "NoDrySand" then "NoDrySand" else "ZoneComplete")
		return
	end

	state.Credit = math.max(state.Credit - accepted, 0)
	state.LastAccepted = now
	state.HoldPoured = true
	state.StreamPoured += accepted
	player:SetAttribute("Water", water - accepted)
	DataService:AwardLeaves(player, accepted)
	DataService:AddPoured(player, accepted)
	Notify:FireClient(player, { Type = "Poured", Amount = accepted, ZoneId = zone:GetAttribute("ZoneId"), Position = point })
end

function WaterService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	ZoneService = require(script.Parent:WaitForChild("ZoneService"))
	StructureService = require(script.Parent:WaitForChild("StructureService"))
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
