-- ZoneService (G04, G10, G39): bölge tespiti, hücre bazlı su dağıtımı (fırça), tamamlanma, bonus, bitkiler.
-- Hücre durumu sunucudadır; istemciye bölge attribute'larıyla (Cells1..K, PourPoint) yayınlanır,
-- renkler istemcide çizilir (ZoneController).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local DroneConfig = require(Shared:WaitForChild("Config"):WaitForChild("DroneConfig"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local CellCodec = require(Shared:WaitForChild("Util"):WaitForChild("CellCodec"))
local Notify = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Notify") :: RemoteEvent

local ZoneService = {}
ZoneService.ZoneCompleted = Signal.new() -- (zone: Model, zoneId: number)

local DataService
local SessionService
local zonesFolder: Folder? = nil

local function getZonesFolder()
	if zonesFolder and zonesFolder.Parent then
		return zonesFolder
	end
	local map = workspace:FindFirstChild("Map")
	zonesFolder = map and map:FindFirstChild("Zones") :: Folder?
	return zonesFolder
end

function ZoneService:GetZoneById(id: number): Model?
	local folder = getZonesFolder()
	if not folder then
		return nil
	end
	for _, zone in folder:GetChildren() do
		if zone:IsA("Model") and zone:GetAttribute("ZoneId") == id then
			return zone
		end
	end
	return nil
end

-- Bitkiler -------------------------------------------------------------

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

local function newWedge(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?)
	local w = Instance.new("WedgePart")
	w.Name = name
	w.Size = size
	w.CFrame = cf
	w.Color = color
	w.Material = material or Enum.Material.SmoothPlastic
	w.Anchored = true
	w.CanCollide = false
	w.CanTouch = false
	w.CanQuery = false
	w.TopSurface = Enum.SurfaceType.Smooth
	w.BottomSurface = Enum.SurfaceType.Smooth
	w.Parent = parent
	return w
end

local function pick(rng: Random, list: { Color3 }): Color3
	return list[rng:NextInteger(1, #list)]
end

local function shadeColor(color: Color3, factor: number): Color3
	return Color3.new(
		math.clamp(color.R * factor, 0, 1),
		math.clamp(color.G * factor, 0, 1),
		math.clamp(color.B * factor, 0, 1)
	)
end

-- G33: tohumlu hafif renk sapması (aynı tür bitkiler doğal çeşitlilik gösterir)
local function tint(rng: Random, color: Color3): Color3
	local k = GameConfig.Visuals.PlantTint
	return Color3.new(
		math.clamp(color.R * (1 + rng:NextNumber(-k, k)), 0, 1),
		math.clamp(color.G * (1 + rng:NextNumber(-k, k)), 0, 1),
		math.clamp(color.B * (1 + rng:NextNumber(-k, k)), 0, 1)
	)
end

-- Silindirin ekseni X'tedir; dikey durması için Z etrafında 90 derece döndürülür.
local UPRIGHT = CFrame.Angles(0, 0, math.rad(90))

-- Ağaç / Meyve Ağacı: köklü ahşap gövde, dallar ve güneş-gölge tonlu çok katmanlı low-poly taç (veya 3 kademeli çam)
local function buildTree(parent: Instance, rng: Random, pos: Vector3, s: number, fruit: boolean?)
	local model = Instance.new("Model")
	model.Name = if fruit then "FruitTree" else "Tree"
	local h = rng:NextNumber(5.2, 7.6) * s
	local bark = tint(rng, GameConfig.TrunkColor)
	local barkDark = tint(rng, GameConfig.Visuals.TrunkBarkDark)
	local yaw0 = rng:NextNumber(0, math.pi * 2)
	local leanX = math.rad(rng:NextNumber(-4, 4))
	local leanZ = math.rad(rng:NextNumber(-4, 4))
	local trunkCF = CFrame.new(pos) * CFrame.Angles(0, yaw0, 0) * CFrame.Angles(leanX, 0, leanZ)

	-- Kök yaka (zemine sağlam oturur, havada kalmaz)
	local rootCollar = newPart(model, "RootCollar", Enum.PartType.Cylinder, Vector3.new(1.1 * s, 1.55 * s, 1.55 * s), trunkCF * CFrame.new(0, 0.35 * s, 0) * UPRIGHT, barkDark, Enum.Material.Wood)
	rootCollar.CanCollide = true
	local trunk = newPart(model, "Trunk", Enum.PartType.Cylinder, Vector3.new(h, 1.05 * s, 1.05 * s), trunkCF * CFrame.new(0, h / 2, 0) * UPRIGHT, bark, Enum.Material.Wood)
	trunk.CanCollide = true
	local topCF = trunkCF * CFrame.new(0, h, 0)

	local leaf = tint(rng, pick(rng, GameConfig.LeafColors))
	local leafDeep = shadeColor(leaf, 0.82)
	local leafBright = shadeColor(leaf, 1.15)

	if fruit or rng:NextInteger(1, 3) ~= 1 then
		-- Geniş yapraklı / meyve ağacı: 2 dal + 4 loblu katmanlı low-poly taç
		local d = rng:NextNumber(4.4, 5.8) * s
		for b = 1, 2 do
			local bYaw = b * math.pi + rng:NextNumber(-0.5, 0.5)
			local bLen = 1.8 * s
			local bCF = trunkCF * CFrame.new(0, h * 0.78, 0) * CFrame.Angles(0, bYaw, 0) * CFrame.Angles(0, 0, math.rad(42)) * CFrame.new(bLen / 2, 0, 0)
			newPart(model, "Branch" .. b, Enum.PartType.Cylinder, Vector3.new(bLen, 0.42 * s, 0.42 * s), bCF, barkDark, Enum.Material.Wood)
		end

		local crownCenter = (topCF * CFrame.new(0, d * 0.28, 0)).Position
		-- Alt gölgeli ana taç
		newPart(model, "CanopyCore", Enum.PartType.Ball, Vector3.new(d, d * 0.78, d), CFrame.new(crownCenter), leafDeep)
		-- 2 yanal hacim lobu
		for k = 1, 2 do
			local ang = yaw0 + k * 2.35 + rng:NextNumber(-0.35, 0.35)
			local ld = d * rng:NextNumber(0.62, 0.74)
			local off = Vector3.new(math.cos(ang) * d * 0.34, d * rng:NextNumber(0.05, 0.16), math.sin(ang) * d * 0.34)
			newPart(model, "CanopyLobe" .. k, Enum.PartType.Ball, Vector3.new(ld, ld * 0.76, ld), CFrame.new(crownCenter + off), leaf)
		end
		-- Güneşli üst tepe tacı
		local topD = d * 0.66
		newPart(model, "CanopyTop", Enum.PartType.Ball, Vector3.new(topD, topD * 0.72, topD), CFrame.new(crownCenter + Vector3.new(0, d * 0.32, 0)), leafBright)

		if fruit then
			-- Meyveler: tacın alt-dış kenarına asılı canlı düşük poligonlu meyveler
			local fd = 0.85 * s
			local fruitCol = pick(rng, GameConfig.FruitColors)
			for k = 1, 6 do
				local fyaw = yaw0 + (k - 1) * (math.pi * 2 / 6) + rng:NextNumber(-0.25, 0.25)
				local fpitch = rng:NextNumber(-0.25, 0.45)
				local dir = Vector3.new(math.cos(fyaw) * math.cos(fpitch), math.sin(fpitch), math.sin(fyaw) * math.cos(fpitch))
				newPart(model, "Fruit" .. k, Enum.PartType.Ball, Vector3.new(fd, fd, fd), CFrame.new(crownCenter + dir * (d * 0.48)), tint(rng, fruitCol))
			end
		end
	else
		-- 3 kademeli stilize low-poly çöl selvisi / çam
		local baseD = rng:NextNumber(4.4, 5.4) * s
		local tiers = {
			{ Scale = 1.00, Y = 0.05, H = 0.56, Rot = 0, Col = leafDeep },
			{ Scale = 0.76, Y = 0.44, H = 0.52, Rot = 28, Col = leaf },
			{ Scale = 0.48, Y = 0.78, H = 0.48, Rot = 56, Col = leafBright },
		}
		for i, t in tiers do
			local tw = baseD * t.Scale
			local th = baseD * t.H
			local cf = topCF * CFrame.new(0, baseD * t.Y, 0) * CFrame.Angles(0, math.rad(t.Rot), 0)
			newPart(model, "CanopyTier" .. i, Enum.PartType.Block, Vector3.new(tw, th, tw), cf, t.Col)
		end
	end
	model.Parent = parent
	return model
end

-- Palmiye: kavisli 3 boğumlu gövde + hindistan cevizleri + 2 parçalı kavisli sarkan palmiye yaprakları
local function buildPalm(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "Palm"
	local totalH = rng:NextNumber(7.5, 10.2) * s
	local segH = totalH / 3
	local curveYaw = rng:NextNumber(0, math.pi * 2)
	local curveDir = CFrame.new(pos) * CFrame.Angles(0, curveYaw, 0)
	local barkA = tint(rng, GameConfig.TrunkColor)
	local barkB = tint(rng, GameConfig.Visuals.TrunkBarkDark)

	local cur = curveDir
	local leanSteps = { math.rad(5), math.rad(7), math.rad(5) }
	local radii = { 1.05, 0.88, 0.72 }
	for i = 1, 3 do
		cur = cur * CFrame.Angles(0, 0, leanSteps[i])
		local d = radii[i] * s
		local seg = newPart(
			model,
			"Trunk" .. i,
			Enum.PartType.Cylinder,
			Vector3.new(segH + 0.35 * s, d, d),
			cur * CFrame.new(0, segH / 2, 0) * UPRIGHT,
			if i % 2 == 1 then barkA else barkB,
			Enum.Material.Wood
		)
		seg.CanCollide = true
		cur = cur * CFrame.new(0, segH, 0)
	end

	-- Tepe taç göbeği ve 3 hindistan cevizi
	local crownPos = cur.Position
	newPart(model, "CrownHub", Enum.PartType.Ball, Vector3.new(1.35 * s, 1.0 * s, 1.35 * s), CFrame.new(crownPos), barkB, Enum.Material.Wood)
	local cocoCol = GameConfig.Visuals.CoconutColor
	local cocoD = 0.72 * s
	for c = 1, 3 do
		local ca = curveYaw + c * (math.pi * 2 / 3)
		newPart(model, "Coconut" .. c, Enum.PartType.Ball, Vector3.new(cocoD, cocoD * 1.1, cocoD), CFrame.new(crownPos + Vector3.new(math.cos(ca) * 0.62 * s, -0.42 * s, math.sin(ca) * 0.62 * s)), cocoCol)
	end

	-- 2 parçalı kavisli ve sivri uçlu palmiye yaprakları
	local leaf = tint(rng, pick(rng, GameConfig.LeafColors))
	local leafTip = shadeColor(leaf, 1.16)
	local count = GameConfig.PalmFrondCount
	local len = rng:NextNumber(4.4, 5.5) * s
	local innerLen = len * 0.56
	local outerLen = len * 0.52
	local yaw0 = rng:NextNumber(0, math.pi * 2)
	for k = 1, count do
		local yaw = yaw0 + (k - 1) * (math.pi * 2 / count) + rng:NextNumber(-0.14, 0.14)
		local arch = math.rad(rng:NextNumber(12, 22))
		local droop = math.rad(rng:NextNumber(-36, -24))
		local baseCF = CFrame.new(crownPos + Vector3.new(0, 0.15 * s, 0)) * CFrame.Angles(0, yaw, 0)
		local innerCF = baseCF * CFrame.Angles(0, 0, arch)
		newPart(model, "FrondIn" .. k, Enum.PartType.Block, Vector3.new(innerLen, 0.22 * s, 1.25 * s), innerCF * CFrame.new(innerLen / 2, 0, 0), leaf)
		local jointCF = innerCF * CFrame.new(innerLen - 0.1 * s, 0, 0) * CFrame.Angles(0, 0, droop - arch)
		-- Sivri dış yaprak ucu (WedgePart -Z yönüne sivrilir -> +X yönüne çevrilir)
		newWedge(model, "FrondTip" .. k, Vector3.new(1.05 * s, 0.24 * s, outerLen), jointCF * CFrame.new(outerLen / 2, 0, 0) * CFrame.Angles(0, math.rad(-90), 0), leafTip)
	end
	model.Parent = parent
	return model
end

-- Çalı: 3 loblu çok tonlu yaprak kümesi + küçük renkli çöl yemişleri
local function buildBush(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "Bush"
	local d = rng:NextNumber(2.4, 3.3) * s
	local leaf = tint(rng, pick(rng, GameConfig.LeafColors))
	local leafDeep = shadeColor(leaf, 0.84)
	local leafBright = shadeColor(leaf, 1.14)
	local yaw0 = rng:NextNumber(0, math.pi * 2)

	newPart(model, "Body", Enum.PartType.Ball, Vector3.new(d, d * 0.66, d), CFrame.new(pos + Vector3.new(0, d * 0.26, 0)), leafDeep)
	for k = 1, 2 do
		local ang = yaw0 + k * 2.6
		local ld = d * rng:NextNumber(0.58, 0.70)
		local off = Vector3.new(math.cos(ang) * d * 0.34, d * (0.28 + k * 0.08), math.sin(ang) * d * 0.34)
		newPart(model, "Puff" .. k, Enum.PartType.Ball, Vector3.new(ld, ld * 0.72, ld), CFrame.new(pos + off), if k == 2 then leafBright else leaf)
	end
	if rng:NextNumber() < 0.65 then
		local bCol = pick(rng, GameConfig.Visuals.BerryColors)
		local bd = 0.34 * s
		for b = 1, 3 do
			local ba = yaw0 + b * 2.1 + 0.4
			newPart(model, "Berry" .. b, Enum.PartType.Ball, Vector3.new(bd, bd, bd), CFrame.new(pos + Vector3.new(math.cos(ba) * d * 0.42, d * rng:NextNumber(0.32, 0.50), math.sin(ba) * d * 0.42)), bCol)
		end
	end
	model.Parent = parent
	return model
end

-- Çiçek: hafif eğik sap + 2 yaprak + ortası parlak, 4 yapraklı stilize taç
local function buildFlower(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "Flower"
	local h = rng:NextNumber(GameConfig.FlowerStemHeight.Min, GameConfig.FlowerStemHeight.Max) * s
	local w = GameConfig.FlowerStemWidth * math.max(s * 0.85, 0.85)
	local d = GameConfig.FlowerBloomSize * s
	local yaw0 = rng:NextNumber(0, math.pi * 2)
	local lean = math.rad(rng:NextNumber(4, 14))
	local stemCF = CFrame.new(pos) * CFrame.Angles(0, yaw0, 0) * CFrame.Angles(0, 0, lean)
	local stemCol = tint(rng, GameConfig.LeafColors[2])

	newPart(model, "Stem", Enum.PartType.Cylinder, Vector3.new(h, w, w), stemCF * CFrame.new(0, h / 2, 0) * UPRIGHT, stemCol)
	-- Sap dibinde 2 küçük sivri yaprak
	for side = -1, 1, 2 do
		local lfCF = CFrame.new(pos) * CFrame.Angles(0, yaw0 + (if side < 0 then 0 else math.pi), 0) * CFrame.new(0, h * 0.25, 0) * CFrame.Angles(math.rad(-32), 0, 0) * CFrame.new(0, 0, -0.45 * s)
		newWedge(model, "Leaf" .. (if side < 0 then "L" else "R"), Vector3.new(0.36 * s, 0.14 * s, 0.85 * s), lfCF, shadeColor(stemCol, 1.12))
	end

	-- Çiçek başı: ortada sıcak sarı tohum göbeği + çevresinde 4 taç yaprağı
	local headCF = stemCF * CFrame.new(0, h + d * 0.12, 0)
	local pCol = tint(rng, pick(rng, GameConfig.FlowerColors))
	local pSize = d * 0.52
	newPart(model, "Pistil", Enum.PartType.Ball, Vector3.new(d * 0.44, d * 0.36, d * 0.44), headCF, GameConfig.Visuals.PistilColor)
	for k = 1, 4 do
		local pa = (k - 1) * (math.pi / 2)
		local pCF = headCF * CFrame.Angles(0, pa, 0) * CFrame.new(0, 0, -d * 0.32) * CFrame.Angles(math.rad(-14), 0, 0)
		newPart(model, "Petal" .. k, Enum.PartType.Ball, Vector3.new(pSize * 0.82, pSize * 0.38, pSize), pCF, pCol)
	end
	model.Parent = parent
	return model
end

-- Uzun ot: dışa doğru kavislenen sivri uçlu WedgePart çimen bıçakları
local function buildTallGrass(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "TallGrass"
	local base = tint(rng, pick(rng, GameConfig.Visuals.GrassBladeColors))
	local count = GameConfig.Visuals.TallGrassBlades
	local yaw0 = rng:NextNumber(0, math.pi * 2)
	for k = 1, count do
		local h = rng:NextNumber(2.1, 3.5) * s
		local yaw = yaw0 + (k - 1) * (math.pi * 2 / count) + rng:NextNumber(-0.3, 0.3)
		local lean = math.rad(rng:NextNumber(10, 26))
		local off = Vector3.new(math.cos(yaw), 0, math.sin(yaw)) * rng:NextNumber(0.12, 0.42) * s
		local cf = CFrame.new(pos + off) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(lean, 0, 0) * CFrame.new(0, h / 2, 0)
		local bladeCol = shadeColor(tint(rng, base), if k % 2 == 0 then 1.08 else 0.94)
		newWedge(model, "Blade" .. k, Vector3.new(0.26 * s, h, 0.22 * s), cf, bladeCol)
	end
	model.Parent = parent
	return model
end

-- Çalı kümesi: çok tonlu 4 loblu alçak çöl çalısı
local function buildShrub(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "Shrub"
	local leaf = tint(rng, pick(rng, GameConfig.LeafColors))
	local leafDeep = shadeColor(leaf, 0.82)
	local leafBright = shadeColor(leaf, 1.16)
	local yaw0 = rng:NextNumber(0, math.pi * 2)
	for k = 1, 4 do
		local d = rng:NextNumber(1.4, 2.4) * s
		local ang = yaw0 + (k - 1) * (math.pi / 2) + rng:NextNumber(-0.35, 0.35)
		local rad = if k == 4 then 0.2 * s else rng:NextNumber(0.55, 1.05) * s
		local lift = if k == 4 then d * 0.42 else d * 0.25
		local col = if k == 4 then leafBright elseif k == 1 then leafDeep else leaf
		newPart(model, "Lobe" .. k, Enum.PartType.Ball, Vector3.new(d, d * 0.72, d), CFrame.new(pos + Vector3.new(math.cos(ang) * rad, lift, math.sin(ang) * rad)), col)
	end
	model.Parent = parent
	return model
end

-- Çöl çiçeği kümesi: yapraklı yeşil yastık üstünde parlak göbekli renkli çiçek başları
local function buildBloom(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "Bloom"
	local d = rng:NextNumber(1.4, 1.9) * s
	local baseLeaf = tint(rng, GameConfig.LeafColors[2])
	newPart(model, "Cushion", Enum.PartType.Ball, Vector3.new(d, d * 0.48, d), CFrame.new(pos + Vector3.new(0, d * 0.14, 0)), shadeColor(baseLeaf, 0.90))
	local color = pick(rng, GameConfig.FlowerColors)
	local yaw0 = rng:NextNumber(0, math.pi * 2)
	for k = 1, 3 do
		local fd = rng:NextNumber(0.55, 0.78) * s
		local ang = yaw0 + (k - 1) * (math.pi * 2 / 3) + rng:NextNumber(-0.25, 0.25)
		local fpos = pos + Vector3.new(math.cos(ang) * d * 0.32, d * 0.32 + rng:NextNumber(0.05, 0.22) * s, math.sin(ang) * d * 0.32)
		newPart(model, "Head" .. k, Enum.PartType.Ball, Vector3.new(fd, fd * 0.55, fd), CFrame.new(fpos), tint(rng, color))
		newPart(model, "Center" .. k, Enum.PartType.Ball, Vector3.new(fd * 0.42, fd * 0.42, fd * 0.42), CFrame.new(fpos + Vector3.new(0, fd * 0.2, 0)), GameConfig.Visuals.PistilColor)
	end
	model.Parent = parent
	return model
end

local builders = {
	TallGrass = buildTallGrass,
	Shrub = buildShrub,
	Bloom = buildBloom,
	Tree = function(parent, rng, pos, s) return buildTree(parent, rng, pos, s, false) end,
	FruitTree = function(parent, rng, pos, s) return buildTree(parent, rng, pos, s, true) end,
	Palm = buildPalm,
	Bush = buildBush,
	Flower = buildFlower,
}

-- Ağırlıklı tür seçimi. Anahtarlar sıralanır, böylece aynı tohum aynı sonucu verir.
local function pickKind(rng: Random, weights: { [string]: number }): string
	local names = {}
	local total = 0
	for name, w in weights do
		table.insert(names, name)
		total += w
	end
	table.sort(names)
	local r = rng:NextNumber(0, total)
	for _, name in names do
		r -= weights[name]
		if r <= 0 then
			return name
		end
	end
	return names[#names]
end

-- (x, z) merkezli r yarıçapındaki bitkileri siler (PlantPos attribute'una göre). Dönüş: silinen sayı.
local function removePlantsIn(folder: Instance, x: number, z: number, r: number): number
	local removed = 0
	for _, plant in folder:GetChildren() do
		local pos = plant:GetAttribute("PlantPos")
		if typeof(pos) == "Vector3" then
			local dx, dz = pos.X - x, pos.Z - z
			if dx * dx + dz * dz < r * r then
				plant:Destroy()
				removed += 1
			end
		end
	end
	return removed
end

-- G23: bitkiler bölge modelinin DIŞINDA, Map/Plants altında "Plants_<ZoneId>" klasörlerinde durur. Bölge modelleri
-- Persistent (istemci her zaman ister); içindeki her şey akıştan çıkamaz. Bitki modelleri ise normal akışla
-- kameraya yakınken gelir, uzakta akıştan çıkar (StreamingTargetRadius).
local function getPlantsRoot(): Instance
	local map = workspace:WaitForChild("Map")
	local root = map:FindFirstChild("Plants")
	if not root then
		root = Instance.new("Folder")
		root.Name = "Plants"
		root.Parent = map
	end
	return root
end

local function plantsOf(zone: Model): Instance?
	local id = zone:GetAttribute("ZoneId")
	return if id then getPlantsRoot():FindFirstChild("Plants_" .. id) else nil
end

-- Aynı bölge her yüklemede aynı bitkileri aynı yerde alır (tohum = ZoneId).
-- Karışım bölgenin Ring attribute'una göre GameConfig.PlantSets'ten gelir (G12).
local function buildPlants(zone: Model)
	local id = zone:GetAttribute("ZoneId")
	local bounds = zone:FindFirstChild("Bounds") :: BasePart?
	if not id or not bounds then
		return
	end
	local existing = plantsOf(zone)
	if existing and #existing:GetChildren() > 0 then
		return
	end
	if existing then
		existing:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "Plants_" .. id

	local ring = zone:GetAttribute("Ring")
	local set = GameConfig.PlantSets[ring] or GameConfig.PlantSets[1]
	local rng = Random.new(id)
	local cfg = set.Count
	local count = rng:NextInteger(cfg.Min, cfg.Max)
	local halfX = bounds.Size.X / 2 - GameConfig.PlantMargin
	local halfZ = bounds.Size.Z / 2 - GameConfig.PlantMargin
	local spacing2 = GameConfig.PlantMinSpacing ^ 2
	-- G15: zemin istemcide çizilen bir yüzeydir, sunucuda parça yok. Bitkiler yüzeyin en alçak
	-- köşesine dikilir, böylece hiçbir yerde havada kalmaz.
	local groundY = GameConfig.ZoneGround.BaseHeight

	local placed: { Vector3 } = {}
	local attempts = 0
	while #placed < count and attempts < count * 30 do
		attempts += 1
		local local3 = Vector3.new(rng:NextNumber(-halfX, halfX), 0, rng:NextNumber(-halfZ, halfZ))
		local world = bounds.CFrame:PointToWorldSpace(local3)
		local ok = true
		for _, other in placed do
			local dx, dz = other.X - world.X, other.Z - world.Z
			if dx * dx + dz * dz < spacing2 then
				ok = false
				break
			end
		end
		if ok then
			table.insert(placed, Vector3.new(world.X, groundY, world.Z))
		end
	end

	for _, pos in placed do
		local build = builders[pickKind(rng, set.Weights)]
		local model = build(folder, rng, pos, set.SizeScale)
		model:SetAttribute("PlantPos", pos)
	end
	-- G19: yerleştirilmiş yapıların ayak izine (+ PlantClearance) düşen bitkiler kurulmaz. Dizilim yapılardan
	-- bağımsız hesaplanır (aynı tohum), sonra çakışanlar atılır: canlı yerleştirmedeki ClearPlantsAround ile
	-- yeniden yüklemenin sonucu aynıdır ve diğer bitkiler yerinden oynamaz.
	local desertData = DataService and DataService:GetDesert()
	if desertData and type(desertData.Structures) == "table" then
		for _, record in desertData.Structures do
			local def = type(record) == "table" and StructuresConfig.ById[record.Kind]
			if def and StructuresConfig.IsFinite(record.X) and StructuresConfig.IsFinite(record.Z) then
				removePlantsIn(folder, record.X, record.Z, def.Footprint + StructuresConfig.PlantClearance)
			end
		end
	end
	folder.Parent = getPlantsRoot()
end


-- Hücre durumu (G10, G39) ------------------------------------------------
-- Sunucuda her bölge için hücre (2 stud, 40x40) başına doluluk oranı (0..1) tutulur: fill[Index].
-- Hücre ihtiyacı q = Required / hücreSayısı. Hücredeki su = fill * q.
-- Progress tam sayıdır ve tek doğru kaynaktır (Leaves ile birebir); hücreler ona göre tutarlı tutulur:
-- Σ fill * q = Progress (+ oyuncu dökümünün kesri, kayan nokta payıyla).

type ZoneState = {
	Fill: { number },
	X: { number }, -- hücre merkezi dünya X
	Z: { number }, -- hücre merkezi dünya Z
	Count: number,
	-- G35b: oyuncu dökümünün hücrelere yazılmış ama Progress'e henüz sayılmamış kesirli suyu (0 <= Frac < 1).
	-- Hücreler her zaman Σ fill × q = Progress + Frac tutar. Kesir 1'i geçince Progress'e tam sayı eklenir ve
	-- o anda döken oyuncunun kabından düşülür. Kayıtta tutulmaz (yüklemede normalize en çok 1 suyu geri alır).
	Frac: number,
}
local zoneStates: { [Model]: ZoneState } = {}

local WATER_EPS = 1e-7
local POUR_EPS = 1e-4 -- G35b: bundan az boş yer "dolu" sayılır

-- G39: oyuncunun son fırça noktası (kapsül için). Aynı bölgede ve PourBrush.StrokeGap içindeyse kullanılır.
type LastBrush = { Zone: Model, X: number, Z: number, Time: number }
local lastBrush: { [Player]: LastBrush } = {}

local function getState(zone: Model): ZoneState?
	local state = zoneStates[zone]
	if state then
		return state
	end
	-- G15: hücre merkezleri haritadaki parçalardan değil, bölge tanımından hesaplanır.
	local id = zone:GetAttribute("ZoneId")
	local def = id and ZonesConfig.ById[id]
	if not def then
		return nil
	end
	local n = CellCodec.CellCount
	local xs, zs = table.create(n, 0), table.create(n, 0)
	for index = 1, n do
		xs[index], zs[index] = ZonesConfig.GetCellCenter(def, index)
	end
	state = { Fill = table.create(n, 0), X = xs, Z = zs, Count = n, Frac = 0 }
	zoneStates[zone] = state
	return state
end

local function cellNeed(zone: Model, state: ZoneState): number
	return (zone:GetAttribute("Required") :: number) / state.Count
end

local function targetOf(zone: Model): number
	return ZonesConfig.GetTarget(zone:GetAttribute("Required") :: number)
end

-- Döküm noktasını bölge kutusunun içine sıkıştırır (PourRange toleransıyla dışarıda kalmış olabilir).
local function clampToZone(zone: Model, position: Vector3?): Vector3
	local bounds = zone:FindFirstChild("Bounds") :: BasePart
	if typeof(position) ~= "Vector3" then
		return Vector3.new(bounds.Position.X, 0, bounds.Position.Z)
	end
	local rel = bounds.CFrame:PointToObjectSpace(position :: Vector3)
	local half = bounds.Size / 2
	local clamped = Vector3.new(math.clamp(rel.X, -half.X, half.X), 0, math.clamp(rel.Z, -half.Z, half.Z))
	local world = bounds.CFrame:PointToWorldSpace(clamped)
	return Vector3.new(world.X, 0, world.Z)
end

-- Döküm noktasına radius içindeki hücrelerde kalan boş su yeri (G14).
local function freeInRadius(state: ZoneState, q: number, px: number, pz: number, radius: number): number
	local r2 = radius * radius
	local fill, xs, zs = state.Fill, state.X, state.Z
	local free = 0
	for i = 1, state.Count do
		if fill[i] < 1 then
			local dx, dz = xs[i] - px, zs[i] - pz
			if dx * dx + dz * dz <= r2 then
				free += (1 - fill[i]) * q
			end
		end
	end
	return free
end

-- Suyu verilen sıradaki dolmamış hücrelere sırayla doldurur. Dönüş: değişen hücre Index'leri.
local function fillInOrder(state: ZoneState, q: number, order: { number }, amount: number): { number }
	local fill = state.Fill
	local changed = {}
	local remaining = amount
	for _, i in order do
		if remaining <= WATER_EPS then
			break
		end
		if fill[i] < 1 then
			local need = (1 - fill[i]) * q
			if remaining >= need - WATER_EPS then
				fill[i] = 1
				remaining -= need
			else
				fill[i] += remaining / q
				remaining = 0
			end
			table.insert(changed, i)
		end
	end
	return changed
end

-- Suyu noktaya en yakın dolmamış hücrelerden başlayarak dağıtır. Eşit mesafede küçük Index önce.
-- Sadece merkezi noktaya radius içinde olan hücreler aday olur (yarıçapsız otomasyon için math.huge).
local function distributeNearest(state: ZoneState, q: number, px: number, pz: number, amount: number, radius: number): { number }
	local fill, xs, zs = state.Fill, state.X, state.Z
	local r2 = radius * radius
	local dist: { [number]: number } = {}
	local cand = {}
	for i = 1, state.Count do
		if fill[i] < 1 then
			local dx, dz = xs[i] - px, zs[i] - pz
			local d2 = dx * dx + dz * dz
			if d2 <= r2 then
				dist[i] = d2
				table.insert(cand, i)
			end
		end
	end
	table.sort(cand, function(a, b)
		local da, db = dist[a], dist[b]
		if da ~= db then
			return da < db
		end
		return a < b
	end)
	return fillInOrder(state, q, cand, amount)
end

-- G39: fırça. Suyu fırça hücrelerine ağırlıklarıyla orantılı yazar (su doldurma: dolan hücrenin fazlası
-- kalanlara ağırlıkla dağılır). Merkez hücrelerin ağırlığı büyük olduğu için merkez önce dolar.
-- amount, hücrelerdeki boş yeri geçmemelidir (AddWater böyle çağırır); geçerse fazlası yazılmaz.
-- Dönüş: değişen hücre Index'leri.
local function fillWeighted(state: ZoneState, q: number, cells: { number }, weights: { number }, amount: number): { number }
	local fill = state.Fill
	local active = {}
	for k, i in cells do
		if fill[i] < 1 then
			table.insert(active, k)
		end
	end
	local touched: { [number]: boolean } = {}
	local remaining = amount
	while remaining > WATER_EPS and #active > 0 do
		local wsum = 0
		for _, k in active do
			wsum += weights[k]
		end
		local scale = remaining / wsum
		local capped = false
		for _, k in active do
			if weights[k] * scale >= (1 - fill[cells[k]]) * q - WATER_EPS then
				capped = true
				break
			end
		end
		if not capped then
			for _, k in active do
				local i = cells[k]
				fill[i] = math.min(fill[i] + weights[k] * scale / q, 1)
				touched[i] = true
			end
			remaining = 0
		else
			-- Bu paylaşımda taşacak hücreler doldurulur, kalan su öbürlerine yeniden paylaşılır.
			local rest = {}
			for _, k in active do
				local i = cells[k]
				local room = (1 - fill[i]) * q
				if weights[k] * scale >= room - WATER_EPS then
					fill[i] = 1
					remaining -= room
					touched[i] = true
				else
					table.insert(rest, k)
				end
			end
			active = rest
		end
	end
	local changed = {}
	for i in touched do
		table.insert(changed, i)
	end
	return changed
end

-- Hücreleri Progress ile tutarlı hale getirir (kayıt yükleme, göç, Required değişimi, kuantalama payı).
-- Fazla su: en az dolu hücrelerden geri alınır (eşitlikte büyük Index önce), yani izler kenardan incelir.
-- Eksik su: önce kısmi hücreler (en dolu önce), sonra kuru hücreler ıslak hücrelere ızgara mesafesine göre
-- (hiç ıslak hücre yoksa bölge merkezine uzaklığa göre) doldurulur, yani izler genişler.
local function normalize(zone: Model, state: ZoneState, progress: number)
	state.Frac = 0
	local fill, n = state.Fill, state.Count
	local q = cellNeed(zone, state)
	local sum = 0
	for i = 1, n do
		fill[i] = math.clamp(fill[i], 0, 1)
		sum += fill[i] * q
	end
	local delta = progress - sum
	if math.abs(delta) <= 1e-6 then
		return
	end

	if delta < 0 then
		local order = {}
		for i = 1, n do
			if fill[i] > 0 then
				table.insert(order, i)
			end
		end
		table.sort(order, function(a, b)
			if fill[a] ~= fill[b] then
				return fill[a] < fill[b]
			end
			return a > b
		end)
		local excess = -delta
		for _, i in order do
			if excess <= WATER_EPS then
				break
			end
			local has = fill[i] * q
			if has <= excess + WATER_EPS then
				fill[i] = 0
				excess -= has
			else
				fill[i] -= excess / q
				excess = 0
			end
		end
		return
	end

	-- Eksik su: kuru hücreler için ıslak hücrelerden BFS (4 komşu) mesafesi.
	local G = CellCodec.GridSize
	local step = table.create(n, math.huge)
	local queue = {}
	for i = 1, n do
		if fill[i] > 0 then
			step[i] = 0
			table.insert(queue, i)
		end
	end
	local head = 1
	while head <= #queue do
		local i = queue[head]
		head += 1
		local row, col = (i - 1) // G, (i - 1) % G
		local s = step[i] + 1
		local function visit(j: number)
			if step[j] > s then
				step[j] = s
				table.insert(queue, j)
			end
		end
		if row > 0 then visit(i - G) end
		if row < G - 1 then visit(i + G) end
		if col > 0 then visit(i - 1) end
		if col < G - 1 then visit(i + 1) end
	end
	local useCenter = #queue == 0
	local cx, cz = 0, 0
	if useCenter then
		local center = clampToZone(zone, nil)
		cx, cz = center.X, center.Z
	end
	local key = table.create(n, 0)
	local order = {}
	for i = 1, n do
		if fill[i] < 1 then
			if fill[i] > 0 then
				key[i] = -fill[i] -- kısmiler önce, en dolu önce
			elseif useCenter then
				local dx, dz = state.X[i] - cx, state.Z[i] - cz
				key[i] = 1 + dx * dx + dz * dz
			else
				key[i] = 1 + step[i]
			end
			table.insert(order, i)
		end
	end
	table.sort(order, function(a, b)
		if key[a] ~= key[b] then
			return key[a] < key[b]
		end
		return a < b
	end)
	fillInOrder(state, q, order, delta)
end

-- Hücre durumunu bölge attribute'larına yazar. chunks nil ise tüm parçalar.
-- Tamamlanmış bölgede parça attribute'ları silinir (istemci Completed'ı tam yeşil sayar).
local function publishCells(zone: Model, state: ZoneState, chunks: { [number]: boolean }?)
	local completed = zone:GetAttribute("Completed") == true
	for k = 1, CellCodec.ChunkCount do
		if not chunks or chunks[k] then
			local text = if completed then nil else CellCodec.EncodeChunk(state.Fill, k)
			zone:SetAttribute(CellCodec.AttrNames[k], text)
		end
	end
end

-- G18b: otomasyon suyunun henüz yayınlanmamış hücre parçaları. Veri (hücreler, Progress, kayıt) hemen
-- güncellenir; parça attribute'ları bölge başına en çok GameConfig.AutoPublishInterval'da bir yazılır.
-- Oyuncu dökümü ve tamamlanma bekleyenleri hemen yayınlar.
type PendingPublish = { Chunks: { [number]: boolean }, Point: Vector3 }
local pendingAuto: { [Model]: PendingPublish } = {}

local function flushPending(zone: Model, pending: PendingPublish)
	if pendingAuto[zone] ~= pending then
		return -- bu arada oyuncu dökümü / tamamlanma / yükleme yayınladı
	end
	pendingAuto[zone] = nil
	if not zone.Parent or zone:GetAttribute("Completed") == true then
		return
	end
	local state = getState(zone)
	if state then
		zone:SetAttribute("PourPoint", pending.Point) -- istemci: otomasyon hücreleri dalgasız çizilir
		publishCells(zone, state, pending.Chunks)
	end
end

local function fillAll(state: ZoneState)
	state.Frac = 0
	for i = 1, state.Count do
		state.Fill[i] = 1
	end
end

-- Tamamlanma ------------------------------------------------------------

local function completeZone(zone: Model, giveBonus: boolean)
	local id = zone:GetAttribute("ZoneId") :: number
	zone:SetAttribute("Completed", true)
	local state = getState(zone)
	if state then
		fillAll(state)
		publishCells(zone, state, nil)
	end
	buildPlants(zone)

	if giveBonus then
		local required = zone:GetAttribute("Required") :: number
		local bonus = math.floor(required * GameConfig.CompletionBonusRatio)
		-- Her oyuncuya kendi aldığı (Leaf Bonus uygulanmış) miktar bildirilir (G12).
		for _, player in Players:GetPlayers() do
			local got = DataService:AwardLeaves(player, bonus)
			Notify:FireClient(player, { Type = "ZoneCompleted", ZoneId = id, Bonus = got })
		end
		ZoneService.ZoneCompleted:Fire(zone, id)
	end
end

-- Required'ın tek kaynağı ZonesConfig'tir; haritadaki attribute başlangıçta ondan yazılır (G07).
local function applyConfigRequired()
	local folder = getZonesFolder()
	if not folder then
		return
	end
	for _, zone in folder:GetChildren() do
		local id = zone:GetAttribute("ZoneId")
		local def = id and ZonesConfig.ById[id]
		if def then
			zone:SetAttribute("Required", def.Required)
		end
	end
end

-- Kayıtlı ilerlemeyi ve hücreleri bölgelere yükler (yoksa kayıt sıfırın üstüne yazılırdı).
-- Göç: hücre verisi olmayan kayıtta Progress kadar su bölge merkezinden dışa dağıtılmış sayılır.
-- G39: v3 karo metni (Tiles) DataService'te hücrelere çevrilir; burada kalmışsa da çevrilir.
-- Required değişmişse hücreler normalize ile Progress'e uydurulur, Progress hedefe kısılır.
local function restoreFromDesert(desertData)
	local folder = getZonesFolder()
	if not folder or type(desertData) ~= "table" then
		return
	end
	for _, zone in folder:GetChildren() do
		local id = zone:GetAttribute("ZoneId")
		local saved = id and desertData.Zones[tostring(id)]
		local state = zone:IsA("Model") and getState(zone)
		if saved and state then
			local target = targetOf(zone)
			local progress = if type(saved.Progress) == "number" and saved.Progress == saved.Progress
				then math.clamp(math.floor(saved.Progress), 0, target)
				else 0
			local completed = saved.Completed == true or progress >= target
			pendingAuto[zone] = nil -- yükleme tüm parçaları yayınlar
			zone:SetAttribute("PourPoint", nil) -- istemci: animasyonsuz çizim
			if completed then
				progress = target
				fillAll(state)
			else
				local loaded = CellCodec.DecodeSave(saved.Cells) or CellCodec.TilesV3ToCells(saved.Tiles)
				for i = 1, state.Count do
					state.Fill[i] = if loaded then loaded[i] else 0
				end
				normalize(zone, state, progress)
			end
			zone:SetAttribute("Progress", progress)
			zone:SetAttribute("Completed", completed)
			publishCells(zone, state, nil)

			-- Göç / düzeltme sonucunu çöl verisine geri yaz.
			local cells = if completed or progress == 0 then "" else CellCodec.EncodeSave(state.Fill)
			if saved.Progress ~= progress or saved.Completed ~= completed or saved.Cells ~= cells or saved.Tiles ~= nil then
				saved.Progress = progress
				saved.Completed = completed
				saved.Cells = cells
				saved.Tiles = nil
				DataService:MarkDesertDirty()
			end
		end
	end
	for _, zone in folder:GetChildren() do
		if zone:GetAttribute("Completed") then
			buildPlants(zone) -- bonus verilmez
		end
	end
end

-- Pozisyon bir bölgenin Bounds kutusunda mı? Yatayda PourRange toleransı, dikeyde kutu yüksekliği.
-- Çakışmada kutuya en yakın bölge seçilir (PLAN 5.2.1).
function ZoneService:GetZoneAt(position: Vector3): Model?
	local folder = getZonesFolder()
	if not folder then
		return nil
	end
	local best: Model? = nil
	local bestOutside, bestCenter = math.huge, math.huge
	for _, zone in folder:GetChildren() do
		local bounds = zone:FindFirstChild("Bounds")
		if zone:IsA("Model") and bounds and bounds:IsA("BasePart") then
			local rel = bounds.CFrame:PointToObjectSpace(position)
			local half = bounds.Size / 2
			local overX = math.abs(rel.X) - half.X
			local overZ = math.abs(rel.Z) - half.Z
			if overX <= GameConfig.PourRange and overZ <= GameConfig.PourRange and math.abs(rel.Y) <= half.Y then
				local outside = math.max(overX, overZ, 0)
				local center = rel.X * rel.X + rel.Z * rel.Z
				if outside < bestOutside or (outside == bestOutside and center < bestCenter) then
					best, bestOutside, bestCenter = zone, outside, center
				end
			end
		end
	end
	return best
end

-- Hücrelere yazılmış suyu (changed) çöl verisine yazar, yayınlar ve gerekirse bölgeyi tamamlar.
-- splash = true: oyuncu dökümü. PourAmount / PourSeq de yazılır (istemci sıçrama + ıslak disk oynatır),
-- hücreler bekleyen otomasyon parçalarıyla birlikte hemen yayınlanır.
-- splash = false: otomasyon. Hücre yayını ertelenir (G18b, AutoPublishInterval); tamamlanma yine hemen.
-- G35b: water = hücrelere yazılan su (oyuncu dökümünde kesirli olabilir), accepted = Progress'e eklenen tam sayı.
local function applyWater(zone: Model, state: ZoneState, point: Vector3, accepted: number, splash: boolean, changed: { number }, water: number?)
	local target = targetOf(zone)
	local progress = zone:GetAttribute("Progress") :: number
	progress += accepted
	local completed = progress >= target

	-- Önce çöl verisi yazılır, sonra tamamlanma işlenir (yield yok, tek seferlik).
	local desertData = DataService:GetDesert()
	local id = zone:GetAttribute("ZoneId")
	local saved = desertData and id and desertData.Zones[tostring(id)]
	if saved then
		saved.Progress = progress
		saved.Completed = completed
		saved.Cells = if completed then "" else CellCodec.EncodeSave(state.Fill)
		saved.Tiles = nil
		DataService:MarkDesertDirty()
	end

	local chunks = {}
	for _, i in changed do
		chunks[CellCodec.ChunkOf[i]] = true
	end
	if splash or completed then
		-- Yayın: önce döküm noktası (istemci dalgayı buradan başlatır), sonra değişen parçalar.
		zone:SetAttribute("PourPoint", point)
		if splash then
			zone:SetAttribute("PourAmount", water or accepted) -- G12: istemci efekt boyutu için
			zone:SetAttribute("PourSeq", (zone:GetAttribute("PourSeq") or 0) + 1) -- aynı noktaya tekrar dökümde de tetikler
		end
		local pending = pendingAuto[zone]
		pendingAuto[zone] = nil
		if not completed then
			if pending then
				for k in pending.Chunks do
					chunks[k] = true
				end
			end
			publishCells(zone, state, chunks)
		end
	else
		-- Otomasyon: parçalar birikir, ilk bekleyen değişiklikten AutoPublishInterval sonra tek seferde yayınlanır.
		local pending = pendingAuto[zone]
		if not pending then
			pending = { Chunks = {}, Point = point }
			pendingAuto[zone] = pending
			task.delay(GameConfig.AutoPublishInterval, flushPending, zone, pending)
		end
		for k in chunks do
			pending.Chunks[k] = true
		end
		pending.Point = point
	end
	-- Progress hemen yazılır: sunucudaki tek doğru kaynaktır (AddWater/AddAutoWater okur), tabela ve HUD gösterir.
	if accepted ~= 0 then
		zone:SetAttribute("Progress", progress)
	end
	if completed then
		completeZone(zone, true)
	end
end

-- G39: oyuncunun fırçası. Bu istekteki nokta ile oyuncunun son noktası (aynı bölge, StrokeGap içinde,
-- StrokeMaxLength'ten kısa) arasındaki kapsül; yoksa noktadaki daire. Son nokta her geçerli istekte yenilenir
-- (dolu yerde de), böylece iz dolu yerden geçerken de kopmaz.
local function brushFor(zone: Model, def: ZonesConfig.Zone, player: Player?, point: Vector3, diameter: number?): ({ number }, { number })
	local ax, az = point.X, point.Z
	local now = os.clock()
	if player then
		local prev = lastBrush[player]
		local brush = GameConfig.PourBrush
		if prev and prev.Zone == zone and now - prev.Time <= brush.StrokeGap then
			local dx, dz = point.X - prev.X, point.Z - prev.Z
			if dx * dx + dz * dz <= brush.StrokeMaxLength * brush.StrokeMaxLength then
				ax, az = prev.X, prev.Z
			end
		end
		lastBrush[player] = { Zone = zone, X = point.X, Z = point.Z, Time = now }
	end
	return ZonesConfig.GetBrushCells(def, ax, az, point.X, point.Z, diameter)
end

-- Oyuncu dökümü (G35b, G39): su sadece nişan noktasındaki fırçaya (PourBrush.Diameter çaplı daire; nişan
-- kaydıysa önceki noktadan bu noktaya kapsül) gider, yana yayılmaz. position: sunucuda doğrulanmış nişan
-- noktası; bölge dışındaysa içine sıkıştırılır.
-- flow: bu istekte akabilecek en çok su (kesirli, oyuncunun birikmiş hakkı).
-- waterAvail: oyuncunun kabındaki tam sayı su (>= 1). Kaptan düşülecek tam sayı bunu geçmez.
-- Fırçaya flow'dan, fırçadaki boş yerden ve hedeften fazlası yazılmaz. Yazılan su önce bölgenin kesirli
-- birikimine (state.Frac) eklenir; 1'i geçen kısım Progress'e tam sayı olarak eklenir ve "charged" olarak
-- döner (kaptan düşülecek su = verilecek Leaves). Böylece kesirden bedava su ya da Leaves çıkmaz.
-- Dönüş: charged (tam sayı), poured (fırçaya yazılan su), kullanılan nokta, 0 yazımda neden:
-- "Full" (fırça yeri dolu ya da bölge bitti; uyarı yok), "Invalid".
function ZoneService:AddWater(zone: Model, flow: number, waterAvail: number, player: Player, position: Vector3?, brushDiameter: number?): (number, number, Vector3?, string?)
	if
		type(flow) ~= "number"
		or flow ~= flow
		or flow <= 0
		or flow == math.huge
		or type(waterAvail) ~= "number"
		or waterAvail ~= waterAvail
		or waterAvail < 1
		or not zone
		or not zone.Parent
	then
		return 0, 0, nil, "Invalid"
	end
	local point = clampToZone(zone, position)
	local id = zone:GetAttribute("ZoneId")
	local def = id and ZonesConfig.ById[id]
	local state = def and getState(zone)
	if not def or not state then
		return 0, 0, nil, "Invalid"
	end
	local cells, weights = brushFor(zone, def, if typeof(player) == "Instance" then player else nil, point, brushDiameter)
	if zone:GetAttribute("Completed") then
		return 0, 0, point, "Full"
	end
	local target = targetOf(zone)
	local progress = zone:GetAttribute("Progress") :: number
	local frac = state.Frac
	local q = cellNeed(zone, state)
	local free = 0
	for _, i in cells do
		free += (1 - state.Fill[i]) * q
	end
	-- Yazılacak su: hak, fırçadaki boş yer, hedefe kalan, kaptaki tam su (kesirle birlikte) ile sınırlı.
	local poured = math.min(flow, math.max(free, 0), target - progress - frac, math.floor(waterAvail) - frac)
	if poured <= POUR_EPS then
		return 0, 0, point, "Full"
	end
	frac += poured
	local charged = math.floor(frac + 1e-6)
	frac = math.max(frac - charged, 0)
	state.Frac = frac
	local changed = fillWeighted(state, q, cells, weights, poured)
	applyWater(zone, state, point, charged, true, changed, poured)
	return charged, poured, point
end

-- Otomasyon suyu (G17): hiçbir yerden çağrılmıyor (G17 kalıntısı, PLAN 5.5.22); hücrelerle çalışacak
-- şekilde korunur. origin: yapının konumu; bölge dışındaysa bölge kutusuna sıkıştırılır.
-- useRadius = false: su origin'den en yakın kuru hücrelere gider, yarıçap sınırı yok.
-- useRadius = true: PourRadius içindeki hücreler.
-- Hedef, tamamlanma ve bonus AddWater ile aynıdır. Leaves VERMEZ ve TotalPoured'a dokunmaz.
-- Dönüş: kabul edilen su (tam sayı) ve 0 kabulde ret nedeni ("ZoneComplete", "NoDrySand", "Invalid").
function ZoneService:AddAutoWater(zone: Model, amount: number, origin: Vector3, useRadius: boolean): (number, string?)
	if
		type(amount) ~= "number"
		or amount ~= amount
		or amount < 1
		or amount == math.huge
		or typeof(zone) ~= "Instance"
		or not zone.Parent
	then
		return 0, "Invalid"
	end
	if zone:GetAttribute("Completed") then
		return 0, "ZoneComplete"
	end
	local state = getState(zone)
	if not state then
		return 0, "Invalid"
	end
	local target = targetOf(zone)
	local progress = zone:GetAttribute("Progress") :: number
	if target - progress <= 0 then
		return 0, "ZoneComplete"
	end
	local point = clampToZone(zone, if typeof(origin) == "Vector3" then origin else nil)
	local q = cellNeed(zone, state)
	local accepted = math.min(math.floor(amount), target - progress)
	local radius = math.huge
	if useRadius == true then
		radius = GameConfig.PourRadius
		local room = math.floor(freeInRadius(state, q, point.X, point.Z, radius) + 1e-6)
		accepted = math.min(accepted, room)
		if accepted <= 0 then
			return 0, "NoDrySand"
		end
	end
	if accepted <= 0 then
		return 0, "ZoneComplete"
	end
	local changed = distributeNearest(state, q, point.X, point.Z, accepted, radius)
	applyWater(zone, state, point, accepted, false, changed)
	return accepted
end

-- G42: kum fırtınası. Bitmemiş bölgenin yeşilini kenardan geri alır.
-- amount: alınacak su (tam sayı). En çok bölgenin Progress'i kadar alınır.
-- Kenar = ıslak hücre (fill > 0) ve bölge içindeki 4 komşusundan biri kuru (fill = 0). Alınacak su o anki kenar
-- hücrelerine EŞİT paylaştırılır (azı olan sıfıra iner, kalan tekrar paylaşılır); kenar biterse bir sonraki halka
-- kenar olur. Böylece iz bütün çevresi boyunca biraz incelir, iç kısım korunur, bölge kare kare kaybolmaz.
-- Kuru komşusu olan hücre yoksa (iz bölgeyi kaplıyor) en az dolu ıslak hücreler kenar sayılır.
-- Tutarlılık: hücrelerden tam "removed" su alınır ve Progress removed kadar azalır (tam sayı), state.Frac
-- değişmez: Σ fill × q = Progress + Frac korunur, kesir sızıntısı yok, hücre 0'ın altına inmez.
-- Kayıt ve yayın applyWater ile (otomasyon yolu: veri ve kayıt hemen, hücre yayını G18b aralığıyla).
-- Tamamlanmış bölgeye dokunmaz. Leaves'e dokunmaz. Dönüş: alınan su (tam sayı).
function ZoneService:ErodeEdges(zone: Model, amount: number): number
	if
		type(amount) ~= "number"
		or amount ~= amount
		or amount < 1
		or amount == math.huge
		or typeof(zone) ~= "Instance"
		or not zone.Parent
		or zone:GetAttribute("Completed") == true
	then
		return 0
	end
	local state = getState(zone)
	local progress = zone:GetAttribute("Progress")
	if not state or type(progress) ~= "number" or progress < 1 then
		return 0
	end
	local removed = math.min(math.floor(amount), math.floor(progress))
	if removed <= 0 then
		return 0
	end
	local fill, n = state.Fill, state.Count
	local q = cellNeed(zone, state)
	local G = CellCodec.GridSize
	local touched: { [number]: boolean } = {}
	local remaining = removed
	local guard = 0
	while remaining > WATER_EPS and guard < 200 do
		guard += 1
		-- Kenar hücreleri
		local edge = {}
		for i = 1, n do
			if fill[i] > 0 then
				local row, col = (i - 1) // G, (i - 1) % G
				if (row > 0 and fill[i - G] <= 0)
					or (row < G - 1 and fill[i + G] <= 0)
					or (col > 0 and fill[i - 1] <= 0)
					or (col < G - 1 and fill[i + 1] <= 0)
				then
					table.insert(edge, i)
				end
			end
		end
		if #edge == 0 then
			-- Kuru komşu yok: en az dolu ıslak hücreler
			local low = math.huge
			for i = 1, n do
				if fill[i] > 0 and fill[i] < low then
					low = fill[i]
				end
			end
			if low == math.huge then
				break -- hiç su yok (olmamalı: Σ = Progress + Frac >= removed)
			end
			for i = 1, n do
				if fill[i] > 0 and fill[i] <= low + 1e-6 then
					table.insert(edge, i)
				end
			end
		end
		-- Eşit paylaşım (su doldurmanın tersi): payından azı olan hücre sıfırlanır, kalan yeniden paylaşılır.
		local active = edge
		while remaining > WATER_EPS and #active > 0 do
			local share = remaining / #active
			local rest = {}
			local zeroed = false
			for _, i in active do
				if fill[i] * q <= share + WATER_EPS then
					zeroed = true
				end
			end
			if not zeroed then
				for _, i in active do
					fill[i] = math.max(fill[i] - share / q, 0)
					touched[i] = true
				end
				remaining = 0
			else
				for _, i in active do
					local has = fill[i] * q
					if has <= share + WATER_EPS then
						remaining -= has
						fill[i] = 0
						touched[i] = true
					else
						table.insert(rest, i)
					end
				end
				active = rest
			end
		end
	end
	-- Kayan nokta artığı: removed tam alınamadıysa (pratikte olmaz) alınan kadar say. Progress yine tam sayı kalır;
	-- fark (< 1 su) normalize ile hücrelere geri yazılır.
	local taken = removed
	if remaining > 1e-6 then
		taken = removed - math.ceil(remaining - 1e-6)
		normalize(zone, state, progress - taken)
		for i = 1, n do
			touched[i] = true -- normalize başka hücrelere de dokunmuş olabilir: hepsi yayınlansın
		end
	end
	local changed = {}
	for i in touched do
		table.insert(changed, i)
	end
	if taken <= 0 then
		if remaining > 1e-6 then
			publishCells(zone, state, nil)
		end
		return 0
	end
	local center = clampToZone(zone, nil)
	applyWater(zone, state, center, -taken, false, changed)
	return taken
end

-- G42 (test / teşhis, salt okunur): hücre doluluklarının kopyası, bölgenin kesirli birikimi ve hücre ihtiyacı q.
-- Σ fill × q = Progress + Frac kontrolü ve aşınmanın hangi hücrelere değdiğini görmek için.
function ZoneService:GetCellSnapshot(zone: Model): ({ number }?, number, number)
	local state = typeof(zone) == "Instance" and getState(zone)
	if not state then
		return nil, 0, 0
	end
	return table.clone(state.Fill), state.Frac, cellNeed(zone, state)
end

-- G19: (x, z) merkezli radius dairesine düşen tamamlanmış bölge bitkilerini siler (yapı konunca).
-- Kayıttan yüklemede buildPlants aynı bitkileri atar. Dönüş: silinen bitki sayısı.
function ZoneService:ClearPlantsAround(x: number, z: number, radius: number): number
	local folder = getZonesFolder()
	if not folder then
		return 0
	end
	local half = GameConfig.ZoneCellSize / 2 + radius
	local removed = 0
	for _, zone in folder:GetChildren() do
		local bounds = zone:FindFirstChild("Bounds")
		local plants = plantsOf(zone)
		if plants and bounds and bounds:IsA("BasePart") then
			if math.abs(bounds.Position.X - x) <= half and math.abs(bounds.Position.Z - z) <= half then
				removed += removePlantsIn(plants, x, z, radius)
			end
		end
	end
	return removed
end

-- G39: daire sulamanın sıralı hücre listesi önbelleği. Yapılar yerinde durduğu için (merkez, yarıçap) aynı
-- kalır; dairedeki hücreler merkeze uzaklığa göre bir kez sıralanır (her tikte binlerce hücre sıralanmaz).
type AreaCand = { Id: number, I: number }
type AreaPlan = { Ids: { number }, Cand: { AreaCand }, Order: { [number]: { number } } }
local areaPlans: { [string]: AreaPlan } = {}
local areaPlanCount = 0
local AREA_PLAN_LIMIT = 64 -- teknik: önbellek bundan büyürse temizlenir (yapılar taşınınca eski anahtarlar birikmesin)

local function getAreaPlan(cx: number, cz: number, radius: number): AreaPlan
	local key = string.format("%.3f:%.3f:%.3f", cx, cz, radius)
	local plan = areaPlans[key]
	if plan then
		return plan
	end
	local r2 = radius * radius
	local half = GameConfig.ZoneCellSize / 2
	type Raw = { Id: number, I: number, D: number }
	local raw: { Raw } = {}
	local ids = {}
	for _, def in ZonesConfig.List do
		local zc = ZonesConfig.GetCenter(def)
		local ox = math.max(math.abs(cx - zc.X) - half, 0)
		local oz = math.max(math.abs(cz - zc.Z) - half, 0)
		if ox * ox + oz * oz <= r2 then
			local any = false
			for i = 1, CellCodec.CellCount do
				local x, z = ZonesConfig.GetCellCenter(def, i)
				local dx, dz = x - cx, z - cz
				local d2 = dx * dx + dz * dz
				if d2 <= r2 then
					table.insert(raw, { Id = def.Id, I = i, D = d2 })
					any = true
				end
			end
			if any then
				table.insert(ids, def.Id)
			end
		end
	end
	table.sort(raw, function(a, b)
		if a.D ~= b.D then
			return a.D < b.D
		end
		if a.Id ~= b.Id then
			return a.Id < b.Id
		end
		return a.I < b.I
	end)
	local cand = table.create(#raw)
	local order: { [number]: { number } } = {}
	for k, c in raw do
		cand[k] = { Id = c.Id, I = c.I }
		local list = order[c.Id]
		if not list then
			list = {}
			order[c.Id] = list
		end
		table.insert(list, c.I)
	end
	if areaPlanCount >= AREA_PLAN_LIMIT then
		table.clear(areaPlans)
		areaPlanCount = 0
	end
	plan = { Ids = ids, Cand = cand, Order = order }
	areaPlans[key] = plan
	areaPlanCount += 1
	return plan
end

-- G19: daire sulama (pompa, fıskiye). Merkezi daire içinde olan, dairenin değdiği BÜTÜN bölgelerin dolmamış
-- hücrelerine, merkeze en yakından başlayarak su dağıtır. Su dairenin dışına taşmaz.
-- Bölge başına hedef (%90) ve tamamlanma AddAutoWater ile aynıdır; tamamlanmış bölgeye su gitmez.
-- Yayın G18b'deki gibi seyrek (applyWater, splash = false). Leaves VERMEZ: çağıran AwardAll ile verir.
-- Dönüş: kabul edilen toplam su (tam sayı) ve 0 kabulde neden: "AreaFull" (dairede boş yer yok) veya "Invalid".
function ZoneService:AddAreaWater(center: Vector3, radius: number, amount: number): (number, string?)
	if
		typeof(center) ~= "Vector3"
		or type(radius) ~= "number"
		or radius ~= radius
		or radius <= 0
		or radius == math.huge
		or type(amount) ~= "number"
		or amount ~= amount
		or amount < 1
		or amount == math.huge
	then
		return 0, "Invalid"
	end
	local budget = math.floor(amount)
	local cx, cz = center.X, center.Z
	local plan = getAreaPlan(cx, cz, radius)

	-- 1. Dairenin değdiği tamamlanmamış bölgeler ve dairedeki boş yer
	type Entry = { Zone: Model, State: ZoneState, Q: number, Cap: number, Alloc: number, Id: number, Int: number }
	local entries: { Entry } = {}
	local byId: { [number]: Entry } = {}
	for _, id in plan.Ids do
		local zone = self:GetZoneById(id)
		local state = zone and zone:GetAttribute("Completed") ~= true and getState(zone)
		if zone and state then
			local left = targetOf(zone) - (zone:GetAttribute("Progress") :: number)
			if left > 0 then
				local q = cellNeed(zone, state)
				local fill = state.Fill
				local free = 0
				for _, i in plan.Order[id] do
					if fill[i] < 1 then
						free += (1 - fill[i]) * q
					end
				end
				local cap = math.min(left, math.floor(free + 1e-6))
				if cap > 0 then
					local entry: Entry = { Zone = zone, State = state, Q = q, Cap = cap, Alloc = 0, Id = id, Int = 0 }
					table.insert(entries, entry)
					byId[id] = entry
				end
			end
		end
	end
	if #entries == 0 then
		return 0, "AreaFull"
	end

	-- 2. Merkeze en yakın hücreden başlayarak bölgelere pay (bölge sınırı: hedef ve dairedeki boş yer)
	local remaining = budget
	for _, c in plan.Cand do
		if remaining <= WATER_EPS then
			break
		end
		local e = byId[c.Id]
		if e then
			local f = e.State.Fill[c.I]
			if f < 1 then
				local take = math.min((1 - f) * e.Q, remaining, e.Cap - e.Alloc)
				if take > 0 then
					e.Alloc += take
					remaining -= take
				end
			end
		end
	end

	-- 3. Tam sayıya çevir (Progress tam sayıdır): taban + kalan birimler en büyük kesirli bölgeye
	local total = 0
	local sum = 0
	for _, e in entries do
		e.Int = math.min(math.floor(e.Alloc + 1e-6), e.Cap)
		total += e.Int
		sum += e.Alloc
	end
	local want = math.min(budget, math.floor(sum + 1e-6))
	if total < want then
		local order = table.clone(entries)
		table.sort(order, function(a, b)
			local fa, fb = a.Alloc - a.Int, b.Alloc - b.Int
			if fa ~= fb then
				return fa > fb
			end
			return a.Id < b.Id
		end)
		for _, e in order do
			if total >= want then
				break
			end
			if e.Int < e.Cap then
				e.Int += 1
				total += 1
			end
		end
	end
	if total <= 0 then
		return 0, "AreaFull"
	end

	-- 4. Uygula: her bölgede dairedeki hücreler merkeze yakından doldurulur
	local point = Vector3.new(cx, 0, cz)
	for _, e in entries do
		if e.Int > 0 then
			local changed = fillInOrder(e.State, e.Q, plan.Order[e.Id], e.Int)
			applyWater(e.Zone, e.State, point, e.Int, false, changed)
		end
	end
	return total
end

-- Blok sulama (G47, drone): 40x40 su hücresi, DroneConfig.BlockCells (2x2) kenarlı 20x20 bloğa ayrılır.
-- blockIndex = brow * BLOCK_GRID + bcol + 1 (1..400); blok (brow, bcol) hücre satırı 2*brow..2*brow+1,
-- sütunu 2*bcol..2*bcol+1'i kapsar.
local BLOCK_CELLS = DroneConfig.BlockCells
local BLOCK_GRID = CellCodec.GridSize // BLOCK_CELLS
local BLOCK_COUNT = BLOCK_GRID * BLOCK_GRID
local CELLS_PER_BLOCK = BLOCK_CELLS * BLOCK_CELLS
assert(CellCodec.GridSize % BLOCK_CELLS == 0, "ZoneService: GridSize BlockCells ile tam bölünmeli")

local blockOrder = table.create(CELLS_PER_BLOCK, 0) -- AddBlockWater için yeniden kullanılan hücre sırası (yield yok)

local function isValidBlockIndex(blockIndex: any): boolean
	return type(blockIndex) == "number"
		and blockIndex == blockIndex
		and blockIndex >= 1
		and blockIndex <= BLOCK_COUNT
		and math.floor(blockIndex) == blockIndex
end

local function blockCenter(state: ZoneState, blockIndex: number): (number, number)
	local G = CellCodec.GridSize
	local brow = (blockIndex - 1) // BLOCK_GRID
	local bcol = (blockIndex - 1) % BLOCK_GRID
	local r0 = brow * BLOCK_CELLS
	local c0 = bcol * BLOCK_CELLS
	local iFirst = r0 * G + c0 + 1
	local iLast = (r0 + BLOCK_CELLS - 1) * G + (c0 + BLOCK_CELLS - 1) + 1
	return (state.X[iFirst] + state.X[iLast]) * 0.5, (state.Z[iFirst] + state.Z[iLast]) * 0.5
end

-- G47: bloğun dünya merkezi (X, Z). Geçersiz girişte nil döner.
function ZoneService:GetBlockCenter(zone: Model, blockIndex: number): (number?, number?)
	if typeof(zone) ~= "Instance" or not zone.Parent or not isValidBlockIndex(blockIndex) then
		return nil, nil
	end
	local state = getState(zone)
	if not state then
		return nil, nil
	end
	return blockCenter(state, blockIndex)
end

-- G47: (fromX, fromZ) noktasına en yakın kuru bloğu seçer. Önce boş suyu minFraction * (blok kapasitesi)
-- kadar veya fazla olan bloklara bakar (eşit mesafede küçük blockIndex önce); yoksa boş suyu POUR_EPS'ten
-- büyük en yakın bloğu döndürür. Bölge tamamlandıysa ya da uygun blok yoksa nil.
function ZoneService:FindDryBlock(
	zone: Model,
	fromX: number,
	fromZ: number,
	minFraction: number,
	avoidList: { { Block: number?, X: number, Z: number, MinDist: number } }?
): (number?, number, number, number)
	if
		typeof(zone) ~= "Instance"
		or not zone.Parent
		or zone:GetAttribute("Completed") == true
		or type(fromX) ~= "number"
		or fromX ~= fromX
		or fromX == math.huge
		or fromX == -math.huge
		or type(fromZ) ~= "number"
		or fromZ ~= fromZ
		or fromZ == math.huge
		or fromZ == -math.huge
		or type(minFraction) ~= "number"
		or minFraction ~= minFraction
		or minFraction == math.huge
		or minFraction == -math.huge
	then
		return nil, 0, 0, 0
	end
	local state = getState(zone)
	if not state then
		return nil, 0, 0, 0
	end
	local progress = zone:GetAttribute("Progress") :: number
	if targetOf(zone) - progress - state.Frac <= POUR_EPS then
		return nil, 0, 0, 0
	end

	local fill, xs, zs = state.Fill, state.X, state.Z
	local G = CellCodec.GridSize
	local q = cellNeed(zone, state)
	local threshold = minFraction * (CELLS_PER_BLOCK * q) - WATER_EPS

	local hasAvoid = type(avoidList) == "table" and #avoidList > 0
	local claimed: { [number]: boolean }? = nil
	if hasAvoid and avoidList then
		claimed = {}
		for _, entry in avoidList do
			if type(entry.Block) == "number" then
				claimed[entry.Block] = true
			end
		end
	end

	-- 4 kademe öncelik: (1) sahipsiz + diğer dronelardan uzak + yeterince kuru,
	-- (2) sahipsiz + yeterince kuru, (3) sahipsiz + herhangi kuru, (4) tek kuru blok kaldıysa herhangi biri.
	local sepIdx: number?, sepD2, sepX, sepZ, sepFree = nil, math.huge, 0, 0, 0
	local bestIdx: number?, bestD2, bestX, bestZ, bestFree = nil, math.huge, 0, 0, 0
	local anyFreeIdx: number?, anyFreeD2, anyFreeX, anyFreeZ, anyFreeAmt = nil, math.huge, 0, 0, 0
	local anyIdx: number?, anyD2, anyX, anyZ, anyFree = nil, math.huge, 0, 0, 0

	for brow = 0, BLOCK_GRID - 1 do
		local r0 = brow * BLOCK_CELLS
		for bcol = 0, BLOCK_GRID - 1 do
			local c0 = bcol * BLOCK_CELLS
			local free = 0
			for dr = 0, BLOCK_CELLS - 1 do
				local rowBase = (r0 + dr) * G + c0 + 1
				for dc = 0, BLOCK_CELLS - 1 do
					local f = fill[rowBase + dc]
					if f < 1 then
						free += (1 - f) * q
					end
				end
			end
			if free > POUR_EPS then
				local blockIndex = brow * BLOCK_GRID + bcol + 1
				local iFirst = r0 * G + c0 + 1
				local iLast = (r0 + BLOCK_CELLS - 1) * G + (c0 + BLOCK_CELLS - 1) + 1
				local cx = (xs[iFirst] + xs[iLast]) * 0.5
				local cz = (zs[iFirst] + zs[iLast]) * 0.5
				local dx, dz = cx - fromX, cz - fromZ
				local d2 = dx * dx + dz * dz
				local isClaimed = claimed ~= nil and claimed[blockIndex] == true

				if not isClaimed then
					if free >= threshold then
						local separated = true
						if hasAvoid and avoidList then
							for _, entry in avoidList do
								local ax, az = cx - entry.X, cz - entry.Z
								if ax * ax + az * az < entry.MinDist * entry.MinDist then
									separated = false
									break
								end
							end
						end
						if separated and d2 < sepD2 then
							sepIdx, sepD2, sepX, sepZ, sepFree = blockIndex, d2, cx, cz, free
						end
						if not sepIdx and d2 < bestD2 then
							bestIdx, bestD2, bestX, bestZ, bestFree = blockIndex, d2, cx, cz, free
						end
					elseif not sepIdx and not bestIdx and d2 < anyFreeD2 then
						anyFreeIdx, anyFreeD2, anyFreeX, anyFreeZ, anyFreeAmt = blockIndex, d2, cx, cz, free
					end
				end
				if not sepIdx and not bestIdx and not anyFreeIdx and d2 < anyD2 then
					anyIdx, anyD2, anyX, anyZ, anyFree = blockIndex, d2, cx, cz, free
				end
			end
		end
	end

	if sepIdx then
		return sepIdx, sepX, sepZ, sepFree
	end
	if bestIdx then
		return bestIdx, bestX, bestZ, bestFree
	end
	if anyFreeIdx then
		return anyFreeIdx, anyFreeX, anyFreeZ, anyFreeAmt
	end
	if anyIdx then
		return anyIdx, anyX, anyZ, anyFree
	end
	return nil, 0, 0, 0
end

-- G47: verilen 2x2 bloğa kesirli su yazar (otomasyon yolu, seyrek yayın). Sığmayan su harcanmaz.
-- Progress tam sayı ve Leaves ile birebir olduğundan, hücrelere yazılan kesirli suyun tam sayıya ulaşmayan
-- artığı state.Frac içinde biriktirilir; böylece Σ fill × q = Progress + state.Frac değişmezi bozulmaz ve
-- küçük adımlardan su/Leaves kaybı ya da fazlası doğmaz.
-- Dönüş: charged (Progress'e eklenen tam sayı; çağıran bununla Leaves verir), poured (hücrelere yazılan su).
function ZoneService:AddBlockWater(zone: Model, blockIndex: number, amount: number): (number, number)
	if
		type(amount) ~= "number"
		or amount ~= amount
		or amount <= 0
		or amount == math.huge
		or typeof(zone) ~= "Instance"
		or not zone.Parent
		or zone:GetAttribute("Completed") == true
		or not isValidBlockIndex(blockIndex)
	then
		return 0, 0
	end
	local state = getState(zone)
	if not state then
		return 0, 0
	end

	local G = CellCodec.GridSize
	local brow = (blockIndex - 1) // BLOCK_GRID
	local bcol = (blockIndex - 1) % BLOCK_GRID
	local r0 = brow * BLOCK_CELLS
	local c0 = bcol * BLOCK_CELLS
	local fill = state.Fill
	local q = cellNeed(zone, state)
	local free = 0
	local k = 0
	for dr = 0, BLOCK_CELLS - 1 do
		local rowBase = (r0 + dr) * G + c0 + 1
		for dc = 0, BLOCK_CELLS - 1 do
			local idx = rowBase + dc
			k += 1
			blockOrder[k] = idx
			if fill[idx] < 1 then
				free += (1 - fill[idx]) * q
			end
		end
	end

	local target = targetOf(zone)
	local progress = zone:GetAttribute("Progress") :: number
	local frac = state.Frac
	local poured = math.min(amount, math.max(free, 0), target - progress - frac)
	if poured <= POUR_EPS then
		return 0, 0
	end

	frac += poured
	local charged = math.floor(frac + 1e-6)
	state.Frac = math.max(frac - charged, 0)

	local cx, cz = blockCenter(state, blockIndex)
	local changed = fillInOrder(state, q, blockOrder, poured)
	applyWater(zone, state, Vector3.new(cx, 0, cz), charged, false, changed)
	return charged, poured
end

function ZoneService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	SessionService = require(script.Parent:WaitForChild("SessionService"))
end

function ZoneService:Start()
	applyConfigRequired()
	SessionService.DesertLoaded:Connect(restoreFromDesert)
	local existing = DataService:GetDesert()
	if existing then
		restoreFromDesert(existing)
	end
	Players.PlayerRemoving:Connect(function(player)
		lastBrush[player] = nil
	end)
end

return ZoneService
