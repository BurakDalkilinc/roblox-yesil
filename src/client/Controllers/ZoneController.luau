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
			return
		end
		local myGen = gen[i]
		task.delay(delay, function()
			if gen[i] ~= myGen then
				return
			end
			TweenService:Create(tile, COLOR_TWEEN, { Color = colorFor(i, level) }):Play()
			if level >= FULL and not wasFull then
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

	zone.AttributeChanged:Connect(function(attr)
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
	local zones = workspace:WaitForChild("Map"):WaitForChild("Zones")
	for _, zone in zones:GetChildren() do
		task.spawn(setupZone, zone)
	end
	zones.ChildAdded:Connect(function(zone)
		task.spawn(setupZone, zone)
	end)
end

return ZoneController
