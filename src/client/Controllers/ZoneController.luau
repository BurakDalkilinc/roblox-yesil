-- ZoneController (G04): karo yeşillenmesi, kilit kenarları, bölge tabelaları.
-- Karo renkleri sadece istemcide çizilir; sunucu yalnızca bölge attribute'larını günceller.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))

local ZoneController = {}

local states = {} -- [zone] = { ... }

local function targetGreenCount(zone: Model, total: number): number
	if zone:GetAttribute("Completed") then
		return total
	end
	local required = zone:GetAttribute("Required") or 1
	local progress = zone:GetAttribute("Progress") or 0
	return math.clamp(math.floor(progress / required * total), 0, total)
end

local function setupZone(zone: Model)
	local zoneId = zone:GetAttribute("ZoneId")
	if not zoneId then
		return
	end
	local tilesFolder = zone:WaitForChild("Tiles")
	local border = zone:WaitForChild("Border")
	local billboard = zone:WaitForChild("BillboardGui")
	local panel = billboard:WaitForChild("Panel")

	-- Karolar geç replike olabilir: beklenen sayıya kadar bekle.
	local def = ZonesConfig.ById[zoneId]
	local expected = if def then def.GridSize * def.GridSize else 0
	local waited = 0
	while #tilesFolder:GetChildren() < expected and waited < 10 do
		waited += task.wait(0.1)
	end

	-- Karoları Index'e göre sırala, sonra bölge Id'siyle tohumlanmış karışık sıra çıkar.
	local tiles = tilesFolder:GetChildren()
	table.sort(tiles, function(a, b)
		return (a:GetAttribute("Index") or 0) < (b:GetAttribute("Index") or 0)
	end)
	local total = #tiles
	local order = table.create(total)
	for i = 1, total do
		order[i] = i
	end
	local rng = Random.new(zoneId)
	for i = total, 2, -1 do
		local j = rng:NextInteger(1, i)
		order[i], order[j] = order[j], order[i]
	end

	-- Her karo için sabit çimen tonu ve taban konumu.
	local grass = {}
	local basePos = {}
	for i, tile in tiles do
		grass[i] = GameConfig.GrassColors[Random.new(zoneId * 1000 + i):NextInteger(1, #GameConfig.GrassColors)]
		basePos[i] = (tile :: BasePart).Position
	end

	local state = { Shown = 0, Tweens = {}, BorderTween = nil }
	states[zone] = state

	local function paintTile(slot: number, animate: boolean, toGreen: boolean)
		local idx = order[slot]
		local tile = tiles[idx] :: BasePart
		local color = if toGreen then grass[idx] else GameConfig.SandColor
		if not animate then
			tile.Color = color
			return
		end
		TweenService:Create(tile, TweenInfo.new(GameConfig.TileTweenTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Color = color }):Play()
		local up = TweenService:Create(tile, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = basePos[idx] + Vector3.new(0, GameConfig.TilePopHeight, 0) })
		up.Completed:Once(function()
			TweenService:Create(tile, TweenInfo.new(0.22, Enum.EasingStyle.Bounce, Enum.EasingDirection.Out), { Position = basePos[idx] }):Play()
		end)
		up:Play()
	end

	local function updateTiles(instant: boolean)
		local target = targetGreenCount(zone, total)
		local from = state.Shown
		if target == from then
			return
		end
		state.Shown = target
		if target > from then
			local step = math.min(GameConfig.TileStagger, GameConfig.TileStaggerMaxTotal / math.max(target - from, 1))
			for slot = from + 1, target do
				if instant then
					paintTile(slot, false, true)
				else
					task.delay((slot - from - 1) * step, function()
						if state.Shown >= slot then
							paintTile(slot, true, true)
						end
					end)
				end
			end
		else
			for slot = target + 1, from do
				paintTile(slot, not instant, false)
			end
		end
	end

	-- Kilit kenarı: kilitliyken görünür, açılınca veya tamamlanınca solar.
	local function updateBorder(instant: boolean)
		local locked = zone:GetAttribute("Unlocked") == false and not zone:GetAttribute("Completed")
		local goal = if locked then GameConfig.BorderTransparency else 1
		if state.BorderTween then
			state.BorderTween:Cancel()
			state.BorderTween = nil
		end
		for _, wall in border:GetChildren() do
			if wall:IsA("BasePart") then
				if instant then
					wall.Transparency = goal
				else
					local tw = TweenService:Create(wall, TweenInfo.new(GameConfig.BorderFadeTime, Enum.EasingStyle.Quad), { Transparency = goal })
					tw:Play()
					state.BorderTween = tw
				end
			end
		end
	end

	-- Tabela
	local title = panel:WaitForChild("Title") :: TextLabel
	local status = panel:WaitForChild("Status") :: TextLabel
	local progressText = panel:WaitForChild("ProgressText") :: TextLabel
	local bar = panel:WaitForChild("ProgressBar") :: Frame
	local fill = bar:WaitForChild("Fill") :: Frame
	title.Text = if def then def.DisplayName else zone.Name
	local function updateSign(instant: boolean)
		local required = zone:GetAttribute("Required") or 0
		local progress = zone:GetAttribute("Progress") or 0
		local completed = zone:GetAttribute("Completed") == true
		local unlocked = zone:GetAttribute("Unlocked") == true
		local ratio = if completed then 1 else math.clamp(progress / math.max(required, 1), 0, 1)
		if not unlocked and not completed then
			status.Text = "Locked"
			progressText.Visible = false
			bar.Visible = false
		else
			progressText.Visible = true
			bar.Visible = true
			status.Text = if completed then "Complete" else string.format("%d%%", math.floor(ratio * 100))
			progressText.Text = Format.Number(if completed then required else progress) .. " / " .. Format.Number(required)
		end
		local size = UDim2.fromScale(ratio, 1)
		if instant then
			fill.Size = size
		else
			TweenService:Create(fill, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = size }):Play()
		end
	end

	-- İlk çizim animasyonsuz
	updateTiles(true)
	updateBorder(true)
	updateSign(true)

	for _, attr in { "Progress", "Required", "Completed" } do
		zone:GetAttributeChangedSignal(attr):Connect(function()
			updateTiles(false)
			updateBorder(false)
			updateSign(false)
		end)
	end
	zone:GetAttributeChangedSignal("Unlocked"):Connect(function()
		updateBorder(false)
		updateSign(false)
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
