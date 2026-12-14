-- MusicUIController: çöl içinde müzik ses seviyesi kaydırıcısı (0% - 100%) ve susturma düğmesi.
-- ActionDock "Music [N]" düğmesi veya N tuşu ile kompakt sıcak çöl penceresi açılır (Menu InputContext).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AudioConfig = require(Shared:WaitForChild("Config"):WaitForChild("AudioConfig"))

local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local ActionDock = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ActionDock"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))

local CREAM = Color3.fromRGB(250, 238, 202)
local TRACK_BG = Color3.fromRGB(214, 190, 138)
local STROKE = Color3.fromRGB(78, 50, 32)
local TEXT_DARK = Color3.fromRGB(62, 38, 22)
local GREEN = Color3.fromRGB(62, 188, 98)
local GOLD = Color3.fromRGB(242, 184, 58)
local RED = Color3.fromRGB(216, 78, 64)

local MusicUIController = {}

local player = Players.LocalPlayer
local menuContext: InputContext
local placementContext: InputContext
local closeAction: InputAction

local backdrop: TextButton
local panel: Frame
local popScale: UIScale
local pctLabel: TextLabel
local sliderTrack: TextButton
local sliderFill: Frame
local sliderKnob: Frame
local muteBtn: TextButton

local isOpen = false
local dragging = false

local function addCorner(p: Instance, r: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = p
end

local function addStroke(p: Instance, t: number)
	local s = Instance.new("UIStroke")
	s.Thickness = t
	s.Color = STROKE
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = p
end

local function refreshVisual()
	local muted = AudioController.IsMusicMuted()
	local vol = if muted then 0 else AudioController.GetMusicVolume()
	local pct = math.floor(vol * 100 + 0.5)
	pctLabel.Text = ("%d%%"):format(pct)
	sliderFill.Size = UDim2.fromScale(vol, 1)
	sliderKnob.Position = UDim2.fromScale(vol, 0.5)
	if muted then
		muteBtn.Text = "Unmute"
		muteBtn.BackgroundColor3 = GREEN
		muteBtn.TextColor3 = Color3.new(1, 1, 1)
	else
		muteBtn.Text = "Mute"
		muteBtn.BackgroundColor3 = RED
		muteBtn.TextColor3 = Color3.new(1, 1, 1)
	end
end

local function refreshDock()
	local blocked = (menuContext.Enabled and not isOpen) or placementContext.Enabled
	ActionDock.Update("Music", {
		Visible = not blocked,
		Active = isOpen,
	})
end

local function applyPointerX(absX: number)
	local left = sliderTrack.AbsolutePosition.X
	local width = math.max(sliderTrack.AbsoluteSize.X, 1)
	local frac = math.clamp((absX - left) / width, 0, 1)
	AudioController.SetMusicVolume(frac)
	refreshVisual()
end

function MusicUIController:Close()
	if not isOpen then
		return
	end
	isOpen = false
	dragging = false
	menuContext.Enabled = false
	backdrop.Visible = false
	panel.Visible = false
	refreshDock()
end

function MusicUIController:Open()
	if isOpen or menuContext.Enabled or placementContext.Enabled then
		return
	end
	isOpen = true
	menuContext.Enabled = true
	refreshVisual()
	backdrop.Visible = true
	panel.Visible = true
	if GuiService.ReducedMotionEnabled then
		popScale.Scale = 1
	else
		popScale.Scale = 0.92
		UIAnim.Tween(popScale, 0.14, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	end
	refreshDock()
end

function MusicUIController:Toggle()
	if isOpen then
		self:Close()
	else
		self:Open()
	end
end

local function buildUI()
	local playerGui = player:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "MusicGui"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 6
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.Parent = playerGui

	backdrop = Instance.new("TextButton")
	backdrop.Position = UDim2.fromOffset(-40, -80)
	backdrop.Size = UDim2.new(1, 80, 1, 160)
	backdrop.BackgroundColor3 = Color3.fromRGB(24, 16, 10)
	backdrop.BackgroundTransparency = 0.55
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Visible = false
	backdrop.ZIndex = 20
	backdrop.Parent = gui
	backdrop.Activated:Connect(function()
		MusicUIController:Close()
	end)

	panel = Instance.new("Frame")
	panel.Name = "MusicPanel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(360, 176)
	panel.BackgroundColor3 = CREAM
	panel.BackgroundTransparency = 0.02
	panel.Visible = false
	panel.ZIndex = 22
	panel.Parent = gui
	addCorner(panel, 20)
	addStroke(panel, 3.0)

	popScale = Instance.new("UIScale")
	popScale.Scale = 1
	popScale.Parent = panel

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Position = UDim2.new(0.06, 0, 0, 14)
	title.Size = UDim2.new(0.52, 0, 0, 32)
	title.Font = Enum.Font.FredokaOne
	title.Text = "Music Volume"
	title.TextColor3 = TEXT_DARK
	title.TextScaled = true
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 23
	title.Parent = panel

	pctLabel = Instance.new("TextLabel")
	pctLabel.BackgroundTransparency = 1
	pctLabel.Position = UDim2.new(0.60, 0, 0, 14)
	pctLabel.Size = UDim2.new(0.22, 0, 0, 32)
	pctLabel.Font = Enum.Font.FredokaOne
	pctLabel.Text = "75%"
	pctLabel.TextColor3 = Color3.fromRGB(36, 158, 72)
	pctLabel.TextScaled = true
	pctLabel.TextXAlignment = Enum.TextXAlignment.Right
	pctLabel.ZIndex = 23
	pctLabel.Parent = panel

	local closeBtn = Instance.new("TextButton")
	closeBtn.AnchorPoint = Vector2.new(1, 0)
	closeBtn.Position = UDim2.new(0.95, 0, 0, 12)
	closeBtn.Size = UDim2.fromOffset(34, 34)
	closeBtn.BackgroundColor3 = RED
	closeBtn.Font = Enum.Font.FredokaOne
	closeBtn.Text = "X"
	closeBtn.TextColor3 = Color3.new(1, 1, 1)
	closeBtn.TextScaled = true
	closeBtn.ZIndex = 24
	closeBtn.Parent = panel
	addCorner(closeBtn, 11)
	addStroke(closeBtn, 2.0)
	closeBtn.Activated:Connect(function()
		MusicUIController:Close()
	end)

	-- Kaydırıcı çubuğu
	sliderTrack = Instance.new("TextButton")
	sliderTrack.Name = "SliderTrack"
	sliderTrack.Position = UDim2.new(0.07, 0, 0, 66)
	sliderTrack.Size = UDim2.new(0.86, 0, 0, 22)
	sliderTrack.BackgroundColor3 = TRACK_BG
	sliderTrack.Text = ""
	sliderTrack.AutoButtonColor = false
	sliderTrack.ZIndex = 23
	sliderTrack.Parent = panel
	addCorner(sliderTrack, 99)
	addStroke(sliderTrack, 2.0)

	sliderFill = Instance.new("Frame")
	sliderFill.Size = UDim2.fromScale(0.75, 1)
	sliderFill.BackgroundColor3 = GREEN
	sliderFill.BorderSizePixel = 0
	sliderFill.ZIndex = 24
	sliderFill.Parent = sliderTrack
	addCorner(sliderFill, 99)

	sliderKnob = Instance.new("Frame")
	sliderKnob.AnchorPoint = Vector2.new(0.5, 0.5)
	sliderKnob.Position = UDim2.fromScale(0.75, 0.5)
	sliderKnob.Size = UDim2.fromOffset(28, 28)
	sliderKnob.BackgroundColor3 = GOLD
	sliderKnob.ZIndex = 25
	sliderKnob.Parent = sliderTrack
	addCorner(sliderKnob, 99)
	addStroke(sliderKnob, 2.4)

	sliderTrack.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			applyPointerX(input.Position.X)
		end
	end)

	-- Alt satır: [-] [Mute/Unmute] [+]
	local minusBtn = Instance.new("TextButton")
	minusBtn.Position = UDim2.new(0.07, 0, 0, 112)
	minusBtn.Size = UDim2.new(0.22, 0, 0, 42)
	minusBtn.BackgroundColor3 = GOLD
	minusBtn.Font = Enum.Font.FredokaOne
	minusBtn.Text = "-"
	minusBtn.TextColor3 = TEXT_DARK
	minusBtn.TextScaled = true
	minusBtn.ZIndex = 23
	minusBtn.Parent = panel
	addCorner(minusBtn, 12)
	addStroke(minusBtn, 2.2)
	minusBtn.Activated:Connect(function()
		local cur = if AudioController.IsMusicMuted() then 0 else AudioController.GetMusicVolume()
		AudioController.SetMusicVolume(math.max(0, cur - 0.1))
		refreshVisual()
	end)

	muteBtn = Instance.new("TextButton")
	muteBtn.Position = UDim2.new(0.32, 0, 0, 112)
	muteBtn.Size = UDim2.new(0.36, 0, 0, 42)
	muteBtn.BackgroundColor3 = RED
	muteBtn.Font = Enum.Font.FredokaOne
	muteBtn.Text = "Mute"
	muteBtn.TextColor3 = Color3.new(1, 1, 1)
	muteBtn.TextScaled = true
	muteBtn.ZIndex = 23
	muteBtn.Parent = panel
	addCorner(muteBtn, 12)
	addStroke(muteBtn, 2.2)
	muteBtn.Activated:Connect(function()
		AudioController.ToggleMusic()
		refreshVisual()
	end)

	local plusBtn = Instance.new("TextButton")
	plusBtn.Position = UDim2.new(0.71, 0, 0, 112)
	plusBtn.Size = UDim2.new(0.22, 0, 0, 42)
	plusBtn.BackgroundColor3 = GOLD
	plusBtn.Font = Enum.Font.FredokaOne
	plusBtn.Text = "+"
	plusBtn.TextColor3 = TEXT_DARK
	plusBtn.TextScaled = true
	plusBtn.ZIndex = 23
	plusBtn.Parent = panel
	addCorner(plusBtn, 12)
	addStroke(plusBtn, 2.2)
	plusBtn.Activated:Connect(function()
		local cur = if AudioController.IsMusicMuted() then 0 else AudioController.GetMusicVolume()
		AudioController.SetMusicVolume(math.min(1, cur + 0.1))
		refreshVisual()
	end)
end

function MusicUIController:Init()
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext
	closeAction = menuContext:WaitForChild("Close") :: InputAction
	buildUI()
end

function MusicUIController:Start()
	ActionDock.Register({
		Id = "Music",
		Order = 8,
		Label = "Music",
		KeyDesktop = "N",
		Visible = true,
		OnActivate = function()
			MusicUIController:Toggle()
		end,
	})

	local openKey = (AudioConfig.Music and AudioConfig.Music.MuteKey) or Enum.KeyCode.N
	UserInputService.InputBegan:Connect(function(input, processed)
		if input.KeyCode ~= openKey then
			return
		end
		if UserInputService:GetFocusedTextBox() ~= nil then
			return
		end
		if isOpen then
			MusicUIController:Close()
		elseif not processed then
			MusicUIController:Open()
		end
	end)

	UserInputService.InputChanged:Connect(function(input)
		if not dragging or not isOpen then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			applyPointerX(input.Position.X)
		end
	end)

	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)

	closeAction.Pressed:Connect(function()
		MusicUIController:Close()
	end)
	GuiService.MenuOpened:Connect(function()
		MusicUIController:Close()
	end)
	menuContext:GetPropertyChangedSignal("Enabled"):Connect(refreshDock)
	placementContext:GetPropertyChangedSignal("Enabled"):Connect(refreshDock)
	refreshDock()
	refreshVisual()
end

return MusicUIController
