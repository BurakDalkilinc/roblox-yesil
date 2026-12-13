-- LobbyController (G30): çölden lobiye dönüş. HUD'daki "Lobby" düğmesi (veya Lobby aksiyonu: L / gamepad Select)
-- küçük bir onay paneli açar ("Go to the lobby?" Yes / No). Yes, ReturnToLobby remote'unu argümansız ateşler;
-- ışınlamayı ve kaydı sunucu yapar. Panel açıkken Menu InputContext açıktır (fare serbest, döküm tuşları yutulur).
-- Hata mesajları (NoLobby, TeleportFailed) Notify üzerinden HUDController toast'u olarak gelir.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local ActionDock = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ActionDock"))

local OPEN_TIME = 0.15

local LobbyController = {}

local player = Players.LocalPlayer
local returnRemote: RemoteEvent
local lobbyAction: InputAction
local menuContext: InputContext
local placementContext: InputContext
local closeAction: InputAction
local hudButton: TextButton?
local confirmGui: ScreenGui
local backdrop: GuiButton? = nil
local root: GuiObject
local yesButton: TextButton
local noButton: TextButton
local popScale: UIScale
local isOpen = false

local function refreshButton()
	-- Eski üst-sol LobbyButton gizlenir; eylem alt-sol ActionDock'ta görünür.
	if hudButton then
		hudButton.Visible = false
	end
	local blocked = menuContext.Enabled or placementContext.Enabled
	ActionDock.Update("Lobby", {
		Visible = not blocked,
	})
end

local function close()
	if not isOpen then
		return
	end
	isOpen = false
	menuContext.Enabled = false
	if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(confirmGui) then
		GuiService.SelectedObject = nil
	end
	confirmGui.Enabled = false
end

local function open()
	-- Başka bir menü (mağaza, yapı paneli) veya yerleştirme açıkken açılmaz
	if isOpen or menuContext.Enabled or placementContext.Enabled then
		return
	end
	isOpen = true
	menuContext.Enabled = true
	confirmGui.Enabled = true
	if GuiService.ReducedMotionEnabled then
		popScale.Scale = 1
	else
		popScale.Scale = 0.9
		UIAnim.Tween(popScale, OPEN_TIME, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	end
	local input = UserInputService.PreferredInput
	if input == Enum.PreferredInput.Gamepad or input == Enum.PreferredInput.MicroGamepad then
		task.spawn(function()
			RunService.PreRender:Wait()
			if isOpen then
				GuiService.SelectedObject = noButton
			end
		end)
	end
end

function LobbyController:Init()
	returnRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ReturnToLobby") :: RemoteEvent
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	lobbyAction = contexts:WaitForChild("Gameplay"):WaitForChild("Lobby") :: InputAction
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext
	closeAction = menuContext:WaitForChild("Close") :: InputAction
	local playerGui = player:WaitForChild("PlayerGui")
	hudButton = playerGui:WaitForChild("HUD"):FindFirstChild("LobbyButton") :: TextButton?
	confirmGui = playerGui:WaitForChild("LobbyConfirm") :: ScreenGui
	backdrop = confirmGui:FindFirstChild("Backdrop") :: GuiButton?
	root = confirmGui:WaitForChild("Root") :: GuiObject
	yesButton = root:WaitForChild("Yes") :: TextButton
	noButton = root:WaitForChild("No") :: TextButton
	popScale = root:WaitForChild("Pop") :: UIScale
	-- Gamepad odağını onay penceresi içinde tut
	root.SelectionGroup = true
	root.SelectionBehaviorUp = Enum.SelectionBehavior.Stop
	root.SelectionBehaviorDown = Enum.SelectionBehavior.Stop
	root.SelectionBehaviorLeft = Enum.SelectionBehavior.Stop
	root.SelectionBehaviorRight = Enum.SelectionBehavior.Stop
end

function LobbyController:Start()
	confirmGui.Enabled = false
	if hudButton then
		hudButton.Visible = false
		hudButton.Activated:Connect(open)
	end
	if backdrop then
		backdrop.Activated:Connect(close)
	end
	ActionDock.Register({
		Id = "Lobby",
		Order = 5,
		Label = "Lobby",
		KeyDesktop = "L",
		Visible = true,
		OnActivate = open,
	})
	lobbyAction.Pressed:Connect(function()
		if UserInputService:GetFocusedTextBox() then
			return
		end
		open()
	end)
	noButton.Activated:Connect(close)
	closeAction.Pressed:Connect(close)
	GuiService.MenuOpened:Connect(close)
	yesButton.Activated:Connect(function()
		if not isOpen then
			return
		end
		close()
		returnRemote:FireServer()
	end)
	refreshButton()
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refreshButton)
	menuContext:GetPropertyChangedSignal("Enabled"):Connect(refreshButton)
	placementContext:GetPropertyChangedSignal("Enabled"):Connect(refreshButton)
end

return LobbyController
