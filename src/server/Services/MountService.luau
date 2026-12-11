-- MountService (G21): binek (deve). Oyuncuya aittir, su taşımaz. Binince yürüyüş hızı sunucuda çarpılır.
-- İstemci sadece "MountRequest" (argümansız) yollar; sunucu binmeyi açar/kapatır ve her şeyi doğrular.
-- Durum: Player attribute "Mounted" (bool). Kayda girmez: oyuna girince, ölünce ve karakter yenilenince yaya.
-- Hız: WaterService:ApplyWalkSpeed "Mounted" ve "MountCamel" attribute'larını okuyup çarpar.
-- Model: karaktere kaynaklı (Weld), çarpışmasız "CamelMount" modeli; diğer oyuncular da görür.
-- Binince Humanoid.HipHeight RideHeight kadar artar (oyuncu devenin sırtında durur), inince eski haline döner.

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

local SAND = Color3.fromRGB(205, 170, 115)
local DARK = Color3.fromRGB(150, 115, 75)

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

local function newPart(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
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

-- Low-poly deve. groundOffset: köke göre zemin yüksekliği (negatif). Ön yüz -Z.
local function buildCamel(root: BasePart, groundOffset: number): Model
	local model = Instance.new("Model")
	model.Name = MODEL_NAME
	local g = root.CFrame * CFrame.new(0, groundOffset, 0) -- zeminde, kökün altında
	local body = newPart(model, "Body", Vector3.new(2.2, 1.5, 4.2), g * CFrame.new(0, 1.75, 0), SAND)
	local function add(name: string, size: Vector3, offset: CFrame, color: Color3)
		local p = newPart(model, name, size, g * offset, color)
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = body
		weld.Part1 = p
		weld.Parent = p
		return p
	end
	for _, x in { -0.7, 0.7 } do
		for _, z in { -1.5, 1.5 } do
			add("Leg", Vector3.new(0.5, 1.1, 0.5), CFrame.new(x, 0.55, z), DARK)
		end
	end
	add("Hump", Vector3.new(1.4, 0.6, 1.4), CFrame.new(0, 2.65, 1.3), SAND)
	-- G28: boyun yukarı uzanır, baş binicinin göz hizasının biraz altında: birinci şahısta ekranın alt ortasında görünür
	add("Neck", Vector3.new(0.7, 3.3, 0.7), CFrame.new(0, 4.0, -2.35) * CFrame.Angles(math.rad(-15), 0, 0), SAND)
	add("Head", Vector3.new(0.8, 0.8, 1.4), CFrame.new(0, 5.8, -3.05), SAND)
	for _, x in { -0.25, 0.25 } do
		add("Ear", Vector3.new(0.15, 0.3, 0.15), CFrame.new(x, 6.3, -2.6), DARK)
	end
	add("Tail", Vector3.new(0.25, 0.9, 0.25), CFrame.new(0, 2.0, 2.3) * CFrame.Angles(math.rad(20), 0, 0), DARK)
	-- Gövde köke bir Weld ile bağlanır (istemci hafif sallanma için C0'ı oynatır)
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
	humanoid:SetAttribute(BASE_HIP_ATTRIBUTE, humanoid.HipHeight)
	humanoid.HipHeight += MountsConfig.RideHeight
	-- Köke göre zemin: R15'te kök zeminden HipHeight + yarım kök boyu yüksektedir.
	local groundOffset = -(humanoid.HipHeight + root.Size.Y / 2)
	local model = buildCamel(root, groundOffset)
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
