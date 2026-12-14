-- StructureController (G17, G19): yerleştirilmiş yapıların ProximityPrompt'ları ve yapı paneli.
-- Sadece gösterir: fiyat, seviye ve kurallar sunucudadır (StructureService).
-- G19: yapılar Workspace/Map/Structures/<Id> modelleridir (Persistent). Prompt modelin "Anchor" parçasına
-- istemcide konur. Panel: seviye, yarıçap, hız, durum, "Upgrade" ve (sadece kurana) "Remove".
-- Kaldırma onay ister: ilk basışta düğme "Confirm" olur, CONFIRM_TIME içinde ikinci basış gönderir.
-- Panel açıkken pompa/fıskiyenin sulama dairesi zeminde gösterilir (ayrı parça, zemin mesh'ine yazmaz).
-- Tuş F (E ve tık dökme tuşudur), gamepad Y.
-- G20: bağlı olmayan yapının panelinde boru ipucu görünür. Yakındaki bir yapı bağlanınca "Connected!" toast'u.

local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local StructureModels = require(Shared:WaitForChild("Util"):WaitForChild("StructureModels"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))
local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local HUDController = require(script.Parent:WaitForChild("HUDController"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))
local PlacementController = require(script.Parent:WaitForChild("PlacementController"))

-- UI sabitleri (denge sayısı değildir)
local CLOSE_SLACK = 6 -- stud; yapıdan PromptDistance + bu kadar uzaklaşınca panel kapanır
local OPEN_TIME = 0.18
local CLOSE_TIME = 0.12
local CONFIRM_TIME = 3 -- sn; kaldırma onayı bu süre içinde verilmeli
local CONNECTED_TOAST_DISTANCE = 120 -- stud; bu kadar yakındaki yapı bağlanınca toast
local NOT_CONNECTED_HINT = "Connect a pipe from the oasis"
local AREA_LIFT = GameConfig.ZoneGround.BaseHeight + GameConfig.ZoneGround.HeightJitter + 0.06

local ERROR_TOAST = {
	NotEnough = "NotEnough",
	TooFar = "TooFar",
	ReadOnly = "ReadOnly",
	MaxLevel = "MaxLevel",
	Changed = "Changed",
	NotOwner = "NotOwner",
	Busy = "Busy",
}

local StructureController = {}

local player = Players.LocalPlayer
local root: Frame
local popScale: UIScale
local title: TextLabel
local levelValue: TextLabel
local statsFrame: Frame
local statTemplate: Frame
local actionButton: TextButton
local removeButton: TextButton
local priceIcon: TextLabel
local priceValue: TextLabel
local message: TextLabel
local statusLabel: TextLabel
local closeButton: TextButton
local menuContext: InputContext
local closeAction: InputAction
local structuresFolder: Instance

local prompts: { [Model]: ProximityPrompt } = {}
local current: Model? = nil
local currentConns: { RBXScriptConnection } = {}
local areaDisk: BasePart? = nil
local isOpen = false
local pending = false
local openToken = 0
local confirmUntil = 0

-- Yapı sınırına ulaşınca kurulu yapıları dünyada (ve M haritasında) altın ışıkla parlatma
local locateFolder: Folder? = nil
local locatedKind: string? = nil
local locateUntil = 0
local locateItems: { { Highlight: Highlight, Beam: Part } } = {}

local function clearLocate()
	locatedKind = nil
	locateUntil = 0
	for _, item in locateItems do
		item.Highlight:Destroy()
		item.Beam:Destroy()
	end
	table.clear(locateItems)
end

function StructureController.GetLocatedKind(): string?
	if locatedKind and os.clock() < locateUntil then
		return locatedKind
	end
	return nil
end

function StructureController.LocateKind(kind: string): number
	clearLocate()
	if not structuresFolder then
		return 0
	end
	local cfg = GameConfig.StructureLocate
	if not locateFolder then
		local f = Instance.new("Folder")
		f.Name = "StructureLocateFx"
		f.Parent = workspace
		locateFolder = f
	end
	local count = 0
	for _, model in structuresFolder:GetChildren() do
		if model:IsA("Model") and model:GetAttribute("Kind") == kind and model.PrimaryPart then
			local hl = Instance.new("Highlight")
			hl.Name = "LocateHL"
			hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			hl.FillColor = cfg.FillColor
			hl.OutlineColor = cfg.OutlineColor
			hl.FillTransparency = 0.55
			hl.OutlineTransparency = 0.1
			hl.Adornee = model:FindFirstChild("Visual") or model
			hl.Parent = locateFolder

			local pos = model.PrimaryPart.Position
			local beam = Instance.new("Part")
			beam.Name = "LocateBeam"
			beam.Shape = Enum.PartType.Cylinder
			beam.Size = Vector3.new(cfg.BeamHeight, 1.5, 1.5)
			beam.Color = cfg.FillColor
			beam.Material = Enum.Material.Neon
			beam.Transparency = 0.72
			beam.Anchored = true
			beam.CanCollide = false
			beam.CanTouch = false
			beam.CanQuery = false
			beam.CastShadow = false
			beam.CFrame = CFrame.new(pos.X, cfg.BeamHeight * 0.5, pos.Z) * CFrame.Angles(0, 0, math.rad(90))
			beam.Parent = locateFolder

			table.insert(locateItems, { Highlight = hl, Beam = beam })
			count += 1
		end
	end
	if count > 0 then
		locatedKind = kind
		locateUntil = os.clock() + cfg.Duration
	end
	return count
end

local function setButtonTags(button: Instance, state: string?)
	for _, t in { "Green", "Gray", "Round", "Text" } do
		CollectionService:RemoveTag(button, t)
	end
	if state then
		CollectionService:AddTag(button, state)
	end
	CollectionService:AddTag(button, "Round")
	CollectionService:AddTag(button, "Text")
end

local function modelLevel(model: Model): number
	return StructuresConfig.ClampLevel(model:GetAttribute("Kind") :: string, model:GetAttribute("Level"))
end

local function anchorOf(model: Model): BasePart?
	local anchor = model:FindFirstChild("Anchor")
	return if anchor and anchor:IsA("BasePart") then anchor else nil
end

local function statText(spec: StructuresConfig.StatSpec, value: number?): string
	if value == nil then
		return "-"
	end
	if spec.Format == "Percent" then
		return "+" .. tostring(math.floor(value * 100 + 0.5)) .. "%"
	end
	return Format.Rate(value) -- G24: hız 0.3 gibi küçük sayılar
end

local function promptText(def: StructuresConfig.Kind, level: number): string
	return if level >= def.MaxLevel then "Max level" else "Upgrade"
end

local function hideArea()
	if areaDisk then
		areaDisk:Destroy()
		areaDisk = nil
	end
end

local function showArea(model: Model)
	local radius = model:GetAttribute("Radius")
	local anchor = anchorOf(model)
	if type(radius) ~= "number" or not anchor then
		hideArea()
		return
	end
	if not areaDisk then
		areaDisk = StructureModels.NewAreaDisk(workspace, radius)
	end
	StructureModels.PlaceAreaDisk(areaDisk :: BasePart, anchor.Position.X, anchor.Position.Z, radius, AREA_LIFT)
end

-- Panel -----------------------------------------------------------------------

local function render()
	local model = current
	if not model then
		return
	end
	local def = StructuresConfig.ById[model:GetAttribute("Kind") :: string]
	if not def then
		return
	end
	local level = modelLevel(model)
	local isMax = level >= def.MaxLevel
	local nextLevel = math.min(level + 1, def.MaxLevel)
	local now = StructuresConfig.Stats(def.Id, level)
	local nextStats = if isMax then nil else StructuresConfig.Stats(def.Id, nextLevel)

	title.Text = def.DisplayName
	levelValue.Text = tostring(level) .. " / " .. tostring(def.MaxLevel)

	for _, child in statsFrame:GetChildren() do
		if child:IsA("Frame") and child ~= statTemplate then
			child:Destroy()
		end
	end
	for i, spec in def.StatSpecs do
		local row = statTemplate:Clone()
		row.Name = "Stat_" .. spec.Key
		row.LayoutOrder = i
		row.Visible = true
		;(row:FindFirstChild("StatLabel") :: TextLabel).Text = spec.Label
		;(row:FindFirstChild("StatNow") :: TextLabel).Text = statText(spec, now and now[spec.Key])
		local arrow = row:FindFirstChild("Arrow") :: TextLabel
		local nextLabel = row:FindFirstChild("StatNext") :: TextLabel
		arrow.Visible = nextStats ~= nil
		nextLabel.Visible = nextStats ~= nil
		nextLabel.Text = statText(spec, nextStats and nextStats[spec.Key])
		row.Parent = statsFrame
	end
	-- G44: su kulesinde şu anki su (sunucu yazar), sayı ayrı etikette
	if def.Id == "WaterTower" then
		local row = statTemplate:Clone()
		row.Name = "Stat_Water"
		row.LayoutOrder = 0
		row.Visible = true
		local water = model:GetAttribute("Water")
		;(row:FindFirstChild("StatLabel") :: TextLabel).Text = "Water"
		;(row:FindFirstChild("StatNow") :: TextLabel).Text = Format.Number(if type(water) == "number" then water else 0)
		;(row:FindFirstChild("Arrow") :: TextLabel).Visible = false
		;(row:FindFirstChild("StatNext") :: TextLabel).Visible = false
		row.Parent = statsFrame
	end

	local cost = if isMax then nil else StructuresConfig.Cost(def.Id, level + 1)
	priceIcon.Visible = cost ~= nil
	priceValue.Visible = cost ~= nil
	priceValue.Text = if cost then Format.Number(cost) else ""
	message.Text = "Max level"
	message.Visible = isMax

	-- Çalışma durumu (işleyici yazar; kanal: "Coming soon")
	local status = model:GetAttribute("Status")
	local statusText = if type(status) == "string" then status else ""
	if model:GetAttribute("Connected") == false then
		statusText = NOT_CONNECTED_HINT
	end
	statusLabel.Text = statusText
	statusLabel.Visible = statusText ~= ""

	actionButton.Visible = not isMax
	actionButton.Text = "Upgrade"
	local canAfford = cost ~= nil and (player:GetAttribute("Leaves") or 0) >= cost
	actionButton.Active = not isMax and not pending
	actionButton.Selectable = not isMax
	setButtonTags(actionButton, if canAfford and not pending then "Green" else "Gray")

	local isOwner = model:GetAttribute("OwnerUserId") == player.UserId
	local confirming = os.clock() < confirmUntil
	removeButton.Visible = isOwner
	removeButton.Active = isOwner and not pending
	removeButton.Selectable = isOwner
	removeButton.Text = if confirming then "Confirm" else "Remove"
	setButtonTags(removeButton, if confirming then "Green" else "Gray")

	showArea(model)
end

local function focusEntry()
	if UserInputService.PreferredInput ~= Enum.PreferredInput.Gamepad then
		return
	end
	task.spawn(function()
		RunService.PreRender:Wait()
		if isOpen then
			GuiService.SelectedObject = if actionButton.Visible then actionButton else closeButton
		end
	end)
end

local function disconnectCurrent()
	for _, conn in currentConns do
		conn:Disconnect()
	end
	table.clear(currentConns)
end

function StructureController:Close()
	if not isOpen then
		return
	end
	isOpen = false
	openToken += 1
	local token = openToken
	current = nil
	confirmUntil = 0
	disconnectCurrent()
	hideArea()
	menuContext.Enabled = false
	GuiService.SelectedObject = nil
	if GuiService.ReducedMotionEnabled then
		root.Visible = false
		return
	end
	UIAnim.Tween(popScale, CLOSE_TIME, { Scale = 0.9 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In).Completed:Once(function()
		if openToken == token then
			root.Visible = false
		end
	end)
end

function StructureController:Open(model: Model)
	disconnectCurrent()
	current = model
	confirmUntil = 0
	for _, attr in { "Status", "Level", "Radius", "OwnerUserId", "Connected", "Water" } do
		table.insert(currentConns, model:GetAttributeChangedSignal(attr):Connect(render))
	end
	render()
	if isOpen then
		return
	end
	isOpen = true
	openToken += 1
	menuContext.Enabled = true
	root.Visible = true
	if GuiService.ReducedMotionEnabled then
		popScale.Scale = 1
	else
		popScale.Scale = 0.9
		UIAnim.Tween(popScale, OPEN_TIME, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	end
	focusEntry()
end

local function invoke(request: { [string]: any }): (boolean, any)
	local remote = ReplicatedStorage.Remotes.StructureAction :: RemoteFunction
	return pcall(function()
		return remote:InvokeServer(request)
	end)
end

local function onUpgrade()
	local model = current
	if pending or not model then
		return
	end
	local def = StructuresConfig.ById[model:GetAttribute("Kind") :: string]
	if not def then
		return
	end
	local level = modelLevel(model)
	local cost = StructuresConfig.Cost(def.Id, level + 1)
	if cost and (player:GetAttribute("Leaves") or 0) < cost then
		HUDController:Toast("NotEnough")
		return
	end
	pending = true
	render()
	local ok, result = invoke({ Action = "Upgrade", Id = model:GetAttribute("Id"), Level = level })
	pending = false
	if ok and type(result) == "table" and result.Ok == true then
		HUDController:Toast("Upgraded")
		AudioController.Purchase()
		if current == model then
			render()
			local scale = levelValue:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
			scale.Parent = levelValue
			UIAnim.Pop(scale, 0.35)
		end
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(ERROR_TOAST[reason] or "PurchaseFailed")
		render()
	end
end

local function onRemove()
	local model = current
	if pending or not model then
		return
	end
	if os.clock() >= confirmUntil then
		-- İlk basış: onay iste
		confirmUntil = os.clock() + CONFIRM_TIME
		render()
		task.delay(CONFIRM_TIME, function()
			if current == model then
				render()
			end
		end)
		return
	end
	confirmUntil = 0
	pending = true
	render()
	local ok, result = invoke({ Action = "Remove", Id = model:GetAttribute("Id") })
	pending = false
	if ok and type(result) == "table" and result.Ok == true then
		HUDController:Toast("Removed")
		StructureController:Close()
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(ERROR_TOAST[reason] or "PurchaseFailed")
		render()
	end
end

-- Prompt'lar ----------------------------------------------------------------------

local function setupStructure(model: Instance)
	if not model:IsA("Model") or prompts[model] then
		return
	end
	local def = StructuresConfig.ById[model:GetAttribute("Kind") :: string]
	local anchor = model:WaitForChild("Anchor", 5)
	if not def or not anchor or not anchor:IsA("BasePart") or not model.Parent then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "StructurePrompt"
	prompt.ObjectText = def.DisplayName
	prompt.ActionText = promptText(def, modelLevel(model))
	prompt.KeyboardKeyCode = Enum.KeyCode.F
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonY
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = StructuresConfig.PromptDistance
	prompt.RequiresLineOfSight = false
	prompt.UIOffset = Vector2.new(0, 24)
	prompt.Parent = anchor
	prompts[model] = prompt
	prompt.Triggered:Connect(function()
		StructureController:Open(model)
	end)
	model:GetAttributeChangedSignal("Level"):Connect(function()
		prompt.ActionText = promptText(def, modelLevel(model))
	end)
	model:GetAttributeChangedSignal("Connected"):Connect(function()
		if model:GetAttribute("Connected") ~= true then
			return
		end
		-- G26: kayıt yüklenirken bağlantı kendiliğinden hesaplanır, toast sadece oyuncunun az önce kurmasından sonra.
		if os.clock() - PlacementController.LastBuildClock > GameConfig.ConnectedToastWindow then
			return
		end
		local hrp = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hrp and (hrp.Position - anchor.Position).Magnitude <= CONNECTED_TOAST_DISTANCE then
			HUDController:Toast("Connected")
		end
	end)
end

local function onStructureRemoved(model: Instance)
	prompts[model :: Model] = nil
	if current == model then
		StructureController:Close()
	end
end

function StructureController:Init()
	local gui = player:WaitForChild("PlayerGui"):WaitForChild("Structure") :: ScreenGui
	root = gui:WaitForChild("Root") :: Frame
	popScale = root:WaitForChild("Pop") :: UIScale
	local header = root:WaitForChild("Header")
	title = header:WaitForChild("Title") :: TextLabel
	closeButton = header:WaitForChild("CloseButton") :: TextButton
	removeButton = header:WaitForChild("RemoveButton") :: TextButton
	local card = root:WaitForChild("Card") :: Frame
	levelValue = card:WaitForChild("LevelValue") :: TextLabel
	statsFrame = card:WaitForChild("Stats") :: Frame
	statTemplate = statsFrame:WaitForChild("StatTemplate") :: Frame
	actionButton = card:WaitForChild("ActionButton") :: TextButton
	priceIcon = card:WaitForChild("PriceIcon") :: TextLabel
	priceValue = card:WaitForChild("PriceValue") :: TextLabel
	message = card:WaitForChild("Message") :: TextLabel
	statusLabel = card:WaitForChild("StatusLabel") :: TextLabel
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	closeAction = menuContext:WaitForChild("Close") :: InputAction
	structuresFolder = workspace:WaitForChild("Map"):WaitForChild("Structures")
end

function StructureController:Start()
	root.Visible = false
	for _, model in structuresFolder:GetChildren() do
		task.spawn(setupStructure, model)
	end
	structuresFolder.ChildAdded:Connect(function(model)
		task.spawn(setupStructure, model)
	end)
	structuresFolder.ChildRemoved:Connect(function(model)
		onStructureRemoved(model)
		-- Parlatılan türden bir yapı kaldırılınca (yer açılınca) parıltıyı temizle
		if locatedKind and model:GetAttribute("Kind") == locatedKind then
			clearLocate()
		end
	end)

	actionButton.Activated:Connect(onUpgrade)
	removeButton.Activated:Connect(onRemove)
	closeButton.Activated:Connect(function()
		StructureController:Close()
	end)
	closeAction.Pressed:Connect(function()
		StructureController:Close()
	end)
	GuiService.MenuOpened:Connect(function()
		StructureController:Close()
	end)
	player:GetAttributeChangedSignal("Leaves"):Connect(function()
		if isOpen then
			render()
		end
	end)

	-- Yapıdan uzaklaşınca kapat + aktif yapı bulucu nabzı
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		if locatedKind then
			local now = os.clock()
			if now >= locateUntil then
				clearLocate()
			else
				local cfg = GameConfig.StructureLocate
				local wave = 0.5 + 0.5 * math.sin(now * math.pi * 2 * cfg.PulseHz)
				for _, item in locateItems do
					item.Highlight.FillTransparency = 0.72 - wave * 0.30
					item.Highlight.OutlineTransparency = 0.25 - wave * 0.22
					item.Beam.Transparency = 0.84 - wave * 0.16
				end
			end
		end
		if not isOpen then
			return
		end
		acc += dt
		if acc < 0.2 then
			return
		end
		acc = 0
		local hrp = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local anchor = current and anchorOf(current)
		if not hrp or not anchor or (hrp.Position - anchor.Position).Magnitude > StructuresConfig.PromptDistance + CLOSE_SLACK then
			StructureController:Close()
		end
	end)

	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(function()
		if isOpen and GuiService.SelectedObject == nil then
			focusEntry()
		end
	end)
end

return StructureController
