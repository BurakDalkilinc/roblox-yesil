-- ZoneController (G04, G10): karo renkleri ve bölge tabelaları.
-- Karo durumu sunucudadır; istemci bölge attribute'larını okur ve çizer:
--   Tiles1..K  karo doluluk seviyeleri (TileCodec), yoksa kuru
--   PourPoint  son döküm noktası; nil ise (kayıt yükleme) değişiklikler animasyonsuz çizilir
--   Completed  true ise tüm karolar yeşil

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))
local TileCodec = require(Shared:WaitForChild("Util"):WaitForChild("TileCodec"))

local FULL = TileCodec.FULL_LEVEL
local COLOR_TWEEN = TweenInfo.new(GameConfig.TileTweenTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local POP_UP = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local POP_DOWN = TweenInfo.new(0.22, Enum.EasingStyle.Bounce, Enum.EasingDirection.Out)

local ZoneController = {}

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

-- Döküm noktasındaki zemin yüksekliği (karoların üstü); bulunamazsa noktanın kendisi.
local function groundAt(tilesFolder: Instance, point: Vector3): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { tilesFolder }
	local hit = workspace:Raycast(Vector3.new(point.X, point.Y + 6, point.Z), Vector3.new(0, -30, 0), params)
	return if hit then hit.Position else point
end

local function playPourFx(tilesFolder: Instance, point: Vector3, amount: number)
	local cfg = GameConfig.PourFx
	local root = math.sqrt(math.max(amount, 1))
	local ground = groundAt(tilesFolder, point)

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
	b.Leaves:Emit(cfg.LeafCount)
	b.Sparkles:Emit(cfg.SparkleCount)
end

-- Yeni dikilen bitkileri küçükten büyüterek gösterir (sadece canlı tamamlanmada).
local function growPlants(plants: Instance)
	local cfg = GameConfig.CompleteFx
	local info = TweenInfo.new(cfg.PlantGrowTime, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	local rng = Random.new()
	for _, plant in plants:GetChildren() do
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

local function setupZone(zone: Model)
	local zoneId = zone:GetAttribute("ZoneId")
	if not zoneId then
		return
	end
	local tilesFolder = zone:WaitForChild("Tiles")
	local billboard = zone:WaitForChild("BillboardGui")
	local panel = billboard:WaitForChild("Panel")

	-- Karolar geç replike olabilir: beklenen sayıya kadar bekle.
	local def = ZonesConfig.ById[zoneId]
	local expected = TileCodec.TileCount
	billboard.MaxDistance = GameConfig.ZoneSignMaxDistance
	local waited = 0
	while #tilesFolder:GetChildren() < expected and waited < 10 do
		waited += task.wait(0.1)
	end

	-- tiles[Index]
	local tiles: { BasePart } = {}
	for _, tile in tilesFolder:GetChildren() do
		local index = tile:GetAttribute("Index")
		if tile:IsA("BasePart") and type(index) == "number" then
			tiles[index] = tile
		end
	end
	local n = expected

	-- Her karo için sabit çimen tonu ve taban konumu.
	local grass = table.create(n)
	local basePos = table.create(n)
	for i = 1, n do
		grass[i] = GameConfig.GrassColors[Random.new(zoneId * 1000 + i):NextInteger(1, #GameConfig.GrassColors)]
		basePos[i] = if tiles[i] then tiles[i].Position else Vector3.zero
	end

	-- Çimen öbekleri (G12): tohumlu seçim. Bölgenin karoları tohumlu rastgele sırayla dizilir,
	-- ilk TileFraction × bütçe karo öbek, bunların bir kısmı ek çiçek alır. Seçim lekenin kenarına
	-- bakmaz (kenar her dökümde kayar); bunun yerine öbekler karo sınırını aşar, her kenar düzensizleşir.
	local tcfg = GameConfig.Tufts
	local tuftFolder = Instance.new("Folder")
	tuftFolder.Name = "Tufts"
	tuftFolder.Parent = zone
	local tuftOf = {} -- [karo] = { Parts = {...}, Specs = {...} }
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
		local tile = tiles[i]
		if not plan or not tile or tuftOf[i] then
			return
		end
		local r = Random.new(zoneId * 100003 + i)
		local reach = GameConfig.ZoneTileSize / 2 + tcfg.Overhang
		local top = basePos[i].Y + tile.Size.Y / 2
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
		local center = Vector3.new(basePos[i].X + ox, top + h * 0.25, basePos[i].Z + oz)
		spec(blade, Vector3.new(w, h, w), CFrame.new(center))
		if plan.hasFlower then
			local fs = tcfg.FlowerSize
			local bloom = Instance.new("Part")
			bloom.Name = "TuftFlower"
			bloom.Shape = Enum.PartType.Ball
			bloom.Anchored, bloom.CanCollide, bloom.CanTouch, bloom.CanQuery, bloom.CastShadow = true, false, false, false, false
			bloom.Material = Enum.Material.SmoothPlastic
			bloom.Color = GameConfig.FlowerColors[r:NextInteger(1, #GameConfig.FlowerColors)]
			local fx, fz = basePos[i].X + r:NextNumber(-reach, reach), basePos[i].Z + r:NextNumber(-reach, reach)
			spec(bloom, Vector3.new(fs, fs, fs), CFrame.new(fx, top + fs / 2 + 0.15, fz))
		end
		tuftOf[i] = made
	end

	local levels = table.create(n, 0) -- sunucudan gelen seviye
	local shown = table.create(n, -1) -- çizilen seviye (-1 = henüz çizilmedi)
	local gen = table.create(n, 0) -- bekleyen animasyonu iptal etmek için sayaç

	local function colorFor(i: number, level: number): Color3
		if level <= 0 then
			return GameConfig.SandColor
		elseif level >= FULL then
			return grass[i]
		end
		local min = GameConfig.WetSandMinBlend
		local t = min + (1 - min) * TileCodec.LevelRatio(level)
		return GameConfig.SandColor:Lerp(GameConfig.WetSandColor, t)
	end

	local function paint(i: number, level: number, delay: number?)
		local tile = tiles[i]
		if not tile then
			return
		end
		local wasFull = shown[i] >= FULL
		shown[i] = level
		gen[i] += 1
		if not delay then
			tile.Color = colorFor(i, level)
			tile.Position = basePos[i]
			if level >= FULL then
				addTuft(i, false)
			else
				removeTuft(i)
			end
			return
		end
		if level < FULL then
			removeTuft(i)
		end
		local myGen = gen[i]
		task.delay(delay, function()
			if gen[i] ~= myGen then
				return
			end
			TweenService:Create(tile, COLOR_TWEEN, { Color = colorFor(i, level) }):Play()
			if level >= FULL and not wasFull then
				addTuft(i, true)
				local up = TweenService:Create(tile, POP_UP, { Position = basePos[i] + Vector3.new(0, GameConfig.TilePopHeight, 0) })
				up.Completed:Once(function()
					if gen[i] == myGen then
						TweenService:Create(tile, POP_DOWN, { Position = basePos[i] }):Play()
					end
				end)
				up:Play()
			end
		end)
	end

	-- Hedef seviyeleri sunucu attribute'larından okur ve farkları çizer.
	local function refresh(instant: boolean)
		local completed = zone:GetAttribute("Completed") == true
		if not completed then
			for k = 1, TileCodec.ChunkCount do
				TileCodec.DecodeChunk(zone:GetAttribute(TileCodec.AttrNames[k]), k, levels)
			end
		end
		local origin = zone:GetAttribute("PourPoint")
		local animate = not instant and typeof(origin) == "Vector3"

		local changed = {}
		local maxDist = 0
		local dists = {}
		for i = 1, n do
			local target = if completed then FULL else levels[i]
			if target ~= shown[i] then
				table.insert(changed, i)
				if animate then
					local p = basePos[i]
					local d = math.sqrt((p.X - origin.X) ^ 2 + (p.Z - origin.Z) ^ 2)
					dists[i] = d
					maxDist = math.max(maxDist, d)
				end
			end
		end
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
			paint(i, target, delay)
		end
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
		-- Yüzde, tamamlanma hedefine göre (G10): %90 su = %100 / Complete.
		local target = ZonesConfig.GetTarget(zone:GetAttribute("Required") or 1)
		local progress = zone:GetAttribute("Progress") or 0
		local completed = zone:GetAttribute("Completed") == true
		local ratio = if completed then 1 else math.clamp(progress / target, 0, 1)
		status.Text = if completed then "Complete" else string.format("%d%%", math.floor(ratio * 100))
		progressText.Text = Format.Number(if completed then target else progress) .. " / " .. Format.Number(target)
		local size = UDim2.fromScale(ratio, 1)
		if instant then
			fill.Size = size
		else
			TweenService:Create(fill, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = size }):Play()
		end
	end

	-- İlk çizim animasyonsuz
	refresh(true)
	updateSign(true)

	-- Bitkiler: canlı tamamlanmada büyüyerek çıkar, sonradan giren oyuncuda animasyonsuz (G12).
	local liveCompleteUntil = 0
	zone.ChildAdded:Connect(function(child)
		if child.Name == "Plants" and os.clock() < liveCompleteUntil then
			growPlants(child)
		end
	end)
	local lastSeq = zone:GetAttribute("PourSeq") or 0
	local wasCompleted = zone:GetAttribute("Completed") == true

	zone.AttributeChanged:Connect(function(attr)
		if attr == "PourSeq" then
			local seq = zone:GetAttribute("PourSeq") or 0
			if seq ~= lastSeq then
				lastSeq = seq
				local point = zone:GetAttribute("PourPoint")
				if typeof(point) == "Vector3" then
					playPourFx(tilesFolder, point, zone:GetAttribute("PourAmount") or 1)
				end
			end
		elseif attr == "Completed" then
			local now = zone:GetAttribute("Completed") == true
			if now and not wasCompleted and typeof(zone:GetAttribute("PourPoint")) == "Vector3" then
				liveCompleteUntil = os.clock() + 10
				local bounds = zone:FindFirstChild("Bounds") :: BasePart?
				playCompleteBurst(zoneId, if bounds then bounds.Position else zone:GetPivot().Position)
				local plants = zone:FindFirstChild("Plants")
				if plants then
					growPlants(plants)
				end
			end
			wasCompleted = now
		end
		if attr == "Completed" or string.sub(attr, 1, 5) == "Tiles" then
			schedule()
		end
		if attr == "Progress" or attr == "Required" or attr == "Completed" then
			updateSign(false)
		end
	end)
end

function ZoneController:Init() end

function ZoneController:Start()
	buildPourPools()
	local zones = workspace:WaitForChild("Map"):WaitForChild("Zones")
	for _, zone in zones:GetChildren() do
		task.spawn(setupZone, zone)
	end
	zones.ChildAdded:Connect(function(zone)
		task.spawn(setupZone, zone)
	end)
end

return ZoneController
