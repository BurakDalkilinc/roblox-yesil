-- StructureController (G17): yapı yuvalarındaki ProximityPrompt'lar ve kurma / yükseltme paneli.
-- Sadece gösterir: fiyat, seviye ve kurallar sunucudadır (StructureService). Yuvanın Level attribute'u,
-- Leaves ve bölgenin Completed attribute'u değişince panel yenilenir.
-- Prompt'lar istemcide oluşturulur: yuvalar haritadadır, metin (Build / Upgrade) yuvanın Level'ından gelir,
-- streaming ile gelen / giden yuvalar ChildAdded ile yakalanır. Tuş F (E ve tık dökme tuşudur).

local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))
local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local HUDController = require(script.Parent:WaitForChild("HUDController"))

-- UI sabitleri (denge sayısı değildir)
local CLOSE_SLACK = 6 -- stud; yuvadan PromptDistance + bu kadar uzaklaşınca panel kapanır
local OPEN_TIME = 0.18
local CLOSE_TIME = 0.12

local ERROR_TOAST = {
	NotEnough = "NotEnough",
	TooFar = "TooFar",
	ReadOnly = "ReadOnly",
	MaxLevel = "MaxLevel",
	ZoneNotComplete = "ZoneNotComplete",
	Changed = "Changed",
}

local StructureController = {}

local player = Players.LocalPlayer
local root: Frame
local popScale: UIScale
local title: TextLabel
local card: Frame
local levelValue: TextLabel
local statsFrame: Frame
local statTemplate: Frame
local actionButton: TextButton
local priceIcon: TextLabel
local priceValue: TextLabel
local message: TextLabel
local statusLabel: TextLabel
local closeButton: TextButton
local menuContext: InputContext
local closeAction: InputAction
local slotsFolder: Instance

local prompts: { [BasePart]: ProximityPrompt } = {}
local currentSlot: BasePart? = nil
local zoneConn: RBXScriptConnection? = nil
local slotConns: { RBXScriptConnection } = {}
local isOpen = false
local pending = false
local openToken = 0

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

local function slotLevel(slot: BasePart): number
	return StructuresConfig.ClampLevel(slot:GetAttribute("Kind") :: string, slot:GetAttribute("Level"))
end

local function findZone(slot: BasePart): Model?
	local zoneId = slot:GetAttribute("ZoneId")
	if type(zoneId) ~= "number" then
		return nil
	end
	local zones = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Zones")
	if not zones then
		return nil
	end
	for _, zone in zones:GetChildren() do
		if zone:GetAttribute("ZoneId") == zoneId then
			return zone :: Model
		end
	end
	return nil
end

local function zoneReady(slot: BasePart, def: StructuresConfig.Kind): boolean
	if not def.RequiresCompleted then
		return true
	end
	local zone = findZone(slot)
	return zone ~= nil and zone:GetAttribute("Completed") == true
end

local function statText(spec: StructuresConfig.StatSpec, value: number?): string
	if value == nil then
		return "-"
	end
	if spec.Format == "Percent" then
		return "+" .. tostring(math.floor(value * 100 + 0.5)) .. "%"
	end
	return Format.Number(value)
end

local function promptText(def: StructuresConfig.Kind, level: number): string
	if level <= 0 then
		return "Build"
	elseif level >= def.MaxLevel then
		return "Max level"
	end
	return "Upgrade"
end

-- Panel -----------------------------------------------------------------------

local function render()
	local slot = currentSlot
	if not slot then
		return
	end
	local def = StructuresConfig.ById[slot:GetAttribute("Kind") :: string]
	if not def then
		return
	end
	local level = slotLevel(slot)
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

	local cost = if isMax then nil else StructuresConfig.Cost(def.Id, level + 1)
	local ready = zoneReady(slot, def)
	priceIcon.Visible = cost ~= nil
	priceValue.Visible = cost ~= nil
	priceValue.Text = if cost then Format.Number(cost) else ""

	if isMax then
		message.Text = "Max level"
	elseif not ready then
		message.Text = "Complete the zone first"
	else
		message.Text = ""
	end
	message.Visible = isMax or not ready

	-- G18: çalışma durumu (Pump / Sprinkler yazar). Sayılar ayrı etiketlerde, burada kısa metin ve bölge adları.
	local status = slot:GetAttribute("Status")
	local statusText = ""
	if level >= 1 and type(status) == "string" and status ~= "" then
		statusText = status
		local targets = slot:GetAttribute("Targets")
		if type(targets) == "string" and targets ~= "" then
			statusText ..= "\n" .. targets
		end
	end
	statusLabel.Text = statusText
	statusLabel.Visible = statusText ~= ""
	local showButton = not isMax and ready
	actionButton.Visible = showButton
	actionButton.Text = if level <= 0 then "Build" else "Upgrade"
	-- Gri buton da tıklanabilir: tıklanınca "Not enough Leaves" (mağazayla aynı)
	local canAfford = cost ~= nil and (player:GetAttribute("Leaves") or 0) >= cost
	actionButton.Active = showButton and not pending
	actionButton.Selectable = showButton
	setButtonTags(actionButton, if canAfford and not pending then "Green" else "Gray")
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

function StructureController:Close()
	if not isOpen then
		return
	end
	isOpen = false
	openToken += 1
	local token = openToken
	currentSlot = nil
	if zoneConn then
		zoneConn:Disconnect()
		zoneConn = nil
	end
	for _, conn in slotConns do
		conn:Disconnect()
	end
	table.clear(slotConns)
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

function StructureController:Open(slot: BasePart)
	if zoneConn then
		zoneConn:Disconnect()
		zoneConn = nil
	end
	currentSlot = slot
	for _, conn in slotConns do
		conn:Disconnect()
	end
	table.clear(slotConns)
	table.insert(slotConns, slot:GetAttributeChangedSignal("Status"):Connect(render))
	table.insert(slotConns, slot:GetAttributeChangedSignal("Targets"):Connect(render))
	local zone = findZone(slot)
	if zone then
		zoneConn = zone:GetAttributeChangedSignal("Completed"):Connect(render)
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

local function onAction()
	local slot = currentSlot
	if pending or not slot then
		return
	end
	local def = StructuresConfig.ById[slot:GetAttribute("Kind") :: string]
	if not def then
		return
	end
	local level = slotLevel(slot)
	local cost = StructuresConfig.Cost(def.Id, level + 1)
	if cost and (player:GetAttribute("Leaves") or 0) < cost then
		HUDController:Toast("NotEnough")
		return
	end
	pending = true
	render()
	local remote = ReplicatedStorage.Remotes.StructureAction :: RemoteFunction
	local ok, result = pcall(function()
		return remote:InvokeServer({ SlotId = slot:GetAttribute("SlotId"), Level = level })
	end)
	pending = false
	if ok and type(result) == "table" and result.Ok == true then
		HUDController:Toast(if result.Level == 1 then "Built" else "Upgraded")
		if currentSlot == slot then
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

-- Prompt'lar ----------------------------------------------------------------------

local function setupSlot(slot: Instance)
	if not slot:IsA("BasePart") or prompts[slot] then
		return
	end
	local def = StructuresConfig.ById[slot:GetAttribute("Kind") :: string]
	if not def or type(slot:GetAttribute("SlotId")) ~= "string" then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "StructurePrompt"
	prompt.ObjectText = def.DisplayName
	prompt.ActionText = promptText(def, slotLevel(slot))
	prompt.KeyboardKeyCode = Enum.KeyCode.F
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonY
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = StructuresConfig.PromptDistance
	prompt.RequiresLineOfSight = false
	prompt.UIOffset = Vector2.new(0, 24)
	prompt.Parent = slot
	prompts[slot] = prompt
	prompt.Triggered:Connect(function()
		StructureController:Open(slot)
	end)
	slot:GetAttributeChangedSignal("Level"):Connect(function()
		prompt.ActionText = promptText(def, slotLevel(slot))
		if currentSlot == slot then
			render()
		end
	end)
	slot.AncestryChanged:Connect(function()
		if not slot:IsDescendantOf(workspace) then
			prompts[slot] = nil
			if currentSlot == slot then
				StructureController:Close()
			end
		end
	end)
end

function StructureController:Init()
	local gui = player:WaitForChild("PlayerGui"):WaitForChild("Structure") :: ScreenGui
	root = gui:WaitForChild("Root") :: Frame
	popScale = root:WaitForChild("Pop") :: UIScale
	local header = root:WaitForChild("Header")
	title = header:WaitForChild("Title") :: TextLabel
	closeButton = header:WaitForChild("CloseButton") :: TextButton
	card = root:WaitForChild("Card") :: Frame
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
	slotsFolder = workspace:WaitForChild("Map"):WaitForChild("StructureSlots")
end

function StructureController:Start()
	root.Visible = false
	for _, slot in slotsFolder:GetChildren() do
		setupSlot(slot)
	end
	slotsFolder.ChildAdded:Connect(setupSlot)

	actionButton.Activated:Connect(onAction)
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

	-- Yuvadan uzaklaşınca kapat
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		if not isOpen then
			return
		end
		acc += dt
		if acc < 0.2 then
			return
		end
		acc = 0
		local hrp = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local slot = currentSlot
		if not hrp or not slot or (hrp.Position - slot.Position).Magnitude > StructuresConfig.PromptDistance + CLOSE_SLACK then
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
