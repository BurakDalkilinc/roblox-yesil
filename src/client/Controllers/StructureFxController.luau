-- StructureFxController (G18, G19): pompa ve fıskiyenin çalışma efektleri (istemci).
-- G19: yapı Workspace/Map/Structures/<Id> modelidir; Working attribute'u bu modeldedir, görünüm alt modeli
-- "Visual" yükseltmede yeniden kurulur. Visual'daki "FxSpout" (pompa) ve "Rotor/Nozzle*" (fıskiye) noktalarına
-- parçacık yayıcıları BİR KEZ eklenir, Working ve kameraya uzaklığa göre açılıp kapatılır. "Rotor" modelleri
-- (pompa çarkı, fıskiye başı) çalışırken SpinSpeed derece/sn döner. Sunucuda efekt nesnesi yoktur.

local RunService = game:GetService("RunService")

-- Görsel sabitler (denge sayısı değildir)
local NEAR_DISTANCE = 220 -- kameradan bu kadar yakınsa efekt çalışır (stud)
local NEAR_INTERVAL = 0.25 -- sn; uzaklık kontrol aralığı
local WATER_COLOR = ColorSequence.new(Color3.fromRGB(150, 225, 255), Color3.fromRGB(70, 180, 230))

type Entry = {
	Structure: Model,
	Visual: Model,
	Emitters: { ParticleEmitter },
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

local function attach(structure: Model, visual: Instance)
	if not visual:IsA("Model") or visual.Name ~= "Visual" or entries[visual] then
		return
	end
	local kind = structure:GetAttribute("Kind")
	local emitters = {}
	if kind == "Pump" then
		local spout = visual:FindFirstChild("FxSpout")
		if spout then
			table.insert(
				emitters,
				newEmitter(spout, {
					Rate = 28,
					Lifetime = NumberRange.new(0.5, 0.7),
					Speed = NumberRange.new(1, 2),
					EmissionDirection = Enum.NormalId.Bottom,
					Acceleration = Vector3.new(0, -22, 0),
					SpreadAngle = Vector2.new(6, 6),
					Size = NumberSequence.new(0.9, 0.5),
				})
			)
		end
	elseif kind == "Sprinkler" then
		local rotor = visual:FindFirstChild("Rotor")
		if rotor then
			for _, part in rotor:GetChildren() do
				if part:IsA("BasePart") and string.sub(part.Name, 1, 6) == "Nozzle" then
					table.insert(
						emitters,
						newEmitter(part, {
							Rate = 28,
							Lifetime = NumberRange.new(1.5, 1.9),
							Speed = NumberRange.new(28, 33),
							EmissionDirection = Enum.NormalId.Front,
							Acceleration = Vector3.new(0, -30, 0),
							SpreadAngle = Vector2.new(5, 5),
							Size = NumberSequence.new(0.9, 0.5),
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
			local rotor, pivot = entry.Rotor, entry.RotorPivot
			if active and rotor and pivot then
				entry.Angle = (entry.Angle + (rotor:GetAttribute("SpinSpeed") or 60) * dt) % 360
				rotor:PivotTo(pivot * CFrame.Angles(0, math.rad(entry.Angle), 0))
			end
		end
	end)
end

return StructureFxController
