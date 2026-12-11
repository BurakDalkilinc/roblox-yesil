-- StructureFxController (G18, G19): pompa ve fıskiyenin çalışma efektleri (istemci).
-- G19: yapı Workspace/Map/Structures/<Id> modelidir; Working attribute'u bu modeldedir, görünüm alt modeli
-- "Visual" yükseltmede yeniden kurulur. Visual'daki "FxSpout" (pompa) ve "Rotor/Nozzle*" (fıskiye) noktalarına
-- parçacık yayıcıları BİR KEZ eklenir, Working ve kameraya uzaklığa göre açılıp kapatılır. "Rotor" modelleri
-- (pompa çarkı, fıskiye başı) çalışırken SpinSpeed derece/sn döner. Sunucuda efekt nesnesi yoktur.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local WaterArc = require(Shared:WaitForChild("Util"):WaitForChild("WaterArc"))
local FCFG = GameConfig.WaterFx

-- Görsel sabitler (denge sayısı değildir)
local NEAR_DISTANCE = 220 -- kameradan bu kadar yakınsa efekt çalışır (stud)
local NEAR_INTERVAL = 0.25 -- sn; uzaklık kontrol aralığı
local WATER_COLOR = ColorSequence.new(Color3.fromRGB(150, 225, 255), Color3.fromRGB(70, 180, 230))

type Entry = {
	Structure: Model,
	Visual: Model,
	Emitters: { ParticleEmitter },
	Beams: { Beam }, -- G29: kavisli su huzmeleri (Working iken açık)
	Rotor: Model?,
	RotorPivot: CFrame?,
	Angle: number,
	Near: boolean,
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

local function attach(structure: Model, visual: Instance)
	if not visual:IsA("Model") or visual.Name ~= "Visual" or entries[visual] then
		return
	end
	local kind = structure:GetAttribute("Kind")
	local emitters = {}
	local beams = {}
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
	else
		return
	end
	local rotor = visual:FindFirstChild("Rotor")
	entries[visual] = {
		Structure = structure,
		Visual = visual,
		Emitters = emitters,
		Beams = beams,
		Rotor = if rotor and rotor:IsA("Model") then rotor else nil,
		RotorPivot = if rotor and rotor:IsA("Model") then rotor:GetPivot() else nil,
		Angle = 0,
		Near = false,
	}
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

local StructureFxController = {}

function StructureFxController:Init()
	structuresFolder = workspace:WaitForChild("Map"):WaitForChild("Structures")
end

function StructureFxController:Start()
	for _, structure in structuresFolder:GetChildren() do
		watchStructure(structure)
	end
	structuresFolder.ChildAdded:Connect(watchStructure)

	local sinceNear = NEAR_INTERVAL
	RunService.Heartbeat:Connect(function(dt)
		local camera = workspace.CurrentCamera
		sinceNear += dt
		local checkNear = sinceNear >= NEAR_INTERVAL
		if checkNear then
			sinceNear = 0
		end
		for visual, entry in entries do
			if not visual.Parent or not entry.Structure.Parent then
				entries[visual] = nil
				continue
			end
			if checkNear and camera then
				local anchor = entry.Structure.PrimaryPart
				entry.Near = anchor ~= nil and (anchor.Position - camera.CFrame.Position).Magnitude <= NEAR_DISTANCE
			end
			local active = entry.Near and entry.Structure:GetAttribute("Working") == true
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
			local rotor, pivot = entry.Rotor, entry.RotorPivot
			if active and rotor and pivot then
				entry.Angle = (entry.Angle + (rotor:GetAttribute("SpinSpeed") or 60) * dt) % 360
				rotor:PivotTo(pivot * CFrame.Angles(0, math.rad(entry.Angle), 0))
			end
		end
	end)
end

return StructureFxController
