-- ZoneService (G04): bölge tespiti, su ekleme, tamamlanma, bonus, açılma, bitkiler.
-- Karo renkleri istemcide çizilir (ZoneController); sunucu sadece attribute günceller.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Notify = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Notify") :: RemoteEvent

local ZoneService = {}
ZoneService.ZoneCompleted = Signal.new() -- (zone: Model, zoneId: number)

local DataService
local SessionService
local zonesFolder: Folder? = nil

local function getZonesFolder()
	if zonesFolder and zonesFolder.Parent then
		return zonesFolder
	end
	local map = workspace:FindFirstChild("Map")
	zonesFolder = map and map:FindFirstChild("Zones") :: Folder?
	return zonesFolder
end

function ZoneService:GetZoneById(id: number): Model?
	local folder = getZonesFolder()
	if not folder then
		return nil
	end
	for _, zone in folder:GetChildren() do
		if zone:IsA("Model") and zone:GetAttribute("ZoneId") == id then
			return zone
		end
	end
	return nil
end

-- Açılma kuralı: UnlockedBy yoksa veya o bölge tamamlandıysa açık.
local function recomputeUnlocked()
	local folder = getZonesFolder()
	if not folder then
		return
	end
	for _, zone in folder:GetChildren() do
		local id = zone:GetAttribute("ZoneId")
		local def = id and ZonesConfig.ById[id]
		if def then
			local unlocked = true
			if def.UnlockedBy ~= nil then
				local parent = ZoneService:GetZoneById(def.UnlockedBy)
				unlocked = parent ~= nil and parent:GetAttribute("Completed") == true
			end
			zone:SetAttribute("Unlocked", unlocked)
		end
	end
end

-- Bitkiler -------------------------------------------------------------

local function newPart(parent: Instance, name: string, shape: Enum.PartType, size: Vector3, cf: CFrame, color: Color3)
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = shape
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function pick(rng: Random, list: { Color3 }): Color3
	return list[rng:NextInteger(1, #list)]
end

-- Silindirin ekseni X'tedir; dikey durması için Z etrafında 90 derece döndürülür.
local UPRIGHT = CFrame.Angles(0, 0, math.rad(90))

local function buildTree(parent: Instance, rng: Random, pos: Vector3)
	local model = Instance.new("Model")
	model.Name = "Tree"
	local h = rng:NextNumber(5, 7.5)
	local trunk = newPart(model, "Trunk", Enum.PartType.Cylinder, Vector3.new(h, 1.1, 1.1), CFrame.new(pos + Vector3.new(0, h / 2, 0)) * UPRIGHT, GameConfig.TrunkColor)
	trunk.CanCollide = true
	local leaf = pick(rng, GameConfig.LeafColors)
	if rng:NextInteger(1, 2) == 1 then
		local d = rng:NextNumber(4.5, 6)
		newPart(model, "Canopy", Enum.PartType.Ball, Vector3.new(d, d * 0.9, d), CFrame.new(pos + Vector3.new(0, h + d * 0.3, 0)), leaf)
	else
		-- low-poly çam: üst üste iki döndürülmüş blok
		local d = rng:NextNumber(4.5, 5.5)
		local yaw = CFrame.Angles(0, math.rad(45), 0)
		newPart(model, "CanopyLow", Enum.PartType.Block, Vector3.new(d, d * 0.7, d), CFrame.new(pos + Vector3.new(0, h + 0.2, 0)) * yaw, leaf)
		newPart(model, "CanopyHigh", Enum.PartType.Block, Vector3.new(d * 0.6, d * 0.6, d * 0.6), CFrame.new(pos + Vector3.new(0, h + d * 0.7, 0)) * yaw, leaf)
	end
	model.Parent = parent
end

local function buildBush(parent: Instance, rng: Random, pos: Vector3)
	local model = Instance.new("Model")
	model.Name = "Bush"
	local d = rng:NextNumber(2.4, 3.4)
	newPart(model, "Body", Enum.PartType.Ball, Vector3.new(d, d * 0.7, d), CFrame.new(pos + Vector3.new(0, d * 0.3, 0)), pick(rng, GameConfig.LeafColors))
	model.Parent = parent
end

local function buildFlower(parent: Instance, rng: Random, pos: Vector3)
	local model = Instance.new("Model")
	model.Name = "Flower"
	local h = rng:NextNumber(GameConfig.FlowerStemHeight.Min, GameConfig.FlowerStemHeight.Max)
	local w = GameConfig.FlowerStemWidth
	local d = GameConfig.FlowerBloomSize
	newPart(model, "Stem", Enum.PartType.Cylinder, Vector3.new(h, w, w), CFrame.new(pos + Vector3.new(0, h / 2, 0)) * UPRIGHT, GameConfig.LeafColors[2])
	newPart(model, "Bloom", Enum.PartType.Ball, Vector3.new(d, d, d), CFrame.new(pos + Vector3.new(0, h + d * 0.3, 0)), pick(rng, GameConfig.FlowerColors))
	model.Parent = parent
end

-- Aynı bölge her yüklemede aynı bitkileri aynı yerde alır (tohum = ZoneId).
local function buildPlants(zone: Model)
	local id = zone:GetAttribute("ZoneId")
	local bounds = zone:FindFirstChild("Bounds") :: BasePart?
	local tiles = zone:FindFirstChild("Tiles")
	if not id or not bounds or not tiles then
		return
	end
	local existing = zone:FindFirstChild("Plants")
	if existing and #existing:GetChildren() > 0 then
		return
	end
	if existing then
		existing:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "Plants"

	local rng = Random.new(id)
	local cfg = GameConfig.PlantsPerZone
	local count = rng:NextInteger(cfg.Min, cfg.Max)
	local halfX = bounds.Size.X / 2 - GameConfig.PlantMargin
	local halfZ = bounds.Size.Z / 2 - GameConfig.PlantMargin
	local spacing2 = GameConfig.PlantMinSpacing ^ 2

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include
	rayParams.FilterDescendantsInstances = { tiles }

	local placed: { Vector3 } = {}
	local attempts = 0
	while #placed < count and attempts < count * 30 do
		attempts += 1
		local local3 = Vector3.new(rng:NextNumber(-halfX, halfX), 0, rng:NextNumber(-halfZ, halfZ))
		local world = bounds.CFrame:PointToWorldSpace(local3)
		local ok = true
		for _, other in placed do
			local dx, dz = other.X - world.X, other.Z - world.Z
			if dx * dx + dz * dz < spacing2 then
				ok = false
				break
			end
		end
		if ok then
			local hit = workspace:Raycast(Vector3.new(world.X, bounds.Position.Y + bounds.Size.Y / 2, world.Z), Vector3.new(0, -bounds.Size.Y, 0), rayParams)
			table.insert(placed, if hit then hit.Position else Vector3.new(world.X, 0.6, world.Z))
		end
	end

	-- Türler sırayla dağılsın: ağaç, çalı, çiçek (yaklaşık 1/3'er).
	for i, pos in placed do
		local kind = i % 3
		if kind == 1 then
			buildTree(folder, rng, pos)
		elseif kind == 2 then
			buildBush(folder, rng, pos)
		else
			buildFlower(folder, rng, pos)
		end
	end
	folder.Parent = zone
end

-- Tamamlanma ------------------------------------------------------------

local function completeZone(zone: Model, giveBonus: boolean)
	local id = zone:GetAttribute("ZoneId") :: number
	zone:SetAttribute("Completed", true)
	recomputeUnlocked()
	buildPlants(zone)

	if giveBonus then
		local required = zone:GetAttribute("Required") :: number
		local bonus = math.floor(required * GameConfig.CompletionBonusRatio)
		for _, player in Players:GetPlayers() do
			DataService:AddLeaves(player, bonus)
		end
		Notify:FireAllClients({ Type = "ZoneCompleted", ZoneId = id, Bonus = bonus })
		ZoneService.ZoneCompleted:Fire(zone, id)
	end
end

-- Required'ın tek kaynağı ZonesConfig'tir; haritadaki attribute başlangıçta ondan yazılır (G07).
local function applyConfigRequired()
	local folder = getZonesFolder()
	if not folder then
		return
	end
	for _, zone in folder:GetChildren() do
		local id = zone:GetAttribute("ZoneId")
		local def = id and ZonesConfig.ById[id]
		if def then
			zone:SetAttribute("Required", def.Required)
		end
	end
end

-- Kayıtlı ilerlemeyi bölge attribute'larına yükler (yoksa kayıt sıfırın üstüne yazılırdı).
local function restoreFromDesert(desertData)
	local folder = getZonesFolder()
	if not folder or type(desertData) ~= "table" then
		return
	end
	for _, zone in folder:GetChildren() do
		local id = zone:GetAttribute("ZoneId")
		local saved = id and desertData.Zones[tostring(id)]
		if saved then
			-- Denge değişikliğinde Required düşmüş olabilir: ilerleme ihtiyaca kısılır.
			local required = zone:GetAttribute("Required") :: number
			zone:SetAttribute("Progress", math.min(saved.Progress, required))
			zone:SetAttribute("Completed", saved.Completed or saved.Progress >= required)
		end
	end
	recomputeUnlocked()
	for _, zone in folder:GetChildren() do
		if zone:GetAttribute("Completed") then
			buildPlants(zone) -- bonus verilmez
		end
	end
end

-- Pozisyon bir bölgenin Bounds kutusunda mı? Yatayda PourRange toleransı, dikeyde kutu yüksekliği.
-- Çakışmada kutuya en yakın bölge seçilir (PLAN 5.2.1).
function ZoneService:GetZoneAt(position: Vector3): Model?
	local folder = getZonesFolder()
	if not folder then
		return nil
	end
	local best: Model? = nil
	local bestOutside, bestCenter = math.huge, math.huge
	for _, zone in folder:GetChildren() do
		local bounds = zone:FindFirstChild("Bounds")
		if zone:IsA("Model") and bounds and bounds:IsA("BasePart") then
			local rel = bounds.CFrame:PointToObjectSpace(position)
			local half = bounds.Size / 2
			local overX = math.abs(rel.X) - half.X
			local overZ = math.abs(rel.Z) - half.Z
			if overX <= GameConfig.PourRange and overZ <= GameConfig.PourRange and math.abs(rel.Y) <= half.Y then
				local outside = math.max(overX, overZ, 0)
				local center = rel.X * rel.X + rel.Z * rel.Z
				if outside < bestOutside or (outside == bestOutside and center < bestCenter) then
					best, bestOutside, bestCenter = zone, outside, center
				end
			end
		end
	end
	return best
end

function ZoneService:AddWater(zone: Model, amount: number, player: Player): number
	if
		type(amount) ~= "number"
		or amount ~= amount
		or amount < 1
		or amount == math.huge
		or not zone
		or not zone.Parent
	then
		return 0
	end
	if not zone:GetAttribute("Unlocked") or zone:GetAttribute("Completed") then
		return 0
	end
	local required = zone:GetAttribute("Required") :: number
	local progress = zone:GetAttribute("Progress") :: number
	local accepted = math.min(math.floor(amount), required - progress)
	if accepted <= 0 then
		return 0
	end

	progress += accepted
	zone:SetAttribute("Progress", progress)
	local completed = progress >= required

	-- Önce çöl verisi yazılır, sonra tamamlanma işlenir (yield yok, tek seferlik).
	local desertData = DataService:GetDesert()
	local id = zone:GetAttribute("ZoneId")
	local saved = desertData and id and desertData.Zones[tostring(id)]
	if saved then
		saved.Progress = progress
		saved.Completed = completed
		DataService:MarkDesertDirty()
	end
	if completed then
		completeZone(zone, true)
	end
	return accepted
end

function ZoneService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	SessionService = require(script.Parent:WaitForChild("SessionService"))
end

function ZoneService:Start()
	applyConfigRequired()
	recomputeUnlocked()
	SessionService.DesertLoaded:Connect(restoreFromDesert)
	local existing = DataService:GetDesert()
	if existing then
		restoreFromDesert(existing)
	end
end

return ZoneService
