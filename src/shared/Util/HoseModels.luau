-- HoseModels (G44): hortumun low-poly parçaları (sadece istemci kullanır).
-- BuildNozzle(): elde tutulan nozul. Kap şablonlarıyla aynı düzen: PrimaryPart "Handle" (0.2 stud, orijinde),
-- içinde "Grip" (el) ve "Spout" (su çıkışı) attachment'ları, ön yüz -Z. HeldItemController kap gibi kopyalar.

local HoseConfig = require(script.Parent.Parent:WaitForChild("Config"):WaitForChild("HoseConfig"))

local HoseModels = {}

local BRASS = Color3.fromRGB(205, 160, 70)
local RUBBER = Color3.fromRGB(40, 40, 42)
local UPRIGHT_Z = CFrame.Angles(0, math.rad(90), 0) -- silindir eksenini (X) Z'ye çevirir

local function part(parent: Instance, name: string, shape: Enum.PartType, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = shape
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

function HoseModels.BuildNozzle(): Model
	local model = Instance.new("Model")
	model.Name = "Nozzle"
	local handle = part(model, "Handle", Enum.PartType.Block, Vector3.new(0.2, 0.2, 0.2), CFrame.identity, RUBBER, Enum.Material.SmoothPlastic)
	handle.Transparency = 1
	model.PrimaryPart = handle
	local grip = Instance.new("Attachment")
	grip.Name = "Grip"
	grip.Parent = handle
	-- Tutamak (kauçuk), gövde (pirinç), uç (daralan iki halka)
	part(model, "Sleeve", Enum.PartType.Cylinder, Vector3.new(0.7, 0.32, 0.32), CFrame.new(0, 0, 0.15) * UPRIGHT_Z, RUBBER, Enum.Material.SmoothPlastic)
	part(model, "Hose", Enum.PartType.Cylinder, Vector3.new(0.5, HoseConfig.Visual.Diameter, HoseConfig.Visual.Diameter), CFrame.new(0, 0, 0.7) * UPRIGHT_Z, HoseConfig.Visual.Color, Enum.Material.SmoothPlastic)
	part(model, "Body", Enum.PartType.Cylinder, Vector3.new(0.6, 0.26, 0.26), CFrame.new(0, 0, -0.45) * UPRIGHT_Z, BRASS, Enum.Material.Metal)
	part(model, "Ring", Enum.PartType.Cylinder, Vector3.new(0.12, 0.34, 0.34), CFrame.new(0, 0, -0.2) * UPRIGHT_Z, BRASS, Enum.Material.Metal)
	part(model, "Tip", Enum.PartType.Cylinder, Vector3.new(0.3, 0.18, 0.18), CFrame.new(0, 0, -0.9) * UPRIGHT_Z, BRASS, Enum.Material.Metal)
	local spout = Instance.new("Attachment")
	spout.Name = "Spout"
	spout.Position = Vector3.new(0, 0, -1.08)
	spout.Parent = handle
	return model
end

return HoseModels
