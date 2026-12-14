-- CodeController: hediye kodu kullanma penceresi + tek tıkla Favori / Bildirim destek butonları.
-- ActionDock'tan "Codes" düğmesiyle açılır. Destek butonlarının hiçbir ödül şartı yoktur (%100 Roblox uyumlu).

local AvatarEditorService = game:GetService("AvatarEditorService")
local ExperienceNotificationService = game:GetService("ExperienceNotificationService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LobbyConfig = require(Shared:WaitForChild("Config"):WaitForChild("LobbyConfig"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))

local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local ActionDock = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ActionDock"))
local HUDController = require(script.Parent:WaitForChild("HUDController"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))

local CREAM = Color3.fromRGB(250, 238, 202)
local CARD_BG = Color3.fromRGB(245, 228, 178)
local INPUT_BG = Color3.fromRGB(255, 250, 236)
local STROKE = Color3.fromRGB(78, 50, 32)
local TEXT_DARK = Color3.fromRGB(62, 38, 22)
local TEXT_MUTED = Color3.fromRGB(112, 78, 48)
local GREEN = Color3.fromRGB(62, 188, 98)
local GOLD = Color3.fromRGB(242, 184, 58)
local TURQ = Color3.fromRGB(36, 175, 186)
local RED = Color3.fromRGB(216, 78, 64)

local CodeController = {}

local player = Players.LocalPlayer
local redeemRemote: RemoteFunction
local menuContext: InputContext
local placementContext: InputContext
local closeAction: InputAction

local backdrop: TextButton
local panel: Frame
local popScale: UIScale
local codeInput: TextBox
local redeemBtn: TextButton
local notifyBtn: TextButton
local statusLbl: TextLabel

local isOpen = false
local busy = false

local function addCorner(parent: Instance, r: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = parent
end

local function addStroke(parent: Instance, thick: number)
	local s = Instance.new("UIStroke")
	s.Thickness = thick
	s.Color = STROKE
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

local function refreshDock()
	local blocked = (menuContext.Enabled and not isOpen) or placementContext.Enabled
	ActionDock.Update("Codes", {
		Visible = not blocked,
		Active = isOpen,
	})
end

function CodeController:Close()
	if not isOpen then
		return
	end
	isOpen = false
	menuContext.Enabled = false
	backdrop.Visible = false
	panel.Visible = false
	refreshDock()
end

function CodeController:Open()
	if isOpen or menuContext.Enabled or placementContext.Enabled then
		return
	end
	isOpen = true
	menuContext.Enabled = true
	statusLbl.Text = ""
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

local function submitCode()
	if busy then
		return
	end
	local raw = codeInput.Text
	if #raw == 0 then
		return
	end
	busy = true
	redeemBtn.Text = "..."
	local ok, result = pcall(function()
		return redeemRemote:InvokeServer(raw)
	end)
	busy = false
	redeemBtn.Text = "Redeem"

	if ok and type(result) == "table" and result.Ok == true then
		codeInput.Text = ""
		local reward = tonumber(result.Reward) or 0
		statusLbl.TextColor3 = Color3.fromRGB(36, 158, 72)
		statusLbl.Text = "+" .. Format.Number(reward) .. " Leaves!"
		HUDController:Toast("CodeRedeemed")
		AudioController.Purchase()
	else
		local err = if ok and type(result) == "table" then tostring(result.Error) else "CodeInvalid"
		statusLbl.TextColor3 = RED
		if err == "CodeUsed" then
			statusLbl.Text = "Already used"
		elseif err == "Busy" then
			statusLbl.Text = "Please wait"
		else
			statusLbl.Text = "Invalid code"
		end
		HUDController:Toast(err)
	end
end

local function buildUI()
	local playerGui = player:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "CodesGui"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 6
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.Parent = playerGui

	backdrop = Instance.new("TextButton")
	backdrop.Position = UDim2.fromOffset(-40, -80)
	backdrop.Size = UDim2.new(1, 80, 1, 160)
	backdrop.BackgroundColor3 = Color3.fromRGB(24, 16, 10)
	backdrop.BackgroundTransparency = 0.45
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Visible = false
	backdrop.ZIndex = 20
	backdrop.Parent = gui
	backdrop.Activated:Connect(function()
		CodeController:Close()
	end)

	panel = Instance.new("Frame")
	panel.Name = "CodesPanel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(420, 310)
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
	title.Position = UDim2.new(0.05, 0, 0, 12)
	title.Size = UDim2.new(0.75, 0, 0, 34)
	title.Font = Enum.Font.FredokaOne
	title.Text = "Gift Codes"
	title.TextColor3 = TEXT_DARK
	title.TextScaled = true
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 23
	title.Parent = panel

	local closeBtn = Instance.new("TextButton")
	closeBtn.AnchorPoint = Vector2.new(1, 0)
	closeBtn.Position = UDim2.new(0.96, 0, 0, 10)
	closeBtn.Size = UDim2.fromOffset(36, 36)
	closeBtn.BackgroundColor3 = RED
	closeBtn.Font = Enum.Font.FredokaOne
	closeBtn.Text = "X"
	closeBtn.TextColor3 = Color3.new(1, 1, 1)
	closeBtn.TextScaled = true
	closeBtn.ZIndex = 24
	closeBtn.Parent = panel
	addCorner(closeBtn, 12)
	addStroke(closeBtn, 2.2)
	closeBtn.Activated:Connect(function()
		CodeController:Close()
	end)

	local sub = Instance.new("TextLabel")
	sub.BackgroundTransparency = 1
	sub.Position = UDim2.new(0.05, 0, 0, 48)
	sub.Size = UDim2.new(0.90, 0, 0, 20)
	sub.Font = Enum.Font.GothamBold
	sub.Text = "Check game description for new milestone codes!"
	sub.TextColor3 = TEXT_MUTED
	sub.TextScaled = true
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.ZIndex = 23
	sub.Parent = panel

	codeInput = Instance.new("TextBox")
	codeInput.Position = UDim2.new(0.05, 0, 0, 78)
	codeInput.Size = UDim2.new(0.58, 0, 0, 44)
	codeInput.BackgroundColor3 = INPUT_BG
	codeInput.Font = Enum.Font.FredokaOne
	codeInput.PlaceholderText = "Enter code..."
	codeInput.PlaceholderColor3 = Color3.fromRGB(165, 138, 106)
	codeInput.Text = ""
	codeInput.TextColor3 = TEXT_DARK
	codeInput.TextScaled = true
	codeInput.ClearTextOnFocus = false
	codeInput.ZIndex = 23
	codeInput.Parent = panel
	addCorner(codeInput, 12)
	addStroke(codeInput, 2.2)
	addPad(codeInput, 10, 4)
	codeInput.FocusLost:Connect(function(enterPressed)
		if enterPressed then
			submitCode()
		end
	end)

	redeemBtn = Instance.new("TextButton")
	redeemBtn.Position = UDim2.new(0.66, 0, 0, 78)
	redeemBtn.Size = UDim2.new(0.29, 0, 0, 44)
	redeemBtn.BackgroundColor3 = GREEN
	redeemBtn.Font = Enum.Font.FredokaOne
	redeemBtn.Text = "Redeem"
	redeemBtn.TextColor3 = Color3.new(1, 1, 1)
	redeemBtn.TextScaled = true
	redeemBtn.ZIndex = 23
	redeemBtn.Parent = panel
	addCorner(redeemBtn, 12)
	addStroke(redeemBtn, 2.2)
	addPad(redeemBtn, 8, 4)
	redeemBtn.Activated:Connect(submitCode)

	statusLbl = Instance.new("TextLabel")
	statusLbl.BackgroundTransparency = 1
	statusLbl.Position = UDim2.new(0.05, 0, 0, 126)
	statusLbl.Size = UDim2.new(0.90, 0, 0, 22)
	statusLbl.Font = Enum.Font.FredokaOne
	statusLbl.Text = ""
	statusLbl.TextColor3 = GREEN
	statusLbl.TextScaled = true
	statusLbl.TextXAlignment = Enum.TextXAlignment.Left
	statusLbl.ZIndex = 23
	statusLbl.Parent = panel

	-- Alt kart: topluluk desteği (ödül şartı olmadan tek tıkla Favori & Bildirim)
	local supportCard = Instance.new("Frame")
	supportCard.Position = UDim2.new(0.05, 0, 0, 158)
	supportCard.Size = UDim2.new(0.90, 0, 0, 134)
	supportCard.BackgroundColor3 = CARD_BG
	supportCard.ZIndex = 23
	supportCard.Parent = panel
	addCorner(supportCard, 14)
	addStroke(supportCard, 2.0)

	local supTitle = Instance.new("TextLabel")
	supTitle.BackgroundTransparency = 1
	supTitle.Position = UDim2.new(0.05, 0, 0, 10)
	supTitle.Size = UDim2.new(0.90, 0, 0, 26)
	supTitle.Font = Enum.Font.FredokaOne
	supTitle.Text = "Enjoying Green the Desert?"
	supTitle.TextColor3 = TEXT_DARK
	supTitle.TextScaled = true
	supTitle.ZIndex = 24
	supTitle.Parent = supportCard

	local supSub = Instance.new("TextLabel")
	supSub.BackgroundTransparency = 1
	supSub.Position = UDim2.new(0.05, 0, 0, 38)
	supSub.Size = UDim2.new(0.90, 0, 0, 22)
	supSub.Font = Enum.Font.GothamBold
	supSub.Text = "Favorite and follow for update alerts!"
	supSub.TextColor3 = TEXT_MUTED
	supSub.TextScaled = true
	supSub.ZIndex = 24
	supSub.Parent = supportCard

	local favBtn = Instance.new("TextButton")
	favBtn.Position = UDim2.new(0.05, 0, 0, 74)
	favBtn.Size = UDim2.new(0.43, 0, 0, 44)
	favBtn.BackgroundColor3 = GOLD
	favBtn.Font = Enum.Font.FredokaOne
	favBtn.Text = "Favorite"
	favBtn.TextColor3 = TEXT_DARK
	favBtn.TextScaled = true
	favBtn.ZIndex = 24
	favBtn.Parent = supportCard
	addCorner(favBtn, 12)
	addStroke(favBtn, 2.2)
	addPad(favBtn, 8, 4)
	favBtn.Activated:Connect(function()
		local targetPlace = if LobbyConfig.LobbyPlaceId ~= 0 then LobbyConfig.LobbyPlaceId else game.PlaceId
		if targetPlace == 0 then
			HUDController:Toast("NoLobby")
			return
		end
		pcall(function()
			AvatarEditorService:PromptSetFavorite(targetPlace, Enum.AvatarItemType.Asset, true)
		end)
	end)

	notifyBtn = Instance.new("TextButton")
	notifyBtn.Position = UDim2.new(0.52, 0, 0, 74)
	notifyBtn.Size = UDim2.new(0.43, 0, 0, 44)
	notifyBtn.BackgroundColor3 = TURQ
	notifyBtn.Font = Enum.Font.FredokaOne
	notifyBtn.Text = "Notify Me"
	notifyBtn.TextColor3 = Color3.new(1, 1, 1)
	notifyBtn.TextScaled = true
	notifyBtn.ZIndex = 24
	notifyBtn.Parent = supportCard
	addCorner(notifyBtn, 12)
	addStroke(notifyBtn, 2.2)
	addPad(notifyBtn, 8, 4)
	notifyBtn.Activated:Connect(function()
		task.spawn(function()
			local okCan, canPrompt = pcall(function()
				return ExperienceNotificationService:CanPromptOptInAsync()
			end)
			if not okCan then
				HUDController:Toast("NotifyUnavailable")
				return
			end
			if not canPrompt then
				HUDController:Toast("NotifyAlready")
				return
			end
			pcall(function()
				ExperienceNotificationService:PromptOptIn()
			end)
		end)
	end)
end

function CodeController:Init()
	redeemRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("RedeemCode") :: RemoteFunction
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext
	closeAction = menuContext:WaitForChild("Close") :: InputAction
	buildUI()
end

function CodeController:Start()
	ActionDock.Register({
		Id = "Codes",
		Order = 7,
		Label = "Codes",
		Visible = true,
		OnActivate = function()
			if isOpen then
				CodeController:Close()
			else
				CodeController:Open()
			end
		end,
	})
	closeAction.Pressed:Connect(function()
		CodeController:Close()
	end)
	GuiService.MenuOpened:Connect(function()
		CodeController:Close()
	end)
	menuContext:GetPropertyChangedSignal("Enabled"):Connect(refreshDock)
	placementContext:GetPropertyChangedSignal("Enabled"):Connect(refreshDock)
	refreshDock()
end

return CodeController
