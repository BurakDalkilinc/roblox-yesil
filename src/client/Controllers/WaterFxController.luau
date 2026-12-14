-- WaterFxController (G29): su görselleri (istemci, sadece görsel taklit; oyun kuralına dokunmaz, yeni remote yok).
--  1) Dökerken akan su: gerçek mermi kavisi + ağız hızı aktarımı + hareket ataleti (yürürken ve nişan gezdirirken
--     su doğal kıvrılır). Başlarken su ucu ağızdan zemine akar (HeadTravelTime), durunca ağızdan kopup zemine süzülür
--     (TailDrainTime). Çok katmanlı huzme (parlak turkuaz çekirdek + kayan beyaz köpük şeridi + yumuşak serpinti
--     kılıfı), havada ayrılan damlalar, zeminde genişleyen çift halka, ıslak parıltı ve seken 3B su boncukları.
--     Tüm nesneler havuzlu (kare başına Instance.new yok), uzak oyuncular kısılır (DetailDistance / ShowDistance).
--  2) Canlı vaha: Oasis/Water yerine ayrı, küçük bir EditableMesh yüzey (24x24 hücre). Seyrek güncellenir (12 Hz) ve
--     sadece kamera yakınken. Zeminin ortak mesh'ine dokunulmaz (G18b). Suya girince / suda yürürken halka dalga.
-- Ayarlar GameConfig.WaterFx. workspace.WaterFx'e "Profile" = true yazılınca Prof_* attribute'ları (sn/sn) yayınlanır.

local AssetService = game:GetService("AssetService")
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local WaterArc = require(Shared:WaitForChild("Util"):WaitForChild("WaterArc"))
local HeldItemController = require(script.Parent:WaitForChild("HeldItemController"))
local InputController = require(script.Parent:WaitForChild("InputController"))

local CFG = GameConfig.WaterFx
local PCFG = CFG.Pour
local OCFG = CFG.Oasis
local BIND_NAME = "G29WaterFx"
local SOFT_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"
local SPARKLE_TEXTURE = "rbxasset://textures/particles/sparkles_main.dds"
local FAR_AWAY = CFrame.new(0, -500, 0)
local CYLINDER_UP = CFrame.Angles(0, 0, math.rad(90))
local TWO_PI = math.pi * 2

local WaterFxController = {}

local player = Players.LocalPlayer
local fxFolder: Folder
local arcOrigin: Part
local rng = Random.new()
local Prof = { Pour = 0, Oasis = 0 }
local profClock = 0

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function easeOutCubic(t: number): number
	local inv = 1 - math.clamp(t, 0, 1)
	return 1 - inv * inv * inv
end

local function newHolder(name: string): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = Vector3.one * 0.2
	p.Transparency = 1
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Parent = fxFolder
	return p
end

-- ===================== 1) Dökerken akan su =====================

type Profile = {
	Width: number,
	Lift: number,
	Spread: number,
	Splash: number,
	Pulse: number,
	Pressure: number,
}

type Stream = {
	Spout: Part,
	Mid: Part,
	Land: Part,
	Sheen: Part,
	A0: Attachment,
	A1: Attachment,
	CoreBeam: Beam,
	ShimmerBeam: Beam,
	SprayBeam: Beam,
	DropEm: ParticleEmitter,
	BreakupEm: ParticleEmitter,
	ImpactDropEm: ParticleEmitter,
	ImpactMistEm: ParticleEmitter,
	Flow: number, -- 0..1 genel yoğunluk
	HeadU: number, -- 0..1 su ucunun kavis üzerindeki yeri
	TailU: number, -- 0..1 kuyruğun kavis üzerindeki yeri
	SheenAlpha: number, -- 0..1 ıslak parıltı diski görünürlüğü
	SheenScale: number,
	LastPour: number, -- son dökme karesi (G12 sıçraması bu akışa yapışır)
	Landing: Vector3,
	GroundY: number,
	SimLanding: Vector3?, -- ataletli iniş noktası (nişanı yumuşak izler)
	PrevSpoutPos: Vector3?,
	SpoutVel: Vector3,
	-- Durunca kuyruğun ağızdan bağımsız süzülmesi için son aktif yörünge
	FrozenP0: Vector3,
	FrozenV0: Vector3,
	FrozenAcc: Vector3,
	FrozenT: number,
	FrozenProfile: Profile,
	NextImpact: number,
	NextRipple: number,
	NextBead: number,
	Phase: number,
	Shown: boolean,
	WasActive: boolean,
}

type RippleSlot = {
	Part: Part,
	Gui: SurfaceGui,
	OuterStroke: UIStroke,
	InnerStroke: UIStroke,
	Active: boolean,
	Born: number,
	Life: number,
	Pos: Vector3,
	R0: number,
	R1: number,
}

type BeadSlot = {
	Part: Part,
	Active: boolean,
	Pos: Vector3,
	Vel: Vector3,
	GroundY: number,
	Age: number,
	Life: number,
	BaseSize: number,
	Bounced: boolean,
}

local streams: { [Instance]: Stream } = {}
local ripplePool: { RippleSlot } = {}
local rippleCursor = 0
local beadPool: { BeadSlot } = {}
local beadCursor = 0
local beadMoveParts: { BasePart } = {}
local beadMoveCFs: { CFrame } = {}

-- G35b: akış kalınlığı akış hızına göre (kap profili Profiles ile çarpılır).
local RATE_T = math.clamp(math.sqrt(GameConfig.PourRate / PCFG.RateRef), 0, 1)

local CORE_COLOR_SEQ = ColorSequence.new({
	ColorSequenceKeypoint.new(0, PCFG.CoreColorSpout),
	ColorSequenceKeypoint.new(0.55, PCFG.CoreColorMid),
	ColorSequenceKeypoint.new(1, PCFG.CoreColorTip),
})
local CORE_TRANS_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.84), -- ağızda sert kesik kenar olmasın
	NumberSequenceKeypoint.new(0.08, PCFG.BeamTransparency),
	NumberSequenceKeypoint.new(0.76, math.min(PCFG.BeamTransparency + 0.10, 0.9)),
	NumberSequenceKeypoint.new(0.94, 0.48),
	NumberSequenceKeypoint.new(1, 0.90),
})
local SHIMMER_COLOR_SEQ = ColorSequence.new({
	ColorSequenceKeypoint.new(0, PCFG.ShimmerColor),
	ColorSequenceKeypoint.new(0.65, PCFG.CoreColorTip),
	ColorSequenceKeypoint.new(1, PCFG.ShimmerColor),
})
local SHIMMER_TRANS_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.96),
	NumberSequenceKeypoint.new(0.12, 0.22),
	NumberSequenceKeypoint.new(0.78, 0.28),
	NumberSequenceKeypoint.new(1, 0.94),
})
local SPRAY_COLOR_SEQ = ColorSequence.new({
	ColorSequenceKeypoint.new(0, PCFG.CoreColorMid),
	ColorSequenceKeypoint.new(0.6, PCFG.SprayColor),
	ColorSequenceKeypoint.new(1, PCFG.ShimmerColor),
})
local SPRAY_TRANS_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.96),
	NumberSequenceKeypoint.new(0.24, 0.66),
	NumberSequenceKeypoint.new(0.72, 0.36),
	NumberSequenceKeypoint.new(0.92, 0.54),
	NumberSequenceKeypoint.new(1, 0.96),
})
local DROP_COLOR_SEQ = ColorSequence.new({
	ColorSequenceKeypoint.new(0, PCFG.ShimmerColor),
	ColorSequenceKeypoint.new(0.5, PCFG.CoreColorMid),
	ColorSequenceKeypoint.new(1, PCFG.CoreColorTip),
})
local MIST_COLOR_SEQ = ColorSequence.new({
	ColorSequenceKeypoint.new(0, PCFG.ShimmerColor),
	ColorSequenceKeypoint.new(1, PCFG.CoreColorMid),
})

local function getProfile(owner: Instance): Profile
	local profiles = PCFG.Profiles
	if owner:GetAttribute("HoseOn") == true and profiles.Nozzle then
		return profiles.Nozzle
	end
	local id = owner:GetAttribute("Container")
	if type(id) == "string" and profiles[id] then
		return profiles[id]
	end
	return profiles.Default
end

-- ===================== Paylaşımlı zemin halkası ve 3B seken damla havuzları =====================

local function buildImpactPools()
	local isTouch = UserInputService.PreferredInput == Enum.PreferredInput.Touch
	local rippleCount = if isTouch then PCFG.RipplePoolSizeTouch else PCFG.RipplePoolSize
	local beadCount = if isTouch then PCFG.BeadPoolSizeTouch else PCFG.BeadPoolSize

	for i = 1, rippleCount do
		local p = newHolder("PourRipple" .. tostring(i))
		p.Size = Vector3.new(1, 0.04, 1)
		p.CFrame = FAR_AWAY

		local gui = Instance.new("SurfaceGui")
		gui.Name = "RingGui"
		gui.Face = Enum.NormalId.Top
		gui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
		gui.CanvasSize = Vector2.new(128, 128)
		gui.LightInfluence = 0.25
		gui.AlwaysOnTop = false
		gui.Enabled = false
		gui.Parent = p

		local outer = Instance.new("Frame")
		outer.Name = "Outer"
		outer.AnchorPoint = Vector2.new(0.5, 0.5)
		outer.Position = UDim2.fromScale(0.5, 0.5)
		outer.Size = UDim2.fromScale(0.84, 0.84)
		outer.BackgroundTransparency = 1
		outer.Parent = gui
		local outerCorner = Instance.new("UICorner")
		outerCorner.CornerRadius = UDim.new(1, 0)
		outerCorner.Parent = outer
		local outerStroke = Instance.new("UIStroke")
		outerStroke.Color = PCFG.RippleColor
		outerStroke.Thickness = PCFG.RippleStrokePx
		outerStroke.Transparency = 1
		outerStroke.Parent = outer

		local inner = Instance.new("Frame")
		inner.Name = "Inner"
		inner.AnchorPoint = Vector2.new(0.5, 0.5)
		inner.Position = UDim2.fromScale(0.5, 0.5)
		inner.Size = UDim2.fromScale(0.54, 0.54)
		inner.BackgroundTransparency = 1
		inner.Parent = gui
		local innerCorner = Instance.new("UICorner")
		innerCorner.CornerRadius = UDim.new(1, 0)
		innerCorner.Parent = inner
		local innerStroke = Instance.new("UIStroke")
		innerStroke.Color = PCFG.RippleInnerColor
		innerStroke.Thickness = math.max(PCFG.RippleStrokePx * 0.65, 2)
		innerStroke.Transparency = 1
		innerStroke.Parent = inner

		table.insert(ripplePool, {
			Part = p,
			Gui = gui,
			OuterStroke = outerStroke,
			InnerStroke = innerStroke,
			Active = false,
			Born = 0,
			Life = PCFG.RippleLife,
			Pos = Vector3.zero,
			R0 = PCFG.RippleStartRadius,
			R1 = PCFG.RippleEndRadius,
		})
	end

	for i = 1, beadCount do
		local p = Instance.new("Part")
		p.Name = "PourBead" .. tostring(i)
		p.Shape = Enum.PartType.Ball
		p.Material = Enum.Material.Neon
		p.Color = PCFG.BeadColor
		p.Size = Vector3.one * PCFG.BeadSizeMin
		p.Transparency = 1
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.CFrame = FAR_AWAY
		p.Parent = fxFolder
		table.insert(beadPool, {
			Part = p,
			Active = false,
			Pos = Vector3.zero,
			Vel = Vector3.zero,
			GroundY = 0,
			Age = 0,
			Life = 0.4,
			BaseSize = PCFG.BeadSizeMin,
			Bounced = false,
		})
	end
end

local function spawnRipple(pos: Vector3, groundY: number, scale: number, now: number)
	local n = #ripplePool
	if n == 0 then
		return
	end
	rippleCursor = rippleCursor % n + 1
	local slot = ripplePool[rippleCursor]
	slot.Active = true
	slot.Born = now
	slot.Life = PCFG.RippleLife * rng:NextNumber(0.88, 1.12)
	slot.Pos = Vector3.new(pos.X, groundY + 0.055, pos.Z)
	slot.R0 = PCFG.RippleStartRadius * math.max(scale * 0.85, 0.6)
	slot.R1 = PCFG.RippleEndRadius * scale * rng:NextNumber(0.9, 1.12)
	local d = slot.R0 * 2
	slot.Part.Size = Vector3.new(d, 0.04, d)
	slot.Part.CFrame = CFrame.new(slot.Pos)
	slot.OuterStroke.Thickness = PCFG.RippleStrokePx
	slot.OuterStroke.Transparency = 0.12
	slot.InnerStroke.Thickness = math.max(PCFG.RippleStrokePx * 0.65, 2)
	slot.InnerStroke.Transparency = 0.25
	slot.Gui.Enabled = true
end

local function spawnBead(pos: Vector3, groundY: number, scale: number)
	local n = #beadPool
	if n == 0 then
		return
	end
	beadCursor = beadCursor % n + 1
	local slot = beadPool[beadCursor]
	local angle = rng:NextNumber(0, TWO_PI)
	local speed = rng:NextNumber(PCFG.BeadSpeedMin, PCFG.BeadSpeedMax) * (0.75 + 0.3 * scale)
	local elev = rng:NextNumber(0.55, 1.12) -- yukarı-dışa canlı taç açısı
	local horiz = math.cos(elev) * speed
	local vy = math.sin(elev) * speed
	local sz = rng:NextNumber(PCFG.BeadSizeMin, PCFG.BeadSizeMax) * math.clamp(0.75 + 0.3 * scale, 0.65, 1.35)
	slot.Active = true
	slot.Pos = Vector3.new(pos.X + math.cos(angle) * 0.14, groundY + 0.16, pos.Z + math.sin(angle) * 0.14)
	slot.Vel = Vector3.new(math.cos(angle) * horiz, vy, math.sin(angle) * horiz)
	slot.GroundY = groundY + sz * 0.45
	slot.Age = 0
	slot.Life = rng:NextNumber(PCFG.BeadLifeMin, PCFG.BeadLifeMax)
	slot.BaseSize = sz
	slot.Bounced = false
	slot.Part.Size = Vector3.one * sz
	slot.Part.Transparency = 0.22
end

local function stepImpactPools(now: number, dt: number)
	for _, r in ripplePool do
		if not r.Active then
			continue
		end
		local t = (now - r.Born) / r.Life
		if t >= 1 then
			r.Active = false
			r.Gui.Enabled = false
			r.Part.CFrame = FAR_AWAY
		else
			local e = easeOutCubic(t)
			local d = lerp(r.R0, r.R1, e) * 2
			r.Part.Size = Vector3.new(d, 0.04, d)
			r.OuterStroke.Thickness = lerp(PCFG.RippleStrokePx, 2.2, t)
			r.OuterStroke.Transparency = lerp(0.12, 1, t * t)
			r.InnerStroke.Thickness = lerp(PCFG.RippleStrokePx * 0.65, 1.5, t)
			r.InnerStroke.Transparency = lerp(0.24, 1, math.min(t * 1.18, 1))
		end
	end

	local g = PCFG.BeadGravity
	local bounce = PCFG.BeadBounce
	local moveCount = 0
	for _, b in beadPool do
		if not b.Active then
			continue
		end
		b.Age += dt
		local t = b.Age / b.Life
		if t >= 1 then
			b.Active = false
			b.Part.Transparency = 1
			moveCount += 1
			beadMoveParts[moveCount] = b.Part
			beadMoveCFs[moveCount] = FAR_AWAY
		else
			local v = b.Vel
			local newVy = v.Y - g * dt
			local p = b.Pos + Vector3.new(v.X * dt, (v.Y + newVy) * 0.5 * dt, v.Z * dt)
			if p.Y <= b.GroundY and newVy < 0 then
				p = Vector3.new(p.X, b.GroundY, p.Z)
				if not b.Bounced then
					b.Bounced = true
					newVy = -newVy * bounce
					v = Vector3.new(v.X * 0.62, newVy, v.Z * 0.62)
				else
					newVy = 0
					v = Vector3.new(v.X * 0.5, 0, v.Z * 0.5)
				end
			else
				v = Vector3.new(v.X, newVy, v.Z)
			end
			b.Pos = p
			b.Vel = v
			local shrink = math.max(0.18, 1 - t * t * 0.82)
			local s = b.BaseSize * shrink
			b.Part.Size = Vector3.one * s
			b.Part.Transparency = lerp(0.22, 0.94, t * t)
			moveCount += 1
			beadMoveParts[moveCount] = b.Part
			beadMoveCFs[moveCount] = CFrame.new(p)
		end
	end
	if moveCount > 0 then
		for i = #beadMoveParts, moveCount + 1, -1 do
			beadMoveParts[i] = nil :: any
			beadMoveCFs[i] = nil :: any
		end
		workspace:BulkMoveTo(beadMoveParts, beadMoveCFs, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

-- ===================== Akış nesneleri =====================

local function createStream(): Stream
	local spout = newHolder("PourSpout")
	local mid = newHolder("PourMid")
	local land = newHolder("PourLand")

	local sheen = Instance.new("Part")
	sheen.Name = "PourSheen"
	sheen.Shape = Enum.PartType.Cylinder
	sheen.Material = Enum.Material.SmoothPlastic
	sheen.Color = PCFG.WetSheenColor
	sheen.Reflectance = 0.25
	sheen.Size = Vector3.new(0.05, 0.5, 0.5)
	sheen.Transparency = 1
	sheen.Anchored = true
	sheen.CanCollide = false
	sheen.CanQuery = false
	sheen.CanTouch = false
	sheen.CastShadow = false
	sheen.CFrame = FAR_AWAY
	sheen.Parent = fxFolder

	local a0 = Instance.new("Attachment")
	a0.Name = "ArcA0"
	a0.Parent = arcOrigin
	local a1 = Instance.new("Attachment")
	a1.Name = "ArcA1"
	a1.Parent = arcOrigin

	local coreBeam = Instance.new("Beam")
	coreBeam.Name = "CoreBeam"
	coreBeam.Attachment0, coreBeam.Attachment1 = a0, a1
	coreBeam.FaceCamera = true
	coreBeam.Segments = PCFG.BeamSegments
	coreBeam.Color = CORE_COLOR_SEQ
	coreBeam.LightEmission = 0.35
	coreBeam.LightInfluence = 0.35
	coreBeam.Transparency = CORE_TRANS_SEQ
	coreBeam.Enabled = false
	coreBeam.Parent = spout

	local shimmerBeam = Instance.new("Beam")
	shimmerBeam.Name = "ShimmerBeam"
	shimmerBeam.Attachment0, shimmerBeam.Attachment1 = a0, a1
	shimmerBeam.FaceCamera = true
	shimmerBeam.Segments = PCFG.BeamSegments
	shimmerBeam.Texture = SOFT_TEXTURE
	shimmerBeam.TextureMode = Enum.TextureMode.Static
	shimmerBeam.TextureLength = PCFG.ShimmerTextureLength
	shimmerBeam.TextureSpeed = 4
	shimmerBeam.Color = SHIMMER_COLOR_SEQ
	shimmerBeam.LightEmission = 0.82
	shimmerBeam.LightInfluence = 0.15
	shimmerBeam.ZOffset = 0.03
	shimmerBeam.Transparency = SHIMMER_TRANS_SEQ
	shimmerBeam.Enabled = false
	shimmerBeam.Parent = spout

	local sprayBeam = Instance.new("Beam")
	sprayBeam.Name = "SprayBeam"
	sprayBeam.Attachment0, sprayBeam.Attachment1 = a0, a1
	sprayBeam.FaceCamera = true
	sprayBeam.Segments = PCFG.BeamSegments
	sprayBeam.Texture = SOFT_TEXTURE
	sprayBeam.TextureMode = Enum.TextureMode.Static
	sprayBeam.TextureLength = PCFG.SprayTextureLength
	sprayBeam.TextureSpeed = 3
	sprayBeam.Color = SPRAY_COLOR_SEQ
	sprayBeam.LightEmission = 0.42
	sprayBeam.LightInfluence = 0.30
	sprayBeam.ZOffset = -0.02
	sprayBeam.Transparency = SPRAY_TRANS_SEQ
	sprayBeam.Enabled = false
	sprayBeam.Parent = spout

	local dropEm = Instance.new("ParticleEmitter")
	dropEm.Name = "SpoutDrops"
	dropEm.Texture = SPARKLE_TEXTURE
	dropEm.Color = DROP_COLOR_SEQ
	dropEm.LightEmission = 0.55
	dropEm.LightInfluence = 0.2
	dropEm.Orientation = Enum.ParticleOrientation.VelocityParallel
	dropEm.Squash = NumberSequence.new(PCFG.DropSquash)
	dropEm.EmissionDirection = Enum.NormalId.Front
	dropEm.Acceleration = Vector3.new(0, -PCFG.Gravity, 0)
	dropEm.SpreadAngle = Vector2.new(4, 4)
	dropEm.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.25),
		NumberSequenceKeypoint.new(0.2, 0.05),
		NumberSequenceKeypoint.new(0.85, 0.25),
		NumberSequenceKeypoint.new(1, 0.9),
	})
	dropEm.Rate = 0
	dropEm.Enabled = false
	dropEm.Parent = spout

	local breakupEm = Instance.new("ParticleEmitter")
	breakupEm.Name = "BreakupDrops"
	breakupEm.Texture = SPARKLE_TEXTURE
	breakupEm.Color = DROP_COLOR_SEQ
	breakupEm.LightEmission = 0.55
	breakupEm.LightInfluence = 0.2
	breakupEm.Orientation = Enum.ParticleOrientation.VelocityParallel
	breakupEm.Squash = NumberSequence.new(PCFG.DropSquash * 0.85)
	breakupEm.EmissionDirection = Enum.NormalId.Front
	breakupEm.Acceleration = Vector3.new(0, -PCFG.Gravity, 0)
	breakupEm.SpreadAngle = Vector2.new(PCFG.BreakupSpread, PCFG.BreakupSpread)
	breakupEm.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(0.75, 0.25),
		NumberSequenceKeypoint.new(1, 1),
	})
	breakupEm.Rate = 0
	breakupEm.Enabled = false
	breakupEm.Parent = mid

	local impactDropEm = Instance.new("ParticleEmitter")
	impactDropEm.Name = "ImpactDrops"
	impactDropEm.Texture = SPARKLE_TEXTURE
	impactDropEm.Color = DROP_COLOR_SEQ
	impactDropEm.LightEmission = 0.6
	impactDropEm.LightInfluence = 0.2
	impactDropEm.Orientation = Enum.ParticleOrientation.VelocityParallel
	impactDropEm.Squash = NumberSequence.new(-0.85)
	impactDropEm.EmissionDirection = Enum.NormalId.Top
	impactDropEm.Acceleration = Vector3.new(0, -48, 0)
	impactDropEm.SpreadAngle = Vector2.new(58, 58)
	impactDropEm.Lifetime = NumberRange.new(0.22, 0.42)
	impactDropEm.Speed = NumberRange.new(6, 13)
	impactDropEm.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.24),
		NumberSequenceKeypoint.new(0.6, 0.18),
		NumberSequenceKeypoint.new(1, 0),
	})
	impactDropEm.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.05),
		NumberSequenceKeypoint.new(0.75, 0.25),
		NumberSequenceKeypoint.new(1, 1),
	})
	impactDropEm.Rate = 0
	impactDropEm.Enabled = false
	impactDropEm.Parent = land

	local impactMistEm = Instance.new("ParticleEmitter")
	impactMistEm.Name = "ImpactMist"
	impactMistEm.Texture = SOFT_TEXTURE
	impactMistEm.Color = MIST_COLOR_SEQ
	impactMistEm.LightEmission = 0.35
	impactMistEm.LightInfluence = 0.35
	impactMistEm.EmissionDirection = Enum.NormalId.Top
	impactMistEm.Acceleration = Vector3.new(0, -8, 0)
	impactMistEm.Drag = 4
	impactMistEm.SpreadAngle = Vector2.new(75, 75)
	impactMistEm.Lifetime = NumberRange.new(0.24, 0.44)
	impactMistEm.Speed = NumberRange.new(2, 5.5)
	impactMistEm.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(0.5, 0.85),
		NumberSequenceKeypoint.new(1, 1.25),
	})
	impactMistEm.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.52),
		NumberSequenceKeypoint.new(0.5, 0.72),
		NumberSequenceKeypoint.new(1, 1),
	})
	impactMistEm.Rate = 0
	impactMistEm.Enabled = false
	impactMistEm.Parent = land

	return {
		Spout = spout,
		Mid = mid,
		Land = land,
		Sheen = sheen,
		A0 = a0,
		A1 = a1,
		CoreBeam = coreBeam,
		ShimmerBeam = shimmerBeam,
		SprayBeam = sprayBeam,
		DropEm = dropEm,
		BreakupEm = breakupEm,
		ImpactDropEm = impactDropEm,
		ImpactMistEm = impactMistEm,
		Flow = 0,
		HeadU = 0,
		TailU = 0,
		SheenAlpha = 0,
		SheenScale = 1,
		LastPour = -math.huge,
		Landing = Vector3.zero,
		GroundY = GameConfig.ZoneGround.BaseHeight,
		SimLanding = nil,
		PrevSpoutPos = nil,
		SpoutVel = Vector3.zero,
		FrozenP0 = Vector3.zero,
		FrozenV0 = Vector3.new(0, -1, 0),
		FrozenAcc = Vector3.new(0, -PCFG.Gravity, 0),
		FrozenT = 0.25,
		FrozenProfile = PCFG.Profiles.Default,
		NextImpact = 0,
		NextRipple = 0,
		NextBead = 0,
		Phase = rng:NextNumber(0, TWO_PI),
		Shown = false,
		WasActive = false,
	}
end

local function destroyStream(owner: Instance)
	local s = streams[owner]
	if s then
		s.A0:Destroy()
		s.A1:Destroy()
		s.Spout:Destroy()
		s.Mid:Destroy()
		s.Land:Destroy()
		s.Sheen:Destroy()
		streams[owner] = nil
	end
end

-- Düşeceği yer (G35b): nişan noktası. Yerel oyuncu kendi hesabını (anında), başkaları sunucunun PourAim'ini kullanır.
-- Nokta yoksa karakterin önünde yarım erişim. Dönüş: hedef (XZ), zemin yüksekliği.
local function landingPoint(owner: Instance, root: BasePart, p0: Vector3): (Vector3, number)
	local aim: any = nil
	if owner == player then
		aim = InputController.GetAim()
	else
		aim = owner:GetAttribute("PourAim")
	end
	if typeof(aim) ~= "Vector3" then
		local look = root.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		flat = if flat.Magnitude > 0.01 then flat.Unit else Vector3.zAxis
		aim = root.Position + flat * (GameConfig.PourReach / 2)
		aim = Vector3.new(aim.X, GameConfig.ZoneGround.BaseHeight + GameConfig.ZoneGround.HeightJitter, aim.Z)
	end
	local groundY = math.min(aim.Y + 0.05, p0.Y - 0.55)
	return aim, groundY
end

local function setBeamShown(s: Stream, on: boolean)
	if s.Shown ~= on then
		s.Shown = on
		s.CoreBeam.Enabled = on
		s.ShimmerBeam.Enabled = on
		s.SprayBeam.Enabled = on
		s.DropEm.Enabled = on
		s.BreakupEm.Enabled = on
		s.ImpactDropEm.Enabled = on
		s.ImpactMistEm.Enabled = on
		if not on then
			s.DropEm.Rate = 0
			s.BreakupEm.Rate = 0
			s.ImpactMistEm.Rate = 0
		end
	end
end

local function updateSheen(s: Stream, dt: number, hitting: boolean, scale: number, pulse: number)
	if hitting then
		s.SheenAlpha = math.min(1, s.SheenAlpha + dt / math.max(PCFG.FadeIn * 1.4, 0.05))
		s.SheenScale = scale
	else
		s.SheenAlpha = math.max(0, s.SheenAlpha - dt / math.max(PCFG.WetSheenFadeOut, 0.05))
	end
	if s.SheenAlpha <= 0.005 then
		if s.Sheen.Transparency < 1 then
			s.Sheen.Transparency = 1
			s.Sheen.CFrame = FAR_AWAY
		end
		return
	end
	local r = PCFG.WetSheenRadius * s.SheenScale * (0.72 + 0.28 * easeOutCubic(s.SheenAlpha)) * (1 + 0.05 * pulse)
	local d = r * 2
	s.Sheen.Size = Vector3.new(0.04, d, d)
	s.Sheen.CFrame = CFrame.new(s.Landing.X, s.GroundY + 0.025, s.Landing.Z) * CYLINDER_UP
	s.Sheen.Transparency = lerp(1, PCFG.WetSheenTransparency, s.SheenAlpha)
end

local function countStreams(): number
	local count = 0
	for _ in streams do
		count += 1
	end
	return count
end

-- Bir sahibin akışını bir kare ilerletir. Başlarken su ucu ağızdan zemine akar, durunca ağızdan kopup süzülür.
local function stepStream(owner: Instance, now: number, dt: number, camera: Camera)
	local s = streams[owner]
	local active = HeldItemController:IsPouring(owner) and HeldItemController:GetTilt(owner) >= 0.5
	if not s then
		if not active or countStreams() >= PCFG.MaxStreams then
			return
		end
		s = createStream()
		streams[owner] = s
	end
	local stream = s :: Stream

	local spout = HeldItemController:GetSpout(owner)
	local character = if owner:IsA("Player") then owner.Character else owner
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local hasAnchors = spout ~= nil and root ~= nil and root:IsA("BasePart")

	if active and hasAnchors then
		local p0 = (spout :: Attachment).WorldPosition
		if not stream.WasActive then
			-- Yeni dökme başlangıcı: su ucu ağızdan sıfırdan yola çıkar
			if stream.TailU >= 0.85 or not stream.Shown then
				stream.HeadU = 0.04
				stream.TailU = 0
			end
			stream.PrevSpoutPos = p0
			stream.SpoutVel = Vector3.zero
			stream.SimLanding = nil
		end
		stream.WasActive = true
		stream.Flow = math.min(1, stream.Flow + dt / PCFG.FadeIn)
		stream.HeadU = math.min(1, stream.HeadU + dt / math.max(PCFG.HeadTravelTime, 0.02))
		stream.TailU = 0
		stream.LastPour = now

		if (p0 - camera.CFrame.Position).Magnitude > PCFG.ShowDistance then
			stream.PrevSpoutPos = nil
			stream.SimLanding = nil
			setBeamShown(stream, false)
			updateSheen(stream, dt, false, 1, 0)
			return
		end

		local profile = getProfile(owner)
		local target, groundY = landingPoint(owner, root :: BasePart, p0)
		local targetFlat = Vector3.new(target.X, groundY, target.Z)

		-- Ağız hızı (yumuşatılmış ve kırpılmış): yürüyüş ve dönüşlerde akış doğal atalet kazanır
		if stream.PrevSpoutPos and dt > 1e-4 then
			local rawVel = (p0 - stream.PrevSpoutPos) / dt
			local spd = rawVel.Magnitude
			if spd > PCFG.MaxSpoutSpeed then
				rawVel = rawVel * (PCFG.MaxSpoutSpeed / spd)
			end
			local velK = 1 - math.exp(-dt * PCFG.SpoutVelSmooth)
			stream.SpoutVel = stream.SpoutVel:Lerp(rawVel, velK)
		end
		stream.PrevSpoutPos = p0

		-- İniş noktası nişanı ataletle izler (hızlı nişan süpürmesinde sıvı kıvrımı)
		local simLand = stream.SimLanding
		if not simLand then
			simLand = targetFlat
		else
			local lagK = 1 - math.exp(-dt * PCFG.LandingLagSpeed)
			simLand = simLand:Lerp(targetFlat, lagK)
			local diff = Vector3.new(simLand.X - targetFlat.X, 0, simLand.Z - targetFlat.Z)
			if diff.Magnitude > PCFG.MaxLandingLag then
				diff = diff.Unit * PCFG.MaxLandingLag
				simLand = Vector3.new(targetFlat.X + diff.X, groundY, targetFlat.Z + diff.Z)
			else
				simLand = Vector3.new(simLand.X, groundY, simLand.Z)
			end
		end
		stream.SimLanding = simLand

		-- Gerçek mermi kavisi + ağız hızı aktarımı + yanal kıvrılma ivmesi
		local g = PCFG.Gravity
		local horizDist = Vector3.new(targetFlat.X - p0.X, 0, targetFlat.Z - p0.Z).Magnitude
		local reachFactor = math.clamp(horizDist / 8, 0.35, 1.25)
		local liftVy = profile.Lift * reachFactor
		local vBase, T = WaterArc.SolveBallistic(p0, targetFlat, g, liftVy, PCFG.MinFlightTime, PCFG.MaxFlightTime)

		local sv = stream.SpoutVel
		local v0 = vBase + Vector3.new(sv.X, sv.Y * 0.35, sv.Z) * PCFG.VelocityInherit

		-- Yanal ivme: akış ağızdan v0 yönünde çıkıp ataletli iniş noktasına yumuşakça kıvrılır
		local invT2 = 2 / (T * T)
		local ax = (simLand.X - p0.X - v0.X * T) * invT2
		local az = (simLand.Z - p0.Z - v0.Z * T) * invT2
		local aLatMag = math.sqrt(ax * ax + az * az)
		if aLatMag > PCFG.MaxLateralAccel then
			local clampK = PCFG.MaxLateralAccel / aLatMag
			ax *= clampK
			az *= clampK
		end
		local acc = Vector3.new(ax, -g, az)

		-- Son aktif yörüngeyi sakla (bırakınca kuyruk buradan kopup süzülecek)
		stream.FrozenP0 = p0
		stream.FrozenV0 = v0
		stream.FrozenAcc = acc
		stream.FrozenT = T
		stream.FrozenProfile = profile
		stream.GroundY = groundY
	else
		-- Dökme bırakıldı: kalan su ağızdan koparak zemine süzülür
		stream.WasActive = false
		stream.PrevSpoutPos = nil
		if stream.Shown and stream.TailU < 1 then
			stream.HeadU = math.min(1, stream.HeadU + dt / math.max(PCFG.HeadTravelTime, 0.02))
			stream.TailU = math.min(1, stream.TailU + dt / math.max(PCFG.TailDrainTime, 0.02))
			stream.Flow = math.max(0, stream.Flow - dt / (PCFG.FadeOut * 1.6))
		else
			stream.Flow = 0
			stream.HeadU = 0
			stream.TailU = 0
		end
		if stream.TailU >= 0.99 or stream.HeadU - stream.TailU <= 0.01 then
			setBeamShown(stream, false)
			updateSheen(stream, dt, false, stream.FrozenProfile.Splash, 0)
			return
		end
	end

	-- Ortak çizim: aktif veya süzülen yörüngeyi [TailU, HeadU] alt aralığında çiz
	local p0 = stream.FrozenP0
	local v0 = stream.FrozenV0
	local acc = stream.FrozenAcc
	local T = stream.FrozenT
	local profile = stream.FrozenProfile
	local groundY = stream.GroundY

	local camDist = (p0 - camera.CFrame.Position).Magnitude
	if camDist > PCFG.ShowDistance then
		setBeamShown(stream, false)
		updateSheen(stream, dt, false, profile.Splash, 0)
		return
	end

	local u0, u1 = stream.TailU, stream.HeadU
	local _, _, cf0, cf1, c0, c1 = WaterArc.SolveAccel(p0, v0, acc, T, u0, u1)
	local exactEnd = WaterArc.Eval(p0, v0, acc, T)
	stream.Landing = Vector3.new(exactEnd.X, groundY, exactEnd.Z)

	stream.A0.CFrame = cf0
	stream.A1.CFrame = cf1
	stream.CoreBeam.CurveSize0, stream.CoreBeam.CurveSize1 = c0, c1
	stream.ShimmerBeam.CurveSize0, stream.ShimmerBeam.CurveSize1 = c0, c1
	stream.SprayBeam.CurveSize0, stream.SprayBeam.CurveSize1 = c0, c1

	-- Dinamik kalınlık incelmesi (ağızda sıkı çekirdek, inişte köpüklü genişleme) + canlı akış titreşimi
	stream.Phase = (stream.Phase + dt * TWO_PI * PCFG.PulseHz) % TWO_PI
	local pulse = math.sin(stream.Phase)
	local pulseScale = 1 + pulse * profile.Pulse
	local baseW = lerp(PCFG.BeamWidthMin, PCFG.BeamWidthMax, RATE_T) * profile.Width * pulseScale * math.max(stream.Flow, 0.35)
	local drainFade = if stream.WasActive then 1 else math.clamp((1 - u0) / 0.35, 0.25, 1)
	local wStart = baseW * lerp(PCFG.WidthTaperSpout, PCFG.WidthTaperImpact, u0) * drainFade
	local wEnd = baseW * lerp(PCFG.WidthTaperSpout, PCFG.WidthTaperImpact, u1)

	stream.CoreBeam.Width0, stream.CoreBeam.Width1 = wStart, wEnd
	stream.ShimmerBeam.Width0 = wStart * PCFG.ShimmerWidthScale
	stream.ShimmerBeam.Width1 = wEnd * PCFG.ShimmerWidthScale * 1.15
	stream.SprayBeam.Width0 = baseW * lerp(PCFG.SprayWidthSpout, PCFG.SprayWidthImpact, u0) * drainFade
	stream.SprayBeam.Width1 = baseW * lerp(PCFG.SprayWidthSpout, PCFG.SprayWidthImpact, u1)

	-- Kayan köpük dokusu hızı gerçek akış hızına bağlı
	local avgSpeed = math.max(v0.Magnitude, 8)
	stream.ShimmerBeam.TextureSpeed = avgSpeed * PCFG.ShimmerSpeedScale * profile.Pressure
	stream.SprayBeam.TextureSpeed = avgSpeed * PCFG.SpraySpeedScale * profile.Pressure

	-- Ağızdan çıkan damlalar (sadece aktif dökmede)
	stream.Spout.CFrame = if v0.Magnitude > 0.01 then CFrame.lookAt(p0, p0 + v0) else CFrame.new(p0)
	local de = stream.DropEm
	de.Acceleration = acc
	de.Speed = NumberRange.new(v0.Magnitude * 0.94, v0.Magnitude * 1.08)
	de.Lifetime = NumberRange.new(T * 0.85, T * 1.02)
	local dsize = lerp(PCFG.DropSizeMin, PCFG.DropSizeMax, RATE_T) * math.clamp(0.75 + 0.3 * profile.Width, 0.65, 1.35)
	de.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, dsize),
		NumberSequenceKeypoint.new(0.7, dsize * 0.85),
		NumberSequenceKeypoint.new(1, dsize * 0.35),
	})
	local spread = lerp(2.2, 5.2, RATE_T) * profile.Spread
	de.SpreadAngle = Vector2.new(spread, spread)
	de.Rate = if stream.WasActive then lerp(PCFG.DropRateMin, PCFG.DropRateMax, RATE_T) * stream.Flow * profile.Spread else 0

	-- Havada kırılma damlaları (kavisin alt üçte birinde akıştan ayrılan parlak damlalar)
	local breakU = PCFG.BreakupU
	local midPos, midVel = WaterArc.Eval(p0, v0, acc, breakU * T)
	stream.Mid.CFrame = if midVel.Magnitude > 0.01 then CFrame.lookAt(midPos, midPos + midVel) else CFrame.new(midPos)
	local be = stream.BreakupEm
	local breakupOn = u1 >= breakU and u0 <= breakU
	if breakupOn then
		local remT = math.max((1 - breakU) * T, 0.08)
		be.Acceleration = Vector3.new(0, -PCFG.Gravity, 0)
		be.Speed = NumberRange.new(midVel.Magnitude * 0.72, midVel.Magnitude * 1.04)
		be.Lifetime = NumberRange.new(remT * 0.75, remT * 1.15)
		local bSpread = PCFG.BreakupSpread * profile.Spread
		be.SpreadAngle = Vector2.new(bSpread, bSpread)
		be.Size = NumberSequence.new(dsize * 0.85, dsize * 0.25)
		be.Rate = lerp(PCFG.BreakupRateMin, PCFG.BreakupRateMax, RATE_T) * stream.Flow * profile.Splash
	else
		be.Rate = 0
	end

	-- Zemin çarpma: su ucu gerçekten zemine ulaşınca (u1 >= 0.92) sıçrama, sis, halka ve seken boncuklar
	local hitting = u1 >= 0.92 and u0 < 0.96
	stream.Land.CFrame = CFrame.new(stream.Landing)
	stream.ImpactMistEm.Rate = if hitting then lerp(PCFG.MistRateMin, PCFG.MistRateMax, RATE_T) * stream.Flow * profile.Splash else 0

	setBeamShown(stream, true)
	if PCFG.WetSheenEnabled ~= false then
		updateSheen(stream, dt, hitting, profile.Splash, pulse)
	end

	if hitting then
		local nearDetail = camDist <= PCFG.DetailDistance
		if now >= stream.NextImpact then
			stream.NextImpact = now + PCFG.ImpactInterval
			local count = math.floor(lerp(PCFG.ImpactMin, PCFG.ImpactMax, RATE_T) * profile.Splash * stream.Flow + 0.5)
			if count > 0 then
				stream.ImpactDropEm:Emit(count)
			end
		end
		if nearDetail then
			if PCFG.RippleEnabled ~= false and now >= stream.NextRipple then
				stream.NextRipple = now + PCFG.RippleInterval
				spawnRipple(stream.Landing, groundY, profile.Splash, now)
			end
			if now >= stream.NextBead then
				stream.NextBead = now + PCFG.BeadInterval
				spawnBead(stream.Landing, groundY, profile.Splash)
			end
		end
	end
end

-- G12 sıçraması için: yakında akan bir akış varsa onun değdiği yer (akış ve sıçrama aynı noktada görünsün).
function WaterFxController.GetImpact(point: Vector3): Vector3?
	local now = os.clock()
	local best, bestDist = nil, PCFG.SnapRadius
	for _, s in streams do
		if now - s.LastPour <= PCFG.SnapWindow then
			local d = (s.Landing - point).Magnitude
			if d <= bestDist then
				best, bestDist = s.Landing, d
			end
		end
	end
	return best
end

-- ===================== 2) Canlı vaha =====================

type Ripple = { X: number, Z: number, Born: number, Amp: number }

local oasis = {
	Part = nil :: Part?, -- orijinal Water
	Mesh = nil :: EditableMesh?,
	Surface = nil :: MeshPart?,
	VertexIds = {} :: { number },
	ColorIds = {} :: { number },
	Local = {} :: { { number } }, -- { x, z } yerel köşe konumları
	Ready = false,
	Extent = Vector3.zero,
	Ripples = {} :: { Ripple },
	Splash = nil :: ParticleEmitter?,
	SplashPart = nil :: Part?,
}
local playersInWater: { [Player]: { Inside: boolean, Last: number } } = {}

local function buildOasis()
	local map = workspace:WaitForChild("Map", 30)
	local oasisModel = map and map:WaitForChild("Oasis", 30)
	local water = oasisModel and oasisModel:WaitForChild("Water", 30)
	if not water or not water:IsA("BasePart") then
		return
	end
	local okCreate, em = pcall(function()
		return AssetService:CreateEditableMesh()
	end)
	if not okCreate or not em then
		warn("[WaterFx] vaha mesh'i kurulamadı:", em)
		return
	end
	local mesh = em :: EditableMesh
	local N = OCFG.Grid
	local W = N + 1
	-- Su parçası döndürülmüş olabilir (bu haritada kalınlık X ekseninde): dünya eksenindeki boyutlar alınır
	local cf, size = water.CFrame, water.Size
	local ext = Vector3.new(
		math.abs(cf.RightVector.X) * size.X + math.abs(cf.UpVector.X) * size.Y + math.abs(cf.LookVector.X) * size.Z,
		math.abs(cf.RightVector.Y) * size.X + math.abs(cf.UpVector.Y) * size.Y + math.abs(cf.LookVector.Y) * size.Z,
		math.abs(cf.RightVector.Z) * size.X + math.abs(cf.UpVector.Z) * size.Y + math.abs(cf.LookVector.Z) * size.Z
	)
	local sx, sz = ext.X, ext.Z
	-- Silindir vaha için eliptik ızgara dönüşümü (kare köşeler çimene taşmasın; 0.505 kenarı taş çemberin içine gömer)
	local isCylinder = water:IsA("Part") and water.Shape == Enum.PartType.Cylinder
	local rx, rz = sx * 0.505, sz * 0.505
	oasis.Extent = ext
	local ok, err = pcall(function()
		local positions, locals, colors, alphas = {}, {}, {}, {}
		for row = 0, N do
			local v = (row / N) * 2 - 1
			for col = 0, N do
				local u = (col / N) * 2 - 1
				local x, z
				if isCylinder then
					x = u * math.sqrt(math.max(0, 1 - v * v * 0.5)) * rx
					z = v * math.sqrt(math.max(0, 1 - u * u * 0.5)) * rz
				else
					x = u * (sx * 0.5)
					z = v * (sz * 0.5)
				end
				table.insert(positions, Vector3.new(x, 0, z))
				table.insert(locals, { x, z })
				table.insert(colors, OCFG.BaseColor)
				table.insert(alphas, 1)
			end
		end
		local vids = mesh:BatchAdd(Enum.MeshAttribute.Vertex, positions)
		local faces = {}
		local faceVerts = {}
		for row = 0, N - 1 do
			for col = 0, N - 1 do
				local a = row * W + col + 1
				local b, c = a + W, a + 1
				local d = b + 1
				-- ZoneController ile aynı sıra: üstten bakınca önyüz
				local flip = (row + col) % 2 == 0
				local tris = if flip then { { a, b, d }, { a, d, c } } else { { a, b, c }, { c, b, d } }
				for _, t in tris do
					table.insert(faces, { vids[t[1]], vids[t[2]], vids[t[3]] })
					table.insert(faceVerts, t)
				end
			end
		end
		local fids = mesh:BatchAdd(Enum.MeshAttribute.Face, faces)
		local nids = mesh:BatchAdd(Enum.MeshAttribute.Normal, { Vector3.yAxis })
		local cids = mesh:BatchAdd(Enum.MeshAttribute.Color, colors, alphas)
		local nAttr, cAttr = table.create(#fids), table.create(#fids)
		for f in fids do
			local t = faceVerts[f]
			nAttr[f] = { nids[1], nids[1], nids[1] }
			cAttr[f] = { cids[t[1]], cids[t[2]], cids[t[3]] }
		end
		mesh:BatchSetFaceAttributes(fids, nAttr)
		mesh:BatchSetFaceAttributes(fids, cAttr)
		mesh:RemoveUnused()
		local part = AssetService:CreateMeshPartAsync(Content.fromObject(mesh), {
			CollisionFidelity = Enum.CollisionFidelity.Box,
			RenderFidelity = Enum.RenderFidelity.Precise,
		})
		part.CFrame = CFrame.new(water.Position + Vector3.new(0, ext.Y / 2 + OCFG.Lift, 0))
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.CastShadow = false
		part.Material = Enum.Material.SmoothPlastic
		part.Color = Color3.new(1, 1, 1) -- köşe renkleri parça rengiyle çarpılır
		part.Transparency = OCFG.Transparency
		part.Name = "OasisSurface"
		part.Parent = fxFolder
		oasis.Surface = part
		oasis.VertexIds, oasis.ColorIds, oasis.Local = vids, cids, locals
	end)
	if not ok then
		warn("[WaterFx] vaha mesh hatası:", err)
		mesh:Destroy()
		return
	end
	oasis.Mesh = mesh
	oasis.Part = water
	water.Transparency = 1 -- eski düz yüzey gizlenir (WaterArea ve sunucu etkilenmez, sadece istemci görünümü)
	oasis.Ready = true

	local sp = newHolder("OasisSplash")
	local e = Instance.new("ParticleEmitter")
	e.Texture = SOFT_TEXTURE
	e.Color = ColorSequence.new(PCFG.Color)
	e.LightEmission = 0.25
	e.EmissionDirection = Enum.NormalId.Top
	e.Acceleration = Vector3.new(0, -40, 0)
	e.SpreadAngle = Vector2.new(35, 35)
	e.Lifetime = NumberRange.new(0.35, 0.6)
	e.Speed = NumberRange.new(5, 11)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	e.Rate = 0
	e.Parent = sp
	oasis.Splash, oasis.SplashPart = e, sp
end

local function addRipple(worldPos: Vector3, amp: number, splashCount: number)
	local water = oasis.Part
	if not water then
		return
	end
	local rel = worldPos - water.Position
	local list = oasis.Ripples
	if #list >= OCFG.RippleMax then
		table.remove(list, 1)
	end
	table.insert(list, { X = rel.X, Z = rel.Z, Born = os.clock(), Amp = amp })
	if oasis.SplashPart and oasis.Splash then
		oasis.SplashPart.CFrame = CFrame.new(worldPos.X, water.Position.Y + oasis.Extent.Y / 2 + 0.1, worldPos.Z)
		oasis.Splash:Emit(splashCount)
	end
end

local function updateOasisMesh(now: number)
	local mesh = oasis.Mesh :: EditableMesh
	local vids, cids, loc = oasis.VertexIds, oasis.ColorIds, oasis.Local
	local ripples = oasis.Ripples
	for i = #ripples, 1, -1 do
		if now - ripples[i].Born > OCFG.RippleLife then
			table.remove(ripples, i)
		end
	end
	local A = OCFG.WaveHeight
	local t = now * OCFG.WaveSpeed
	local base, shimmer = OCFG.BaseColor, OCFG.ShimmerColor
	local nRip = #ripples
	local rw = OCFG.RippleWidth
	for i = 1, #vids do
		local x, z = loc[i][1], loc[i][2]
		local h = (math.sin(x * 0.33 + t * 1.3) + 0.8 * math.sin(z * 0.41 - t * 1.1 + 1) + 0.5 * math.sin((x + z) * 0.19 + t * 0.7)) / 2.3
		local bright = h * 0.5 + 0.5
		local height = h * A
		for r = 1, nRip do
			local rp = ripples[r]
			local age = now - rp.Born
			local dx, dz = x - rp.X, z - rp.Z
			local d = math.sqrt(dx * dx + dz * dz)
			local off = (d - age * OCFG.RippleSpeed) / rw
			local e = math.exp(-off * off) * (1 - age / OCFG.RippleLife) * rp.Amp
			height += e * OCFG.RippleHeight * math.cos(off * 2.2)
			bright += e * OCFG.RippleBrighten
		end
		mesh:SetPosition(vids[i], Vector3.new(x, height, z))
		mesh:SetColor(cids[i], base:Lerp(shimmer, math.clamp(bright * OCFG.ShimmerAmount, 0, 1)))
	end
end

local function stepPlayersInWater(now: number)
	local water = oasis.Part
	if not water then
		return
	end
	local halfX, halfZ = math.max(oasis.Extent.X / 2 - 1, 1), math.max(oasis.Extent.Z / 2 - 1, 1)
	local isCylinder = water:IsA("Part") and water.Shape == Enum.PartType.Cylinder
	local topY = water.Position.Y + oasis.Extent.Y / 2
	for _, p in Players:GetPlayers() do
		local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
		local st = playersInWater[p]
		if not st then
			st = { Inside = false, Last = -math.huge }
			playersInWater[p] = st
		end
		if root and root:IsA("BasePart") then
			local rel = root.Position - water.Position
			local inHoriz = if isCylinder
				then ((rel.X / halfX) ^ 2 + (rel.Z / halfZ) ^ 2) <= 1
				else (math.abs(rel.X) < halfX and math.abs(rel.Z) < halfZ)
			local inside = inHoriz and root.Position.Y < topY + 4.5
			if inside and not st.Inside then
				addRipple(root.Position, 1, OCFG.EnterSplash)
				st.Last = now
			elseif inside and now - st.Last >= OCFG.RippleInterval then
				local v = root.AssemblyLinearVelocity
				if Vector3.new(v.X, 0, v.Z).Magnitude >= OCFG.RippleMinSpeed then
					addRipple(root.Position, 0.6, OCFG.StepSplash)
					st.Last = now
				end
			end
			st.Inside = inside
		else
			st.Inside = false
		end
	end
end

-- ===================== döngü =====================

local function renderStep(dt: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	dt = math.min(dt, 0.1)
	local t0 = os.clock()
	local now = t0
	for owner in streams do
		if owner.Parent == nil then
			destroyStream(owner)
		end
	end
	for _, p in Players:GetPlayers() do
		stepStream(p, now, dt, camera)
	end
	for _, rig in CollectionService:GetTagged("HeldItemRig") do
		stepStream(rig, now, dt, camera)
	end
	stepImpactPools(now, dt)
	local t1 = os.clock()
	Prof.Pour += t1 - t0

	if oasis.Ready then
		local water = oasis.Part :: Part
		if (water.Position - camera.CFrame.Position).Magnitude <= OCFG.ActiveDistance then
			WaterFxController._acc = (WaterFxController._acc or 0) + dt
			if WaterFxController._acc >= 1 / OCFG.UpdateHz then
				WaterFxController._acc = 0
				stepPlayersInWater(now)
				updateOasisMesh(now)
				Prof.Oasis += os.clock() - t1
			end
		end
	end

	profClock += dt
	if profClock >= 1 then
		local scale = 1 / profClock
		profClock = 0
		if fxFolder:GetAttribute("Profile") == true then
			fxFolder:SetAttribute("Prof_Pour", Prof.Pour * scale)
			fxFolder:SetAttribute("Prof_Oasis", Prof.Oasis * scale)
		end
		Prof.Pour, Prof.Oasis = 0, 0
	end
end

function WaterFxController:Init()
	fxFolder = Instance.new("Folder")
	fxFolder.Name = "WaterFx"
	fxFolder.Parent = workspace

	arcOrigin = newHolder("ArcOrigin")
	arcOrigin.CFrame = CFrame.identity

	buildImpactPools()
end

function WaterFxController:Start()
	Players.PlayerRemoving:Connect(function(p)
		destroyStream(p)
		playersInWater[p] = nil
	end)
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 3, renderStep)
	if OCFG.Enabled then
		task.spawn(buildOasis) -- CreateMeshPartAsync yield eder
	end
end

return WaterFxController
