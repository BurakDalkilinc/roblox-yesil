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

type CardRefs = {
	Frame: Frame,
	State: TextLabel,
	DarkLabels: { TextLabel },
}

local DailyLoginController = {}

local player = Players.LocalPlayer
local playerGui: PlayerGui
local menuContext: InputContext
local closeAction: InputAction

local gui: ScreenGui
local dailyButton: TextButton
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

-- Stil sırası: durum ("Green"/"Gray") -> "Round" -> "Text"
local function setButtonTags(btn: TextButton, state: string)
	for _, tag in { "Green", "Gray", "Round", "Text" } do
		btn:RemoveTag(tag)
	end
	btn:AddTag(state)
	btn:AddTag("Round")
	btn:AddTag("Text")
end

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
	else
		timerLabel.Text = ""
	end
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
	openToken += 1
	render()
	menuContext.Enabled = true
	panel.Visible = true
	if GuiService.ReducedMotionEnabled then
		popScale.Scale = 1
	else
		popScale.Scale = 0.9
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
	openToken += 1
	local token = openToken
	menuContext.Enabled = false
	GuiService.SelectedObject = nil
	if GuiService.ReducedMotionEnabled then
		panel.Visible = false
		return
	end
	UIAnim.Tween(popScale, CLOSE_TIME, { Scale = 0.9 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In).Completed:Once(function()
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
	gui.DisplayOrder = 2 -- mağaza (5) ve bildirimlerin (10) altında

	-- HUD'daki StyleLink varsa kopyala (koddan kurulan ScreenGui'ye StyleSheet uygulansın)
	local styleLink = Instance.new("StyleLink")
	styleLink.StyleSheet = ReplicatedStorage:WaitForChild("HUDStyle") :: StyleSheet
	styleLink.Parent = gui

	-- Gösterge düğmesi (üst yarı başlık, alt yarı geri sayım)
	dailyButton = Instance.new("TextButton")
	dailyButton.Name = "DailyButton"
	dailyButton.Text = "Daily reward"
	dailyButton.AnchorPoint = Vector2.new(0, 0)
	dailyButton.Position = UDim2.fromOffset(304, 12)
	dailyButton.Size = UDim2.fromOffset(150, 44)
	dailyButton.TextYAlignment = Enum.TextYAlignment.Top
	dailyButton.TextScaled = true
	setButtonTags(dailyButton, "Green")
	addTextConstraint(dailyButton, 10, 15)
	local btnPad = Instance.new("UIPadding")
	btnPad.PaddingTop = UDim.new(0, 3)
	btnPad.PaddingLeft = UDim.new(0, 6)
	btnPad.PaddingRight = UDim.new(0, 6)
	btnPad.Parent = dailyButton
	dailyButton.Parent = gui

	timerLabel = makeLabel(dailyButton, "Timer", "", UDim2.fromScale(0, 0.54), UDim2.fromScale(1, 0.44), 9, 12, { "Text" })

	-- Ana panel
	panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromScale(0.8, 0.55)
	panel.Visible = false
	panel:AddTag("Panel")
	local sizeConstraint = Instance.new("UISizeConstraint")
	sizeConstraint.MinSize = Vector2.new(300, 240)
	sizeConstraint.MaxSize = Vector2.new(640, 360)
	sizeConstraint.Parent = panel
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 12)
	pad.PaddingBottom = UDim.new(0, 12)
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.Parent = panel
	popScale = Instance.new("UIScale")
	popScale.Name = "Pop"
	popScale.Parent = panel
	panel.Parent = gui

	local title = makeLabel(panel, "Title", "Daily reward", UDim2.fromScale(0, 0), UDim2.fromScale(0.52, 0.16), 14, 24, { "Text" })
	title.TextXAlignment = Enum.TextXAlignment.Left

	local streakWord = makeLabel(panel, "StreakLabel", "Day", UDim2.fromScale(0.54, 0.02), UDim2.fromScale(0.14, 0.14), 12, 20, { "Text" })
	streakWord.TextXAlignment = Enum.TextXAlignment.Right
	streakValue = makeLabel(panel, "StreakValue", "0", UDim2.fromScale(0.70, 0), UDim2.fromScale(0.12, 0.16), 16, 28, { "Text", "Leaf" })
	streakValue.TextXAlignment = Enum.TextXAlignment.Left

	closeButton = Instance.new("TextButton")
	closeButton.Name = "Close"
	closeButton.Text = "X"
	closeButton.AnchorPoint = Vector2.new(1, 0)
	closeButton.Position = UDim2.fromScale(1, 0)
	closeButton.Size = UDim2.fromOffset(44, 44)
	closeButton.TextScaled = true
	setButtonTags(closeButton, "Gray")
	addTextConstraint(closeButton, 14, 22)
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
	layout.Padding = UDim.new(0.015, 0)
	layout.Parent = row
	row.Parent = panel

	for i, reward in REWARDS do
		local card = Instance.new("Frame")
		card.Name = "Day" .. tostring(i)
		card.LayoutOrder = i
		card.Size = UDim2.fromScale(0, 1)
		card:AddTag("Card")
		local cPad = Instance.new("UIPadding")
		cPad.PaddingTop = UDim.new(0, 4)
		cPad.PaddingBottom = UDim.new(0, 4)
		cPad.PaddingLeft = UDim.new(0, 3)
		cPad.PaddingRight = UDim.new(0, 3)
		cPad.Parent = card

		local dayWord = makeLabel(card, "DayLabel", "Day", UDim2.fromScale(0, 0.02), UDim2.fromScale(1, 0.15), 8, 13, { "Text", "Dark" })
		local dayNum = makeLabel(card, "DayNumber", tostring(i), UDim2.fromScale(0, 0.17), UDim2.fromScale(1, 0.22), 10, 20, { "Text", "Dark" })
		makeLabel(card, "Reward", Format.Number(reward), UDim2.fromScale(0, 0.41), UDim2.fromScale(1, 0.25), 10, 20, { "Text", "Leaf" })
		local stateLbl = makeLabel(card, "State", "", UDim2.fromScale(0, 0.68), UDim2.fromScale(1, 0.16), 8, 13, { "Text", "Dark" })

		local darks = { dayWord, dayNum, stateLbl }
		if i == REWARD_COUNT then
			local bonus = makeLabel(card, "Bonus", "Bonus", UDim2.fromScale(0, 0.84), UDim2.fromScale(1, 0.14), 8, 12, { "Text", "Dark" })
			table.insert(darks, bonus)
		end

		card.Parent = row
		cards[i] = { Frame = card, State = stateLbl, DarkLabels = darks }
	end

	hintLabel = makeLabel(panel, "Hint", "Come back tomorrow", UDim2.fromScale(0, 0.87), UDim2.fromScale(1, 0.12), 10, 15, { "Text" })
	hintLabel.Visible = false
	gui.Parent = playerGui
end

function DailyLoginController:Init()
	playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	menuContext = contexts:WaitForChild("Menu") :: InputContext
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
	closeButton.Activated:Connect(closePanel)
	closeAction.Pressed:Connect(function()
		if isOpen then
			closePanel()
		end
	end)
	GuiService.MenuOpened:Connect(closePanel)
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
