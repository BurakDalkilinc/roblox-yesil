-- DroneController (G47): drone düğmesi, hızlı gönderme girdisi ve sol kontrol paneli (istemci).
-- Girdi: Gameplay/Drone aksiyonu (G, gamepad DPadLeft) bulunduğun bölgeye hızlı gönderir.
-- Düğme: PlayerGui/DroneButton > Button; en az bir drone varsa ve menü/yerleştirme kapalıysa görünür, paneli açar-kapatır.
-- Panel: koddan kurulan ScreenGui ("DronePanel"); her drone'un seviyesi, durumu, bölgesi, deposu ve Send here / Recall düğmeleri.
-- Yalnızca gösterir ve niyet gönderir; bölge, durum ve yetkilendirme tamamen sunucudadır (DroneService).

local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DroneConfig = require(Shared:WaitForChild("Config"):WaitForChild("DroneConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
local ActionDock = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ActionDock"))

-- UI ve teknik sabitler (denge sayısı değil)
local ACTION_DEBOUNCE = 0.3 -- sn; arka arkaya istekleri engelleyen yerel bekleme
local PANEL_REFRESH_INTERVAL = 0.5 -- sn; panel açıkken yedek yenileme aralığı
local PANEL_DISPLAY_ORDER = 5
local PANEL_MIN_WIDTH = 250
local PANEL_MAX_WIDTH = 304
local PANEL_MIN_HEIGHT = 96
local PANEL_MAX_HEIGHT = 420
local PANEL_PAD = 10
local HEADER_HEIGHT = 36
local SECTION_GAP = 6
local EMPTY_HEIGHT = 36
local ROW_HEIGHT = 96
local ROW_GAP = 6
local BUTTON_HEIGHT = 36

-- Sıcak güneşli çöl-vaha paleti (HUD/Shop ile uyumlu)
local COLOR_PANEL_BG = Color3.fromRGB(255, 228, 166)
local COLOR_PANEL_STROKE = Color3.fromRGB(142, 96, 44)
local COLOR_ROW_BG = Color3.fromRGB(255, 245, 216)
local COLOR_ROW_STROKE = Color3.fromRGB(196, 152, 92)
local COLOR_BAR_BG = Color3.fromRGB(186, 142, 86)
local COLOR_TANK_FILL = Color3.fromRGB(30, 198, 188)
local COLOR_TEXT_MAIN = Color3.fromRGB(78, 48, 22)
local COLOR_TEXT_MUTED = Color3.fromRGB(132, 94, 48)
local COLOR_TEXT_LEVEL = Color3.fromRGB(44, 152, 54)
local COLOR_BTN_GREEN = Color3.fromRGB(64, 178, 72)
local COLOR_BTN_GRAY = Color3.fromRGB(166, 150, 128)
local COLOR_BTN_TEXT = Color3.fromRGB(255, 250, 242)
local FONT_BOLD = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)

local STATE_TEXT: { [string]: string } = {
	Idle = "Waiting",
	Flying = "Flying",
	Working = "Watering",
	Filling = "Refilling",
	Shelter = "Sheltering",
}

local WATCHED_DRONE_ATTRS = { "Level", "State", "ZoneId", "Tank", "OwnerUserId" }

type DroneRow = {
	Index: number,
	Frame: Frame,
	LevelValue: TextLabel,
	StatusLabel: TextLabel,
	ZoneLabel: TextLabel,
	TankFill: Frame,
	SendButton: TextButton,
	RecallButton: TextButton,
	HasZone: boolean,
	LastTank: number,
}

local DroneController = {}

local player = Players.LocalPlayer
local userPrefix = tostring(player.UserId) .. "_"

local droneActionRemote: RemoteFunction
local droneAction: InputAction
local menuContext: InputContext
local placementContext: InputContext

local buttonGui: ScreenGui? = nil
local hudButton: TextButton? = nil

local panelGui: ScreenGui
local panelRoot: Frame
local panelBody: ScrollingFrame
local closeButton: TextButton
local emptyLabel: TextLabel
local rows: { DroneRow } = {}

local dronesFolder: Instance? = nil
local folderListConns: { RBXScriptConnection } = {}
local droneAttrConns: { [Instance]: { RBXScriptConnection } } = {}

local panelOpen = false
local openToken = 0
local actionPending = false
local lastActionClock = -1e9

-- Stil sistemi çakışmada önce eklenen etiketi tercih eder: durum etiketi Round'dan, Round da Text'ten önce gelir.
local function setButtonTags(btn: Instance, state: string?)
	for _, tag in { "Green", "Gray", "Round", "Text" } do
		CollectionService:RemoveTag(btn, tag)
	end
	if state then
		CollectionService:AddTag(btn, state)
	end
	CollectionService:AddTag(btn, "Round")
	CollectionService:AddTag(btn, "Text")
end

local function attachStyleLink(targetGui: ScreenGui, playerGui: PlayerGui)
	for _, name in { "HUD", "Shop", "Quests", "DroneButton" } do
		local existing = playerGui:FindFirstChild(name)
		local link = existing and existing:FindFirstChildOfClass("StyleLink")
		if link then
			link:Clone().Parent = targetGui
			return
		end
	end
	local sheet = ReplicatedStorage:FindFirstChild("HUDStyle", true) or ReplicatedStorage:FindFirstChildOfClass("StyleSheet")
	if sheet and sheet:IsA("StyleSheet") then
		local link = Instance.new("StyleLink")
		link.StyleSheet = sheet
		link.Parent = targetGui
	end
end

local function addCorner(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function addTextConstraint(parent: Instance, minSize: number, maxSize: number)
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = minSize
	constraint.MaxTextSize = maxSize
	constraint.Parent = parent
end

local function makeLabel(props: {
	Name: string,
	Text: string,
	Position: UDim2,
	Size: UDim2,
	AnchorPoint: Vector2?,
	AlignX: Enum.TextXAlignment?,
	Color: Color3?,
	TextSize: number,
	MinSize: number,
	MaxSize: number,
	Parent: Instance,
}): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = props.Name
	label.Text = props.Text
	label.Position = props.Position
	label.Size = props.Size
	if props.AnchorPoint then
		label.AnchorPoint = props.AnchorPoint
	end
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.FontFace = FONT_BOLD
	label.TextSize = props.TextSize
	label.TextColor3 = props.Color or COLOR_TEXT_MAIN
	label.TextStrokeTransparency = 1
	label.TextXAlignment = props.AlignX or Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextTruncate = Enum.TextTruncate.AtEnd
	addTextConstraint(label, props.MinSize, props.MaxSize)
	label.Parent = props.Parent
	return label
end

local function makeActionButton(props: {
	Name: string,
	Text: string,
	Position: UDim2,
	Size: UDim2,
	AnchorPoint: Vector2?,
	StyleTag: string,
	FallbackColor: Color3,
	Parent: Instance,
}): TextButton
	local btn = Instance.new("TextButton")
	btn.Name = props.Name
	btn.Text = props.Text
	btn.Position = props.Position
	btn.Size = props.Size
	if props.AnchorPoint then
		btn.AnchorPoint = props.AnchorPoint
	end
	btn.BackgroundColor3 = props.FallbackColor
	btn.BorderSizePixel = 0
	btn.FontFace = FONT_BOLD
	btn.TextSize = 14
	btn.TextColor3 = COLOR_BTN_TEXT
	btn.TextStrokeTransparency = 0.82
	btn.AutoButtonColor = true
	btn.Selectable = true
	addCorner(btn, 8)
	addTextConstraint(btn, 11, 14)
	setButtonTags(btn, props.StyleTag)
	btn.Parent = props.Parent
	return btn
end

-- ===================== Veri okuma ve sunucu çağrısı =====================

local function getOwnedLevels(): { number }
	return DroneConfig.ParseLevels(player:GetAttribute(DroneConfig.AttributeName))
end

local function findDroneFolder(index: number): Instance?
	if not dronesFolder then
		return nil
	end
	local child = dronesFolder:FindFirstChild(userPrefix .. tostring(index))
	if not child then
		return nil
	end
	local ownerId = child:GetAttribute("OwnerUserId")
	if ownerId ~= nil and ownerId ~= player.UserId then
		return nil
	end
	return child
end

local refreshPanel: () -> ()

local function invokeDroneAction(payload: { Action: string, Index: number? })
	local now = os.clock()
	if actionPending or now - lastActionClock < ACTION_DEBOUNCE then
		return
	end
	lastActionClock = now
	actionPending = true
	local ok, result = pcall(function()
		return droneActionRemote:InvokeServer(payload)
	end)
	actionPending = false
	if ok and type(result) == "table" and result.Ok == true and panelOpen then
		refreshPanel()
	end
end

-- ===================== Düğme ve girdi =====================

local function refreshButton()
	-- Eski yüzen daire düğme kapalı kalır; eylem alt-sol ActionDock'ta görünür.
	if buttonGui then
		buttonGui.Enabled = false
	end
	local blocked = menuContext.Enabled or placementContext.Enabled
	local owned = #getOwnedLevels() >= 1
	ActionDock.Update("Drones", {
		Visible = owned and not blocked,
		Active = panelOpen,
	})
end

local function onQuickSend()
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if menuContext.Enabled or placementContext.Enabled then
		return
	end
	invokeDroneAction({ Action = "Send" })
end

-- ===================== Panel güncelleme =====================

local function updatePanelSize(rowCount: number)
	local bodyHeight = if rowCount <= 0
		then EMPTY_HEIGHT
		else rowCount * ROW_HEIGHT + (rowCount - 1) * ROW_GAP
	panelBody.CanvasSize = UDim2.fromOffset(0, bodyHeight)

	local targetHeight = PANEL_PAD * 2 + HEADER_HEIGHT + SECTION_GAP + bodyHeight
	local camera = workspace.CurrentCamera
	local maxHeight = PANEL_MAX_HEIGHT
	if camera and camera.ViewportSize.Y > 0 then
		maxHeight = math.min(PANEL_MAX_HEIGHT, math.max(PANEL_MIN_HEIGHT, math.floor(camera.ViewportSize.Y * 0.82)))
	end
	local finalHeight = math.clamp(targetHeight, PANEL_MIN_HEIGHT, maxHeight)
	panelRoot.Size = UDim2.new(0.32, 0, 0, finalHeight)
end

local function refreshRow(row: DroneRow, savedLevel: number)
	local folder = findDroneFolder(row.Index)

	local rawLevel = if folder then folder:GetAttribute("Level") else nil
	local level = DroneConfig.ClampLevel(rawLevel)
	if level < 1 then
		level = DroneConfig.ClampLevel(savedLevel)
	end
	if level < 1 then
		level = 1
	end
	row.LevelValue.Text = tostring(level)

	local rawState = if folder then folder:GetAttribute("State") else nil
	local stateText = if type(rawState) == "string" then STATE_TEXT[rawState] else nil
	row.StatusLabel.Text = stateText or STATE_TEXT.Idle

	local rawZone = if folder then folder:GetAttribute("ZoneId") else nil
	local zoneId = if type(rawZone) == "number" and rawZone == rawZone then math.floor(rawZone) else 0
	local zoneDef = if zoneId > 0 then ZonesConfig.ById[zoneId] else nil
	row.ZoneLabel.Text = if zoneDef then zoneDef.DisplayName else "None"

	local rawTank = if folder then folder:GetAttribute("Tank") else nil
	local tank = if type(rawTank) == "number" and rawTank == rawTank then math.clamp(rawTank, 0, 1) else 0
	if tank ~= row.LastTank then
		row.LastTank = tank
		row.TankFill.Size = UDim2.fromScale(tank, 1)
	end

	local hasZone = zoneId > 0
	row.HasZone = hasZone
	row.RecallButton.Active = hasZone
	row.RecallButton.AutoButtonColor = hasZone
	row.RecallButton.BackgroundTransparency = if hasZone then 0 else 0.5
	row.RecallButton.TextTransparency = if hasZone then 0 else 0.45
end

refreshPanel = function()
	local levels = getOwnedLevels()
	local count = #levels
	emptyLabel.Visible = count == 0
	for i = 1, DroneConfig.MaxCount do
		local row = rows[i]
		local shown = i <= count
		row.Frame.Visible = shown
		if shown then
			refreshRow(row, levels[i])
		end
	end
	updatePanelSize(count)
end

local function setPanelOpen(open: boolean)
	if open and (menuContext.Enabled or placementContext.Enabled) then
		return
	end
	if panelOpen == open then
		return
	end
	panelOpen = open
	openToken += 1
	panelGui.Enabled = open
	refreshButton()

	if open then
		refreshPanel()
		local token = openToken
		task.spawn(function()
			while panelOpen and openToken == token do
				task.wait(PANEL_REFRESH_INTERVAL)
				if panelOpen and openToken == token then
					refreshPanel()
				end
			end
		end)
		if UserInputService.PreferredInput == Enum.PreferredInput.Gamepad then
			task.defer(function()
				if not panelOpen then
					return
				end
				local firstRow = rows[1]
				if firstRow and firstRow.Frame.Visible then
					GuiService.SelectedObject = firstRow.SendButton
				else
					GuiService.SelectedObject = closeButton
				end
			end)
		end
	else
		if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(panelGui) then
			GuiService.SelectedObject = nil
		end
	end
end

-- ===================== Panel kurulumu (koddan) =====================

local function buildRow(index: number, parent: Instance): DroneRow
	local frame = Instance.new("Frame")
	frame.Name = "DroneRow_" .. tostring(index)
	frame.LayoutOrder = index
	frame.Size = UDim2.new(1, -2, 0, ROW_HEIGHT)
	frame.BackgroundColor3 = COLOR_ROW_BG
	frame.BackgroundTransparency = 0
	frame.BorderSizePixel = 0
	frame.Visible = false
	addCorner(frame, 10)
	local rowStroke = Instance.new("UIStroke")
	rowStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	rowStroke.Color = COLOR_ROW_STROKE
	rowStroke.Thickness = 1.5
	rowStroke.Transparency = 0.15
	rowStroke.Parent = frame

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 6)
	pad.PaddingBottom = UDim.new(0, 6)
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.Parent = frame

	-- Üst satır: ad, seviye ("Lv" + sayı ayrı etiketlerde) ve durum
	local topLine = Instance.new("Frame")
	topLine.Name = "TopLine"
	topLine.Position = UDim2.fromOffset(0, 0)
	topLine.Size = UDim2.new(1, 0, 0, 20)
	topLine.BackgroundTransparency = 1
	topLine.Parent = frame

	makeLabel({
		Name = "NameLabel",
		Text = "Drone " .. tostring(index),
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0.38, 0, 1, 0),
		AlignX = Enum.TextXAlignment.Left,
		Color = COLOR_TEXT_MAIN,
		TextSize = 14,
		MinSize = 10,
		MaxSize = 15,
		Parent = topLine,
	})

	makeLabel({
		Name = "LevelTag",
		Text = "Lv",
		Position = UDim2.new(0.39, 0, 0, 0),
		Size = UDim2.new(0.11, 0, 1, 0),
		AlignX = Enum.TextXAlignment.Right,
		Color = COLOR_TEXT_MUTED,
		TextSize = 13,
		MinSize = 10,
		MaxSize = 13,
		Parent = topLine,
	})

	local levelValue = makeLabel({
		Name = "LevelValue",
		Text = "1",
		Position = UDim2.new(0.51, 0, 0, 0),
		Size = UDim2.new(0.10, 0, 1, 0),
		AlignX = Enum.TextXAlignment.Left,
		Color = COLOR_TEXT_LEVEL,
		TextSize = 13,
		MinSize = 10,
		MaxSize = 14,
		Parent = topLine,
	})

	local statusLabel = makeLabel({
		Name = "StatusLabel",
		Text = STATE_TEXT.Idle,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.new(0.38, 0, 1, 0),
		AlignX = Enum.TextXAlignment.Right,
		Color = COLOR_TEXT_MUTED,
		TextSize = 13,
		MinSize = 10,
		MaxSize = 13,
		Parent = topLine,
	})

	-- Orta satır: hedef bölge adı ve depo çubuğu
	local midLine = Instance.new("Frame")
	midLine.Name = "MidLine"
	midLine.Position = UDim2.fromOffset(0, 23)
	midLine.Size = UDim2.new(1, 0, 0, 18)
	midLine.BackgroundTransparency = 1
	midLine.Parent = frame

	local zoneLabel = makeLabel({
		Name = "ZoneLabel",
		Text = "None",
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0.46, 0, 1, 0),
		AlignX = Enum.TextXAlignment.Left,
		Color = COLOR_TEXT_MUTED,
		TextSize = 13,
		MinSize = 10,
		MaxSize = 13,
		Parent = midLine,
	})

	local tankBar = Instance.new("Frame")
	tankBar.Name = "TankBar"
	tankBar.AnchorPoint = Vector2.new(1, 0.5)
	tankBar.Position = UDim2.new(1, 0, 0.5, 0)
	tankBar.Size = UDim2.new(0.50, 0, 0, 10)
	tankBar.BackgroundColor3 = COLOR_BAR_BG
	tankBar.BackgroundTransparency = 0.1
	tankBar.BorderSizePixel = 0
	tankBar.ClipsDescendants = true
	addCorner(tankBar, 5)
	tankBar.Parent = midLine

	local tankFill = Instance.new("Frame")
	tankFill.Name = "Fill"
	tankFill.Size = UDim2.fromScale(0, 1)
	tankFill.BackgroundColor3 = COLOR_TANK_FILL
	tankFill.BorderSizePixel = 0
	addCorner(tankFill, 5)
	tankFill.Parent = tankBar

	-- Alt satır: Send here ve Recall düğmeleri (en az 36 px yüksek)
	local buttonsLine = Instance.new("Frame")
	buttonsLine.Name = "Buttons"
	buttonsLine.Position = UDim2.fromOffset(0, 48)
	buttonsLine.Size = UDim2.new(1, 0, 0, BUTTON_HEIGHT)
	buttonsLine.BackgroundTransparency = 1
	buttonsLine.Parent = frame

	local sendButton = makeActionButton({
		Name = "SendButton",
		Text = "Send here",
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0.5, -3, 0, BUTTON_HEIGHT),
		StyleTag = "Green",
		FallbackColor = COLOR_BTN_GREEN,
		Parent = buttonsLine,
	})

	local recallButton = makeActionButton({
		Name = "RecallButton",
		Text = "Recall",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.new(0.5, -3, 0, BUTTON_HEIGHT),
		StyleTag = "Gray",
		FallbackColor = COLOR_BTN_GRAY,
		Parent = buttonsLine,
	})

	frame.Parent = parent

	local row: DroneRow = {
		Index = index,
		Frame = frame,
		LevelValue = levelValue,
		StatusLabel = statusLabel,
		ZoneLabel = zoneLabel,
		TankFill = tankFill,
		SendButton = sendButton,
		RecallButton = recallButton,
		HasZone = false,
		LastTank = -1,
	}

	sendButton.Activated:Connect(function()
		if not panelOpen or menuContext.Enabled or placementContext.Enabled then
			return
		end
		invokeDroneAction({ Action = "Send", Index = index })
	end)

	recallButton.Activated:Connect(function()
		if not panelOpen or not row.HasZone or menuContext.Enabled or placementContext.Enabled then
			return
		end
		invokeDroneAction({ Action = "Recall", Index = index })
	end)

	return row
end

local function buildPanel(playerGui: PlayerGui)
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "DronePanel"
	screenGui.ResetOnSpawn = false
	screenGui.DisplayOrder = PANEL_DISPLAY_ORDER
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.Enabled = false
	attachStyleLink(screenGui, playerGui)

	local root = Instance.new("Frame")
	root.Name = "Root"
	root.AnchorPoint = Vector2.new(0, 0.5)
	root.Position = UDim2.new(0, 16, 0.5, 0)
	root.Size = UDim2.new(0.32, 0, 0, PANEL_MIN_HEIGHT)
	root.BackgroundColor3 = COLOR_PANEL_BG
	root.BackgroundTransparency = 0.04
	root.BorderSizePixel = 0
	addCorner(root, 14)

	local sizeConstraint = Instance.new("UISizeConstraint")
	sizeConstraint.MinSize = Vector2.new(PANEL_MIN_WIDTH, PANEL_MIN_HEIGHT)
	sizeConstraint.MaxSize = Vector2.new(PANEL_MAX_WIDTH, PANEL_MAX_HEIGHT)
	sizeConstraint.Parent = root

	local stroke = Instance.new("UIStroke")
	stroke.Color = COLOR_PANEL_STROKE
	stroke.Thickness = 2
	stroke.Transparency = 0.25
	stroke.Parent = root

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, PANEL_PAD)
	pad.PaddingBottom = UDim.new(0, PANEL_PAD)
	pad.PaddingLeft = UDim.new(0, PANEL_PAD)
	pad.PaddingRight = UDim.new(0, PANEL_PAD)
	pad.Parent = root

	-- Başlık satırı
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Position = UDim2.fromOffset(0, 0)
	header.Size = UDim2.new(1, 0, 0, HEADER_HEIGHT)
	header.BackgroundTransparency = 1
	header.Parent = root

	makeLabel({
		Name = "Title",
		Text = "Drones",
		Position = UDim2.fromOffset(2, 0),
		Size = UDim2.new(1, -(BUTTON_HEIGHT + 8), 1, 0),
		AlignX = Enum.TextXAlignment.Left,
		Color = COLOR_TEXT_MAIN,
		TextSize = 18,
		MinSize = 12,
		MaxSize = 18,
		Parent = header,
	})

	closeButton = makeActionButton({
		Name = "CloseButton",
		Text = "X",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(BUTTON_HEIGHT, BUTTON_HEIGHT),
		StyleTag = "Gray",
		FallbackColor = COLOR_BTN_GRAY,
		Parent = header,
	})

	-- Satır listesi (küçük telefon ekranında taşarsa kayar)
	local body = Instance.new("ScrollingFrame")
	body.Name = "Body"
	body.Position = UDim2.fromOffset(0, HEADER_HEIGHT + SECTION_GAP)
	body.Size = UDim2.new(1, 0, 1, -(HEADER_HEIGHT + SECTION_GAP))
	body.BackgroundTransparency = 1
	body.BorderSizePixel = 0
	body.ScrollBarThickness = 4
	body.ScrollBarImageColor3 = COLOR_TEXT_MUTED
	body.ScrollingDirection = Enum.ScrollingDirection.Y
	body.CanvasSize = UDim2.fromOffset(0, EMPTY_HEIGHT)
	body.ClipsDescendants = true
	body.Parent = root

	local listLayout = Instance.new("UIListLayout")
	listLayout.FillDirection = Enum.FillDirection.Vertical
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Padding = UDim.new(0, ROW_GAP)
	listLayout.Parent = body

	emptyLabel = makeLabel({
		Name = "EmptyLabel",
		Text = "No drones yet",
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(1, 0, 0, EMPTY_HEIGHT),
		AlignX = Enum.TextXAlignment.Center,
		Color = COLOR_TEXT_MUTED,
		TextSize = 14,
		MinSize = 11,
		MaxSize = 15,
		Parent = body,
	})
	emptyLabel.LayoutOrder = 0

	for i = 1, DroneConfig.MaxCount do
		rows[i] = buildRow(i, body)
	end

	root.Parent = screenGui
	screenGui.Parent = playerGui

	panelGui = screenGui
	panelRoot = root
	panelBody = body
end

-- ===================== Drone klasörü dinleme =====================

local function isOwnDroneFolder(child: Instance): boolean
	if string.sub(child.Name, 1, #userPrefix) == userPrefix then
		return true
	end
	return child:GetAttribute("OwnerUserId") == player.UserId
end

local function unwatchDrone(child: Instance)
	local conns = droneAttrConns[child]
	if conns then
		for _, conn in conns do
			conn:Disconnect()
		end
		droneAttrConns[child] = nil
	end
end

local function watchDrone(child: Instance)
	if droneAttrConns[child] or not isOwnDroneFolder(child) then
		return
	end
	local conns: { RBXScriptConnection } = {}
	local function onChanged()
		if panelOpen then
			refreshPanel()
		end
	end
	for _, attr in WATCHED_DRONE_ATTRS do
		table.insert(conns, child:GetAttributeChangedSignal(attr):Connect(onChanged))
	end
	droneAttrConns[child] = conns
	if panelOpen then
		refreshPanel()
	end
end

local function detachDronesFolder()
	for _, conn in folderListConns do
		conn:Disconnect()
	end
	table.clear(folderListConns)
	for child in droneAttrConns do
		unwatchDrone(child)
	end
	dronesFolder = nil
	if panelOpen then
		refreshPanel()
	end
end

local function attachDronesFolder(folder: Instance)
	if dronesFolder == folder then
		return
	end
	detachDronesFolder()
	dronesFolder = folder
	for _, child in folder:GetChildren() do
		watchDrone(child)
	end
	table.insert(folderListConns, folder.ChildAdded:Connect(watchDrone))
	table.insert(folderListConns, folder.ChildRemoved:Connect(function(child)
		unwatchDrone(child)
		if panelOpen then
			refreshPanel()
		end
	end))
	if panelOpen then
		refreshPanel()
	end
end

-- ===================== Yaşam döngüsü =====================

function DroneController:Init()
	droneActionRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("DroneAction") :: RemoteFunction
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	droneAction = contexts:WaitForChild("Gameplay"):WaitForChild("Drone") :: InputAction
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext

	local playerGui = player:WaitForChild("PlayerGui")
	buttonGui = playerGui:WaitForChild("DroneButton") :: ScreenGui
	hudButton = (buttonGui :: ScreenGui):WaitForChild("Button") :: TextButton
	buildPanel(playerGui)
end

function DroneController:Start()
	droneAction.Pressed:Connect(onQuickSend)

	ActionDock.Register({
		Id = "Drones",
		Order = 4,
		Label = "Drones",
		KeyDesktop = "G",
		KeyGamepad = "Left",
		Visible = false,
		Active = false,
		OnActivate = function()
			setPanelOpen(not panelOpen)
		end,
	})

	if hudButton then
		hudButton.Activated:Connect(function()
			setPanelOpen(not panelOpen)
		end)
	end
	closeButton.Activated:Connect(function()
		setPanelOpen(false)
	end)

	local function onContextChanged()
		if menuContext.Enabled or placementContext.Enabled then
			setPanelOpen(false)
		end
		refreshButton()
	end

	player:GetAttributeChangedSignal(DroneConfig.AttributeName):Connect(function()
		refreshButton()
		if panelOpen then
			refreshPanel()
		end
	end)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refreshButton)
	menuContext:GetPropertyChangedSignal("Enabled"):Connect(onContextChanged)
	placementContext:GetPropertyChangedSignal("Enabled"):Connect(onContextChanged)

	local existing = workspace:FindFirstChild(DroneConfig.FolderName)
	if existing then
		attachDronesFolder(existing)
	end
	workspace.ChildAdded:Connect(function(child)
		if child.Name == DroneConfig.FolderName then
			attachDronesFolder(child)
		end
	end)
	workspace.ChildRemoved:Connect(function(child)
		if child == dronesFolder then
			detachDronesFolder()
		end
	end)

	refreshButton()
	refreshPanel()
end

return DroneController
