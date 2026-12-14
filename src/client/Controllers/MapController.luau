-- MapController: tam ekran etkileşimli Çöl Haritası (M tuşu veya ActionDock "Map" ile açılır).
-- Köşede sürekli duran mini harita yoktur; oyun ekranı sade kalır, sadece açıldığında 7 halkalı (112 bölge)
-- canlı harita görünür ve yalnızca açıkken güncellenir.
--   * Gösterilenler: 112 bölgenin canlı yeşillendirme durumu, Vaha, Yapılar, Dronlar, Develer, Arkadaşlar ve Oyuncu yön oku.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local GameConfig = require(Config:WaitForChild("GameConfig"))
local ZonesConfig = require(Config:WaitForChild("ZonesConfig"))
local DroneConfig = require(Config:WaitForChild("DroneConfig"))

local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local ActionDock = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ActionDock"))
local StructureController = require(script.Parent:WaitForChild("StructureController"))

local MCFG = GameConfig.Map

-- Sıcak çöl haritası renk paleti (denge sayısı değil)
local COL_PARCHMENT = Color3.fromRGB(250, 238, 202)
local COL_MAP_BG = Color3.fromRGB(224, 194, 134)
local COL_STROKE = Color3.fromRGB(78, 50, 32)
local COL_TEXT_DARK = Color3.fromRGB(62, 38, 22)
local COL_TEXT_MUTED = Color3.fromRGB(112, 78, 48)
local COL_ZONE_DRY = Color3.fromRGB(234, 204, 142)
local COL_ZONE_WET = Color3.fromRGB(148, 204, 92)
local COL_ZONE_DONE = Color3.fromRGB(64, 186, 84)
local COL_OASIS = Color3.fromRGB(36, 198, 212)
local COL_OASIS_RING = Color3.fromRGB(82, 196, 86)
local COL_PLAYER = Color3.fromRGB(255, 255, 255)
local COL_FRIEND = Color3.fromRGB(72, 168, 255)
local COL_CAMEL = Color3.fromRGB(244, 168, 44)
local COL_STRUCT = Color3.fromRGB(26, 148, 152)
local COL_DRONE = Color3.fromRGB(110, 245, 255)
local COL_RED = Color3.fromRGB(216, 78, 64)

local MapController = {}

local player = Players.LocalPlayer
local menuContext: InputContext
local placementContext: InputContext
local closeAction: InputAction

local zonesFolder: Instance? = nil
local structuresFolder: Instance? = nil
local camelsFolder: Instance? = nil
local dronesFolder: Instance? = nil
local zoneById: { [number]: Instance } = {}

local screenGui: ScreenGui
local fullBackdrop: TextButton
local fullPanel: Frame
local fullPop: UIScale
local fullCanvas: Frame
local fullZonesCount: TextLabel
local fullPercentLabel: TextLabel
local fullInfoName: TextLabel
local fullInfoRing: TextLabel
local fullInfoProg: TextLabel
local fullPlayerArrow: Frame
local fullZoneButtons: { [number]: TextButton } = {}
local fullMarkers: { [string]: Frame } = {}

local isOpen = false
local hoveredZoneId: number? = nil

local cellSize = GameConfig.ZoneCellSize
local worldSpan = (ZonesConfig.RingCount * 2 + 1 + MCFG.WorldPadding * 2) * cellSize

local function addCorner(parent: Instance, r: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = parent
	return c
end

local function addStroke(parent: Instance, thick: number, color: Color3?, trans: number?)
	local s = Instance.new("UIStroke")
	s.Thickness = thick
	s.Color = color or COL_STROKE
	s.Transparency = trans or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function getZoneRatio(zoneId: number): (number, boolean)
	local model = zoneById[zoneId]
	if not model then
		return 0, false
	end
	if model:GetAttribute("Completed") == true then
		return 1, true
	end
	local req = model:GetAttribute("Required")
	local target = ZonesConfig.GetTarget(if type(req) == "number" then req else 150)
	local prog = model:GetAttribute("Progress")
	local ratio = math.clamp((if type(prog) == "number" then prog else 0) / math.max(target, 1), 0, 1)
	return ratio, false
end

local function colorForZone(ratio: number, completed: boolean): Color3
	if completed then
		return COL_ZONE_DONE
	elseif ratio <= 0.005 then
		return COL_ZONE_DRY
	end
	return COL_ZONE_DRY:Lerp(COL_ZONE_WET, math.clamp(ratio ^ 0.75, 0, 1))
end

local function worldToFull(x: number, z: number): (number, number)
	return 0.5 + x / worldSpan, 0.5 + z / worldSpan
end

local function getLocalRoot(): BasePart?
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function getLookDegrees(): number
	local cam = workspace.CurrentCamera
	if not cam then
		return 0
	end
	local look = cam.CFrame.LookVector
	-- Kuzey = -Z (0 deg), Doğu = +X (90 deg)
	return math.deg(math.atan2(look.X, -look.Z))
end

local function makeArrow(parent: Instance, sizePx: number, zIndex: number): Frame
	local holder = Instance.new("Frame")
	holder.Name = "PlayerArrow"
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Size = UDim2.fromOffset(sizePx, sizePx)
	holder.BackgroundTransparency = 1
	holder.ZIndex = zIndex
	holder.Parent = parent

	local dot = Instance.new("Frame")
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.fromScale(0.5, 0.56)
	dot.Size = UDim2.fromScale(0.62, 0.62)
	dot.BackgroundColor3 = COL_PLAYER
	dot.ZIndex = zIndex + 1
	dot.Parent = holder
	addCorner(dot, 99)
	addStroke(dot, 2, COL_STROKE)

	local tip = Instance.new("Frame")
	tip.AnchorPoint = Vector2.new(0.5, 0.5)
	tip.Position = UDim2.fromScale(0.5, 0.18)
	tip.Size = UDim2.fromScale(0.36, 0.36)
	tip.Rotation = 45
	tip.BackgroundColor3 = COL_RED
	tip.ZIndex = zIndex
	tip.Parent = holder
	addStroke(tip, 1.4, COL_STROKE)

	return holder
end

local function getOrMakeMarker(key: string, sizePx: number, color: Color3, zIndex: number, isRound: boolean, strokeColor: Color3?): Frame
	local m = fullMarkers[key]
	if not m then
		m = Instance.new("Frame")
		m.Name = "M_" .. key
		m.AnchorPoint = Vector2.new(0.5, 0.5)
		m.Size = UDim2.fromOffset(sizePx, sizePx)
		m.BackgroundColor3 = color
		m.ZIndex = zIndex
		m.Parent = fullCanvas
		if isRound then
			addCorner(m, 99)
		else
			addCorner(m, 2)
		end
		addStroke(m, 1.4, strokeColor or COL_STROKE)
		fullMarkers[key] = m
	end
	m.BackgroundColor3 = color
	m.Visible = true
	return m
end

local function buildUI()
	local playerGui = player:WaitForChild("PlayerGui")
	screenGui = Instance.new("ScreenGui")
	screenGui.Name = "WorldMap"
	screenGui.ResetOnSpawn = false
	screenGui.DisplayOrder = 6
	screenGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	screenGui.Parent = playerGui

	fullBackdrop = Instance.new("TextButton")
	fullBackdrop.Name = "Backdrop"
	fullBackdrop.Position = UDim2.fromOffset(-40, -80)
	fullBackdrop.Size = UDim2.new(1, 80, 1, 160)
	fullBackdrop.BackgroundColor3 = Color3.fromRGB(24, 16, 10)
	fullBackdrop.BackgroundTransparency = 0.45
	fullBackdrop.Text = ""
	fullBackdrop.AutoButtonColor = false
	fullBackdrop.Visible = false
	fullBackdrop.ZIndex = 20
	fullBackdrop.Parent = screenGui
	fullBackdrop.Activated:Connect(function()
		MapController:Close()
	end)

	fullPanel = Instance.new("Frame")
	fullPanel.Name = "FullMap"
	fullPanel.AnchorPoint = Vector2.new(0.5, 0.5)
	fullPanel.Position = UDim2.fromScale(0.5, 0.5)
	fullPanel.Size = UDim2.fromScale(0.76, 0.84)
	fullPanel.BackgroundColor3 = COL_PARCHMENT
	fullPanel.BackgroundTransparency = 0.02
	fullPanel.Visible = false
	fullPanel.ZIndex = 22
	fullPanel.Parent = screenGui
	addCorner(fullPanel, 22)
	addStroke(fullPanel, 3.2)

	local limit = Instance.new("UISizeConstraint")
	limit.MinSize = Vector2.new(360, 380)
	limit.MaxSize = Vector2.new(740, 680)
	limit.Parent = fullPanel

	fullPop = Instance.new("UIScale")
	fullPop.Name = "Pop"
	fullPop.Scale = 1
	fullPop.Parent = fullPanel

	-- Üst başlık + canlı özet sayaçları (sayılar ayrı etiketlerde)
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.Position = UDim2.new(0.035, 0, 0, 10)
	header.Size = UDim2.new(0.93, 0, 0, 42)
	header.ZIndex = 23
	header.Parent = fullPanel

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Size = UDim2.fromScale(0.36, 1)
	title.Font = Enum.Font.FredokaOne
	title.Text = "Desert Map"
	title.TextColor3 = COL_TEXT_DARK
	title.TextScaled = true
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 24
	title.Parent = header

	local zonesTag = Instance.new("TextLabel")
	zonesTag.BackgroundTransparency = 1
	zonesTag.Position = UDim2.fromScale(0.38, 0.22)
	zonesTag.Size = UDim2.fromScale(0.11, 0.56)
	zonesTag.Font = Enum.Font.GothamBold
	zonesTag.Text = "Zones"
	zonesTag.TextColor3 = COL_TEXT_MUTED
	zonesTag.TextScaled = true
	zonesTag.TextXAlignment = Enum.TextXAlignment.Right
	zonesTag.ZIndex = 24
	zonesTag.Parent = header

	fullZonesCount = Instance.new("TextLabel")
	fullZonesCount.BackgroundTransparency = 1
	fullZonesCount.Position = UDim2.fromScale(0.50, 0.14)
	fullZonesCount.Size = UDim2.fromScale(0.16, 0.72)
	fullZonesCount.Font = Enum.Font.FredokaOne
	fullZonesCount.Text = "0 / 112"
	fullZonesCount.TextColor3 = COL_ZONE_DONE
	fullZonesCount.TextScaled = true
	fullZonesCount.TextXAlignment = Enum.TextXAlignment.Left
	fullZonesCount.ZIndex = 24
	fullZonesCount.Parent = header

	fullPercentLabel = Instance.new("TextLabel")
	fullPercentLabel.BackgroundTransparency = 1
	fullPercentLabel.Position = UDim2.fromScale(0.67, 0.14)
	fullPercentLabel.Size = UDim2.fromScale(0.14, 0.72)
	fullPercentLabel.Font = Enum.Font.FredokaOne
	fullPercentLabel.Text = "0%"
	fullPercentLabel.TextColor3 = COL_OASIS
	fullPercentLabel.TextScaled = true
	fullPercentLabel.TextXAlignment = Enum.TextXAlignment.Right
	fullPercentLabel.ZIndex = 24
	fullPercentLabel.Parent = header

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseButton"
	closeBtn.AnchorPoint = Vector2.new(1, 0.5)
	closeBtn.Position = UDim2.fromScale(1, 0.5)
	closeBtn.Size = UDim2.fromOffset(38, 38)
	closeBtn.BackgroundColor3 = COL_RED
	closeBtn.Font = Enum.Font.FredokaOne
	closeBtn.Text = "X"
	closeBtn.TextColor3 = Color3.new(1, 1, 1)
	closeBtn.TextScaled = true
	closeBtn.ZIndex = 25
	closeBtn.Parent = header
	addCorner(closeBtn, 12)
	addStroke(closeBtn, 2.2)
	closeBtn.Activated:Connect(function()
		MapController:Close()
	end)

	-- Kare harita alanı (AspectRatio = 1, 112 bölge elmas gridi ortalı)
	local mapWrap = Instance.new("Frame")
	mapWrap.Name = "MapWrap"
	mapWrap.AnchorPoint = Vector2.new(0.5, 0)
	mapWrap.Position = UDim2.new(0.5, 0, 0, 58)
	mapWrap.Size = UDim2.new(0.93, 0, 1, -124)
	mapWrap.BackgroundTransparency = 1
	mapWrap.ZIndex = 23
	mapWrap.Parent = fullPanel

	fullCanvas = Instance.new("Frame")
	fullCanvas.Name = "FullCanvas"
	fullCanvas.AnchorPoint = Vector2.new(0.5, 0.5)
	fullCanvas.Position = UDim2.fromScale(0.5, 0.5)
	fullCanvas.Size = UDim2.fromScale(1, 1)
	fullCanvas.BackgroundColor3 = COL_MAP_BG
	fullCanvas.ClipsDescendants = true
	fullCanvas.ZIndex = 24
	fullCanvas.Parent = mapWrap
	addCorner(fullCanvas, 16)
	addStroke(fullCanvas, 2.2, COL_STROKE, 0.25)

	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = fullCanvas

	-- Tam haritada 112 bölge düğmesi (üzerine gelince veya dokununca bilgi çubuğu gösterir)
	local tileScale = (cellSize / worldSpan) * 0.90
	for _, z in ZonesConfig.List do
		local center = ZonesConfig.GetCenter(z)
		local fx, fy = worldToFull(center.X, center.Z)
		local btn = Instance.new("TextButton")
		btn.Name = "FZ_" .. z.Id
		btn.AnchorPoint = Vector2.new(0.5, 0.5)
		btn.Position = UDim2.fromScale(fx, fy)
		btn.Size = UDim2.fromScale(tileScale, tileScale)
		btn.BackgroundColor3 = COL_ZONE_DRY
		btn.BorderSizePixel = 0
		btn.AutoButtonColor = false
		btn.Text = ""
		btn.ZIndex = 25
		btn.Parent = fullCanvas
		addCorner(btn, 4)
		addStroke(btn, 1, COL_STROKE, 0.72)

		btn.MouseEnter:Connect(function()
			hoveredZoneId = z.Id
		end)
		btn.MouseLeave:Connect(function()
			if hoveredZoneId == z.Id then
				hoveredZoneId = nil
			end
		end)
		btn.Activated:Connect(function()
			hoveredZoneId = z.Id
		end)
		fullZoneButtons[z.Id] = btn
	end

	-- Tam haritada merkez Vaha
	local oasisScale = (cellSize / worldSpan) * 0.92
	local fullOasis = Instance.new("Frame")
	fullOasis.Name = "FullOasis"
	fullOasis.AnchorPoint = Vector2.new(0.5, 0.5)
	fullOasis.Position = UDim2.fromScale(0.5, 0.5)
	fullOasis.Size = UDim2.fromScale(oasisScale, oasisScale)
	fullOasis.BackgroundColor3 = COL_OASIS_RING
	fullOasis.ZIndex = 26
	fullOasis.Parent = fullCanvas
	addCorner(fullOasis, 99)
	addStroke(fullOasis, 1.6, COL_STROKE, 0.4)

	local fullOasisPool = Instance.new("Frame")
	fullOasisPool.AnchorPoint = Vector2.new(0.5, 0.5)
	fullOasisPool.Position = UDim2.fromScale(0.5, 0.5)
	fullOasisPool.Size = UDim2.fromScale(0.64, 0.64)
	fullOasisPool.BackgroundColor3 = COL_OASIS
	fullOasisPool.ZIndex = 27
	fullOasisPool.Parent = fullOasis
	addCorner(fullOasisPool, 99)

	-- Kuzey pusula etiketi
	local fullN = Instance.new("TextLabel")
	fullN.AnchorPoint = Vector2.new(0.5, 0)
	fullN.Position = UDim2.new(0.5, 0, 0, 6)
	fullN.Size = UDim2.fromOffset(26, 22)
	fullN.BackgroundColor3 = COL_STROKE
	fullN.Font = Enum.Font.FredokaOne
	fullN.Text = "N"
	fullN.TextColor3 = COL_PARCHMENT
	fullN.TextScaled = true
	fullN.ZIndex = 35
	fullN.Parent = fullCanvas
	addCorner(fullN, 6)

	fullPlayerArrow = makeArrow(fullCanvas, 18, 34)

	-- Alt bilgi ve lejand çubuğu
	local footer = Instance.new("Frame")
	footer.Name = "Footer"
	footer.BackgroundTransparency = 1
	footer.AnchorPoint = Vector2.new(0.5, 1)
	footer.Position = UDim2.new(0.5, 0, 1, -8)
	footer.Size = UDim2.new(0.93, 0, 0, 52)
	footer.ZIndex = 23
	footer.Parent = fullPanel

	local infoBar = Instance.new("Frame")
	infoBar.BackgroundTransparency = 1
	infoBar.Size = UDim2.new(1, 0, 0, 22)
	infoBar.ZIndex = 24
	infoBar.Parent = footer

	fullInfoName = Instance.new("TextLabel")
	fullInfoName.BackgroundTransparency = 1
	fullInfoName.Size = UDim2.fromScale(0.42, 1)
	fullInfoName.Font = Enum.Font.FredokaOne
	fullInfoName.Text = "Oasis"
	fullInfoName.TextColor3 = COL_TEXT_DARK
	fullInfoName.TextScaled = true
	fullInfoName.TextXAlignment = Enum.TextXAlignment.Left
	fullInfoName.ZIndex = 24
	fullInfoName.Parent = infoBar

	fullInfoRing = Instance.new("TextLabel")
	fullInfoRing.BackgroundTransparency = 1
	fullInfoRing.Position = UDim2.fromScale(0.44, 0)
	fullInfoRing.Size = UDim2.fromScale(0.24, 1)
	fullInfoRing.Font = Enum.Font.GothamBold
	fullInfoRing.Text = "Base Camp"
	fullInfoRing.TextColor3 = COL_TEXT_MUTED
	fullInfoRing.TextScaled = true
	fullInfoRing.ZIndex = 24
	fullInfoRing.Parent = infoBar

	fullInfoProg = Instance.new("TextLabel")
	fullInfoProg.BackgroundTransparency = 1
	fullInfoProg.Position = UDim2.fromScale(0.70, 0)
	fullInfoProg.Size = UDim2.fromScale(0.30, 1)
	fullInfoProg.Font = Enum.Font.FredokaOne
	fullInfoProg.Text = ""
	fullInfoProg.TextColor3 = COL_ZONE_DONE
	fullInfoProg.TextScaled = true
	fullInfoProg.TextXAlignment = Enum.TextXAlignment.Right
	fullInfoProg.ZIndex = 24
	fullInfoProg.Parent = infoBar

	local legend = Instance.new("Frame")
	legend.BackgroundTransparency = 1
	legend.Position = UDim2.new(0, 0, 0, 26)
	legend.Size = UDim2.new(1, 0, 0, 24)
	legend.ZIndex = 24
	legend.Parent = footer

	local lLayout = Instance.new("UIListLayout")
	lLayout.FillDirection = Enum.FillDirection.Horizontal
	lLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	lLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	lLayout.Padding = UDim.new(0, 14)
	lLayout.Parent = legend

	local legendItems = {
		{ "You", COL_PLAYER },
		{ "Friends", COL_FRIEND },
		{ "Camel", COL_CAMEL },
		{ "Oasis", COL_OASIS },
		{ "Green", COL_ZONE_DONE },
		{ "Builds", COL_STRUCT },
	}
	for _, item in legendItems do
		local chip = Instance.new("Frame")
		chip.BackgroundTransparency = 1
		chip.Size = UDim2.fromOffset(72, 20)
		chip.ZIndex = 24
		chip.Parent = legend

		local dot = Instance.new("Frame")
		dot.AnchorPoint = Vector2.new(0, 0.5)
		dot.Position = UDim2.fromScale(0, 0.5)
		dot.Size = UDim2.fromOffset(12, 12)
		dot.BackgroundColor3 = item[2]
		dot.ZIndex = 25
		dot.Parent = chip
		addCorner(dot, 99)
		addStroke(dot, 1.4, COL_STROKE)

		local lbl = Instance.new("TextLabel")
		lbl.BackgroundTransparency = 1
		lbl.Position = UDim2.fromOffset(16, 0)
		lbl.Size = UDim2.new(1, -16, 1, 0)
		lbl.Font = Enum.Font.GothamBold
		lbl.Text = item[1]
		lbl.TextColor3 = COL_TEXT_MUTED
		lbl.TextScaled = true
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.ZIndex = 25
		lbl.Parent = chip
	end
end

local function refreshActionDock()
	local blocked = (menuContext.Enabled and not isOpen) or placementContext.Enabled
	ActionDock.Update("Map", {
		Visible = not blocked,
		Active = isOpen,
	})
end

local function updateFullMap()
	if not isOpen then
		return
	end

	local root = getLocalRoot()
	local px, pz = if root then root.Position.X else 0, if root then root.Position.Z else 0
	local yawDeg = getLookDegrees()

	local completedCount = 0
	local sumRatio = 0
	local totalZones = #ZonesConfig.List
	local standingZoneId: number? = nil
	local halfCell = cellSize * 0.5

	for _, z in ZonesConfig.List do
		local ratio, done = getZoneRatio(z.Id)
		if done then
			completedCount += 1
		end
		sumRatio += ratio
		local btn = fullZoneButtons[z.Id]
		btn.BackgroundColor3 = colorForZone(ratio, done)
		local center = ZonesConfig.GetCenter(z)
		if math.abs(px - center.X) <= halfCell and math.abs(pz - center.Z) <= halfCell then
			standingZoneId = z.Id
		end
	end

	fullZonesCount.Text = ("%d / %d"):format(completedCount, totalZones)
	local totalPct = if totalZones > 0 then math.floor((sumRatio / totalZones) * 100 + 0.5) else 0
	fullPercentLabel.Text = ("%d%%"):format(totalPct)

	local focusId = hoveredZoneId or standingZoneId
	if focusId and ZonesConfig.ById[focusId] then
		local z = ZonesConfig.ById[focusId]
		local ratio, done = getZoneRatio(focusId)
		fullInfoName.Text = z.DisplayName
		fullInfoRing.Text = "Ring " .. tostring(z.Ring)
		fullInfoProg.Text = if done then "Completed" else ("%d%%"):format(math.floor(ratio * 100 + 0.5))
		fullInfoProg.TextColor3 = if done then COL_ZONE_DONE else COL_TEXT_DARK
	else
		fullInfoName.Text = "Oasis"
		fullInfoRing.Text = "Base Camp"
		fullInfoProg.Text = ""
	end

	local fx, fy = worldToFull(px, pz)
	fullPlayerArrow.Position = UDim2.fromScale(math.clamp(fx, 0.02, 0.98), math.clamp(fy, 0.02, 0.98))
	fullPlayerArrow.Rotation = yawDeg

	local used: { [string]: boolean } = {}

	local locatedKind = StructureController.GetLocatedKind()
	if structuresFolder then
		for _, model in structuresFolder:GetChildren() do
			if model:IsA("Model") and model.PrimaryPart then
				local p = model.PrimaryPart.Position
				local mx, my = worldToFull(p.X, p.Z)
				local key = "S_" .. model.Name
				used[key] = true
				local isLocated = locatedKind ~= nil and model:GetAttribute("Kind") == locatedKind
				local m = getOrMakeMarker(
					key,
					if isLocated then 11 else 7,
					if isLocated then Color3.fromRGB(255, 204, 58) else COL_STRUCT,
					if isLocated then 32 else 29,
					isLocated,
					if isLocated then Color3.new(1, 1, 1) else nil
				)
				m.Size = UDim2.fromOffset(if isLocated then 11 else 7, if isLocated then 11 else 7)
				m.Position = UDim2.fromScale(math.clamp(mx, 0.02, 0.98), math.clamp(my, 0.02, 0.98))
			end
		end
	end

	if dronesFolder then
		for _, d in dronesFolder:GetChildren() do
			local pos = d:GetAttribute("Pos")
			if typeof(pos) == "Vector3" then
				local mx, my = worldToFull(pos.X, pos.Z)
				local key = "D_" .. d.Name
				used[key] = true
				local m = getOrMakeMarker(key, 7, COL_DRONE, 30, true, COL_STROKE)
				m.Position = UDim2.fromScale(math.clamp(mx, 0.02, 0.98), math.clamp(my, 0.02, 0.98))
			end
		end
	end

	if camelsFolder then
		for _, model in camelsFolder:GetChildren() do
			if model:IsA("Model") then
				local p = model:GetPivot().Position
				local mx, my = worldToFull(p.X, p.Z)
				local isMine = model:GetAttribute("OwnerUserId") == player.UserId
				local key = "C_" .. model.Name
				used[key] = true
				local m = getOrMakeMarker(key, if isMine then 11 else 8, COL_CAMEL, 31, true, if isMine then Color3.new(1, 1, 1) else COL_STROKE)
				m.Position = UDim2.fromScale(math.clamp(mx, 0.02, 0.98), math.clamp(my, 0.02, 0.98))
			end
		end
	end

	for _, other in Players:GetPlayers() do
		if other ~= player then
			local rootOther = other.Character and other.Character:FindFirstChild("HumanoidRootPart")
			if rootOther and rootOther:IsA("BasePart") then
				local p = rootOther.Position
				local mx, my = worldToFull(p.X, p.Z)
				local key = "P_" .. other.UserId
				used[key] = true
				local m = getOrMakeMarker(key, 11, COL_FRIEND, 33, true, Color3.new(1, 1, 1))
				m.Position = UDim2.fromScale(math.clamp(mx, 0.02, 0.98), math.clamp(my, 0.02, 0.98))
				local tag = m:FindFirstChild("Tag") :: TextLabel?
				if not tag then
					tag = Instance.new("TextLabel")
					tag.Name = "Tag"
					tag.AnchorPoint = Vector2.new(0.5, 1)
					tag.Position = UDim2.new(0.5, 0, 0, -2)
					tag.Size = UDim2.fromOffset(80, 14)
					tag.BackgroundTransparency = 1
					tag.Font = Enum.Font.GothamBold
					tag.Text = other.DisplayName
					tag.TextColor3 = COL_TEXT_DARK
					tag.TextStrokeColor3 = COL_PARCHMENT
					tag.TextStrokeTransparency = 0.2
					tag.TextScaled = true
					tag.ZIndex = 34
					tag.Parent = m
				end
			end
		end
	end

	for key, frame in fullMarkers do
		if not used[key] then
			frame.Visible = false
		end
	end
end

function MapController:Open()
	if isOpen or menuContext.Enabled or placementContext.Enabled then
		return
	end
	isOpen = true
	menuContext.Enabled = true
	fullBackdrop.Visible = true
	fullPanel.Visible = true
	updateFullMap()
	if GuiService.ReducedMotionEnabled then
		fullPop.Scale = 1
	else
		fullPop.Scale = 0.92
		UIAnim.Tween(fullPop, 0.14, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	end
	refreshActionDock()
end

function MapController:Close()
	if not isOpen then
		return
	end
	isOpen = false
	menuContext.Enabled = false
	fullBackdrop.Visible = false
	fullPanel.Visible = false
	hoveredZoneId = nil
	refreshActionDock()
end

function MapController:Toggle()
	if isOpen then
		self:Close()
	else
		self:Open()
	end
end

local function indexZones(folder: Instance)
	local function add(child: Instance)
		local id = child:GetAttribute("ZoneId")
		if type(id) == "number" then
			zoneById[id] = child
		end
	end
	for _, c in folder:GetChildren() do
		add(c)
	end
	folder.ChildAdded:Connect(add)
end

function MapController:Init()
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext
	closeAction = menuContext:WaitForChild("Close") :: InputAction
	buildUI()
end

function MapController:Start()
	task.spawn(function()
		local map = workspace:WaitForChild("Map", 30)
		if map then
			zonesFolder = map:WaitForChild("Zones", 30)
			if zonesFolder then
				indexZones(zonesFolder)
			end
			structuresFolder = map:FindFirstChild("Structures")
			map.ChildAdded:Connect(function(c)
				if c.Name == "Structures" then
					structuresFolder = c
				end
			end)
		end
	end)

	camelsFolder = workspace:FindFirstChild("Camels")
	dronesFolder = workspace:FindFirstChild(DroneConfig.FolderName)
	workspace.ChildAdded:Connect(function(c)
		if c.Name == "Camels" then
			camelsFolder = c
		elseif c.Name == DroneConfig.FolderName then
			dronesFolder = c
		end
	end)

	ActionDock.Register({
		Id = "Map",
		Order = 4,
		Label = "Map",
		KeyDesktop = "M",
		Visible = true,
		OnActivate = function()
			MapController:Toggle()
		end,
	})

	UserInputService.InputBegan:Connect(function(input, processed)
		if input.KeyCode ~= MCFG.OpenKey then
			return
		end
		if UserInputService:GetFocusedTextBox() ~= nil then
			return
		end
		if isOpen then
			MapController:Close()
		elseif not processed then
			MapController:Open()
		end
	end)

	closeAction.Pressed:Connect(function()
		if isOpen then
			MapController:Close()
		end
	end)
	GuiService.MenuOpened:Connect(function()
		MapController:Close()
	end)
	menuContext:GetPropertyChangedSignal("Enabled"):Connect(refreshActionDock)
	placementContext:GetPropertyChangedSignal("Enabled"):Connect(refreshActionDock)
	refreshActionDock()

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		if not isOpen then
			return
		end
		acc += dt
		if acc < MCFG.RefreshInterval then
			return
		end
		acc = 0
		updateFullMap()
	end)
end

return MapController
