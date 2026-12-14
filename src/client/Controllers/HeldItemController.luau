-- HeldItemController (G28, G35): elde kap modelleri (sadece istemcide, yeni remote yok).
-- Her istemci her oyuncunun "Container" attribute'una bakar ve o karakterin eline modelin kendi kopyasını koyar
-- (ReplicatedStorage/Assets/Containers/<ContainerId>). Kopyalar çarpışmasız, Anchored'dır ve her karede
-- karaktere göre konumlanır (GameConfig.HeldItem: Hand = sağ el, Chest = göğüs önü, Push = önde itilir).
-- Yerel oyuncu birinci şahısta kendi gövdesini görmez: kabı kameraya bağlı bir görünüm modeliyle (viewmodel)
-- ekranın sağ altında görür. Kuşbakışında (yerleştirme) eldeki kopyası görünür.
--
-- G36 eller (sadece görünüş, yeni remote yok):
--  * Kap artık HumanoidRootPart'a göre durur (CFG.Containers[..].World, karakter boyuyla ölçekli; kol yetmezse omza
--    doğru çekilir). Karakterin gerçek kolları IKControl (Position + Pole) ile kaba uzanır: RightGripAttachment -> Grip
--    (ya da GripR), iki elli kaplarda (Chest, Push) LeftGripAttachment -> GripL. Transform kullanılmaz: R15 bilek
--    sınırları (koni 30°, bükülme ±10°) el yönünü zorlayınca el kaptan ~0.15-0.35 stud kopuyordu. Pole (kökte, ARMS.Pole)
--    dirseği dışarı-aşağı-geri kırar. IK her istemcide herkes için kurulur; uzak (ShowDistance) ya da gizli kapta kapalı.
--  * Birinci şahısta kameraya bağlı ayrı bir kol modeli ("ViewArms"): avatarın kol parçaları, Shirt, BodyColors ve kola
--    bağlı katmansız aksesuarların kopyası. Duruş iki kemikli analitik IK ile her karede hesaplanır (omuz ekranın altında).
--    Katmanlı giysi (WrapLayer) bu modele kopyalanmaz.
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
-- G44: sahibinin HoseOn attribute'u true iken kabın yerine elde hortum nozulu (Util/HoseModels) durur; akış ağzı nozulun ucu.
-- Test / NPC: "HeldItemRig" etiketli karakter modeli kendi "Container" (ve "Water", "Capacity") attribute'uyla aynı yoldan kap tutar.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ContainersConfig = require(Shared.Config:WaitForChild("ContainersConfig"))
local UpgradesConfig = require(Shared.Config:WaitForChild("UpgradesConfig"))
local SkinsConfig = require(Shared.Config:WaitForChild("SkinsConfig"))
local HoseModels = require(Shared:WaitForChild("Util"):WaitForChild("HoseModels"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))
local InputController = require(script.Parent:WaitForChild("InputController"))
local CFG = GameConfig.HeldItem
local HV = GameConfig.Visuals.Held
local ARMS = CFG.Arms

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
	SurfaceOnly: boolean, -- true: kalın jel blok yerine ince sıvı yüzeyi diski yükselir
	SurfaceThickness: number,
	BottomRadiusScale: number, -- konik kova/bardak duvarına tam oturması için taban yarıçap oranı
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
	-- G36 eller
	TwoHands: boolean,
	HandFrameR: CFrame, -- elin tutma çerçevesinin kap (Handle) uzayındaki yeri
	HandFrameL: CFrame,
	TargetR: Attachment?, -- dünya kopyasındaki IK hedefleri
	TargetL: Attachment?,
	IKR: IKControl?,
	IKL: IKControl?,
	IKHandR: BasePart?, -- IK kurulduğu andaki el parçaları (avatar değişirse yeniden kurulur)
	IKHandL: BasePart?,
	Poles: { Attachment }, -- kökteki dirsek yönü attachment'ları (sadece bu istemcide)
	IKOnR: boolean,
	IKOnL: boolean,
	-- omzun kök uzayındaki yeri ve kolun omuzdan tutma noktasına uzanma boyu (IK kurulunca ölçülür)
	ShoulderR: Vector3?,
	ShoulderL: Vector3?,
	ReachR: number,
	ReachL: number,
}

local HeldItemController = {}

local player = Players.LocalPlayer
local assets: Folder
local nozzleTemplate: Model? = nil -- G44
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
				local surfaceOnly = d:GetAttribute("SurfaceOnly") == true
				local surfThick = d:GetAttribute("SurfaceThickness")
				local bottomScale = d:GetAttribute("BottomRadiusScale")
				table.insert(list, {
					Part = d,
					Axis = axis,
					Size = d.Size,
					Len = len,
					Bottom = rel.Position - Vector3.yAxis * (len / 2),
					Rot = rel - rel.Position,
					Transparency = d.Transparency,
					SurfaceOnly = surfaceOnly,
					SurfaceThickness = if type(surfThick) == "number" and surfThick > 0 then surfThick else 0.035,
					BottomRadiusScale = if type(bottomScale) == "number" and bottomScale > 0 then bottomScale else 1,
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
				if w.SurfaceOnly then
					-- İnce sıvı yüzeyi diski: jel blok gibi görünmeden dolulukla yükselir ve konik duvara oturur
					local rScale = w.BottomRadiusScale + (1 - w.BottomRadiusScale) * frac
					local thick = math.min(w.SurfaceThickness, math.max(l, 0.015)) * scale
					p.Size = if w.Axis == "X"
						then Vector3.new(thick, s.Y * rScale, s.Z * rScale)
						else Vector3.new(s.X * rScale, thick, s.Z * rScale)
					w.LocalCF = CFrame.new(w.Bottom * scale + Vector3.yAxis * (l * scale - thick * 0.5)) * w.Rot
				else
					p.Size = if w.Axis == "X" then Vector3.new(l * scale, s.Y, s.Z) else Vector3.new(s.X, l * scale, s.Z)
					w.LocalCF = CFrame.new(w.Bottom * scale + Vector3.yAxis * (l * scale / 2)) * w.Rot
				end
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

-- G49: kap görünümü. Gövde ("Frame") ve şişe bağlantıları ("Fittings") boyanır; su, cam ve Handle'a dokunulmaz.
-- Classic (ya da bilinmeyen Id) şablondaki özgün renge döner. Model yeniden kurulmaz, sadece renk yazılır.
local SKIN_PARTS = { Frame = "Color", Fittings = "Accent" }
local function applySkin(model: Model?, template: Instance?, skinId: any)
	if not model or not template then
		return
	end
	local skin = if type(skinId) == "string" then SkinsConfig.ById[skinId] else nil
	if skin and skin.Kind ~= "Container" then
		skin = nil
	end
	for _, d in model:GetDescendants() do
		local field = SKIN_PARTS[d.Name]
		if field and d:IsA("BasePart") then
			local source = template:FindFirstChild(d.Name, true)
			local custom: Color3? = if skin then ((skin :: any)[field] or skin.Color) else nil
			if custom then
				if d:IsA("UnionOperation") then
					d.UsePartColor = true
				end
				d.Color = custom
				d.Material = skin and skin.Material or Enum.Material.SmoothPlastic
			elseif source and source:IsA("BasePart") then
				if d:IsA("UnionOperation") and source:IsA("UnionOperation") then
					d.UsePartColor = source.UsePartColor
				end
				d.Color = source.Color
				d.Material = source.Material
			end
		end
	end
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
	entry.TargetR, entry.TargetL = nil, nil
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
	-- G44: hortum takılıyken nozul
	if entry.Owner:GetAttribute("HoseOn") == true and nozzleTemplate then
		id = "Nozzle"
	end
	entry.Id = if type(id) == "string" then id else nil
	local template = if entry.Id == "Nozzle" then nozzleTemplate else entry.Id and assets:FindFirstChild(entry.Id)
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
	if entry.Id ~= "Nozzle" then
		applySkin(world, template, entry.Owner:GetAttribute(SkinsConfig.Attributes.Container))
	end
	entry.World = world
	entry.WorldWater = collectWater(world)
	entry.WorldRig = collectRig(world)
	local worldSpout = world.PrimaryPart and world.PrimaryPart:FindFirstChild("Spout")
	entry.WorldSpout = if worldSpout and worldSpout:IsA("Attachment") then worldSpout else nil
	-- G36: elin kaptaki tutma çerçeveleri ve IK hedefleri
	entry.TwoHands = cfg.Hold ~= "Hand"
	local handle = world.PrimaryPart
	local function gripPos(name: string): Vector3
		local a = handle and handle:FindFirstChild(name)
		return if a and a:IsA("Attachment") then a.Position else Vector3.zero
	end
	entry.HandFrameR = CFrame.new(gripPos(if entry.TwoHands then "GripR" else "Grip")) * (cfg.HandR or CFrame.identity)
	entry.HandFrameL = CFrame.new(gripPos("GripL")) * (cfg.HandL or CFrame.identity)
	if handle then
		local tr = Instance.new("Attachment")
		tr.Name = "IKHandR"
		tr.CFrame = entry.HandFrameR
		tr.Parent = handle
		entry.TargetR = tr
		if entry.TwoHands then
			local tl = Instance.new("Attachment")
			tl.Name = "IKHandL"
			tl.CFrame = entry.HandFrameL
			tl.Parent = handle
			entry.TargetL = tl
		end
	end
	if entry.IKR then
		entry.IKR.Target = entry.TargetR
	end
	if entry.IKL then
		entry.IKL.Target = entry.TargetL
	end
	if entry.Owner == player then
		local view = template:Clone()
		view.Name = "ViewModel"
		prepare(view, true)
		if entry.Id ~= "Nozzle" then
			applySkin(view, template, entry.Owner:GetAttribute(SkinsConfig.Attributes.Container))
		end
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
		TwoHands = false,
		HandFrameR = CFrame.identity,
		HandFrameL = CFrame.identity,
		TargetR = nil,
		TargetL = nil,
		IKR = nil,
		IKL = nil,
		IKHandR = nil,
		IKHandL = nil,
		Poles = {},
		IKOnR = false,
		IKOnL = false,
		ShoulderR = nil,
		ShoulderL = nil,
		ReachR = 0,
		ReachL = 0,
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
	-- G49: kap görünümü değişince renkler yerinde güncellenir (model yeniden kurulmaz)
	table.insert(entry.Conns, owner:GetAttributeChangedSignal(SkinsConfig.Attributes.Container):Connect(function()
		local id = entry.Id
		local tpl = if id and id ~= "Nozzle" then assets:FindFirstChild(id) else nil
		local skinId = owner:GetAttribute(SkinsConfig.Attributes.Container)
		applySkin(entry.World, tpl, skinId)
		applySkin(entry.View, tpl, skinId)
	end))
	table.insert(entry.Conns, owner:GetAttributeChangedSignal("HoseOn"):Connect(function()
		-- G44: kap <-> nozul (pop efekti yok)
		rebuild(entry)
		entry.LastWater = entry.Water
		entry.PourActive = false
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

-- ===================== G36: karakter kollarında IKControl =====================

local function destroyIK(entry: Entry)
	if entry.IKR then
		entry.IKR:Destroy()
	end
	if entry.IKL then
		entry.IKL:Destroy()
	end
	for _, a in entry.Poles do
		a:Destroy()
	end
	table.clear(entry.Poles)
	entry.IKR, entry.IKL = nil, nil
	entry.IKHandR, entry.IKHandL = nil, nil
	entry.IKOnR, entry.IKOnL = false, false
end

-- Kolun omuz konumu (kök uzayında) ve omuzdan tutma noktasına toplam boyu. Avatardan avatara değişir.
local function measureArm(character: Model, root: BasePart, side: string): (Vector3?, number)
	local upper = character:FindFirstChild(side .. "UpperArm")
	local lower = character:FindFirstChild(side .. "LowerArm")
	local hand = character:FindFirstChild(side .. "Hand")
	if not (upper and lower and hand) then
		return nil, 0
	end
	local sh = upper:FindFirstChild(side .. "ShoulderRigAttachment")
	local eu = upper:FindFirstChild(side .. "ElbowRigAttachment")
	local el = lower:FindFirstChild(side .. "ElbowRigAttachment")
	local wl = lower:FindFirstChild(side .. "WristRigAttachment")
	local wh = hand:FindFirstChild(side .. "WristRigAttachment")
	local gr = hand:FindFirstChild(side .. "GripAttachment")
	if not (sh and eu and el and wl and wh and gr) then
		return nil, 0
	end
	local function pos(a: Instance): Vector3
		return (a :: Attachment).Position
	end
	local reach = (pos(eu) - pos(sh)).Magnitude + (pos(wl) - pos(el)).Magnitude + (pos(gr) - pos(wh)).Magnitude
	return root.CFrame:PointToObjectSpace((sh :: Attachment).WorldPosition), reach
end

local function newArmIK(entry: Entry, humanoid: Humanoid, character: Model, side: string, target: Attachment?): (IKControl?, BasePart?)
	local upper = character:FindFirstChild(side .. "UpperArm")
	local hand = character:FindFirstChild(side .. "Hand")
	local root = entry.Root
	if not (upper and upper:IsA("BasePart") and hand and hand:IsA("BasePart") and root) then
		return nil, nil -- R6 ya da eksik kol: IK yok
	end
	local grip = hand:FindFirstChild(side .. "GripAttachment")
	local pole = Instance.new("Attachment")
	pole.Name = "G36Pole" .. side
	local p = ARMS.Pole * (root.Size.Y / 2)
	pole.Position = if side == "Right" then p else Vector3.new(-p.X, p.Y, p.Z)
	pole.Parent = root
	table.insert(entry.Poles, pole)
	local ik = Instance.new("IKControl")
	ik.Name = "G36Arm" .. side
	ik.Type = Enum.IKControlType.Position
	ik.ChainRoot = upper
	ik.EndEffector = if grip and grip:IsA("Attachment") then grip else hand
	ik.Target = target
	ik.Pole = pole
	ik.SmoothTime = ARMS.IKSmooth
	ik.Enabled = false
	ik.Parent = humanoid
	return ik, hand
end

-- Karakter değişince ya da avatar parçaları yenilenince (ApplyDescription) IK yeniden kurulur.
local function ensureIK(entry: Entry, character: Model): boolean
	local ikR, handR = entry.IKR, entry.IKHandR
	if ikR and ikR.Parent ~= nil and handR and handR.Parent == character then
		return true
	end
	destroyIK(entry)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or not humanoid:FindFirstChildOfClass("Animator") then
		return false
	end
	entry.IKR, entry.IKHandR = newArmIK(entry, humanoid, character, "Right", entry.TargetR)
	entry.IKL, entry.IKHandL = newArmIK(entry, humanoid, character, "Left", entry.TargetL)
	local root = entry.Root
	if root then
		entry.ShoulderR, entry.ReachR = measureArm(character, root, "Right")
		entry.ShoulderL, entry.ReachL = measureArm(character, root, "Left")
	end
	return entry.IKR ~= nil
end

local function setIK(entry: Entry, onR: boolean, onL: boolean)
	if entry.IKOnR ~= onR then
		entry.IKOnR = onR
		if entry.IKR then
			entry.IKR.Enabled = onR
		end
	end
	if entry.IKOnL ~= onL then
		entry.IKOnL = onL
		if entry.IKL then
			entry.IKL.Enabled = onL
		end
	end
end

local function removeOwner(owner: Instance)
	local entry = entries[owner]
	if not entry then
		return
	end
	for _, c in entry.Conns do
		c:Disconnect()
	end
	destroyIK(entry)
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

-- G36: kabın Grip'inin dünyadaki yeri. Kap köke göre durur (konum karakter boyuyla ölçeklenir), kollar IK ile ona uzanır.
-- (Eski hali el parçasına bağlıydı; el IK ile kaba gittiği için döngü olmasın diye kök kullanılır.)
local function anchorCFrame(entry: Entry, world: CFrame): CFrame?
	local root = entry.Root
	if not root then
		return nil
	end
	local s = root.Size.Y / 2
	local pos = world.Position * s
	-- Kol bu kadar uzanamıyorsa kap omza doğru çekilir (kısa kollu ya da iri avatarlarda el kaptan kopmasın)
	local pull = Vector3.zero
	local function fit(shoulder: Vector3?, reach: number, frame: CFrame)
		if shoulder and reach > 0 then
			local d = pos + world.Rotation * frame.Position - shoulder
			local over = d.Magnitude - reach * ARMS.ReachFit
			if over > 0 and over > pull.Magnitude then
				pull = d.Unit * over
			end
		end
	end
	fit(entry.ShoulderR, entry.ReachR, entry.HandFrameR)
	if entry.TwoHands then
		fit(entry.ShoulderL, entry.ReachL, entry.HandFrameL)
	end
	return root.CFrame * CFrame.new(pos - pull) * world.Rotation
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

-- ===================== G36: birinci şahıs kolları (ViewArms) =====================
-- Kameraya bağlı, Humanoid'li ayrı bir model: avatarın kol parçalarının kopyası + Shirt + BodyColors (giysi Humanoid'li
-- modelde parçalara giydirilir). Kol boyu ARMS.View.Length'e, kalınlığı avatarın ARMS.View.Thickness katına ölçeklenir
-- (kol parçalarının uzun ekseni yerel Y; el eşit ölçeklenir). Kol uzun ama ince kalır, omuz ekranın dışında durur. Omuz kameraya göre sabittir (ekranın altında),
-- el kabın tutma çerçevesine oturur, dirsek iki kemikli analitik IK ile bulunur. Parçalar Anchored, kap ile aynı
-- BulkMoveTo'da taşınır. Gizlemek için LocalTransparencyModifier kullanılır (model kamerada kalır, giysi yeniden
-- giydirilmez).

type ArmExtra = { Part: BasePart, Attach: BasePart, Rel: CFrame }
type ArmSide = {
	Upper: BasePart,
	Lower: BasePart,
	Hand: BasePart,
	Shoulder: Vector3, -- üst kol uzayında omuz eklemi
	ElbowL: Vector3, -- alt kol uzayında dirsek
	WristH: Vector3, -- el uzayında bilek
	UInv: CFrame, -- üst kolun yerel eksen tabanının tersi
	LInv: CFrame,
	GripInv: CFrame, -- el uzayındaki tutma çerçevesinin tersi
	A: number, -- üst kol boyu (omuz-dirsek)
	B: number, -- alt kol boyu (dirsek-bilek)
	Extras: { ArmExtra },
	Parts: { BasePart },
	Hidden: boolean,
}

local AV = ARMS.View
local FRONT = Vector3.new(0, 0, -1)
local ARM_APPEARANCE = { Accessory = true, Shirt = true, BodyColors = true, MeshPart = true, Part = true }

local viewArms: { Model: Model, R: ArmSide?, L: ArmSide? }? = nil
local armsChar: Model? = nil -- kol modelinin kurulduğu karakter (kurulamasa da)
local armsDirtyAt = 0 -- > 0: bu zamandan sonra kol modeli yeniden kurulur
local armsConns: { RBXScriptConnection } = {}
local armsWanted = false

-- y ekseni ve r referansından (y'ye dik izdüşümü Z olur) dönüş tabanı.
local function basis(y: Vector3, r: Vector3): CFrame
	local z = r - y * r:Dot(y)
	if z.Magnitude < 1e-4 then
		z = (if math.abs(y.X) < 0.9 then Vector3.xAxis else Vector3.zAxis):Cross(y)
	end
	z = z.Unit
	return CFrame.fromMatrix(Vector3.zero, y:Cross(z), y, z)
end

local function setSideHidden(side: ArmSide?, hidden: boolean)
	if side and side.Hidden ~= hidden then
		side.Hidden = hidden
		local m = if hidden then 1 else 0
		for _, p in side.Parts do
			p.LocalTransparencyModifier = m
		end
	end
end

local function hideViewArms()
	if viewArms then
		setSideHidden(viewArms.R, true)
		setSideHidden(viewArms.L, true)
	end
end

local function attPos(part: Instance, name: string): Vector3?
	local a = part:FindFirstChild(name)
	return if a and a:IsA("Attachment") then a.Position else nil
end

-- Görsel kopya: fizik ve eklemler atılır, boyut k (eksen başına) ile ölçeklenir.
local function cloneVisual(src: BasePart, k: Vector3, parent: Instance): BasePart
	local p = src:Clone()
	for _, d in p:GetChildren() do
		if d:IsA("DataModelMesh") then
			local mesh: any = d
			mesh.Scale *= k
		elseif not (d:IsA("SurfaceAppearance") or d:IsA("Decal")) then
			d:Destroy()
		end
	end
	p.Size = src.Size * k
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Massless = true
	p.LocalTransparencyModifier = 1
	p.Parent = parent
	return p
end

local function armLengths(character: Model, side: string): number?
	local upper = character:FindFirstChild(side .. "UpperArm")
	local lower = character:FindFirstChild(side .. "LowerArm")
	if not upper or not lower then
		return nil
	end
	local sh = attPos(upper, side .. "ShoulderRigAttachment")
	local eu = attPos(upper, side .. "ElbowRigAttachment")
	local el = attPos(lower, side .. "ElbowRigAttachment")
	local wl = attPos(lower, side .. "WristRigAttachment")
	if not (sh and eu and el and wl) then
		return nil
	end
	return (eu - sh).Magnitude + (wl - el).Magnitude
end

local function buildSide(character: Model, model: Model, side: string, kLen: number, kThick: number): ArmSide?
	local upper = character:FindFirstChild(side .. "UpperArm")
	local lower = character:FindFirstChild(side .. "LowerArm")
	local hand = character:FindFirstChild(side .. "Hand")
	if not (upper and upper:IsA("BasePart") and lower and lower:IsA("BasePart") and hand and hand:IsA("BasePart")) then
		return nil
	end
	local sh = attPos(upper, side .. "ShoulderRigAttachment")
	local eu = attPos(upper, side .. "ElbowRigAttachment")
	local el = attPos(lower, side .. "ElbowRigAttachment")
	local wl = attPos(lower, side .. "WristRigAttachment")
	local wh = attPos(hand, side .. "WristRigAttachment")
	if not (sh and eu and el and wl and wh) then
		return nil
	end
	local gripA = hand:FindFirstChild(side .. "GripAttachment")
	local grip = if gripA and gripA:IsA("Attachment")
		then gripA.CFrame
		else CFrame.new(0, -hand.Size.Y / 2, 0) * CFrame.Angles(-math.pi / 2, 0, 0)
	local kArm = Vector3.new(kThick, kLen, kThick) -- kol parçaları: boy Y'de
	local kHand = Vector3.one * kThick
	sh, eu, el, wl, wh = sh * kArm, eu * kArm, el * kArm, wl * kArm, wh * kHand
	local cu = cloneVisual(upper, kArm, model)
	local cl = cloneVisual(lower, kArm, model)
	local ch = cloneVisual(hand, kHand, model)
	local result: ArmSide = {
		Upper = cu,
		Lower = cl,
		Hand = ch,
		Shoulder = sh,
		ElbowL = el,
		WristH = wh,
		UInv = basis((eu - sh).Unit, FRONT):Inverse(),
		LInv = basis((wl - el).Unit, FRONT):Inverse(),
		GripInv = (CFrame.new(grip.Position * kThick) * grip.Rotation):Inverse(),
		A = (eu - sh).Magnitude,
		B = (wl - el).Magnitude,
		Extras = {},
		Parts = { cu, cl, ch },
		Hidden = true,
	}
	-- Kola bağlı katmansız aksesuarlar (saat, kolluk...). Katmanlı giysi (WrapLayer) kopyalanmaz.
	local map = { [upper] = cu, [lower] = cl, [hand] = ch }
	local kOf = { [upper] = kArm, [lower] = kArm, [hand] = kHand }
	for _, acc in character:GetChildren() do
		if not acc:IsA("Accessory") then
			continue
		end
		local handle = acc:FindFirstChild("Handle")
		if not handle or not handle:IsA("BasePart") or handle:FindFirstChildOfClass("WrapLayer") then
			continue
		end
		local weld = handle:FindFirstChildWhichIsA("JointInstance")
		local body = weld and ((weld :: any).Part1 or (weld :: any).Part0)
		if body == handle then
			body = (weld :: any).Part0
		end
		local attach = body and map[body]
		if attach then
			local rel = body.CFrame:ToObjectSpace(handle.CFrame)
			local copy = cloneVisual(handle, kHand, model)
			table.insert(result.Extras, { Part = copy, Attach = attach, Rel = CFrame.new(rel.Position * kOf[body]) * rel.Rotation })
			table.insert(result.Parts, copy)
		end
	end
	return result
end

local function buildViewArms(character: Model)
	if viewArms then
		viewArms.Model:Destroy()
		viewArms = nil
	end
	local len = armLengths(character, "Right") or armLengths(character, "Left")
	if not len or len < 1e-3 then
		return
	end
	local kLen = math.clamp(AV.Length / len, 0.3, 4)
	local model = Instance.new("Model")
	model.Name = "ViewArms"
	local hum = Instance.new("Humanoid")
	hum.RigType = Enum.HumanoidRigType.R15 -- R6 (varsayılan) olunca Shirt R15 kol parçalarına giydirilmez
	hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	hum.RequiresNeck = false
	hum.BreakJointsOnDeath = false
	hum.EvaluateStateMachine = false
	hum.Parent = model
	local r = buildSide(character, model, "Right", kLen, AV.Thickness)
	local l = buildSide(character, model, "Left", kLen, AV.Thickness)
	-- Giysi parçalardan sonra eklenir (önce eklenince kola giydirilmiyor)
	for _, d in character:GetChildren() do
		if d:IsA("Shirt") or d:IsA("BodyColors") then
			d:Clone().Parent = model
		end
	end
	model.Parent = workspace.CurrentCamera
	viewArms = { Model = model, R = r, L = l }
end

local function markArmsDirty()
	armsDirtyAt = os.clock() + AV.AppearanceDelay
end

-- Avatar görünüşü değişince (yükleme, ApplyDescription, kıyafet) kol modeli yeniden kurulur.
local function watchArmsCharacter(character: Model)
	for _, c in armsConns do
		c:Disconnect()
	end
	table.clear(armsConns)
	local function onChild(child: Instance)
		if ARM_APPEARANCE[child.ClassName] then
			markArmsDirty()
		end
	end
	table.insert(armsConns, character.ChildAdded:Connect(onChild))
	table.insert(armsConns, character.ChildRemoved:Connect(onChild))
	local colors = character:FindFirstChildOfClass("BodyColors")
	if colors then
		table.insert(armsConns, colors.Changed:Connect(markArmsDirty))
	end
end

-- Bir kolu yerleştirir: el tutma çerçevesine (target), dirsek kutup (pole) yönüne. Omuz gerekirse hedefe doğru kayar.
local function poseSide(side: ArmSide, shoulderW: Vector3, target: CFrame, poleW: Vector3)
	local handCF = target * side.GripInv
	local wrist = handCF * side.WristH
	local a, b = side.A, side.B
	local s = shoulderW
	local d = wrist - s
	local dist = d.Magnitude
	local maxR = (a + b) * AV.Reach
	local minR = math.abs(a - b) + 0.1 * (a + b)
	if dist > maxR then
		s = wrist - d.Unit * maxR
		dist = maxR
	elseif dist < minR then
		local dirBack = if dist > 1e-4 then d.Unit else handCF.UpVector
		s = wrist - dirBack * minR
		dist = minR
	end
	local dir = (wrist - s) / dist
	local cosA = math.clamp((a * a + dist * dist - b * b) / (2 * a * dist), -1, 1)
	local sinA = math.sqrt(1 - cosA * cosA)
	local perp = poleW - dir * poleW:Dot(dir)
	if perp.Magnitude < 1e-4 then
		perp = handCF.RightVector
	end
	perp = perp.Unit
	local elbow = s + dir * (a * cosA) + perp * (a * sinA)
	local upAxis = (elbow - s).Unit
	local fore = wrist - elbow
	-- üst kolun önü (-Z) ön kola bakar (dirsek öne kırılır); düz kolda kutbun tersi
	local upRot = basis(upAxis, fore - perp * 1e-3) * side.UInv
	local upperCF = CFrame.new(s - upRot:VectorToWorldSpace(side.Shoulder)) * upRot
	-- alt kolun önü elin önüyle aynı yöne (bilek bükülmesi az olsun)
	local loRot = basis(fore.Unit, handCF.LookVector) * side.LInv
	local lowerCF = CFrame.new(elbow - loRot:VectorToWorldSpace(side.ElbowL)) * loRot
	local n = moveCount
	n += 1
	movePartsList[n], moveCFrames[n] = side.Upper, upperCF
	n += 1
	movePartsList[n], moveCFrames[n] = side.Lower, lowerCF
	n += 1
	movePartsList[n], moveCFrames[n] = side.Hand, handCF
	for _, e in side.Extras do
		local base = if e.Attach == side.Upper then upperCF elseif e.Attach == side.Lower then lowerCF else handCF
		n += 1
		movePartsList[n], moveCFrames[n] = e.Part, base * e.Rel
	end
	moveCount = n
end

local function poseViewArms(camCF: CFrame, pivot: CFrame, entry: Entry, character: Model, now: number)
	if armsChar ~= character or (armsDirtyAt > 0 and now >= armsDirtyAt) then
		if armsChar ~= character then
			watchArmsCharacter(character)
		end
		armsChar = character
		armsDirtyAt = 0
		buildViewArms(character)
	end
	local arms = viewArms
	if not arms then
		return
	end
	local scale = entry.Scale
	local fr, fl = entry.HandFrameR, entry.HandFrameL
	local r, l = arms.R, arms.L
	if r then
		poseSide(r, camCF * AV.ShoulderR, pivot * CFrame.new(fr.Position * scale) * fr.Rotation, camCF:VectorToWorldSpace(AV.PoleR))
		setSideHidden(r, false)
	end
	if l and entry.TwoHands then
		poseSide(l, camCF * AV.ShoulderL, pivot * CFrame.new(fl.Position * scale) * fl.Rotation, camCF:VectorToWorldSpace(AV.PoleL))
		setSideHidden(l, false)
	else
		setSideHidden(l, true)
	end
end

local profileTotal, profileFrames, profileSince = 0, 0, 0
local profiling = false
local pSim, pMove, pFx, pArm = 0, 0, 0, 0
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
		worldFolder:SetAttribute("Prof_Arm", pArm / profileFrames * 1000)
		profileTotal, profileFrames, profileSince = 0, 0, 0
		pSim, pMove, pFx, pArm = 0, 0, 0, 0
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
	armsWanted = false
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
			setIK(entry, false, false)
			continue
		end
		local isLocal = owner == player
		refreshChar(entry, character, isLocal)
		local anchor = anchorCFrame(entry, cfg.World)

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
		-- G36: gerçek kollar sadece dünya kopyası görünürken kaba uzanır (birinci şahısta kendi gövden gizli)
		local ikOn = showWorld and ARMS.Enabled and ensureIK(entry, character)
		setIK(entry, ikOn, ikOn and entry.TwoHands)
		if isLocal then
			armsWanted = firstPerson and entry.View ~= nil and ARMS.Enabled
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
			if armsWanted then
				local tArm = if profiling then os.clock() else 0
				poseViewArms(camCF, pivot, entry, character, now)
				if profiling then
					pArm += os.clock() - tArm
				end
			end
		elseif showWorld then
			local world = entry.World :: Model
			if entry.WorldScale ~= scale then
				entry.WorldScale = scale
				world:ScaleTo(scale)
			end
			local pivot = (anchor :: CFrame) * motion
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
	if not armsWanted then
		hideViewArms()
	end
	local tF = if profiling then os.clock() else 0
	flushMoves(previousMoves)
	if profiling then
		pMove += os.clock() - tF
	end
end

function HeldItemController:Init()
	assets = ReplicatedStorage:WaitForChild("Assets"):WaitForChild("Containers") :: Folder
	nozzleTemplate = HoseModels.BuildNozzle() -- G44: DataModel dışında şablon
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
	player.CharacterAppearanceLoaded:Connect(markArmsDirty)
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 2, step)
end

return HeldItemController
