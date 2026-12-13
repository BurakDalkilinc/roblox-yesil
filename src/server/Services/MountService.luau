-- MountService (G21 + canlı dünya devesi): deve dünyada yaşayan kalıcı bir varlıktır.
-- Sahibi deveye sahip olunca (girişte veya satın alınca) vahada doğar; bırakıldığı yerde canlı olarak bekler.
-- Herhangi bir oyuncu boşta duran devenin yanına gidip E (ProximityPrompt) ile binebilir; Space ile yumuşakça yanına iner.
-- Durum: Player attribute "Mounted" (bool) ve "RidingCamelLevel" (number). Kayda girmez.
-- Hız: WaterService:ApplyWalkSpeed "Mounted" ve "RidingCamelLevel" (yoksa "MountCamel") attribute'larını okuyup çarpar.
-- Model: workspace/Camels altında kalıcı "CamelMount" modeli (tag "CamelMount"); tüm oyuncular görür ve hareketini MountController verir.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MountsConfig = require(Shared:WaitForChild("Config"):WaitForChild("MountsConfig"))
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local SkinsConfig = require(Shared:WaitForChild("Config"):WaitForChild("SkinsConfig"))
local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local MountRequest = Remotes:WaitForChild("MountRequest") :: RemoteEvent
local Notify = Remotes:WaitForChild("Notify") :: RemoteEvent

local CAMELS_FOLDER_NAME = "Camels"
local MODEL_TAG = "CamelMount" -- istemci canlı hareketini ve binici pozunu bu etiketli modellere uygular
local BASE_HIP_ATTRIBUTE = "MountBaseHipHeight" -- Humanoid'te: binmeden önceki HipHeight
local CAMEL = GameConfig.Visuals.Camel
local COL = CAMEL.Colors

type CamelEntry = {
	Owner: Player,
	OwnerUserId: number,
	Model: Model,
	Body: Part,
	RideWeld: Weld,
	Prompt: ProximityPrompt,
	Rider: Player?,
	Level: number,
}

local MountService = {}

local DataService
local WaterService

local camelsFolder: Folder
local ownerCamel: { [Player]: CamelEntry } = {}
local riderCamel: { [Player]: CamelEntry } = {}
local lastToggle: { [Player]: number } = {}
local lastRecall: { [Player]: number } = {}
local boundRecallPrompts: { [ProximityPrompt]: boolean } = {}

local function getCharacterParts(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not character or not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then
		return nil, nil, nil
	end
	return character, humanoid, root
end

local function flatYawCFrame(cf: CFrame): CFrame
	local look = cf.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 1e-3 then
		return CFrame.identity
	end
	return CFrame.lookAt(Vector3.zero, flat.Unit)
end

-- Karakterleri ve develeri hariç tutarak verilen (x, z) noktasındaki zemin yüksekliğini ölçer.
local function groundYAt(x: number, z: number): number
	local ignore: { Instance } = {}
	if camelsFolder then
		table.insert(ignore, camelsFolder)
	end
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	local map = workspace:FindFirstChild("Map")
	if map then
		for _, skipName in { "CamelTent", "BaseCamp", "Shop" } do
			local m = map:FindFirstChild(skipName)
			if m then
				table.insert(ignore, m)
			end
		end
	end
	local oasis = map and map:FindFirstChild("Oasis")
	if oasis then
		local area = oasis:FindFirstChild("WaterArea")
		if area then
			table.insert(ignore, area)
		end
		local glint = oasis:FindFirstChild("OasisSunGlint")
		if glint then
			table.insert(ignore, glint)
		end
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true

	local hit = workspace:Raycast(Vector3.new(x, 35, z), Vector3.new(0, -60, 0), params)
	if hit then
		return hit.Position.Y
	end
	return 0.1
end

local function newPart(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?, castShadow: boolean?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.Anchored = false
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.Massless = true
	p.CastShadow = castShadow == true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- Hareketli eklem: Weld "Joint". pivot dünya konumunda eklem noktası; istemci C0'ı oynatır.
local function joint(parent: BasePart, child: BasePart, pivot: CFrame): Weld
	local w = Instance.new("Weld")
	w.Name = "Joint"
	w.Part0 = parent
	w.Part1 = child
	w.C0 = parent.CFrame:ToObjectSpace(pivot)
	w.C1 = child.CFrame:ToObjectSpace(pivot)
	w.Parent = child
	return w
end

local function fix(parent: BasePart, child: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = parent
	w.Part1 = child
	w.Parent = child
end

-- G38: detaylı low-poly canlı deve (~39 parça). g: zeminde duruş CFrame'i (ön yüz -Z).
local function buildCamelModel(owner: Player, level: number, g: CFrame): (Model, Part, Weld, ProximityPrompt)
	local model = Instance.new("Model")
	model.Name = "Camel_" .. tostring(owner.UserId)
	local function at(x: number, y: number, z: number): CFrame
		return g * CFrame.new(x, y, z)
	end

	local body = newPart(model, "Body", Vector3.new(2.2, 1.5, 4.2), at(0, MountsConfig.BodyHeight, 0), COL.Body, nil, true)
	body.Anchored = true
	body.CanQuery = true

	-- Bacaklar: üst + alt + toynak. Köşe eklemleri gövdeden, diz üst bacaktan.
	local legs = { { "FL", -0.7, -1.5 }, { "FR", 0.7, -1.5 }, { "BL", -0.7, 1.5 }, { "BR", 0.7, 1.5 } }
	for _, l in legs do
		local id, x, z = l[1], l[2], l[3]
		local up = newPart(model, "Leg" .. id .. "_Up", Vector3.new(0.5, 0.55, 0.5), at(x, 0.975, z), COL.Body, nil, true)
		joint(body, up, at(x, 1.25, z))
		local low = newPart(model, "Leg" .. id .. "_Low", Vector3.new(0.4, 0.55, 0.4), at(x, 0.425, z), COL.Dark)
		joint(up, low, at(x, 0.7, z))
		local hoof = newPart(model, "Leg" .. id .. "_Hoof", Vector3.new(0.5, 0.15, 0.55), at(x, 0.075, z - 0.03), COL.Hoof)
		fix(low, hoof)
	end

	-- Hörgüç
	local hump = newPart(model, "Hump", Vector3.new(1.4, 0.9, 1.4), at(0, 3.2, 1.3), COL.Body, nil, true)
	joint(body, hump, at(0, 2.75, 1.3))

	-- Boyun (iki parça), baş, ağız, gözler, kulaklar
	local nl = g * CFrame.new(0, 2.6, -1.8) * CFrame.Angles(math.rad(-50), 0, 0)
	local neckLow = newPart(model, "NeckLow", Vector3.new(0.9, 1.6, 0.9), nl * CFrame.new(0, 0.8, 0), COL.Body, nil, true)
	joint(body, neckLow, nl)
	local nu = nl * CFrame.new(0, 1.6, 0) * CFrame.Angles(math.rad(25), 0, 0)
	local neckUp = newPart(model, "NeckUp", Vector3.new(0.7, 1.4, 0.7), nu * CFrame.new(0, 0.7, 0), COL.Body, nil, true)
	joint(neckLow, neckUp, nu)
	local hp = nu * CFrame.new(0, 1.4, 0) * CFrame.Angles(math.rad(15), 0, 0)
	local head = newPart(model, "Head", Vector3.new(0.7, 0.7, 1.1), hp * CFrame.new(0, 0.05, -0.45), COL.Body, nil, true)
	joint(neckUp, head, hp)
	local muzzle = newPart(model, "Muzzle", Vector3.new(0.5, 0.45, 0.6), hp * CFrame.new(0, -0.1, -1.15), COL.Dark)
	fix(head, muzzle)
	for _, sx in { -1, 1 } do
		local eye = newPart(model, "Eye", Vector3.new(0.12, 0.16, 0.16), hp * CFrame.new(sx * 0.36, 0.2, -0.3), COL.Eye)
		fix(head, eye)
		local ep = hp * CFrame.new(sx * 0.25, 0.4, 0.05)
		local ear = newPart(model, "Ear" .. (if sx < 0 then "L" else "R"), Vector3.new(0.16, 0.38, 0.12), ep * CFrame.new(0, 0.19, 0), COL.Dark)
		joint(head, ear, ep)
	end

	-- Kuyruk
	local tp = at(0, 2.6, 2.1) * CFrame.Angles(math.rad(15), 0, 0)
	local tail = newPart(model, "Tail", Vector3.new(0.2, 0.95, 0.2), tp * CFrame.new(0, -0.475, 0), COL.Dark)
	joint(body, tail, tp)
	local tuft = newPart(model, "TailTuft", Vector3.new(0.34, 0.3, 0.34), tp * CFrame.new(0, -1.05, 0), COL.Leather)
	fix(tail, tuft)

	-- Eyer: örtü, şeritler, oturak, arka kabara
	local blanket = newPart(model, "Blanket", Vector3.new(2.5, 0.12, 2.2), at(0, 2.81, -0.1), COL.Blanket, Enum.Material.Fabric)
	fix(body, blanket)
	for _, z in { -0.95, 0.75 } do
		local stripe = newPart(model, "Stripe", Vector3.new(2.52, 0.13, 0.18), at(0, 2.815, z), COL.Stripe, Enum.Material.Fabric)
		fix(body, stripe)
	end
	local seat = newPart(model, "Seat", Vector3.new(1.0, 0.2, 1.3), at(0, 2.97, -0.15), COL.Leather)
	fix(body, seat)
	local cantle = newPart(model, "Cantle", Vector3.new(0.95, 0.4, 0.2), at(0, 3.17, 0.6), COL.Leather)
	fix(body, cantle)

	-- Püsküller (örtünün dört köşesi)
	for _, x in { -1.25, 1.25 } do
		for _, z in { -1.1, 0.9 } do
			local tassel = newPart(model, "Tassel", Vector3.new(0.14, 0.5, 0.14), at(x, 2.5, z), COL.Tassel)
			fix(body, tassel)
		end
	end

	-- Su tulumları: iki yanda, hörgücün yanında
	for _, sx in { -1, 1 } do
		local top = at(sx * 1.45, 2.85, 1.15)
		local rot = CFrame.Angles(0, 0, math.rad(90))
		local bag = newPart(model, "Bag" .. (if sx < 0 then "L" else "R"), Vector3.new(1.15, 0.8, 0.8), top * CFrame.new(0, -0.575, 0) * rot, COL.Bag)
		bag.Shape = Enum.PartType.Cylinder
		bag:SetAttribute("Side", sx)
		joint(body, bag, top)
		local rope = newPart(model, "Rope", Vector3.new(0.1, 0.4, 0.1), at(sx * 1.3, 2.9, 1.15), COL.Leather)
		fix(body, rope)
		local gauge = newPart(model, "Gauge" .. (if sx < 0 then "L" else "R"), Vector3.new(0.07, 0.8, 0.22), top * CFrame.new(sx * 0.42, -0.575, 0), COL.Water, Enum.Material.Neon)
		gauge.Transparency = 0.1
		local gw = Instance.new("Weld")
		gw.Name = "Joint"
		gw.Part0 = bag
		gw.Part1 = gauge
		gw.C0 = bag.CFrame:ToObjectSpace(gauge.CFrame)
		gw.Parent = gauge
	end

	-- Binilince binicinin HumanoidRootPart'ına bağlanan Weld (boştayken Part0 = nil)
	local weld = Instance.new("Weld")
	weld.Name = "RideWeld"
	weld.Part0 = nil
	weld.Part1 = body
	weld.C0 = CFrame.identity
	weld.C1 = CFrame.identity
	weld.Parent = body

	-- Yanına yaklaşınca E ile binmek için ProximityPrompt (oyuncu metinleri kısa İngilizce)
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "RidePrompt"
	prompt.ActionText = "Ride"
	prompt.ObjectText = "Camel"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = MountsConfig.MountDistance
	prompt.RequiresLineOfSight = false
	prompt.UIOffset = Vector2.new(0, -18)
	prompt.Enabled = true
	prompt.Parent = body

	-- Kayıp deveyi çadıra ışınlarken altın kum parıltısı efekti
	local fx = Instance.new("ParticleEmitter")
	fx.Name = "RecallFx"
	fx.Rate = 0
	fx.Enabled = false
	fx.Color = ColorSequence.new(Color3.fromRGB(255, 224, 130), Color3.fromRGB(240, 180, 75))
	fx.LightEmission = 0.5
	fx.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.65), NumberSequenceKeypoint.new(1, 0.08) })
	fx.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	fx.Lifetime = NumberRange.new(0.45, 0.85)
	fx.Speed = NumberRange.new(3.5, 8.5)
	fx.SpreadAngle = Vector2.new(80, 80)
	fx.EmissionDirection = Enum.NormalId.Top
	fx.Acceleration = Vector3.new(0, -6, 0)
	fx.Parent = body

	model.PrimaryPart = body
	model:SetAttribute("OwnerUserId", owner.UserId)
	model:SetAttribute("OwnerName", owner.DisplayName)
	model:SetAttribute("RiderUserId", 0)
	model:SetAttribute("CamelLevel", level)
	CollectionService:AddTag(model, MODEL_TAG)
	return model, body, weld, prompt
end

-- G49: kuşanılan deve görünümünü modelin örtü, şerit, püskül ve eyer parçalarına uygular (Classic = Config renkleri).
local function applyCamelSkin(model: Model, skinId: any)
	local skin = if type(skinId) == "string" then SkinsConfig.ById[skinId] else nil
	if skin and skin.Kind ~= "Camel" then
		skin = nil
	end
	local function pick(custom: Color3?, default: Color3): Color3
		return if skin and custom then custom else default
	end
	for _, part in model:GetChildren() do
		if part:IsA("BasePart") then
			local name = part.Name
			if name == "Blanket" then
				part.Color = pick(skin and skin.Blanket, COL.Blanket)
			elseif name == "Stripe" then
				part.Color = pick(skin and skin.Stripe, COL.Stripe)
			elseif name == "Tassel" or name == "TailTuft" then
				part.Color = pick(skin and skin.Tassel, if name == "Tassel" then COL.Tassel else COL.Leather)
			elseif name == "Seat" or name == "Cantle" then
				part.Color = pick(skin and skin.Saddle, COL.Leather)
			end
		end
	end
end

-- Başka bir devenin üstüne binmeyen boş bir vaha doğuş noktası seçer.
local function pickSpawnGroundCFrame(owner: Player): CFrame
	local function isFree(pos: Vector3): boolean
		for _, entry in ownerCamel do
			if entry.Owner ~= owner and entry.Body.Parent then
				local p = entry.Body.Position
				local dx, dz = p.X - pos.X, p.Z - pos.Z
				if dx * dx + dz * dz < 25 then
					return false
				end
			end
		end
		return true
	end

	for _, slot in MountsConfig.OasisSpawnSlots do
		if isFree(slot.Position) then
			local y = groundYAt(slot.Position.X, slot.Position.Z)
			local pos = Vector3.new(slot.Position.X, y, slot.Position.Z)
			local look = Vector3.new(slot.LookAt.X, y, slot.LookAt.Z)
			return CFrame.lookAt(pos, look)
		end
	end

	-- 6'dan fazla oyuncu için vaha çevresinde yedek halka
	local r = MountsConfig.OasisFallbackRadius
	local baseAngle = ((owner.UserId % 360) / 360) * math.pi * 2
	for i = 0, 11 do
		local ang = baseAngle + i * (math.pi / 6)
		local pos = Vector3.new(math.cos(ang) * r, 0.1, math.sin(ang) * r)
		if isFree(pos) then
			local y = groundYAt(pos.X, pos.Z)
			return CFrame.lookAt(Vector3.new(pos.X, y, pos.Z), Vector3.new(0, y, 0))
		end
	end
	local y = groundYAt(7.5, -23.5)
	return CFrame.lookAt(Vector3.new(7.5, y, -23.5), Vector3.new(0, y, -22.0))
end

-- İnerken devenin sağ/sol yanında engellenmemiş zemin noktası bulur.
local function pickDismountPosition(camelGroundCF: CFrame, halfHeight: number): Vector3
	local ignore: { Instance } = {}
	if camelsFolder then
		table.insert(ignore, camelsFolder)
	end
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore

	local side = MountsConfig.DismountSideOffset
	local origin = camelGroundCF.Position + Vector3.new(0, 2.5, 0)
	local candidates = {
		camelGroundCF.RightVector * side,
		-camelGroundCF.RightVector * side,
		-camelGroundCF.LookVector * (side + 0.8),
	}
	for _, offset in candidates do
		local hit = workspace:Raycast(origin, offset, params)
		if not hit then
			local pt = camelGroundCF.Position + offset
			local y = groundYAt(pt.X, pt.Z)
			return Vector3.new(pt.X, y + halfHeight, pt.Z)
		end
	end
	local fallback = camelGroundCF.Position + camelGroundCF.RightVector * side
	local y = groundYAt(fallback.X, fallback.Z)
	return Vector3.new(fallback.X, y + halfHeight, fallback.Z)
end

function MountService:IsMounted(player: Player): boolean
	return riderCamel[player] ~= nil or player:GetAttribute("Mounted") == true
end

-- Binmeyi kapatır: deve olduğu yerde canlı olarak kalır, oyuncu yumuşakça yanına iner. Her zaman güvenlidir.
function MountService:Dismount(player: Player, keepCharPosition: boolean?)
	local entry = riderCamel[player]
	riderCamel[player] = nil

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local rootPart = if root and root:IsA("BasePart") then root else nil

	local camelGroundCF: CFrame? = nil
	if entry and entry.Model.Parent and entry.Body.Parent then
		-- Deve tam olduğu konumda ve bakış yönünde (yatay düz) yere oturur
		local refCF = if rootPart then rootPart.CFrame else entry.Body.CFrame
		local yaw = flatYawCFrame(refCF)
		local pos = entry.Body.Position
		local gy = groundYAt(pos.X, pos.Z)
		camelGroundCF = CFrame.new(pos.X, gy, pos.Z) * yaw

		entry.RideWeld.Part0 = nil
		entry.Body.Anchored = true
		entry.Body.AssemblyLinearVelocity = Vector3.zero
		entry.Body.AssemblyAngularVelocity = Vector3.zero
		entry.Model:PivotTo((camelGroundCF :: CFrame) * CFrame.new(0, MountsConfig.BodyHeight, 0))
		entry.Rider = nil
		entry.Model:SetAttribute("RiderUserId", 0)
		entry.Prompt.Enabled = true
	elseif entry then
		entry.Rider = nil
	end

	local baseHip: number? = nil
	if humanoid then
		local saved = humanoid:GetAttribute(BASE_HIP_ATTRIBUTE)
		if type(saved) == "number" then
			baseHip = saved
			humanoid.HipHeight = saved
			humanoid:SetAttribute(BASE_HIP_ATTRIBUTE, nil)
		end
		humanoid.Jump = false
	end

	if not keepCharPosition and humanoid and humanoid.Health > 0 and rootPart and camelGroundCF then
		local standHip = baseHip or humanoid.HipHeight
		local halfH = standHip + rootPart.Size.Y / 2
		local targetPos = pickDismountPosition(camelGroundCF, halfH)
		local yaw = flatYawCFrame(rootPart.CFrame)
		rootPart.AssemblyLinearVelocity = Vector3.zero
		rootPart.AssemblyAngularVelocity = Vector3.zero
		rootPart.CFrame = CFrame.new(targetPos) * yaw
	end

	if player:GetAttribute("Mounted") ~= false then
		player:SetAttribute("Mounted", false)
	end
	if player:GetAttribute("RidingCamelLevel") ~= nil then
		player:SetAttribute("RidingCamelLevel", nil)
	end
	WaterService:ApplyWalkSpeed(player)
end

-- Boşta duran belirli bir deveye binme (sunucu doğrulamalı; ProximityPrompt tetikler).
local function tryMountEntry(player: Player, entry: CamelEntry): boolean
	if not player:GetAttribute("DataLoaded") then
		return false
	end
	local now = os.clock()
	if now - (lastToggle[player] or -math.huge) < MountsConfig.ToggleCooldown then
		return false
	end
	if riderCamel[player] ~= nil then
		return false
	end
	if entry.Rider ~= nil or not entry.Model.Parent or not entry.Body.Parent then
		return false
	end
	local character, humanoid, root = getCharacterParts(player)
	if not character or not humanoid or not root then
		return false
	end
	local maxDist = MountsConfig.MountDistance + MountsConfig.InteractSlack
	if (root.Position - entry.Body.Position).Magnitude > maxDist then
		return false
	end

	lastToggle[player] = now
	entry.Prompt.Enabled = false

	local baseHip = humanoid.HipHeight
	humanoid:SetAttribute(BASE_HIP_ATTRIBUTE, baseHip)

	-- G38: kalça eklemi eyer oturağının hemen üstünde olacak şekilde yükseklik (avatar ölçüsüne göre)
	local hipRel = -1.0
	local upper = character:FindFirstChild("RightUpperLeg")
	local att = upper and upper:FindFirstChild("RightHipRigAttachment")
	if att and att:IsA("Attachment") then
		hipRel = root.CFrame:PointToObjectSpace(att.WorldPosition).Y
	end
	local rootAbove = CAMEL.SeatTop + CAMEL.HipLift - hipRel
	local hip = rootAbove - root.Size.Y / 2
	if hip ~= hip or hip < baseHip then
		hip = baseHip + MountsConfig.RideHeight
	end

	-- Oyuncuyu devenin tam üstüne, devenin baktığı yönde yumuşakça yerleştir
	local camelPos = entry.Body.Position
	local yaw = flatYawCFrame(entry.Body.CFrame)
	local gy = groundYAt(camelPos.X, camelPos.Z)
	local rootY = gy + hip + root.Size.Y / 2
	local rideOffsetY = -(hip + root.Size.Y / 2) + MountsConfig.BodyHeight

	humanoid.Jump = false
	humanoid.HipHeight = hip
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	root.CFrame = CFrame.new(camelPos.X, rootY, camelPos.Z) * yaw

	-- Deveyi köke kayna ve serbest bırak (model aynı canlı nesne olarak workspace.Camels'ta kalır)
	entry.Body.Anchored = true
	entry.Model:PivotTo(root.CFrame * CFrame.new(0, rideOffsetY, 0))
	entry.RideWeld.C0 = CFrame.new(0, rideOffsetY, 0)
	entry.RideWeld.C1 = CFrame.identity
	entry.RideWeld.Part0 = root
	entry.Body.Anchored = false

	entry.Rider = player
	riderCamel[player] = entry
	entry.Model:SetAttribute("RiderUserId", player.UserId)
	player:SetAttribute("RidingCamelLevel", entry.Level)
	player:SetAttribute("Mounted", true)
	WaterService:ApplyWalkSpeed(player)
	return true
end

-- Oyuncunun canlı devesi yoksa (ve seviyesi >= 1 ise) vahada doğurur; varsa seviyesini/görünümünü günceller.
local function syncOwnerCamel(owner: Player)
	if owner.Parent ~= Players then
		return
	end
	if owner:GetAttribute("DataLoaded") ~= true then
		return
	end
	local level = MountsConfig.ClampLevel("Camel", owner:GetAttribute(MountsConfig.AttributeName("Camel")))
	if level < 1 then
		return
	end

	local existing = ownerCamel[owner]
	if existing and existing.Model.Parent then
		existing.Level = level
		existing.Model:SetAttribute("CamelLevel", level)
		if existing.Rider and existing.Rider.Parent == Players then
			existing.Rider:SetAttribute("RidingCamelLevel", level)
			WaterService:ApplyWalkSpeed(existing.Rider)
		end
		return
	end

	local spawnCF = pickSpawnGroundCFrame(owner)
	local model, body, weld, prompt = buildCamelModel(owner, level, spawnCF)
	applyCamelSkin(model, owner:GetAttribute(SkinsConfig.Attributes.Camel))
	model.Parent = camelsFolder

	local entry: CamelEntry = {
		Owner = owner,
		OwnerUserId = owner.UserId,
		Model = model,
		Body = body,
		RideWeld = weld,
		Prompt = prompt,
		Rider = nil,
		Level = level,
	}
	ownerCamel[owner] = entry

	prompt.Triggered:Connect(function(triggerPlayer: Player)
		tryMountEntry(triggerPlayer, entry)
	end)
end

-- Kayıp deveyi çadırdaki boş bir bölmeye ışınlar (sunucu doğrulamalı; CamelTent/HitchingPost/RecallCamelPrompt tetikler).
local function recallOwnerCamel(player: Player, promptPart: BasePart?)
	if not player:GetAttribute("DataLoaded") then
		return
	end
	local now = os.clock()
	if now - (lastRecall[player] or -math.huge) < MountsConfig.RecallCooldown then
		return
	end
	local _, _, root = getCharacterParts(player)
	if not root then
		return
	end
	if promptPart and (root.Position - promptPart.Position).Magnitude > MountsConfig.RecallDistance + MountsConfig.InteractSlack then
		return
	end
	lastRecall[player] = now

	local level = MountsConfig.ClampLevel("Camel", player:GetAttribute(MountsConfig.AttributeName("Camel")))
	if level < 1 then
		Notify:FireClient(player, { Type = "Error", Key = "NoMount" })
		return
	end

	-- Sahibin devesi henüz oluşmadıysa oluştur; varsa başkası biniyorsa güvenle indirip çadıra ışınla
	local entry = ownerCamel[player]
	if not entry or not entry.Model.Parent or not entry.Body.Parent then
		syncOwnerCamel(player)
		entry = ownerCamel[player]
	end
	if not entry or not entry.Model.Parent or not entry.Body.Parent then
		return
	end

	if entry.Rider and entry.Rider.Parent == Players then
		MountService:Dismount(entry.Rider)
	end

	local spawnCF = pickSpawnGroundCFrame(player)
	entry.RideWeld.Part0 = nil
	entry.Body.Anchored = true
	entry.Body.AssemblyLinearVelocity = Vector3.zero
	entry.Body.AssemblyAngularVelocity = Vector3.zero
	entry.Model:PivotTo(spawnCF * CFrame.new(0, MountsConfig.BodyHeight, 0))
	entry.Rider = nil
	entry.Model:SetAttribute("RiderUserId", 0)
	entry.Prompt.Enabled = true

	local fx = entry.Body:FindFirstChild("RecallFx")
	if fx and fx:IsA("ParticleEmitter") then
		fx:Emit(22)
	end
	Notify:FireClient(player, { Type = "Info", Key = "CamelRecalled" })
end

-- Haritadaki CamelTent çağrı direğini (RecallCamelPrompt) güvenle bağlar.
local function bindRecallPrompt(inst: Instance)
	if not inst:IsA("ProximityPrompt") or inst.Name ~= "RecallCamelPrompt" or boundRecallPrompts[inst] then
		return
	end
	boundRecallPrompts[inst] = true
	inst.Triggered:Connect(function(triggerPlayer: Player)
		local p = inst.Parent
		local part = if p and p:IsA("BasePart") then p elseif p and p:IsA("Attachment") and p.Parent and p.Parent:IsA("BasePart") then p.Parent else nil
		recallOwnerCamel(triggerPlayer, part)
	end)
end

-- Space ile inme isteği: sadece biniliyorsa indirir (uzaktan deve çağırma/binme yoktur).
local function onMountRequest(player: Player)
	if not player:GetAttribute("DataLoaded") then
		return
	end
	if not MountService:IsMounted(player) then
		return
	end
	local now = os.clock()
	if now - (lastToggle[player] or -math.huge) < MountsConfig.ToggleCooldown then
		return
	end
	lastToggle[player] = now
	MountService:Dismount(player)
end

local function watchPlayer(player: Player)
	player:SetAttribute("Mounted", false)
	player:SetAttribute("RidingCamelLevel", nil)

	-- Girişte kayıt yüklenince veya mağazadan ilk deve alınınca / yükseltilince vahada canlı deve doğar/güncellenir
	player:GetAttributeChangedSignal("DataLoaded"):Connect(function()
		syncOwnerCamel(player)
	end)
	player:GetAttributeChangedSignal(MountsConfig.AttributeName("Camel")):Connect(function()
		syncOwnerCamel(player)
	end)

	-- G49: görünüm değişince sahibin canlı devesi (parkta ya da binili) anında güncellenir
	player:GetAttributeChangedSignal(SkinsConfig.Attributes.Camel):Connect(function()
		local entry = ownerCamel[player]
		if entry and entry.Model.Parent then
			applyCamelSkin(entry.Model, player:GetAttribute(SkinsConfig.Attributes.Camel))
		end
	end)

	local function onCharacter(character: Model)
		if MountService:IsMounted(player) then
			MountService:Dismount(player, true)
		else
			player:SetAttribute("Mounted", false)
			player:SetAttribute("RidingCamelLevel", nil)
		end
		local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
		if humanoid then
			humanoid.Died:Connect(function()
				if MountService:IsMounted(player) then
					MountService:Dismount(player, true)
				end
			end)
		end
	end

	player.CharacterAdded:Connect(onCharacter)
	player.CharacterRemoving:Connect(function()
		if MountService:IsMounted(player) then
			MountService:Dismount(player, true)
		end
	end)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
	task.spawn(syncOwnerCamel, player)
end

function MountService:Init()
	DataService = require(script.Parent.DataService)
	WaterService = require(script.Parent.WaterService)
	local existing = workspace:FindFirstChild(CAMELS_FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		camelsFolder = existing
	else
		local f = Instance.new("Folder")
		f.Name = CAMELS_FOLDER_NAME
		f.Parent = workspace
		camelsFolder = f
	end
end

function MountService:Start()
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	Players.PlayerAdded:Connect(watchPlayer)
	Players.PlayerRemoving:Connect(function(player)
		-- Önce bu oyuncu bir devedeyse indir (deve yerinde kalsın)
		if MountService:IsMounted(player) then
			MountService:Dismount(player, true)
		end
		-- Sonra bu oyuncunun sahip olduğu deveyi temizle (başkası biniyorsa önce güvenle indir)
		local owned = ownerCamel[player]
		if owned then
			if owned.Rider and owned.Rider.Parent == Players then
				MountService:Dismount(owned.Rider)
			end
			ownerCamel[player] = nil
			if owned.Model.Parent then
				owned.Model:Destroy()
			end
		end
		lastToggle[player] = nil
		lastRecall[player] = nil
	end)
	MountRequest.OnServerEvent:Connect(onMountRequest)

	-- Haritadaki deve çadırı çağırma direğini dinle (mevcut veya sonradan eklenen)
	local map = workspace:FindFirstChild("Map")
	if map then
		for _, d in map:GetDescendants() do
			if d.Name == "RecallCamelPrompt" then
				bindRecallPrompt(d)
			end
		end
		map.DescendantAdded:Connect(function(d)
			if d.Name == "RecallCamelPrompt" then
				bindRecallPrompt(d)
			end
		end)
	end
end

return MountService
