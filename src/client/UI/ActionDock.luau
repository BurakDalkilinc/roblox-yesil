--!strict
-- ActionDock: alt-sol eylem ve kısayol çubuğu (tıklanabilir + PreferredInput duyarlı).
-- Bilgisayar ve gamepad'de sol altta kompakt tuş rozetleriyle durur; dokunmatikte sol alt hareket
-- çubuğuyla ve sağ alt zıplama/dökme düğmeleriyle çakışmaması için kap panelinin üstüne ortalanır.
-- Menü veya yerleştirme modu açıkken otomatik gizlenir.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

export type EntrySpec = {
	Id: string,
	Order: number,
	Label: string,
	KeyDesktop: string?,
	KeyGamepad: string?,
	Visible: boolean?,
	Active: boolean?,
	OnActivate: () -> (),
}

export type EntryPatch = {
	Label: string?,
	Visible: boolean?,
	Active: boolean?,
}

type EntryState = {
	Spec: EntrySpec,
	Visible: boolean,
	Active: boolean,
	Hovered: boolean,
	Button: TextButton,
	Stroke: UIStroke,
	Keycap: Frame,
	KeyText: TextLabel,
	ActionLabel: TextLabel,
	ActiveTween: Tween?,
}

-- Sıcak çöl-vaha renk sabitleri (denge sayısı değildir)
local COLOR_BG_NORMAL = Color3.fromRGB(46, 33, 22)
local COLOR_BG_HOVER = Color3.fromRGB(64, 46, 31)
local COLOR_BG_ACTIVE = Color3.fromRGB(22, 138, 132)
local COLOR_BG_ACTIVE_HOVER = Color3.fromRGB(30, 158, 150)

local COLOR_STROKE_NORMAL = Color3.fromRGB(235, 194, 122)
local COLOR_STROKE_ACTIVE = Color3.fromRGB(122, 245, 234)

local COLOR_KEYCAP_BG = Color3.fromRGB(255, 232, 174)
local COLOR_KEYCAP_ACTIVE_BG = Color3.fromRGB(224, 255, 251)
local COLOR_KEYCAP_TEXT = Color3.fromRGB(78, 48, 22)
local COLOR_LABEL_TEXT = Color3.fromRGB(255, 249, 238)

local BG_ALPHA_NORMAL = 0.14
local BG_ALPHA_HOVER = 0.06
local BG_ALPHA_ACTIVE = 0.08

local DESKTOP_HEIGHT = 36
local TOUCH_HEIGHT = 38
local TWEEN_INFO = TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local FONT_BOLD = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)
local FONT_EXTRABOLD = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.ExtraBold)

local ActionDock = {}

local initialized = false
local dockFrame: Frame? = nil
local dockLayout: UIListLayout? = nil
local dockLimit: UISizeConstraint? = nil
local menuContext: InputContext? = nil
local placementContext: InputContext? = nil
local entries: { [string]: EntryState } = {}

local function isBlocked(): boolean
	return (menuContext ~= nil and menuContext.Enabled) or (placementContext ~= nil and placementContext.Enabled)
end

local function keyForInput(spec: EntrySpec, preferred: Enum.PreferredInput): string?
	if preferred == Enum.PreferredInput.KeyboardAndMouse then
		return spec.KeyDesktop
	elseif preferred == Enum.PreferredInput.Gamepad or preferred == Enum.PreferredInput.MicroGamepad then
		return spec.KeyGamepad
	end
	return nil
end

local function applyPillVisual(state: EntryState, instant: boolean)
	local targetBg: Color3
	local targetAlpha: number
	if state.Active then
		targetBg = if state.Hovered then COLOR_BG_ACTIVE_HOVER else COLOR_BG_ACTIVE
		targetAlpha = if state.Hovered then 0.03 else BG_ALPHA_ACTIVE
	else
		targetBg = if state.Hovered then COLOR_BG_HOVER else COLOR_BG_NORMAL
		targetAlpha = if state.Hovered then BG_ALPHA_HOVER else BG_ALPHA_NORMAL
	end

	state.Stroke.Color = if state.Active then COLOR_STROKE_ACTIVE else COLOR_STROKE_NORMAL
	state.Stroke.Transparency = if state.Active then 0.12 elseif state.Hovered then 0.22 else 0.45
	state.Keycap.BackgroundColor3 = if state.Active then COLOR_KEYCAP_ACTIVE_BG else COLOR_KEYCAP_BG

	if state.ActiveTween then
		state.ActiveTween:Cancel()
		state.ActiveTween = nil
	end
	if instant or GuiService.ReducedMotionEnabled then
		state.Button.BackgroundColor3 = targetBg
		state.Button.BackgroundTransparency = targetAlpha
	else
		local tw = TweenService:Create(state.Button, TWEEN_INFO, {
			BackgroundColor3 = targetBg,
			BackgroundTransparency = targetAlpha,
		})
		state.ActiveTween = tw
		tw:Play()
	end
end

local function refreshLayout()
	local frame = dockFrame
	local layout = dockLayout
	if not frame or not layout then
		return
	end

	local preferred = UserInputService.PreferredInput
	local isTouch = preferred == Enum.PreferredInput.Touch
	local camera = workspace.CurrentCamera
	local vpX = if camera then camera.ViewportSize.X else 1280

	local anyVisible = false
	local pillHeight = if isTouch then TOUCH_HEIGHT else DESKTOP_HEIGHT

	for _, state in entries do
		state.Button.Visible = state.Visible
		state.Button.Size = UDim2.fromOffset(0, pillHeight)
		local key = keyForInput(state.Spec, preferred)
		state.Keycap.Visible = key ~= nil and key ~= ""
		if key then
			state.KeyText.Text = key
		end
		if state.Visible then
			anyVisible = true
		end
	end

	if isTouch then
		-- Dokunmatik: sol alt hareket çubuğundan ve sağ alt zıplama/dökme düğmelerinden tamamen uzak.
		local maxW = math.max(240, math.floor(vpX - 32))
		frame.AnchorPoint = Vector2.new(0.5, 1)
		frame.Position = UDim2.new(0.5, 0, 1, -92)
		frame.Size = UDim2.fromOffset(maxW, 0)
		layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
		layout.Padding = UDim.new(0, 6)
		layout.Wraps = true
		if dockLimit then
			dockLimit.MaxSize = Vector2.new(maxW, 140)
		end
	else
		-- Bilgisayar / Gamepad: sol altta kompakt, okunaklı kısayol çubuğu (dar pencerede kap paneline çarpmadan yukarı sarar).
		local maxW = math.max(200, math.floor(vpX * 0.5 - 186))
		frame.AnchorPoint = Vector2.new(0, 1)
		frame.Position = UDim2.new(0, 16, 1, -14)
		frame.Size = UDim2.fromOffset(maxW, 0)
		layout.HorizontalAlignment = Enum.HorizontalAlignment.Left
		layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
		layout.Padding = UDim.new(0, 8)
		layout.Wraps = true
		if dockLimit then
			dockLimit.MaxSize = Vector2.new(maxW, 140)
		end
	end

	frame.Visible = anyVisible and not isBlocked()
end

local function ensureInit()
	if initialized then
		return
	end
	initialized = true

	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")
	local hud = playerGui:WaitForChild("HUD") :: ScreenGui
	hud.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets

	local existing = hud:FindFirstChild("ActionDock")
	local frame: Frame
	if existing and existing:IsA("Frame") then
		frame = existing
	else
		frame = Instance.new("Frame")
		frame.Name = "ActionDock"
		frame.BackgroundTransparency = 1
		frame.BorderSizePixel = 0
		frame.Active = false
		frame.Size = UDim2.fromOffset(480, 0)
		frame.AutomaticSize = Enum.AutomaticSize.Y
		frame.ZIndex = 4
		frame.Parent = hud
	end
	frame.BackgroundTransparency = 1
	frame.Active = false
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.ClipsDescendants = false

	local existingLayout = frame:FindFirstChildOfClass("UIListLayout")
	local layout: UIListLayout
	if existingLayout then
		layout = existingLayout
	else
		layout = Instance.new("UIListLayout")
		layout.Name = "Layout"
		layout.Parent = frame
	end
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)

	local existingLimit = frame:FindFirstChildOfClass("UISizeConstraint")
	local limit: UISizeConstraint
	if existingLimit then
		limit = existingLimit
	else
		limit = Instance.new("UISizeConstraint")
		limit.Name = "Limit"
		limit.Parent = frame
	end
	limit.MinSize = Vector2.new(0, 0)
	limit.MaxSize = Vector2.new(600, 140)

	dockFrame = frame
	dockLayout = layout
	dockLimit = limit

	local contexts = ReplicatedStorage:FindFirstChild("InputContexts")
	if contexts then
		local m = contexts:FindFirstChild("Menu")
		if m and m:IsA("InputContext") then
			menuContext = m
			m:GetPropertyChangedSignal("Enabled"):Connect(refreshLayout)
		end
		local p = contexts:FindFirstChild("Placement")
		if p and p:IsA("InputContext") then
			placementContext = p
			p:GetPropertyChangedSignal("Enabled"):Connect(refreshLayout)
		end
	end

	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refreshLayout)
	local function bindCamera(cam: Camera?)
		if cam then
			cam:GetPropertyChangedSignal("ViewportSize"):Connect(refreshLayout)
		end
	end
	bindCamera(workspace.CurrentCamera)
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		bindCamera(workspace.CurrentCamera)
		refreshLayout()
	end)
end

local function buildPill(spec: EntrySpec): EntryState
	local parent = dockFrame :: Frame

	-- Aynı adla önceden kalmış şablon varsa temizle
	local old = parent:FindFirstChild("Action_" .. spec.Id)
	if old then
		old:Destroy()
	end

	local button = Instance.new("TextButton")
	button.Name = "Action_" .. spec.Id
	button.Text = ""
	button.LayoutOrder = spec.Order
	button.AutoButtonColor = false
	button.BorderSizePixel = 0
	button.BackgroundColor3 = COLOR_BG_NORMAL
	button.BackgroundTransparency = BG_ALPHA_NORMAL
	button.AutomaticSize = Enum.AutomaticSize.X
	button.Size = UDim2.fromOffset(0, DESKTOP_HEIGHT)
	button.Active = true
	button.Selectable = false

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = button

	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Thickness = 1.5
	stroke.Color = COLOR_STROKE_NORMAL
	stroke.Transparency = 0.45
	stroke.Parent = button

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 11)
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingBottom = UDim.new(0, 4)
	pad.Parent = button

	local innerLayout = Instance.new("UIListLayout")
	innerLayout.FillDirection = Enum.FillDirection.Horizontal
	innerLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	innerLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	innerLayout.SortOrder = Enum.SortOrder.LayoutOrder
	innerLayout.Padding = UDim.new(0, 7)
	innerLayout.Parent = button

	local keycap = Instance.new("Frame")
	keycap.Name = "Keycap"
	keycap.LayoutOrder = 1
	keycap.BackgroundColor3 = COLOR_KEYCAP_BG
	keycap.BorderSizePixel = 0
	keycap.AutomaticSize = Enum.AutomaticSize.X
	keycap.Size = UDim2.fromOffset(22, 22)
	keycap.Parent = button

	local keyLimit = Instance.new("UISizeConstraint")
	keyLimit.MinSize = Vector2.new(22, 22)
	keyLimit.Parent = keycap

	local keyCorner = Instance.new("UICorner")
	keyCorner.CornerRadius = UDim.new(0, 6)
	keyCorner.Parent = keycap

	local keyPad = Instance.new("UIPadding")
	keyPad.PaddingLeft = UDim.new(0, 5)
	keyPad.PaddingRight = UDim.new(0, 5)
	keyPad.Parent = keycap

	local keyText = Instance.new("TextLabel")
	keyText.Name = "KeyText"
	keyText.BackgroundTransparency = 1
	keyText.BorderSizePixel = 0
	keyText.AutomaticSize = Enum.AutomaticSize.X
	keyText.Size = UDim2.fromScale(0, 1)
	keyText.FontFace = FONT_EXTRABOLD
	keyText.TextSize = 12
	keyText.TextColor3 = COLOR_KEYCAP_TEXT
	keyText.Text = spec.KeyDesktop or ""
	keyText.TextXAlignment = Enum.TextXAlignment.Center
	keyText.TextYAlignment = Enum.TextYAlignment.Center
	keyText.Parent = keycap

	local actionLabel = Instance.new("TextLabel")
	actionLabel.Name = "ActionLabel"
	actionLabel.LayoutOrder = 2
	actionLabel.BackgroundTransparency = 1
	actionLabel.BorderSizePixel = 0
	actionLabel.AutomaticSize = Enum.AutomaticSize.X
	actionLabel.Size = UDim2.fromScale(0, 1)
	actionLabel.FontFace = FONT_BOLD
	actionLabel.TextSize = 14
	actionLabel.TextColor3 = COLOR_LABEL_TEXT
	actionLabel.Text = spec.Label
	actionLabel.TextXAlignment = Enum.TextXAlignment.Left
	actionLabel.TextYAlignment = Enum.TextYAlignment.Center
	actionLabel.Parent = button

	button.Parent = parent

	local state: EntryState = {
		Spec = spec,
		Visible = if spec.Visible ~= nil then spec.Visible else true,
		Active = spec.Active == true,
		Hovered = false,
		Button = button,
		Stroke = stroke,
		Keycap = keycap,
		KeyText = keyText,
		ActionLabel = actionLabel,
		ActiveTween = nil,
	}

	button.Activated:Connect(function()
		if isBlocked() or not state.Visible then
			return
		end
		local controllers = script.Parent and script.Parent.Parent and script.Parent.Parent:FindFirstChild("Controllers")
		local audioMod = controllers and controllers:FindFirstChild("AudioController")
		if audioMod then
			local ok, audio = pcall(require, audioMod)
			if ok and audio and audio.PlayClick then
				audio.PlayClick()
			end
		end
		spec.OnActivate()
	end)

	button.MouseEnter:Connect(function()
		state.Hovered = true
		applyPillVisual(state, false)
	end)

	button.MouseLeave:Connect(function()
		state.Hovered = false
		applyPillVisual(state, false)
	end)

	applyPillVisual(state, true)
	return state
end

function ActionDock.Register(spec: EntrySpec)
	ensureInit()
	local state = buildPill(spec)
	entries[spec.Id] = state
	refreshLayout()
end

function ActionDock.Update(id: string, patch: EntryPatch)
	local state = entries[id]
	if not state then
		return
	end
	if patch.Label ~= nil then
		state.ActionLabel.Text = patch.Label
	end
	if patch.Visible ~= nil then
		state.Visible = patch.Visible
	end
	if patch.Active ~= nil and state.Active ~= patch.Active then
		state.Active = patch.Active
		applyPillVisual(state, false)
	end
	refreshLayout()
end

return ActionDock
