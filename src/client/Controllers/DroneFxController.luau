-- DroneFxController (G47): tüm oyuncuların drone'larının istemci görünümü ve su parçacıkları.
-- Sunucu workspace[DroneConfig.FolderName] altında her drone için "<OwnerUserId>_<Index>" klasörü tutar ve
-- konum/durum attribute'larını yazar; bu denetleyici yalnızca çizer, hiçbir oyun mantığı yürütmez.
-- Görünüm: low-poly gövde, şerit/yaprak işareti, 4 kol, 4 dönen pervane, alt fıskiye ve püskürtme parçacığı.
-- Performans: tek RenderStepped (G47DroneFx), uzak mesafede seyrek güncelleme, ShowDistance ötesi gizleme,
-- tüm görünür parçalar için yeniden kullanılan dizilerle tek BulkMoveTo.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DroneConfig = require(Shared:WaitForChild("Config"):WaitForChild("DroneConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))

local V = DroneConfig.Visual
local S = V.Scale or 1
local BCFG = V.Beacon
local COLORS = V.Colors
local localPlayer = Players.LocalPlayer

-- Teknik sabitler (denge sayısı değildir)
local BIND_NAME = "G47DroneFx"
local FX_FOLDER_NAME = "DroneFx"
local DROP_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"
local TWO_PI = math.pi * 2
local UPRIGHT = CFrame.Angles(0, 0, math.rad(90)) -- silindir eksenini (X) dikey (Y) yapar
local YAW_SMOOTH = 8 -- rad/sn hız sabiti; dönüş yumuşatma
local TILT_SMOOTH = 8 -- öne yatma yumuşatma
local BOB_SMOOTH = 6 -- süzülme geçiş yumuşatma
local TILT_REF_SPEED = 14 -- stud/sn; bu yatay hızda tam TiltMax açısına ulaşılır
local IDLE_ROTOR_SCALE = 0.6 -- Idle/Shelter durumunda pervane hız çarpanı
local ROTOR_DISC_TRANSPARENCY = 0.55
local SPRAY_RATE = 36
local SPRAY_OFFSET = CFrame.new(0, -0.62 * S, 0)
local BLADE_Y_OFFSET = CFrame.new(0, 0.02 * S, 0)
local MAX_DT = 0.1
local MAX_EFF_DT = 0.25
local EPS = 1e-3

-- Sabit model yerleşimi (drone yerel uzayı, ön yüz -Z; DroneConfig.Visual.Scale ile ölçekli)
local ARM_IN = 0.45 * S
local ARM_OUT = 1.15 * S
local ARM_Y = 0.08 * S
local ROTOR_Y = 0.20 * S

type ArmSpec = { X: number, Z: number, Dir: number }
local ARM_SPECS: { ArmSpec } = {
	{ X = -1, Z = -1, Dir = 1 },
	{ X = 1, Z = -1, Dir = -1 },
	{ X = -1, Z = 1, Dir = -1 },
	{ X = 1, Z = 1, Dir = 1 },
}

local STATIC_REL: { CFrame } = {
	UPRIGHT, -- 1: gövde (silindir)
	CFrame.new(0, 0.04 * S, 0) * UPRIGHT, -- 2: vurgu şeridi
	CFrame.new(0, 0.31 * S, -0.22 * S), -- 3: üst yaprak / ön işaret
	CFrame.new(0, -0.40 * S, 0) * UPRIGHT, -- 4: alt fıskiye başlığı
	CFrame.new(0, -0.14 * S, 0) * UPRIGHT, -- 5: parlayan durum ışık halkası
}

local ARM_LENGTH = 0
local ROTOR_OFFSETS: { CFrame } = {}
local ROTOR_DIRS: { number } = {}
for i, spec in ARM_SPECS do
	local inner = Vector3.new(spec.X * ARM_IN, ARM_Y, spec.Z * ARM_IN)
	local outer = Vector3.new(spec.X * ARM_OUT, ARM_Y, spec.Z * ARM_OUT)
	local mid = (inner + outer) * 0.5
	ARM_LENGTH = (outer - inner).Magnitude
	table.insert(STATIC_REL, CFrame.lookAt(mid, outer)) -- 5..8: 4 kol
	ROTOR_OFFSETS[i] = CFrame.new(spec.X * ARM_OUT, ROTOR_Y, spec.Z * ARM_OUT)
	ROTOR_DIRS[i] = spec.Dir
end

type Visual = {
	Folder: Folder,
	Model: Model,
	StaticParts: { Part },
	RotorDiscs: { Part },
	RotorBlades: { Part },
	SprayPart: Part,
	Emitter: ParticleEmitter,
	VisibleParts: { Part },
	BaseTransparencies: { number },
	AttrConn: RBXScriptConnection,
	-- Sunucu attribute önbelleği (kare başına GetAttribute yok)
	OwnerUserId: number,
	Index: number,
	State: string,
	ZoneId: number,
	From: Vector3,
	To: Vector3,
	HasFrom: boolean,
	HasTo: boolean,
	T0: number,
	Dur: number,
	Spray: boolean,
	-- Görsel durum
	Phase: number,
	Yaw: number,
	Tilt: number,
	BobWeight: number,
	RotorAngle: number,
	Initialized: boolean,
	Shown: boolean,
	EmitterOn: boolean,
	LastFrame: number,
	AccumDt: number,
}

local DroneFxController = {}

local dronesFolder: Folder
local fxFolder: Folder
local visuals: { [Folder]: Visual } = {}
type BeaconEntry = {
	Model: Model,
	Beam: Part,
	CoreBeam: Part,
	RingA: Part,
	RingB: Part,
	Light: PointLight,
	Emitter: ParticleEmitter,
	Center: Vector3,
	StartTime: number,
}
local beacons: { BeaconEntry } = {}
local bulkParts: { BasePart } = {}
local bulkCFs: { CFrame } = {}
local frame = 0

-- ===================== Yardımcılar =====================

local function isFiniteNumber(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isValidVec3(v: any): boolean
	return typeof(v) == "Vector3" and v.X == v.X and v.Y == v.Y and v.Z == v.Z
end

local function computePhase(ownerUserId: number, index: number): number
	return (ownerUserId * 1.6180339 + index * 2.3999632) % TWO_PI
end

local function shortestAngle(fromAngle: number, toAngle: number): number
	return (toAngle - fromAngle + math.pi) % TWO_PI - math.pi
end

local function evalBase(v: Visual, now: number): Vector3
	local dur = math.max(v.Dur, EPS)
	local t = math.clamp((now - v.T0) / dur, 0, 1)
	return v.From:Lerp(v.To, t)
end

local function spawnZoneBeacon(zoneId: number)
	if not fxFolder or not BCFG then
		return
	end
	local def = ZonesConfig.ById[zoneId]
	if not def then
		return
	end
	local center = ZonesConfig.GetCenter(def)
	local groundY = GameConfig.ZoneGround.BaseHeight + GameConfig.ZoneGround.HeightJitter + 0.12
	local basePos = Vector3.new(center.X, groundY, center.Z)

	local m = Instance.new("Model")
	m.Name = "DroneBeacon_" .. tostring(zoneId)

	local function makeBeaconPart(name: string, size: Vector3, color: Color3, trans: number): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Shape = Enum.PartType.Cylinder
		p.Size = size
		p.Color = color
		p.Material = Enum.Material.Neon
		p.Transparency = trans
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Parent = m
		return p
	end

	-- Göğe yükselen ışıklı uyarı sütunu + sıcak altın iç çekirdek + iki genişleyen zemin halkası
	local beam = makeBeaconPart("Beam", Vector3.new(BCFG.BeamHeight, BCFG.BeamRadius * 2, BCFG.BeamRadius * 2), BCFG.Color, 0.45)
	beam.CFrame = CFrame.new(basePos + Vector3.new(0, BCFG.BeamHeight * 0.5, 0)) * UPRIGHT

	local core = makeBeaconPart("CoreBeam", Vector3.new(BCFG.BeamHeight * 0.92, BCFG.BeamRadius * 0.72, BCFG.BeamRadius * 0.72), BCFG.AccentColor, 0.25)
	core.CFrame = CFrame.new(basePos + Vector3.new(0, BCFG.BeamHeight * 0.46, 0)) * UPRIGHT

	local d0 = BCFG.RingStartRadius * 2
	local ringA = makeBeaconPart("RingA", Vector3.new(0.28, d0, d0), BCFG.Color, 0.2)
	ringA.CFrame = CFrame.new(basePos + Vector3.new(0, 0.18, 0)) * UPRIGHT

	local ringB = makeBeaconPart("RingB", Vector3.new(0.22, d0, d0), BCFG.AccentColor, 0.35)
	ringB.CFrame = CFrame.new(basePos + Vector3.new(0, 0.24, 0)) * UPRIGHT

	local light = Instance.new("PointLight")
	light.Color = BCFG.Color
	light.Range = BCFG.LightRange
	light.Brightness = BCFG.LightBrightness
	light.Shadows = false
	light.Parent = ringA

	local em = Instance.new("ParticleEmitter")
	em.Color = ColorSequence.new(BCFG.AccentColor, BCFG.Color)
	em.LightEmission = 1
	em.LightInfluence = 0
	em.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.75), NumberSequenceKeypoint.new(1, 0.1) })
	em.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	em.Lifetime = NumberRange.new(0.8, 1.4)
	em.Speed = NumberRange.new(6, 14)
	em.SpreadAngle = Vector2.new(35, 35)
	em.EmissionDirection = Enum.NormalId.Top
	em.Rate = 24
	em.Parent = ringA
	em:Emit(18)

	m.Parent = fxFolder
	table.insert(beacons, {
		Model = m,
		Beam = beam,
		CoreBeam = core,
		RingA = ringA,
		RingB = ringB,
		Light = light,
		Emitter = em,
		Center = basePos,
		StartTime = os.clock(),
	})
end

local function updateBeacons(clockNow: number)
	if #beacons == 0 then
		return
	end
	local dur = BCFG.Duration
	local r0, r1 = BCFG.RingStartRadius, BCFG.RingEndRadius
	for i = #beacons, 1, -1 do
		local b = beacons[i]
		local age = clockNow - b.StartTime
		if age >= dur or not b.Model.Parent then
			b.Emitter.Enabled = false
			b.Model:Destroy()
			table.remove(beacons, i)
			continue
		end
		local life = age / dur
		-- Başta hızlı belir, sonda yumuşak sön
		local fadeIn = math.clamp(age / 0.22, 0, 1)
		local fadeOut = math.clamp((1 - life) / 0.30, 0, 1)
		local alpha = fadeIn * fadeOut
		local shimmer = 0.88 + 0.12 * math.sin(age * 9)

		local bw = BCFG.BeamRadius * 2 * (0.85 + 0.25 * shimmer) * (0.4 + 0.6 * fadeOut)
		b.Beam.Size = Vector3.new(BCFG.BeamHeight, bw, bw)
		b.Beam.Transparency = 1 - 0.52 * alpha * shimmer
		b.CoreBeam.Size = Vector3.new(BCFG.BeamHeight * 0.92, bw * 0.36, bw * 0.36)
		b.CoreBeam.Transparency = 1 - 0.72 * alpha

		-- İki fazlı genişleyen zemin ışıklı nabız halkası
		local pA = (age * BCFG.PulseHz) % 1
		local pB = (age * BCFG.PulseHz + 0.5) % 1
		local dA = (r0 + (r1 - r0) * pA) * 2
		local dB = (r0 + (r1 - r0) * pB) * 2
		b.RingA.Size = Vector3.new(0.28, dA, dA)
		b.RingA.Transparency = 1 - (1 - pA) * 0.80 * alpha
		b.RingB.Size = Vector3.new(0.22, dB, dB)
		b.RingB.Transparency = 1 - (1 - pB) * 0.68 * alpha

		b.Light.Brightness = BCFG.LightBrightness * alpha * shimmer
		if life > 0.68 then
			b.Emitter.Enabled = false
		end
	end
end

local function applyAttribute(v: Visual, name: string, value: any, isLive: boolean?)
	if name == "OwnerUserId" then
		v.OwnerUserId = if isFiniteNumber(value) then value else 0
		v.Phase = computePhase(v.OwnerUserId, v.Index)
	elseif name == "Index" then
		v.Index = if isFiniteNumber(value) then value else 1
		v.Phase = computePhase(v.OwnerUserId, v.Index)
	elseif name == "State" then
		v.State = if type(value) == "string" then value else "Idle"
	elseif name == "ZoneId" then
		local nextZone = if isFiniteNumber(value) then math.floor(value) else 0
		local prevZone = v.ZoneId
		v.ZoneId = nextZone
		-- Yerel oyuncu drone'u yeni bir alana çağırdığında o bölgede ışıklı uyarı yak!
		if isLive and nextZone > 0 and nextZone ~= prevZone and v.OwnerUserId == localPlayer.UserId then
			spawnZoneBeacon(nextZone)
		end
	elseif name == "From" then
		if isValidVec3(value) then
			v.From = value
			v.HasFrom = true
		end
	elseif name == "To" then
		if isValidVec3(value) then
			v.To = value
			v.HasTo = true
		end
	elseif name == "T0" then
		v.T0 = if isFiniteNumber(value) then value else 0
	elseif name == "Dur" then
		v.Dur = if isFiniteNumber(value) and value >= 0 then value else 0
	elseif name == "Spray" then
		v.Spray = value == true
	end
end

local function setEmitter(v: Visual, on: boolean)
	if v.EmitterOn ~= on then
		v.EmitterOn = on
		v.Emitter.Enabled = on
	end
end

local function setVisible(v: Visual, shown: boolean)
	if v.Shown == shown then
		return
	end
	v.Shown = shown
	if shown then
		local parts, trans = v.VisibleParts, v.BaseTransparencies
		for i = 1, #parts do
			parts[i].Transparency = trans[i]
		end
	else
		for _, p in v.VisibleParts do
			p.Transparency = 1
		end
		setEmitter(v, false)
		v.AccumDt = 0
	end
end

-- ===================== Model kurulumu =====================

local function makePart(parent: Instance, name: string, shape: Enum.PartType, size: Vector3, color: Color3, material: Enum.Material, transparency: number): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = shape
	p.Size = size
	p.Color = color
	p.Material = material
	p.Transparency = transparency
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function buildVisual(folder: Folder): Visual
	local model = Instance.new("Model")
	model.Name = folder.Name

	local staticParts: { Part } = {}
	local rotorDiscs: { Part } = {}
	local rotorBlades: { Part } = {}
	local visibleParts: { Part } = {}
	local baseTrans: { number } = {}

	local function registerVisible(p: Part, transparency: number)
		table.insert(visibleParts, p)
		table.insert(baseTrans, transparency)
	end

	-- Gövde, vurgu şeridi, üst yaprak işareti, alt fıskiye ve parlayan durum halkası (Scale ile büyütülmüş)
	local body = makePart(model, "Body", Enum.PartType.Cylinder, Vector3.new(0.55 * S, 1.7 * S, 1.7 * S), COLORS.Body, Enum.Material.SmoothPlastic, 0)
	local stripe = makePart(model, "AccentStripe", Enum.PartType.Cylinder, Vector3.new(0.16 * S, 1.80 * S, 1.80 * S), COLORS.Accent, Enum.Material.SmoothPlastic, 0)
	local leaf = makePart(model, "LeafMarker", Enum.PartType.Block, Vector3.new(0.42 * S, 0.14 * S, 0.68 * S), COLORS.Accent, Enum.Material.SmoothPlastic, 0)
	local sprinkler = makePart(model, "Sprinkler", Enum.PartType.Cylinder, Vector3.new(0.34 * S, 0.48 * S, 0.48 * S), COLORS.Rotor, Enum.Material.Metal, 0)
	local glowRing = makePart(model, "StatusGlow", Enum.PartType.Cylinder, Vector3.new(0.10 * S, 1.86 * S, 1.86 * S), COLORS.StatusGlow or COLORS.Accent, Enum.Material.Neon, 0.15)
	local droneLight = Instance.new("PointLight")
	droneLight.Color = COLORS.StatusGlow or COLORS.Water
	droneLight.Range = 14
	droneLight.Brightness = 0.85
	droneLight.Shadows = false
	droneLight.Parent = glowRing

	staticParts[1] = body
	staticParts[2] = stripe
	staticParts[3] = leaf
	staticParts[4] = sprinkler
	staticParts[5] = glowRing
	registerVisible(body, 0)
	registerVisible(stripe, 0)
	registerVisible(leaf, 0)
	registerVisible(sprinkler, 0)
	registerVisible(glowRing, 0.15)

	-- 4 kısa kol ve uçlarında 4 dönen pervane (disk + kanat)
	for i = 1, 4 do
		local arm = makePart(model, "Arm" .. i, Enum.PartType.Block, Vector3.new(0.18 * S, 0.16 * S, ARM_LENGTH), COLORS.Body, Enum.Material.SmoothPlastic, 0)
		staticParts[5 + i] = arm
		registerVisible(arm, 0)

		local disc = makePart(model, "RotorDisc" .. i, Enum.PartType.Cylinder, Vector3.new(0.06 * S, 1.10 * S, 1.10 * S), COLORS.Rotor, Enum.Material.SmoothPlastic, ROTOR_DISC_TRANSPARENCY)
		rotorDiscs[i] = disc
		registerVisible(disc, ROTOR_DISC_TRANSPARENCY)

		local blade = makePart(model, "RotorBlade" .. i, Enum.PartType.Block, Vector3.new(1.06 * S, 0.05 * S, 0.15 * S), COLORS.Rotor, Enum.Material.SmoothPlastic, 0)
		rotorBlades[i] = blade
		registerVisible(blade, 0)
	end

	-- Alt su püskürtme noktası (görünmez, dikey düşen ince su damlaları)
	local sprayPart = makePart(model, "SprayPoint", Enum.PartType.Block, Vector3.new(0.2, 0.2, 0.2), COLORS.Water, Enum.Material.SmoothPlastic, 1)
	local att = Instance.new("Attachment")
	att.Name = "SprayAttachment"
	att.Parent = sprayPart

	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "Spray"
	emitter.Texture = DROP_TEXTURE
	emitter.Color = ColorSequence.new(COLORS.Water)
	emitter.LightEmission = 0.2
	emitter.Orientation = Enum.ParticleOrientation.FacingCamera
	emitter.Rate = SPRAY_RATE
	emitter.Lifetime = NumberRange.new(0.4, 0.55)
	emitter.Speed = NumberRange.new(4, 7)
	emitter.EmissionDirection = Enum.NormalId.Bottom
	emitter.SpreadAngle = Vector2.new(12, 12)
	emitter.Acceleration = Vector3.new(0, -38, 0)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.22),
		NumberSequenceKeypoint.new(1, 0.1),
	})
	emitter.Squash = NumberSequence.new(0.35)
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(0.8, 0.3),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Enabled = false
	emitter.Parent = att

	local v: Visual = {
		Folder = folder,
		Model = model,
		StaticParts = staticParts,
		RotorDiscs = rotorDiscs,
		RotorBlades = rotorBlades,
		SprayPart = sprayPart,
		Emitter = emitter,
		VisibleParts = visibleParts,
		BaseTransparencies = baseTrans,
		AttrConn = nil :: any,
		OwnerUserId = 0,
		Index = 1,
		State = "Idle",
		ZoneId = 0,
		From = Vector3.zero,
		To = Vector3.zero,
		HasFrom = false,
		HasTo = false,
		T0 = 0,
		Dur = 0,
		Spray = false,
		Phase = 0,
		Yaw = 0,
		Tilt = 0,
		BobWeight = 1,
		RotorAngle = 0,
		Initialized = false,
		Shown = true,
		EmitterOn = false,
		LastFrame = 0,
		AccumDt = 0,
	}

	-- Mevcut attribute'ları oku (girişte eski ZoneId için uyarı yakma)
	for name, value in folder:GetAttributes() do
		applyAttribute(v, name, value, false)
	end
	v.AttrConn = folder.AttributeChanged:Connect(function(name: string)
		applyAttribute(v, name, folder:GetAttribute(name), true)
	end)

	return v
end

-- Drone'un duruşunu hesaplar; bulk listeleri verilmişse BulkMoveTo'ya ekler, yoksa doğrudan CFrame yazar.
local function placeDrone(v: Visual, droneCF: CFrame, n: number?): number
	local spinCW = CFrame.Angles(0, v.RotorAngle, 0)
	local spinCCW = CFrame.Angles(0, -v.RotorAngle, 0)
	local spinDiscCW = spinCW * UPRIGHT
	local spinDiscCCW = spinCCW * UPRIGHT
	local sprayPos = (droneCF * SPRAY_OFFSET).Position
	local sprayCF = CFrame.new(sprayPos) -- her zaman dikey (dünya -Y) püskürtsün

	local staticParts = v.StaticParts
	local discs = v.RotorDiscs
	local blades = v.RotorBlades

	if n ~= nil then
		local idx = n
		for i = 1, #staticParts do
			idx += 1
			bulkParts[idx] = staticParts[i]
			bulkCFs[idx] = droneCF * STATIC_REL[i]
		end
		for i = 1, 4 do
			local hubCF = droneCF * ROTOR_OFFSETS[i]
			local cw = ROTOR_DIRS[i] > 0
			idx += 1
			bulkParts[idx] = discs[i]
			bulkCFs[idx] = hubCF * (if cw then spinDiscCW else spinDiscCCW)
			idx += 1
			bulkParts[idx] = blades[i]
			bulkCFs[idx] = hubCF * (if cw then spinCW else spinCCW) * BLADE_Y_OFFSET
		end
		idx += 1
		bulkParts[idx] = v.SprayPart
		bulkCFs[idx] = sprayCF
		return idx
	else
		for i = 1, #staticParts do
			staticParts[i].CFrame = droneCF * STATIC_REL[i]
		end
		for i = 1, 4 do
			local hubCF = droneCF * ROTOR_OFFSETS[i]
			local cw = ROTOR_DIRS[i] > 0
			discs[i].CFrame = hubCF * (if cw then spinDiscCW else spinDiscCCW)
			blades[i].CFrame = hubCF * (if cw then spinCW else spinCCW) * BLADE_Y_OFFSET
		end
		v.SprayPart.CFrame = sprayCF
		return 0
	end
end

-- İlk yerleşimde yön, eğim ve süzülme ağırlığını anında oturtur (orijinden uçuş görünmesin).
local function snapPose(v: Visual, now: number): CFrame
	local dur = math.max(v.Dur, EPS)
	local t = math.clamp((now - v.T0) / dur, 0, 1)
	local base = v.From:Lerp(v.To, t)
	local delta = v.To - v.From
	local horizSq = delta.X * delta.X + delta.Z * delta.Z
	if horizSq > 1e-4 then
		v.Yaw = math.atan2(-delta.X, -delta.Z)
	end
	local flying = v.State == "Flying"
	if flying and t < 1 and horizSq > 1e-4 then
		local horizSpeed = math.sqrt(horizSq) / dur
		v.Tilt = math.clamp(horizSpeed / TILT_REF_SPEED, 0, 1) * V.TiltMax
	else
		v.Tilt = 0
	end
	v.BobWeight = if flying then 0 else 1
	v.RotorAngle = v.Phase
	v.Initialized = true
	local bobY = math.sin(now * V.BobSpeed + v.Phase) * V.BobAmplitude * v.BobWeight
	return CFrame.new(base.X, base.Y + bobY, base.Z) * CFrame.Angles(0, v.Yaw, 0) * CFrame.Angles(-v.Tilt, 0, 0)
end

local function addDrone(child: Instance)
	if not child:IsA("Folder") or visuals[child] then
		return
	end
	local v = buildVisual(child)
	visuals[child] = v

	if v.HasFrom and v.HasTo then
		local now = workspace:GetServerTimeNow()
		local droneCF = snapPose(v, now)
		placeDrone(v, droneCF, nil)
		local camera = workspace.CurrentCamera
		if camera then
			local camDist = (droneCF.Position - camera.CFrame.Position).Magnitude
			if camDist > V.ShowDistance then
				setVisible(v, false)
			else
				setEmitter(v, v.Spray and camDist <= V.SprayDistance)
			end
		end
	else
		-- Konum attribute'ları henüz gelmediyse görünmez başlat
		setVisible(v, false)
	end

	v.Model.Parent = fxFolder
end

local function removeDrone(child: Instance)
	local v = visuals[child :: Folder]
	if not v then
		return
	end
	visuals[child :: Folder] = nil
	v.AttrConn:Disconnect()
	v.Emitter.Enabled = false
	v.Model:Destroy()
end

-- ===================== Kare güncellemesi =====================

local function step(dt: number)
	frame += 1
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local stepDt = math.min(dt, MAX_DT)
	local camPos = camera.CFrame.Position
	local now = workspace:GetServerTimeNow()

	table.clear(bulkParts)
	table.clear(bulkCFs)
	local n = 0

	for folder, v in visuals do
		if not folder.Parent then
			removeDrone(folder)
			continue
		end
		if not (v.HasFrom and v.HasTo) then
			setVisible(v, false)
			continue
		end

		local dur = math.max(v.Dur, EPS)
		local t = math.clamp((now - v.T0) / dur, 0, 1)
		local base = v.From:Lerp(v.To, t)
		local camDist = (base - camPos).Magnitude

		if camDist > V.ShowDistance then
			setVisible(v, false)
			continue
		end

		-- Yayıcıyı uzaklık ve Spray durumuna göre güncel tut (uzak kare atlamasından önce)
		local wantSpray = v.Spray and camDist <= V.SprayDistance
		setEmitter(v, wantSpray)

		if camDist > V.FarDistance and v.Shown and frame - v.LastFrame < V.FarEvery then
			v.AccumDt += stepDt
			continue
		end

		local effDt = math.min(v.AccumDt + stepDt, MAX_EFF_DT)
		v.AccumDt = 0
		v.LastFrame = frame

		local droneCF: CFrame
		if not v.Initialized then
			droneCF = snapPose(v, now)
		else
			local delta = v.To - v.From
			local horizSq = delta.X * delta.X + delta.Z * delta.Z
			local movingHoriz = t < 1 and horizSq > 1e-4
			local flying = v.State == "Flying"

			-- Yön: hareket ederken hedefe yumuşakça dön, havada beklerken son yönü koru
			if movingHoriz then
				local targetYaw = math.atan2(-delta.X, -delta.Z)
				local yawAlpha = 1 - math.exp(-YAW_SMOOTH * effDt)
				v.Yaw += shortestAngle(v.Yaw, targetYaw) * yawAlpha
			end

			-- Öne yatma: yalnızca uçarken hareket yönüne doğru
			local targetTilt = 0
			if flying and movingHoriz then
				local horizSpeed = math.sqrt(horizSq) / dur
				targetTilt = math.clamp(horizSpeed / TILT_REF_SPEED, 0, 1) * V.TiltMax
			end
			local tiltAlpha = 1 - math.exp(-TILT_SMOOTH * effDt)
			v.Tilt += (targetTilt - v.Tilt) * tiltAlpha

			-- Dikey süzülme: Idle / Working / Filling / Shelter iken etkin
			local targetBob = if flying then 0 else 1
			local bobAlpha = 1 - math.exp(-BOB_SMOOTH * effDt)
			v.BobWeight += (targetBob - v.BobWeight) * bobAlpha
			local bobY = math.sin(now * V.BobSpeed + v.Phase) * V.BobAmplitude * v.BobWeight

			-- Pervane dönüşü: Idle ve Shelter'da biraz daha yavaş
			local rotorMult = if v.State == "Idle" or v.State == "Shelter" then IDLE_ROTOR_SCALE else 1
			v.RotorAngle = (v.RotorAngle + V.PropellerSpeed * rotorMult * effDt) % TWO_PI

			droneCF = CFrame.new(base.X, base.Y + bobY, base.Z) * CFrame.Angles(0, v.Yaw, 0) * CFrame.Angles(-v.Tilt, 0, 0)
		end

		setVisible(v, true)
		n = placeDrone(v, droneCF, n)
	end

	if n > 0 then
		workspace:BulkMoveTo(bulkParts, bulkCFs, Enum.BulkMoveMode.FireCFrameChanged)
		table.clear(bulkParts)
		table.clear(bulkCFs)
	end
	updateBeacons(os.clock())
end

-- ===================== Dış arayüz ve yaşam döngüsü =====================

-- Diğer denetleyiciler için drone'un anlık enterpole edilmiş dünya konumu.
function DroneFxController:GetPosition(folder: Folder): Vector3?
	if not folder then
		return nil
	end
	local v = visuals[folder]
	if not v or not (v.HasFrom and v.HasTo) then
		return nil
	end
	return evalBase(v, workspace:GetServerTimeNow())
end

function DroneFxController:Init()
	fxFolder = Instance.new("Folder")
	fxFolder.Name = FX_FOLDER_NAME
	fxFolder.Parent = workspace
	dronesFolder = workspace:WaitForChild(DroneConfig.FolderName) :: Folder
end

function DroneFxController:Start()
	for _, child in dronesFolder:GetChildren() do
		addDrone(child)
	end
	dronesFolder.ChildAdded:Connect(addDrone)
	dronesFolder.ChildRemoved:Connect(removeDrone)
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 3, step)
end

return DroneFxController
