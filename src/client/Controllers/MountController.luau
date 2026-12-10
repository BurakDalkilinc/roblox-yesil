-- MountController (G21): "Camel" düğmesi (HUD, deve varsa görünür), Mount aksiyonu (C / gamepad X / dokunmatik düğme)
-- ve devenin hafif sallanması. Hiçbir değer hesaplanmaz: istek argümansızdır, sunucu binme/inmeyi belirler
-- ve hızı yazar (MountService). Bilgisayarda düğme üstünde tuş ipucu görünür (PreferredInput).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MountsConfig = require(Shared:WaitForChild("Config"):WaitForChild("MountsConfig"))

-- Görünüm sabitleri (denge değil)
local MODEL_TAG = "CamelMount"
local SWAY_DISTANCE = 120 -- stud; kameradan uzaktaki develer sallanmaz
local SWAY_ROLL = 0.045 -- radyan; yürürken yana sallanma
local SWAY_BOB = 0.12 -- stud; dikey zıplama
local SWAY_RATE = 7 -- hız birimi başına salınım frekansı çarpanı (rad/sn = speed * bu / 4)

local MountController = {}

local player = Players.LocalPlayer
local mountRequest: RemoteEvent
local mountAction: InputAction
local menuContext: InputContext
local placementContext: InputContext
local gui: ScreenGui? = nil
local button: TextButton? = nil

local swaying: { [Weld]: CFrame } = {} -- weld -> temel C0

local function level(): number
	return MountsConfig.ClampLevel("Camel", player:GetAttribute(MountsConfig.AttributeName("Camel")))
end

local function refreshButton()
	if not gui or not button then
		return
	end
	local blocked = menuContext.Enabled or placementContext.Enabled
	gui.Enabled = level() >= 1 and not blocked and UserInputService.PreferredInput == Enum.PreferredInput.Touch
	-- Bilgisayar ve gamepad'de de HUD düğmesi görünür (tıklanabilir), dokunmatikte zaten Pour'un yanında
	if level() >= 1 and not blocked then
		gui.Enabled = true
	end
	local mounted = player:GetAttribute("Mounted") == true
	local name = if mounted then "Get off" else "Camel"
	local input = UserInputService.PreferredInput
	if input == Enum.PreferredInput.KeyboardAndMouse then
		name ..= " [C]"
	elseif input == Enum.PreferredInput.Gamepad then
		name ..= " [X]"
	end
	button.Text = name
end

local function request()
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if level() < 1 then
		return
	end
	mountRequest:FireServer()
end

local function onModelAdded(model: Instance)
	local body = model:FindFirstChild("Body")
	local weld = body and body:FindFirstChild("RideWeld")
	if weld and weld:IsA("Weld") then
		swaying[weld] = weld.C0
	else
		-- Weld henüz gelmemiş olabilir (akış): gelince ekle
		model.ChildAdded:Once(function()
			task.defer(onModelAdded, model)
		end)
	end
end

local function sway(dt: number)
	local camera = workspace.CurrentCamera
	local t = os.clock()
	for weld, base in swaying do
		local body = weld.Part1
		local root = weld.Part0
		if not weld.Parent or not body or not root or not body:IsDescendantOf(workspace) then
			swaying[weld] = nil
		elseif not camera or (camera.CFrame.Position - root.Position).Magnitude <= SWAY_DISTANCE then
			local velocity = root.AssemblyLinearVelocity
			local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
			local k = math.clamp(speed / 16, 0, 1.5)
			local phase = t * (3 + speed / SWAY_RATE * 4)
			weld.C0 = base * CFrame.new(0, math.abs(math.sin(phase)) * SWAY_BOB * k, 0) * CFrame.Angles(0, 0, math.sin(phase) * SWAY_ROLL * k)
		end
	end
end

function MountController:Init()
	mountRequest = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("MountRequest") :: RemoteEvent
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	mountAction = contexts:WaitForChild("Gameplay"):WaitForChild("Mount") :: InputAction
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext
	local playerGui = player:WaitForChild("PlayerGui")
	gui = playerGui:WaitForChild("MountButton") :: ScreenGui
	button = (gui :: ScreenGui):WaitForChild("Button") :: TextButton
end

function MountController:Start()
	mountAction.Pressed:Connect(request)
	refreshButton()
	player:GetAttributeChangedSignal(MountsConfig.AttributeName("Camel")):Connect(refreshButton)
	player:GetAttributeChangedSignal("Mounted"):Connect(refreshButton)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refreshButton)
	menuContext:GetPropertyChangedSignal("Enabled"):Connect(refreshButton)
	placementContext:GetPropertyChangedSignal("Enabled"):Connect(refreshButton)

	for _, model in CollectionService:GetTagged(MODEL_TAG) do
		onModelAdded(model)
	end
	CollectionService:GetInstanceAddedSignal(MODEL_TAG):Connect(onModelAdded)
	RunService.RenderStepped:Connect(sway)
end

return MountController
