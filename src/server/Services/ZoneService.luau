-- ZoneService (G04, G10): bölge tespiti, karo bazlı su dağıtımı, tamamlanma, bonus, bitkiler.
-- Karo durumu sunucudadır; istemciye bölge attribute'larıyla (Tiles1..K, PourPoint) yayınlanır,
-- renkler istemcide çizilir (ZoneController).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local TileCodec = require(Shared:WaitForChild("Util"):WaitForChild("TileCodec"))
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

local function newPart(parent: Instance, name: string, shape: Enum.PartType, size: Vector3, cf: CFrame, color: Color3)
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = shape
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function pick(rng: Random, list: { Color3 }): Color3
	return list[rng:NextInteger(1, #list)]
end

-- Silindirin ekseni X'tedir; dikey durması için Z etrafında 90 derece döndürülür.
local UPRIGHT = CFrame.Angles(0, 0, math.rad(90))

local function buildTree(parent: Instance, rng: Random, pos: Vector3, s: number, fruit: boolean?)
	local model = Instance.new("Model")
	model.Name = if fruit then "FruitTree" else "Tree"
	local h = rng:NextNumber(5, 7.5) * s
	local trunk = newPart(model, "Trunk", Enum.PartType.Cylinder, Vector3.new(h, 1.1 * s, 1.1 * s), CFrame.new(pos + Vector3.new(0, h / 2, 0)) * UPRIGHT, GameConfig.TrunkColor)
	trunk.CanCollide = true
	local leaf = pick(rng, GameConfig.LeafColors)
	if fruit or rng:NextInteger(1, 2) == 1 then
		local d = rng:NextNumber(4.5, 6) * s
		local center = pos + Vector3.new(0, h + d * 0.3, 0)
		newPart(model, "Canopy", Enum.PartType.Ball, Vector3.new(d, d * 0.9, d), CFrame.new(center), leaf)
		if fruit then
			-- Meyveler: tacın yüzeyine dağılmış küçük toplar.
			local fd = 0.9 * s
			for k = 1, 5 do
				local yaw = rng:NextNumber(0, math.pi * 2)
				local pitch = rng:NextNumber(-0.2, 0.9)
				local dir = Vector3.new(math.cos(yaw) * math.cos(pitch), math.sin(pitch), math.sin(yaw) * math.cos(pitch))
				newPart(model, "Fruit" .. k, Enum.PartType.Ball, Vector3.new(fd, fd, fd), CFrame.new(center + dir * (d * 0.46)), pick(rng, GameConfig.FruitColors))
			end
		end
	else
		-- low-poly çam: üst üste iki döndürülmüş blok
		local d = rng:NextNumber(4.5, 5.5) * s
		local yaw = CFrame.Angles(0, math.rad(45), 0)
		newPart(model, "CanopyLow", Enum.PartType.Block, Vector3.new(d, d * 0.7, d), CFrame.new(pos + Vector3.new(0, h + 0.2, 0)) * yaw, leaf)
		newPart(model, "CanopyHigh", Enum.PartType.Block, Vector3.new(d * 0.6, d * 0.6, d * 0.6), CFrame.new(pos + Vector3.new(0, h + d * 0.7, 0)) * yaw, leaf)
	end
	model.Parent = parent
	return model
end

-- Palmiye: uzun gövde + tepeden sarkan yassı yapraklar (low-poly).
local function buildPalm(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "Palm"
	local h = rng:NextNumber(7, 9.5) * s
	local trunk = newPart(model, "Trunk", Enum.PartType.Cylinder, Vector3.new(h, 0.9 * s, 0.9 * s), CFrame.new(pos + Vector3.new(0, h / 2, 0)) * UPRIGHT, GameConfig.TrunkColor)
	trunk.CanCollide = true
	local top = pos + Vector3.new(0, h, 0)
	local leaf = pick(rng, GameConfig.LeafColors)
	local count = GameConfig.PalmFrondCount
	local len = rng:NextNumber(4.2, 5.2) * s
	local yaw0 = rng:NextNumber(0, math.pi * 2)
	for k = 1, count do
		local yaw = yaw0 + (k - 1) * (math.pi * 2 / count)
		local cf = CFrame.new(top) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(0, 0, math.rad(-22)) * CFrame.new(len / 2, 0, 0)
		newPart(model, "Frond" .. k, Enum.PartType.Block, Vector3.new(len, 0.25 * s, 1.3 * s), cf, leaf)
	end
	model.Parent = parent
	return model
end

local function buildBush(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "Bush"
	local d = rng:NextNumber(2.4, 3.4) * s
	newPart(model, "Body", Enum.PartType.Ball, Vector3.new(d, d * 0.7, d), CFrame.new(pos + Vector3.new(0, d * 0.3, 0)), pick(rng, GameConfig.LeafColors))
	model.Parent = parent
	return model
end

local function buildFlower(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "Flower"
	local h = rng:NextNumber(GameConfig.FlowerStemHeight.Min, GameConfig.FlowerStemHeight.Max) * s
	local w = GameConfig.FlowerStemWidth
	local d = GameConfig.FlowerBloomSize * s
	newPart(model, "Stem", Enum.PartType.Cylinder, Vector3.new(h, w, w), CFrame.new(pos + Vector3.new(0, h / 2, 0)) * UPRIGHT, GameConfig.LeafColors[2])
	newPart(model, "Bloom", Enum.PartType.Ball, Vector3.new(d, d, d), CFrame.new(pos + Vector3.new(0, h + d * 0.3, 0)), pick(rng, GameConfig.FlowerColors))
	model.Parent = parent
	return model
end

-- G33: yeni türler. Hepsi az parçalı ve CanQuery=false (newPart). Renk çeşitliliği Visuals.PlantTints'ten.
local function tint(rng: Random, color: Color3): Color3
	local k = GameConfig.Visuals.PlantTint
	return Color3.new(
		math.clamp(color.R * (1 + rng:NextNumber(-k, k)), 0, 1),
		math.clamp(color.G * (1 + rng:NextNumber(-k, k)), 0, 1),
		math.clamp(color.B * (1 + rng:NextNumber(-k, k)), 0, 1)
	)
end

-- Uzun ot: birkaç ince, hafif yatık bıçak.
local function buildTallGrass(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "TallGrass"
	local base = tint(rng, pick(rng, GameConfig.Visuals.GrassBladeColors))
	for k = 1, GameConfig.Visuals.TallGrassBlades do
		local h = rng:NextNumber(2.2, 3.6) * s
		local yaw = rng:NextNumber(0, math.pi * 2)
		local lean = math.rad(rng:NextNumber(4, 22))
		local off = Vector3.new(rng:NextNumber(-0.5, 0.5), 0, rng:NextNumber(-0.5, 0.5)) * s
		local cf = CFrame.new(pos + off) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(0, 0, lean) * CFrame.new(0, h / 2, 0)
		newPart(model, "Blade" .. k, Enum.PartType.Block, Vector3.new(0.32 * s, h, 0.1 * s), cf, tint(rng, base))
	end
	model.Parent = parent
	return model
end

-- Çalı kümesi: üst üste binen 3 farklı yeşil top.
local function buildShrub(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "Shrub"
	for k = 1, 3 do
		local d = rng:NextNumber(1.6, 2.6) * s
		local off = Vector3.new(rng:NextNumber(-1.1, 1.1), 0, rng:NextNumber(-1.1, 1.1)) * s
		newPart(model, "Lobe" .. k, Enum.PartType.Ball, Vector3.new(d, d * 0.75, d), CFrame.new(pos + off + Vector3.new(0, d * 0.28, 0)), tint(rng, pick(rng, GameConfig.LeafColors)))
	end
	model.Parent = parent
	return model
end

-- Çöl çiçeği: alçak yeşil kaide üstünde renkli küçük çiçek başları.
local function buildBloom(parent: Instance, rng: Random, pos: Vector3, s: number)
	local model = Instance.new("Model")
	model.Name = "Bloom"
	local d = rng:NextNumber(1.2, 1.7) * s
	newPart(model, "Cushion", Enum.PartType.Ball, Vector3.new(d, d * 0.55, d), CFrame.new(pos + Vector3.new(0, d * 0.15, 0)), tint(rng, GameConfig.LeafColors[2]))
	local color = pick(rng, GameConfig.FlowerColors)
	for k = 1, 4 do
		local fd = rng:NextNumber(0.45, 0.7) * s
		local off = Vector3.new(rng:NextNumber(-0.5, 0.5), d * 0.3 + rng:NextNumber(0, 0.3), rng:NextNumber(-0.5, 0.5)) * s
		newPart(model, "Head" .. k, Enum.PartType.Ball, Vector3.new(fd, fd, fd), CFrame.new(pos + off), tint(rng, color))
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


-- Karo durumu (G10) ------------------------------------------------------
-- Sunucuda her bölge için karo başına doluluk oranı (0..1) tutulur: fill[Index].
-- Karo ihtiyacı q = Required / karoSayısı. Karodaki su = fill * q.
-- Progress tam sayıdır ve tek doğru kaynaktır (Leaves ile birebir); karolar ona göre tutarlı tutulur:
-- Σ fill * q = Progress (kayan nokta payıyla).

type ZoneState = {
	Fill: { number },
	X: { number }, -- karo merkezi dünya X
	Z: { number }, -- karo merkezi dünya Z
	Count: number,
	-- G35b: oyuncu dökümünün karolara yazılmış ama Progress'e henüz sayılmamış kesirli suyu (0 <= Frac < 1).
	-- Karolar her zaman Σ fill × q = Progress + Frac tutar. Kesir 1'i geçince Progress'e tam sayı eklenir ve
	-- o anda döken oyuncunun kabından düşülür. Kayıtta tutulmaz (yüklemede normalize en çok 1 suyu geri alır).
	Frac: number,
}
local zoneStates: { [Model]: ZoneState } = {}

local WATER_EPS = 1e-7
local POUR_EPS = 1e-4 -- G35b: bundan az boş yer "dolu leke" sayılır

local function getState(zone: Model): ZoneState?
	local state = zoneStates[zone]
	if state then
		return state
	end
	-- G15: karo merkezleri haritadaki parçalardan değil, bölge tanımından hesaplanır.
	local id = zone:GetAttribute("ZoneId")
	local def = id and ZonesConfig.ById[id]
	if not def then
		return nil
	end
	local n = TileCodec.TileCount
	local xs, zs = table.create(n, 0), table.create(n, 0)
	for index = 1, n do
		xs[index], zs[index] = ZonesConfig.GetTileCenter(def, index)
	end
	state = { Fill = table.create(n, 0), X = xs, Z = zs, Count = n, Frac = 0 }
	zoneStates[zone] = state
	return state
end

local function tileNeed(zone: Model, state: ZoneState): number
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

-- Döküm noktasına radius içindeki karolarda kalan boş su yeri (G14).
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

-- Suyu noktaya en yakın dolmamış karolardan başlayarak dağıtır. Eşit mesafede küçük Index önce.
-- Sadece karo merkezi döküm noktasına radius içinde olan karolar aday olur (G14; oyuncu için PourRadius,
-- yarıçapsız otomasyon için math.huge, G17). Dönüş: değişen karo Index'leri.
-- G35b: spot verilirse (oyuncu dökümü) sadece bu karolar adaydır, yarıçap kullanılmaz.
local function distribute(state: ZoneState, q: number, px: number, pz: number, amount: number, radius: number, spot: { number }?): { number }
	local fill, xs, zs = state.Fill, state.X, state.Z
	local r2 = radius * radius
	local dist: { [number]: number } = {}
	local cand = {}
	local function consider(i: number)
		if fill[i] < 1 then
			local dx, dz = xs[i] - px, zs[i] - pz
			local d2 = dx * dx + dz * dz
			if spot or d2 <= r2 then
				dist[i] = d2
				table.insert(cand, i)
			end
		end
	end
	if spot then
		for _, i in spot do
			consider(i)
		end
	else
		for i = 1, state.Count do
			consider(i)
		end
	end
	table.sort(cand, function(a, b)
		local da, db = dist[a], dist[b]
		if da ~= db then
			return da < db
		end
		return a < b
	end)
	local changed = {}
	local remaining = amount
	for _, i in cand do
		if remaining <= WATER_EPS then
			break
		end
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
	return changed
end

-- Karoları Progress ile tutarlı hale getirir (kayıt yükleme, göç, Required değişimi, kuantalama payı).
-- Fazla su: en az dolu karolardan geri alınır (eşitlikte büyük Index önce), yani lekeler kenardan küçülür.
-- Eksik su: önce kısmi karolar (en dolu önce), sonra kuru karolar ıslak karolara ızgara mesafesine göre
-- (hiç ıslak karo yoksa bölge merkezine uzaklığa göre) doldurulur, yani lekeler büyür.
local function normalize(zone: Model, state: ZoneState, progress: number)
	state.Frac = 0
	local fill, n = state.Fill, state.Count
	local q = tileNeed(zone, state)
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

	-- Eksik su: kuru karolar için ıslak karolardan BFS (4 komşu) mesafesi.
	local G = TileCodec.GridSize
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
	local missing = delta
	for _, i in order do
		if missing <= WATER_EPS then
			break
		end
		local need = (1 - fill[i]) * q
		if missing >= need - WATER_EPS then
			fill[i] = 1
			missing -= need
		else
			fill[i] += missing / q
			missing = 0
		end
	end
end

-- Karo durumunu bölge attribute'larına yazar. chunks nil ise tüm parçalar.
-- Tamamlanmış bölgede parça attribute'ları silinir (istemci Completed'ı tam yeşil sayar).
local function publishTiles(zone: Model, state: ZoneState, chunks: { [number]: boolean }?)
	local completed = zone:GetAttribute("Completed") == true
	for k = 1, TileCodec.ChunkCount do
		if not chunks or chunks[k] then
			local text = if completed then nil else TileCodec.EncodeChunk(state.Fill, k)
			zone:SetAttribute(TileCodec.AttrNames[k], text)
		end
	end
end

-- G18b: otomasyon suyunun henüz yayınlanmamış karo parçaları. Veri (karolar, Progress, kayıt) hemen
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
		zone:SetAttribute("PourPoint", pending.Point) -- istemci: otomasyon karoları dalgasız çizilir
		publishTiles(zone, state, pending.Chunks)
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
		publishTiles(zone, state, nil)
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

-- Kayıtlı ilerlemeyi ve karoları bölgelere yükler (yoksa kayıt sıfırın üstüne yazılırdı).
-- Göç: karo verisi olmayan kayıtta Progress kadar su bölge merkezinden dışa dağıtılmış sayılır.
-- Required değişmişse karolar normalize ile Progress'e uydurulur, Progress hedefe kısılır.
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
				local loaded = TileCodec.DecodeSave(saved.Tiles)
				for i = 1, state.Count do
					state.Fill[i] = if loaded then loaded[i] else 0
				end
				normalize(zone, state, progress)
			end
			zone:SetAttribute("Progress", progress)
			zone:SetAttribute("Completed", completed)
			publishTiles(zone, state, nil)

			-- Göç / düzeltme sonucunu çöl verisine geri yaz.
			local tiles = if completed or progress == 0 then "" else TileCodec.EncodeSave(state.Fill)
			if saved.Progress ~= progress or saved.Completed ~= completed or saved.Tiles ~= tiles then
				saved.Progress = progress
				saved.Completed = completed
				saved.Tiles = tiles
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

-- Kabul edilmiş suyu karolara dağıtır, çöl verisine yazar, yayınlar ve gerekirse bölgeyi tamamlar.
-- splash = true: oyuncu dökümü. PourAmount / PourSeq de yazılır (istemci sıçrama + ıslak disk oynatır),
-- karolar bekleyen otomasyon parçalarıyla birlikte hemen yayınlanır.
-- splash = false: otomasyon. Karo yayını ertelenir (G18b, AutoPublishInterval); tamamlanma yine hemen.
-- G35b: water = karolara yazılan su (oyuncu dökümünde kesirli olabilir), accepted = Progress'e eklenen tam sayı.
-- spot: oyuncu dökümünün lekesi (verilirse su sadece bu karolara gider).
local function applyWater(zone: Model, state: ZoneState, q: number, point: Vector3, accepted: number, radius: number, splash: boolean, water: number?, spot: { number }?)
	local target = targetOf(zone)
	local progress = zone:GetAttribute("Progress") :: number
	local changed = distribute(state, q, point.X, point.Z, water or accepted, radius, spot)
	progress += accepted
	local completed = progress >= target

	-- Önce çöl verisi yazılır, sonra tamamlanma işlenir (yield yok, tek seferlik).
	local desertData = DataService:GetDesert()
	local id = zone:GetAttribute("ZoneId")
	local saved = desertData and id and desertData.Zones[tostring(id)]
	if saved then
		saved.Progress = progress
		saved.Completed = completed
		saved.Tiles = if completed then "" else TileCodec.EncodeSave(state.Fill)
		DataService:MarkDesertDirty()
	end

	local chunks = {}
	for _, i in changed do
		chunks[TileCodec.ChunkOf[i]] = true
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
			publishTiles(zone, state, chunks)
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

-- G35b: nişan noktasının lekesi (ZonesConfig.GetSpotTiles) ve lekede kalan boş su yeri.
function ZoneService:GetSpot(zone: Model, point: Vector3): ({ number }?, number)
	local id = zone and zone:GetAttribute("ZoneId")
	local def = id and ZonesConfig.ById[id]
	local state = def and getState(zone)
	if not def or not state then
		return nil, 0
	end
	local spot = ZonesConfig.GetSpotTiles(def, point.X, point.Z)
	local q = tileNeed(zone, state)
	local free = 0
	for _, i in spot do
		free += (1 - state.Fill[i]) * q
	end
	return spot, math.max(free, 0)
end

-- Oyuncu dökümü (G35b): su sadece nişan noktasının 8x8 lekesine (PourSpotTiles x PourSpotTiles karo) gider,
-- yana yayılmaz. position: sunucuda doğrulanmış nişan noktası; bölge dışındaysa içine sıkıştırılır.
-- flow: bu istekte akabilecek en çok su (kesirli, oyuncunun birikmiş hakkı).
-- waterAvail: oyuncunun kabındaki tam sayı su (>= 1). Kaptan düşülecek tam sayı bunu geçmez.
-- Lekeye flow'dan, lekedeki boş yerden ve hedeften fazlası yazılmaz. Yazılan su önce bölgenin kesirli
-- birikimine (state.Frac) eklenir; 1'i geçen kısım Progress'e tam sayı olarak eklenir ve "charged" olarak
-- döner (kaptan düşülecek su = verilecek Leaves). Böylece kesirden bedava su ya da Leaves çıkmaz.
-- Dönüş: charged (tam sayı), poured (lekeye yazılan su), kullanılan nokta, 0 yazımda neden:
-- "Full" (leke dolu ya da bölge bitti; uyarı yok), "Invalid".
function ZoneService:AddWater(zone: Model, flow: number, waterAvail: number, player: Player, position: Vector3?): (number, number, Vector3?, string?)
	if
		type(flow) ~= "number"
		or flow ~= flow
		or flow <= 0
		or flow == math.huge
		or type(waterAvail) ~= "number"
		or waterAvail < 1
		or not zone
		or not zone.Parent
	then
		return 0, 0, nil, "Invalid"
	end
	local point = clampToZone(zone, position)
	if zone:GetAttribute("Completed") then
		return 0, 0, point, "Full"
	end
	local state = getState(zone)
	if not state then
		return 0, 0, nil, "Invalid"
	end
	local target = targetOf(zone)
	local progress = zone:GetAttribute("Progress") :: number
	local frac = state.Frac
	local spot, free = ZoneService:GetSpot(zone, point)
	if not spot then
		return 0, 0, nil, "Invalid"
	end
	-- Yazılacak su: hak, lekedeki boş yer, hedefe kalan, kaptaki tam su (kesirle birlikte) ile sınırlı.
	local poured = math.min(flow, free, target - progress - frac, math.floor(waterAvail) - frac)
	if poured <= POUR_EPS then
		return 0, 0, point, "Full"
	end
	frac += poured
	local charged = math.floor(frac + 1e-6)
	frac = math.max(frac - charged, 0)
	state.Frac = frac
	local q = tileNeed(zone, state)
	applyWater(zone, state, q, point, charged, 0, true, poured, spot)
	return charged, poured, point
end

-- Otomasyon suyu (G17): pompa, fıskiye (useRadius = false) ve deve (useRadius = true).
-- origin: yapının konumu; bölge dışındaysa bölge kutusuna sıkıştırılır (fıskiye komşu bölgeye sınırdan döker).
-- useRadius = false: su origin'den en yakın kuru karolara gider, yarıçap sınırı yok (NoDrySand olmaz).
-- useRadius = true: AddWater ile aynı PourRadius kuralı.
-- Hedef, tamamlanma ve bonus AddWater ile aynıdır. Leaves VERMEZ ve TotalPoured'a dokunmaz:
-- ödülü çağıran işleyici StructureService:AwardAll(accepted) ile verir.
-- Efekt: PourSeq / PourAmount yazılmaz (her tick'te sıçrama ve ıslak disk çıkmaz). G18b: karo parçaları ve
-- PourPoint bölge başına en çok AutoPublishInterval'da bir yayınlanır, Progress ve kayıt hemen güncellenir.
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
	local q = tileNeed(zone, state)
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
	applyWater(zone, state, q, point, accepted, radius, false)
	return accepted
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

-- G19: daire sulama (pompa, fıskiye). Merkezi daire içinde olan, dairenin değdiği BÜTÜN bölgelerin dolmamış
-- karolarına, merkeze en yakından başlayarak su dağıtır. Su dairenin dışına taşmaz.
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
	local r2 = radius * radius
	local half = GameConfig.ZoneCellSize / 2

	-- 1. Dairenin değdiği tamamlanmamış bölgeler ve dairedeki dolmamış karolar
	type Entry = { Zone: Model, State: ZoneState, Q: number, Cap: number, Alloc: number, Id: number, Int: number }
	local entries: { Entry } = {}
	local cand = {}
	for _, def in ZonesConfig.List do
		local zc = ZonesConfig.GetCenter(def)
		local ox = math.max(math.abs(cx - zc.X) - half, 0)
		local oz = math.max(math.abs(cz - zc.Z) - half, 0)
		if ox * ox + oz * oz <= r2 then
			local zone = self:GetZoneById(def.Id)
			local state = zone and zone:GetAttribute("Completed") ~= true and getState(zone)
			if zone and state then
				local left = targetOf(zone) - (zone:GetAttribute("Progress") :: number)
				if left > 0 then
					local q = tileNeed(zone, state)
					local free = freeInRadius(state, q, cx, cz, radius)
					local cap = math.min(left, math.floor(free + 1e-6))
					if cap > 0 then
						local entry: Entry = { Zone = zone, State = state, Q = q, Cap = cap, Alloc = 0, Id = def.Id, Int = 0 }
						table.insert(entries, entry)
						local fill, xs, zs = state.Fill, state.X, state.Z
						for i = 1, state.Count do
							if fill[i] < 1 then
								local dx, dz = xs[i] - cx, zs[i] - cz
								local d2 = dx * dx + dz * dz
								if d2 <= r2 then
									table.insert(cand, { D = d2, E = entry, I = i, Need = (1 - fill[i]) * q })
								end
							end
						end
					end
				end
			end
		end
	end
	if #entries == 0 then
		return 0, "AreaFull"
	end

	-- 2. Merkeze en yakın karodan başlayarak bölgelere pay (bölge sınırı: hedef ve dairedeki boş yer)
	table.sort(cand, function(a, b)
		if a.D ~= b.D then
			return a.D < b.D
		end
		if a.E.Id ~= b.E.Id then
			return a.E.Id < b.E.Id
		end
		return a.I < b.I
	end)
	local remaining = budget
	for _, c in cand do
		if remaining <= WATER_EPS then
			break
		end
		local e = c.E
		local take = math.min(c.Need, remaining, e.Cap - e.Alloc)
		if take > 0 then
			e.Alloc += take
			remaining -= take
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

	-- 4. Uygula: her bölgede aynı merkez ve yarıçapla (distribute en yakın karolardan doldurur)
	local point = Vector3.new(cx, 0, cz)
	for _, e in entries do
		if e.Int > 0 then
			applyWater(e.Zone, e.State, e.Q, point, e.Int, radius, false)
		end
	end
	return total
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
end

return ZoneService
