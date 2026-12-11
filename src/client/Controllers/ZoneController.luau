-- ZoneController (G04, G10, G15): bölge zemini, karo renkleri ve bölge tabelaları.
-- Karo durumu sunucudadır; istemci bölge attribute'larını okur ve çizer:
--   Tiles1..K  karo doluluk seviyeleri (TileCodec), yoksa kuru
--   PourPoint  son döküm noktası; nil ise (kayıt yükleme) değişiklikler animasyonsuz çizilir
--   Completed  true ise tüm karolar yeşil
-- G15: bölge zeminleri low-poly EditableMesh yüzeyleridir (karo başına 2 üçgen, karo başına bir renk
-- ID'si; bütçe yüzünden bölgeler ortak bir mesh'te). Kurulamazsa bölge yedek düz parçayla çizilir,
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
local TileCodec = require(Shared:WaitForChild("Util"):WaitForChild("TileCodec"))
local AudioConfig = require(Shared:WaitForChild("Config"):WaitForChild("AudioConfig"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))
local WaterFxController = require(script.Parent:WaitForChild("WaterFxController")) -- G29: sıçrama akışın değdiği yerde

local FULL = TileCodec.FULL_LEVEL
local GROUND = GameConfig.ZoneGround
local GRID = TileCodec.GridSize
local TILE = GameConfig.ZoneTileSize
local SURFACE_TOP = GROUND.BaseHeight + GROUND.HeightJitter -- yüzeyin en yüksek köşesi
local WHITE = Color3.new(1, 1, 1)

local ZoneController = {}

-- Ölçüm (G15 test/performans): Heartbeat'teki renk güncellemesi ve son yeniden çizim süresi.
ZoneController.Stats = {
	MeshZones = 0,
	FallbackZones = 0,
	BuildMs = 0, -- tüm bölge yüzeylerinin toplam kurulum süresi
	RefreshMs = 0, -- son refresh (attribute -> değişen karolar)
	StepMs = 0, -- son karedeki renk animasyonu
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

	-- G27: ses efektle aynı anda başlar. Pop döküm başına bir kez, karo dalgası yetişsin diye kısa gecikmeli.
	AudioController.PlayAt("Pour", ground + Vector3.new(0, 0.5, 0))
	AudioController.PlayAt("Pop", ground + Vector3.new(0, 0.5, 0), AudioConfig.PopDelay)

	splashNext = splashNext % #splashPool + 1
	local sp = splashPool[splashNext]
	sp.Part.Position = ground + Vector3.new(0, 0.4, 0)
	sp.Emitter:Emit(math.floor(math.min(cfg.SplashMax, cfg.SplashMin + cfg.SplashPerSqrtWater * root)))

	ringNext = ringNext % #ringPool + 1
	local r = ringPool[ringNext]
	if r.Tween then
		r.Tween:Cancel()
	end
	local radius = math.min(cfg.RingMaxRadius, cfg.RingMinRadius + cfg.RingPerSqrtWater * root)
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

-- Yeni dikilen bitkileri küçükten büyüterek gösterir (sadece canlı tamamlanmada).
local function growPlants(plants: Instance, single: boolean?)
	local cfg = GameConfig.CompleteFx
	local info = TweenInfo.new(cfg.PlantGrowTime, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	local rng = Random.new()
	-- single: plants bir bitki modelidir (klasör değil)
	for _, plant in (if single then { plants } else plants:GetChildren()) do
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

-- Zemin yüzeyi (G15) ------------------------------------------------------
-- Köşeler dünya ızgarasındadır (gx, gz = köşenin dünya konumu / TILE). Yükseklik, yatay kayma ve
-- karo köşegeni bu tamsayı koordinatlardan tohumlanır: her istemcide aynıdır ve iki komşu bölge
-- ortak kenarlarındaki köşeleri aynı hesaplar, yani bölgeler arasında çatlak oluşmaz.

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

-- Bölge zeminleri EditableMesh'lerde toplanır. İstemcinin "editable" bellek bütçesi mesh'in boyutundan
-- çok mesh SAYISINA bağlıdır (Studio'da ~8 mesh, telefonda daha az olabilir), bu yüzden bölge başına
-- ayrı mesh yerine bir mesh'e üçgen sınırına kadar bölge konur (24 bölge = 19.200 üçgen = tek mesh).
-- Bölge başına: karo başına 2 üçgen, üçgen başına ayrı normal (düz/low-poly gölgelendirme), karo başına
-- bir renk ID'si (karonun 6 köşesi aynı rengi paylaşır). Komşu bölgelerin kenar köşeleri aynı konumdadır.
local MESH_TRIANGLE_LIMIT = 20_000 -- motor sınırı (EditableMesh), denge sayısı değil
local TRIS_PER_ZONE = 2 * GRID * GRID

type Ground = {
	Mesh: EditableMesh?, -- nil ise yedek zemin
	ColorIds: { number }?, -- [karo] = renk ID'si
	Corners: { Vector3 },
	FailReason: string?,
}
local grounds: { [number]: Ground } = {} -- [ZoneId]
local groundFolder: Folder? = nil

-- defs listesindeki bölgeleri tek bir mesh'e kurar. Dönüş: MeshPart, EditableMesh, colorIds[ZoneId] veya hata.
local function buildGroundMesh(defs: { any }, cornersOf: { [number]: { Vector3 } }): (MeshPart?, EditableMesh?, { [number]: { number } }?, string?)
	if not GROUND.MeshEnabled then
		return nil, nil, nil, "MeshEnabled = false"
	end
	local okCreate, em = pcall(function()
		return AssetService:CreateEditableMesh()
	end)
	if not okCreate then
		return nil, nil, nil, "CreateEditableMesh error: " .. tostring(em)
	elseif not em then
		return nil, nil, nil, "editable memory budget exhausted"
	end
	local mesh = em :: EditableMesh
	local part: MeshPart? = nil
	local colorIdsOf: { [number]: { number } } = {}
	local ok, err = pcall(function()
		-- G23b: motor köşeleri MeshPart'ın CFrame'ine göre olduğu gibi çizer (mesh'i ortalamaz). Köşeler bu
		-- yüzden grubun sınır kutusu merkezine göre yerel yazılır ve parça o merkeze konur. Eskiden köşeler
		-- dünya koordinatıyla yazılıyordu; 24 bölgelik tek mesh'in merkezi (0,0,0) olduğu için fark edilmedi,
		-- 3 mesh'te (G23) zemin rengi öbeklerden 40–200 stud kaymış çiziliyordu.
		local minV, maxV = Vector3.one * math.huge, -Vector3.one * math.huge
		for _, def in defs do
			for _, l in cornersOf[def.Id] do
				minV, maxV = minV:Min(l), maxV:Max(l)
			end
		end
		local origin = (minV + maxV) / 2
		local W = GRID + 1
		local n = TileCodec.TileCount
		for _, def in defs do
			local positions = cornersOf[def.Id]
			local localPositions = table.create(#positions)
			for k, l in positions do
				localPositions[k] = l - origin
			end
			local vids = mesh:BatchAdd(Enum.MeshAttribute.Vertex, localPositions)

			local gx0 = def.Cell.X * GameConfig.ZoneCellSize / TILE - GRID / 2
			local gz0 = def.Cell.Y * GameConfig.ZoneCellSize / TILE - GRID / 2
			local faces, normals, faceTile = {}, {}, {}
			for row = 0, GRID - 1 do
				for col = 0, GRID - 1 do
					-- a(x0,z0) b(x0,z1) c(x1,z0) d(x1,z1); bu sıralar üstten bakınca önyüzü verir.
					local a = row * W + col + 1
					local b, c = a + W, a + 1
					local d = b + 1
					local flip = Random.new(GROUND.Seed * 7_919 + (gx0 + col) * 31_337 + (gz0 + row) * 1_013):NextInteger(0, 1) == 1
					local tris = if flip then { { a, b, d }, { a, d, c } } else { { a, b, c }, { c, b, d } }
					local tile = row * GRID + col + 1
					for _, t in tris do
						table.insert(faces, { vids[t[1]], vids[t[2]], vids[t[3]] })
						local p1, p2, p3 = positions[t[1]], positions[t[2]], positions[t[3]]
						table.insert(normals, (p2 - p1):Cross(p3 - p1).Unit)
						table.insert(faceTile, tile)
					end
				end
			end
			local fids = mesh:BatchAdd(Enum.MeshAttribute.Face, faces)
			local nids = mesh:BatchAdd(Enum.MeshAttribute.Normal, normals)
			local cids = mesh:BatchAdd(Enum.MeshAttribute.Color, table.create(n, GameConfig.SandColor), table.create(n, 1))
			local nAttr, cAttr = table.create(#fids), table.create(#fids)
			for f, _ in fids do
				local nid, cid = nids[f], cids[faceTile[f]]
				nAttr[f] = { nid, nid, nid }
				cAttr[f] = { cid, cid, cid }
			end
			mesh:BatchSetFaceAttributes(fids, nAttr)
			mesh:BatchSetFaceAttributes(fids, cAttr)
			colorIdsOf[def.Id] = cids
		end
		mesh:RemoveUnused() -- AddFace'in otomatik oluşturduğu normal/renk/UV'ler

		local p = AssetService:CreateMeshPartAsync(Content.fromObject(mesh), {
			CollisionFidelity = Enum.CollisionFidelity.Box,
			RenderFidelity = Enum.RenderFidelity.Precise,
		})
		p.CFrame = CFrame.new(origin)
		p.Anchored = true
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = false
		p.CastShadow = false
		p.Material = Enum.Material.SmoothPlastic
		p.Color = WHITE -- köşe renkleri parça rengiyle çarpılır
		part = p
	end)
	if not ok then
		mesh:Destroy()
		return nil, nil, nil, "mesh build error: " .. tostring(err)
	end
	return part, mesh, colorIdsOf, nil
end

-- Config'teki tüm bölgelerin zeminini kurar (haritanın replike olmasını beklemez).
local function buildAllGrounds()
	local t0 = os.clock()
	groundFolder = Instance.new("Folder")
	groundFolder.Name = "ZoneGround"
	groundFolder.Parent = workspace
	local perMesh = math.max(1, MESH_TRIANGLE_LIMIT // TRIS_PER_ZONE)
	local cornersOf = {}
	local groups = {}
	for k, def in ZonesConfig.List do
		cornersOf[def.Id] = buildCorners(def)
		local g = (k - 1) // perMesh + 1
		groups[g] = groups[g] or {}
		table.insert(groups[g], def)
	end
	for g, defs in groups do
		local part, mesh, colorIdsOf, reason = buildGroundMesh(defs, cornersOf)
		if part then
			part.Name = "Ground" .. g
			part.Parent = groundFolder
		else
			local ids = {}
			for _, def in defs do
				table.insert(ids, def.Id)
			end
			warn("[ZoneController] ground mesh failed, using fallback for zones", table.concat(ids, ","), "-", reason)
		end
		for _, def in defs do
			grounds[def.Id] = {
				Mesh = mesh,
				ColorIds = colorIdsOf and colorIdsOf[def.Id],
				Corners = cornersOf[def.Id],
				FailReason = reason,
			}
			if mesh then
				ZoneController.Stats.MeshZones += 1
			else
				ZoneController.Stats.FallbackZones += 1
			end
		end
	end
	ZoneController.Stats.BuildMs = (os.clock() - t0) * 1000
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

-- Renk animasyonları tek bir Heartbeat bağlantısından yürür; iş yokken bağlantı kapanır.
local steppers: { [(number) -> boolean]: boolean } = {}
local stepConn: RBXScriptConnection? = nil

local function startStepping(fn: (number) -> boolean)
	steppers[fn] = true
	if stepConn then
		return
	end
	stepConn = RunService.Heartbeat:Connect(function()
		local t0 = os.clock()
		for f in steppers do
			if not f(t0) then
				steppers[f] = nil
			end
		end
		local ms = (os.clock() - t0) * 1000
		ZoneController.Stats.StepMs = ms
		ZoneController.Stats.StepMaxMs = math.max(ZoneController.Stats.StepMaxMs, ms)
		if next(steppers) == nil and stepConn then
			stepConn:Disconnect()
			stepConn = nil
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

local function updateSignVisibility()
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
	local n = TileCodec.TileCount

	-- Zemin: ortak yüzeydeki karo renkleri, yüzey yoksa yedek parça.
	local ground = grounds[zoneId]
	if not ground then
		return
	end
	local corners = ground.Corners
	local mesh, colorIds = ground.Mesh, ground.ColorIds
	local fallbackPart: Part? = nil
	if not mesh then
		fallbackPart = buildFallbackGround(def)
		fallbackPart.Parent = zone
	end

	-- Her karo için sabit çimen tonu, merkez (hesaplanan) ve yüzey yüksekliği (4 köşenin ortalaması).
	local grass = table.create(n)
	local tileX, tileZ, tileY = table.create(n), table.create(n), table.create(n)
	for i = 1, n do
		grass[i] = GameConfig.GrassColors[Random.new(zoneId * 1000 + i):NextInteger(1, #GameConfig.GrassColors)]
		tileX[i], tileZ[i] = ZonesConfig.GetTileCenter(def, i)
		local row, col = (i - 1) // GRID, (i - 1) % GRID
		local a = row * (GRID + 1) + col + 1
		tileY[i] = (corners[a].Y + corners[a + 1].Y + corners[a + GRID + 1].Y + corners[a + GRID + 2].Y) / 4
	end

	-- Çimen öbekleri (G12): tohumlu seçim. Bölgenin karoları tohumlu rastgele sırayla dizilir,
	-- ilk TileFraction × bütçe karo öbek, bunların bir kısmı ek çiçek alır. Seçim lekenin kenarına
	-- bakmaz (kenar her dökümde kayar); bunun yerine öbekler karo sınırını aşar, her kenar düzensizleşir.
	local tcfg = GameConfig.Tufts
	local tuftFolder = Instance.new("Folder")
	tuftFolder.Name = "Tufts"
	tuftFolder.Parent = zone
	local tuftOf = {} -- [karo] = { Parts = {...}, Specs = {...} }
	-- G23: kameraya uzak bölgede öbekler kurulmaz. Başlangıç durumu kameraya uzaklığa göre.
	local zoneCenterPos = ZonesConfig.GetCenter(def)
	local tuftsOn = true
	do
		local cam = workspace.CurrentCamera
		if cam and (cam.CFrame.Position - zoneCenterPos).Magnitude > GameConfig.Tufts.ShowDistance then
			tuftsOn = false
		end
	end
	local tuftEpoch = 0
	local tuftPlan = {} -- [karo] = { hasFlower: boolean }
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
		local tuftTiles = math.min(n, math.floor(tcfg.BudgetPerZone * tcfg.TileFraction))
		local flowers = math.min(tcfg.BudgetPerZone - tuftTiles, math.floor(tuftTiles * tcfg.FlowerFraction))
		for k = 1, tuftTiles do
			tuftPlan[order[k]] = { hasFlower = k <= flowers }
		end
	end

	-- G33: kuru kumda seyrek taş / dal / kemik. Sadece kuru (seviye 0) karoda görünür, karo ıslanınca kalkar.
	-- Tohumlu, istemcide, çarpışmasız ve sorgusuz (dökme / yerleştirme raycast'i görmez). Kameraya uzakta kurulmaz.
	local rcfg = GameConfig.Visuals.Rubble
	local rubbleOf: { [number]: BasePart } = {}
	local rubbleOn = false
	local rubblePlan = {} -- [karo] = "Rock" | "Stick" | "Bone"
	do
		local rprng = Random.new(zoneId * 6271 + 5)
		for i = 1, n do
			if rprng:NextNumber() < rcfg.TileFraction then
				local k = rprng:NextNumber()
				rubblePlan[i] = if k < rcfg.BoneFraction then "Bone" elseif k < rcfg.BoneFraction + rcfg.StickFraction then "Stick" else "Rock"
			end
		end
	end
	local function removeRubble(i: number)
		local p = rubbleOf[i]
		if p then
			rubbleOf[i] = nil
			p:Destroy()
		end
	end
	local function addRubble(i: number)
		local kind = rubblePlan[i]
		if not kind or rubbleOf[i] or not rubbleOn or not rcfg.Enabled then
			return
		end
		local r = Random.new(zoneId * 50021 + i)
		local half = TILE / 2 - 0.3
		local pos = Vector3.new(tileX[i] + r:NextNumber(-half, half), tileY[i], tileZ[i] + r:NextNumber(-half, half))
		local part = Instance.new("Part")
		part.Anchored, part.CanCollide, part.CanTouch, part.CanQuery, part.CastShadow = true, false, false, false, false
		part.Material = Enum.Material.SmoothPlastic
		part.TopSurface, part.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		local yaw = CFrame.Angles(0, r:NextNumber(0, math.pi * 2), 0)
		if kind == "Rock" then
			local w = r:NextNumber(rcfg.RockSize.Min, rcfg.RockSize.Max)
			local size = Vector3.new(w, w * r:NextNumber(0.5, 0.8), w * r:NextNumber(0.7, 1.1))
			part.Name = "Rock"
			part.Size = size
			part.Color = rcfg.RockColors[r:NextInteger(1, #rcfg.RockColors)]
			part.CFrame = CFrame.new(pos + Vector3.new(0, size.Y * 0.25, 0)) * yaw * CFrame.Angles(r:NextNumber(-0.25, 0.25), 0, r:NextNumber(-0.25, 0.25))
		elseif kind == "Stick" then
			local len = r:NextNumber(1.4, 2.8)
			part.Name = "Stick"
			part.Size = Vector3.new(0.14, 0.14, len)
			part.Color = rcfg.StickColor
			part.CFrame = CFrame.new(pos + Vector3.new(0, 0.1, 0)) * yaw * CFrame.Angles(r:NextNumber(-0.12, 0.12), 0, 0)
		else
			part.Name = "Bone"
			part.Size = Vector3.new(0.3, 0.3, r:NextNumber(1.3, 2))
			part.Color = rcfg.BoneColor
			part.CFrame = CFrame.new(pos + Vector3.new(0, 0.18, 0)) * yaw
		end
		part.Parent = tuftFolder
		rubbleOf[i] = part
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
		local reach = GameConfig.ZoneTileSize / 2 + tcfg.Overhang
		local top = tileY[i]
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
		local ox, oz = r:NextNumber(-reach, reach), r:NextNumber(-reach, reach)
		-- Öbek: basık, yarı gömülü low-poly top (çimen tümseği).
		local w = r:NextNumber(tcfg.Size.Min, tcfg.Size.Max) * 1.3
		local h = w * 0.6
		local blade = Instance.new("Part")
		blade.Name = "Tuft"
		blade.Shape = Enum.PartType.Ball
		blade.Anchored, blade.CanCollide, blade.CanTouch, blade.CanQuery, blade.CastShadow = true, false, false, false, false
		blade.Material = Enum.Material.SmoothPlastic
		blade.Color = tcfg.Colors[r:NextInteger(1, #tcfg.Colors)]
		local center = Vector3.new(tileX[i] + ox, top + h * 0.25, tileZ[i] + oz)
		spec(blade, Vector3.new(w, h, w), CFrame.new(center))
		if plan.hasFlower then
			local fs = tcfg.FlowerSize
			local bloom = Instance.new("Part")
			bloom.Name = "TuftFlower"
			bloom.Shape = Enum.PartType.Ball
			bloom.Anchored, bloom.CanCollide, bloom.CanTouch, bloom.CanQuery, bloom.CastShadow = true, false, false, false, false
			bloom.Material = Enum.Material.SmoothPlastic
			bloom.Color = GameConfig.FlowerColors[r:NextInteger(1, #GameConfig.FlowerColors)]
			local fx, fz = tileX[i] + r:NextNumber(-reach, reach), tileZ[i] + r:NextNumber(-reach, reach)
			spec(bloom, Vector3.new(fs, fs, fs), CFrame.new(fx, top + fs / 2 + 0.15, fz))
		end
		tuftOf[i] = made
		Prof.Tuft += os.clock() - tp0
		Prof.Tufts += 1
	end

	local levels = table.create(n, 0) -- sunucudan gelen seviye
	local shown = table.create(n, -1) -- çizilen (hedef) seviye (-1 = henüz çizilmedi)
	local current = table.create(n, GameConfig.SandColor) -- yüzeyde şu an görünen renk

	-- G25: kalan kuru yer ipucu. Bölge ilerlemesi DryHint.Threshold'u geçince kuru karolar ipucu rengindedir.
	local hintOn = false
	local function wantHint(): boolean
		if zone:GetAttribute("Completed") == true then
			return false
		end
		local target = ZonesConfig.GetTarget(zone:GetAttribute("Required") or 1)
		return (zone:GetAttribute("Progress") or 0) / target >= GameConfig.DryHint.Threshold
	end
	hintOn = wantHint()

	local function colorFor(i: number, level: number): Color3
		if level <= 0 then
			return if hintOn then GameConfig.DryHint.Color else GameConfig.SandColor
		elseif level >= FULL then
			return grass[i]
		end
		local min = GameConfig.WetSandMinBlend
		local t = min + (1 - min) * TileCodec.LevelRatio(level)
		return GameConfig.SandColor:Lerp(GameConfig.WetSandColor, t)
	end

	-- Yüzeye yazılacak renkler bir kare boyunca toplanır, tek BatchSetValues ile yazılır.
	-- Sadece değişen karoların renk ID'leri yazılır, mesh'in geri kalanına dokunulmaz.
	local writeIds, writeColors = {}, {}
	local function setColor(i: number, color: Color3)
		current[i] = color
		if colorIds then
			table.insert(writeIds, colorIds[i])
			table.insert(writeColors, color)
		end
	end
	local function flush()
		if #writeIds > 0 then
			if mesh then
				local t0 = os.clock()
				mesh:BatchSetValues(writeIds, writeColors)
				Prof.Flush += os.clock() - t0
				Prof.Flushes += 1
			end
			table.clear(writeIds)
			table.clear(writeColors)
		end
	end

	-- Bekleyen / süren renk geçişleri: anim[i] = { Start, To, Flash, From? }.
	-- Pop: dolan karo önce açık renge parlar, sonra çimen tonuna oturur (köşeler komşu karolarla
	-- paylaşıldığı için yükseltme yerine renk kullanılır). Öbek aynı anda büyüyerek çıkar.
	local anim: { [number]: { Start: number, To: Color3, Flash: boolean, From: Color3? } } = {}
	local animCount = 0
	local tweenTime = GameConfig.TileTweenTime

	local function step(now: number): boolean
		local ts0 = os.clock()
		for i, a in anim do
			if now >= a.Start then
				local from = a.From
				if not from then
					from = current[i]
					a.From = from
					if a.Flash then
						addTuft(i, true)
					end
				end
				local t = math.min((now - a.Start) / tweenTime, 1)
				local color
				if a.Flash then
					local peak = a.To:Lerp(WHITE, GROUND.PopFlash)
					color = if t < 0.4 then (from :: Color3):Lerp(peak, easeOut(t / 0.4)) else peak:Lerp(a.To, easeOut((t - 0.4) / 0.6))
				else
					color = (from :: Color3):Lerp(a.To, easeOut(t))
				end
				setColor(i, color)
				if t >= 1 then
					anim[i] = nil
					animCount -= 1
				end
			end
		end
		flush()
		Prof.Step += os.clock() - ts0
		return animCount > 0
	end

	-- delay nil: anında boya (ilk çizim, kayıt yükleme, otomasyon). growTuft: dolan karonun öbeği büyüyerek çıkar.
	local function paint(i: number, level: number, delay: number?, growTuft: boolean?)
		local wasFull = shown[i] >= FULL
		shown[i] = level
		if not delay then
			if anim[i] then
				anim[i] = nil
				animCount -= 1
			end
			setColor(i, colorFor(i, level))
			if level >= FULL then
				addTuft(i, growTuft == true)
			else
				removeTuft(i)
			end
			if level <= 0 then
				addRubble(i)
			else
				removeRubble(i)
			end
			return
		end
		if level < FULL then
			removeTuft(i)
		end
		if level > 0 then
			removeRubble(i)
		end
		if not anim[i] then
			animCount += 1
		end
		anim[i] = { Start = os.clock() + delay, To = colorFor(i, level), Flash = level >= FULL and not wasFull }
		startStepping(step)
	end

	-- G25: eşik geçilince (veya geri inince) kuru karolar tek seferde yeniden boyanır. Süren animasyonlu
	-- karolara dokunulmaz (hedef renkleri zaten seviyelerinden gelir). Mesh'e sadece bu anda yazılır.
	local function updateHint()
		local want = wantHint()
		if want == hintOn then
			return
		end
		hintOn = want
		for i = 1, n do
			if shown[i] == 0 and not anim[i] then
				setColor(i, colorFor(i, 0))
			end
		end
		flush()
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
	-- allDirty: ilk çizim ve tamamlanma (tüm karolar). playerPour: bu yenilemede oyuncu dökümü var (PourSeq).
	local dirty: { [number]: boolean } = {}
	local allDirty = true
	local playerPour = false
	local zoneCenter = ZonesConfig.GetCenter(def)

	-- Hedef seviyeleri sunucu attribute'larından okur ve farkları çizer.
	-- Dalga sadece oyuncu dökümünde ve tamamlanmada oynar. Otomasyon karoları (G18b) dalgasız, anında
	-- boyanır: paylaşılan mesh'e her karede renk yazmak motor tarafında pahalıdır (mesh yeniden yüklenir).
	local function refresh(instant: boolean)
		local t0 = os.clock()
		local completed = zone:GetAttribute("Completed") == true
		local tiles: { number }
		if allDirty or completed then
			tiles = table.create(n)
			for i = 1, n do
				tiles[i] = i
			end
			if not completed then
				for k = 1, TileCodec.ChunkCount do
					TileCodec.DecodeChunk(zone:GetAttribute(TileCodec.AttrNames[k]), k, levels)
				end
			end
		else
			tiles = {}
			for k in dirty do
				TileCodec.DecodeChunk(zone:GetAttribute(TileCodec.AttrNames[k]), k, levels)
				for _, i in TileCodec.ChunkTiles[k] do
					table.insert(tiles, i)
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
		local maxDist = 0
		local dists = {}
		for _, i in tiles do
			local target = if completed then FULL else levels[i]
			if target ~= shown[i] then
				table.insert(changed, i)
				if animate then
					local d = math.sqrt((tileX[i] - origin.X) ^ 2 + (tileZ[i] - origin.Z) ^ 2)
					dists[i] = d
					maxDist = math.max(maxDist, d)
				end
			end
		end
		local tp0 = os.clock()
		for _, i in changed do
			local target = if completed then FULL else levels[i]
			local delay = nil
			if animate then
				if completed then
					-- Tamamlanma dalgası: son döküm noktasından tüm bölgeye.
					delay = if maxDist > 0 then dists[i] / maxDist * GameConfig.CompleteWaveTime else 0
				else
					delay = math.min(dists[i] / GameConfig.TileWaveSpeed, GameConfig.PourWaveTime)
				end
			end
			paint(i, target, delay, growTufts)
		end
		flush()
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
				if shown[i] == 0 then
					addRubble(i)
				end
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
				for i = 1, n do
					if epoch ~= tuftEpoch then
						return
					end
					if shown[i] >= FULL and tuftPlan[i] and not tuftOf[i] then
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
					-- G29: OnPour (oyuncu attribute'u) aynı karede gelir; defer ile akışın değdiği yer bilinir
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
		elseif string.sub(attr, 1, 5) == "Tiles" then
			local k = tonumber(string.sub(attr, 6))
			if k and TileCodec.ChunkTiles[k] then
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
