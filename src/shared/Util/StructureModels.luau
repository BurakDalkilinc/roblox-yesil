-- StructureModels (G18, G19): yapıların low-poly modelleri. G18'de StructureService'teydi; G19'da sunucu
-- (gerçek model) ve istemci (yerleştirme hayaleti) aynı modeli kursun diye buraya taşındı.
-- Build(kind, parent, base, level): parent'a parçaları ekler. base: zeminde, yapının ön yüzü (-Z) yönünde CFrame.
-- Pompa "FxSpout" noktası ve "Rotor" modeli, fıskiye "Rotor/Nozzle*" kurar; efektleri istemci ekler
-- (StructureFxController). Parçalar çarpışmasız ve sorgulanamaz.

local StructuresConfig = require(script.Parent.Parent:WaitForChild("Config"):WaitForChild("StructuresConfig"))

local StructureModels = {}

local function newPart(parent: Instance, name: string, shape: Enum.PartType, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?)
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = shape
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- Görünmez efekt noktası: istemci buraya parçacık ekler (sunucu efekt nesnesi oluşturmaz).
local function newFxPoint(parent: Instance, name: string, cf: CFrame): Part
	local p = newPart(parent, name, Enum.PartType.Block, Vector3.new(0.2, 0.2, 0.2), cf, Color3.new(1, 1, 1))
	p.Transparency = 1
	p.CastShadow = false
	return p
end

-- Dönen grup: Hub'ın yerel Y ekseni etrafında (istemci, Working iken) SpinSpeed derece/sn döner.
local function newRotor(parent: Instance, name: string, hubCF: CFrame, spinSpeed: number): Model
	local rotor = Instance.new("Model")
	rotor.Name = name
	local hub = newPart(rotor, "Hub", Enum.PartType.Block, Vector3.new(0.2, 0.2, 0.2), hubCF, Color3.new(1, 1, 1))
	hub.Transparency = 1
	hub.CastShadow = false
	rotor.PrimaryPart = hub
	rotor:SetAttribute("SpinSpeed", spinSpeed)
	rotor.Parent = parent
	return rotor
end

local UPRIGHT = CFrame.Angles(0, 0, math.rad(90)) -- silindir eksenini dikey yapar
local STONE = Color3.fromRGB(150, 140, 125)
local WOOD = Color3.fromRGB(139, 94, 60)
local METAL = Color3.fromRGB(95, 110, 125)
local WATER = Color3.fromRGB(70, 190, 225)

-- s: boyut çarpanı. flag: seviye rengi.
local builders = {
	Pump = function(m: Instance, base: CFrame, s: number, flag: Color3)
		-- Taş kaide, ahşap su deposu, yandan su çarkı (çalışırken döner), -Z'ye uzanan borunun ucunda su akar.
		newPart(m, "Base", Enum.PartType.Block, Vector3.new(4.6, 0.6, 4.6) * s, base * CFrame.new(0, 0.3 * s, 0), STONE)
		newPart(m, "Tank", Enum.PartType.Cylinder, Vector3.new(2.6, 3.2, 3.2) * s, base * CFrame.new(-0.4 * s, 2.2 * s, 0.4 * s) * UPRIGHT, WOOD)
		newPart(m, "TankBand", Enum.PartType.Cylinder, Vector3.new(0.4, 3.4, 3.4) * s, base * CFrame.new(-0.4 * s, 2.7 * s, 0.4 * s) * UPRIGHT, METAL, Enum.Material.Metal)
		newPart(m, "TankCap", Enum.PartType.Cylinder, Vector3.new(0.3, 2.6, 2.6) * s, base * CFrame.new(-0.4 * s, 3.9 * s, 0.4 * s) * UPRIGHT, WATER, Enum.Material.Glass)
		newPart(m, "Pipe", Enum.PartType.Block, Vector3.new(0.6, 0.6, 2.6) * s, base * CFrame.new(-0.4 * s, 1.1 * s, -1.6 * s), METAL, Enum.Material.Metal)
		newPart(m, "Spout", Enum.PartType.Block, Vector3.new(0.9, 0.3, 0.9) * s, base * CFrame.new(-0.4 * s, 0.9 * s, -3 * s), METAL, Enum.Material.Metal)
		newPart(m, "Puddle", Enum.PartType.Cylinder, Vector3.new(0.12, 2.2, 2.2) * s, base * CFrame.new(-0.4 * s, 0.66 * s, -3 * s) * UPRIGHT, WATER, Enum.Material.Glass).Transparency = 0.25
		newPart(m, "Post", Enum.PartType.Block, Vector3.new(0.3, 4.6, 0.3) * s, base * CFrame.new(1.7 * s, 2.9 * s, 1.7 * s), WOOD)
		newPart(m, "Flag", Enum.PartType.Block, Vector3.new(1.1, 0.7, 0.1) * s, base * CFrame.new(2.25 * s, 4.9 * s, 1.7 * s), flag)
		local rotor = newRotor(m, "Rotor", base * CFrame.new(2.2 * s, 2.2 * s, 0) * CFrame.Angles(0, 0, math.rad(90)), 70)
		newPart(rotor, "Wheel", Enum.PartType.Cylinder, Vector3.new(0.3, 3.4, 3.4) * s, base * CFrame.new(2.2 * s, 2.2 * s, 0), WOOD)
		newPart(rotor, "Axle", Enum.PartType.Cylinder, Vector3.new(0.9, 0.6, 0.6) * s, base * CFrame.new(2.2 * s, 2.2 * s, 0), METAL, Enum.Material.Metal)
		for k = 0, 5 do
			local a = CFrame.Angles(math.rad(60 * k), 0, 0)
			newPart(rotor, "Paddle" .. k, Enum.PartType.Block, Vector3.new(0.35, 1, 1.1) * s, base * CFrame.new(2.2 * s, 2.2 * s, 0) * a * CFrame.new(0, 1.75 * s, 0), WATER, Enum.Material.Glass)
		end
		newFxPoint(m, "FxSpout", base * CFrame.new(-0.4 * s, 0.85 * s, -3 * s))
	end,
	Sprinkler = function(m: Instance, base: CFrame, s: number, flag: Color3)
		-- Geniş taş kaide, ince direk, dönen dört kollu baş. Namlular dışa ve yukarı bakar.
		newPart(m, "Base", Enum.PartType.Cylinder, Vector3.new(0.6, 3.6, 3.6) * s, base * CFrame.new(0, 0.3 * s, 0) * UPRIGHT, STONE)
		newPart(m, "BaseTop", Enum.PartType.Cylinder, Vector3.new(0.4, 2.4, 2.4) * s, base * CFrame.new(0, 0.8 * s, 0) * UPRIGHT, WATER, Enum.Material.Glass)
		newPart(m, "Pole", Enum.PartType.Cylinder, Vector3.new(3.4, 0.5, 0.5) * s, base * CFrame.new(0, 2.5 * s, 0) * UPRIGHT, METAL, Enum.Material.Metal)
		newPart(m, "Collar", Enum.PartType.Cylinder, Vector3.new(0.5, 1.2, 1.2) * s, base * CFrame.new(0, 1.2 * s, 0) * UPRIGHT, flag)
		local top = base * CFrame.new(0, 4.5 * s, 0)
		local rotor = newRotor(m, "Rotor", top, 90)
		newPart(rotor, "Head", Enum.PartType.Cylinder, Vector3.new(0.7, 1.6, 1.6) * s, top * UPRIGHT, flag)
		for k = 1, 4 do
			local yaw = top * CFrame.Angles(0, math.rad(90 * k), 0)
			newPart(rotor, "Arm" .. k, Enum.PartType.Block, Vector3.new(0.3, 0.3, 2) * s, yaw * CFrame.new(0, 0, -1.3 * s), METAL, Enum.Material.Metal)
			newPart(rotor, "Nozzle" .. k, Enum.PartType.Ball, Vector3.new(0.6, 0.6, 0.6) * s, yaw * CFrame.new(0, 0, -2.4 * s) * CFrame.Angles(math.rad(35), 0, 0), WATER, Enum.Material.Glass)
		end
	end,
	Canal = function(m: Instance, base: CFrame, s: number, flag: Color3)
		-- G21: dolum havuzu. Taş kenarlı sekizgen havuz, ortada su yüzeyi. Bağlı değilken sunucu "Water"ı gizler (kuru havuz).
		-- "FillArea": görünmez, çarpışmasız dolum alanı (oyuncunun gövdesi girer). Sunucu WaterService bunu kullanır.
		newPart(m, "Bed", Enum.PartType.Cylinder, Vector3.new(0.3, 7.4, 7.4) * s, base * CFrame.new(0, 0.15 * s, 0) * UPRIGHT, Color3.fromRGB(190, 165, 120))
		for k = 0, 7 do
			local a = CFrame.Angles(0, math.rad(45 * k), 0)
			newPart(m, "Wall" .. k, Enum.PartType.Block, Vector3.new(3.0, 0.9, 0.6) * s, base * a * CFrame.new(0, 0.45 * s, -3.3 * s), STONE)
		end
		newPart(m, "Water", Enum.PartType.Cylinder, Vector3.new(0.15, 6, 6) * s, base * CFrame.new(0, 0.5 * s, 0) * UPRIGHT, WATER, Enum.Material.Glass).Transparency = 0.2
		local fill = newPart(m, "FillArea", Enum.PartType.Block, Vector3.new(6, 3.4, 6) * s, base * CFrame.new(0, 1.7 * s, 0), WATER)
		fill.Transparency = 1
		fill.CastShadow = false
		newPart(m, "Post", Enum.PartType.Block, Vector3.new(0.4, 2.4, 0.4) * s, base * CFrame.new(3.6 * s, 1.2 * s, 3.6 * s), WOOD)
		newPart(m, "Flag", Enum.PartType.Block, Vector3.new(0.9, 0.6, 0.1) * s, base * CFrame.new(4.1 * s, 2.2 * s, 3.6 * s), flag)
	end,
}

-- Türün modelini parent'a kurar. Bilinmeyen tür: false.
function StructureModels.Build(kind: string, parent: Instance, base: CFrame, level: number): boolean
	local build = builders[kind]
	if not build then
		return false
	end
	local visual = StructuresConfig.Visual
	local lv = math.max(level, 1)
	local s = 1 + visual.LevelScaleStep * (lv - 1)
	local flag = visual.LevelColors[math.clamp(lv, 1, #visual.LevelColors)]
	build(parent, base, s, flag)
	return true
end

-- Boru parçası (G20): tek silindir "Body" + iki uçta küçük bağlantı halkası ("JointA", "JointB").
-- Yoksa kurar, varsa yerini günceller (hayalet her karede çağırır). Parçalar çarpışmasız, sorgusuz.
function StructureModels.SetPipe(parent: Instance, ax: number, az: number, bx: number, bz: number, color: Color3)
	local P = StructuresConfig.Pipe
	local a = Vector3.new(ax, P.Height, az)
	local b = Vector3.new(bx, P.Height, bz)
	local len = math.max((b - a).Magnitude, 0.05)
	local mid = (a + b) / 2
	-- Silindirin ekseni X: CFrame.lookAt -Z'yi hatta çevirir, 90° Y dönüşüyle X hatta gelir.
	local cf = (if (b - a).Magnitude > 1e-3 then CFrame.lookAt(mid, b) else CFrame.new(mid)) * CFrame.Angles(0, math.rad(90), 0)
	local body = parent:FindFirstChild("Body") :: Part?
	if not body then
		body = newPart(parent, "Body", Enum.PartType.Cylinder, Vector3.one, CFrame.identity, color, Enum.Material.SmoothPlastic)
		;(body :: Part).CastShadow = false
	end
	local bodyPart = body :: Part
	bodyPart.Size = Vector3.new(len, P.Diameter, P.Diameter)
	bodyPart.CFrame = cf
	bodyPart.Color = color
	for _, item in { { "JointA", a }, { "JointB", b } } do
		local joint = parent:FindFirstChild(item[1]) :: Part?
		if not joint then
			joint = newPart(parent, item[1], Enum.PartType.Cylinder, Vector3.one, CFrame.identity, P.JointColor, Enum.Material.Metal)
			;(joint :: Part).CastShadow = false
		end
		local jointPart = joint :: Part
		jointPart.Size = Vector3.new(0.5, P.Diameter * 1.35, P.Diameter * 1.35)
		jointPart.CFrame = CFrame.new(item[2]) * cf.Rotation
	end
end

-- Sulama dairesi önizlemesi: zeminde ince yarı saydam disk (zemin mesh'ine yazmaz, G18b kuralı).
function StructureModels.NewAreaDisk(parent: Instance, radius: number): Part
	local disk = newPart(parent, "AreaPreview", Enum.PartType.Cylinder, Vector3.new(0.08, radius * 2, radius * 2), CFrame.new(), StructuresConfig.Visual.AreaColor, Enum.Material.SmoothPlastic)
	disk.Transparency = 0.65
	disk.CastShadow = false
	return disk
end

-- Diski (x, z) üstüne, bölge yüzeyinin biraz üstüne koyar.
function StructureModels.PlaceAreaDisk(disk: BasePart, x: number, z: number, radius: number, lift: number)
	disk.Size = Vector3.new(0.08, radius * 2, radius * 2)
	disk.CFrame = CFrame.new(x, lift, z) * UPRIGHT
end

return StructureModels
