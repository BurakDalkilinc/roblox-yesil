--!strict
-- DailyLoginController (G48): günlük giriş ödülü paneli ve sayaç düğmesi.
-- Sadece gösterir: durum sunucunun yazdığı Player attribute'larından okunur, sunucuya hiçbir şey gönderilmez.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))
local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local HUDController = require(script.Parent:WaitForChild("HUDController"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))

local REWARDS = GameConfig.DailyLogin.Rewards
local REWARD_COUNT = #REWARDS

-- UI sabitleri (denge sayısı değil)
local OPEN_TIME = 0.18
local CLOSE_TIME = 0.12
local TIMER_STEP = 1

-- Sıcak güneşli çöl-vaha renkleri (HUDStyle ile uyumlu)
local COLOR_PILL_BG = Color3.fromRGB(255, 228, 166)
local COLOR_PILL_HOVER = Color3.fromRGB(255, 245, 216)
local COLOR_PILL_STROKE = Color3.fromRGB(142, 96, 44)
local COLOR_INK = Color3.fromRGB(78, 48, 22)
local COLOR_MUTED = Color3.fromRGB(132, 94, 48)
local COLOR_CHIP_BG = Color3.fromRGB(64, 178, 72)
local COLOR_CLOSE_BG = Color3.fromRGB(218, 86, 74)
local COLOR_CLOSE_STROKE = Color3.fromRGB(168, 62, 53)
local COLOR_SCRIM = Color3.fromRGB(26, 19, 13)
local COLOR_WHITE = Color3.fromRGB(255, 250, 242)

local FONT_BOLD = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)
local FONT_EXTRABOLD = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.ExtraBold)
local FONT_DISPLAY = Font.new("rbxasset://fonts/families/FredokaOne.json", Enum.FontWeight.Regular)

type CardRefs = {
	Frame: Frame,
	State: TextLabel,
	Reward: TextLabel,
	DarkLabels: { TextLabel },
}

local DailyLoginController = {}

local player = Players.LocalPlayer
local playerGui: PlayerGui
local menuContext: InputContext
local placementContext: InputContext? = nil
local closeAction: InputAction

local gui: ScreenGui
local backdrop: TextButton
local dailyButton: TextButton
local timerChip: Frame
local timerLabel: TextLabel
local panel: Frame
local popScale: UIScale
local closeButton: TextButton
local streakValue: TextLabel
local hintLabel: TextLabel
local cards: { CardRefs } = {}

local isOpen = false
local openToken = 0
local lastSeq = 0

local function addTextConstraint(obj: Instance, minSize: number, maxSize: number)
	local c = Instance.new("UITextSizeConstraint")
	c.MinTextSize = minSize
	c.MaxTextSize = maxSize
	c.Parent = obj
end

local function makeLabel(
	parent: Instance,
	name: string,
	text: string,
	pos: UDim2,
	size: UDim2,
	minSize: number,
	maxSize: number,
	tags: { string }
): TextLabel
	local lbl = Instance.new("TextLabel")
	lbl.Name = name
	lbl.Text = text
	lbl.Position = pos
	lbl.Size = size
	lbl.BackgroundTransparency = 1
	lbl.TextScaled = true
	for _, tag in tags do
		lbl:AddTag(tag)
	end
	addTextConstraint(lbl, minSize, maxSize)
	lbl.Parent = parent
	return lbl
end

local function formatLeft(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	if seconds >= 3600 then
		return string.format("%dh", math.floor(seconds / 3600))
	elseif seconds >= 60 then
		return string.format("%dm", math.floor(seconds / 60))
	end
	return string.format("%ds", seconds)
end

local function renderTimer()
	local nextAt = player:GetAttribute("LoginNextAt")
	if type(nextAt) == "number" and nextAt > 0 then
		timerLabel.Text = formatLeft(nextAt - workspace:GetServerTimeNow())
		timerChip.Visible = true
	else
		timerLabel.Text = ""
		timerChip.Visible = false
	end
end

local function refreshButtonVisibility()
	local blocked = menuContext.Enabled or (placementContext ~= nil and placementContext.Enabled)
	dailyButton.Visible = not blocked
end

local function render()
	local rawDay = player:GetAttribute("LoginDay")
	local day = if type(rawDay) == "number" then math.clamp(math.floor(rawDay), 0, REWARD_COUNT) else 0
	streakValue.Text = tostring(day)
	hintLabel.Visible = day > 0

	for i, card in cards do
		local isToday = day > 0 and i == day
		card.Frame:RemoveTag("Card")
		card.Frame:RemoveTag("Green")
		card.Frame:AddTag(if isToday then "Green" else "Card")

		card.State.Text = if i < day then "Claimed" elseif isToday then "Today" else ""
		if isToday then
			card.Reward:RemoveTag("Leaf")
		else
			card.Reward:AddTag("Leaf")
		end
		for _, lbl in card.DarkLabels do
			if isToday then
				lbl:RemoveTag("Dark")
			else
				lbl:AddTag("Dark")
			end
		end
	end
end

local function openPanel()
	if isOpen then
		return
	end
	isOpen = true
	AudioController.PlayPanel(true)
	openToken += 1
	render()
	menuContext.Enabled = true
	backdrop.Visible = true
	panel.Visible = true
	if GuiService.ReducedMotionEnabled then
		popScale.Scale = 1
	else
		popScale.Scale = 0.94
		UIAnim.Tween(popScale, OPEN_TIME, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	end
	if UserInputService.PreferredInput == Enum.PreferredInput.Gamepad then
		GuiService.SelectedObject = closeButton
	end
end

local function closePanel()
	if not isOpen then
		return
	end
	isOpen = false
	AudioController.PlayPanel(false)
	openToken += 1
	local token = openToken
	menuContext.Enabled = false
	backdrop.Visible = false
	GuiService.SelectedObject = nil
	if GuiService.ReducedMotionEnabled then
		panel.Visible = false
		return
	end
	UIAnim.Tween(popScale, CLOSE_TIME, { Scale = 0.94 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In).Completed:Once(function()
		if openToken == token then
			panel.Visible = false
		end
	end)
end

local function checkSeq()
	local seq = player:GetAttribute("LoginSeq")
	if type(seq) == "number" and seq > 0 and seq > lastSeq then
		lastSeq = seq
		openPanel()
		AudioController.Purchase()
		HUDController:Toast("DailyReward")
	end
end

local function buildUI()
	gui = Instance.new("ScreenGui")
	gui.Name = "DailyLogin"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 4 -- mağaza (5) ve bildirimlerin (10) altında, HUD'ın (0) üstünde

	-- HUD'daki StyleLink varsa kopyala (koddan kurulan ScreenGui'ye StyleSheet uygulansın)
	local styleLink = Instance.new("StyleLink")
	styleLink.StyleSheet = ReplicatedStorage:WaitForChild("HUDStyle") :: StyleSheet
	styleLink.Parent = gui

	-- Üst-sağ kompakt günlük ödül kapsülü (krem + yaprak yeşili sayaç rozeti)
	dailyButton = Instance.new("TextButton")
	dailyButton.Name = "DailyButton"
	dailyButton.Text = ""
	dailyButton.AutoButtonColor = false
	dailyButton.AnchorPoint = Vector2.new(1, 0)
	dailyButton.Position = UDim2.new(1, -16, 0, 12)
	dailyButton.Size = UDim2.fromOffset(0, 36)
	dailyButton.AutomaticSize = Enum.AutomaticSize.X
	dailyButton.BackgroundColor3 = COLOR_PILL_BG
	dailyButton.BackgroundTransparency = 0.04
	dailyButton.BorderSizePixel = 0
	dailyButton.ZIndex = 2

	local btnCorner = Instance.new("UICorner")
	btnCorner.CornerRadius = UDim.new(0.5, 0)
	btnCorner.Parent = dailyButton

	local btnStroke = Instance.new("UIStroke")
	btnStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	btnStroke.Thickness = 1.5
	btnStroke.Color = COLOR_PILL_STROKE
	btnStroke.Transparency = 0.2
	btnStroke.Parent = dailyButton

	local btnPad = Instance.new("UIPadding")
	btnPad.PaddingLeft = UDim.new(0, 12)
	btnPad.PaddingRight = UDim.new(0, 6)
	btnPad.PaddingTop = UDim.new(0, 4)
	btnPad.PaddingBottom = UDim.new(0, 4)
	btnPad.Parent = dailyButton

	local btnLayout = Instance.new("UIListLayout")
	btnLayout.FillDirection = Enum.FillDirection.Horizontal
	btnLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	btnLayout.SortOrder = Enum.SortOrder.LayoutOrder
	btnLayout.Padding = UDim.new(0, 8)
	btnLayout.Parent = dailyButton

	local btnLabel = Instance.new("TextLabel")
	btnLabel.Name = "Title"
	btnLabel.LayoutOrder = 1
	btnLabel.BackgroundTransparency = 1
	btnLabel.BorderSizePixel = 0
	btnLabel.AutomaticSize = Enum.AutomaticSize.X
	btnLabel.Size = UDim2.fromScale(0, 1)
	btnLabel.FontFace = FONT_BOLD
	btnLabel.TextSize = 14
	btnLabel.TextColor3 = COLOR_INK
	btnLabel.Text = "Daily"
	btnLabel.Parent = dailyButton

	timerChip = Instance.new("Frame")
	timerChip.Name = "TimerChip"
	timerChip.LayoutOrder = 2
	timerChip.BackgroundColor3 = COLOR_CHIP_BG
	timerChip.BorderSizePixel = 0
	timerChip.AutomaticSize = Enum.AutomaticSize.X
	timerChip.Size = UDim2.fromOffset(0, 24)
	timerChip.Parent = dailyButton

	local chipCorner = Instance.new("UICorner")
	chipCorner.CornerRadius = UDim.new(0.5, 0)
	chipCorner.Parent = timerChip

	local chipPad = Instance.new("UIPadding")
	chipPad.PaddingLeft = UDim.new(0, 8)
	chipPad.PaddingRight = UDim.new(0, 8)
	chipPad.Parent = timerChip

	timerLabel = Instance.new("TextLabel")
	timerLabel.Name = "Timer"
	timerLabel.BackgroundTransparency = 1
	timerLabel.BorderSizePixel = 0
	timerLabel.AutomaticSize = Enum.AutomaticSize.X
	timerLabel.Size = UDim2.fromScale(0, 1)
	timerLabel.FontFace = FONT_EXTRABOLD
	timerLabel.TextSize = 12
	timerLabel.TextColor3 = COLOR_WHITE
	timerLabel.Text = ""
	timerLabel.Parent = timerChip

	dailyButton.MouseEnter:Connect(function()
		dailyButton.BackgroundColor3 = COLOR_PILL_HOVER
		btnStroke.Transparency = 0.02
	end)
	dailyButton.MouseLeave:Connect(function()
		dailyButton.BackgroundColor3 = COLOR_PILL_BG
		btnStroke.Transparency = 0.2
	end)

	dailyButton.Parent = gui

	-- Arka plan karartma örtüsü (dışarı tıklayınca kapatır)
	backdrop = Instance.new("TextButton")
	backdrop.Name = "Backdrop"
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.BorderSizePixel = 0
	backdrop.BackgroundColor3 = COLOR_SCRIM
	backdrop.BackgroundTransparency = 0.45
	backdrop.Position = UDim2.new(0, -40, 0, -80)
	backdrop.Size = UDim2.new(1, 80, 1, 160)
	backdrop.ZIndex = 4
	backdrop.Visible = false
	backdrop.Parent = gui

	-- Ana panel
	panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromScale(0.84, 0.56)
	panel.ZIndex = 5
	panel.Visible = false
	panel.SelectionGroup = true
	panel.SelectionBehaviorUp = Enum.SelectionBehavior.Stop
	panel.SelectionBehaviorDown = Enum.SelectionBehavior.Stop
	panel.SelectionBehaviorLeft = Enum.SelectionBehavior.Stop
	panel.SelectionBehaviorRight = Enum.SelectionBehavior.Stop
	panel:AddTag("Panel")
	local panelCorner = Instance.new("UICorner")
	panelCorner.CornerRadius = UDim.new(0, 16)
	panelCorner.Parent = panel
	local panelStroke = Instance.new("UIStroke")
	panelStroke.Parent = panel
	local sizeConstraint = Instance.new("UISizeConstraint")
	sizeConstraint.MinSize = Vector2.new(310, 248)
	sizeConstraint.MaxSize = Vector2.new(680, 360)
	sizeConstraint.Parent = panel
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 16)
	pad.PaddingBottom = UDim.new(0, 14)
	pad.PaddingLeft = UDim.new(0, 16)
	pad.PaddingRight = UDim.new(0, 16)
	pad.Parent = panel
	popScale = Instance.new("UIScale")
	popScale.Name = "Pop"
	popScale.Parent = panel
	panel.Parent = gui

	local title = makeLabel(panel, "Title", "Daily reward", UDim2.fromScale(0, 0), UDim2.fromScale(0.52, 0.16), 16, 24, { "Text", "Dark", "Display" })
	title.FontFace = FONT_DISPLAY
	title.TextXAlignment = Enum.TextXAlignment.Left

	local streakWord = makeLabel(panel, "StreakLabel", "Day", UDim2.fromScale(0.54, 0.02), UDim2.fromScale(0.14, 0.14), 12, 18, { "Text", "Dark", "Muted" })
	streakWord.TextXAlignment = Enum.TextXAlignment.Right
	streakValue = makeLabel(panel, "StreakValue", "0", UDim2.fromScale(0.70, 0), UDim2.fromScale(0.12, 0.16), 16, 26, { "Text", "Leaf", "Display" })
	streakValue.TextXAlignment = Enum.TextXAlignment.Left

	closeButton = Instance.new("TextButton")
	closeButton.Name = "Close"
	closeButton.Text = "X"
	closeButton.AnchorPoint = Vector2.new(1, 0)
	closeButton.Position = UDim2.fromScale(1, 0)
	closeButton.Size = UDim2.fromOffset(38, 38)
	closeButton.BackgroundColor3 = COLOR_CLOSE_BG
	closeButton.BorderSizePixel = 0
	closeButton.FontFace = FONT_EXTRABOLD
	closeButton.TextColor3 = COLOR_WHITE
	closeButton.TextScaled = true
	addTextConstraint(closeButton, 14, 18)
	local closeCorner = Instance.new("UICorner")
	closeCorner.CornerRadius = UDim.new(0, 10)
	closeCorner.Parent = closeButton
	local closeStroke = Instance.new("UIStroke")
	closeStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	closeStroke.Thickness = 1.5
	closeStroke.Color = COLOR_CLOSE_STROKE
	closeStroke.Transparency = 0.2
	closeStroke.Parent = closeButton
	closeButton.Parent = panel

	-- 7 günlük kart sırası
	local row = Instance.new("Frame")
	row.Name = "Cards"
	row.BackgroundTransparency = 1
	row.Position = UDim2.fromScale(0, 0.22)
	row.Size = UDim2.fromScale(1, 0.62)
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalFlex = Enum.UIFlexAlignment.Fill
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.Parent = row
	row.Parent = panel

	for i, reward in REWARDS do
		local card = Instance.new("Frame")
		card.Name = "Day" .. tostring(i)
		card.LayoutOrder = i
		card.Size = UDim2.fromScale(0, 1)
		card:AddTag("Card")
		local cCorner = Instance.new("UICorner")
		cCorner.CornerRadius = UDim.new(0, 10)
		cCorner.Parent = card
		local cStroke = Instance.new("UIStroke")
		cStroke.Parent = card
		local cPad = Instance.new("UIPadding")
		cPad.PaddingTop = UDim.new(0, 6)
		cPad.PaddingBottom = UDim.new(0, 6)
		cPad.PaddingLeft = UDim.new(0, 4)
		cPad.PaddingRight = UDim.new(0, 4)
		cPad.Parent = card

		local dayWord = makeLabel(card, "DayLabel", "Day", UDim2.fromScale(0, 0.02), UDim2.fromScale(1, 0.14), 9, 12, { "Text", "Dark" })
		local dayNum = makeLabel(card, "DayNumber", tostring(i), UDim2.fromScale(0, 0.16), UDim2.fromScale(1, 0.24), 12, 20, { "Text", "Dark", "Display" })
		local rewardLbl = makeLabel(card, "Reward", Format.Number(reward), UDim2.fromScale(0, 0.42), UDim2.fromScale(1, 0.24), 11, 18, { "Text", "Leaf" })
		local stateLbl = makeLabel(card, "State", "", UDim2.fromScale(0, 0.68), UDim2.fromScale(1, 0.16), 9, 12, { "Text", "Dark" })

		local darks = { dayWord, dayNum, stateLbl }
		if i == REWARD_COUNT then
			local bonus = makeLabel(card, "Bonus", "Bonus", UDim2.fromScale(0, 0.84), UDim2.fromScale(1, 0.14), 8, 11, { "Text", "Dark" })
			table.insert(darks, bonus)
		end

		card.Parent = row
		cards[i] = { Frame = card, State = stateLbl, Reward = rewardLbl, DarkLabels = darks }
	end

	hintLabel = makeLabel(panel, "Hint", "Come back tomorrow", UDim2.fromScale(0, 0.88), UDim2.fromScale(1, 0.12), 11, 14, { "Text", "Dark", "Muted" })
	hintLabel.TextColor3 = COLOR_MUTED
	hintLabel.Visible = false
	gui.Parent = playerGui
end

function DailyLoginController:Init()
	playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:FindFirstChild("Placement") :: InputContext?
	closeAction = menuContext:WaitForChild("Close") :: InputAction
end

function DailyLoginController:Start()
	buildUI()

	dailyButton.Activated:Connect(function()
		if isOpen then
			closePanel()
		else
			openPanel()
		end
	end)
	backdrop.Activated:Connect(closePanel)
	closeButton.Activated:Connect(closePanel)
	closeAction.Pressed:Connect(function()
		if isOpen then
			closePanel()
		end
	end)
	GuiService.MenuOpened:Connect(closePanel)
	menuContext:GetPropertyChangedSignal("Enabled"):Connect(refreshButtonVisibility)
	if placementContext then
		placementContext:GetPropertyChangedSignal("Enabled"):Connect(refreshButtonVisibility)
	end
	refreshButtonVisibility()
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(function()
		if isOpen and UserInputService.PreferredInput == Enum.PreferredInput.Gamepad and GuiService.SelectedObject == nil then
			GuiService.SelectedObject = closeButton
		end
	end)

	player:GetAttributeChangedSignal("LoginDay"):Connect(render)
	player:GetAttributeChangedSignal("LoginNextAt"):Connect(renderTimer)
	player:GetAttributeChangedSignal("LoginSeq"):Connect(checkSeq)
	render()
	renderTimer()
	checkSeq()

	task.spawn(function()
		while true do
			task.wait(TIMER_STEP)
			if gui.Enabled and dailyButton.Visible then
				renderTimer()
			end
		end
	end)
end

return DailyLoginController
