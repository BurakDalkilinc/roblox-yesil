-- MountService (G21): binek (deve). Oyuncuya aittir, su taşımaz. Binince yürüyüş hızı sunucuda çarpılır.
-- İstemci sadece "MountRequest" (argümansız) yollar; sunucu binmeyi açar/kapatır ve her şeyi doğrular.
-- Durum: Player attribute "Mounted" (bool). Kayda girmez: oyuna girince, ölünce ve karakter yenilenince yaya.
-- Hız: WaterService:ApplyWalkSpeed "Mounted" ve "MountCamel" attribute'larını okuyup çarpar.
-- Model: karaktere kaynaklı (Weld), çarpışmasız "CamelMount" modeli; diğer oyuncular da görür.
-- G38: model detaylı (eyer, su tulumları, eklemli bacak/boyun/baş/kuyruk/kulak); hareketi istemcide MountController verir.
-- Binince Humanoid.HipHeight, binicinin kalçası eyer oturağının üstüne gelecek kadar artar (oturma pozu istemcide), inince eski haline döner.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MountsConfig = require(Shared:WaitForChild("Config"):WaitForChild("MountsConfig"))
local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local MountRequest = Remotes:WaitForChild("MountRequest") :: RemoteEvent
local Notify = Remotes:WaitForChild("Notify") :: RemoteEvent

local MODEL_NAME = "CamelMount"
local MODEL_TAG = "CamelMount" -- istemci sallanmayı bu etiketli modellere uygular
local BASE_HIP_ATTRIBUTE = "MountBaseHipHeight" -- Humanoid'te: binmeden önceki HipHeight

local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local SkinsConfig = require(Shared:WaitForChild("Config"):WaitForChild("SkinsConfig"))
local CAMEL = GameConfig.Visuals.Camel
local COL = CAMEL.Colors

local MountService = {}

local DataService
local WaterService

local lastToggle: { [Player]: number } = {}

local function getCharacterParts(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not character or not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then
		return nil, nil, nil
	end
	return character, humanoid, root
end

local function newPart(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?): Part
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
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- Hareketli eklem: Weld "Joint". pivot dünya konumunda eklem noktası; istemci C0'ı oynatır (WeldConstraint oynatılamaz).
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

-- G38: detaylı low-poly deve (~39 parça). groundOffset: köke göre zemin yüksekliği (negatif). Ön yüz -Z.
-- Hareketli parçalar "Joint" Weld'iyle bağlıdır (bacaklar, boyun, baş, kulaklar, kuyruk, hörgüç, tulumlar).
-- Sabit parçalar WeldConstraint ile. İstemci hepsini isimle bulur (MountController).
local function buildCamel(root: BasePart, groundOffset: number): Model
	local model = Instance.new("Model")
	model.Name = MODEL_NAME
	local g = root.CFrame * CFrame.new(0, groundOffset, 0) -- zeminde, kökün altında
	local function at(x: number, y: number, z: number): CFrame
		return g * CFrame.new(x, y, z)
	end
	local body = newPart(model, "Body", Vector3.new(2.2, 1.5, 4.2), at(0, 2.0, 0), COL.Body)

	-- Bacaklar: üst + alt + toynak. Köşe eklemleri gövdeden, diz üst bacaktan.
	local legs = { { "FL", -0.7, -1.5 }, { "FR", 0.7, -1.5 }, { "BL", -0.7, 1.5 }, { "BR", 0.7, 1.5 } }
	for _, l in legs do
		local id, x, z = l[1], l[2], l[3]
		local up = newPart(model, "Leg" .. id .. "_Up", Vector3.new(0.5, 0.55, 0.5), at(x, 0.975, z), COL.Body)
		joint(body, up, at(x, 1.25, z))
		local low = newPart(model, "Leg" .. id .. "_Low", Vector3.new(0.4, 0.55, 0.4), at(x, 0.425, z), COL.Dark)
		joint(up, low, at(x, 0.7, z))
		local hoof = newPart(model, "Leg" .. id .. "_Hoof", Vector3.new(0.5, 0.15, 0.55), at(x, 0.075, z - 0.03), COL.Hoof)
		fix(low, hoof)
	end

	-- Hörgüç
	local hump = newPart(model, "Hump", Vector3.new(1.4, 0.9, 1.4), at(0, 3.2, 1.3), COL.Body)
	joint(body, hump, at(0, 2.75, 1.3))

	-- Boyun (iki parça), baş, ağız, gözler, kulaklar
	local nl = g * CFrame.new(0, 2.6, -1.8) * CFrame.Angles(math.rad(-50), 0, 0)
	local neckLow = newPart(model, "NeckLow", Vector3.new(0.9, 1.6, 0.9), nl * CFrame.new(0, 0.8, 0), COL.Body)
	joint(body, neckLow, nl)
	local nu = nl * CFrame.new(0, 1.6, 0) * CFrame.Angles(math.rad(25), 0, 0)
	local neckUp = newPart(model, "NeckUp", Vector3.new(0.7, 1.4, 0.7), nu * CFrame.new(0, 0.7, 0), COL.Body)
	joint(neckLow, neckUp, nu)
	local hp = nu * CFrame.new(0, 1.4, 0) * CFrame.Angles(math.rad(15), 0, 0)
	local head = newPart(model, "Head", Vector3.new(0.7, 0.7, 1.1), hp * CFrame.new(0, 0.05, -0.45), COL.Body)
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
	-- Su tulumları: iki yanda, hörgücün yanında. Dikey silindir, üstten asılı (Joint). İstemci seviyeye göre boyutlar ve sallar.
	-- Silindirin ekseni X; dikey durması için Z'de 90° döner. Seviye şeridi (Gauge) dış yüzünde.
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

	-- Gövde köke bir Weld ile bağlanır (istemci sallanma için C0'ı oynatır)
	local weld = Instance.new("Weld")
	weld.Name = "RideWeld"
	weld.Part0 = root
	weld.Part1 = body
	weld.C0 = root.CFrame:ToObjectSpace(body.CFrame)
	weld.Parent = body
	model.PrimaryPart = body
	CollectionService:AddTag(model, MODEL_TAG)
	return model
end

-- G49: kuşanılan deve görünümünü modelin örtü, şerit, püskül ve eyer parçalarına uygular (Classic = Config renkleri).
-- Renk sunucuda yazıldığı için herkes görür; hareket (Weld) istemcide kalır.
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

function MountService:IsMounted(player: Player): boolean
	return player:GetAttribute("Mounted") == true
end

-- Binmeyi kapatır: model silinir, HipHeight ve hız eski haline döner. Her zaman güvenlidir.
function MountService:Dismount(player: Player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if character then
		local old = character:FindFirstChild(MODEL_NAME)
		if old then
			old:Destroy()
		end
	end
	if humanoid then
		local base = humanoid:GetAttribute(BASE_HIP_ATTRIBUTE)
		if type(base) == "number" then
			humanoid.HipHeight = base
			humanoid:SetAttribute(BASE_HIP_ATTRIBUTE, nil)
		end
	end
	if player:GetAttribute("Mounted") ~= false then
		player:SetAttribute("Mounted", false)
	end
	WaterService:ApplyWalkSpeed(player)
end

-- Sunucu tarafı bin. Dönüş: başarı. İstek doğrulaması çağıranda (onRequest) yapılır.
function MountService:Mount(player: Player): boolean
	local character, humanoid, root = getCharacterParts(player)
	if not character or not humanoid or not root then
		return false
	end
	if DataService:GetMountLevel(player, "Camel") < 1 then
		return false
	end
	if character:FindFirstChild(MODEL_NAME) then
		return true
	end
	local baseHip = humanoid.HipHeight
	humanoid:SetAttribute(BASE_HIP_ATTRIBUTE, baseHip)
	-- G38: kalça eklemi eyer oturağının hemen üstünde olacak şekilde yükseklik (avatar ölçüsüne göre)
	local hipRel = -1.0 -- köke göre kalça yüksekliği (yedek)
	local upper = character:FindFirstChild("RightUpperLeg")
	local att = upper and upper:FindFirstChild("RightHipRigAttachment")
	if att and att:IsA("Attachment") then
		hipRel = root.CFrame:PointToObjectSpace(att.WorldPosition).Y
	end
	local rootAbove = CAMEL.SeatTop + CAMEL.HipLift - hipRel -- kök merkezi, zeminden
	local hip = rootAbove - root.Size.Y / 2
	if hip ~= hip or hip < baseHip then
		hip = baseHip + MountsConfig.RideHeight
	end
	humanoid.HipHeight = hip
	-- Köke göre zemin
	local groundOffset = -(humanoid.HipHeight + root.Size.Y / 2)
	local model = buildCamel(root, groundOffset)
	applyCamelSkin(model, player:GetAttribute(SkinsConfig.Attributes.Camel))
	model.Parent = character
	player:SetAttribute("Mounted", true)
	WaterService:ApplyWalkSpeed(player)
	return true
end

local function onRequest(player: Player)
	if not player:GetAttribute("DataLoaded") then
		return
	end
	local now = os.clock()
	if now - (lastToggle[player] or -math.huge) < MountsConfig.ToggleCooldown then
		return
	end
	lastToggle[player] = now
	if MountService:IsMounted(player) then
		MountService:Dismount(player)
		return
	end
	if DataService:GetMountLevel(player, "Camel") < 1 then
		Notify:FireClient(player, { Type = "Error", Key = "NoMount" })
		return
	end
	if not getCharacterParts(player) then
		return
	end
	MountService:Mount(player)
end

local function watchPlayer(player: Player)
	player:SetAttribute("Mounted", false)
	-- G49: görünüm değişince binilmiş devenin renkleri yenilenir
	player:GetAttributeChangedSignal(SkinsConfig.Attributes.Camel):Connect(function()
		local model = player.Character and player.Character:FindFirstChild(MODEL_NAME)
		if model and model:IsA("Model") then
			applyCamelSkin(model, player:GetAttribute(SkinsConfig.Attributes.Camel))
		end
	end)
	local function onCharacter(character: Model)
		-- yeni karakter her zaman yaya başlar
		player:SetAttribute("Mounted", false)
		local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
		if humanoid then
			humanoid.Died:Connect(function()
				MountService:Dismount(player)
			end)
		end
	end
	player.CharacterAdded:Connect(onCharacter)
	player.CharacterRemoving:Connect(function()
		player:SetAttribute("Mounted", false)
	end)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

function MountService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	WaterService = require(script.Parent:WaitForChild("WaterService"))
end

function MountService:Start()
	Players.PlayerAdded:Connect(watchPlayer)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		lastToggle[player] = nil
	end)
	MountRequest.OnServerEvent:Connect(onRequest) -- istemci argümanları yok sayılır
end

return MountService
