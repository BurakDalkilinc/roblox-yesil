-- StructureFxController (G18, G19): pompa ve fıskiyenin çalışma efektleri (istemci).
-- G19: yapı Workspace/Map/Structures/<Id> modelidir; Working attribute'u bu modeldedir, görünüm alt modeli
-- "Visual" yükseltmede yeniden kurulur. Visual'daki "FxSpout" (pompa) ve "Rotor/Nozzle*" (fıskiye) noktalarına
-- parçacık yayıcıları BİR KEZ eklenir, Working ve kameraya uzaklığa göre açılıp kapatılır. "Rotor" modelleri
-- (pompa çarkı, fıskiye başı) çalışırken SpinSpeed derece/sn döner. Sunucuda efekt nesnesi yoktur.
-- G37: "Mover" attribute'lu gruplar (Rotor, Piston, Swirl) çalışırken tek döngüde BulkMoveTo ile hareket eder ve boşta
-- yavaşça durur. Kanal girişinden ve pompa deposundan damla akar. Sunucunun yazdığı BornAt / UpgradedAt (sn, sunucu
-- saati) yeniyse yapı yerden yükselir (kurulma) ya da küçükten büyür (geliştirme). Kayıt yüklemede ve sonradan giren
-- oyuncuda bu attribute'lar eski olduğu için animasyon yoktur. Kaldırılan yapı için geçici bir kopya batar.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local WaterArc = require(Shared:WaitForChild("Util"):WaitForChild("WaterArc"))
local BuildFx = require(Shared:WaitForChild("Util"):WaitForChild("BuildFx"))
local StructureModels = require(Shared:WaitForChild("Util"):WaitForChild("StructureModels"))
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))
local FCFG = GameConfig.WaterFx
local V = GameConfig.Visuals.Structures

-- Görsel sabitler (denge sayısı değildir)
local NEAR_DISTANCE = V.NearDistance -- kameradan bu kadar yakınsa efekt çalışır (stud)
local NEAR_INTERVAL = 0.25 -- sn; uzaklık kontrol aralığı
local WATER_COLOR = ColorSequence.new(Color3.fromRGB(150, 225, 255), Color3.fromRGB(70, 180, 230))

type Mover = {
	Model: Model,
	Pivot: CFrame,
	Parts: { BasePart },
	Rel: { CFrame }, -- parçanın Hub'a göre konumu
	Spin: number,
	RockAngle: number,
	RockHz: number,
	BobAmp: number,
	BobHz: number,
	Angle: number,
	Phase: number,
}

type Anim = { Kind: string, Start: number, Duration: number, Depth: number?, Highlight: Highlight? }

type Entry = {
	Structure: Model,
	Visual: Model,
	Kind: string,
	Base: CFrame,
	Emitters: { ParticleEmitter },
	Beams: { Beam }, -- G29: kavisli su huzmeleri (Working iken açık)
	Movers: { Mover },
	SwirlParts: { BasePart }, -- kanal: bağlı değilken gizlenen dalga çizgileri
	Slot: number, -- hareket güncellemesi için sıra (yarısı tek, yarısı çift karede güncellenir)
	MoveDt: number, -- son hareket güncellemesinden beri biriken süre
	Cur: number, -- 0..1 hareket hızı (Working iken 1'e, boşta 0'a yumuşakça kayar)
	Near: boolean,
	SwirlShown: boolean?,
	Anim: Anim?,
}

local entries: { [Model]: Entry } = {} -- anahtar: Visual modeli
local structuresFolder: Instance

local function newEmitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Color = WATER_COLOR
	e.Texture = "rbxasset://textures/particles/smoke_main.dds" -- yumuşak damla/sis
	e.LightEmission = 0.15
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	e.Enabled = false
	e.Name = "WorkFx"
	for key, value in props do
		(e :: any)[key] = value
	end
	e.Parent = parent
	return e
end


-- G29: Beam + iki ataşman. Ataşmanlar verilen parçalara bağlanır (dönen Rotor'un parçaları ile birlikte hareket eder).
local function newArcBeam(partA: BasePart, partB: BasePart, p0: Vector3, v0: Vector3, g: number, T: number, width: number): (Beam, Vector3)
	local p1, cf0, cf1, c0, c1 = WaterArc.Solve(p0, v0, g, T)
	local a0, a1 = Instance.new("Attachment"), Instance.new("Attachment")
	a0.CFrame = partA.CFrame:ToObjectSpace(cf0)
	a1.CFrame = partB.CFrame:ToObjectSpace(cf1)
	a0.Name, a1.Name = "ArcA0", "ArcA1"
	a0.Parent, a1.Parent = partA, partB
	local beam = Instance.new("Beam")
	beam.Name = "WorkArc"
	beam.Attachment0, beam.Attachment1 = a0, a1
	beam.CurveSize0, beam.CurveSize1 = c0, c1
	beam.FaceCamera = true
	beam.Segments = 12
	beam.Width0, beam.Width1 = width, width * 0.85
	beam.Color = WATER_COLOR
	beam.LightEmission = 0.25
	beam.Transparency = NumberSequence.new(0.15)
	beam.Enabled = false
	beam.Parent = partA
	return beam, p1
end

-- Düştüğü yerde küçük bir sıçrama yayıcısı (görünmez, çarpışmasız tutamaç parçası).
local function newLandMark(parent: Instance, pos: Vector3, splashRate: number, emitters: { ParticleEmitter }): Part
	local land = Instance.new("Part")
	land.Name = "FxLand"
	land.Size = Vector3.one * 0.2
	land.Transparency = 1
	land.Anchored = true
	land.CanCollide, land.CanQuery, land.CanTouch, land.CastShadow = false, false, false, false
	land.CFrame = CFrame.new(pos)
	land.Parent = parent
	table.insert(emitters, newEmitter(land, {
		Rate = splashRate,
		Lifetime = NumberRange.new(0.3, 0.5),
		Speed = NumberRange.new(4, 9),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, -40, 0),
		SpreadAngle = Vector2.new(40, 40),
		Size = NumberSequence.new(0.5, 0),
	}))
	return land
end

local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude

local function groundBelow(structure: Model, from: Vector3): number
	groundParams.FilterDescendantsInstances = { structure }
	local hit = workspace:Raycast(from, Vector3.new(0, -40, 0), groundParams)
	return if hit then hit.Position.Y + 0.1 else from.Y - 1
end

-- Fıskiye namlusunun hızı: menzili (yarıçap * oran) bulacak şekilde ikiye bölme ile aranır.
local function nozzleSpeed(height: number, elevation: number, range: number, g: number): number
	local lo, hi = 5, 90
	for _ = 1, 24 do
		local v = (lo + hi) / 2
		local T = WaterArc.FallTime(height, v * math.sin(elevation), g)
		if v * math.cos(elevation) * T < range then
			lo = v
		else
			hi = v
		end
	end
	return (lo + hi) / 2
end

-- Hareketli grubun parçalarını ve Hub'a göre konumlarını toplar (BulkMoveTo için).
local function gatherMover(model: Model): Mover?
	local hub = model.PrimaryPart
	if not hub then
		return nil
	end
	local pivot = hub.CFrame
	local parts, rel = {}, {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d ~= hub then -- Hub görünmez, taşımaya gerek yok
			table.insert(parts, d)
			table.insert(rel, pivot:ToObjectSpace(d.CFrame))
		end
	end
	return {
		Model = model,
		Pivot = pivot,
		Parts = parts,
		Rel = rel,
		Spin = (model:GetAttribute("SpinSpeed") :: number?) or 0,
		RockAngle = (model:GetAttribute("RockAngle") :: number?) or 0,
		RockHz = (model:GetAttribute("RockHz") :: number?) or 0,
		BobAmp = (model:GetAttribute("BobAmp") :: number?) or 0,
		BobHz = (model:GetAttribute("BobHz") :: number?) or 0,
		Angle = 0,
		Phase = 0,
	}
end

local lastAnimated: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
local removalInfo: { [Model]: { Kind: string, Base: CFrame, Level: number } } = {}
local sinks: { { Model: Model, Base: CFrame, Start: number, Duration: number, Depth: number } } = {}
local nextSlot = 0
local frameIndex = 0
local startClock = os.clock()
local burstStart, burstCount = 0, 0

local function cameraDistance(pos: Vector3): number
	local camera = workspace.CurrentCamera
	return if camera then (camera.CFrame.Position - pos).Magnitude else math.huge
end

-- Sunucunun yazdığı zaman damgası yeniyse animasyon türünü döner: "Rise" (kurulma) ya da "Morph" (geliştirme).
local function pickAnimation(structure: Model): string?
	local now = workspace:GetServerTimeNow()
	local born, upg = structure:GetAttribute("BornAt"), structure:GetAttribute("UpgradedAt")
	local function fresh(stamp: any): boolean
		return type(stamp) == "number" and now - stamp <= V.FreshWindow and now - stamp >= -2
	end
	local bornFresh, upgFresh = fresh(born), fresh(upg)
	local stamp, kind
	if upgFresh and (not bornFresh or (upg :: number) >= (born :: number)) then
		stamp, kind = upg, "Morph"
	elseif bornFresh then
		stamp, kind = born, "Rise"
	end
	if not kind or lastAnimated[structure] == stamp then
		return nil
	end
	lastAnimated[structure] = stamp :: number
	return kind
end

local function startAnimation(entry: Entry, kind: string)
	local visual = entry.Visual
	visual.WorldPivot = entry.Base
	if kind == "Rise" then
		local depth = visual:GetExtentsSize().Y + 0.6
		visual:PivotTo(entry.Base * CFrame.new(0, -depth, 0))
		entry.Anim = { Kind = "Rise", Start = os.clock(), Duration = V.BuildTime, Depth = depth }
	else
		visual:ScaleTo(V.UpgradeFromScale)
		local hl = Instance.new("Highlight")
		hl.FillColor = Color3.new(1, 1, 1)
		hl.FillTransparency = V.UpgradeGlow
		hl.OutlineTransparency = 1
		hl.DepthMode = Enum.HighlightDepthMode.Occluded
		hl.Parent = visual
		entry.Anim = { Kind = "Morph", Start = os.clock(), Duration = V.UpgradeTime, Highlight = hl }
	end
end

local function updateAnimation(entry: Entry)
	local a = entry.Anim :: Anim
	local t = math.clamp((os.clock() - a.Start) / a.Duration, 0, 1)
	local visual = entry.Visual
	local pos = entry.Base.Position
	if a.Kind == "Rise" then
		visual:PivotTo(entry.Base * CFrame.new(0, -(a.Depth :: number) * (1 - BuildFx.EaseOutCubic(t)), 0))
		if t >= 1 then
			visual:PivotTo(entry.Base)
			entry.Anim = nil
			BuildFx.Dust(pos + Vector3.new(0, 0.4, 0), 3.2, V.BuildDust)
			AudioController.PlayAt("StructureBuild", pos)
		end
	else
		local k = V.UpgradeFromScale + (1 - V.UpgradeFromScale) * BuildFx.EaseOutBack(t)
		visual:ScaleTo(k)
		if a.Highlight then
			a.Highlight.FillTransparency = V.UpgradeGlow + (1 - V.UpgradeGlow) * t
		end
		if t >= 1 then
			visual:ScaleTo(1)
			if a.Highlight then
				a.Highlight:Destroy()
			end
			entry.Anim = nil
			BuildFx.Dust(pos + Vector3.new(0, 0.4, 0), 2.4, math.floor(V.BuildDust * 0.6))
			AudioController.PlayAt("UpgradeShine", pos + Vector3.new(0, 3, 0))
		end
	end
end

local function attach(structure: Model, visual: Instance)
	if not visual:IsA("Model") or visual.Name ~= "Visual" or entries[visual] then
		return
	end
	local kind = structure:GetAttribute("Kind")
	local emitters = {}
	local beams = {}
	local swirlParts: { BasePart } = {}
	if kind == "Pump" then
		local spout = visual:FindFirstChild("FxSpout")
		if spout and spout:IsA("BasePart") then
			local P = FCFG.Pump
			local origin = spout.Position
			local gy = groundBelow(structure, origin)
			local h = math.max(origin.Y - gy, 0.3)
			local T = math.max(math.sqrt(2 * h / P.Gravity), 0.08)
			local flat = Vector3.new(spout.CFrame.LookVector.X, 0, spout.CFrame.LookVector.Z)
			flat = if flat.Magnitude > 0.01 then flat.Unit else Vector3.zAxis
			local v0 = flat * (P.Reach / T)
			local land = newLandMark(visual, Vector3.new(origin.X + v0.X * T, gy, origin.Z + v0.Z * T), P.SplashRate, emitters)
			local beam = newArcBeam(spout, land, origin, v0, P.Gravity, T, P.BeamWidth)
			table.insert(beams, beam)
			table.insert(
				emitters,
				newEmitter(spout, {
					Rate = P.DropRate,
					Lifetime = NumberRange.new(T * 0.9, T),
					Speed = NumberRange.new(v0.Magnitude * 0.97, v0.Magnitude * 1.03),
					EmissionDirection = Enum.NormalId.Front,
					Acceleration = Vector3.new(0, -P.Gravity, 0),
					SpreadAngle = Vector2.new(4, 4),
					Size = NumberSequence.new(0.7, 0.4),
				})
			)
		end
		-- G37: depodan küçük su sıçrar (pompa kolu iner kalkarken)
		local tank = visual:FindFirstChild("FxTank")
		if tank and tank:IsA("BasePart") then
			table.insert(
				emitters,
				newEmitter(tank, {
					Rate = V.TankSplashRate,
					Lifetime = NumberRange.new(0.35, 0.55),
					Speed = NumberRange.new(5, 9),
					EmissionDirection = Enum.NormalId.Top,
					Acceleration = Vector3.new(0, -40, 0),
					SpreadAngle = Vector2.new(22, 22),
					Size = NumberSequence.new(0.45, 0.12),
				})
			)
		end
	elseif kind == "Sprinkler" then
		local rotor = visual:FindFirstChild("Rotor")
		if rotor then
			for _, part in rotor:GetChildren() do
				if part:IsA("BasePart") and string.sub(part.Name, 1, 6) == "Nozzle" then
					local S = FCFG.Fountain
					local radius = structure:GetAttribute("Radius")
					radius = if type(radius) == "number" then radius else 28
					local origin = part.Position
					local look = part.CFrame.LookVector
					local elevation = math.asin(math.clamp(look.Y, 0.2, 0.95))
					local gy = groundBelow(structure, origin)
					local h = math.max(origin.Y - gy, 0.5)
					-- menzil nozzle'dan ölçülür: yarıçap fıskiye merkezinden, nozzle merkezden ~2.4 stud dışarıda
					local reach = math.max(radius * S.LandingFraction - 2.4, 6)
					local speed = nozzleSpeed(h, elevation, reach, S.Gravity)
					local v0 = look.Unit * speed
					local T = WaterArc.FallTime(h, v0.Y, S.Gravity)
					local landPos = origin + Vector3.new(v0.X * T, 0, v0.Z * T)
					local land = newLandMark(rotor, Vector3.new(landPos.X, gy, landPos.Z), S.SplashRate, emitters)
					local beam = newArcBeam(part, land, origin, v0, S.Gravity, T, S.BeamWidth)
					table.insert(beams, beam)
					table.insert(
						emitters,
						newEmitter(part, {
							Rate = S.DropRate,
							Lifetime = NumberRange.new(T * 0.92, T),
							Speed = NumberRange.new(speed * 0.97, speed * 1.03),
							EmissionDirection = Enum.NormalId.Front,
							Acceleration = Vector3.new(0, -S.Gravity, 0),
							SpreadAngle = Vector2.new(3, 3),
							Size = NumberSequence.new(0.8, 0.45),
						})
					)
				end
			end
		end
	elseif kind == "Canal" then
		-- G37: girişten havuza su akar. Dalga çizgileri sadece bağlıyken görünür (kuru havuzda su yok).
		local inlet = visual:FindFirstChild("FxInlet")
		if inlet and inlet:IsA("BasePart") then
			table.insert(
				emitters,
				newEmitter(inlet, {
					Rate = V.InletRate,
					Lifetime = NumberRange.new(0.45, 0.65),
					Speed = NumberRange.new(2.5, 4.5),
					EmissionDirection = Enum.NormalId.Front,
					Acceleration = Vector3.new(0, -32, 0),
					SpreadAngle = Vector2.new(7, 7),
					Size = NumberSequence.new(0.55, 0.3),
				})
			)
		end
		local swirl = visual:FindFirstChild("Swirl")
		if swirl then
			for _, d in swirl:GetDescendants() do
				if d:IsA("BasePart") and d.Name ~= "Hub" then
					table.insert(swirlParts, d)
				end
			end
		end
	elseif kind == "Faucet" then
		-- Boruya bağlı musluk: ağızdan alt tekneye canlı su akışı
		local spout = visual:FindFirstChild("FxSpout")
		if spout and spout:IsA("BasePart") then
			table.insert(
				emitters,
				newEmitter(spout, {
					Rate = math.max(12, math.floor((V.InletRate or 14) * 0.9)),
					Lifetime = NumberRange.new(0.28, 0.42),
					Speed = NumberRange.new(3.5, 5.2),
					EmissionDirection = Enum.NormalId.Bottom,
					Acceleration = Vector3.new(0, -28, 0),
					SpreadAngle = Vector2.new(4, 4),
					Size = NumberSequence.new(0.28, 0.18),
				})
			)
		end
	else
		return
	end
	-- G37: hareketli gruplar (Rotor, Piston, Swirl) emitter'lar kurulduktan sonra toplanır (Rotor'daki FxLand dahil olsun)
	local movers: { Mover } = {}
	for _, child in visual:GetChildren() do
		if child:IsA("Model") and child:GetAttribute("Mover") then
			local mover = gatherMover(child)
			if mover then
				table.insert(movers, mover)
			end
		end
	end
	local anchor = structure.PrimaryPart
	local base = if anchor then anchor.CFrame * CFrame.new(0, -0.5, 0) else (visual :: Model):GetPivot()
	nextSlot += 1
	local entry: Entry = {
		Structure = structure,
		Visual = visual,
		Kind = kind :: string,
		Base = base,
		Emitters = emitters,
		Beams = beams,
		Movers = movers,
		SwirlParts = swirlParts,
		Slot = nextSlot,
		MoveDt = 0,
		Cur = 0,
		Near = false,
		SwirlShown = nil,
		Anim = nil,
	}
	entries[visual] = entry
	removalInfo[structure] = { Kind = kind :: string, Base = base, Level = (structure:GetAttribute("Level") :: number?) or 1 }
	-- Kurulma / geliştirme animasyonu: sadece yeni (sunucu zaman damgası) ve yakındaysa
	if V.Enabled and cameraDistance(base.Position) <= NEAR_DISTANCE then
		local anim = pickAnimation(structure)
		if anim then
			startAnimation(entry, anim)
		end
	end
end

local function watchStructure(structure: Instance)
	if not structure:IsA("Model") then
		return
	end
	local visual = structure:FindFirstChild("Visual")
	if visual then
		attach(structure, visual)
	end
	structure.ChildAdded:Connect(function(child)
		attach(structure, child)
	end)
	structure.ChildRemoved:Connect(function(child)
		entries[child :: Model] = nil
	end)
end

-- Kaldırılan yapı: yerinde geçici bir kopya batar, toz ve ses. Toplu silinmede (çöl yüklenirken) animasyon yok.
local function playRemoval(model: Instance)
	local info = removalInfo[model :: Model]
	removalInfo[model :: Model] = nil
	if not info or not V.Enabled or os.clock() - startClock < 8 then
		return
	end
	local now = os.clock()
	if now - burstStart > 0.5 then
		burstStart, burstCount = now, 0
	end
	burstCount += 1
	if burstCount > 4 or cameraDistance(info.Base.Position) > NEAR_DISTANCE then
		return
	end
	local ghost = Instance.new("Model")
	ghost.Name = "RemovedStructure"
	StructureModels.Build(info.Kind, ghost, info.Base, info.Level)
	ghost.WorldPivot = info.Base
	ghost.Parent = workspace
	table.insert(sinks, { Model = ghost, Base = info.Base, Start = now, Duration = V.RemoveTime, Depth = ghost:GetExtentsSize().Y + 0.6 })
	local pos = info.Base.Position
	BuildFx.Dust(pos + Vector3.new(0, 0.4, 0), 3, math.floor(V.BuildDust * 0.7))
	AudioController.PlayAt("StructureRemove", pos)
end

local StructureFxController = {}

function StructureFxController:Init()
	structuresFolder = workspace:WaitForChild("Map"):WaitForChild("Structures")
end

-- Hareket güncelleme aralığı (kare): yakında MovePeriodNear, uzakta MovePeriodFar, MoveDistance'tan uzakta hiç (0). Uzaktaki yapı küçük görünür.
local function movePeriod(entry: Entry, camera: Camera?): number
	local anchor = entry.Structure.PrimaryPart
	if not camera or not anchor then
		return 0
	end
	local d = (anchor.Position - camera.CFrame.Position).Magnitude
	return if d <= V.MoveNearDistance then V.MovePeriodNear elseif d <= V.MoveDistance then V.MovePeriodFar else 0
end

local bulkParts: { BasePart } = {}
local bulkCFs: { CFrame } = {}

function StructureFxController:Start()
	for _, structure in structuresFolder:GetChildren() do
		watchStructure(structure)
	end
	structuresFolder.ChildAdded:Connect(watchStructure)
	structuresFolder.ChildRemoved:Connect(playRemoval)

	local sinceNear = NEAR_INTERVAL
	local ease = V.Ease
	-- Teşhis: workspace.Map.Structures'a Profile = true yazılınca kare başına ortalama ms "Prof_Fx" olarak yayınlanır.
	local profTotal, profFrames, profBulk = 0, 0, 0
	RunService.Heartbeat:Connect(function(dt)
		local profiling = structuresFolder:GetAttribute("Profile") == true
		local clock0 = if profiling then os.clock() else 0
		local camera = workspace.CurrentCamera
		sinceNear += dt
		local checkNear = sinceNear >= NEAR_INTERVAL
		if checkNear then
			sinceNear = 0
		end
		local n = 0 -- BulkMoveTo için toplanan parça sayısı
		frameIndex += 1
		for visual, entry in entries do
			if not visual.Parent or not entry.Structure.Parent then
				entries[visual] = nil
				continue
			end
			if checkNear and camera then
				local anchor = entry.Structure.PrimaryPart
				entry.Near = anchor ~= nil and (anchor.Position - camera.CFrame.Position).Magnitude <= NEAR_DISTANCE
			end
			if entry.Anim then
				updateAnimation(entry)
			end
			local working = entry.Structure:GetAttribute("Working") == true
			local active = entry.Near and working and entry.Anim == nil
			for _, emitter in entry.Emitters do
				if emitter.Enabled ~= active then
					emitter.Enabled = active
				end
			end
			for _, beam in entry.Beams do
				if beam.Enabled ~= active then
					beam.Enabled = active
				end
			end
			if #entry.SwirlParts > 0 and entry.SwirlShown ~= working then
				entry.SwirlShown = working
				for _, part in entry.SwirlParts do
					part.Transparency = if working then 0.55 else 1
				end
			end
			-- Hareketli gruplar: hız hedefe yumuşakça kayar (başlarken hızlanır, boşta yavaşça durur).
			-- Maliyet için her yapı birkaç karede bir güncellenir (sıra Slot'a göre), süre birikir. Sadece MoveDistance içinde.
			if entry.Near and entry.Anim == nil and #entry.Movers > 0 then
				entry.MoveDt += dt
				local period = if entry.Cur > 0 or active then movePeriod(entry, camera) else 0
				if period > 0 and (frameIndex + entry.Slot) % period == 0 then
					local mdt = entry.MoveDt
					entry.MoveDt = 0
					local target = if active then 1 else 0
					local cur = entry.Cur + (target - entry.Cur) * math.min(1, mdt * ease)
					if target == 0 and cur < 0.01 then
						cur = 0
					end
					entry.Cur = cur
					for _, mover in entry.Movers do
						mover.Angle = (mover.Angle + mover.Spin * cur * mdt) % 360
						mover.Phase = (mover.Phase + math.pi * 2 * math.max(mover.RockHz, mover.BobHz) * mdt) % (math.pi * 2)
						local wave = math.sin(mover.Phase) * cur
						local pivot = mover.Pivot * CFrame.new(0, mover.BobAmp * wave, 0) * CFrame.Angles(0, math.rad(mover.Angle + mover.RockAngle * wave), 0)
						local parts, rel = mover.Parts, mover.Rel
						for i = 1, #parts do
							n += 1
							bulkParts[n] = parts[i]
							bulkCFs[n] = pivot * rel[i]
						end
					end
				end
			end
		end
		if n > 0 then
			for i = #bulkParts, n + 1, -1 do
				bulkParts[i] = nil :: any
				bulkCFs[i] = nil :: any
			end
			local bulk0 = if profiling then os.clock() else 0
			workspace:BulkMoveTo(bulkParts, bulkCFs, Enum.BulkMoveMode.FireCFrameChanged)
			if profiling then
				profBulk += os.clock() - bulk0
			end
		end
		-- Batan (kaldırılan) kopyalar
		for i = #sinks, 1, -1 do
			local sink = sinks[i]
			local t = math.clamp((os.clock() - sink.Start) / sink.Duration, 0, 1)
			if t >= 1 or not sink.Model.Parent then
				sink.Model:Destroy()
				table.remove(sinks, i)
			else
				sink.Model:PivotTo(sink.Base * CFrame.new(0, -sink.Depth * t * t, 0))
			end
		end
		if profiling then
			profTotal += os.clock() - clock0
			profFrames += 1
			if profFrames >= 60 then
				structuresFolder:SetAttribute("Prof_Fx", profTotal / profFrames * 1000)
				structuresFolder:SetAttribute("Prof_FxBulk", profBulk / profFrames * 1000)
				profTotal, profFrames, profBulk = 0, 0, 0
			end
		end
	end)
end

return StructureFxController
