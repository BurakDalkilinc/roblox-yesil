-- StructureModels (G18, G19): yapıların low-poly modelleri. G18'de StructureService'teydi; G19'da sunucu
-- (gerçek model) ve istemci (yerleştirme hayaleti) aynı modeli kursun diye buraya taşındı.
-- Build(kind, parent, base, level): parent'a parçaları ekler. base: zeminde, yapının ön yüzü (-Z) yönünde CFrame.
-- Pompa "FxSpout" noktası ve "Rotor" modeli, fıskiye "Rotor/Nozzle*" kurar; efektleri istemci ekler
-- (StructureFxController). Parçalar çarpışmasız ve sorgulanamaz.
-- G37: seviyeye göre üç kademe (tahta, taş+metal, metal+bakır), hareketli gruplar "Mover" attribute'u taşır
-- (Rotor, Piston, Swirl). Parça bütçesi Lv5'te yapı başına ~30.

local StructuresConfig = require(script.Parent.Parent:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local GameConfig = require(script.Parent.Parent:WaitForChild("Config"):WaitForChild("GameConfig"))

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

-- Hareketli grup (G18, G37): Hub'ın yerel Y ekseni etrafında hareket eder. İstemci (StructureFxController) Working
-- iken attribute'lara göre günceller: SpinSpeed (derece/sn, sürekli dönüş), RockAngle + RockHz (sallanma),
-- BobAmp + BobHz (hubun yerel Y'sinde inip kalkma, stud). Hepsi isteğe bağlı, birlikte kullanılabilir.
local function newMover(parent: Instance, name: string, hubCF: CFrame, attrs: { [string]: number }): Model
	local mover = Instance.new("Model")
	mover.Name = name
	local hub = newPart(mover, "Hub", Enum.PartType.Block, Vector3.new(0.2, 0.2, 0.2), hubCF, Color3.new(1, 1, 1))
	hub.Transparency = 1
	hub.CastShadow = false
	mover.PrimaryPart = hub
	mover:SetAttribute("Mover", true)
	for key, value in attrs do
		mover:SetAttribute(key, value)
	end
	mover.Parent = parent
	return mover
end

local UPRIGHT = CFrame.Angles(0, 0, math.rad(90)) -- silindir eksenini dikey yapar

-- G37 renk ve malzeme paleti (Lv1-2 tahta ve ip, Lv3 taş + tahta + metal çember, Lv4-5 metal ve bakır)
local STONE = Color3.fromRGB(150, 140, 125)
local WOOD = Color3.fromRGB(139, 94, 60)
local WOOD_DARK = Color3.fromRGB(104, 70, 44)
local ROPE = Color3.fromRGB(205, 178, 120)
local IRON = Color3.fromRGB(95, 110, 125)
local STEEL = Color3.fromRGB(160, 175, 190)
local COPPER = Color3.fromRGB(200, 122, 64)
local GOLD = Color3.fromRGB(245, 195, 70)
local WATER = Color3.fromRGB(70, 190, 225)
local SAND = Color3.fromRGB(190, 165, 120)
local WOODM = Enum.Material.Wood
local METALM = Enum.Material.Metal
local SLATE = Enum.Material.Slate
local FABRIC = Enum.Material.Fabric

-- Kademeye göre (1 = tahta, 2 = taş + metal çember, 3 = metal ve bakır) seçim.
local function pick(tier: number, a: any, b: any, c: any): any
	return if tier == 1 then a elseif tier == 2 then b else c
end

local function levelTier(level: number): number
	local list = GameConfig.Visuals.Structures.TierOfLevel
	return list[math.clamp(level, 1, #list)]
end

-- s: boyut çarpanı. flag: seviye rengi. lv: seviye. tier: model kademesi.
local builders = {
	Pump = function(m: Instance, base: CFrame, s: number, flag: Color3, lv: number, tier: number)
		local V = GameConfig.Visuals.Structures
		local body = pick(tier, WOOD, WOOD, COPPER)
		local bodyMat = pick(tier, WOODM, WOODM, METALM)
		local trim = pick(tier, ROPE, IRON, STEEL)
		local trimMat = pick(tier, FABRIC, METALM, METALM)
		-- Kaide
		newPart(m, "Base", Enum.PartType.Block, Vector3.new(4.6, 0.6, 4.6) * s, base * CFrame.new(0, 0.3 * s, 0), pick(tier, WOOD_DARK, STONE, IRON), pick(tier, WOODM, SLATE, METALM))
		if tier == 3 then
			newPart(m, "BaseTrim", Enum.PartType.Block, Vector3.new(4.9, 0.2, 4.9) * s, base * CFrame.new(0, 0.68 * s, 0), COPPER, METALM)
		end
		-- Depo, çemberler (Lv1-2 ip, Lv3 demir, Lv4-5 çelik), su kapağı
		newPart(m, "Tank", Enum.PartType.Cylinder, Vector3.new(2.6, 3.2, 3.2) * s, base * CFrame.new(-0.4 * s, 2.2 * s, 0.4 * s) * UPRIGHT, body, bodyMat)
		newPart(m, "TankBand", Enum.PartType.Cylinder, Vector3.new(0.4, 3.4, 3.4) * s, base * CFrame.new(-0.4 * s, 2.7 * s, 0.4 * s) * UPRIGHT, trim, trimMat)
		newPart(m, "TankBand2", Enum.PartType.Cylinder, Vector3.new(0.4, 3.4, 3.4) * s, base * CFrame.new(-0.4 * s, 1.7 * s, 0.4 * s) * UPRIGHT, trim, trimMat)
		newPart(m, "TankCap", Enum.PartType.Cylinder, Vector3.new(0.3, 2.6, 2.6) * s, base * CFrame.new(-0.4 * s, 3.9 * s, 0.4 * s) * UPRIGHT, WATER, Enum.Material.Glass)
		if tier == 3 then -- Lv4-5: yan depo
			newPart(m, "Tank2", Enum.PartType.Cylinder, Vector3.new(2.2, 1.5, 1.5) * s, base * CFrame.new(-2.4 * s, 1.4 * s, 0.4 * s) * UPRIGHT, COPPER, METALM)
			newPart(m, "Tank2Band", Enum.PartType.Cylinder, Vector3.new(0.3, 1.65, 1.65) * s, base * CFrame.new(-2.4 * s, 1.9 * s, 0.4 * s) * UPRIGHT, STEEL, METALM)
		end
		-- Boru ve çıkış
		newPart(m, "Pipe", Enum.PartType.Block, Vector3.new(0.6, 0.6, 2.6) * s, base * CFrame.new(-0.4 * s, 1.1 * s, -1.6 * s), pick(tier, WOOD_DARK, IRON, COPPER), pick(tier, WOODM, METALM, METALM))
		newPart(m, "Spout", Enum.PartType.Block, Vector3.new(0.9, 0.3, 0.9) * s, base * CFrame.new(-0.4 * s, 0.9 * s, -3 * s), IRON, METALM)
		newPart(m, "Puddle", Enum.PartType.Cylinder, Vector3.new(0.12, 2.2, 2.2) * s, base * CFrame.new(-0.4 * s, 0.66 * s, -3 * s) * UPRIGHT, WATER, Enum.Material.Glass).Transparency = 0.25
		-- Bayrak direği (Lv5: altın süs)
		newPart(m, "Post", Enum.PartType.Block, Vector3.new(0.3, 4.6, 0.3) * s, base * CFrame.new(1.7 * s, 2.9 * s, 1.7 * s), pick(tier, WOOD, WOOD, IRON), pick(tier, WOODM, WOODM, METALM))
		newPart(m, "Flag", Enum.PartType.Block, Vector3.new(1.1, 0.7, 0.1) * s, base * CFrame.new(2.25 * s, 4.9 * s, 1.7 * s), flag)
		if lv >= 5 then
			newPart(m, "Finial", Enum.PartType.Ball, Vector3.new(0.6, 0.6, 0.6) * s, base * CFrame.new(1.7 * s, 5.4 * s, 1.7 * s), GOLD, METALM)
		end
		-- Su çarkı (Lv4-5 daha büyük). Çalışırken döner.
		local wk = pick(tier, 1, 1, 1.12)
		local wheelCF = base * CFrame.new(2.2 * s, 2.2 * s, 0)
		local rotor = newMover(m, "Rotor", wheelCF * CFrame.Angles(0, 0, math.rad(90)), { SpinSpeed = V.WheelSpin + V.WheelSpinPerLevel * (lv - 1) })
		newPart(rotor, "Wheel", Enum.PartType.Cylinder, Vector3.new(0.3, 3.4 * wk, 3.4 * wk) * s, wheelCF, pick(tier, WOOD, WOOD, COPPER), pick(tier, WOODM, WOODM, METALM))
		if tier >= 2 then -- metal çember
			newPart(rotor, "Rim", Enum.PartType.Cylinder, Vector3.new(0.2, 3.75 * wk, 3.75 * wk) * s, wheelCF, pick(tier, IRON, IRON, STEEL), METALM)
		end
		newPart(rotor, "Axle", Enum.PartType.Cylinder, Vector3.new(0.9, 0.6, 0.6) * s, wheelCF, IRON, METALM)
		for k = 0, 5 do
			local a = CFrame.Angles(math.rad(60 * k), 0, 0)
			newPart(rotor, "Paddle" .. k, Enum.PartType.Block, Vector3.new(0.35, 1, 1.1) * s, wheelCF * a * CFrame.new(0, 1.75 * wk * s, 0), pick(tier, WOOD_DARK, WOOD_DARK, COPPER), pick(tier, WOODM, WOODM, METALM))
		end
		-- Pompa kolu: depo kapağının üstünde sallanır
		newPart(m, "Fulcrum", Enum.PartType.Block, Vector3.new(0.5, 1, 0.5) * s, base * CFrame.new(-0.4 * s, 4.55 * s, 0.4 * s), pick(tier, WOOD, IRON, STEEL), pick(tier, WOODM, METALM, METALM))
		local pistonCF = base * CFrame.new(-0.4 * s, 5.05 * s, 0.4 * s)
		local piston = newMover(m, "Piston", pistonCF * CFrame.Angles(math.rad(90), 0, 0), { RockAngle = V.PistonAngle, RockHz = V.PistonHz + V.PistonHzPerLevel * (lv - 1) })
		newPart(piston, "Beam", Enum.PartType.Block, Vector3.new(4, 0.3, 0.45) * s, pistonCF, pick(tier, WOOD, WOOD, COPPER), pick(tier, WOODM, WOODM, METALM))
		newPart(piston, "Weight", Enum.PartType.Ball, Vector3.new(0.9, 0.9, 0.9) * s * pick(tier, 1, 1, 1.2), pistonCF * CFrame.new(1.9 * s, 0, 0), pick(tier, STONE, IRON, STEEL), pick(tier, SLATE, METALM, METALM))
		newPart(piston, "Rod", Enum.PartType.Block, Vector3.new(0.2, 1.9, 0.2) * s, pistonCF * CFrame.new(-1.85 * s, -0.95 * s, 0), pick(tier, ROPE, IRON, STEEL), pick(tier, FABRIC, METALM, METALM))
		-- Efekt noktaları (parçacıkları istemci ekler)
		newFxPoint(m, "FxSpout", base * CFrame.new(-0.4 * s, 0.85 * s, -3 * s))
		newFxPoint(m, "FxTank", base * CFrame.new(0.4 * s, 4.15 * s, 1.0 * s))
	end,
	Sprinkler = function(m: Instance, base: CFrame, s: number, flag: Color3, lv: number, tier: number)
		local V = GameConfig.Visuals.Structures
		-- Kaide, direk, halat sargısı (Lv1-2), yan boru ve depo (Lv4-5)
		newPart(m, "Base", Enum.PartType.Cylinder, Vector3.new(0.6, 3.6, 3.6) * s, base * CFrame.new(0, 0.3 * s, 0) * UPRIGHT, pick(tier, WOOD_DARK, STONE, STONE), pick(tier, WOODM, SLATE, SLATE))
		if tier == 3 then
			newPart(m, "BaseRing", Enum.PartType.Cylinder, Vector3.new(0.25, 3.85, 3.85) * s, base * CFrame.new(0, 0.62 * s, 0) * UPRIGHT, COPPER, METALM)
			newPart(m, "SidePipe", Enum.PartType.Cylinder, Vector3.new(1.5, 0.4, 0.4) * s, base * CFrame.new(1.1 * s, 1.05 * s, 0), IRON, METALM)
		end
		newPart(m, "BaseTop", Enum.PartType.Cylinder, Vector3.new(0.4, 2.4, 2.4) * s, base * CFrame.new(0, 0.8 * s, 0) * UPRIGHT, WATER, Enum.Material.Glass)
		newPart(m, "Pole", Enum.PartType.Cylinder, Vector3.new(3.4, 0.5, 0.5) * s, base * CFrame.new(0, 2.5 * s, 0) * UPRIGHT, pick(tier, WOOD, IRON, COPPER), pick(tier, WOODM, METALM, METALM))
		newPart(m, "Collar", Enum.PartType.Cylinder, Vector3.new(0.5, 1.2, 1.2) * s, base * CFrame.new(0, 1.2 * s, 0) * UPRIGHT, flag)
		if tier == 1 then
			newPart(m, "RopeWrap", Enum.PartType.Cylinder, Vector3.new(0.7, 0.62, 0.62) * s, base * CFrame.new(0, 3.1 * s, 0) * UPRIGHT, ROPE, FABRIC)
		elseif tier == 2 then
			newPart(m, "PoleBand", Enum.PartType.Cylinder, Vector3.new(0.35, 0.7, 0.7) * s, base * CFrame.new(0, 3.1 * s, 0) * UPRIGHT, STEEL, METALM)
		else
			newPart(m, "Reservoir", Enum.PartType.Cylinder, Vector3.new(1.5, 1.6, 1.6) * s, base * CFrame.new(0, 2.3 * s, 0) * UPRIGHT, COPPER, METALM)
			newPart(m, "ReservoirBand", Enum.PartType.Cylinder, Vector3.new(0.25, 1.75, 1.75) * s, base * CFrame.new(0, 2.3 * s, 0) * UPRIGHT, STEEL, METALM)
		end
		if lv >= 5 then
			newPart(m, "Finial", Enum.PartType.Ball, Vector3.new(0.65, 0.65, 0.65) * s, base * CFrame.new(0, 5.25 * s, 0), GOLD, METALM)
		end
		-- Dönen baş: 4 kollu. Lv4-5 daha büyük baş ve uzun kollar. Namlular dışa ve yukarı bakar.
		local hk = pick(tier, 1, 1, 1.15)
		local top = base * CFrame.new(0, 4.5 * s, 0)
		local rotor = newMover(m, "Rotor", top, { SpinSpeed = V.SprinklerSpin + V.SprinklerSpinPerLevel * (lv - 1) })
		newPart(rotor, "Head", Enum.PartType.Cylinder, Vector3.new(0.7, 1.6 * hk, 1.6 * hk) * s, top * UPRIGHT, pick(tier, WOOD, flag, COPPER), pick(tier, WOODM, Enum.Material.SmoothPlastic, METALM))
		for k = 1, 4 do
			local yaw = top * CFrame.Angles(0, math.rad(90 * k), 0)
			newPart(rotor, "Arm" .. k, Enum.PartType.Block, Vector3.new(0.3, 0.3, 2 * hk) * s, yaw * CFrame.new(0, 0, -1.3 * hk * s), pick(tier, WOOD_DARK, IRON, STEEL), pick(tier, WOODM, METALM, METALM))
			newPart(rotor, "Nozzle" .. k, Enum.PartType.Ball, Vector3.new(0.6, 0.6, 0.6) * s, yaw * CFrame.new(0, 0, -2.4 * hk * s) * CFrame.Angles(math.rad(35), 0, 0), pick(tier, WATER, WATER, COPPER), pick(tier, Enum.Material.Glass, Enum.Material.Glass, METALM))
		end
	end,
	Canal = function(m: Instance, base: CFrame, s: number, flag: Color3, lv: number, tier: number)
		local V = GameConfig.Visuals.Structures
		-- G21: dolum havuzu. Sekizgen havuz (Lv1-2 tahta, Lv3 taş + metal kayış, Lv4-5 demir + bakır kenar), ortada su yüzeyi.
		-- Bağlı değilken sunucu "Water"ı gizler (kuru havuz), istemci dalga çizgisini de gizler.
		-- "FillArea": görünmez, çarpışmasız dolum alanı (oyuncunun gövdesi girer). Sunucu WaterService bunu kullanır.
		newPart(m, "Bed", Enum.PartType.Cylinder, Vector3.new(0.3, 7.4, 7.4) * s, base * CFrame.new(0, 0.15 * s, 0) * UPRIGHT, SAND)
		for k = 0, 7 do
			local a = CFrame.Angles(0, math.rad(45 * k), 0)
			local wallCF = base * a * CFrame.new(0, 0.45 * s, -3.3 * s)
			newPart(m, "Wall" .. k, Enum.PartType.Block, Vector3.new(3.0, 0.9, 0.6) * s, wallCF, pick(tier, WOOD, STONE, IRON), pick(tier, WOODM, SLATE, METALM))
			if tier == 2 then
				newPart(m, "Strap" .. k, Enum.PartType.Block, Vector3.new(0.3, 0.95, 0.66) * s, wallCF, IRON, METALM)
			elseif tier == 3 then
				newPart(m, "Cap" .. k, Enum.PartType.Block, Vector3.new(3.05, 0.14, 0.72) * s, base * a * CFrame.new(0, 0.97 * s, -3.3 * s), COPPER, METALM)
			end
		end
		newPart(m, "Water", Enum.PartType.Cylinder, Vector3.new(0.15, 6, 6) * s, base * CFrame.new(0, 0.5 * s, 0) * UPRIGHT, WATER, Enum.Material.Glass).Transparency = 0.2
		-- Dalga çizgileri: su yüzeyinde yavaş döner ve hafif inip kalkar
		local swirlCF = base * CFrame.new(0, 0.62 * s, 0)
		local swirl = newMover(m, "Swirl", swirlCF, { SpinSpeed = V.CanalSwirlSpin, BobAmp = V.CanalBob * s, BobHz = V.CanalBobHz })
		for k = 0, 2 do
			local bar = newPart(swirl, "Wave" .. k, Enum.PartType.Block, Vector3.new(4.4, 0.03, 0.22) * s, swirlCF * CFrame.Angles(0, math.rad(60 * k), 0), Color3.fromRGB(215, 245, 255))
			bar.Transparency = 0.55
			bar.CastShadow = false
		end
		-- Giriş oluğu: duvarın üstünden havuza su akar
		newPart(m, "Inlet", Enum.PartType.Block, Vector3.new(0.8, 0.3, 1.5) * s, base * CFrame.new(0, 1.05 * s, -3.0 * s), pick(tier, WOOD_DARK, STONE, COPPER), pick(tier, WOODM, SLATE, METALM))
		newFxPoint(m, "FxInlet", base * CFrame.new(0, 1.0 * s, -2.3 * s) * CFrame.Angles(0, math.pi, 0))
		local fill = newPart(m, "FillArea", Enum.PartType.Block, Vector3.new(6, 3.4, 6) * s, base * CFrame.new(0, 1.7 * s, 0), WATER)
		fill.Transparency = 1
		fill.CastShadow = false
		newPart(m, "Post", Enum.PartType.Block, Vector3.new(0.4, 2.4, 0.4) * s, base * CFrame.new(3.6 * s, 1.2 * s, 3.6 * s), pick(tier, WOOD, WOOD, IRON), pick(tier, WOODM, WOODM, METALM))
		newPart(m, "Flag", Enum.PartType.Block, Vector3.new(0.9, 0.6, 0.1) * s, base * CFrame.new(4.1 * s, 2.2 * s, 3.6 * s), flag)
		if lv >= 5 then
			newPart(m, "Finial", Enum.PartType.Ball, Vector3.new(0.55, 0.55, 0.55) * s, base * CFrame.new(3.6 * s, 2.55 * s, 3.6 * s), GOLD, METALM)
		end
	end,
	WaterTower = function(m: Instance, base: CFrame, s: number, flag: Color3, lv: number, tier: number)
		-- G44: dört ayaklı kule, üstte depo. Su seviyesi iki parçayla görünür: depodaki su yüzeyi ("Water", yukarıdan)
		-- ve önde dikey gösterge camındaki su ("Gauge", yerden). Sunucu (Structures/WaterTower) ikisini doluluğa göre
		-- LevelCF (dip çerçevesi) ve LevelLen (en çok yükseklik) attribute'larıyla yerleştirir.
		local legC = pick(tier, WOOD, STONE, IRON)
		local legM = pick(tier, WOODM, SLATE, METALM)
		local brace = pick(tier, ROPE, IRON, STEEL)
		local braceM = pick(tier, FABRIC, METALM, METALM)
		local tankC = pick(tier, WOOD, WOOD_DARK, COPPER)
		local tankM = pick(tier, WOODM, WOODM, METALM)
		local legH = 6.2
		local tankY = legH + 1.6 -- depo merkezi
		local tankH, tankD = 3.2, 5.2
		newPart(m, "Base", Enum.PartType.Block, Vector3.new(6, 0.4, 6) * s, base * CFrame.new(0, 0.2 * s, 0), pick(tier, WOOD_DARK, STONE, IRON), pick(tier, WOODM, SLATE, METALM))
		for k = 0, 3 do
			local a = CFrame.Angles(0, math.rad(90 * k + 45), 0)
			newPart(m, "Leg" .. k, Enum.PartType.Block, Vector3.new(0.5, legH, 0.5) * s, base * a * CFrame.new(0, (0.4 + legH / 2) * s, -2.6 * s), legC, legM)
			newPart(m, "Brace" .. k, Enum.PartType.Block, Vector3.new(3.4, 0.25, 0.25) * s, base * CFrame.Angles(0, math.rad(90 * k), 0) * CFrame.new(0, 3.2 * s, -1.84 * s), brace, braceM)
		end
		newPart(m, "Deck", Enum.PartType.Block, Vector3.new(5.6, 0.3, 5.6) * s, base * CFrame.new(0, (legH + 0.4) * s, 0), pick(tier, WOOD_DARK, WOOD_DARK, IRON), pick(tier, WOODM, WOODM, METALM))
		newPart(m, "Tank", Enum.PartType.Cylinder, Vector3.new(tankH, tankD, tankD) * s, base * CFrame.new(0, tankY * s, 0) * UPRIGHT, tankC, tankM)
		for i, y in { tankY - 1, tankY + 1 } do
			newPart(m, "TankBand" .. i, Enum.PartType.Cylinder, Vector3.new(0.3, tankD + 0.2, tankD + 0.2) * s, base * CFrame.new(0, y * s, 0) * UPRIGHT, brace, braceM)
		end
		-- Üst: açık ağız (içindeki su yüzeyi yukarıdan görünür), Lv4-5 bakır çatı halkası
		newPart(m, "Rim", Enum.PartType.Cylinder, Vector3.new(0.25, tankD + 0.3, tankD + 0.3) * s, base * CFrame.new(0, (tankY + tankH / 2) * s, 0) * UPRIGHT, pick(tier, WOOD_DARK, IRON, COPPER), pick(tier, WOODM, METALM, METALM))
		local bottom = tankY - tankH / 2 + 0.15
		local top = tankY + tankH / 2 - 0.1
		local water = newPart(m, "Water", Enum.PartType.Cylinder, Vector3.new(0.12, tankD - 0.25, tankD - 0.25) * s, base * CFrame.new(0, top * s, 0) * UPRIGHT, WATER, Enum.Material.Glass)
		water.Transparency = 0.15
		water.CastShadow = false
		water:SetAttribute("LevelCF", base * CFrame.new(0, bottom * s, 0) * UPRIGHT)
		water:SetAttribute("LevelLen", (top - bottom) * s)
		-- Gösterge: önde (-Z) koyu çerçeve + içinde yükselen su
		local gaugeZ = -(tankD / 2 + 0.12)
		newPart(m, "GaugeFrame", Enum.PartType.Block, Vector3.new(0.7, tankH, 0.12) * s, base * CFrame.new(0, tankY * s, gaugeZ * s), Color3.fromRGB(45, 45, 50), METALM)
		local gauge = newPart(m, "Gauge", Enum.PartType.Block, Vector3.new(0.45, tankH - 0.3, 0.14) * s, base * CFrame.new(0, tankY * s, (gaugeZ - 0.02) * s), WATER, Enum.Material.Neon)
		gauge.CastShadow = false
		gauge:SetAttribute("LevelCF", base * CFrame.new(0, (tankY - tankH / 2 + 0.15) * s, (gaugeZ - 0.02) * s))
		gauge:SetAttribute("LevelLen", (tankH - 0.3) * s)
		-- Doldurma ağzı: depodan aşağı inen boru ve musluk (oyuncu kabını burada doldurur)
		newPart(m, "DownPipe", Enum.PartType.Cylinder, Vector3.new(legH - 1.5, 0.45, 0.45) * s, base * CFrame.new(2.0 * s, (1.9 + (legH - 1.5) / 2) * s, -2.0 * s) * UPRIGHT, pick(tier, WOOD_DARK, IRON, COPPER), pick(tier, WOODM, METALM, METALM))
		newPart(m, "Tap", Enum.PartType.Block, Vector3.new(0.6, 0.35, 0.9) * s, base * CFrame.new(2.0 * s, 1.85 * s, -2.35 * s), IRON, METALM)
		newPart(m, "Basin", Enum.PartType.Cylinder, Vector3.new(0.5, 1.8, 1.8) * s, base * CFrame.new(2.0 * s, 0.65 * s, -2.6 * s) * UPRIGHT, pick(tier, WOOD, STONE, STEEL), pick(tier, WOODM, SLATE, METALM))
		newFxPoint(m, "FxTap", base * CFrame.new(2.0 * s, 1.6 * s, -2.55 * s))
		-- Bayrak
		newPart(m, "Post", Enum.PartType.Block, Vector3.new(0.25, 2.2, 0.25) * s, base * CFrame.new(0, (tankY + tankH / 2 + 1.1) * s, 0), pick(tier, WOOD, WOOD, IRON), pick(tier, WOODM, WOODM, METALM))
		newPart(m, "Flag", Enum.PartType.Block, Vector3.new(1.1, 0.7, 0.1) * s, base * CFrame.new(0.55 * s, (tankY + tankH / 2 + 1.8) * s, 0), flag)
		if lv >= 5 then
			newPart(m, "Finial", Enum.PartType.Ball, Vector3.new(0.55, 0.55, 0.55) * s, base * CFrame.new(0, (tankY + tankH / 2 + 2.4) * s, 0), GOLD, METALM)
		end
	end,
	Faucet = function(m: Instance, base: CFrame, s: number, flag: Color3, lv: number, tier: number)
		-- Kompakt çöl musluğu: taş/ahşap kaide, dikey boru, kıvrık pirinç/demir musluk ağzı, kırmızı vana çarkı ve alt lavabo.
		-- Boruya bağlıyken Water görünür ve FxSpout'tan lavaboya su akar; oyuncu FillArea içinde kabını doldurur.
		local baseC = pick(tier, WOOD_DARK, STONE, IRON)
		local baseM = pick(tier, WOODM, SLATE, METALM)
		local pipeC = pick(tier, IRON, STEEL, COPPER)
		local valveC = Color3.fromRGB(205, 58, 48)

		-- Kaide + alt yakalama teknesi
		newPart(m, "Pad", Enum.PartType.Cylinder, Vector3.new(0.32, 3.8, 3.8) * s, base * CFrame.new(0, 0.16 * s, 0) * UPRIGHT, baseC, baseM)
		newPart(m, "BasinRim", Enum.PartType.Cylinder, Vector3.new(0.65, 2.35, 2.35) * s, base * CFrame.new(0, 0.62 * s, -0.55 * s) * UPRIGHT, pick(tier, WOOD, STONE, STEEL), pick(tier, WOODM, SLATE, METALM))
		newPart(m, "BasinBed", Enum.PartType.Cylinder, Vector3.new(0.45, 1.95, 1.95) * s, base * CFrame.new(0, 0.52 * s, -0.55 * s) * UPRIGHT, SAND)
		local water = newPart(m, "Water", Enum.PartType.Cylinder, Vector3.new(0.12, 1.92, 1.92) * s, base * CFrame.new(0, 0.84 * s, -0.55 * s) * UPRIGHT, WATER, Enum.Material.Glass)
		water.Transparency = 0.2
		water.CastShadow = false

		-- Dikey musluk sütunu + boru bağlantı flanşı
		newPart(m, "Flange", Enum.PartType.Cylinder, Vector3.new(0.35, 0.95, 0.95) * s, base * CFrame.new(0, 0.45 * s, 0.95 * s) * UPRIGHT, pipeC, METALM)
		newPart(m, "StandPipe", Enum.PartType.Cylinder, Vector3.new(2.9, 0.52, 0.52) * s, base * CFrame.new(0, 1.85 * s, 0.95 * s) * UPRIGHT, pipeC, METALM)
		newPart(m, "Elbow", Enum.PartType.Ball, Vector3.new(0.64, 0.64, 0.64) * s, base * CFrame.new(0, 3.25 * s, 0.95 * s), pipeC, METALM)

		-- Yatay musluk boynu + aşağı bakan ağız
		newPart(m, "SpoutArm", Enum.PartType.Cylinder, Vector3.new(1.55, 0.42, 0.42) * s, base * CFrame.new(0, 3.25 * s, 0.20 * s) * CFrame.Angles(0, math.rad(90), 0), pipeC, METALM)
		newPart(m, "SpoutTip", Enum.PartType.Cylinder, Vector3.new(0.58, 0.36, 0.36) * s, base * CFrame.new(0, 2.98 * s, -0.55 * s) * UPRIGHT, pick(tier, STEEL, COPPER, GOLD), METALM)

		-- Üst vana çarkı (klasik kırmızı / altın musluk vanası)
		newPart(m, "ValveStem", Enum.PartType.Cylinder, Vector3.new(0.45, 0.22, 0.22) * s, base * CFrame.new(0, 3.65 * s, 0.95 * s) * UPRIGHT, STEEL, METALM)
		newPart(m, "ValveBar1", Enum.PartType.Block, Vector3.new(1.05, 0.16, 0.18) * s, base * CFrame.new(0, 3.92 * s, 0.95 * s), valveC, METALM)
		newPart(m, "ValveBar2", Enum.PartType.Block, Vector3.new(0.18, 0.16, 1.05) * s, base * CFrame.new(0, 3.92 * s, 0.95 * s), valveC, METALM)
		newPart(m, "ValveCap", Enum.PartType.Ball, Vector3.new(0.28, 0.28, 0.28) * s, base * CFrame.new(0, 3.95 * s, 0.95 * s), GOLD, METALM)

		-- Seviye bayrağı (arka yan)
		newPart(m, "Post", Enum.PartType.Block, Vector3.new(0.24, 1.8, 0.24) * s, base * CFrame.new(1.35 * s, 1.05 * s, 1.15 * s), pick(tier, WOOD, WOOD, IRON), pick(tier, WOODM, WOODM, METALM))
		newPart(m, "Flag", Enum.PartType.Block, Vector3.new(0.75, 0.48, 0.1) * s, base * CFrame.new(1.75 * s, 1.75 * s, 1.15 * s), flag)
		if lv >= 5 then
			newPart(m, "Finial", Enum.PartType.Ball, Vector3.new(0.42, 0.42, 0.42) * s, base * CFrame.new(1.35 * s, 2.08 * s, 1.15 * s), GOLD, METALM)
		end

		-- Su akış efekti noktası + dolum alanı
		newFxPoint(m, "FxSpout", base * CFrame.new(0, 2.68 * s, -0.55 * s))
		local fill = newPart(m, "FillArea", Enum.PartType.Block, Vector3.new(5.8, 4.0, 5.8) * s, base * CFrame.new(0, 2.0 * s, -0.3 * s), WATER)
		fill.Transparency = 1
		fill.CastShadow = false
	end,
}

-- G44: su kulesinin doluluk göstergesi (frac 0..1). Sunucu kule işleyicisinden çağırır; hayalet çağırmaz.
function StructureModels.SetTowerLevel(visual: Instance, frac: number)
	frac = math.clamp(frac, 0, 1)
	for _, name in { "Water", "Gauge" } do
		local part = visual:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			local cf = part:GetAttribute("LevelCF")
			local len = part:GetAttribute("LevelLen")
			if typeof(cf) == "CFrame" and type(len) == "number" then
				local hide = frac < 0.02
				local want = if hide then 1 elseif name == "Water" then 0.15 else 0
				if part.Transparency ~= want then
					part.Transparency = want
				end
				if not hide then
					if name == "Water" then
						part.CFrame = cf + Vector3.yAxis * (len * frac)
					else
						local h = math.max(len * frac, 0.05)
						part.Size = Vector3.new(part.Size.X, h, part.Size.Z)
						part.CFrame = cf + Vector3.yAxis * (h / 2)
					end
				end
			end
		end
	end
end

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
	build(parent, base, s, flag, lv, levelTier(lv))
	return true
end

-- Boru parçası (G20): tek silindir "Body" + iki uçta küçük bağlantı halkası ("JointA", "JointB").
-- Yoksa kurar, varsa yerini günceller (hayalet her karede çağırır). Parçalar çarpışmasız, sorgusuz.
-- G37: borunun gövde çerçevesi ve uzunluğu (istemci animasyonu ve akış çizgisi de aynı hesabı kullanır).
function StructureModels.PipeFrame(ax: number, az: number, bx: number, bz: number): (CFrame, number, Vector3, Vector3)
	local P = StructuresConfig.Pipe
	local a = Vector3.new(ax, P.Height, az)
	local b = Vector3.new(bx, P.Height, bz)
	local len = math.max((b - a).Magnitude, 0.05)
	local mid = (a + b) / 2
	-- Silindirin ekseni X: CFrame.lookAt -Z'yi hatta çevirir, 90° Y dönüşüyle X hatta gelir.
	local cf = (if (b - a).Magnitude > 1e-3 then CFrame.lookAt(mid, b) else CFrame.new(mid)) * CFrame.Angles(0, math.rad(90), 0)
	return cf, len, a, b
end

function StructureModels.SetPipe(parent: Instance, ax: number, az: number, bx: number, bz: number, color: Color3)
	local P = StructuresConfig.Pipe
	local cf, len, a, b = StructureModels.PipeFrame(ax, az, bx, bz)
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
