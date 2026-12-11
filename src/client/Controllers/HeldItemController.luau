-- HeldItemController (G28, G35): elde kap modelleri (sadece istemcide, yeni remote yok).
-- Her istemci her oyuncunun "Container" attribute'una bakar ve o karakterin eline modelin kendi kopyasını koyar
-- (ReplicatedStorage/Assets/Containers/<ContainerId>). Kopyalar çarpışmasız, Anchored'dır ve her karede
-- karaktere göre konumlanır (GameConfig.HeldItem: Hand = sağ el, Chest = göğüs önü, Push = önde itilir).
-- Yerel oyuncu birinci şahısta kendi gövdesini görmez: kabı kameraya bağlı bir görünüm modeliyle (viewmodel)
-- ekranın sağ altında görür. Kuşbakışında (yerleştirme) eldeki kopyası görünür.
-- Player attribute'ları herkese yayınlandığı için aşağıdaki her şey başka oyuncuların kabında da görünür.
--
-- G35 cilası (GameConfig.Visuals.Held, hepsi görünüş, oyun kuralına dokunmaz):
--  * Kabın içindeki su: modeldeki "LenAxis" attribute'lu parçalar (Water, Water2...) Water/Capacity oranında boyanır.
--  * Yürürken iniş-kalkış / yana sallanma, dururken nefes. Hız Humanoid kökünün yatay hızından gelir.
--  * Vahada/kanalda dolarken (Water artarken) daldırma (büyük kaplarda sallanma + ağzına damla), bitince süzülen damla.
--  * Dökme: eğilme açısı doluluğa bağlı (dolu az, boşaldıkça çok). Boşalınca kısa silkelenme, ağızdan süzülen damla.
--    G35b: kap, Water azalmasına değil dökme durumuna göre eğilir: yerel oyuncuda InputController.IsPouring()
--    (anında), başkalarında sunucunun "Pouring" attribute'u. Dolu lekeye dökerken (su harcanmaz) de eğiktir.
--  * Dolu kaptan yürürken ara sıra damla. Tek paylaşımlı küçük yayıcı havuzu (kap başına yayıcı yok), sadece yakında.
--  * Yeni kap (Container değişir) ölçek "pop" + parıltı + ses; Carry / FillSpeed artınca parlama + ses.
--    Kayıt yüklemesinde ve oyuna ilk girişte çalmaz (DataLoaded + ReadyDelay).
-- Dışarıya (G29 akışı, G36 kolları): HeldItemController:IsPouring(owner) -> boolean, :GetTilt(owner) -> 0..1
--   (eğilme oranı, yumuşatılmış), :GetSpout(owner) -> kabın ağzı (WorldCFrame eğilirken canlı güncellenir).
--   owner: Player (veya test rig'i Model; rig "Pouring" attribute'uyla döker).
-- Test / NPC: "HeldItemRig" etiketli karakter modeli kendi "Container" (ve "Water", "Capacity") attribute'uyla aynı yoldan kap tutar.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ContainersConfig = require(Shared.Config:WaitForChild("ContainersConfig"))
local UpgradesConfig = require(Shared.Config:WaitForChild("UpgradesConfig"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))
local InputController = require(script.Parent:WaitForChild("InputController"))
local CFG = GameConfig.HeldItem
local HV = GameConfig.Visuals.Held

local RIG_TAG = "HeldItemRig"
local BIND_NAME = "G28HeldItems"
local FIRST_PERSON_DISTANCE = 1.5 -- stud; kamera başa bu kadar yakınsa birinci şahıs sayılır
local DROP_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"
local SPARK_TEXTURE = "rbxasset://textures/particles/sparkles_main.dds"
local UPGRADE_ATTRIBUTES = { "Carry", "FillSpeed" }
local TWO_PI = math.pi * 2

type WaterPart = {
	Part: BasePart,
	Axis: string, -- "X" (silindir) ya da "Y" (blok): boyun ekseni, model yukarısına bakar
	Size: Vector3,
	Len: number,
	Bottom: Vector3, -- model uzayında alt orta nokta
	Rot: CFrame, -- sadece dönüş
	Transparency: number,
	Hidden: boolean,
	LastLen: number,
	LastScale: number,
	LocalCF: CFrame,
}

type Rig = {
	Parts: { BasePart }, -- su yüzeyi dışındaki parçalar (BulkMoveTo ile taşınır)
	Rel: { CFrame }, -- parçaların Handle'a göre konumu
}

type Entry = {
	Owner: Instance, -- Player veya rig Model
	Id: string?,
	World: Model?,
	View: Model?, -- sadece yerel oyuncu
	WorldWater: { WaterPart },
	ViewWater: { WaterPart },
	WorldRig: Rig?,
	ViewRig: Rig?,
	WorldShown: boolean,
	ViewShown: boolean,
	WorldScale: number, -- modele uygulanmış ölçek
	ViewScale: number,
	Scale: number, -- istenen ölçek (pop / vurgu)
	LastWater: number,
	Water: number,
	Cap: number,
	Level: number, -- yumuşatılmış doluluk 0..1
	TiltW: number, -- 0..1 eğilme ilerlemesi (G35b: dökme durumuna doğru TiltIn / TiltOut hızıyla kayar)
	TiltAngle: number,
	TiltScale: number, -- doluluğa bağlı açı çarpanı (yumuşatılmış)
	PourActive: boolean,
	ShakeStart: number,
	LastIncrease: number,
	FillActive: boolean,
	FillStart: number,
	FillW: number,
	LiftIdx: number,
	FillMode: string,
	ViewLean: number,
	NextMouth: number,
	DripsLeft: number,
	NextDrip: number,
	NextWalkDrip: number,
	Phase: number,
	Amp: number,
	ReadyAt: number,
	Upgrades: { [string]: number? },
	PopKind: string?,
	PopStart: number,
	PopFx: boolean,
	Glow: { Highlights: { Highlight }, Start: number, Cfg: any }?,
	Conns: { RBXScriptConnection },
	-- önbellek (kare başına FindFirstChild / GetAttribute yok)
	Char: Model?,
	Root: BasePart?,
	Hand: BasePart?,
	Head: BasePart?,
	Humanoid: Humanoid?,
	WorldSpout: Attachment?,
	ViewSpout: Attachment?,
	Mounted: boolean,
}

local HeldItemController = {}

local player = Players.LocalPlayer
local assets: Folder
local worldFolder: Folder
local entries: { [Instance]: Entry } = {}

-- ===================== Parçacık havuzu (paylaşımlı, kap başına yayıcı yok) =====================

type FxSlot = { Part: Part, Emitter: ParticleEmitter }
local dripSlots: { FxSlot } = {}
local sparkSlots: { FxSlot } = {}
local dripIndex, sparkIndex = 0, 0

local function newFxPart(): Part
	local p = Instance.new("Part")
	p.Name = "HeldFx"
	p.Size = Vector3.one * 0.2
	p.Transparency = 1
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Parent = worldFolder
	return p
end

local function buildFxPools()
	local D = HV.Drips
	for _ = 1, D.PoolSize do
		local part = newFxPart()
		local e = Instance.new("ParticleEmitter")
		e.Texture = DROP_TEXTURE
		e.Color = ColorSequence.new(D.Color)
		e.LightEmission = 0.15
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, D.Size), NumberSequenceKeypoint.new(1, D.Size * 0.5) })
		e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 0.75) })
		e.Lifetime = NumberRange.new(0.45, 0.65)
		e.Speed = NumberRange.new(0, 1.2)
		e.SpreadAngle = Vector2.new(10, 10)
		e.EmissionDirection = Enum.NormalId.Bottom
		e.Acceleration = Vector3.new(0, -38, 0)
		e.Rate = 0
		e.Enabled = false
		e.Parent = part
		table.insert(dripSlots, { Part = part, Emitter = e })
	end
	for _ = 1, 3 do
		local part = newFxPart()
		local e = Instance.new("ParticleEmitter")
		e.Texture = SPARK_TEXTURE
		e.Color = ColorSequence.new(Color3.fromRGB(255, 240, 170), Color3.fromRGB(255, 255, 255))
		e.LightEmission = 0.8
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.38), NumberSequenceKeypoint.new(1, 0) })
		e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.7, 0.2), NumberSequenceKeypoint.new(1, 1) })
		e.Lifetime = NumberRange.new(0.45, 0.8)
		e.Speed = NumberRange.new(2, 5)
		e.SpreadAngle = Vector2.new(180, 180)
		e.EmissionDirection = Enum.NormalId.Top
		e.Acceleration = Vector3.new(0, -3, 0)
		e.Rotation = NumberRange.new(0, 360)
		e.RotSpeed = NumberRange.new(-120, 120)
		e.Rate = 0
		e.Enabled = false
		e.Parent = part
		table.insert(sparkSlots, { Part = part, Emitter = e })
	end
end

local function nearCamera(pos: Vector3, distance: number): boolean
	local camera = workspace.CurrentCamera
	return camera ~= nil and (camera.CFrame.Position - pos).Magnitude <= distance
end

local function emitDrip(pos: Vector3, count: number)
	if #dripSlots == 0 or not nearCamera(pos, HV.DripDistance) then
		return
	end
	dripIndex = dripIndex % #dripSlots + 1
	local slot = dripSlots[dripIndex]
	slot.Part.Position = pos
	slot.Emitter:Emit(count)
end

local function emitSpark(pos: Vector3, count: number)
	if #sparkSlots == 0 or not nearCamera(pos, HV.DripDistance * 1.5) then
		return
	end
	sparkIndex = sparkIndex % #sparkSlots + 1
	local slot = sparkSlots[sparkIndex]
	slot.Part.Position = pos
	slot.Emitter:Emit(count)
end

-- ===================== Yardımcılar =====================

local function getCharacter(owner: Instance): Model?
	if owner:IsA("Player") then
		return owner.Character
	end
	return if owner:IsA("Model") then owner else nil
end

local function ease(a: number): number
	a = math.clamp(a, 0, 1)
	return a * a * (3 - 2 * a)
end

local function prepare(model: Model, forView: boolean)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = not forView and d:GetAttribute("LenAxis") == nil
		end
	end
end

-- Modeldeki su yüzeyi parçalarını ("LenAxis" attribute'lu) toplar.
local function collectWater(model: Model): { WaterPart }
	local list = {}
	local handle = model.PrimaryPart
	if not handle then
		return list
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			local axis = d:GetAttribute("LenAxis")
			if axis == "X" or axis == "Y" then
				local rel = handle.CFrame:ToObjectSpace(d.CFrame)
				local len = if axis == "X" then d.Size.X else d.Size.Y
				table.insert(list, {
					Part = d,
					Axis = axis,
					Size = d.Size,
					Len = len,
					Bottom = rel.Position - Vector3.yAxis * (len / 2),
					Rot = rel - rel.Position,
					Transparency = d.Transparency,
					Hidden = false,
					LastLen = -1,
					LastScale = -1,
					LocalCF = CFrame.identity,
				})
			end
		end
	end
	return list
end

-- Su yüzeylerini doluluğa göre boyar. pivot: modelin şu anki PivotTo değeri, scale: modelin ölçeği.
-- forceHide: uzaktaki kapta (DetailDistance ötesi) yüzey kapalı.
local function updateWater(list: { WaterPart }, pivot: CFrame, frac: number, scale: number, forceHide: boolean)
	local hide = forceHide or frac < HV.Level.MinFraction
	for _, w in list do
		local p = w.Part
		if hide ~= w.Hidden then
			w.Hidden = hide
			p.Transparency = if hide then 1 else w.Transparency
		end
		if not hide then
			local l = w.Len * frac
			if l ~= w.LastLen or scale ~= w.LastScale then
				w.LastLen, w.LastScale = l, scale
				local s = w.Size * scale
				p.Size = if w.Axis == "X" then Vector3.new(l * scale, s.Y, s.Z) else Vector3.new(s.X, l * scale, s.Z)
				w.LocalCF = CFrame.new(w.Bottom * scale + Vector3.yAxis * (l * scale / 2)) * w.Rot
			end
			p.CFrame = pivot * w.LocalCF
		end
	end
end

-- Su yüzeyi dışındaki parçaları ve Handle'a göre konumlarını toplar.
local function collectRig(model: Model): Rig
	local rig: Rig = { Parts = {}, Rel = {} }
	local handle = model.PrimaryPart
	if not handle then
		return rig
	end
	local base = handle.CFrame
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("LenAxis") == nil then
			table.insert(rig.Parts, d)
			table.insert(rig.Rel, base:ToObjectSpace(d.CFrame))
		end
	end
	return rig
end

local function clearGlow(entry: Entry)
	if entry.Glow then
		for _, h in entry.Glow.Highlights do
			h:Destroy()
		end
		entry.Glow = nil
	end
end

local function clearModels(entry: Entry)
	clearGlow(entry)
	if entry.World then
		entry.World:Destroy()
	end
	if entry.View then
		entry.View:Destroy()
	end
	entry.World, entry.View = nil, nil
	entry.WorldSpout, entry.ViewSpout = nil, nil
	entry.WorldRig, entry.ViewRig = nil, nil
	entry.WorldWater, entry.ViewWater = {}, {}
	entry.WorldShown, entry.ViewShown = false, false
	entry.WorldScale, entry.ViewScale = 1, 1
end

local function cacheWater(entry: Entry)
	local water = entry.Owner:GetAttribute("Water")
	entry.Water = if type(water) == "number" then water else 0
	local cap = entry.Owner:GetAttribute("Capacity")
	if type(cap) ~= "number" or cap <= 0 then
		local def = entry.Id and ContainersConfig.ById[entry.Id]
		cap = if def then def.Capacity else 1
	end
	entry.Cap = cap
end

local function targetLevel(entry: Entry): number
	return math.clamp(entry.Water / math.max(entry.Cap, 0.001), 0, 1)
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
	local vcfg = HV.Containers[entry.Id] or {}
	entry.FillMode = vcfg.Fill or "Dip"
	entry.ViewLean = vcfg.ViewLean or 0
	entry.TiltAngle = cfg.TiltAngle or CFG.TiltAngle
	cacheWater(entry)
	entry.Level = targetLevel(entry)
	entry.TiltScale = HV.PourTilt.MinScale + (1 - HV.PourTilt.MinScale) * (1 - entry.Level)
	local world = template:Clone()
	prepare(world, false)
	entry.World = world
	entry.WorldWater = collectWater(world)
	entry.WorldRig = collectRig(world)
	local worldSpout = world.PrimaryPart and world.PrimaryPart:FindFirstChild("Spout")
	entry.WorldSpout = if worldSpout and worldSpout:IsA("Attachment") then worldSpout else nil
	if entry.Owner == player then
		local view = template:Clone()
		view.Name = "ViewModel"
		prepare(view, true)
		entry.View = view
		entry.ViewWater = collectWater(view)
		entry.ViewRig = collectRig(view)
		local viewSpout = view.PrimaryPart and view.PrimaryPart:FindFirstChild("Spout")
		entry.ViewSpout = if viewSpout and viewSpout:IsA("Attachment") then viewSpout else nil
	end
end

-- 0..1 eğilme oranı (yumuşak giriş ve çıkış).
local function tiltAmount(entry: Entry): number
	return ease(entry.TiltW)
end

-- G35b: sahibi şu an döküyor mu. Yerel oyuncu kendi tahminini kullanır (basınca anında eğilir),
-- başkaları sunucunun yayınladığı Pouring attribute'unu.
function HeldItemController:IsPouring(owner: Instance): boolean
	if owner == player then
		return InputController.IsPouring()
	end
	return owner:GetAttribute("Pouring") == true
end

-- G35b / G36: kabın o anki eğilme oranı (0 düz, 1 tam eğik).
function HeldItemController:GetTilt(owner: Instance): number
	local entry = entries[owner]
	return if entry then tiltAmount(entry) else 0
end

function HeldItemController:GetSpout(owner: Instance): Attachment?
	local entry = entries[owner]
	if not entry then
		return nil
	end
	return if entry.ViewShown then entry.ViewSpout elseif entry.WorldShown then entry.WorldSpout else nil
end

-- ===================== Olaylar =====================

local function isReady(entry: Entry, now: number): boolean
	return now >= entry.ReadyAt
end

local function onWaterChanged(entry: Entry)
	local water = entry.Owner:GetAttribute("Water")
	water = if type(water) == "number" then water else 0
	local last = entry.LastWater
	entry.LastWater = water
	cacheWater(entry)
	local now = os.clock()
	if water > last + 1e-4 and entry.Id ~= nil and isReady(entry, now) then
		entry.LastIncrease = now
	end
end

-- Yeni kap ya da geliştirme parlaması: ölçek animasyonu step içinde, parıltı ve ses burada başlar.
local function startPop(entry: Entry, kind: string)
	local now = os.clock()
	entry.PopKind = kind
	entry.PopStart = now
	entry.PopFx = true
	clearGlow(entry)
	local cfg = if kind == "Pop" then HV.Pop else HV.Upgrade
	local highlights = {}
	for _, model in { entry.World, entry.View } do
		if model then
			local h = Instance.new("Highlight")
			h.Name = "G35Glow"
			h.FillColor = cfg.Glow.Color
			h.OutlineColor = cfg.Glow.Color
			h.FillTransparency = cfg.Glow.FillStart
			h.OutlineTransparency = 0.5
			h.DepthMode = Enum.HighlightDepthMode.Occluded
			h.Adornee = model
			h.Parent = model
			table.insert(highlights, h)
		end
	end
	entry.Glow = { Highlights = highlights, Start = now, Cfg = cfg.Glow }
	local character = getCharacter(entry.Owner)
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		AudioController.PlayAt(if kind == "Pop" then "ContainerNew" else "UpgradeShine", root.Position)
	end
end

local function onContainerChanged(entry: Entry)
	local prev = entry.Id
	rebuild(entry)
	entry.LastWater = entry.Water -- kap değişimindeki kısma döküm sayılmaz
	entry.PourActive = false
	if prev ~= nil and entry.Id ~= nil and entry.Id ~= prev and isReady(entry, os.clock()) then
		startPop(entry, "Pop")
	end
end

local function onUpgradeChanged(entry: Entry, id: string)
	local value = entry.Owner:GetAttribute(UpgradesConfig.AttributeName(id))
	value = if type(value) == "number" then value else nil
	local prev = entry.Upgrades[id]
	entry.Upgrades[id] = value
	if prev ~= nil and value ~= nil and value > prev and entry.Id ~= nil and isReady(entry, os.clock()) then
		startPop(entry, "Upgrade")
	end
end

local function addOwner(owner: Instance)
	if entries[owner] then
		return
	end
	local now = os.clock()
	local isPlayer = owner:IsA("Player")
	local entry: Entry = {
		Owner = owner,
		Id = nil,
		World = nil,
		View = nil,
		WorldWater = {},
		ViewWater = {},
		WorldRig = nil,
		ViewRig = nil,
		WorldShown = false,
		ViewShown = false,
		WorldScale = 1,
		ViewScale = 1,
		Scale = 1,
		LastWater = 0,
		Water = 0,
		Cap = 1,
		Level = 0,
		TiltW = 0,
		TiltAngle = CFG.TiltAngle,
		TiltScale = 1,
		PourActive = false,
		ShakeStart = -math.huge,
		LastIncrease = -math.huge,
		FillActive = false,
		FillStart = 0,
		FillW = 0,
		LiftIdx = -1,
		FillMode = "Dip",
		ViewLean = 0,
		NextMouth = 0,
		DripsLeft = 0,
		NextDrip = 0,
		NextWalkDrip = now + HV.Drips.WalkInterval.Min + math.random() * (HV.Drips.WalkInterval.Max - HV.Drips.WalkInterval.Min),
		Phase = 0,
		Amp = 0,
		-- Kayıt yüklenene kadar (DataLoaded) ve sonrasında ReadyDelay sn efekt yok. Rig'lerde kısa bekleme.
		ReadyAt = if not isPlayer then now + 0.5 elseif owner:GetAttribute("DataLoaded") == true then now + HV.ReadyDelay else math.huge,
		Upgrades = {},
		PopKind = nil,
		PopStart = -math.huge,
		PopFx = false,
		Glow = nil,
		Conns = {},
		Char = nil,
		Root = nil,
		Hand = nil,
		Head = nil,
		Humanoid = nil,
		WorldSpout = nil,
		ViewSpout = nil,
		Mounted = owner:GetAttribute("Mounted") == true,
	}
	local water = owner:GetAttribute("Water")
	entry.LastWater = if type(water) == "number" then water else 0
	for _, id in UPGRADE_ATTRIBUTES do
		local v = owner:GetAttribute(UpgradesConfig.AttributeName(id))
		entry.Upgrades[id] = if type(v) == "number" then v else nil
	end
	entries[owner] = entry
	table.insert(entry.Conns, owner:GetAttributeChangedSignal("Container"):Connect(function()
		onContainerChanged(entry)
	end))
	table.insert(entry.Conns, owner:GetAttributeChangedSignal("Water"):Connect(function()
		onWaterChanged(entry)
	end))
	table.insert(entry.Conns, owner:GetAttributeChangedSignal("Capacity"):Connect(function()
		cacheWater(entry)
	end))
	table.insert(entry.Conns, owner:GetAttributeChangedSignal("Mounted"):Connect(function()
		entry.Mounted = owner:GetAttribute("Mounted") == true
	end))
	for _, id in UPGRADE_ATTRIBUTES do
		table.insert(entry.Conns, owner:GetAttributeChangedSignal(UpgradesConfig.AttributeName(id)):Connect(function()
			onUpgradeChanged(entry, id)
		end))
	end
	if isPlayer then
		table.insert(entry.Conns, owner:GetAttributeChangedSignal("DataLoaded"):Connect(function()
			if owner:GetAttribute("DataLoaded") == true and entry.ReadyAt == math.huge then
				entry.ReadyAt = os.clock() + HV.ReadyDelay
			end
		end))
	end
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

-- ===================== Kare güncellemesi =====================

-- Karakter parçalarını önbelleğe alır (kare başına FindFirstChild yok; eksikse yeniden aranır).
local function refreshChar(entry: Entry, character: Model, wantHead: boolean)
	if entry.Char ~= character then
		entry.Char = character
		entry.Root, entry.Hand, entry.Head, entry.Humanoid = nil, nil, nil, nil
	end
	local root = entry.Root
	if not root or root.Parent == nil then
		local r = character:FindFirstChild("HumanoidRootPart")
		entry.Root = if r and r:IsA("BasePart") then r else nil
	end
	local hand = entry.Hand
	if not hand or hand.Parent == nil then
		local h = character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")
		entry.Hand = if h and h:IsA("BasePart") then h else nil
	end
	if wantHead then
		local head = entry.Head
		if not head or head.Parent == nil then
			local h = character:FindFirstChild("Head")
			entry.Head = if h and h:IsA("BasePart") then h else nil
		end
		if not entry.Humanoid then
			entry.Humanoid = character:FindFirstChildOfClass("Humanoid")
		end
	end
end

-- Karakterdeki tutma noktası (Grip'in bağlandığı yer).
local function anchorCFrame(entry: Entry, hold: string): CFrame?
	if hold == "Hand" then
		local hand = entry.Hand
		if hand then
			return hand.CFrame * CFrame.new(0, -hand.Size.Y / 2, 0)
		end
		return nil
	end
	local root = entry.Root
	return if root then root.CFrame else nil
end

local function setShown(model: Model?, shown: boolean, parent: Instance)
	if model then
		model.Parent = if shown then parent else nil
	end
end

-- Daldırma dalgası: 0..1 (iner, bekler, çıkar, dinlenir).
local function dipShape(c: number): number
	local D = HV.Dip
	if c < D.DownFrac then
		return ease(c / D.DownFrac)
	elseif c < D.DownFrac + D.HoldFrac then
		return 1
	elseif c < D.DownFrac + D.HoldFrac + D.UpFrac then
		return 1 - ease((c - D.DownFrac - D.HoldFrac) / D.UpFrac)
	end
	return 0
end

local function easeOutBack(x: number): number
	local c1 = HV.Pop.Overshoot
	local c3 = c1 + 1
	local y = x - 1
	return 1 + c3 * y * y * y + c1 * y * y
end

-- Yumuşatma katsayıları (kare başına bir kez hesaplanır, kap başına exp yok).
local K = { Level = 0, Tilt = 0, Walk = 0, Dip = 0 }

-- Pop / vurgu ölçeği ve parıltı.
local function updatePop(entry: Entry, now: number)
	local scale = 1
	if entry.PopKind then
		local cfg = if entry.PopKind == "Pop" then HV.Pop else HV.Upgrade
		local p = (now - entry.PopStart) / cfg.Time
		if p >= 1 then
			entry.PopKind = nil
		elseif entry.PopKind == "Pop" then
			scale = HV.Pop.StartScale + (1 - HV.Pop.StartScale) * easeOutBack(p)
		else
			scale = 1 + HV.Upgrade.Pulse * math.sin(math.pi * p)
		end
	end
	entry.Scale = scale
	local glow = entry.Glow
	if glow then
		local g = (now - glow.Start) / glow.Cfg.Time
		if g >= 1 then
			clearGlow(entry)
		else
			local ft = glow.Cfg.FillStart + (1 - glow.Cfg.FillStart) * ease(g)
			for _, h in glow.Highlights do
				h.FillTransparency = ft
				h.OutlineTransparency = 0.5 + 0.5 * ease(g)
			end
		end
	end
end

-- Bir kapın zamanla değişen durumunu ilerletir ve model uzayındaki hareketi hesaplar.
-- far: DetailDistance ötesi; sadece eğilme (G29 ağzı doğru kalsın), sallanma/daldırma/silkelenme yok.
-- Dönüş: x, y (stud), pitch, roll (radyan, pitch eksi = öne).
local function simulate(entry: Entry, dt: number, now: number, speed: number, view: boolean, far: boolean): (number, number, number, number)
	local target = targetLevel(entry)
	entry.Level += (target - entry.Level) * K.Level

	-- Dökme: doluluğa bağlı açı çarpanı
	local pt = HV.PourTilt
	local wantScale = pt.MinScale + (1 - pt.MinScale) * (1 - target)
	entry.TiltScale += (wantScale - entry.TiltScale) * K.Tilt
	-- G35b: eğilme dökme durumuna doğru kayar
	local pouringNow = entry.Id ~= nil and HeldItemController:IsPouring(entry.Owner)
	if pouringNow then
		entry.TiltW = math.min(1, entry.TiltW + dt / CFG.TiltIn)
	else
		entry.TiltW = math.max(0, entry.TiltW - dt / CFG.TiltOut)
	end
	local tilt = tiltAmount(entry)
	local pitchDeg = -entry.TiltAngle * entry.TiltScale * tilt

	-- Döküm bitti mi? Ağızdan süzülen damla; kap boşaldıysa silkelenme.
	if entry.PourActive and not pouringNow then
		entry.DripsLeft = HV.Drips.PourDrops
		entry.NextDrip = now + CFG.TiltOut * 0.5
		if entry.Water < 1 then
			entry.ShakeStart = now
		end
	end
	entry.PourActive = pouringNow

	updatePop(entry, now)
	if far then
		return 0, 0, math.rad(pitchDeg), 0
	end

	-- Dolum (daldırma / sallanma)
	local D = HV.Dip
	local filling = now - entry.LastIncrease < D.GraceTime
	if filling and not entry.FillActive then
		entry.FillActive = true
		entry.FillStart = now
		entry.LiftIdx = -1
	elseif not filling and entry.FillActive then
		entry.FillActive = false
		entry.DripsLeft = D.FinishDrops
		entry.NextDrip = now + 0.15
	end
	local fillTarget = if filling and tilt < 0.05 then 1 else 0
	entry.FillW += (fillTarget - entry.FillW) * K.Dip
	local dipAngle, dipDrop, fillRoll, fillBounce = 0, 0, 0, 0
	if entry.FillW > 0.002 then
		if entry.FillMode == "Shake" then
			local s = math.sin(now * TWO_PI * HV.Pour.Hz)
			fillRoll = s * HV.Pour.Roll * entry.FillW
			fillBounce = math.abs(s) * HV.Pour.Bounce * entry.FillW
		else
			local cyc = (now - entry.FillStart) / D.Period
			local idx = math.floor(cyc)
			local dip = dipShape(cyc - idx) * entry.FillW
			dipAngle = (if view then D.ViewAngle else D.Angle) * dip
			dipDrop = (if view then D.ViewDrop else D.Drop) * dip
			-- Kaldırırken damlalar
			if filling and cyc - idx >= D.DownFrac + D.HoldFrac and entry.LiftIdx ~= idx then
				entry.LiftIdx = idx
				entry.DripsLeft = math.max(entry.DripsLeft, D.LiftDrops)
				entry.NextDrip = now
			end
		end
	end

	-- Silkelenme
	local shakePitch, shakeRoll = 0, 0
	local u = (now - entry.ShakeStart) / HV.Shake.Duration
	if u >= 0 and u < 1 then
		local decay = (1 - u) * (1 - u)
		shakePitch = math.sin(u * HV.Shake.Cycles * TWO_PI) * HV.Shake.Pitch * decay
		shakeRoll = math.cos(u * HV.Shake.Cycles * TWO_PI) * HV.Shake.Roll * decay
	end

	-- Yürüme sallanması ve nefes
	local W = HV.Walk
	local set = if view then W.View else W.World
	local ampTarget = if speed < 0.5 then 0 else math.clamp(speed / GameConfig.BaseWalkSpeed, 0, 1.6)
	if speed > W.RunSpeed then
		ampTarget *= W.RunScale
	end
	entry.Amp += (ampTarget - entry.Amp) * K.Walk
	entry.Phase += dt * TWO_PI * speed * W.StepsPerStud
	local busy = 1 - (1 - W.BusyScale) * math.max(tilt, entry.FillW)
	local amp = entry.Amp * busy * (if entry.Mounted then W.MountedScale else 1)
	local ph = entry.Phase
	local breathW = 1 - math.min(entry.Amp, 1)
	local breath = math.sin(now * TWO_PI * W.Breath.Hz)
	local x = math.sin(ph) * set.X * amp
	local y = math.cos(2 * ph) * set.Y * amp + breath * W.Breath.Y * breathW - dipDrop + fillBounce
	local pitch = math.rad(
		math.cos(2 * ph + 0.8) * set.Pitch * amp + breath * W.Breath.Pitch * breathW + pitchDeg - dipAngle + shakePitch
	)
	local roll = math.rad(math.sin(ph) * set.Roll * amp + fillRoll + shakeRoll)
	return x, y, pitch, roll
end

-- Damlalar ve parıltı (kap gösterilirken, ağız konumu güncel olduğunda). Sadece yakında.
local function emitEffects(entry: Entry, now: number, speed: number)
	local spout = if entry.ViewShown then entry.ViewSpout else entry.WorldSpout
	if not spout then
		return
	end
	local needFx = entry.PopFx or entry.DripsLeft > 0 or (entry.FillMode == "Shake" and entry.FillW > 0.5) or (speed > 3 and now >= entry.NextWalkDrip)
	if not needFx then
		return
	end
	local pos = spout.WorldPosition
	if entry.PopFx then
		entry.PopFx = false
		local popModel = if entry.ViewShown then entry.View else entry.World
		local handle = popModel and popModel.PrimaryPart
		local cfg = if entry.PopKind == "Upgrade" then HV.Upgrade else HV.Pop
		emitSpark(if handle then handle.Position else pos, cfg.SparkCount)
	end
	-- Süzülen damlalar (döküm sonrası, dolum sonrası, kaldırırken)
	if entry.DripsLeft > 0 and now >= entry.NextDrip then
		entry.DripsLeft -= 1
		entry.NextDrip = now + HV.Drips.DropInterval * (0.8 + math.random() * 0.7)
		emitDrip(pos, 1)
	end
	-- Büyük kaplarda dolarken ağzına su girer
	if entry.FillMode == "Shake" and entry.FillW > 0.5 and now >= entry.NextMouth then
		entry.NextMouth = now + HV.Pour.MouthInterval
		emitDrip(pos + Vector3.yAxis * HV.Pour.MouthHeight, 1)
	end
	-- Dolu kaptan yürürken ara sıra tek damla
	if speed > 3 and now >= entry.NextWalkDrip then
		local WI = HV.Drips.WalkInterval
		entry.NextWalkDrip = now + WI.Min + math.random() * (WI.Max - WI.Min)
		if entry.Level >= HV.Drips.WalkMinFraction then
			emitDrip(pos, 1)
		end
	end
end

-- Tüm görünen kapların parçaları kare başına tek BulkMoveTo ile taşınır (PivotTo'dan çok daha ucuz).
local movePartsList: { BasePart } = {}
local moveCFrames: { CFrame } = {}
local moveCount = 0

local function queueRig(rig: Rig, pivot: CFrame)
	local parts, rel = rig.Parts, rig.Rel
	local n = moveCount
	for i = 1, #parts do
		n += 1
		movePartsList[n] = parts[i]
		moveCFrames[n] = pivot * rel[i]
	end
	moveCount = n
end

local function flushMoves(previous: number)
	for i = moveCount + 1, previous do
		movePartsList[i] = nil
		moveCFrames[i] = nil
	end
	if moveCount > 0 then
		workspace:BulkMoveTo(movePartsList, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

local profileTotal, profileFrames, profileSince = 0, 0, 0
local profiling = false
local pSim, pMove, pFx = 0, 0, 0
local stepInner

-- Teşhis: workspace.HeldItems'a Profile = true yazılınca kare başına ortalama ms "Prof_Step" olarak yayınlanır.
local function step(dt: number)
	profiling = worldFolder:GetAttribute("Profile") == true
	if not profiling then
		stepInner(dt)
		return
	end
	local t0 = os.clock()
	stepInner(dt)
	profileTotal += os.clock() - t0
	profileFrames += 1
	profileSince += dt
	if profileSince >= 1 then
		worldFolder:SetAttribute("Prof_Step", profileTotal / profileFrames * 1000)
		worldFolder:SetAttribute("Prof_Sim", pSim / profileFrames * 1000)
		worldFolder:SetAttribute("Prof_Move", pMove / profileFrames * 1000)
		worldFolder:SetAttribute("Prof_Fx", pFx / profileFrames * 1000)
		profileTotal, profileFrames, profileSince = 0, 0, 0
		pSim, pMove, pFx = 0, 0, 0
	end
end

stepInner = function(dt: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	dt = math.min(dt, 0.1)
	local camCF = camera.CFrame
	local camPos = camCF.Position
	local now = os.clock()
	K.Level = 1 - math.exp(-dt * HV.Level.Smooth)
	K.Tilt = 1 - math.exp(-dt * HV.PourTilt.Smooth)
	K.Walk = 1 - math.exp(-dt * HV.Walk.Smooth)
	K.Dip = 1 - math.exp(-dt * HV.Dip.Smooth)
	local previousMoves = moveCount
	moveCount = 0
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
		local isLocal = owner == player
		refreshChar(entry, character, isLocal)
		local anchor = anchorCFrame(entry, cfg.Hold)

		-- Yerel oyuncu birinci şahısta: görünüm modeli
		local firstPerson = false
		if isLocal then
			local head = entry.Head
			local humanoid = entry.Humanoid
			local extra = if humanoid then humanoid.CameraOffset.Magnitude else 0
			firstPerson = camera.CameraType ~= Enum.CameraType.Scriptable
				and head ~= nil
				and (camPos - head.Position).Magnitude < FIRST_PERSON_DISTANCE + extra
		end
		if firstPerson ~= entry.ViewShown then
			setShown(entry.View, firstPerson, camera)
			entry.ViewShown = firstPerson
		end
		local dist = if anchor then (camPos - (anchor :: CFrame).Position).Magnitude else math.huge
		local showWorld = not firstPerson and anchor ~= nil and dist <= CFG.ShowDistance
		if showWorld ~= entry.WorldShown then
			setShown(entry.World, showWorld, worldFolder)
			entry.WorldShown = showWorld
		end
		if not (firstPerson or showWorld) then
			continue
		end

		local far = showWorld and dist > HV.DetailDistance
		local root = entry.Root
		local speed = 0
		if root and not far then
			local v = root.AssemblyLinearVelocity
			speed = math.sqrt(v.X * v.X + v.Z * v.Z)
		end
		local tA = if profiling then os.clock() else 0
		local x, y, pitch, roll = simulate(entry, dt, now, speed, firstPerson, far)
		local tB = if profiling then os.clock() else 0
		local motion = CFrame.new(x, y, 0) * CFrame.Angles(pitch, 0, roll)
		local scale = entry.Scale

		if firstPerson and entry.View then
			local view = entry.View
			if entry.ViewScale ~= scale then
				entry.ViewScale = scale
				view:ScaleTo(scale)
			end
			local pivot = camCF * cfg.View * CFrame.Angles(math.rad(entry.ViewLean), 0, 0) * motion
			if scale == 1 and entry.ViewRig then
				queueRig(entry.ViewRig, pivot)
			else
				view:PivotTo(pivot)
			end
			updateWater(entry.ViewWater, pivot, entry.Level, scale, false)
		elseif showWorld then
			local world = entry.World :: Model
			if entry.WorldScale ~= scale then
				entry.WorldScale = scale
				world:ScaleTo(scale)
			end
			local pivot = (anchor :: CFrame) * cfg.World * motion
			if scale == 1 and entry.WorldRig then
				queueRig(entry.WorldRig, pivot)
			else
				world:PivotTo(pivot)
			end
			updateWater(entry.WorldWater, pivot, entry.Level, scale, far)
		end
		local tC = if profiling then os.clock() else 0
		if not far then
			emitEffects(entry, now, speed)
		end
		if profiling then
			pSim += tB - tA
			pMove += tC - tB
			pFx += os.clock() - tC
		end
	end
	local tF = if profiling then os.clock() else 0
	flushMoves(previousMoves)
	if profiling then
		pMove += os.clock() - tF
	end
end

function HeldItemController:Init()
	assets = ReplicatedStorage:WaitForChild("Assets"):WaitForChild("Containers") :: Folder
	worldFolder = Instance.new("Folder")
	worldFolder.Name = "HeldItems"
	worldFolder.Parent = workspace
end

function HeldItemController:Start()
	if HV.Enabled then
		buildFxPools()
	end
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
