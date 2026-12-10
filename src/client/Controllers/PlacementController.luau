-- PlacementController (G19): yapı yerleştirme modu (istemci). Mağazadaki "Place" düğmesi Begin(kind) çağırır.
-- Yarı saydam hayalet model + zeminde sulama dairesi önizlemesi (ayrı parça; zemin mesh'ine yazmaz, G18b).
--   Bilgisayar: hayalet fareyi takip eder, tık onaylar, R döndürür, Q (veya Esc menüsü) iptal eder.
--   Telefon ve gamepad: hayalet karakterin önünde durur, oyuncu yürüyerek taşır; Place / Rotate / Cancel
--   düğmeleri (gamepad: R2 / X / B).
-- Girdi: ReplicatedStorage/InputContexts/Placement (Priority 2500, Sink). Mod açıkken Gameplay/Pour kapalıdır.
-- Hayalet geçersiz yerde kırmızıdır; kural StructuresConfig.ValidatePlacement (sunucuyla aynı).
-- Para sunucuda, onayda düşer; iptal ücretsizdir.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local StructureModels = require(Shared:WaitForChild("Util"):WaitForChild("StructureModels"))
local HUDController = require(script.Parent:WaitForChild("HUDController"))

-- UI / görsel sabitler (denge sayısı değildir)
local GHOST_TRANSPARENCY = 0.35
local FRONT_GAP = 4 -- telefonda hayalet karakterin önünde: ayak izi + bu kadar (stud)
local LIST_REFRESH = 0.25 -- sn; mevcut yapı listesinin yenilenme aralığı
local AREA_LIFT = GameConfig.ZoneGround.BaseHeight + GameConfig.ZoneGround.HeightJitter + 0.06

local REASON_TEXT = {
	Outside = "Place it on a zone",
	TooFar = "Too far away",
	Overlap = "Too close to another structure",
	Limit = "Limit reached",
	Invalid = "Can't place here",
}
local REASON_TOAST = { -- sunucu hatası -> HUD toast anahtarı
	Outside = "Outside",
	TooFar = "TooFarPlace",
	Overlap = "Overlap",
	Limit = "Limit",
	NotEnough = "NotEnough",
	ReadOnly = "ReadOnly",
	Busy = "Busy",
}
local HINTS = {
	[Enum.PreferredInput.KeyboardAndMouse] = "Click to place. R to rotate. Q to cancel.",
	[Enum.PreferredInput.Gamepad] = "Walk to move it. R2 to place. X to rotate. B to cancel.",
	[Enum.PreferredInput.Touch] = "Walk to move it, then press Place.",
}

local PlacementController = {}

local player = Players.LocalPlayer
local context: InputContext
local confirmAction: InputAction
local rotateAction: InputAction
local cancelAction: InputAction
local pourAction: InputAction
local gui: ScreenGui
local info: Frame
local titleLabel: TextLabel
local hintLabel: TextLabel
local reasonLabel: TextLabel
local buttons: Frame
local structuresFolder: Instance

local active = false
local kind: string? = nil
local yaw = 0
local ghost: Model? = nil
local highlight: Highlight? = nil
local area: BasePart? = nil
local current: { X: number, Z: number, Error: string? } = { X = 0, Z = 0, Error = "Invalid" }
local placed: { StructuresConfig.Placed } = {}
local listAge = math.huge
local pending = false
local renderConn: RBXScriptConnection? = nil

function PlacementController:IsActive(): boolean
	return active
end

-- Çöldeki yapılar (Workspace/Map/Structures, Persistent modeller).
local function refreshPlaced()
	table.clear(placed)
	for _, model in structuresFolder:GetChildren() do
		local k = model:GetAttribute("Kind")
		local anchor = model:FindFirstChild("Anchor")
		if type(k) == "string" and anchor and anchor:IsA("BasePart") then
			table.insert(placed, { Kind = k, X = anchor.Position.X, Z = anchor.Position.Z })
		end
	end
	listAge = 0
end

function PlacementController:CountPlaced(kindId: string): number
	local n = 0
	for _, model in structuresFolder:GetChildren() do
		if model:GetAttribute("Kind") == kindId then
			n += 1
		end
	end
	return n
end

local function isPointerOverButton(): boolean
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return false
	end
	local pos = UserInputService:GetMouseLocation()
	local inset = GuiService:GetGuiInset()
	for _, obj in playerGui:GetGuiObjectsAtPosition(pos.X - inset.X, pos.Y - inset.Y) do
		if obj:IsA("GuiButton") and obj.Visible then
			return true
		end
	end
	return false
end

local function getRoot(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function updateInputUi()
	local preferred = UserInputService.PreferredInput
	hintLabel.Text = HINTS[preferred] or HINTS[Enum.PreferredInput.KeyboardAndMouse]
	buttons.Visible = active and (preferred == Enum.PreferredInput.Touch or preferred == Enum.PreferredInput.Gamepad)
end

-- Hayaletin hedef noktası: farede imlecin zemine (Y = 0) düştüğü yer, diğerlerinde karakterin önü.
local function targetPoint(root: BasePart, def: StructuresConfig.Kind): (number?, number?)
	if UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse then
		local camera = workspace.CurrentCamera
		if not camera then
			return nil
		end
		local mouse = UserInputService:GetMouseLocation()
		local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
		if math.abs(ray.Direction.Y) < 1e-4 then
			return nil
		end
		local t = (StructuresConfig.GroundY - ray.Origin.Y) / ray.Direction.Y
		if t <= 0 then
			return nil
		end
		local hit = ray.Origin + ray.Direction * t
		return hit.X, hit.Z
	end
	local look = root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = if flat.Magnitude > 1e-3 then flat.Unit else Vector3.new(0, 0, -1)
	local p = root.Position + flat * (def.Footprint + FRONT_GAP)
	return p.X, p.Z
end

local function setColor(ok: boolean)
	local color = if ok then StructuresConfig.Visual.ValidColor else StructuresConfig.Visual.InvalidColor
	if highlight then
		highlight.FillColor = color
		highlight.OutlineColor = color
	end
	if area then
		area.Color = if ok then StructuresConfig.Visual.AreaColor else StructuresConfig.Visual.InvalidColor
	end
end

local function step(dt: number)
	if not active or not kind or not ghost then
		return
	end
	local def = StructuresConfig.ById[kind]
	local root = getRoot()
	if not root then
		return
	end
	listAge += dt
	if listAge >= LIST_REFRESH then
		refreshPlaced()
	end
	local x, z = targetPoint(root, def)
	if not x or not z then
		return
	end
	current.X, current.Z = x, z
	current.Error = StructuresConfig.ValidatePlacement(kind, x, z, root.Position, placed)
	ghost:PivotTo(StructuresConfig.BaseCFrame(x, z, yaw))
	if area then
		local stats = StructuresConfig.Stats(kind, 1)
		StructureModels.PlaceAreaDisk(area, x, z, (stats and stats.Radius) or 1, AREA_LIFT)
	end
	setColor(current.Error == nil)
	reasonLabel.Text = if current.Error then (REASON_TEXT[current.Error] or REASON_TEXT.Invalid) else ""
	reasonLabel.Visible = current.Error ~= nil
end

local function cleanupGhost()
	if ghost then
		ghost:Destroy()
	end
	ghost, highlight, area = nil, nil, nil
end

function PlacementController:Cancel()
	if not active then
		return
	end
	active = false
	kind = nil
	cleanupGhost()
	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
	context.Enabled = false
	pourAction.Enabled = true
	info.Visible = false
	buttons.Visible = false
	GuiService.SelectedObject = nil
end

local function buildGhost(kindId: string)
	cleanupGhost()
	local model = Instance.new("Model")
	model.Name = "PlacementGhost"
	StructureModels.Build(kindId, model, CFrame.identity, 1)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Transparency = math.max(d.Transparency, GHOST_TRANSPARENCY)
			d.CastShadow = false
			d.CanQuery = false
		end
	end
	model.WorldPivot = CFrame.identity
	local h = Instance.new("Highlight")
	h.FillTransparency = 0.6
	h.OutlineTransparency = 0.2
	h.DepthMode = Enum.HighlightDepthMode.Occluded
	h.Parent = model
	local stats = StructuresConfig.Stats(kindId, 1)
	if stats and stats.Radius then
		area = StructureModels.NewAreaDisk(model, stats.Radius)
	end
	model.Parent = workspace
	ghost, highlight = model, h
end

function PlacementController:Begin(kindId: string)
	local def = StructuresConfig.ById[kindId]
	if not def then
		return
	end
	if active then
		PlacementController:Cancel()
	end
	active = true
	kind = kindId
	yaw = 0
	pending = false
	refreshPlaced()
	buildGhost(kindId)
	titleLabel.Text = def.DisplayName
	info.Visible = true
	context.Enabled = true
	pourAction.Enabled = false
	updateInputUi()
	renderConn = RunService.PreRender:Connect(step)
	step(0)
end

local function onConfirm()
	if not active or pending or not kind then
		return
	end
	if UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse and isPointerOverButton() then
		return
	end
	step(0)
	if current.Error then
		HUDController:Toast(REASON_TOAST[current.Error] or "PurchaseFailed")
		return
	end
	local def = StructuresConfig.ById[kind]
	local cost = StructuresConfig.Cost(def.Id, 1) or 0
	if (player:GetAttribute("Leaves") or 0) < cost then
		HUDController:Toast("NotEnough")
		return
	end
	pending = true
	local placingKind = kind
	local remote = ReplicatedStorage.Remotes.StructureAction :: RemoteFunction
	local ok, result = pcall(function()
		return remote:InvokeServer({ Action = "Place", Kind = placingKind, X = current.X, Z = current.Z, Yaw = yaw })
	end)
	pending = false
	if ok and type(result) == "table" and result.Ok == true then
		HUDController:Toast("Placed")
		PlacementController:Cancel()
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(REASON_TOAST[reason] or "PurchaseFailed")
		if reason == "NotEnough" or reason == "ReadOnly" then
			PlacementController:Cancel()
		else
			refreshPlaced()
		end
	end
end

function PlacementController:Init()
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	context = contexts:WaitForChild("Placement") :: InputContext
	confirmAction = context:WaitForChild("Confirm") :: InputAction
	rotateAction = context:WaitForChild("Rotate") :: InputAction
	cancelAction = context:WaitForChild("Cancel") :: InputAction
	pourAction = contexts:WaitForChild("Gameplay"):WaitForChild("Pour") :: InputAction
	gui = player:WaitForChild("PlayerGui"):WaitForChild("Placement") :: ScreenGui
	info = gui:WaitForChild("Info") :: Frame
	titleLabel = info:WaitForChild("Title") :: TextLabel
	hintLabel = info:WaitForChild("Hint") :: TextLabel
	reasonLabel = info:WaitForChild("Reason") :: TextLabel
	buttons = gui:WaitForChild("Buttons") :: Frame
	structuresFolder = workspace:WaitForChild("Map"):WaitForChild("Structures")
end

function PlacementController:Start()
	context.Enabled = false
	info.Visible = false
	buttons.Visible = false
	confirmAction.Pressed:Connect(function()
		task.spawn(onConfirm)
	end)
	rotateAction.Pressed:Connect(function()
		if active then
			yaw = StructuresConfig.NormalizeYaw(yaw + StructuresConfig.RotateStep)
			step(0)
		end
	end)
	cancelAction.Pressed:Connect(function()
		PlacementController:Cancel()
	end)
	GuiService.MenuOpened:Connect(function()
		PlacementController:Cancel()
	end)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateInputUi)
	player.CharacterRemoving:Connect(function()
		PlacementController:Cancel()
	end)
end

return PlacementController
