-- ShopController (G06): kap mağazası arayüzü.
-- Sadece gösterir: fiyat/sıra kararları sunucudadır (ShopService). Kartlar Leaves, OwnedContainers ve
-- Container attribute'ları değişince güncellenir. Sekmeli yapıya hazır (şimdilik tek sekme: Containers).

local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ContainersConfig = require(Shared:WaitForChild("Config"):WaitForChild("ContainersConfig"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))
local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local HUDController = require(script.Parent:WaitForChild("HUDController"))

-- UI sabitleri (denge sayısı değildir)
local CLOSE_DISTANCE = 20 -- stud; tezgâhtan bu kadar uzaklaşınca kapanır
local OPEN_TIME = 0.18
local CLOSE_TIME = 0.12
local DIM = 0.5 -- soluk kart saydamlığı
local BURST_COUNT = 8
local BURST_TIME = 0.7

local ERROR_TOAST = { NotEnough = "NotEnough" }

local ShopController = {}

local player = Players.LocalPlayer
local gui: ScreenGui
local root: Frame
local list: ScrollingFrame
local template: Frame
local closeButton: TextButton
local popScale: UIScale
local menuContext: InputContext
local closeAction: InputAction
local prompt: ProximityPrompt
local counter: BasePart

local cards: { [string]: Frame } = {}
local isOpen = false
local pending = false
local openToken = 0

-- Stil sistemi çakışmada önce eklenen etiketi tercih eder: durum etiketi Round'dan, Round da Text'ten önce gelmeli.
local function setBuyTags(buy: Instance, state: string?)
	for _, tag in { "Green", "Gray", "Round", "Text" } do
		CollectionService:RemoveTag(buy, tag)
	end
	if state then
		CollectionService:AddTag(buy, state)
	end
	CollectionService:AddTag(buy, "Round")
	CollectionService:AddTag(buy, "Text")
end

local function getOwned(): { [string]: boolean }
	local owned = {}
	local raw = player:GetAttribute("OwnedContainers")
	if type(raw) == "string" then
		for id in string.gmatch(raw, "[^,]+") do
			owned[id] = true
		end
	end
	return owned
end

-- Sahip olunan en yüksek Order'lı kap (yoksa kuşanılan, yoksa başlangıç kabı).
local function getBest(owned: { [string]: boolean }): ContainersConfig.Container?
	local best = nil
	for id in owned do
		local def = ContainersConfig.ById[id]
		if def and (not best or def.Order > best.Order) then
			best = def
		end
	end
	return best or ContainersConfig.List[1]
end

local function setDim(card: Frame, dim: boolean)
	local a = if dim then DIM else 0
	for _, d in card:GetDescendants() do
		if d:IsA("TextLabel") or d:IsA("TextButton") then
			d.TextTransparency = a
		end
	end
end

local function fillText(n: number): string
	return string.format("%g", n)
end

local function refreshCard(card: Frame, def: ContainersConfig.Container, state: string, leaves: number)
	local buy = card.BuyButton :: TextButton
	local isLocked = state == "Locked"

	(card:FindFirstChild("Name") :: TextLabel).Text = def.DisplayName -- "Name" özelliği çocuğu gölgeler
	card.CapacityValue.Text = if isLocked then "?" else Format.Number(def.Capacity)
	card.FillValue.Text = if isLocked then "?" else fillText(def.FillTime)
	card.FillUnit.Visible = not isLocked
	card.PriceValue.Text = if isLocked then "?" else Format.Number(def.Price)
	card.PriceIcon.Visible = true
	-- Spoon başlangıç kabı: fiyat göstermek anlamsız
	if def.Price <= 0 then
		card.PriceValue.Text = "-"
		card.PriceIcon.Visible = false
	end

	local isBuy = state == "Buy"
	local canAfford = isBuy and leaves >= def.Price
	buy.Visible = isBuy
	-- Gri buton da tıklanabilir kalır: tıklanınca "Not enough Leaves" gösterilir (G07)
	buy.Active = isBuy
	buy.Selectable = isBuy
	setBuyTags(buy, if not isBuy then nil elseif canAfford then "Green" else "Gray")
	card.NeedText.Visible = isBuy and not canAfford
	card.NeedValue.Visible = isBuy and not canAfford
	card.NeedValue.Text = Format.Number(math.max(def.Price - leaves, 0))

	card.Status.Visible = state == "Equipped" or state == "Owned"
	card.Status.Text = if state == "Equipped" then "Equipped" else "Owned"
	card.LockIcon.Visible = isLocked

	card:SetAttribute("State", state)
	setDim(card, state == "Owned" or isLocked)
	card.BackgroundTransparency = if state == "Owned" or isLocked then 0.35 else 0
end

local function render()
	local owned = getOwned()
	local best = getBest(owned)
	local equippedId = player:GetAttribute("Container")
	local leaves = player:GetAttribute("Leaves") or 0
	local nextDef = if best then ContainersConfig.GetNext(best.Id) else nil
	for _, def in ContainersConfig.List do
		local card = cards[def.Id]
		if card then
			local state
			if def.Id == equippedId or (not equippedId and best and def.Id == best.Id) then
				state = "Equipped"
			elseif owned[def.Id] or (best and def.Order < best.Order) then
				state = "Owned"
			elseif nextDef and def.Id == nextDef.Id then
				state = "Buy"
			else
				state = "Locked"
			end
			refreshCard(card, def, state, leaves)
		end
	end
end

-- Satın alma efekti: yapraklar karttan dışarı saçılır, durum etiketi büyüyüp yerine oturur.
local function celebrate(card: Frame)
	local status = card:FindFirstChild("Status") :: TextLabel
	local scale = status:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	scale.Parent = status
	UIAnim.Pop(scale, 0.35)

	if GuiService.ReducedMotionEnabled then
		return
	end
	local center = card.AbsolutePosition + card.AbsoluteSize / 2
	local origin = center - gui.AbsolutePosition
	for i = 1, BURST_COUNT do
		local leaf = Instance.new("TextLabel")
		leaf.Text = "🍃"
		leaf.Size = UDim2.fromOffset(28, 28)
		leaf.AnchorPoint = Vector2.new(0.5, 0.5)
		leaf.Position = UDim2.fromOffset(origin.X, origin.Y)
		leaf.ZIndex = 20
		leaf.Parent = gui
		CollectionService:AddTag(leaf, "Leaf")
		CollectionService:AddTag(leaf, "Text")
		local angle = (i / BURST_COUNT) * math.pi * 2
		local dist = 60 + (i % 3) * 18
		local target = UDim2.fromOffset(origin.X + math.cos(angle) * dist, origin.Y + math.sin(angle) * dist)
		UIAnim.Tween(leaf, BURST_TIME, { Position = target, TextTransparency = 1, TextStrokeTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.Out).Completed:Once(function()
			leaf:Destroy()
		end)
	end
end

local function onBuy(def: ContainersConfig.Container)
	if pending then
		return
	end
	local card = cards[def.Id]
	if not card or card:GetAttribute("State") ~= "Buy" then
		return
	end
	-- Yerel ön kontrol sadece geri bildirim içindir; asıl karar sunucudadır.
	if (player:GetAttribute("Leaves") or 0) < def.Price then
		HUDController:Toast("NotEnough")
		return
	end
	pending = true
	local buy = card.BuyButton :: TextButton
	buy.Active = false
	setBuyTags(buy, "Gray")

	local remote = ReplicatedStorage.Remotes.BuyContainer :: RemoteFunction
	local ok, result = pcall(function()
		return remote:InvokeServer(def.Id)
	end)
	pending = false

	if ok and type(result) == "table" and result.Ok == true then
		render()
		celebrate(card)
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(ERROR_TOAST[reason] or "PurchaseFailed")
		render()
	end
end

local function buildCards()
	for _, def in ContainersConfig.List do
		local card = template:Clone()
		card.Name = "Card_" .. def.Id
		card.LayoutOrder = def.Order
		card.Visible = true
		card.Parent = list
		cards[def.Id] = card
		;(card.BuyButton :: TextButton).Activated:Connect(function()
			onBuy(def)
		end)
	end
end

-- Gamepad'de odağı sıradaki alınabilir düğmeye ya da kapatma düğmesine verir.
local function focusEntry()
	if UserInputService.PreferredInput ~= Enum.PreferredInput.Gamepad then
		return
	end
	task.spawn(function()
		RunService.PreRender:Wait()
		if not isOpen then
			return
		end
		local target: GuiObject = closeButton
		for _, def in ContainersConfig.List do
			local card = cards[def.Id]
			if card and card:GetAttribute("State") == "Buy" and (card.BuyButton :: TextButton).Selectable then
				target = card.BuyButton
				break
			end
		end
		GuiService.SelectedObject = target
	end)
end

function ShopController:Open()
	if isOpen then
		return
	end
	isOpen = true
	openToken += 1
	render()
	menuContext.Enabled = true
	root.Visible = true
	list.CanvasPosition = Vector2.zero
	if GuiService.ReducedMotionEnabled then
		popScale.Scale = 1
	else
		popScale.Scale = 0.9
		UIAnim.Tween(popScale, OPEN_TIME, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	end
	focusEntry()
end

function ShopController:Close()
	if not isOpen then
		return
	end
	isOpen = false
	openToken += 1
	local token = openToken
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

function ShopController:Init()
	local playerGui = player:WaitForChild("PlayerGui")
	gui = playerGui:WaitForChild("Shop") :: ScreenGui
	root = gui:WaitForChild("Root") :: Frame
	list = root:WaitForChild("List") :: ScrollingFrame
	template = gui:WaitForChild("CardTemplate") :: Frame
	closeButton = root:WaitForChild("Header"):WaitForChild("CloseButton") :: TextButton
	popScale = root:WaitForChild("Pop") :: UIScale
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	closeAction = menuContext:WaitForChild("Close") :: InputAction
	local map = workspace:WaitForChild("Map")
	counter = map:WaitForChild("Shop"):WaitForChild("Counter") :: BasePart
	prompt = counter:WaitForChild("ProximityPrompt") :: ProximityPrompt
end

function ShopController:Start()
	buildCards()
	render()

	prompt.Triggered:Connect(function()
		ShopController:Open()
	end)
	closeButton.Activated:Connect(function()
		ShopController:Close()
	end)
	closeAction.Pressed:Connect(function()
		ShopController:Close()
	end)
	-- Escape Roblox menüsünü açar; mağaza da kapansın
	GuiService.MenuOpened:Connect(function()
		ShopController:Close()
	end)

	for _, attr in { "Leaves", "OwnedContainers", "Container" } do
		player:GetAttributeChangedSignal(attr):Connect(function()
			if isOpen then
				render()
			end
		end)
	end

	-- Tezgâhtan uzaklaşınca kapat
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
		local root3 = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		if not root3 or ((root3 :: BasePart).Position - counter.Position).Magnitude > CLOSE_DISTANCE then
			ShopController:Close()
		end
	end)

	-- Gamepad'e geçilince odak ver
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(function()
		if isOpen and GuiService.SelectedObject == nil then
			focusEntry()
		end
	end)
end

return ShopController
