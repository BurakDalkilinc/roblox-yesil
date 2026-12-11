-- HeldItemController (G28): elde kap modelleri (sadece istemcide, yeni remote yok).
-- Her istemci her oyuncunun "Container" attribute'una bakar ve o karakterin eline modelin kendi kopyasını koyar
-- (ReplicatedStorage/Assets/Containers/<ContainerId>). Kopyalar çarpışmasız, Anchored'dır ve her karede
-- karaktere göre konumlanır (GameConfig.HeldItem: Hand = sağ el, Chest = göğüs önü, Push = önde itilir).
-- Yerel oyuncu birinci şahısta kendi gövdesini görmez: kabı kameraya bağlı bir görünüm modeliyle (viewmodel)
-- ekranın sağ altında görür. Kuşbakışında (yerleştirme) eldeki kopyası görünür.
-- Dökme: oyuncunun "Water" attribute'u azalınca (kap değişmeden) kap kısa süre öne eğilir. Player attribute'ları
-- herkese yayınlandığı için başka oyuncuların kabı da eğilir.
-- G29 kancası: HeldItemController.OnPour:Connect(function(owner, spout: Attachment, tiltTime, amount) ... end)
--   owner: Player (veya test rig'i Model), spout: kabın ağzı (WorldCFrame eğilirken canlı güncellenir),
--   tiltTime: eğilmeden düzelmeye kadar geçen süre, amount: dökülen su. HeldItemController:GetSpout(owner) de var.
-- Test / NPC: "HeldItemRig" etiketli karakter modeli kendi "Container" (ve "Water") attribute'uyla aynı yoldan kap tutar.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local CFG = GameConfig.HeldItem

local RIG_TAG = "HeldItemRig"
local BIND_NAME = "G28HeldItems"
local FIRST_PERSON_DISTANCE = 1.5 -- stud; kamera başa bu kadar yakınsa birinci şahıs sayılır

type Entry = {
	Owner: Instance, -- Player veya rig Model
	Id: string?,
	World: Model?,
	View: Model?, -- sadece yerel oyuncu
	WorldShown: boolean,
	ViewShown: boolean,
	LastWater: number,
	TiltStart: number,
	TiltAngle: number,
	Conns: { RBXScriptConnection },
}

local HeldItemController = {
	OnPour = Signal.new(),
}

local player = Players.LocalPlayer
local assets: Folder
local worldFolder: Folder
local entries: { [Instance]: Entry } = {}

local function getCharacter(owner: Instance): Model?
	if owner:IsA("Player") then
		return owner.Character
	end
	return if owner:IsA("Model") then owner else nil
end

local function prepare(model: Model, forView: boolean)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = not forView
		end
	end
end

local function clearModels(entry: Entry)
	if entry.World then
		entry.World:Destroy()
	end
	if entry.View then
		entry.View:Destroy()
	end
	entry.World, entry.View = nil, nil
	entry.WorldShown, entry.ViewShown = false, false
end

local function rebuild(entry: Entry)
	clearModels(entry)
	local id = entry.Owner:GetAttribute("Container")
	entry.Id = if type(id) == "string" then id else nil
	local template = entry.Id and assets:FindFirstChild(entry.Id)
	local cfg = entry.Id and CFG.Containers[entry.Id]
	if not template or not template:IsA("Model") or not cfg then
		return
	end
	entry.TiltAngle = cfg.TiltAngle or CFG.TiltAngle
	local world = template:Clone()
	prepare(world, false)
	entry.World = world
	if entry.Owner == player then
		local view = template:Clone()
		view.Name = "ViewModel"
		prepare(view, true)
		entry.View = view
	end
end

-- 0..1 eğilme oranı (yumuşak giriş, bekleme, yumuşak çıkış).
local function tiltAmount(entry: Entry, now: number): number
	local t = now - entry.TiltStart
	local function ease(a: number): number
		a = math.clamp(a, 0, 1)
		return a * a * (3 - 2 * a)
	end
	if t < 0 then
		return 0
	elseif t < CFG.TiltIn then
		return ease(t / CFG.TiltIn)
	elseif t < CFG.TiltIn + CFG.TiltHold then
		return 1
	elseif t < CFG.TiltIn + CFG.TiltHold + CFG.TiltOut then
		return 1 - ease((t - CFG.TiltIn - CFG.TiltHold) / CFG.TiltOut)
	end
	return 0
end

function HeldItemController:GetSpout(owner: Instance): Attachment?
	local entry = entries[owner]
	if not entry then
		return nil
	end
	local model = if entry.ViewShown then entry.View elseif entry.WorldShown then entry.World else nil
	local handle = model and model.PrimaryPart
	local spout = handle and handle:FindFirstChild("Spout")
	return if spout and spout:IsA("Attachment") then spout else nil
end

local function onWaterChanged(entry: Entry)
	local water = entry.Owner:GetAttribute("Water")
	water = if type(water) == "number" then water else 0
	local last = entry.LastWater
	entry.LastWater = water
	if water >= last or entry.Id == nil then
		return
	end
	-- Döküm: zaten eğikse eğik kalır (basılı tutunca dökümler art arda gelir)
	local now = os.clock()
	local a = tiltAmount(entry, now)
	entry.TiltStart = if a > 0 then now - CFG.TiltIn * a else now
	local spout = HeldItemController:GetSpout(entry.Owner)
	if spout then
		HeldItemController.OnPour:Fire(entry.Owner, spout, CFG.TiltIn + CFG.TiltHold + CFG.TiltOut, last - water)
	end
end

local function addOwner(owner: Instance)
	if entries[owner] then
		return
	end
	local water = owner:GetAttribute("Water")
	local entry: Entry = {
		Owner = owner,
		Id = nil,
		World = nil,
		View = nil,
		WorldShown = false,
		ViewShown = false,
		LastWater = if type(water) == "number" then water else 0,
		TiltStart = -math.huge,
		TiltAngle = CFG.TiltAngle,
		Conns = {},
	}
	entries[owner] = entry
	table.insert(entry.Conns, owner:GetAttributeChangedSignal("Container"):Connect(function()
		rebuild(entry)
		local w = owner:GetAttribute("Water")
		entry.LastWater = if type(w) == "number" then w else 0 -- kap değişimindeki kısma döküm sayılmaz
	end))
	table.insert(entry.Conns, owner:GetAttributeChangedSignal("Water"):Connect(function()
		onWaterChanged(entry)
	end))
	rebuild(entry)
end

local function removeOwner(owner: Instance)
	local entry = entries[owner]
	if not entry then
		return
	end
	for _, c in entry.Conns do
		c:Disconnect()
	end
	clearModels(entry)
	entries[owner] = nil
end

-- Karakterdeki tutma noktası (Grip'in bağlandığı yer).
local function anchorCFrame(character: Model, hold: string): CFrame?
	if hold == "Hand" then
		local hand = character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")
		if hand and hand:IsA("BasePart") then
			return hand.CFrame * CFrame.new(0, -hand.Size.Y / 2, 0)
		end
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.CFrame else nil
end

local function setShown(model: Model?, shown: boolean, parent: Instance)
	if model then
		model.Parent = if shown then parent else nil
	end
end

local function step()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local camPos = camera.CFrame.Position
	local now = os.clock()
	for owner, entry in entries do
		local cfg = entry.Id and CFG.Containers[entry.Id]
		local character = getCharacter(owner)
		if not cfg or not entry.World or not character or not character.Parent then
			if entry.WorldShown then
				setShown(entry.World, false, worldFolder)
				entry.WorldShown = false
			end
			if entry.ViewShown then
				setShown(entry.View, false, camera)
				entry.ViewShown = false
			end
			continue
		end
		local tilt = CFrame.Angles(-math.rad(entry.TiltAngle * tiltAmount(entry, now)), 0, 0)
		local anchor = anchorCFrame(character, cfg.Hold)

		-- Yerel oyuncu birinci şahısta: görünüm modeli
		local firstPerson = false
		if owner == player then
			local head = character:FindFirstChild("Head")
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			local extra = if humanoid then humanoid.CameraOffset.Magnitude else 0
			firstPerson = camera.CameraType ~= Enum.CameraType.Scriptable
				and head ~= nil
				and head:IsA("BasePart")
				and (camPos - head.Position).Magnitude < FIRST_PERSON_DISTANCE + extra
		end
		if firstPerson ~= entry.ViewShown then
			setShown(entry.View, firstPerson, camera)
			entry.ViewShown = firstPerson
		end
		if firstPerson and entry.View then
			local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
			local speed = if root then Vector3.new(root.AssemblyLinearVelocity.X, 0, root.AssemblyLinearVelocity.Z).Magnitude else 0
			local k = math.clamp(speed / 16, 0, 1.5)
			local bob = CFrame.new(math.cos(now * 4) * CFG.Sway * k, math.abs(math.sin(now * 8)) * CFG.Sway * k, 0)
			entry.View:PivotTo(camera.CFrame * cfg.View * bob * tilt)
		end

		-- Elde (üçüncü şahıs) model
		local showWorld = not firstPerson and anchor ~= nil and (camPos - (anchor :: CFrame).Position).Magnitude <= CFG.ShowDistance
		if showWorld ~= entry.WorldShown then
			setShown(entry.World, showWorld, worldFolder)
			entry.WorldShown = showWorld
		end
		if showWorld then
			(entry.World :: Model):PivotTo((anchor :: CFrame) * cfg.World * tilt)
		end
	end
end

function HeldItemController:Init()
	assets = ReplicatedStorage:WaitForChild("Assets"):WaitForChild("Containers") :: Folder
	worldFolder = Instance.new("Folder")
	worldFolder.Name = "HeldItems"
	worldFolder.Parent = workspace
end

function HeldItemController:Start()
	for _, p in Players:GetPlayers() do
		addOwner(p)
	end
	Players.PlayerAdded:Connect(addOwner)
	Players.PlayerRemoving:Connect(removeOwner)
	for _, rig in CollectionService:GetTagged(RIG_TAG) do
		addOwner(rig)
	end
	CollectionService:GetInstanceAddedSignal(RIG_TAG):Connect(addOwner)
	CollectionService:GetInstanceRemovedSignal(RIG_TAG):Connect(removeOwner)
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 2, step)
end

return HeldItemController
