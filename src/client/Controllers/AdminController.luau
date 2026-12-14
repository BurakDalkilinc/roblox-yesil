-- AdminController: yalnızca yetkili yöneticiler (IsAdmin == true) için sıcak çöl temalı yönetim paneli.
-- Normal oyuncular için hiçbir ScreenGui, ActionDock girdisi veya F2 kısayolu oluşturulmaz.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local ZonesConfig = require(Config:WaitForChild("ZonesConfig"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))

local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local ActionDock = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ActionDock"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))

-- Sıcak çöl renk paleti (denge sayısı değil)
local CREAM = Color3.fromRGB(252, 239, 198)
local CARD_BG = Color3.fromRGB(245, 228, 178)
local ROW_BG = Color3.fromRGB(250, 238, 202)
local INPUT_BG = Color3.fromRGB(255, 250, 236)
local TAB_IDLE = Color3.fromRGB(234, 214, 162)
local STROKE = Color3.fromRGB(78, 50, 32)
local TEXT_DARK = Color3.fromRGB(62, 38, 22)
local TEXT_MUTED = Color3.fromRGB(112, 78, 48)
local GREEN = Color3.fromRGB(62, 188, 98)
local GREEN_TEXT = Color3.fromRGB(36, 146, 68)
local GOLD = Color3.fromRGB(242, 184, 58)
local TURQ = Color3.fromRGB(36, 175, 186)
local RED = Color3.fromRGB(216, 78, 64)
local RED_CONFIRM = Color3.fromRGB(172, 42, 34)

local TABS = { "Player", "World", "Teleport", "Mod" }
local TIME_PRESETS = {
	{ Label = "Dawn", Hour = 6 },
	{ Label = "Noon", Hour = 12 },
	{ Label = "Sunset", Hour = 18 },
	{ Label = "Night", Hour = 22 },
}
local STATUS_RESET_TIME = 3.5
local KICK_CONFIRM_TIME = 4.0

local ERROR_TEXT: { [string]: string } = {
	Unauthorized = "Unauthorized",
	Cooldown = "Please wait",
	InvalidAction = "Invalid action",
	InvalidPayload = "Invalid request",
	InvalidTarget = "Invalid player",
	PlayerNotFound = "Player not found",
	DataNotLoaded = "Player data not ready",
	InvalidAmount = "Invalid amount",
	InvalidDuration = "Invalid duration",
	WeatherBusy = "Weather busy",
	InvalidHour = "Invalid time",
	InvalidZone = "Invalid zone",
	NoCharacter = "No character found",
	TargetNoCharacter = "Target has no character",
	NotInZone = "Stand inside a zone",
	ZoneNotFound = "Zone not found",
	AlreadyCompleted = "Zone already complete",
	InvalidMode = "Invalid mode",
	CannotTargetSelf = "Cannot target yourself",
	InvalidMultiplier = "Invalid speed",
	CannotKickSelf = "Cannot kick yourself",
	CannotKickAdmin = "Cannot kick an admin",
	InvalidReason = "Invalid reason",
	InvalidText = "Invalid message",
	FilterFailed = "Message filter failed",
	InternalError = "Server error",
}

type PlayerEntry = {
	UserId: number,
	Name: string,
	DisplayName: string,
	Leaves: number?,
	Container: string?,
}

local AdminController = {}

local player = Players.LocalPlayer
local menuContext: InputContext
local placementContext: InputContext
local closeAction: InputAction

local adminConfig: any = nil
local adminRemote: RemoteFunction? = nil
local activated = false
local dockRegistered = false
local isOpen = false
local inFlight = false
local currentTab = "Player"
local currentSpeed = 1
local selectedTargetUserId: number? = nil -- nil = "Me"
local serverPlayers: { PlayerEntry } = {}
local kickConfirmUserId: number? = nil
local kickConfirmToken = 0
local statusToken = 0

local adminConns: { RBXScriptConnection } = {}

local screenGui: ScreenGui? = nil
local backdrop: TextButton? = nil
local panel: Frame? = nil
local popScale: UIScale? = nil
local statusLbl: TextLabel? = nil
local targetBtn: TextButton? = nil
local zoneInput: TextBox? = nil
local announceInput: TextBox? = nil
local tpPlayersList: Frame? = nil
local modPlayersList: Frame? = nil

local tabButtons: { [string]: TextButton } = {}
local tabPages: { [string]: ScrollingFrame } = {}
local speedButtons: { [number]: TextButton } = {}

-- ===== Yardımcılar =====

local function addCorner(parent: Instance, r: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = parent
end

local function addStroke(parent: Instance, thick: number, color: Color3?, trans: number?)
	local s = Instance.new("UIStroke")
	s.Thickness = thick
	s.Color = color or STROKE
	s.Transparency = trans or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
end

local function addPad(parent: Instance, x: number, y: number)
	local p = Instance.new("UIPadding")
	p.PaddingLeft = UDim.new(0, x)
	p.PaddingRight = UDim.new(0, x)
	p.PaddingTop = UDim.new(0, y)
	p.PaddingBottom = UDim.new(0, y)
	p.Parent = parent
end

local function addTextLimit(label: Instance, minSize: number, maxSize: number)
	local c = Instance.new("UITextSizeConstraint")
	c.MinTextSize = minSize
	c.MaxTextSize = maxSize
	c.Parent = label
end

local function getAdminConfig(): any
	if adminConfig then
		return adminConfig
	end
	local mod = Config:FindFirstChild("AdminConfig")
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and type(res) == "table" then
			adminConfig = res
		end
	end
	return adminConfig
end

local function getAdminRemote(): RemoteFunction?
	if adminRemote and adminRemote.Parent then
		return adminRemote
	end
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	if not remotes then
		return nil
	end
	local r = remotes:FindFirstChild("AdminAction") or remotes:WaitForChild("AdminAction", 5)
	if r and r:IsA("RemoteFunction") then
		adminRemote = r
		return r
	end
	return nil
end

local function setStatus(text: string, color: Color3, autoReset: boolean?)
	local lbl = statusLbl
	if not lbl then
		return
	end
	statusToken += 1
	local token = statusToken
	lbl.Text = text
	lbl.TextColor3 = color
	if autoReset ~= false then
		task.delay(STATUS_RESET_TIME, function()
			if statusToken == token and statusLbl then
				statusLbl.Text = "Ready"
				statusLbl.TextColor3 = TEXT_MUTED
			end
		end)
	end
end

local function makeButton(parent: Instance, text: string, bg: Color3, textColor: Color3, height: number?): TextButton
	local btn = Instance.new("TextButton")
	btn.BackgroundColor3 = bg
	btn.Size = UDim2.new(1, 0, 0, height or 36)
	btn.Font = Enum.Font.FredokaOne
	btn.Text = text
	btn.TextColor3 = textColor
	btn.TextScaled = true
	btn.AutoButtonColor = true
	btn.ZIndex = 25
	btn.Parent = parent
	addCorner(btn, 10)
	addStroke(btn, 2.0)
	addPad(btn, 6, 4)
	addTextLimit(btn, 11, 17)
	return btn
end

local function makeCard(parent: Instance, titleText: string, order: number): Frame
	local card = Instance.new("Frame")
	card.Name = "Card_" .. titleText
	card.LayoutOrder = order
	card.Size = UDim2.new(1, 0, 0, 0)
	card.AutomaticSize = Enum.AutomaticSize.Y
	card.BackgroundColor3 = CARD_BG
	card.ZIndex = 23
	card.Parent = parent
	addCorner(card, 14)
	addStroke(card, 2.0)
	addPad(card, 10, 8)

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.Parent = card

	local hdr = Instance.new("TextLabel")
	hdr.Name = "Header"
	hdr.LayoutOrder = 1
	hdr.BackgroundTransparency = 1
	hdr.Size = UDim2.new(1, 0, 0, 18)
	hdr.Font = Enum.Font.GothamBold
	hdr.Text = titleText
	hdr.TextColor3 = TEXT_MUTED
	hdr.TextScaled = true
	hdr.TextXAlignment = Enum.TextXAlignment.Left
	hdr.ZIndex = 24
	hdr.Parent = card
	addTextLimit(hdr, 10, 14)

	return card
end

local function makeRow(parent: Instance, order: number, height: number, gap: number?): Frame
	local row = Instance.new("Frame")
	row.LayoutOrder = order
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, height)
	row.ZIndex = 24
	row.Parent = parent

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, gap or 6)
	layout.Parent = row

	return row
end

-- ===== Sunucu çağrısı =====

local function formatError(code: unknown): string
	if type(code) == "string" then
		return ERROR_TEXT[code] or code
	end
	return "Action failed"
end

local function getRefreshDelay(): number
	local cfg = getAdminConfig()
	local cd = if cfg and type(cfg.ActionCooldown) == "number" then cfg.ActionCooldown else 0.35
	return cd + 0.08
end

local function invokeAdmin(action: string, payload: { [string]: any }?, successMsg: string?): (boolean, any)
	if not activated then
		return false, nil
	end
	if inFlight then
		setStatus("Please wait", TEXT_MUTED)
		return false, nil
	end
	local remote = getAdminRemote()
	if not remote then
		setStatus("Admin remote unavailable", RED)
		return false, nil
	end

	inFlight = true
	setStatus("Working...", TEXT_MUTED, false)
	local ok, result = pcall(function()
		return remote:InvokeServer(action, payload)
	end)
	inFlight = false

	if ok and type(result) == "table" and result.Ok == true then
		if successMsg ~= "" then
			setStatus(successMsg or "Done!", GREEN_TEXT)
		else
			setStatus("Ready", TEXT_MUTED, false)
		end
		return true, result
	end

	local errCode = if ok and type(result) == "table" then result.Error else nil
	setStatus(formatError(errCode), RED)
	return false, result
end

-- ===== Hedef seçici ve oyuncu listeleri =====

local function getTargetPayload(): { [string]: any }
	if selectedTargetUserId ~= nil then
		return { TargetUserId = selectedTargetUserId }
	end
	return {}
end

local function updateTargetButtonText()
	local btn = targetBtn
	if not btn then
		return
	end
	if selectedTargetUserId == nil then
		btn.Text = "Me"
		return
	end
	for _, entry in serverPlayers do
		if entry.UserId == selectedTargetUserId then
			btn.Text = entry.DisplayName
			return
		end
	end
	selectedTargetUserId = nil
	btn.Text = "Me"
end

local function cycleTarget()
	local choices: { number? } = { nil }
	for _, entry in serverPlayers do
		if entry.UserId ~= player.UserId then
			table.insert(choices, entry.UserId)
		end
	end
	local idx = 1
	for i, uid in ipairs(choices) do
		if uid == selectedTargetUserId then
			idx = i
			break
		end
	end
	local nextIdx = (idx % #choices) + 1
	selectedTargetUserId = choices[nextIdx]
	updateTargetButtonText()
end

local function clearChildren(container: Frame)
	for _, child in container:GetChildren() do
		if not child:IsA("UIListLayout") and not child:IsA("UIPadding") then
			child:Destroy()
		end
	end
end

local function resetKickConfirm()
	kickConfirmUserId = nil
	kickConfirmToken += 1
end

local function rebuildPlayerLists()
	local tpList = tpPlayersList
	local modList = modPlayersList
	if not tpList or not modList then
		return
	end

	clearChildren(tpList)
	clearChildren(modList)

	local list = serverPlayers
	if #list == 0 then
		list = {
			{
				UserId = player.UserId,
				Name = player.Name,
				DisplayName = player.DisplayName,
				Leaves = player:GetAttribute("Leaves") or 0,
			},
		}
	end

	for i, entry in ipairs(list) do
		local isSelf = entry.UserId == player.UserId

		-- Teleport sekmesi satırı
		local tpRow = Instance.new("Frame")
		tpRow.Name = "TP_" .. tostring(entry.UserId)
		tpRow.LayoutOrder = i
		tpRow.Size = UDim2.new(1, 0, 0, 36)
		tpRow.BackgroundColor3 = ROW_BG
		tpRow.ZIndex = 24
		tpRow.Parent = tpList
		addCorner(tpRow, 10)
		addStroke(tpRow, 1.5, STROKE, 0.35)
		addPad(tpRow, 8, 4)

		local tpName = Instance.new("TextLabel")
		tpName.BackgroundTransparency = 1
		tpName.Position = UDim2.fromScale(0, 0)
		tpName.Size = UDim2.new(0.48, 0, 1, 0)
		tpName.Font = Enum.Font.FredokaOne
		tpName.Text = entry.DisplayName
		tpName.TextColor3 = TEXT_DARK
		tpName.TextScaled = true
		tpName.TextXAlignment = Enum.TextXAlignment.Left
		tpName.ZIndex = 25
		tpName.Parent = tpRow
		addTextLimit(tpName, 11, 15)

		if isSelf then
			local selfTag = Instance.new("TextLabel")
			selfTag.AnchorPoint = Vector2.new(1, 0.5)
			selfTag.Position = UDim2.fromScale(1, 0.5)
			selfTag.Size = UDim2.fromOffset(56, 22)
			selfTag.BackgroundColor3 = GOLD
			selfTag.Font = Enum.Font.FredokaOne
			selfTag.Text = "You"
			selfTag.TextColor3 = TEXT_DARK
			selfTag.TextScaled = true
			selfTag.ZIndex = 25
			selfTag.Parent = tpRow
			addCorner(selfTag, 8)
			addStroke(selfTag, 1.4)
			addTextLimit(selfTag, 10, 13)
		else
			local goToBtn = makeButton(tpRow, "Go To", TURQ, Color3.new(1, 1, 1), 26)
			goToBtn.AnchorPoint = Vector2.new(1, 0.5)
			goToBtn.Position = UDim2.new(1, -76, 0.5, 0)
			goToBtn.Size = UDim2.fromOffset(70, 26)
			goToBtn.Activated:Connect(function()
				AudioController.PlayClick()
				task.spawn(invokeAdmin, "Teleport", { Mode = "Player", TargetUserId = entry.UserId }, "Teleported!")
			end)

			local bringBtn = makeButton(tpRow, "Bring", GOLD, TEXT_DARK, 26)
			bringBtn.AnchorPoint = Vector2.new(1, 0.5)
			bringBtn.Position = UDim2.fromScale(1, 0.5)
			bringBtn.Size = UDim2.fromOffset(70, 26)
			bringBtn.Activated:Connect(function()
				AudioController.PlayClick()
				task.spawn(invokeAdmin, "BringPlayer", { TargetUserId = entry.UserId }, "Brought player!")
			end)
		end

		-- Mod sekmesi satırı (kendi üzerinde Kick gizlenir)
		local modRow = Instance.new("Frame")
		modRow.Name = "Mod_" .. tostring(entry.UserId)
		modRow.LayoutOrder = i
		modRow.Size = UDim2.new(1, 0, 0, 36)
		modRow.BackgroundColor3 = ROW_BG
		modRow.ZIndex = 24
		modRow.Parent = modList
		addCorner(modRow, 10)
		addStroke(modRow, 1.5, STROKE, 0.35)
		addPad(modRow, 8, 4)

		local modName = Instance.new("TextLabel")
		modName.BackgroundTransparency = 1
		modName.Position = UDim2.fromScale(0, 0)
		modName.Size = UDim2.new(0.46, 0, 1, 0)
		modName.Font = Enum.Font.FredokaOne
		modName.Text = entry.DisplayName
		modName.TextColor3 = TEXT_DARK
		modName.TextScaled = true
		modName.TextXAlignment = Enum.TextXAlignment.Left
		modName.ZIndex = 25
		modName.Parent = modRow
		addTextLimit(modName, 11, 15)

		if type(entry.Leaves) == "number" then
			local leavesLbl = Instance.new("TextLabel")
			leavesLbl.BackgroundTransparency = 1
			leavesLbl.Position = UDim2.new(0.48, 0, 0, 0)
			leavesLbl.Size = UDim2.new(0.24, 0, 1, 0)
			leavesLbl.Font = Enum.Font.GothamBold
			leavesLbl.Text = Format.Number(math.floor(entry.Leaves))
			leavesLbl.TextColor3 = TEXT_MUTED
			leavesLbl.TextScaled = true
			leavesLbl.TextXAlignment = Enum.TextXAlignment.Right
			leavesLbl.ZIndex = 25
			leavesLbl.Parent = modRow
			addTextLimit(leavesLbl, 10, 13)
		end

		if isSelf then
			local selfTag = Instance.new("TextLabel")
			selfTag.AnchorPoint = Vector2.new(1, 0.5)
			selfTag.Position = UDim2.fromScale(1, 0.5)
			selfTag.Size = UDim2.fromOffset(56, 22)
			selfTag.BackgroundColor3 = GOLD
			selfTag.Font = Enum.Font.FredokaOne
			selfTag.Text = "You"
			selfTag.TextColor3 = TEXT_DARK
			selfTag.TextScaled = true
			selfTag.ZIndex = 25
			selfTag.Parent = modRow
			addCorner(selfTag, 8)
			addStroke(selfTag, 1.4)
			addTextLimit(selfTag, 10, 13)
		else
			local armed = kickConfirmUserId == entry.UserId
			local kickBtn = makeButton(
				modRow,
				if armed then "Confirm?" else "Kick",
				if armed then RED_CONFIRM else RED,
				Color3.new(1, 1, 1),
				26
			)
			kickBtn.AnchorPoint = Vector2.new(1, 0.5)
			kickBtn.Position = UDim2.fromScale(1, 0.5)
			kickBtn.Size = UDim2.fromOffset(82, 26)
			kickBtn.Activated:Connect(function()
				AudioController.PlayClick()
				if kickConfirmUserId == entry.UserId then
					resetKickConfirm()
					task.spawn(function()
						local ok = invokeAdmin("KickPlayer", { TargetUserId = entry.UserId }, "Player kicked!")
						if ok and isOpen then
							task.wait(getRefreshDelay())
							if isOpen then
								AdminController:RefreshPlayers(true)
							end
						end
					end)
				else
					kickConfirmUserId = entry.UserId
					kickConfirmToken += 1
					local token = kickConfirmToken
					kickBtn.Text = "Confirm?"
					kickBtn.BackgroundColor3 = RED_CONFIRM
					setStatus("Click Confirm? to kick", RED)
					task.delay(KICK_CONFIRM_TIME, function()
						if kickConfirmToken == token and kickConfirmUserId == entry.UserId then
							kickConfirmUserId = nil
							if kickBtn.Parent then
								kickBtn.Text = "Kick"
								kickBtn.BackgroundColor3 = RED
							end
						end
					end)
				end
			end)
		end
	end
end

function AdminController:RefreshPlayers(silent: boolean?)
	if not activated then
		return
	end
	if inFlight then
		if not silent then
			setStatus("Please wait", TEXT_MUTED)
		end
		return
	end
	local remote = getAdminRemote()
	if not remote then
		return
	end
	inFlight = true
	if not silent then
		setStatus("Refreshing...", TEXT_MUTED, false)
	end
	local ok, result = pcall(function()
		return remote:InvokeServer("GetPlayers", {})
	end)
	inFlight = false
	if not activated then
		return
	end
	if ok and type(result) == "table" and result.Ok == true and type(result.Players) == "table" then
		serverPlayers = result.Players
		updateTargetButtonText()
		rebuildPlayerLists()
		if not silent then
			setStatus("Done!", GREEN_TEXT)
		end
	elseif not silent then
		local errCode = if ok and type(result) == "table" then result.Error else nil
		setStatus(formatError(errCode), RED)
	end
end

-- ===== Sekme ve hız görünümü =====

local function updateSpeedVisual()
	for mult, btn in speedButtons do
		local active = mult == currentSpeed
		btn.BackgroundColor3 = if active then TURQ else ROW_BG
		btn.TextColor3 = if active then Color3.new(1, 1, 1) else TEXT_DARK
	end
end

local function selectTab(name: string)
	currentTab = name
	for tabName, btn in tabButtons do
		local active = tabName == name
		btn.BackgroundColor3 = if active then GOLD else TAB_IDLE
		btn.TextColor3 = if active then TEXT_DARK else TEXT_MUTED
	end
	for tabName, page in tabPages do
		page.Visible = tabName == name
	end
end

local function refreshDock()
	if not dockRegistered then
		return
	end
	local blocked = (menuContext.Enabled and not isOpen) or placementContext.Enabled
	ActionDock.Update("Admin", {
		Visible = activated and not blocked,
		Active = isOpen,
	})
end

-- ===== Aç / Kapa =====

function AdminController:Close()
	if not isOpen then
		return
	end
	isOpen = false
	resetKickConfirm()
	menuContext.Enabled = false
	if backdrop then
		backdrop.Visible = false
	end
	if panel then
		panel.Visible = false
	end
	AudioController.PlayPanel(false)
	refreshDock()
end

function AdminController:Open()
	if not activated or isOpen or menuContext.Enabled or placementContext.Enabled then
		return
	end
	isOpen = true
	menuContext.Enabled = true
	if backdrop then
		backdrop.Visible = true
	end
	if panel then
		panel.Visible = true
	end
	if popScale then
		if GuiService.ReducedMotionEnabled then
			popScale.Scale = 1
		else
			popScale.Scale = 0.92
			UIAnim.Tween(popScale, 0.14, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		end
	end
	AudioController.PlayPanel(true)
	refreshDock()
	task.spawn(function()
		AdminController:RefreshPlayers(true)
	end)
end

function AdminController:Toggle()
	if isOpen then
		self:Close()
	else
		self:Open()
	end
end

-- ===== Arayüz kurulumu (sadece yönetici için çağrılır) =====

local function makeTabPage(parent: Instance, name: string): ScrollingFrame
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Page_" .. name
	scroll.Size = UDim2.fromScale(1, 1)
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollBarThickness = 5
	scroll.ScrollBarImageColor3 = STROKE
	scroll.ScrollBarImageTransparency = 0.35
	scroll.Visible = false
	scroll.ZIndex = 23
	scroll.Parent = parent
	addPad(scroll, 2, 4)

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 10)
	layout.Parent = scroll

	return scroll
end

local function buildPlayerTab(page: ScrollingFrame)
	-- Hedef kartı
	local targetCard = makeCard(page, "Target", 1)
	local targetRow = makeRow(targetCard, 2, 36, 8)

	local tBtn = makeButton(targetRow, "Me", INPUT_BG, TEXT_DARK, 36)
	tBtn.LayoutOrder = 1
	tBtn.Size = UDim2.new(0.68, -4, 0, 36)
	tBtn.Activated:Connect(function()
		AudioController.PlayClick()
		cycleTarget()
	end)
	targetBtn = tBtn

	local refBtn = makeButton(targetRow, "Refresh", TURQ, Color3.new(1, 1, 1), 36)
	refBtn.LayoutOrder = 2
	refBtn.Size = UDim2.new(0.32, -4, 0, 36)
	refBtn.Activated:Connect(function()
		AudioController.PlayClick()
		task.spawn(function()
			AdminController:RefreshPlayers(false)
		end)
	end)

	-- Leaves kartı
	local leavesCard = makeCard(page, "Leaves", 2)
	local leavesRow = makeRow(leavesCard, 2, 38, 8)
	local leafAmounts = {
		{ Label = "+100", Amount = 100 },
		{ Label = "+1K", Amount = 1000 },
		{ Label = "+10K", Amount = 10000 },
	}
	for i, item in ipairs(leafAmounts) do
		local btn = makeButton(leavesRow, item.Label, GREEN, Color3.new(1, 1, 1), 38)
		btn.LayoutOrder = i
		btn.Size = UDim2.new(1 / 3, -6, 0, 38)
		btn.Activated:Connect(function()
			AudioController.PlayClick()
			local payload = getTargetPayload()
			payload.Amount = item.Amount
			task.spawn(invokeAdmin, "AddLeaves", payload, "Leaves added!")
		end)
	end

	-- Su ve yükseltme kartı
	local gearCard = makeCard(page, "Actions", 3)
	local gearRow = makeRow(gearCard, 2, 38, 6)

	local fillBtn = makeButton(gearRow, "Fill Water", TURQ, Color3.new(1, 1, 1), 38)
	fillBtn.LayoutOrder = 1
	fillBtn.Size = UDim2.new(1 / 3, -4, 0, 38)
	fillBtn.Activated:Connect(function()
		AudioController.PlayClick()
		task.spawn(invokeAdmin, "RefillWater", getTargetPayload(), "Water filled!")
	end)

	local contBtn = makeButton(gearRow, "All Containers", GOLD, TEXT_DARK, 38)
	contBtn.LayoutOrder = 2
	contBtn.Size = UDim2.new(1 / 3, -4, 0, 38)
	contBtn.Activated:Connect(function()
		AudioController.PlayClick()
		task.spawn(invokeAdmin, "UnlockAllContainers", getTargetPayload(), "Containers unlocked!")
	end)

	local maxBtn = makeButton(gearRow, "Max Upgrades", GREEN, Color3.new(1, 1, 1), 38)
	maxBtn.LayoutOrder = 3
	maxBtn.Size = UDim2.new(1 / 3, -4, 0, 38)
	maxBtn.Activated:Connect(function()
		AudioController.PlayClick()
		task.spawn(invokeAdmin, "MaxUpgrades", getTargetPayload(), "Upgrades maxed!")
	end)

	-- Hız kartı (AdminConfig.MinSpeedMultiplier..MaxSpeedMultiplier)
	local speedCard = makeCard(page, "Speed", 4)
	local speedRow = makeRow(speedCard, 2, 36, 6)
	table.clear(speedButtons)
	local cfg = getAdminConfig()
	local minSpd = if cfg and type(cfg.MinSpeedMultiplier) == "number" then math.floor(cfg.MinSpeedMultiplier) else 1
	local maxSpd = if cfg and type(cfg.MaxSpeedMultiplier) == "number" then math.floor(cfg.MaxSpeedMultiplier) else 4
	if maxSpd < minSpd then
		maxSpd = minSpd
	end
	currentSpeed = math.clamp(currentSpeed, minSpd, maxSpd)
	local stepCount = maxSpd - minSpd + 1
	local stepIndex = 0
	for mult = minSpd, maxSpd do
		stepIndex += 1
		local btn = makeButton(speedRow, tostring(mult) .. "x", ROW_BG, TEXT_DARK, 36)
		btn.LayoutOrder = stepIndex
		btn.Size = UDim2.new(1 / stepCount, -5, 0, 36)
		btn.Activated:Connect(function()
			AudioController.PlayClick()
			task.spawn(function()
				local ok = invokeAdmin("SetSpeed", { Multiplier = mult }, "Speed updated!")
				if ok then
					currentSpeed = mult
					updateSpeedVisual()
				end
			end)
		end)
		speedButtons[mult] = btn
	end
	updateSpeedVisual()
end

local function buildWorldTab(page: ScrollingFrame)
	-- Bölge kartı
	local zoneCard = makeCard(page, "Current Zone", 1)
	local finishBtn = makeButton(zoneCard, "Finish Zone", GREEN, Color3.new(1, 1, 1), 40)
	finishBtn.LayoutOrder = 2
	finishBtn.Activated:Connect(function()
		AudioController.PlayClick()
		task.spawn(invokeAdmin, "CompleteZone", {}, "Zone completed!")
	end)

	-- Hava durumu kartı
	local weatherCard = makeCard(page, "Weather", 2)
	local weatherRow = makeRow(weatherCard, 2, 38, 8)

	local rainBtn = makeButton(weatherRow, "Rain", TURQ, Color3.new(1, 1, 1), 38)
	rainBtn.LayoutOrder = 1
	rainBtn.Size = UDim2.new(1 / 3, -6, 0, 38)
	rainBtn.Activated:Connect(function()
		AudioController.PlayClick()
		task.spawn(invokeAdmin, "StartRain", {}, "Rain started!")
	end)

	local stormBtn = makeButton(weatherRow, "Storm", GOLD, TEXT_DARK, 38)
	stormBtn.LayoutOrder = 2
	stormBtn.Size = UDim2.new(1 / 3, -6, 0, 38)
	stormBtn.Activated:Connect(function()
		AudioController.PlayClick()
		task.spawn(invokeAdmin, "StartStorm", {}, "Storm started!")
	end)

	local clearBtn = makeButton(weatherRow, "Clear", ROW_BG, TEXT_DARK, 38)
	clearBtn.LayoutOrder = 3
	clearBtn.Size = UDim2.new(1 / 3, -6, 0, 38)
	clearBtn.Activated:Connect(function()
		AudioController.PlayClick()
		task.spawn(invokeAdmin, "ClearWeather", {}, "Weather cleared!")
	end)

	-- Zaman kartı
	local timeCard = makeCard(page, "Time", 3)
	local timeRow = makeRow(timeCard, 2, 38, 6)
	for i, preset in ipairs(TIME_PRESETS) do
		local btn = makeButton(timeRow, preset.Label, ROW_BG, TEXT_DARK, 38)
		btn.LayoutOrder = i
		btn.Size = UDim2.new(0.25, -5, 0, 38)
		btn.Activated:Connect(function()
			AudioController.PlayClick()
			task.spawn(invokeAdmin, "SetTime", { Hour = preset.Hour }, "Time updated!")
		end)
	end
end

local function buildTeleportTab(page: ScrollingFrame)
	local maxZone = #ZonesConfig.List
	local quickCard = makeCard(page, "Quick Teleport", 1)

	local oasisBtn = makeButton(quickCard, "Oasis", TURQ, Color3.new(1, 1, 1), 38)
	oasisBtn.LayoutOrder = 2
	oasisBtn.Activated:Connect(function()
		AudioController.PlayClick()
		task.spawn(invokeAdmin, "Teleport", { Mode = "Oasis" }, "Teleported!")
	end)

	local zoneRow = makeRow(quickCard, 3, 38, 8)

	local zTag = Instance.new("TextLabel")
	zTag.LayoutOrder = 1
	zTag.BackgroundTransparency = 1
	zTag.Size = UDim2.new(0.20, 0, 1, 0)
	zTag.Font = Enum.Font.FredokaOne
	zTag.Text = "Zone"
	zTag.TextColor3 = TEXT_DARK
	zTag.TextScaled = true
	zTag.TextXAlignment = Enum.TextXAlignment.Left
	zTag.ZIndex = 25
	zTag.Parent = zoneRow
	addTextLimit(zTag, 11, 16)

	local zBox = Instance.new("TextBox")
	zBox.LayoutOrder = 2
	zBox.Size = UDim2.new(0.50, -8, 0, 36)
	zBox.BackgroundColor3 = INPUT_BG
	zBox.Font = Enum.Font.FredokaOne
	zBox.PlaceholderText = "1 - " .. tostring(maxZone)
	zBox.PlaceholderColor3 = Color3.fromRGB(165, 138, 106)
	zBox.Text = ""
	zBox.TextColor3 = TEXT_DARK
	zBox.TextScaled = true
	zBox.ClearTextOnFocus = false
	zBox.ZIndex = 25
	zBox.Parent = zoneRow
	addCorner(zBox, 10)
	addStroke(zBox, 2.0)
	addPad(zBox, 8, 4)
	addTextLimit(zBox, 11, 16)
	zoneInput = zBox

	local function submitZone()
		local raw = string.gsub(zBox.Text, "%s+", "")
		local num = tonumber(raw)
		if not num or num ~= math.floor(num) or num < 1 or num > maxZone then
			setStatus("Invalid zone number", RED)
			return
		end
		task.spawn(invokeAdmin, "Teleport", { Mode = "Zone", ZoneId = num }, "Teleported!")
	end

	zBox.FocusLost:Connect(function(enterPressed)
		if enterPressed then
			AudioController.PlayClick()
			submitZone()
		end
	end)

	local goBtn = makeButton(zoneRow, "Go", GREEN, Color3.new(1, 1, 1), 36)
	goBtn.LayoutOrder = 3
	goBtn.Size = UDim2.new(0.30, -8, 0, 36)
	goBtn.Activated:Connect(function()
		AudioController.PlayClick()
		submitZone()
	end)

	-- Sunucu oyuncuları kartı
	local playersCard = makeCard(page, "Players", 2)
	local headerRow = makeRow(playersCard, 2, 28, 6)
	local hintLbl = Instance.new("TextLabel")
	hintLbl.LayoutOrder = 1
	hintLbl.BackgroundTransparency = 1
	hintLbl.Size = UDim2.new(0.68, -3, 1, 0)
	hintLbl.Font = Enum.Font.GothamBold
	hintLbl.Text = "Server players"
	hintLbl.TextColor3 = TEXT_MUTED
	hintLbl.TextScaled = true
	hintLbl.TextXAlignment = Enum.TextXAlignment.Left
	hintLbl.ZIndex = 25
	hintLbl.Parent = headerRow
	addTextLimit(hintLbl, 10, 13)

	local refBtn = makeButton(headerRow, "Refresh", TURQ, Color3.new(1, 1, 1), 28)
	refBtn.LayoutOrder = 2
	refBtn.Size = UDim2.new(0.32, -3, 0, 28)
	refBtn.Activated:Connect(function()
		AudioController.PlayClick()
		task.spawn(function()
			AdminController:RefreshPlayers(false)
		end)
	end)

	local listFrame = Instance.new("Frame")
	listFrame.Name = "TPPlayersList"
	listFrame.LayoutOrder = 3
	listFrame.BackgroundTransparency = 1
	listFrame.Size = UDim2.new(1, 0, 0, 0)
	listFrame.AutomaticSize = Enum.AutomaticSize.Y
	listFrame.ZIndex = 24
	listFrame.Parent = playersCard

	local listLayout = Instance.new("UIListLayout")
	listLayout.FillDirection = Enum.FillDirection.Vertical
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Padding = UDim.new(0, 6)
	listLayout.Parent = listFrame

	tpPlayersList = listFrame
end

local function buildModTab(page: ScrollingFrame)
	-- Duyuru kartı
	local annCard = makeCard(page, "Announcement", 1)
	local annRow = makeRow(annCard, 2, 38, 8)

	local aBox = Instance.new("TextBox")
	aBox.LayoutOrder = 1
	aBox.Size = UDim2.new(0.70, -4, 0, 38)
	aBox.BackgroundColor3 = INPUT_BG
	aBox.Font = Enum.Font.GothamBold
	aBox.PlaceholderText = "Type message..."
	aBox.PlaceholderColor3 = Color3.fromRGB(165, 138, 106)
	aBox.Text = ""
	aBox.TextColor3 = TEXT_DARK
	aBox.TextScaled = true
	aBox.TextXAlignment = Enum.TextXAlignment.Left
	aBox.ClearTextOnFocus = false
	aBox.ZIndex = 25
	aBox.Parent = annRow
	addCorner(aBox, 10)
	addStroke(aBox, 2.0)
	addPad(aBox, 8, 4)
	addTextLimit(aBox, 11, 15)
	announceInput = aBox

	local function sendAnnouncement()
		local text = string.gsub(aBox.Text, "^%s*(.-)%s*$", "%1")
		if #text == 0 then
			setStatus("Type a message", RED)
			return
		end
		local cfg = getAdminConfig()
		local maxLen = if cfg and type(cfg.MaxAnnouncementLen) == "number" then cfg.MaxAnnouncementLen else 120
		if #text > maxLen then
			setStatus("Message too long", RED)
			return
		end
		task.spawn(function()
			local ok = invokeAdmin("Announce", { Text = text }, "Announcement sent!")
			if ok and announceInput then
				announceInput.Text = ""
			end
		end)
	end

	aBox.FocusLost:Connect(function(enterPressed)
		if enterPressed then
			AudioController.PlayClick()
			sendAnnouncement()
		end
	end)

	local sendBtn = makeButton(annRow, "Send", GOLD, TEXT_DARK, 38)
	sendBtn.LayoutOrder = 2
	sendBtn.Size = UDim2.new(0.30, -4, 0, 38)
	sendBtn.Activated:Connect(function()
		AudioController.PlayClick()
		sendAnnouncement()
	end)

	-- Oyuncu atma kartı
	local kickCard = makeCard(page, "Kick Player", 2)
	local headerRow = makeRow(kickCard, 2, 28, 6)
	local hintLbl = Instance.new("TextLabel")
	hintLbl.LayoutOrder = 1
	hintLbl.BackgroundTransparency = 1
	hintLbl.Size = UDim2.new(0.68, -3, 1, 0)
	hintLbl.Font = Enum.Font.GothamBold
	hintLbl.Text = "Click twice to confirm"
	hintLbl.TextColor3 = TEXT_MUTED
	hintLbl.TextScaled = true
	hintLbl.TextXAlignment = Enum.TextXAlignment.Left
	hintLbl.ZIndex = 25
	hintLbl.Parent = headerRow
	addTextLimit(hintLbl, 10, 13)

	local refBtn = makeButton(headerRow, "Refresh", TURQ, Color3.new(1, 1, 1), 28)
	refBtn.LayoutOrder = 2
	refBtn.Size = UDim2.new(0.32, -3, 0, 28)
	refBtn.Activated:Connect(function()
		AudioController.PlayClick()
		resetKickConfirm()
		task.spawn(function()
			AdminController:RefreshPlayers(false)
		end)
	end)

	local listFrame = Instance.new("Frame")
	listFrame.Name = "ModPlayersList"
	listFrame.LayoutOrder = 3
	listFrame.BackgroundTransparency = 1
	listFrame.Size = UDim2.new(1, 0, 0, 0)
	listFrame.AutomaticSize = Enum.AutomaticSize.Y
	listFrame.ZIndex = 24
	listFrame.Parent = kickCard

	local listLayout = Instance.new("UIListLayout")
	listLayout.FillDirection = Enum.FillDirection.Vertical
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Padding = UDim.new(0, 6)
	listLayout.Parent = listFrame

	modPlayersList = listFrame
end

local function buildUI()
	local playerGui = player:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "AdminGui"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 7
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.Parent = playerGui
	screenGui = gui

	local bd = Instance.new("TextButton")
	bd.Name = "Backdrop"
	bd.Position = UDim2.fromOffset(-40, -80)
	bd.Size = UDim2.new(1, 80, 1, 160)
	bd.BackgroundColor3 = Color3.fromRGB(24, 16, 10)
	bd.BackgroundTransparency = 0.45
	bd.Text = ""
	bd.AutoButtonColor = false
	bd.Visible = false
	bd.ZIndex = 20
	bd.Parent = gui
	bd.Activated:Connect(function()
		AdminController:Close()
	end)
	backdrop = bd

	local root = Instance.new("Frame")
	root.Name = "AdminPanel"
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.5)
	root.Size = UDim2.fromScale(0.54, 0.72)
	root.BackgroundColor3 = CREAM
	root.BackgroundTransparency = 0.02
	root.Visible = false
	root.SelectionGroup = true
	root.SelectionBehaviorUp = Enum.SelectionBehavior.Stop
	root.SelectionBehaviorDown = Enum.SelectionBehavior.Stop
	root.SelectionBehaviorLeft = Enum.SelectionBehavior.Stop
	root.SelectionBehaviorRight = Enum.SelectionBehavior.Stop
	root.ZIndex = 22
	root.Parent = gui
	addCorner(root, 20)
	addStroke(root, 3.0)
	panel = root

	local limit = Instance.new("UISizeConstraint")
	limit.MinSize = Vector2.new(340, 380)
	limit.MaxSize = Vector2.new(540, 510)
	limit.Parent = root

	local scale = Instance.new("UIScale")
	scale.Name = "Pop"
	scale.Scale = 1
	scale.Parent = root
	popScale = scale

	-- Üst başlık
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.Position = UDim2.new(0, 16, 0, 10)
	header.Size = UDim2.new(1, -32, 0, 38)
	header.ZIndex = 23
	header.Parent = root

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromOffset(0, 0)
	title.Size = UDim2.fromOffset(156, 36)
	title.Font = Enum.Font.FredokaOne
	title.Text = "Admin Panel"
	title.TextColor3 = TEXT_DARK
	title.TextScaled = true
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 24
	title.Parent = header
	addTextLimit(title, 16, 26)

	local badge = Instance.new("TextLabel")
	badge.Name = "OwnerBadge"
	badge.AnchorPoint = Vector2.new(0, 0.5)
	badge.Position = UDim2.new(0, 162, 0.5, 0)
	badge.Size = UDim2.fromOffset(70, 24)
	badge.BackgroundColor3 = GOLD
	badge.Font = Enum.Font.FredokaOne
	badge.Text = "OWNER"
	badge.TextColor3 = TEXT_DARK
	badge.TextScaled = true
	badge.ZIndex = 24
	badge.Parent = header
	addCorner(badge, 8)
	addStroke(badge, 1.8)
	addPad(badge, 6, 2)
	addTextLimit(badge, 10, 14)

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseButton"
	closeBtn.AnchorPoint = Vector2.new(1, 0.5)
	closeBtn.Position = UDim2.fromScale(1, 0.5)
	closeBtn.Size = UDim2.fromOffset(34, 34)
	closeBtn.BackgroundColor3 = RED
	closeBtn.Font = Enum.Font.FredokaOne
	closeBtn.Text = "X"
	closeBtn.TextColor3 = Color3.new(1, 1, 1)
	closeBtn.TextScaled = true
	closeBtn.ZIndex = 25
	closeBtn.Parent = header
	addCorner(closeBtn, 11)
	addStroke(closeBtn, 2.2)
	addTextLimit(closeBtn, 12, 20)
	closeBtn.Activated:Connect(function()
		AudioController.PlayClick()
		AdminController:Close()
	end)

	-- Sekme çubuğu
	local tabBar = Instance.new("Frame")
	tabBar.Name = "Tabs"
	tabBar.BackgroundTransparency = 1
	tabBar.Position = UDim2.new(0, 16, 0, 54)
	tabBar.Size = UDim2.new(1, -32, 0, 34)
	tabBar.ZIndex = 23
	tabBar.Parent = root

	local tabLayout = Instance.new("UIListLayout")
	tabLayout.FillDirection = Enum.FillDirection.Horizontal
	tabLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	tabLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tabLayout.Padding = UDim.new(0, 6)
	tabLayout.Parent = tabBar

	-- İçerik alanı
	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.Position = UDim2.new(0, 14, 0, 96)
	content.Size = UDim2.new(1, -28, 1, -142)
	content.ClipsDescendants = true
	content.ZIndex = 23
	content.Parent = root

	table.clear(tabButtons)
	table.clear(tabPages)

	for i, tabName in ipairs(TABS) do
		local tBtn = makeButton(tabBar, tabName, TAB_IDLE, TEXT_MUTED, 34)
		tBtn.Name = "Tab_" .. tabName
		tBtn.LayoutOrder = i
		tBtn.Size = UDim2.new(1 / #TABS, -5, 0, 34)
		tBtn.Activated:Connect(function()
			AudioController.PlayClick()
			selectTab(tabName)
		end)
		tabButtons[tabName] = tBtn

		local page = makeTabPage(content, tabName)
		tabPages[tabName] = page
	end

	buildPlayerTab(tabPages.Player)
	buildWorldTab(tabPages.World)
	buildTeleportTab(tabPages.Teleport)
	buildModTab(tabPages.Mod)

	-- Alt durum çubuğu
	local statusBar = Instance.new("Frame")
	statusBar.Name = "StatusBar"
	statusBar.AnchorPoint = Vector2.new(0.5, 1)
	statusBar.Position = UDim2.new(0.5, 0, 1, -10)
	statusBar.Size = UDim2.new(1, -32, 0, 30)
	statusBar.BackgroundColor3 = CARD_BG
	statusBar.ZIndex = 23
	statusBar.Parent = root
	addCorner(statusBar, 10)
	addStroke(statusBar, 1.8)
	addPad(statusBar, 10, 4)

	local sLbl = Instance.new("TextLabel")
	sLbl.Name = "StatusText"
	sLbl.BackgroundTransparency = 1
	sLbl.Size = UDim2.fromScale(1, 1)
	sLbl.Font = Enum.Font.GothamBold
	sLbl.Text = "Ready"
	sLbl.TextColor3 = TEXT_MUTED
	sLbl.TextScaled = true
	sLbl.TextXAlignment = Enum.TextXAlignment.Left
	sLbl.ZIndex = 24
	sLbl.Parent = statusBar
	addTextLimit(sLbl, 10, 14)
	statusLbl = sLbl

	selectTab(currentTab)
end

-- ===== Yönetici aktivasyonu / temizleme =====

local function deactivateAdmin()
	if not activated then
		return
	end
	AdminController:Close()
	activated = false
	inFlight = false
	selectedTargetUserId = nil
	table.clear(serverPlayers)
	for _, conn in adminConns do
		conn:Disconnect()
	end
	table.clear(adminConns)
	if screenGui then
		screenGui:Destroy()
		screenGui = nil
	end
	backdrop = nil
	panel = nil
	popScale = nil
	statusLbl = nil
	targetBtn = nil
	zoneInput = nil
	announceInput = nil
	tpPlayersList = nil
	modPlayersList = nil
	table.clear(tabButtons)
	table.clear(tabPages)
	table.clear(speedButtons)
	if dockRegistered then
		ActionDock.Update("Admin", { Visible = false, Active = false })
	end
end

local function activateAdmin()
	if activated then
		return
	end
	activated = true
	buildUI()

	if not dockRegistered then
		dockRegistered = true
		ActionDock.Register({
			Id = "Admin",
			Order = 9,
			Label = "Admin",
			KeyDesktop = "F2",
			Visible = true,
			OnActivate = function()
				AdminController:Toggle()
			end,
		})
	end

	local cfg = getAdminConfig()
	local openKey = if cfg and typeof(cfg.OpenKey) == "EnumItem" then cfg.OpenKey else Enum.KeyCode.F2

	table.insert(
		adminConns,
		UserInputService.InputBegan:Connect(function(input, processed)
			if input.KeyCode ~= openKey then
				return
			end
			if UserInputService:GetFocusedTextBox() ~= nil then
				return
			end
			if isOpen then
				AdminController:Close()
			elseif not processed then
				AdminController:Open()
			end
		end)
	)

	table.insert(
		adminConns,
		closeAction.Pressed:Connect(function()
			if isOpen then
				AdminController:Close()
			end
		end)
	)

	table.insert(
		adminConns,
		GuiService.MenuOpened:Connect(function()
			AdminController:Close()
		end)
	)

	table.insert(
		adminConns,
		menuContext:GetPropertyChangedSignal("Enabled"):Connect(refreshDock)
	)
	table.insert(
		adminConns,
		placementContext:GetPropertyChangedSignal("Enabled"):Connect(refreshDock)
	)

	local function onRosterChanged()
		if isOpen then
			task.delay(getRefreshDelay(), function()
				if isOpen and activated then
					AdminController:RefreshPlayers(true)
				end
			end)
		end
	end
	table.insert(adminConns, Players.PlayerAdded:Connect(onRosterChanged))
	table.insert(adminConns, Players.PlayerRemoving:Connect(onRosterChanged))

	refreshDock()
end

local function syncAdminState()
	if player:GetAttribute("IsAdmin") == true then
		activateAdmin()
	else
		deactivateAdmin()
	end
end

-- ===== Yaşam döngüsü =====

function AdminController:Init()
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext
	closeAction = menuContext:WaitForChild("Close") :: InputAction
end

function AdminController:Start()
	player:GetAttributeChangedSignal("IsAdmin"):Connect(syncAdminState)
	syncAdminState()
end

return AdminController
