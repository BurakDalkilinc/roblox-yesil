-- ZoneController (G04, G10, G15, G39): bölge zemini, su izi dokusu ve bölge tabelaları.
-- Hücre durumu sunucudadır; istemci bölge attribute'larını okur ve çizer:
--   Cells1..K  hücre doluluk seviyeleri (CellCodec, 2 stud hücre), yoksa kuru
--   PourPoint  son döküm noktası; nil ise (kayıt yükleme) değişiklikler animasyonsuz çizilir
--   Completed  true ise tüm hücreler yeşil
-- G39: her bölgenin low-poly yüzeyi kendi opak MeshPart'ıdır, rengi bir dokudan gelir. Doku hücre
-- doluluklarından yumuşatılıp gürültüyle çizilir (fırça izi: yuvarlak, dalgalı kenar). Boş ve tamamlanmış
-- bölgeler ortak kum / çimen dokusunu paylaşır. Kurulamazsa bölge yedek düz parçayla çizilir,
-- oyun mantığı etkilenmez.

local AssetService = game:GetService("AssetService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))
local CellCodec = require(Shared:WaitForChild("Util"):WaitForChild("CellCodec"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))
local WaterFxController = require(script.Parent:WaitForChild("WaterFxController")) -- G29: sıçrama akışın değdiği yerde

local FULL = CellCodec.FULL_LEVEL
local GROUND = GameConfig.ZoneGround
local GRID = ZonesConfig.GetGridSize() -- yüzey karosu (4 stud) sayısı, kenar başına
local TILE = GameConfig.ZoneTileSize
local SURFACE_TOP = GROUND.BaseHeight + GROUND.HeightJitter -- yüzeyin en yüksek köşesi
local WHITE = Color3.new(1, 1, 1)

local ZoneController = {}

-- Ölçüm (G15, G39 test/performans): doku yazma adımı ve son yeniden çizim süresi.
ZoneController.Stats = {
	MeshZones = 0,
	OpaqueZones = 0, -- G39: opak içeriğe çevrilmiş yüzey
	FallbackZones = 0,
	OwnImages = 0, -- G39: kendi dokusu olan (kısmi) bölge
	LowImages = 0, -- G39: bütçe yüzünden düşük çözünürlüklü doku alan bölge
	BuildMs = 0, -- tüm bölge yüzeylerinin toplam kurulum süresi
	RefreshMs = 0, -- son refresh (attribute -> değişen karolar)
	StepMs = 0, -- son karedeki doku yazma adımı
	StepMaxMs = 0,
}

-- G18b: kalem kalem istemci maliyeti (birikimli saniye; Step ve Paint, içindeki Flush ve Tuft'u da kapsar). workspace.ZoneGround'a "Profile" = true yazılınca
-- her saniye "Prof_<Kalem>" attribute'ları olarak yayınlanır (test aracı okur), kapalıyken maliyeti yok denecek kadar az.
local Prof = { Refresh = 0, Decode = 0, Paint = 0, Step = 0, Flush = 0, Tuft = 0, Sign = 0, Refreshes = 0, Flushes = 0, Tufts = 0 }
ZoneController.Prof = Prof

-- Döküm efekti havuzu (G12) -------------------------------------------------
-- Sıçrama ve ıslak disk nesneleri başlangıçta bir kez kurulur, her dökümde döngüsel yeniden kullanılır.
local fxFolder: Folder? = nil
local splashPool: { { Part: Part, Emitter: ParticleEmitter } } = {}
local ringPool: { { Part: Part, Tween: Tween? } } = {}
local splashNext, ringNext = 0, 0
local burstPool: { [number]: { Part: Part, Leaves: ParticleEmitter, Sparkles: ParticleEmitter } } = {}

local function hiddenPart(name: string, size: Vector3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.Size = size
	p.Parent = fxFolder
	return p
end

local function makeEmitter(parent: Instance): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	e.Enabled = false
	e.Parent = parent
	return e
end

local function buildPourPools()
	fxFolder = Instance.new("Folder")
	fxFolder.Name = "ClientFx"
	fxFolder.Parent = workspace
	local cfg = GameConfig.PourFx
	for _ = 1, cfg.PoolSize do
		local part = hiddenPart("Splash", Vector3.one * 0.2)
		part.Transparency = 1
		local att = Instance.new("Attachment")
		att.Parent = part
		local e = makeEmitter(att)
		e.Color = ColorSequence.new(cfg.SplashColor)
		e.LightEmission = 0.3
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 0) })
		e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
		e.Lifetime = NumberRange.new(0.5, 0.9)
		e.Speed = NumberRange.new(10, 18)
		e.SpreadAngle = Vector2.new(35, 35)
		e.EmissionDirection = Enum.NormalId.Top
		e.Acceleration = Vector3.new(0, -45, 0)
		table.insert(splashPool, { Part = part, Emitter = e })

		local ring = hiddenPart("WetRing", Vector3.new(cfg.RingHeight, 1, 1))
		ring.Shape = Enum.PartType.Cylinder
		ring.Material = Enum.Material.SmoothPlastic
		ring.Color = cfg.RingColor
		ring.Transparency = 1
		table.insert(ringPool, { Part = ring, Tween = nil })
	end
end

-- Döküm efekti yüzeyin en yüksek köşesinin üstüne konur (disk yüzeye gömülmesin).
local function playPourFx(point: Vector3, amount: number)
	local cfg = GameConfig.PourFx
	local root = math.sqrt(math.max(amount, 1))
	local ground = Vector3.new(point.X, SURFACE_TOP, point.Z)

	-- G27: ses efektle aynı anda başlar. Doğal zemin ıslanma damlacıkları (sert çamur sesi / tekrarlayan bloop yok).
	AudioController.PlayAt("PourWet", ground + Vector3.new(0, 0.5, 0))

	splashNext = splashNext % #splashPool + 1
	local sp = splashPool[splashNext]
	sp.Part.Position = ground + Vector3.new(0, 0.4, 0)
	sp.Emitter:Emit(math.floor(math.min(cfg.SplashMax, cfg.SplashMin + cfg.SplashPerSqrtWater * root)))

	ringNext = ringNext % #ringPool + 1
	local r = ringPool[ringNext]
	if r.Tween then
		r.Tween:Cancel()
	end
	local radius = cfg.RingRadius -- G39: fırça çapıyla aynı boyda
	local d0, d1 = radius * 2 * cfg.RingStartScale, radius * 2
	local cf = CFrame.new(ground + Vector3.new(0, cfg.RingLift, 0)) * CFrame.Angles(0, 0, math.rad(90))
	r.Part.CFrame = cf
	r.Part.Size = Vector3.new(cfg.RingHeight, d0, d0)
	r.Part.Transparency = cfg.RingStartTransparency
	local tween = TweenService:Create(r.Part, TweenInfo.new(cfg.RingTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(cfg.RingHeight, d1, d1),
		Transparency = 1,
	})
	r.Tween = tween
	tween:Play()
end

-- G42: kum fırtınasında aşınan kenarda kısa kum savrulması. Tek yayıcı, noktadan noktaya taşınıp Emit edilir.
local erodeDust: { Part: Part, Emitter: ParticleEmitter }? = nil

local function playErodeDust(points: { Vector3 })
	local storm = GameConfig.Weather.Storm
	if not fxFolder then
		return
	end
	if not erodeDust then
		local part = hiddenPart("ErodeDust", Vector3.new(2, 0.4, 2))
		part.Transparency = 1
		local e = makeEmitter(part)
		e.Color = ColorSequence.new(storm.Particles.Color)
		e.Texture = "rbxasset://textures/particles/smoke_main.dds"
		e.LightInfluence = 1
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 3.5) })
		e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 1) })
		e.Lifetime = NumberRange.new(0.8, 1.4)
		e.Speed = NumberRange.new(4, 9)
		e.SpreadAngle = Vector2.new(30, 30)
		e.EmissionDirection = Enum.NormalId.Top
		local w = storm.WindDirection
		e.Acceleration = Vector3.new(w.X, 0, w.Z).Unit * 14 + Vector3.new(0, -2, 0)
		e.Drag = 1.5
		erodeDust = { Part = part, Emitter = e }
	end
	local dust = erodeDust :: { Part: Part, Emitter: ParticleEmitter }
	for _, point in points do
		dust.Part.Position = Vector3.new(point.X, SURFACE_TOP + 0.3, point.Z)
		dust.Emitter:Emit(storm.ErodeDustPerPoint)
	end
end

-- Tamamlanma kutlaması: bölge ortasında yaprak + ışıltı patlaması (bölge başına tembel kurulur).
local function playCompleteBurst(zoneId: number, center: Vector3)
	local cfg = GameConfig.CompleteFx
	local b = burstPool[zoneId]
	if not b then
		local part = hiddenPart("CompleteBurst", Vector3.one * 0.2)
		part.Transparency = 1
		local att = Instance.new("Attachment")
		att.Parent = part
		local leaves = makeEmitter(att)
		local keys = {}
		for k, c in cfg.LeafColors do
			table.insert(keys, ColorSequenceKeypoint.new((k - 1) / math.max(#cfg.LeafColors - 1, 1), c))
		end
		leaves.Color = ColorSequence.new(keys)
		leaves.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 0.2) })
		leaves.Lifetime = NumberRange.new(1.6, 2.6)
		leaves.Speed = NumberRange.new(14, 26)
		leaves.SpreadAngle = Vector2.new(70, 70)
		leaves.EmissionDirection = Enum.NormalId.Top
		leaves.Acceleration = Vector3.new(0, -14, 0)
		leaves.RotSpeed = NumberRange.new(-200, 200)
		leaves.Rotation = NumberRange.new(0, 360)
		leaves.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.8, 0), NumberSequenceKeypoint.new(1, 1) })
		local sparkles = makeEmitter(att)
		sparkles.Color = ColorSequence.new(Color3.fromRGB(255, 240, 160))
		sparkles.LightEmission = 1
		sparkles.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 0) })
		sparkles.Lifetime = NumberRange.new(0.8, 1.4)
		sparkles.Speed = NumberRange.new(8, 20)
		sparkles.SpreadAngle = Vector2.new(180, 180)
		sparkles.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
		b = { Part = part, Leaves = leaves, Sparkles = sparkles }
		burstPool[zoneId] = b
	end
	b.Part.Position = center + Vector3.new(0, cfg.Height, 0)
	AudioController.PlayComplete(b.Part.Position) -- G27: ses efektle aynı anda
	b.Leaves:Emit(cfg.LeafCount)
	b.Sparkles:Emit(cfg.SparkleCount)
end

-- G44: büyütmesi başlamış bitkiler (zayıf anahtar). Canlı tamamlanmada aynı bitki iki yoldan gelebilir: klasörün
-- ChildAdded'ı (growPlants(plant, true)) ve Completed attribute'u (growPlants(klasör)). İkinci çağrı zaten küçültülmüş
-- boyu "tam boy" sanıp bitkiyi kalıcı olarak küçük bırakıyordu (G43: Zone 13'te ağaçlar ~1 stud). Her bitki bir kez büyür.
local growStarted: { [Instance]: boolean } = setmetatable({}, { __mode = "k" }) :: any

-- Yeni dikilen bitkileri küçükten büyüterek gösterir (sadece canlı tamamlanmada).
local function growPlants(plants: Instance, single: boolean?)
	local cfg = GameConfig.CompleteFx
	local info = TweenInfo.new(cfg.PlantGrowTime, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	local rng = Random.new()
	-- single: plants bir bitki modelidir (klasör değil)
	for _, plant in (if single then { plants } else plants:GetChildren()) do
		if growStarted[plant] or plant:GetAttribute("Growing") then
			continue
		end
		local parts = {}
		local baseY = math.huge
		local basePos = nil
		for _, d in plant:GetDescendants() do
			if d:IsA("BasePart") then
				table.insert(parts, d)
				local c = d.CFrame
				local sz = d.Size
				local half = (math.abs(c.XVector.Y) * sz.X + math.abs(c.YVector.Y) * sz.Y + math.abs(c.ZVector.Y) * sz.Z) / 2
				baseY = math.min(baseY, d.Position.Y - half)
				basePos = basePos or d.Position
			end
		end
		if basePos then
			growStarted[plant] = true
			-- G33: büyürken WindController bu bitkiye dokunmaz (aynı parçaların CFrame'ini tween ediyoruz).
			plant:SetAttribute("Growing", true)
			task.delay(cfg.PlantGrowSpread + cfg.PlantGrowTime + 0.4, function()
				if plant.Parent then
					plant:SetAttribute("Growing", nil)
				end
			end)
			local base = Vector3.new(basePos.X, baseY, basePos.Z)
			local k = cfg.PlantStartScale
			local delay = rng:NextNumber(0, cfg.PlantGrowSpread)
			for _, part in parts do
				local fullSize, fullCF = part.Size, part.CFrame
				part.Size = fullSize * k
				part.CFrame = fullCF.Rotation + (base + (fullCF.Position - base) * k)
				task.delay(delay, function()
					if part.Parent then
						TweenService:Create(part, info, { Size = fullSize, CFrame = fullCF }):Play()
					end
				end)
			end
		end
	end
end

-- Zemin yüzeyi (G15, G39) -------------------------------------------------
-- Geometri: bölge başına low-poly yüzey (4 stud karo, karo başına 2 üçgen, düz gölge). Köşeler dünya
-- ızgarasındadır ve dünya koordinatından tohumlanır: komşu bölgelerin ortak kenarı aynıdır, çatlak olmaz.
-- G39: yüzey EditableMesh'te kurulur, sonra opak içeriğe çevrilir (CreateDataModelContentAsync) ve editable
-- kopyası silinir. Böylece istemcinin editable bütçesi (Studio'da ~5 mesh) dolmaz ve her bölge kendi
-- MeshPart'ını, yani kendi dokusunu alabilir. Renk köşe renginden değil dokudan gelir.

local function cornerHash(gx: number, gz: number): Random
	return Random.new(GROUND.Seed * 1_000_003 + gx * 92_821 + gz * 68_917)
end

-- Bölgenin (GRID+1)^2 köşesinin dünya konumu. corners[row * (GRID+1) + col + 1]
local function buildCorners(def): { Vector3 }
	local gx0 = def.Cell.X * GameConfig.ZoneCellSize / TILE - GRID / 2
	local gz0 = def.Cell.Y * GameConfig.ZoneCellSize / TILE - GRID / 2
	local j = GROUND.CornerJitter
	local corners = table.create((GRID + 1) ^ 2)
	for row = 0, GRID do
		for col = 0, GRID do
			local gx, gz = gx0 + col, gz0 + row
			local r = cornerHash(gx, gz)
			local x = gx * TILE + r:NextNumber(-j, j)
			local y = GROUND.BaseHeight + r:NextNumber() * GROUND.HeightJitter
			local z = gz * TILE + r:NextNumber(-j, j)
			corners[row * (GRID + 1) + col + 1] = Vector3.new(x, y, z)
		end
	end
	return corners
end

-- Bir bölgenin zemin MeshPart'ını kurar. UV: bölge ızgarasındaki köşe konumu (col/GRID, row/GRID); köşe
-- kayması dokuyu en çok ~1 stud büker, bölge kenarında UV [0, 1] dışına çıkmaz. Dönüş: MeshPart, opak mı, hata.
local function buildZoneMesh(def, corners: { Vector3 }): (MeshPart?, boolean, string?)
	if not GROUND.MeshEnabled then
		return nil, false, "MeshEnabled = false"
	end
	local okCreate, em = pcall(function()
		return AssetService:CreateEditableMesh()
	end)
	if not okCreate then
		return nil, false, "CreateEditableMesh error: " .. tostring(em)
	elseif not em then
		return nil, false, "editable memory budget exhausted"
	end
	local mesh = em :: EditableMesh
	local origin = Vector3.zero
	local ok, err = pcall(function()
		-- G23b: motor köşeleri MeshPart'ın CFrame'ine göre olduğu gibi çizer; köşeler sınır kutusu
		-- merkezine göre yerel yazılır ve parça o merkeze konur.
		local minV, maxV = Vector3.one * math.huge, -Vector3.one * math.huge
		for _, l in corners do
			minV, maxV = minV:Min(l), maxV:Max(l)
		end
		origin = (minV + maxV) / 2
		local W = GRID + 1
		local localPositions = table.create(#corners)
		local uvs = table.create(#corners)
		for k, l in corners do
			localPositions[k] = l - origin
			local row, col = (k - 1) // W, (k - 1) % W
			uvs[k] = Vector2.new(col / GRID, row / GRID)
		end
		local vids = mesh:BatchAdd(Enum.MeshAttribute.Vertex, localPositions)
		local uids = mesh:BatchAdd(Enum.MeshAttribute.UV, uvs)
		local gx0 = def.Cell.X * GameConfig.ZoneCellSize / TILE - GRID / 2
		local gz0 = def.Cell.Y * GameConfig.ZoneCellSize / TILE - GRID / 2
		local faces, normals, faceUvs = {}, {}, {}
		for row = 0, GRID - 1 do
			for col = 0, GRID - 1 do
				-- a(x0,z0) b(x0,z1) c(x1,z0) d(x1,z1); bu sıralar üstten bakınca önyüzü verir.
				local a = row * W + col + 1
				local b, c = a + W, a + 1
				local d = b + 1
				local flip = Random.new(GROUND.Seed * 7_919 + (gx0 + col) * 31_337 + (gz0 + row) * 1_013):NextInteger(0, 1) == 1
				local tris = if flip then { { a, b, d }, { a, d, c } } else { { a, b, c }, { c, b, d } }
				for _, t in tris do
					table.insert(faces, { vids[t[1]], vids[t[2]], vids[t[3]] })
					table.insert(faceUvs, { uids[t[1]], uids[t[2]], uids[t[3]] })
					local p1, p2, p3 = corners[t[1]], corners[t[2]], corners[t[3]]
					table.insert(normals, (p2 - p1):Cross(p3 - p1).Unit)
				end
			end
		end
		local fids = mesh:BatchAdd(Enum.MeshAttribute.Face, faces)
		local nids = mesh:BatchAdd(Enum.MeshAttribute.Normal, normals)
		local nAttr = table.create(#fids)
		for f, _ in fids do
			local nid = nids[f]
			nAttr[f] = { nid, nid, nid }
		end
		mesh:BatchSetFaceAttributes(fids, nAttr)
		mesh:BatchSetFaceAttributes(fids, faceUvs)
		mesh:RemoveUnused() -- AddFace'in otomatik oluşturduğu normal/renk/UV'ler
	end)
	if not ok then
		mesh:Destroy()
		return nil, false, "mesh build error: " .. tostring(err)
	end
	-- Opak içerik: editable bütçesini boşaltır. Olmazsa editable mesh'in kendisi kullanılır (bütçe yettiği kadar).
	local content: Content? = nil
	local opaque = false
	local okConv, result, converted = pcall(function()
		return AssetService:CreateDataModelContentAsync(Content.fromObject(mesh))
	end)
	if okConv and result == Enum.CreateContentResult.Success and converted then
		content = converted
		opaque = true
	else
		content = Content.fromObject(mesh)
	end
	local okPart, part = pcall(function()
		return AssetService:CreateMeshPartAsync(content :: Content, {
			CollisionFidelity = Enum.CollisionFidelity.Box,
			RenderFidelity = Enum.RenderFidelity.Precise,
		})
	end)
	if opaque then
		mesh:Destroy()
	end
	if not okPart or not part then
		if not opaque then
			mesh:Destroy()
		end
		return nil, false, "mesh part error: " .. tostring(part)
	end
	local p = part :: MeshPart
	p.CFrame = CFrame.new(origin)
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.Color = WHITE -- doku rengi parça rengiyle çarpılır
	return p, opaque, nil
end

-- Yedek zemin: bölge boyunca tek renkli düz bir parça. Rengi ilerlemeye göre kumdan çimene kayar.
local function buildFallbackGround(def): Part
	local center = ZonesConfig.GetCenter(def)
	local cell, h = GameConfig.ZoneCellSize, GROUND.FallbackThickness
	local top = GROUND.BaseHeight + GROUND.HeightJitter / 2
	local p = Instance.new("Part")
	p.Name = "GroundFallback"
	p.Size = Vector3.new(cell, h, cell)
	p.CFrame = CFrame.new(center.X, top - h / 2, center.Z)
	p.Anchored, p.CanCollide, p.CanTouch, p.CanQuery, p.CastShadow = true, false, false, false, false
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	p.Color = GameConfig.SandColor
	return p
end

-- Zemin dokusu (G39) --------------------------------------------------------
-- Piksel rengi: hücre doluluklarının çift doğrusal yumuşatması (f) + periyodik gürültü. f + gürültü
-- GrassFrom..GrassTo arasında ıslak kumdan çimene geçer: kenar yuvarlak, dalgalı ve yumuşak; kare görünmez.
-- Gürültü bölge içi koordinatla ve bölge boyunda periyodiktir: tüm bölgelerde aynı desen, sınırda dikiş yok,
-- ve kendi dokusu tamamen dolan bölge ortak çimen dokusuyla piksel piksel aynıdır (sessiz geçiş).

local TEXCFG = GROUND.Texture
local TEX = TEXCFG.Size
local CELL = GameConfig.ZoneWaterCellSize
local CGRID = CellCodec.GridSize
local NCELLS = CellCodec.CellCount
local ZONE = GameConfig.ZoneCellSize

local function rgb(c: Color3): (number, number, number)
	return c.R * 255, c.G * 255, c.B * 255
end
local SAND_R, SAND_G, SAND_B = rgb(GameConfig.SandColor)
local SAND_DARK_R, SAND_DARK_G, SAND_DARK_B = rgb(TEXCFG.SandDark)
local SAND_LIGHT_R, SAND_LIGHT_G, SAND_LIGHT_B = rgb(TEXCFG.SandLight)
local WET_R, WET_G, WET_B = rgb(GameConfig.WetSandColor)
local HINT_R, HINT_G, HINT_B = rgb(GameConfig.DryHint.Color)
local DARK_R, DARK_G, DARK_B = rgb(TEXCFG.ToneDark)
local LIGHT_R, LIGHT_G, LIGHT_B = rgb(TEXCFG.ToneLight)
local WET_MIN = GameConfig.WetSandMinBlend
local WET_RIPPLE = TEXCFG.SandWetRipple
local HINT_RIPPLE = TEXCFG.SandHintRipple
local G_FROM, G_SPAN = TEXCFG.GrassFrom, TEXCFG.GrassTo - TEXCFG.GrassFrom
local W_FROM, W_SPAN = TEXCFG.WetFrom, TEXCFG.WetTo - TEXCFG.WetFrom
local EDGE = TEXCFG.EdgeNoise

-- Periyodik değer gürültüsü (L kafes hücresi, bölge boyunda bir tur). Dönüş -1..1.
local function periodicNoise(seed: number, L: number): (number, number) -> number
	local lattice = table.create(L * L)
	local r = Random.new(seed)
	for k = 1, L * L do
		lattice[k] = r:NextNumber(-1, 1)
	end
	return function(u: number, v: number): number -- u, v: 0..1 bölge içi
		local x, y = u * L, v * L
		local x0, y0 = math.floor(x), math.floor(y)
		local tx, ty = x - x0, y - y0
		tx, ty = tx * tx * (3 - 2 * tx), ty * ty * (3 - 2 * ty)
		local xa, xb = x0 % L, (x0 + 1) % L
		local ya, yb = y0 % L, (y0 + 1) % L
		local a = lattice[ya * L + xa + 1]
		local b = lattice[ya * L + xb + 1]
		local c = lattice[yb * L + xa + 1]
		local d = lattice[yb * L + xb + 1]
		return (a + (b - a) * tx) + ((c + (d - c) * tx) - (a + (b - a) * tx)) * ty
	end
end

-- Piksel başına önceden hesaplanmış periyodik gürültü (TEX x TEX, tüm bölgeler ortak, dikişsiz):
-- kenar kırılımı, çimen tonu ve rüzgârla şekillenmiş çöl kumu dokusu.
local edgeNoise: { number } = table.create(TEX * TEX, 0)
local toneNoise: { number } = table.create(TEX * TEX, 0)
local sandTone: { number } = table.create(TEX * TEX, 0.5)
do
	local n1 = periodicNoise(GROUND.Seed + 11, 16) -- 5 stud dalga
	local n2 = periodicNoise(GROUND.Seed + 23, 40) -- 2 stud ince kum/kenar tanesi
	local n3 = periodicNoise(GROUND.Seed + 37, TEXCFG.ToneScale)
	local nDune = periodicNoise(GROUND.Seed + 53, TEXCFG.SandDuneScale)
	local twoPi = math.pi * 2
	local rU, rV, rWarp = TEXCFG.SandRippleU, TEXCFG.SandRippleV, TEXCFG.SandRippleWarp
	local wRip, wDune, wGrain = TEXCFG.SandRippleWeight, TEXCFG.SandDuneWeight, TEXCFG.SandGrainWeight
	for py = 0, TEX - 1 do
		local v = (py + 0.5) / TEX
		for px = 0, TEX - 1 do
			local u = (px + 0.5) / TEX
			local k = py * TEX + px + 1
			local v1 = n1(u, v)
			local v2 = n2(u, v)
			edgeNoise[k] = v1 * 0.65 + v2 * 0.35
			toneNoise[k] = n3(u, v) * 0.5 + 0.5
			-- Periyodik rüzgâr kum dalgaları + geniş kumul ışığı + ince kum tanesi (0..1)
			local ripple = math.sin(twoPi * (u * rU + v * rV) + v1 * rWarp) * 0.5 + 0.5
			local dune = nDune(u, v) * 0.5 + 0.5
			local grain = v2 * 0.5 + 0.5
			sandTone[k] = math.clamp(ripple * wRip + dune * wDune + grain * wGrain, 0, 1)
		end
	end
end

local ONES = table.create(NCELLS, 1)
local ZEROS = table.create(NCELLS, 0)

-- Dokunun (x0..x1, y0..y1) piksel dikdörtgenini (dahil) yeniden çizer. res: doku boyu (TEX ya da LowSize).
-- disp: hücre doluluğu (0..1), flash: hücre parlaması (0..1, nil = yok), hint: kuru yer ipucu rengi.
local function renderRect(image: EditableImage, res: number, disp: { number }, flash: { number }?, hint: boolean, x0: number, y0: number, x1: number, y1: number)
	local w, h = x1 - x0 + 1, y1 - y0 + 1
	if w <= 0 or h <= 0 then
		return
	end
	local buf = buffer.create(w * h * 4)
	local perCell = res * CELL / ZONE -- hücre başına piksel
	local stride = TEX // res -- gürültü tablosunda adım
	local dryR, dryG, dryB = SAND_R, SAND_G, SAND_B
	if hint then
		dryR, dryG, dryB = HINT_R, HINT_G, HINT_B
	end
	local flashAmt = GROUND.PopFlash
	local o = 0
	for py = y0, y1 do
		local v = (py + 0.5) / perCell - 0.5
		local r0 = math.floor(v)
		local ty = v - r0
		if r0 < 0 then
			r0, ty = 0, 0
		elseif r0 >= CGRID - 1 then
			r0, ty = CGRID - 1, 0
		end
		local r1 = if r0 < CGRID - 1 then r0 + 1 else r0
		local rowA, rowB = r0 * CGRID + 1, r1 * CGRID + 1
		local ny = (py * stride + stride // 2) * TEX + 1
		for px = x0, x1 do
			local u = (px + 0.5) / perCell - 0.5
			local c0 = math.floor(u)
			local tx = u - c0
			if c0 < 0 then
				c0, tx = 0, 0
			elseif c0 >= CGRID - 1 then
				c0, tx = CGRID - 1, 0
			end
			local c1 = if c0 < CGRID - 1 then c0 + 1 else c0
			local a, b = disp[rowA + c0], disp[rowA + c1]
			local c, d = disp[rowB + c0], disp[rowB + c1]
			local top = a + (b - a) * tx
			local f = top + ((c + (d - c) * tx) - top) * ty
			local nk = ny + px * stride + stride // 2
			local en = edgeNoise[nk] * EDGE
			local st = sandTone[nk]

			-- kuru kum dokusu (rüzgâr dalgaları + kumul gölge/ışığı); %75+ ipucu açıksa sıcak turuncuya dalgalı karışır
			local baseR = SAND_DARK_R + (SAND_LIGHT_R - SAND_DARK_R) * st
			local baseG = SAND_DARK_G + (SAND_LIGHT_G - SAND_DARK_G) * st
			local baseB = SAND_DARK_B + (SAND_LIGHT_B - SAND_DARK_B) * st
			local dr, dg, db = baseR, baseG, baseB
			if hint then
				local hm = 1 + (st - 0.5) * 0.24 * HINT_RIPPLE
				dr, dg, db = dryR * hm, dryG * hm, dryB * hm
			end

			-- kum -> ıslak kum (ıslaklık dolulukla koyulaşır, rüzgâr dalgası hafifçe korunur)
			local wt = (f + en * 0.5 - W_FROM) / W_SPAN
			wt = if wt <= 0 then 0 elseif wt >= 1 then 1 else wt * wt * (3 - 2 * wt)
			local shade = WET_MIN + (1 - WET_MIN) * math.min(f, 1)
			local wetMod = 1 + (st - 0.5) * 0.22 * WET_RIPPLE
			local wr = (SAND_R + (WET_R - SAND_R) * shade) * wetMod
			local wg = (SAND_G + (WET_G - SAND_G) * shade) * wetMod
			local wb = (SAND_B + (WET_B - SAND_B) * shade) * wetMod
			local sr = dr + (wr - dr) * wt
			local sg = dg + (wg - dg) * wt
			local sb = db + (wb - db) * wt

			-- ıslak kum -> çimen
			local gt = (f + en - G_FROM) / G_SPAN
			gt = if gt <= 0 then 0 elseif gt >= 1 then 1 else gt * gt * (3 - 2 * gt)
			local R, Gc, B = sr, sg, sb
			if gt > 0 then
				local tone = toneNoise[nk]
				local gr = DARK_R + (LIGHT_R - DARK_R) * tone
				local gg = DARK_G + (LIGHT_G - DARK_G) * tone
				local gb = DARK_B + (LIGHT_B - DARK_B) * tone
				if flash then
					local fa, fb = flash[rowA + c0], flash[rowA + c1]
					local fc, fd = flash[rowB + c0], flash[rowB + c1]
					local ft = fa + (fb - fa) * tx
					local fl = (ft + ((fc + (fd - fc) * tx) - ft) * ty) * flashAmt
					if fl > 0 then
						gr += (255 - gr) * fl
						gg += (255 - gg) * fl
						gb += (255 - gb) * fl
					end
				end
				R = sr + (gr - sr) * gt
				Gc = sg + (gg - sg) * gt
				B = sb + (gb - sb) * gt
			end
			buffer.writeu8(buf, o, math.clamp(R, 0, 255))
			buffer.writeu8(buf, o + 1, math.clamp(Gc, 0, 255))
			buffer.writeu8(buf, o + 2, math.clamp(B, 0, 255))
			buffer.writeu8(buf, o + 3, 255)
			o += 4
		end
	end
	image:WritePixelsBuffer(Vector2.new(x0, y0), Vector2.new(w, h), buf)
end

-- Ortak dokular: boş bölge (kum) ve tamamlanmış bölge (çimen). Bütçe yetmezse nil (parça düz renk alır).
local sharedSand: EditableImage? = nil
local sharedGrass: EditableImage? = nil
local sandPixels: buffer? = nil -- ortak kum dokusunun pikselleri: yeni bölge dokusu bundan kopyalanarak başlar

local function createImage(size: number): EditableImage?
	local ok, img = pcall(function()
		return AssetService:CreateEditableImage({ Size = Vector2.new(size, size) })
	end)
	if ok and img then
		return img
	end
	return nil
end

local function buildSharedImages()
	sharedSand = createImage(TEX)
	if sharedSand then
		renderRect(sharedSand, TEX, ZEROS, nil, false, 0, 0, TEX - 1, TEX - 1)
		sandPixels = sharedSand:ReadPixelsBuffer(Vector2.zero, Vector2.new(TEX, TEX))
	end
	sharedGrass = createImage(TEX)
	if sharedGrass then
		renderRect(sharedGrass, TEX, ONES, nil, false, 0, 0, TEX - 1, TEX - 1)
	end
end

-- Bölge zeminleri: [ZoneId] = { Part, Corners, FailReason }
type Ground = { Part: MeshPart?, Corners: { Vector3 }, FailReason: string?, Opaque: boolean }
local grounds: { [number]: Ground } = {}
local groundFolder: Folder? = nil

-- Config'teki tüm bölgelerin zeminini kurar (haritanın replike olmasını beklemez). Kameraya yakın bölgeler önce.
local function buildAllGrounds()
	local t0 = os.clock()
	groundFolder = Instance.new("Folder")
	groundFolder.Name = "ZoneGround"
	groundFolder.Parent = workspace
	buildSharedImages()
	local order = table.clone(ZonesConfig.List)
	local cam = workspace.CurrentCamera
	local camPos = if cam then cam.CFrame.Position else Vector3.zero
	table.sort(order, function(a, b)
		local da = (ZonesConfig.GetCenter(a) - camPos).Magnitude
		local db = (ZonesConfig.GetCenter(b) - camPos).Magnitude
		if da ~= db then
			return da < db
		end
		return a.Id < b.Id
	end)
	local failed = {}
	for k, def in order do
		local corners = buildCorners(def)
		local part, opaque, reason = buildZoneMesh(def, corners)
		if part then
			part.Name = "Ground_" .. def.Id
			part.TextureContent = if sharedSand then Content.fromObject(sharedSand) else Content.none
			if not sharedSand then
				part.Color = GameConfig.SandColor
			end
			part.Parent = groundFolder
			ZoneController.Stats.MeshZones += 1
			if opaque then
				ZoneController.Stats.OpaqueZones += 1
			end
		else
			ZoneController.Stats.FallbackZones += 1
			table.insert(failed, def.Id)
		end
		grounds[def.Id] = { Part = part, Corners = corners, FailReason = reason, Opaque = opaque }
		if k % 4 == 0 then
			task.wait() -- kurulum kareye yayılır
		end
	end
	if #failed > 0 then
		warn("[ZoneController] ground mesh failed, using fallback for zones", table.concat(failed, ","), "-", grounds[failed[1]].FailReason)
	end
	ZoneController.Stats.BuildMs = (os.clock() - t0) * 1000
end

-- Doku yazma zamanlayıcısı: bölgeler sıraya girer, bölge başına en çok WriteInterval'da bir; karede en çok
-- MaxWritesPerFrame bölge ve FrameBudgetMs süre (G18b ruhu: her karede her şey yazılmaz).
-- fn(now) -> (sürüyor mu, bu karede yazdı mı)
local renderers: { [number]: (number) -> (boolean, boolean) } = {}
local renderConn: RBXScriptConnection? = nil
local renderQueue: { number } = {}

local function startRendering(zoneId: number, fn: (number) -> (boolean, boolean))
	if not renderers[zoneId] then
		table.insert(renderQueue, zoneId)
	end
	renderers[zoneId] = fn
	if renderConn then
		return
	end
	renderConn = RunService.Heartbeat:Connect(function()
		local t0 = os.clock()
		local writes = 0
		local n = #renderQueue
		local k = 1
		local budget = TEXCFG.FrameBudgetMs / 1000
		while k <= n and writes < TEXCFG.MaxWritesPerFrame and os.clock() - t0 < budget do
			local id = table.remove(renderQueue, 1) :: number
			local fn = renderers[id]
			local alive, wrote = false, false
			if fn then
				alive, wrote = fn(t0)
			end
			if alive then
				table.insert(renderQueue, id) -- sırada sona
			else
				renderers[id] = nil
			end
			if wrote then
				writes += 1
			end
			k += 1
		end
		local ms = (os.clock() - t0) * 1000
		ZoneController.Stats.StepMs = ms
		ZoneController.Stats.StepMaxMs = math.max(ZoneController.Stats.StepMaxMs, ms)
		if #renderQueue == 0 and renderConn then
			renderConn:Disconnect()
			renderConn = nil
		end
	end)
end

local function easeOut(t: number): number
	return 1 - (1 - t) * (1 - t)
end

-- G23: bölge başına öbek açma/kapama kancası ve kameraya uzaklık döngüsü.
local tuftHooks: { [number]: { Center: Vector3, IsOn: () -> boolean, Set: (boolean) -> (), IsRubbleOn: () -> boolean, SetRubble: (boolean) -> () } } = {}

-- G26: tabela seçimi. Yakındaki tabelalardan sadece en önemli ZoneSignMaxVisible tanesi açık kalır:
-- önce oyuncunun içinde durduğu bölge, sonra tamamlanmamışlar, sonra en yakın olanlar.
local signHooks: { [number]: { Billboard: BillboardGui, Bounds: BasePart, IsComplete: () -> boolean } } = {}

-- Yüzey yeşillik sorgusu (AudioController adım yüzeyi algılama): O(1), sıfır tahsisat.
type GreenState = {
	Zone: Model,
	X0: number,
	Z0: number,
	Disp: { number },
}
local greenGrid: { [number]: { [number]: GreenState } } = {}

function ZoneController.IsGreenAt(x: number, z: number): boolean
	local cx = math.floor((x + ZONE * 0.5) / ZONE)
	local cz = math.floor((z + ZONE * 0.5) / ZONE)
	local col = greenGrid[cx]
	local state = col and col[cz]
	if not state or not state.Zone.Parent then
		return false
	end
	if state.Zone:GetAttribute("Completed") == true then
		return true
	end
	local u = (x - state.X0) / CELL - 0.5
	local v = (z - state.Z0) / CELL - 0.5
	local c0 = math.clamp(math.floor(u), 0, CGRID - 1)
	local r0 = math.clamp(math.floor(v), 0, CGRID - 1)
	local tx = math.clamp(u - c0, 0, 1)
	local ty = math.clamp(v - r0, 0, 1)
	local c1 = if c0 < CGRID - 1 then c0 + 1 else c0
	local r1 = if r0 < CGRID - 1 then r0 + 1 else r0
	local dispArr = state.Disp
	local rowA = r0 * CGRID + 1
	local rowB = r1 * CGRID + 1
	local top = dispArr[rowA + c0] + (dispArr[rowA + c1] - dispArr[rowA + c0]) * tx
	local bot = dispArr[rowB + c0] + (dispArr[rowB + c1] - dispArr[rowB + c0]) * tx
	return (top + (bot - top) * ty) >= G_FROM
end

local function updateSignVisibility()
	if GameConfig.ZoneSignMaxVisible <= 0 then
		for _, hook in signHooks do
			if hook.Billboard.Enabled then
				hook.Billboard.Enabled = false
			end
		end
		return
	end
	local char = Players.LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local cam = workspace.CurrentCamera
	local origin = if root then root.Position elseif cam then cam.CFrame.Position else nil
	if not origin then
		return
	end
	local maxDist = GameConfig.ZoneSignMaxDistance
	local candidates = {}
	for zoneId, hook in signHooks do
		local b = hook.Bounds
		local rel = b.CFrame:PointToObjectSpace(origin)
		local half = b.Size * 0.5
		local dx, dz = math.max(math.abs(rel.X) - half.X, 0), math.max(math.abs(rel.Z) - half.Z, 0)
		local dist = math.sqrt(dx * dx + dz * dz)
		if dist <= maxDist then
			table.insert(candidates, { Id = zoneId, Dist = dist, Inside = dist == 0, Done = hook.IsComplete() })
		end
	end
	table.sort(candidates, function(a, b)
		if a.Inside ~= b.Inside then
			return a.Inside
		end
		if a.Done ~= b.Done then
			return not a.Done
		end
		if a.Dist ~= b.Dist then
			return a.Dist < b.Dist
		end
		return a.Id < b.Id
	end)
	local shown = {}
	for i = 1, math.min(#candidates, GameConfig.ZoneSignMaxVisible) do
		shown[candidates[i].Id] = true
	end
	for zoneId, hook in signHooks do
		local on = shown[zoneId] == true
		if hook.Billboard.Enabled ~= on then
			hook.Billboard.Enabled = on
		end
	end
end

local function checkTuftVisibility()
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local pos = cam.CFrame.Position
	local show, hide = GameConfig.Tufts.ShowDistance, GameConfig.Tufts.HideDistance
	local opened, closed = 0, 0
	for _, hook in tuftHooks do
		local d = (pos - hook.Center).Magnitude
		local on = hook.IsOn()
		if on and d > hide then
			hook.Set(false)
		elseif not on and d <= show then
			hook.Set(true)
		end
		if hook.SetRubble then
			local rcfg = GameConfig.Visuals.Rubble
			local rOn = hook.IsRubbleOn()
			if rOn and d > rcfg.HideDistance then
				hook.SetRubble(false)
			elseif not rOn and d <= rcfg.ShowDistance then
				hook.SetRubble(true)
			end
		end
		if hook.IsOn() then
			opened += 1
		else
			closed += 1
		end
	end
	ZoneController.Stats.TuftZonesOn = opened
	ZoneController.Stats.TuftZonesOff = closed
end

local function setupZone(zone: Model)
	local zoneId = zone:GetAttribute("ZoneId")
	local def = zoneId and ZonesConfig.ById[zoneId]
	if not def then
		return
	end
	local billboard = zone:WaitForChild("BillboardGui")
	local panel = billboard:WaitForChild("Panel")
	billboard.MaxDistance = GameConfig.ZoneSignMaxDistance
	billboard.Enabled = false -- G26: updateSignVisibility açar
	local signBounds = zone:WaitForChild("Bounds") :: BasePart
	signHooks[zoneId] = {
		Billboard = billboard :: BillboardGui,
		Bounds = signBounds,
		IsComplete = function()
			return zone:GetAttribute("Completed") == true
		end,
	}
	local n = NCELLS

	-- Zemin: bölgenin doku kaplı yüzeyi, yüzey yoksa yedek parça.
	local ground = grounds[zoneId]
	if not ground then
		return
	end
	local corners = ground.Corners
	local groundPart = ground.Part
	local fallbackPart: Part? = nil
	if not groundPart then
		fallbackPart = buildFallbackGround(def)
		fallbackPart.Parent = zone
	end

	-- Yüzey yüksekliği: dünya (x, z) noktasının karo köşelerinden çift doğrusal yüksekliği (öbek, detay).
	local x0 = def.Cell.X * ZONE - ZONE / 2
	local z0 = def.Cell.Y * ZONE - ZONE / 2
	local function surfaceY(x: number, z: number): number
		local u = math.clamp((x - x0) / TILE, 0, GRID - 1e-6)
		local v = math.clamp((z - z0) / TILE, 0, GRID - 1e-6)
		local col, row = math.floor(u), math.floor(v)
		local tx, tz = u - col, v - row
		local a = row * (GRID + 1) + col + 1
		local ya, yb = corners[a].Y, corners[a + 1].Y
		local yc, yd = corners[a + GRID + 1].Y, corners[a + GRID + 2].Y
		local top = ya + (yb - ya) * tx
		return top + ((yc + (yd - yc) * tx) - top) * tz
	end
	local cellX, cellZ = table.create(n), table.create(n)
	for i = 1, n do
		cellX[i], cellZ[i] = ZonesConfig.GetCellCenter(def, i)
	end

	local levels = table.create(n, 0) -- sunucudan gelen seviye
	local shown = table.create(n, -1) -- hedef seviye (-1 = henüz çizilmedi)
	local disp = table.create(n, 0) -- dokuda görünen doluluk (0..1, animasyonlu)
	local flash = table.create(n, 0) -- dolan hücrenin kısa parlaması (0..1)
	local wetCount, fullCount = 0, 0 -- hedef seviyesi > 0 / dolu hücre sayısı

	do
		local rowMap = greenGrid[def.Cell.X]
		if not rowMap then
			rowMap = {}
			greenGrid[def.Cell.X] = rowMap
		end
		rowMap[def.Cell.Y] = {
			Zone = zone,
			X0 = x0,
			Z0 = z0,
			Disp = disp,
		}
	end

	-- Çimen öbekleri (G12, G39): tohumlu hücre seçimi. Hücreler tohumlu rastgele sırayla dizilir, ilk
	-- TileFraction × bütçe hücre öbek, bunların bir kısmı ek çiçek alır. Öbek hücre dolunca çıkar, konumu
	-- hücre merkezinden hafif kaydırılır (kare düzeni görünmez).
	local tcfg = GameConfig.Tufts
	local tuftFolder = Instance.new("Folder")
	tuftFolder.Name = "Tufts"
	tuftFolder.Parent = zone
	local tuftOf = {} -- [hücre] = { parçalar }
	local zoneCenterPos = ZonesConfig.GetCenter(def)
	local tuftsOn = true
	do
		local cam = workspace.CurrentCamera
		if cam and (cam.CFrame.Position - zoneCenterPos).Magnitude > GameConfig.Tufts.ShowDistance then
			tuftsOn = false
		end
	end
	local tuftEpoch = 0
	local tuftPlan = {} -- [hücre] = { hasFlower: boolean }
	do
		local order = table.create(n)
		for i = 1, n do
			order[i] = i
		end
		local prng = Random.new(zoneId * 7919 + 13)
		for i = n, 2, -1 do
			local j = prng:NextInteger(1, i)
			order[i], order[j] = order[j], order[i]
		end
		local tuftCells = math.min(n, math.floor(tcfg.BudgetPerZone * tcfg.TileFraction))
		local flowers = math.min(tcfg.BudgetPerZone - tuftCells, math.floor(tuftCells * tcfg.FlowerFraction))
		for k = 1, tuftCells do
			tuftPlan[order[k]] = { hasFlower = k <= flowers }
		end
	end

	-- G33: kuru kumda seyrek taş / dal / kemik. Detayın durduğu noktanın yumuşatılmış doluluğu (dokuyla aynı
	-- hesap) sıfırken görünür, iz değince kalkar. Tohumlu, istemcide, çarpışmasız ve sorgusuz. Uzakta kurulmaz.
	local rcfg = GameConfig.Visuals.Rubble
	type RubblePlan = { Kind: string, X: number, Z: number }
	local rubbleOf: { [number]: BasePart } = {}
	local rubbleOn = false
	local rubblePlan: { [number]: RubblePlan } = {} -- [hücre] = detay
	do
		local rprng = Random.new(zoneId * 6271 + 5)
		local chance = rcfg.TileFraction * (CELL / TILE) ^ 2 -- yoğunluk G33 ile aynı
		for i = 1, n do
			if rprng:NextNumber() < chance then
				local k = rprng:NextNumber()
				local bF = rcfg.BoneFraction
				local sF = bF + rcfg.StickFraction
				local scF = sF + rcfg.DryScrubFraction
				local clF = scF + rcfg.ClayPatchFraction
				local kind = if k < bF
					then "Bone"
					elseif k < sF then "Stick"
					elseif k < scF then "DryScrub"
					elseif k < clF then "ClayPatch"
					else "Rock"
				local r = Random.new(zoneId * 50021 + i)
				local half = CELL / 2
				rubblePlan[i] = { Kind = kind, X = cellX[i] + r:NextNumber(-half, half), Z = cellZ[i] + r:NextNumber(-half, half) }
			end
		end
	end
	-- Detay noktasındaki hedef doluluk (yayın seviyelerinden, çift doğrusal): > 0 ise ıslak.
	local function wetAt(x: number, z: number): boolean
		local u = (x - x0) / CELL - 0.5
		local v = (z - z0) / CELL - 0.5
		local c0 = math.clamp(math.floor(u), 0, CGRID - 1)
		local r0 = math.clamp(math.floor(v), 0, CGRID - 1)
		for r = r0, math.min(r0 + 1, CGRID - 1) do
			for c = c0, math.min(c0 + 1, CGRID - 1) do
				if shown[r * CGRID + c + 1] > 0 then
					return true
				end
			end
		end
		return false
	end
	local function removeRubble(i: number)
		local p = rubbleOf[i]
		if p then
			rubbleOf[i] = nil
			p:Destroy()
		end
	end
	local function addRubble(i: number)
		local plan = rubblePlan[i]
		if not plan or rubbleOf[i] or not rubbleOn or not rcfg.Enabled then
			return
		end
		if wetAt(plan.X, plan.Z) then
			return
		end
		local kind = plan.Kind
		local r = Random.new(zoneId * 50021 + i + 7)
		local pos = Vector3.new(plan.X, surfaceY(plan.X, plan.Z), plan.Z)
		local part: BasePart
		if kind == "DryScrub" then
			part = Instance.new("WedgePart")
		else
			part = Instance.new("Part")
		end
		part.Anchored, part.CanCollide, part.CanTouch, part.CanQuery, part.CastShadow = true, false, false, false, false
		part.Material = Enum.Material.SmoothPlastic
		part.TopSurface, part.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		local yaw = CFrame.Angles(0, r:NextNumber(0, math.pi * 2), 0)
		if kind == "Rock" then
			local w = r:NextNumber(rcfg.RockSize.Min, rcfg.RockSize.Max)
			local size = Vector3.new(w, w * r:NextNumber(0.45, 0.78), w * r:NextNumber(0.7, 1.12))
			part.Name = "Rock"
			part.Size = size
			part.Color = rcfg.RockColors[r:NextInteger(1, #rcfg.RockColors)]
			part.CFrame = CFrame.new(pos + Vector3.new(0, size.Y * 0.22, 0)) * yaw * CFrame.Angles(r:NextNumber(-0.28, 0.28), 0, r:NextNumber(-0.28, 0.28))
		elseif kind == "DryScrub" then
			local sw = r:NextNumber(rcfg.ScrubSize.Min, rcfg.ScrubSize.Max)
			local sh = sw * r:NextNumber(1.1, 1.55)
			part.Name = "DryScrub"
			part.Size = Vector3.new(sw * 0.45, sh, sw * 0.85)
			part.Color = rcfg.DryScrubColors[r:NextInteger(1, #rcfg.DryScrubColors)]
			part.CFrame = CFrame.new(pos + Vector3.new(0, sh * 0.36, 0)) * yaw * CFrame.Angles(math.rad(r:NextNumber(10, 26)), 0, 0)
		elseif kind == "ClayPatch" then
			local cw = r:NextNumber(rcfg.ClaySize.Min, rcfg.ClaySize.Max)
			local disc = part :: Part
			disc.Shape = Enum.PartType.Cylinder
			part.Name = "ClayPatch"
			part.Size = Vector3.new(0.1, cw, cw * r:NextNumber(0.72, 1.0))
			part.Color = rcfg.ClayColors[r:NextInteger(1, #rcfg.ClayColors)]
			part.CFrame = CFrame.new(pos + Vector3.new(0, 0.03, 0)) * yaw * CFrame.Angles(0, 0, math.rad(90))
		elseif kind == "Stick" then
			local len = r:NextNumber(1.4, 2.8)
			part.Name = "Stick"
			part.Size = Vector3.new(0.14, 0.14, len)
			part.Color = rcfg.StickColor
			part.CFrame = CFrame.new(pos + Vector3.new(0, 0.09, 0)) * yaw * CFrame.Angles(r:NextNumber(-0.12, 0.12), 0, 0)
		else
			part.Name = "Bone"
			part.Size = Vector3.new(0.28, 0.28, r:NextNumber(1.3, 2))
			part.Color = rcfg.BoneColor
			part.CFrame = CFrame.new(pos + Vector3.new(0, 0.16, 0)) * yaw
		end
		part.Parent = tuftFolder
		rubbleOf[i] = part
	end
	-- Değişen hücrelerin çevresindeki detayları yeniden değerlendirir.
	local function updateRubbleNear(cells: { number })
		if not rubbleOn then
			return
		end
		local seen = {}
		for _, i in cells do
			local row, col = (i - 1) // CGRID, (i - 1) % CGRID
			for r = math.max(row - 1, 0), math.min(row + 1, CGRID - 1) do
				for c = math.max(col - 1, 0), math.min(col + 1, CGRID - 1) do
					local j = r * CGRID + c + 1
					if rubblePlan[j] and not seen[j] then
						seen[j] = true
						if wetAt(rubblePlan[j].X, rubblePlan[j].Z) then
							removeRubble(j)
						else
							addRubble(j)
						end
					end
				end
			end
		end
	end

	local function removeTuft(i: number)
		local t = tuftOf[i]
		if t then
			tuftOf[i] = nil
			for _, p in t do
				p:Destroy()
			end
		end
	end

	local function addTuft(i: number, animated: boolean)
		local plan = tuftPlan[i]
		if not plan or tuftOf[i] or not tuftsOn then
			return
		end
		local tp0 = os.clock()
		local r = Random.new(zoneId * 100003 + i)
		local reach = CELL / 2 + tcfg.Overhang
		local made = {}
		local function spec(part: BasePart, size: Vector3, cf: CFrame)
			if animated then
				part.Size = size * 0.05
				part.CFrame = cf.Rotation + (cf.Position - Vector3.new(0, size.Y / 2, 0) + Vector3.new(0, size.Y * 0.025, 0))
				TweenService:Create(part, TweenInfo.new(tcfg.GrowTime, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Size = size, CFrame = cf }):Play()
			else
				part.Size = size
				part.CFrame = cf
			end
			part.Parent = tuftFolder
			table.insert(made, part)
		end
		local tx, tz = cellX[i] + r:NextNumber(-reach, reach), cellZ[i] + r:NextNumber(-reach, reach)
		-- Öbek: sivri uçlu, hafif yatık low-poly WedgePart çimen demeti (bütçe aynı: 1 parça).
		local w = r:NextNumber(tcfg.Size.Min, tcfg.Size.Max) * 0.75
		local h = w * r:NextNumber(1.2, 1.65)
		local yaw = r:NextNumber(0, math.pi * 2)
		local lean = math.rad(r:NextNumber(4, 16))
		local blade = Instance.new("WedgePart")
		blade.Name = "Tuft"
		blade.Anchored, blade.CanCollide, blade.CanTouch, blade.CanQuery, blade.CastShadow = true, false, false, false, false
		blade.Material = Enum.Material.SmoothPlastic
		blade.Color = tcfg.Colors[r:NextInteger(1, #tcfg.Colors)]
		spec(blade, Vector3.new(w * 0.65, h, w), CFrame.new(tx, surfaceY(tx, tz) + h * 0.42, tz) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(lean, 0, 0))
		if plan.hasFlower then
			local fs = tcfg.FlowerSize * r:NextNumber(0.85, 1.15)
			local bloom = Instance.new("Part")
			bloom.Name = "TuftFlower"
			bloom.Shape = Enum.PartType.Ball
			bloom.Anchored, bloom.CanCollide, bloom.CanTouch, bloom.CanQuery, bloom.CastShadow = true, false, false, false, false
			bloom.Material = Enum.Material.SmoothPlastic
			bloom.Color = GameConfig.FlowerColors[r:NextInteger(1, #GameConfig.FlowerColors)]
			local fx, fz = cellX[i] + r:NextNumber(-reach, reach), cellZ[i] + r:NextNumber(-reach, reach)
			spec(bloom, Vector3.new(fs, fs * 0.62, fs), CFrame.new(fx, surfaceY(fx, fz) + fs * 0.34, fz))
		end
		tuftOf[i] = made
		Prof.Tuft += os.clock() - tp0
		Prof.Tufts += 1
	end

	-- G25: kalan kuru yer ipucu. Bölge ilerlemesi DryHint.Threshold'u geçince kuru kum ipucu rengindedir.
	local hintOn = false
	local function wantHint(): boolean
		if zone:GetAttribute("Completed") == true then
			return false
		end
		local target = ZonesConfig.GetTarget(zone:GetAttribute("Required") or 1)
		return (zone:GetAttribute("Progress") or 0) / target >= GameConfig.DryHint.Threshold
	end
	hintOn = wantHint()

	-- Doku: bölgenin kendi EditableImage'i (kısmi bölge) ya da ortak doku (boş / tamamlanmış).
	local ownImage: EditableImage? = nil
	local ownRes = TEX
	local usingShared: EditableImage? | boolean = false -- hangi ortak doku takılı (false = hiçbiri)
	-- Kirli dikdörtgen doku pikseli cinsindendir (dahil). Büyük çizim MaxPixelsPerWrite'lık şeritlere bölünür.
	local dirtyX0, dirtyX1, dirtyY0, dirtyY1 = math.huge, -1, math.huge, -1
	local attachWhenClean = false -- dokunun başlangıç pikselleri yoksa tamamı çizilince takılır
	local flashing = 0 -- parlayan hücre sayısı

	local function clearDirty()
		dirtyX0, dirtyX1, dirtyY0, dirtyY1 = math.huge, -1, math.huge, -1
	end
	-- Hücrenin değişmesi, çift doğrusal yumuşatma yüzünden komşu hücre merkezlerine kadar pikselleri etkiler.
	local function markDirty(i: number)
		local row, col = (i - 1) // CGRID, (i - 1) % CGRID
		local k = ownRes * CELL / ZONE
		local x0 = math.max(math.floor((col - 0.5) * k - 0.5), 0)
		local x1 = math.min(math.ceil((col + 1.5) * k - 0.5), ownRes - 1)
		local y0 = math.max(math.floor((row - 0.5) * k - 0.5), 0)
		local y1 = math.min(math.ceil((row + 1.5) * k - 0.5), ownRes - 1)
		if x0 < dirtyX0 then dirtyX0 = x0 end
		if x1 > dirtyX1 then dirtyX1 = x1 end
		if y0 < dirtyY0 then dirtyY0 = y0 end
		if y1 > dirtyY1 then dirtyY1 = y1 end
	end
	local function markAllDirty()
		dirtyX0, dirtyX1, dirtyY0, dirtyY1 = 0, ownRes - 1, 0, ownRes - 1
	end

	-- Bekleyen / süren geçişler: anim[i] = { Start, From?, To, Flash }.
	local anim: { [number]: { Start: number, From: number?, To: number, Flash: boolean } } = {}
	local animCount = 0
	local tweenTime = GameConfig.TileTweenTime

	-- Parçanın dokusunu seçer: süren iş yoksa tamamlanmış bölge ortak çimen, hiç ıslak olmayan ve ipucusuz
	-- bölge ortak kum dokusunu alır (kendi dokusu silinir, bellek boşalır); diğerleri kendi dokusunu.
	local function wantShared(): EditableImage? | boolean
		if animCount > 0 or flashing > 0 then
			return false
		end
		if fullCount == n then
			return sharedGrass or false
		end
		if wetCount == 0 and not hintOn then
			return sharedSand or false
		end
		return false
	end

	local function applyTexture()
		if not groundPart then
			return
		end
		local shared = wantShared()
		if shared then
			if usingShared ~= shared then
				usingShared = shared
				groundPart.TextureContent = Content.fromObject(shared :: EditableImage)
				groundPart.Color = WHITE
			end
			if ownImage then
				ownImage:Destroy()
				ownImage = nil
				ZoneController.Stats.OwnImages -= 1
			end
			return
		end
		if not ownImage then
			local fromSand = usingShared == sharedSand and sharedSand ~= nil and not hintOn
			local img = createImage(TEX)
			ownRes = TEX
			if not img then
				img = createImage(TEXCFG.LowSize)
				ownRes = TEXCFG.LowSize
				if img then
					ZoneController.Stats.LowImages += 1
				end
			end
			if img then
				ownImage = img
				ZoneController.Stats.OwnImages += 1
				if ownRes == TEX and sandPixels then
					-- Kum kopyasıyla başla (tek yerel kopya, hesap yok) ve hemen tak.
					img:WritePixelsBuffer(Vector2.zero, Vector2.new(TEX, TEX), sandPixels :: buffer)
					usingShared = nil
					groundPart.TextureContent = Content.fromObject(img)
					groundPart.Color = WHITE
					attachWhenClean = false
				else
					attachWhenClean = true
				end
				if fromSand and not attachWhenClean then
					-- Ortak kumdan geçiş: kuru hücreler zaten kum, sadece değişen hücreler çizilir.
					clearDirty()
					for i = 1, n do
						if disp[i] > 0 or anim[i] then
							markDirty(i)
						end
					end
				else
					markAllDirty()
				end
			else
				-- Bütçe tamamen dolu: düz renk (ilerlemeye göre kum ya da çimen ortak dokusu).
				local grassy = fullCount * 2 >= n
				local fb = if grassy then sharedGrass else sharedSand
				if fb and usingShared ~= fb then
					usingShared = fb
					groundPart.TextureContent = Content.fromObject(fb)
				end
				return
			end
		end
	end

	-- Kirli dikdörtgeni kendi dokusuna çizer; en çok MaxPixelsPerWrite piksellik bir şerit, kalanı kirli kalır.
	local function renderDirty(): boolean
		if dirtyX1 < 0 then
			return false
		end
		if not ownImage then
			clearDirty() -- ortak doku ya da düz renk: çizilecek kendi dokusu yok
			return false
		end
		local tr0 = os.clock()
		local x0, x1 = dirtyX0, dirtyX1
		local y0 = dirtyY0
		local rows = math.max(TEXCFG.MaxPixelsPerWrite // (x1 - x0 + 1), 1)
		local y1 = math.min(dirtyY1, y0 + rows - 1)
		if y1 >= dirtyY1 then
			clearDirty()
		else
			dirtyY0 = y1 + 1
		end
		renderRect(ownImage, ownRes, disp, if flashing > 0 then flash else nil, hintOn, x0, y0, x1, y1)
		if attachWhenClean and dirtyX1 < 0 and groundPart then
			attachWhenClean = false
			usingShared = nil -- kendi dokusu takılı
			groundPart.TextureContent = Content.fromObject(ownImage)
			groundPart.Color = WHITE
		end
		Prof.Flush += os.clock() - tr0
		Prof.Flushes += 1
		return true
	end

	-- Zamanlayıcının çağırdığı adım: animasyonları ilerletir, kirli bölgeyi çizer.
	-- Dönüş: (iş sürüyor mu, bu karede yazdı mı). WriteInterval dolmadıysa yazmaz, sırada kalır.
	local nextWrite = 0
	local function step(now: number): (boolean, boolean)
		if now < nextWrite then
			return true, false
		end
		local ts0 = os.clock()
		for i, a in anim do
			if now >= a.Start then
				local from = a.From
				if not from then
					from = disp[i]
					a.From = from
					if a.Flash then
						addTuft(i, true)
						flashing += 1
					end
				end
				local t = math.min((now - a.Start) / (a.Dur or tweenTime), 1)
				disp[i] = (from :: number) + (a.To - (from :: number)) * easeOut(t)
				if a.Flash then
					flash[i] = if t < 0.4 then t / 0.4 else 1 - (t - 0.4) / 0.6
				end
				markDirty(i)
				if t >= 1 then
					disp[i] = a.To
					if a.Flash then
						flash[i] = 0
						flashing -= 1
					end
					anim[i] = nil
					animCount -= 1
				end
			end
		end
		applyTexture()
		local wrote = renderDirty()
		if animCount == 0 then
			applyTexture() -- iş bitti: gerekiyorsa ortak dokuya geç
		end
		nextWrite = now + TEXCFG.WriteInterval
		Prof.Step += os.clock() - ts0
		return animCount > 0 or dirtyX1 >= 0, wrote
	end

	local function kick()
		startRendering(zoneId, step)
	end

	-- delay nil: anında (ilk çizim, kayıt yükleme, otomasyon). growTuft: dolan hücrenin öbeği büyüyerek çıkar.
	-- dur: geçiş süresi (nil = TileTweenTime). G42: aşınan hücre daha yavaş kuma döner.
	local function paint(i: number, level: number, delay: number?, growTuft: boolean?, dur: number?)
		local old = shown[i]
		local wasFull = old >= FULL
		if old > 0 then wetCount -= 1 end
		if wasFull then fullCount -= 1 end
		shown[i] = level
		if level > 0 then wetCount += 1 end
		if level >= FULL then fullCount += 1 end
		local ratio = CellCodec.LevelRatio(level)
		if not delay then
			if anim[i] then
				if anim[i].Flash and anim[i].From then
					flash[i] = 0
					flashing -= 1
				end
				anim[i] = nil
				animCount -= 1
			end
			disp[i] = ratio
			markDirty(i)
			if level >= FULL then
				addTuft(i, growTuft == true)
			else
				removeTuft(i)
			end
			return
		end
		if level < FULL then
			removeTuft(i)
		end
		if anim[i] then
			if anim[i].Flash and anim[i].From then
				flash[i] = 0
				flashing -= 1
				markDirty(i)
			end
		else
			animCount += 1
		end
		anim[i] = { Start = os.clock() + delay, To = ratio, Flash = level >= FULL and not wasFull, Dur = dur }
	end

	-- G25: eşik geçilince (veya geri inince) kuru yerler tek seferde yeniden çizilir.
	local function updateHint()
		local want = wantHint()
		if want == hintOn then
			return
		end
		hintOn = want
		markAllDirty()
		applyTexture()
		kick()
	end

	-- Yedek zeminin rengi: ilerleme oranına göre kumdan çimene.
	local function updateFallback()
		if not fallbackPart then
			return
		end
		local target = ZonesConfig.GetTarget(zone:GetAttribute("Required") or 1)
		local ratio = if zone:GetAttribute("Completed") == true then 1 else math.clamp((zone:GetAttribute("Progress") or 0) / target, 0, 1)
		fallbackPart.Color = GameConfig.SandColor:Lerp(GameConfig.GrassColors[1], ratio)
	end

	-- G18b: sadece AttributeChanged'in bildirdiği parçalar çözülür ve karşılaştırılır.
	-- allDirty: ilk çizim ve tamamlanma (tüm hücreler). playerPour: bu yenilemede oyuncu dökümü var (PourSeq).
	local dirty: { [number]: boolean } = {}
	local allDirty = true
	local playerPour = false
	local zoneCenter = ZonesConfig.GetCenter(def)
	-- G39: fırça izinin çizgi animasyonu. Önceki döküm noktası StrokeGap içindeyse yeni hücreler önceki
	-- noktadan bu noktaya doğru PourTick boyunca sırayla belirir (iz fırça gibi akar).
	local lastStroke: { X: number, Z: number, T: number }? = nil

	-- Hedef seviyeleri sunucu attribute'larından okur ve farkları çizer.
	-- Animasyon sadece oyuncu dökümünde ve tamamlanmada. Otomasyon hücreleri (G18b) anında çizilir.
	local function refresh(instant: boolean)
		local t0 = os.clock()
		local completed = zone:GetAttribute("Completed") == true
		local cells: { number }
		if allDirty or completed then
			cells = table.create(n)
			for i = 1, n do
				cells[i] = i
			end
			if not completed then
				for k = 1, CellCodec.ChunkCount do
					CellCodec.DecodeChunk(zone:GetAttribute(CellCodec.AttrNames[k]), k, levels)
				end
			end
		else
			cells = {}
			for k in dirty do
				CellCodec.DecodeChunk(zone:GetAttribute(CellCodec.AttrNames[k]), k, levels)
				for _, i in CellCodec.ChunkCells[k] do
					table.insert(cells, i)
				end
			end
		end
		allDirty = false
		table.clear(dirty)
		local byPlayer = playerPour
		playerPour = false
		Prof.Decode += os.clock() - t0
		local origin = zone:GetAttribute("PourPoint")
		local animate = not instant and typeof(origin) == "Vector3" and (byPlayer or completed)
		local growTufts = false
		if not instant and not animate then
			local cam = workspace.CurrentCamera
			growTufts = cam ~= nil and (cam.CFrame.Position - zoneCenter).Magnitude <= GameConfig.AutoAnimDistance
		end

		local changed = {}
		for _, i in cells do
			local target = if completed then FULL else levels[i]
			if target ~= shown[i] then
				table.insert(changed, i)
			end
		end
		local tp0 = os.clock()
		if #changed > 0 then
			local delays: { [number]: number } = {}
			if animate then
				local ox, oz = origin.X, origin.Z
				if completed then
					-- Tamamlanma dalgası: son döküm noktasından tüm bölgeye.
					local maxDist = 0
					for _, i in changed do
						local d = math.sqrt((cellX[i] - ox) ^ 2 + (cellZ[i] - oz) ^ 2)
						delays[i] = d
						maxDist = math.max(maxDist, d)
					end
					for _, i in changed do
						delays[i] = if maxDist > 0 then delays[i] / maxDist * GameConfig.CompleteWaveTime else 0
					end
				else
					local now = os.clock()
					local prev = lastStroke
					if prev and now - prev.T <= GameConfig.PourBrush.StrokeGap and (prev.X ~= ox or prev.Z ~= oz) then
						-- Fırça izi: hücre, önceki noktadan bu noktaya giden çizgide nerede ise o kadar gecikir.
						local dx, dz = ox - prev.X, oz - prev.Z
						local len2 = dx * dx + dz * dz
						for _, i in changed do
							local t = math.clamp(((cellX[i] - prev.X) * dx + (cellZ[i] - prev.Z) * dz) / len2, 0, 1)
							delays[i] = t * GameConfig.PourTick
						end
					else
						for _, i in changed do
							local d = math.sqrt((cellX[i] - ox) ^ 2 + (cellZ[i] - oz) ^ 2)
							delays[i] = math.min(d / GameConfig.TileWaveSpeed, GameConfig.PourWaveTime)
						end
					end
					lastStroke = { X = ox, Z = oz, T = now }
				end
			end
			-- G42: kum fırtınası aşınması (otomasyon yolu, seviye düştü): yakındaysa hücre yavaşça kuma döner ve
			-- birkaç noktada kum savrulur. Kayıt yükleme (instant) ve uzak bölge anında çizilir.
			local erodeNear = false
			if not instant and not animate and not completed then
				local cam = workspace.CurrentCamera
				erodeNear = cam ~= nil and (cam.CFrame.Position - zoneCenter).Magnitude <= GameConfig.Weather.Storm.ErodeDustDistance
			end
			local eroded = {}
			local storm = GameConfig.Weather.Storm
			for _, i in changed do
				local level = if completed then FULL else levels[i]
				if erodeNear and shown[i] >= 0 and level < shown[i] then
					table.insert(eroded, i)
					paint(i, level, math.random() * storm.ErodeSpread, false, storm.ErodeFadeTime)
				else
					paint(i, level, if animate then delays[i] else nil, growTufts)
				end
			end
			if #eroded > 0 and workspace:GetAttribute("StormState") == "Storm" then
				local points = {}
				local stepK = math.max(1, #eroded // storm.ErodeDustPoints)
				for k = 1, #eroded, stepK do
					local i = eroded[k]
					table.insert(points, Vector3.new(cellX[i], 0, cellZ[i]))
					if #points >= storm.ErodeDustPoints then
						break
					end
				end
				playErodeDust(points)
			end
			updateRubbleNear(changed)
			applyTexture()
			kick()
		end
		local t1 = os.clock()
		Prof.Paint += t1 - tp0
		Prof.Refresh += t1 - t0
		Prof.Refreshes += 1
		ZoneController.Stats.RefreshMs = (t1 - t0) * 1000
	end

	-- Aynı karede gelen attribute değişikliklerini tek çizimde topla.
	local pending = false
	local function schedule()
		if pending then
			return
		end
		pending = true
		task.defer(function()
			pending = false
			refresh(false)
		end)
	end

	-- Tabela
	local title = panel:WaitForChild("Title") :: TextLabel
	local status = panel:WaitForChild("Status") :: TextLabel
	local progressText = panel:WaitForChild("ProgressText") :: TextLabel
	local bar = panel:WaitForChild("ProgressBar") :: Frame
	local fill = bar:WaitForChild("Fill") :: Frame
	title.Text = if def then def.DisplayName else zone.Name
	local function updateSign(instant: boolean)
		local tg0 = os.clock()
		-- Yüzde, tamamlanma hedefine göre (G10): %90 su = %100 / Complete.
		local target = ZonesConfig.GetTarget(zone:GetAttribute("Required") or 1)
		local progress = zone:GetAttribute("Progress") or 0
		local completed = zone:GetAttribute("Completed") == true
		local ratio = if completed then 1 else math.clamp(progress / target, 0, 1)
		status.Text = if completed then "Complete" else string.format("%d%%", math.floor(ratio * 100))
		if completed and def.Income > 0 then
			progressText.Text = "+" .. Format.Rate(def.Income) .. "/s" -- G22: tamamlanmış bölgenin geliri
		else
			progressText.Text = Format.Number(if completed then target else progress) .. " / " .. Format.Number(target)
		end
		local size = UDim2.fromScale(ratio, 1)
		if instant then
			fill.Size = size
		else
			TweenService:Create(fill, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = size }):Play()
		end
		Prof.Sign += os.clock() - tg0
	end

	-- İlk çizim animasyonsuz
	refresh(true)
	applyTexture()
	kick() -- ilk doku zamanlayıcıyla, şerit şerit (yüklemede takılma olmasın)
	updateSign(true)
	updateFallback()

	-- G23: uzak bölgenin öbeklerini kapat / yakınlaşınca kademeli kur (kontrol: checkTuftVisibility, 0.5 sn'de bir).
	tuftHooks[zoneId] = {
		Center = zoneCenterPos,
		IsRubbleOn = function()
			return rubbleOn
		end,
		SetRubble = function(on: boolean)
			if on == rubbleOn then
				return
			end
			rubbleOn = on
			if not on then
				for i in rubbleOf do
					removeRubble(i)
				end
				return
			end
			for i in rubblePlan do
				addRubble(i)
			end
		end,
		IsOn = function()
			return tuftsOn
		end,
		Set = function(on: boolean)
			if on == tuftsOn then
				return
			end
			tuftsOn = on
			tuftEpoch += 1
			if not on then
				for i in tuftOf do
					removeTuft(i)
				end
				return
			end
			local epoch = tuftEpoch
			task.spawn(function()
				local made = 0
				for i in tuftPlan do
					if epoch ~= tuftEpoch then
						return
					end
					if shown[i] >= FULL and not tuftOf[i] then
						addTuft(i, false)
						made += 1
						if made % GameConfig.Tufts.RebuildPerStep == 0 then
							task.wait()
						end
					end
				end
			end)
		end,
	}

	-- Bitkiler: canlı tamamlanmada büyüyerek çıkar, sonradan giren oyuncuda animasyonsuz (G12).
	local liveCompleteUntil = 0
	-- G23: bitkiler Map/Plants/Plants_<ZoneId> altındadır ve uzakta akıştan çıkar. Canlı tamamlanmada klasör gelince
	-- ve sonradan akışla gelen bitki modelleri (10 sn içinde) büyüyerek çıkar.
	local plantsName = "Plants_" .. zoneId
	local plantsRoot = workspace:WaitForChild("Map"):WaitForChild("Plants")
	local function watchPlants(folder: Instance)
		folder.ChildAdded:Connect(function(plant)
			if os.clock() < liveCompleteUntil then
				growPlants(plant, true)
			end
		end)
	end
	plantsRoot.ChildAdded:Connect(function(child)
		if child.Name == plantsName then
			watchPlants(child)
			if os.clock() < liveCompleteUntil then
				growPlants(child)
			end
		end
	end)
	do
		local existingPlants = plantsRoot:FindFirstChild(plantsName)
		if existingPlants then
			watchPlants(existingPlants)
		end
	end
	local lastSeq = zone:GetAttribute("PourSeq") or 0
	-- G32: basılı dökümde sunucu her PourTick'te yazar. Sıçrama, ıslak disk ve ses bölge başına en çok
	-- PourFx.MinInterval'da bir oynar; aradaki dökümlerin suyu bir sonraki efektin boyutuna eklenir.
	local lastFx = -math.huge
	local fxAmount = 0
	local wasCompleted = zone:GetAttribute("Completed") == true

	zone.AttributeChanged:Connect(function(attr)
		if attr == "PourSeq" then
			local seq = zone:GetAttribute("PourSeq") or 0
			if seq ~= lastSeq then
				lastSeq = seq
				playerPour = true
				local point = zone:GetAttribute("PourPoint")
				fxAmount += zone:GetAttribute("PourAmount") or 1
				local fxNow = os.clock()
				if typeof(point) == "Vector3" and fxNow - lastFx >= GameConfig.PourFx.MinInterval then
					lastFx = fxNow
					local amount = fxAmount
					fxAmount = 0
					-- G29: defer ile akışın değdiği yer bilinir (G35b: akış nişan noktasına düşer)
					task.defer(function()
						playPourFx(WaterFxController.GetImpact(point) or point, amount)
					end)
				end
			end
		elseif attr == "Completed" then
			local now = zone:GetAttribute("Completed") == true
			if now and not wasCompleted and typeof(zone:GetAttribute("PourPoint")) == "Vector3" then
				liveCompleteUntil = os.clock() + 10
				local bounds = zone:FindFirstChild("Bounds") :: BasePart?
				playCompleteBurst(zoneId, if bounds then bounds.Position else zone:GetPivot().Position)
				local plants = plantsRoot:FindFirstChild(plantsName)
				if plants then
					growPlants(plants)
				end
			end
			wasCompleted = now
		end
		if attr == "Completed" then
			allDirty = true
			schedule()
		elseif string.sub(attr, 1, 5) == "Cells" then
			local k = tonumber(string.sub(attr, 6))
			if k and CellCodec.ChunkCells[k] then
				dirty[k] = true
			else
				allDirty = true
			end
			schedule()
		end
		if attr == "Progress" or attr == "Required" or attr == "Completed" then
			updateSign(false)
			updateFallback()
			updateHint()
		end
	end)
end

function ZoneController:Init() end

function ZoneController:Start()
	buildPourPools()
	-- Zemin kurulumu yield eder (CreateMeshPartAsync); diğer controller'ları bekletmemek için ayrı iş parçacığında.
	task.spawn(function()
		buildAllGrounds()
		task.spawn(function()
			while true do
				task.wait(1)
				local folder = groundFolder
				if folder and folder:GetAttribute("Profile") == true then
					for key, value in Prof do
						folder:SetAttribute("Prof_" .. key, value)
					end
					for key, value in ZoneController.Stats do
						folder:SetAttribute("Stat_" .. key, value)
					end
				end
			end
		end)
		task.spawn(function()
			while true do
				task.wait(GameConfig.Tufts.VisibilityInterval)
				checkTuftVisibility()
			end
		end)
		task.spawn(function()
			while true do
				task.wait(GameConfig.ZoneSignInterval)
				updateSignVisibility()
			end
		end)
		local zones = workspace:WaitForChild("Map"):WaitForChild("Zones")
		for _, zone in zones:GetChildren() do
			task.spawn(setupZone, zone)
		end
		zones.ChildAdded:Connect(function(zone)
			task.spawn(setupZone, zone)
		end)
	end)
end

return ZoneController
