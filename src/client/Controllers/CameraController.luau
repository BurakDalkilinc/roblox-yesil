-- CameraController (G28): oyun hep birinci şahıs (StarterPlayer.CameraMode = LockFirstPerson, Studio ayarı).
--   * Menü (Menu InputContext) veya yerleştirme (Placement) açıkken fare serbest kalır: Crosshair/CursorRelease
--     görünmez bir Modal düğmedir (GuiButton.Modal görünürken fare kilitlenmez). Nişangâh (Crosshair/Dot) gizlenir.
--   * G32: fare kilitliyken Roblox'un fare imleci gizlenir (UserInputService.MouseIconEnabled = false), ortada
--     sadece nişangâh noktası kalır. Menü veya yerleştirme açıkken imleç tekrar görünür.
--   * Yerleştirme açılınca kamera kısa bir geçişle oyuncunun üstüne, aşağı bakan açıya çıkar ve oyuncuyu izler
--     (oyuncu yürüyebilir). Tekerlek / iki parmak sınırlı yakınlaştırır. Mod kapanınca birinci şahsa döner.
--   * Devedeyken (Mounted) Humanoid.CameraOffset biraz yukarı ve geri alınır: devenin başı ve boynu önde görünür.
-- Telefonda sürükleyerek bakma ve gamepad'de sağ çubukla bakma Roblox'un varsayılan kamera modülünden gelir.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ActionDock = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ActionDock"))
local CFG = GameConfig.Camera

local BIND_NAME = "G28OverheadCamera"

local CameraController = {}

local player = Players.LocalPlayer
local gameplayContext: InputContext
local menuContext: InputContext
local placementContext: InputContext
local crosshair: ScreenGui
local dot: GuiObject
local cursorRelease: GuiButton
local chatInputBar: ChatInputBarConfiguration?
local chatWindow: ChatWindowConfiguration?

local overhead = false
local returning = false
local chatFocused = false
local altHeld = false
local blendStart = 0
local blendFrom = CFrame.identity
local yawDir = Vector3.new(0, 0, -1) -- kuşbakışında kameranın baktığı yatay yön (girişte sabitlenir)
local zoom = 1

local function getRoot(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function getHead(): BasePart?
	local character = player.Character
	local head = character and character:FindFirstChild("Head")
	return if head and head:IsA("BasePart") then head else nil
end

local function ease(a: number): number
	a = math.clamp(a, 0, 1)
	return a * a * (3 - 2 * a)
end

local function overheadTarget(root: BasePart): CFrame
	local focus = root.Position
	local pos = focus + Vector3.new(0, CFG.PlacementHeight * zoom, 0) - yawDir * (CFG.PlacementBack * zoom)
	return CFrame.lookAt(pos, focus)
end

-- Birinci şahıs dönüş hedefi: baş + CameraOffset, aynı yatay yöne düz bakış.
local function firstPersonTarget(): CFrame?
	local head = getHead()
	if not head then
		return nil
	end
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	local offset = if humanoid then humanoid.CameraOffset else Vector3.zero
	local root = getRoot()
	local base = if root then root.CFrame else head.CFrame
	local pos = head.Position + base:VectorToWorldSpace(offset)
	return CFrame.lookAt(pos, pos + yawDir)
end

-- Kuşbakışında karakter görünür olsun. Varsayılan saydamlık denetleyicisi Scriptable kamerada güncellenmez,
-- bu yüzden LocalTransparencyModifier burada 0 yapılır ve dönüşte eski değerine geri yazılır.
local savedTransparency: { [BasePart]: number } = {}

local function showCharacter()
	local character = player.Character
	if not character then
		return
	end
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") and d.LocalTransparencyModifier ~= 0 then
			if savedTransparency[d] == nil then
				savedTransparency[d] = d.LocalTransparencyModifier
			end
			d.LocalTransparencyModifier = 0
		end
	end
end

local function restoreCharacter()
	for part, value in savedTransparency do
		if part.Parent then
			part.LocalTransparencyModifier = value
		end
	end
	table.clear(savedTransparency)
end

local function finishReturn()
	RunService:UnbindFromRenderStep(BIND_NAME)
	returning = false
	restoreCharacter()
	local camera = workspace.CurrentCamera
	camera.CameraType = Enum.CameraType.Custom
	player.CameraMode = Enum.CameraMode.LockFirstPerson
end

local function stepCamera()
	local camera = workspace.CurrentCamera
	local root = getRoot()
	local t = ease((os.clock() - blendStart) / CFG.TweenTime)
	if overhead then
		if not root then
			return
		end
		local target = overheadTarget(root)
		camera.CFrame = blendFrom:Lerp(target, t)
		camera.Focus = root.CFrame
		showCharacter()
	elseif returning then
		local target = firstPersonTarget()
		if not target or t >= 1 then
			if target then
				camera.CFrame = target
			end
			finishReturn()
			return
		end
		camera.CFrame = blendFrom:Lerp(target, t)
		camera.Focus = target
	end
end

local function enterOverhead()
	if overhead then
		return
	end
	local camera = workspace.CurrentCamera
	local look = camera.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if not returning then
		yawDir = if flat.Magnitude > 1e-3 then flat.Unit else Vector3.new(0, 0, -1)
	end
	overhead = true
	returning = false
	zoom = 1
	blendFrom = camera.CFrame
	blendStart = os.clock()
	player.CameraMode = Enum.CameraMode.Classic
	camera.CameraType = Enum.CameraType.Scriptable
	RunService:UnbindFromRenderStep(BIND_NAME)
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 1, stepCamera)
end

local function exitOverhead()
	if not overhead then
		return
	end
	overhead = false
	local camera = workspace.CurrentCamera
	if not getHead() then
		RunService:UnbindFromRenderStep(BIND_NAME)
		restoreCharacter()
		camera.CameraType = Enum.CameraType.Custom
		player.CameraMode = Enum.CameraMode.LockFirstPerson
		return
	end
	returning = true
	blendFrom = camera.CFrame
	blendStart = os.clock()
end

local function isChatOpen(): boolean
	if UserInputService:GetFocusedTextBox() ~= nil then
		return true
	end
	if chatInputBar then
		local ok, focused = pcall(function()
			return chatInputBar.IsFocused
		end)
		if ok and focused == true then
			return true
		end
	end
	return false
end

local function refresh()
	local menuOpen = menuContext.Enabled
	local placing = placementContext.Enabled
	local freeCursor = menuOpen or placing or chatFocused or altHeld
	dot.Visible = not freeCursor
	-- Modal düğme görünürken fare kilitlenmez (menü, yerleştirme, sohbet veya Alt basılıyken imleç serbest)
	cursorRelease.Visible = freeCursor
	UserInputService.MouseIconEnabled = freeCursor
	-- Sohbette yazı yazarken oyun kısayolları (E, L, H, G, J, Tab) tetiklenmesin
	if gameplayContext then
		gameplayContext.Enabled = not chatFocused
	end
	local isTouch = UserInputService.PreferredInput == Enum.PreferredInput.Touch
	ActionDock.Update("Chat", {
		Visible = not menuOpen and not placing and not isTouch,
	})
	if placing then
		enterOverhead()
	else
		exitOverhead()
	end
end

local function syncChatFocus()
	local focused = isChatOpen()
	if focused ~= chatFocused then
		chatFocused = focused
		refresh()
	end
end

-- Devedeyken kamera biraz yukarı ve geri: devenin başı ve boynu ekranın alt ortasında görünür.
local function applyMountOffset()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.CameraOffset = if player:GetAttribute("Mounted") == true then CFG.MountOffset else Vector3.zero
	end
end

-- Deve modeli (CamelMount) karakterin içinde olduğu için varsayılan saydamlık denetleyicisi onu birinci şahısta
-- karakterle birlikte gizler. Devenin parçaları her karede (kameradan sonra) görünür tutulur. 10 parça, ucuz.
local camelParts: { BasePart } = {}
local camelCached: Instance? = nil
local function keepMountVisible()
	if player:GetAttribute("Mounted") ~= true then
		camelCached = nil
		return
	end
	local character = player.Character
	local camel = character and character:FindFirstChild("CamelMount")
	if not camel then
		return
	end
	if camel ~= camelCached then
		-- parça listesi bir kez çıkarılır (model akışla geç gelirse sayı değişince yenilenir)
		camelCached = camel
		table.clear(camelParts)
		for _, d in camel:GetDescendants() do
			if d:IsA("BasePart") then
				table.insert(camelParts, d)
			end
		end
		camel.DescendantAdded:Once(function()
			camelCached = nil
		end)
	end
	for _, d in camelParts do
		if d.LocalTransparencyModifier ~= 0 then
			d.LocalTransparencyModifier = 0
		end
	end
end

-- Kuşbakışında tekerlek / iki parmakla sınırlı yakınlaştırma.
local function onPointerAction(wheel: number, _pan: Vector2, pinch: number, processed: boolean)
	if not overhead or processed then
		return
	end
	local delta = -wheel + -pinch
	if delta == 0 then
		return
	end
	local z = CFG.PlacementZoom
	zoom = math.clamp(zoom + math.sign(delta) * z.Step, z.Min, z.Max)
end

function CameraController:IsOverhead(): boolean
	return overhead or returning
end

function CameraController:Init()
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	gameplayContext = contexts:WaitForChild("Gameplay") :: InputContext
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext
	crosshair = player:WaitForChild("PlayerGui"):WaitForChild("Crosshair") :: ScreenGui
	dot = crosshair:WaitForChild("Dot") :: GuiObject
	cursorRelease = crosshair:WaitForChild("CursorRelease") :: GuiButton
	chatInputBar = TextChatService:FindFirstChildOfClass("ChatInputBarConfiguration")
	chatWindow = TextChatService:FindFirstChildOfClass("ChatWindowConfiguration")
end

function CameraController:Start()
	player.CameraMode = Enum.CameraMode.LockFirstPerson
	menuContext:GetPropertyChangedSignal("Enabled"):Connect(refresh)
	placementContext:GetPropertyChangedSignal("Enabled"):Connect(refresh)
	UserInputService.PointerAction:Connect(onPointerAction)
	UserInputService.TextBoxFocused:Connect(syncChatFocus)
	UserInputService.TextBoxFocusReleased:Connect(syncChatFocus)
	if chatWindow then
		chatWindow.Enabled = true
	end
	if chatInputBar then
		chatInputBar.Enabled = true
		-- Türkçe klavyelerde "/" Shift+7 olduğu için T tuşuyla sohbet doğrudan açılsın
		pcall(function()
			chatInputBar.KeyboardKeyCode = Enum.KeyCode.T
		end)
		pcall(function()
			chatInputBar:GetPropertyChangedSignal("IsFocused"):Connect(syncChatFocus)
		end)
	end
	UserInputService.InputBegan:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.LeftAlt or input.KeyCode == Enum.KeyCode.RightAlt then
			altHeld = true
			refresh()
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.LeftAlt or input.KeyCode == Enum.KeyCode.RightAlt then
			altHeld = UserInputService:IsKeyDown(Enum.KeyCode.LeftAlt) or UserInputService:IsKeyDown(Enum.KeyCode.RightAlt)
			refresh()
		end
	end)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refresh)
	ActionDock.Register({
		Id = "Chat",
		Order = 6,
		Label = "Chat",
		KeyDesktop = "T",
		Visible = UserInputService.PreferredInput ~= Enum.PreferredInput.Touch,
		OnActivate = function()
			if chatWindow then
				chatWindow.Enabled = true
			end
		end,
	})
	player:GetAttributeChangedSignal("Mounted"):Connect(applyMountOffset)
	player.CharacterAdded:Connect(function(character)
		character:WaitForChild("Humanoid", 10)
		applyMountOffset()
	end)
	applyMountOffset()
	RunService:BindToRenderStep("G28MountVisible", Enum.RenderPriority.Camera.Value + 3, keepMountVisible)
	syncChatFocus()
	refresh()
end

return CameraController
