-- ShopController (G06, G11, G19): kap, geliştirme ve yapı mağazası arayüzü.
-- Sadece gösterir: fiyat/sıra kararları sunucudadır (ShopService, StructureService). Kartlar Leaves,
-- OwnedContainers, Container ve Upgrade* attribute'ları değişince güncellenir.
-- Üç sekme: Containers, Upgrades, Structures. Structures kartındaki "Place" mağazayı kapatır ve
-- yerleştirme moduna girer (PlacementController); para yerleştirme onaylanınca düşer.
-- G32: mağaza her yerden açılır: Gameplay/Shop aksiyonu (Tab, gamepad, telefonda HUD'daki ShopButton)
-- açar/kapatır. Tezgâhın ProximityPrompt'u da açar. Roblox oyuncu listesi (PlayerList) gizlenir, Tab bizimdir.
-- Başka bir menü (yapı paneli, Lobby paneli) veya yerleştirme açıkken Shop aksiyonu bir şey yapmaz.
-- G46: dördüncü sekme "Boosts": üç game pass kartı (MonetizationConfig). Sahip olunanlar "Owned", sıradaki "Buy"
-- (Robux fiyatı GetProductInfo ile, ayrı etikette), kilitliler "Requires" + önceki çarpan, Id 0 ise "Coming soon".
-- "Buy" sunucuya Tier yollar (Remotes.BuyPass); sıra kontrolü ve satın alma penceresi sunucuda. Sonuç PassTier'dan gelir.

local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local MarketplaceService = game:GetService("MarketplaceService")
local StarterGui = game:GetService("StarterGui")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ContainersConfig = require(Shared:WaitForChild("Config"):WaitForChild("ContainersConfig"))
local UpgradesConfig = require(Shared:WaitForChild("Config"):WaitForChild("UpgradesConfig"))
local MountsConfig = require(Shared:WaitForChild("Config"):WaitForChild("MountsConfig"))
local HoseConfig = require(Shared:WaitForChild("Config"):WaitForChild("HoseConfig"))
local DroneConfig = require(Shared:WaitForChild("Config"):WaitForChild("DroneConfig"))
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local MonetizationConfig = require(Shared:WaitForChild("Config"):WaitForChild("MonetizationConfig"))
local SkinsConfig = require(Shared:WaitForChild("Config"):WaitForChild("SkinsConfig"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))
local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local ActionDock = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ActionDock"))
local HUDController = require(script.Parent:WaitForChild("HUDController"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))
local PlacementController = require(script.Parent:WaitForChild("PlacementController"))
local StructureController = require(script.Parent:WaitForChild("StructureController"))

-- UI sabitleri (denge sayısı değildir)
local OPEN_TIME = 0.18
local CLOSE_TIME = 0.12
local DIM = 0.42 -- soluk kart saydamlığı
local BURST_COUNT = 8
local BURST_TIME = 0.7
local CLASSIC_SWATCH = { Color3.fromRGB(165, 165, 165), Color3.fromRGB(125, 125, 125), Color3.fromRGB(90, 90, 90) }

local ERROR_TOAST = { NotEnough = "NotEnough", Max = "MaxLevel" }
local PASS_ERROR_TOAST = { Owned = "PassOwned", Locked = "PassLocked", Unavailable = "PassUnavailable", NotLoaded = "Busy", Busy = "Busy" } -- G46
local TABS = { "Containers", "Upgrades", "Structures", "Boosts", "Looks" }

local ShopController = {}

local player = Players.LocalPlayer
local gui: ScreenGui
local backdrop: GuiButton? = nil
local root: Frame
local leavesValueLabel: TextLabel? = nil
local list: ScrollingFrame
local template: Frame
local upgradeTemplate: Frame
local structureTemplate: Frame
local passTemplate: Frame? -- G46
local structuresFolder: Instance
local pipesFolder: Instance
local pipeCard: Frame? = nil -- G20
local tabButtons: { [string]: TextButton } = {}
local closeButton: TextButton
local popScale: UIScale
local menuContext: InputContext
local closeAction: InputAction
local prompt: ProximityPrompt
local shopAction: InputAction -- G32: Gameplay/Shop
local placementContext: InputContext
local shopButtonGui: ScreenGui? -- G32: telefonda HUD'daki mağaza düğmesi

local cards: { [string]: Frame } = {}
local upgradeCards: { [string]: Frame } = {}
local mountCards: { [string]: Frame } = {} -- G21: Upgrades sekmesinde, UpgradeTemplate ile
local structureCards: { [string]: Frame } = {}
local hoseCard: Frame? = nil -- G44: Upgrades sekmesinde, devenin ardından
local droneCards: { [number]: Frame } = {} -- G47: Upgrades sekmesinde, hortumun ardından
local passCards: { [number]: Frame } = {} -- G46: [Tier]
local passPrices: { [number]: number | false } = {} -- G46: [Tier] = Robux (false = alınamadı), nil = yükleniyor
local awaitingPass = false -- G46: bu oturumda satın alma penceresi açıldı mı (girişteki yüklemede kutlama olmasın)
local rebirthCard: Frame? = nil -- G48: "Coming soon" tanıtım kartı (Boosts sekmesi)
local skinCards: { [string]: Frame } = {} -- G49: Looks sekmesi
local skinHeaders: { Frame } = {} -- G49: bölüm başlıkları
local currentTab = "Containers" -- mağaza açılınca son açık sekme korunur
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
	return string.format("%g", tonumber(string.format("%.2f", n)))
end

local function getLevel(id: string): number
	local v = player:GetAttribute(UpgradesConfig.AttributeName(id))
	return UpgradesConfig.ClampLevel(id, v)
end

-- Etki yüzdesi: "+24%" (FillSpeed için dolum süresi azalması: "-7%")
local function effectText(def: UpgradesConfig.Upgrade, level: number): string
	local m = UpgradesConfig.GetMultiplier(def.Id, level)
	local pct = math.floor(math.abs(m - 1) * 100 + 0.5)
	if pct == 0 then
		return "0%" -- G13: seviye 0'da "-0%" / "+0%" yazmasın
	end
	return (if def.Kind == "Pow" then "-" else "+") .. tostring(pct) .. "%"
end

local function refreshCard(card: Frame, def: ContainersConfig.Container, state: string, leaves: number)
	local buy = card.BuyButton :: TextButton
	local isLocked = state == "Locked"

	(card:FindFirstChild("Name") :: TextLabel).Text = def.DisplayName -- "Name" özelliği çocuğu gölgeler
	-- Oyuncunun Carry / FillSpeed seviyesiyle etkili değer (satın alınca ne alacağını görsün)
	local capacity = UpgradesConfig.ApplyCarry(def.Capacity, getLevel("Carry"), 1)
	local fillTime = def.FillTime * UpgradesConfig.GetMultiplier("FillSpeed", getLevel("FillSpeed"))
	card.CapacityValue.Text = if isLocked then "?" else Format.Number(capacity)
	card.FillValue.Text = if isLocked then "?" else fillText(fillTime)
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
	card.BackgroundTransparency = if state == "Owned" or isLocked then 0.24 else 0
end

local function refreshUpgradeCard(card: Frame, def: UpgradesConfig.Upgrade, leaves: number)
	local level = getLevel(def.Id)
	local price = UpgradesConfig.GetPrice(def.Id, level)
	local isMax = price == nil
	local canAfford = price ~= nil and leaves >= price
	local buy = card.BuyButton :: TextButton

	(card:FindFirstChild("Name") :: TextLabel).Text = def.DisplayName
	card.Desc.Text = def.Description
	card.LevelValue.Text = tostring(level) .. " / " .. tostring(def.MaxLevel)
	card.EffectNow.Text = effectText(def, level)
	card.EffectNext.Visible = not isMax
	card.Arrow.Visible = not isMax
	if not isMax then
		card.EffectNext.Text = effectText(def, level + 1)
	end

	card.PriceIcon.Visible = not isMax
	card.PriceValue.Visible = not isMax
	card.PriceValue.Text = if price then Format.Number(price) else ""

	buy.Visible = not isMax
	buy.Active = not isMax
	buy.Selectable = not isMax
	setBuyTags(buy, if isMax then nil elseif canAfford then "Green" else "Gray")
	card.NeedText.Visible = not isMax and not canAfford
	card.NeedValue.Visible = not isMax and not canAfford
	card.NeedValue.Text = Format.Number(math.max((price or 0) - leaves, 0))

	card.Status.Visible = isMax
	card.Status.Text = "Max"
	card:SetAttribute("State", if isMax then "Max" else "Buy")
end

-- G21: binek kartı (Upgrades sekmesi). Seviye, hız çarpanı ve fiyat ayrı etiketlerde.
local function mountLevel(id: string): number
	return MountsConfig.ClampLevel(id, player:GetAttribute(MountsConfig.AttributeName(id)))
end

local function speedText(id: string, level: number): string
	return "x" .. fillText(MountsConfig.GetSpeedMultiplier(id, level))
end

local function refreshMountCard(card: Frame, def: MountsConfig.Mount, leaves: number)
	local level = mountLevel(def.Id)
	local price = MountsConfig.GetPrice(def.Id, level)
	local isMax = price == nil
	local canAfford = price ~= nil and leaves >= price
	local buy = card.BuyButton :: TextButton

	(card:FindFirstChild("Name") :: TextLabel).Text = def.DisplayName
	card.Desc.Text = def.Description
	card.LevelValue.Text = tostring(level) .. " / " .. tostring(def.MaxLevel)
	card.EffectNow.Text = speedText(def.Id, level)
	card.EffectNext.Visible = not isMax
	card.Arrow.Visible = not isMax
	if not isMax then
		card.EffectNext.Text = speedText(def.Id, level + 1)
	end
	card.PriceIcon.Visible = not isMax
	card.PriceValue.Visible = not isMax
	card.PriceValue.Text = if price then Format.Number(price) else ""
	buy.Visible = not isMax
	buy.Active = not isMax
	buy.Selectable = not isMax
	setBuyTags(buy, if isMax then nil elseif canAfford then "Green" else "Gray")
	card.NeedText.Visible = not isMax and not canAfford
	card.NeedValue.Visible = not isMax and not canAfford
	card.NeedValue.Text = Format.Number(math.max((price or 0) - leaves, 0))
	card.Status.Visible = isMax
	card.Status.Text = "Max"
	card:SetAttribute("State", if isMax then "Max" else "Buy")
end

-- G44: hortum kartı (Upgrades sekmesi). Seviye, uzunluk (stud) ve fiyat ayrı etiketlerde.
local function hoseLevel(): number
	return HoseConfig.ClampLevel(player:GetAttribute(HoseConfig.AttributeName))
end

local function hoseLengthText(level: number): string
	local stats = HoseConfig.Stats(level)
	return if stats then Format.Number(stats.Length) else "0"
end

local function refreshHoseCard(card: Frame, leaves: number)
	local level = hoseLevel()
	local price = HoseConfig.GetPrice(level)
	local isMax = price == nil
	local canAfford = price ~= nil and leaves >= price
	local buy = card.BuyButton :: TextButton

	(card:FindFirstChild("Name") :: TextLabel).Text = HoseConfig.DisplayName
	card.Desc.Text = HoseConfig.Description
	card.LevelValue.Text = tostring(level) .. " / " .. tostring(HoseConfig.MaxLevel)
	card.EffectNow.Text = hoseLengthText(level)
	card.EffectNext.Visible = not isMax
	card.Arrow.Visible = not isMax
	if not isMax then
		card.EffectNext.Text = hoseLengthText(level + 1)
	end
	card.PriceIcon.Visible = not isMax
	card.PriceValue.Visible = not isMax
	card.PriceValue.Text = if price then Format.Number(price) else ""
	buy.Visible = not isMax
	buy.Active = not isMax
	buy.Selectable = not isMax
	setBuyTags(buy, if isMax then nil elseif canAfford then "Green" else "Gray")
	card.NeedText.Visible = not isMax and not canAfford
	card.NeedValue.Visible = not isMax and not canAfford
	card.NeedValue.Text = Format.Number(math.max((price or 0) - leaves, 0))
	card.Status.Visible = isMax
	card.Status.Text = "Max"
	card:SetAttribute("State", if isMax then "Max" else "Buy")
end

-- G47: drone kartı (Upgrades sekmesi). Seviye, depo kapasitesi ve fiyat ayrı etiketlerde; sonraki yuvalar kilitli.
local function droneLevels(): { number }
	return DroneConfig.ParseLevels(player:GetAttribute(DroneConfig.AttributeName))
end

local function droneTankText(level: number): string
	local stats = DroneConfig.Stats(level)
	return if stats then Format.Number(stats.Tank) else "0"
end

local function refreshDroneCard(card: Frame, index: number, levels: { number }, leaves: number)
	local owned = #levels
	local isLocked = index > owned + 1
	local level = if index <= owned then DroneConfig.ClampLevel(levels[index]) else 0
	local price: number? = nil
	if not isLocked then
		price = if index == owned + 1 then DroneConfig.GetBuyPrice(owned) else DroneConfig.GetUpgradePrice(level)
	end
	local isMax = not isLocked and price == nil
	local canBuy = not isLocked and not isMax
	local canAfford = price ~= nil and leaves >= price
	local buy = card.BuyButton :: TextButton

	;(card:FindFirstChild("Name") :: TextLabel).Text = DroneConfig.DisplayName .. " " .. tostring(index)
	card.Desc.Text = DroneConfig.Description
	card.LevelValue.Text = tostring(level) .. " / " .. tostring(DroneConfig.MaxLevel)
	card.EffectNow.Text = droneTankText(level)
	card.EffectNext.Visible = canBuy
	card.Arrow.Visible = canBuy
	if canBuy then
		card.EffectNext.Text = droneTankText(level + 1)
	end

	card.PriceIcon.Visible = canBuy
	card.PriceValue.Visible = canBuy
	card.PriceValue.Text = if canBuy and price then Format.Number(price) else ""

	buy.Visible = canBuy
	buy.Active = canBuy
	buy.Selectable = canBuy
	setBuyTags(buy, if not canBuy then nil elseif canAfford then "Green" else "Gray")
	card.NeedText.Visible = canBuy and not canAfford
	card.NeedValue.Visible = canBuy and not canAfford
	card.NeedValue.Text = Format.Number(math.max((price or 0) - leaves, 0))

	card.Status.Visible = isLocked or isMax
	card.Status.Text = if isLocked then "Locked" else "Max"
	card:SetAttribute("State", if isLocked then "Locked" elseif isMax then "Max" else "Buy")
	setDim(card, isLocked)
	card.BackgroundTransparency = if isLocked then 0.35 else 0
end

-- G19: yapı kartı. Sayılar ayrı etiketlerde: 1. seviye fiyatı, yarıçap, hız, çöldeki sayı / MaxCount.
local function refreshStructureCard(card: Frame, def: StructuresConfig.Kind, leaves: number)
	local stats = StructuresConfig.Stats(def.Id, 1) or {}
	local price = StructuresConfig.Cost(def.Id, 1) or 0
	local count = PlacementController:CountPlaced(def.Id)
	local full = count >= def.MaxCount
	local canAfford = leaves >= price
	local buy = card.BuyButton :: TextButton

	(card:FindFirstChild("Name") :: TextLabel).Text = def.DisplayName
	card.PriceValue.Text = Format.Number(price)
	card.RadiusValue.Text = if stats.Radius then Format.Number(stats.Radius) else "-"
	card.SpeedValue.Text = if stats.WaterPerSecond then Format.Rate(stats.WaterPerSecond) else "-"
	if def.Id == "Canal" or def.Id == "Faucet" then
		-- Boruya bağlı dolum noktası (Kanal / Musluk): bağlanınca kabı burada dolar; geliştirme dolumu hızlandırır.
		card.RadiusLabel.Text = "Refill"
		card.RadiusValue.Text = ""
		card.SpeedLabel.Text = "Speed"
		card.SpeedValue.Text = "+" .. Format.Number(math.floor((stats.FillBonus or 0) * 100 + 0.5)) .. "%"
	elseif def.Id == "WaterTower" then
		-- G44: su kulesi. Tuttuğu su ve saniyede dolum ayrı etiketlerde.
		card.RadiusLabel.Text = "Holds"
		card.RadiusValue.Text = Format.Number(stats.Capacity or 0)
		card.SpeedLabel.Text = "Refill"
		card.SpeedValue.Text = Format.Rate(stats.FillRate or 0)
	end
	card.CountValue.Text = tostring(count) .. " / " .. tostring(def.MaxCount)

	buy.Visible = true
	buy.Active = true
	buy.Selectable = true
	buy.Text = if full then "Find" else "Place"
	setBuyTags(buy, if full then "Green" elseif canAfford then "Green" else "Gray")
	card.NeedText.Visible = not canAfford and not full
	card.NeedValue.Visible = not canAfford and not full
	card.NeedValue.Text = Format.Number(math.max(price - leaves, 0))
	card:SetAttribute("State", if full then "Full" else "Buy")
end

-- G20: boru kartı. Sayılar ayrı etiketlerde: metre başı fiyat, en uzun parça, döşenen / MaxPipes.
local function refreshPipeCard(card: Frame, leaves: number)
	local P = StructuresConfig.Pipe
	local count = PlacementController:CountPlaced("Pipe")
	local full = count >= P.MaxPipes
	local minCost = StructuresConfig.PipeCost(P.MinSegmentLength)
	local canAfford = leaves >= minCost
	local buy = card.BuyButton :: TextButton
	(card:FindFirstChild("Name") :: TextLabel).Text = P.DisplayName
	card.PriceValue.Text = Format.Number(P.PricePerStud)
	card.RadiusLabel.Text = "Per stud"
	card.RadiusValue.Text = ""
	card.SpeedLabel.Text = "Max"
	card.SpeedValue.Text = Format.Number(P.MaxSegmentLength)
	card.CountValue.Text = tostring(count) .. " / " .. tostring(P.MaxPipes)
	buy.Visible = true
	buy.Active = true
	buy.Selectable = true
	setBuyTags(buy, if canAfford and not full then "Green" else "Gray")
	card.NeedText.Visible = not canAfford and not full
	card.NeedValue.Visible = not canAfford and not full
	card.NeedValue.Text = Format.Number(math.max(minCost - leaves, 0))
	card:SetAttribute("State", if full then "Full" else "Buy")
end

-- G46: pass kartı. Çarpan, fiyat (Robux) ve gereken pass ayrı etiketlerde.
local function passTier(): number
	local v = player:GetAttribute(MonetizationConfig.AttributeName)
	return if type(v) == "number" then v else 0
end

local function multText(m: number): string
	return tostring(m) .. "x"
end

local function refreshPassCard(card: Frame, pass: MonetizationConfig.Pass)
	local tier = passTier()
	local available = MonetizationConfig.IsAvailable(pass)
	local state = if pass.Tier <= tier then "Owned" elseif not available then "Soon" elseif pass.Tier == tier + 1 then "Buy" else "Locked"
	local buy = card.BuyButton :: TextButton
	local price = passPrices[pass.Tier]

	;(card:FindFirstChild("Name") :: TextLabel).Text = pass.DisplayName
	card.Desc.Text = pass.Description
	card.MultValue.Text = multText(pass.Multiplier)
	local showPrice = state == "Buy" or state == "Locked"
	card.PriceIcon.Visible = showPrice and type(price) == "number"
	card.PriceValue.Visible = showPrice
	card.PriceValue.Text = if type(price) == "number" then Format.Number(price) elseif price == false then "-" else "..."

	buy.Visible = state == "Buy"
	buy.Active = state == "Buy"
	buy.Selectable = state == "Buy"
	setBuyTags(buy, if state == "Buy" then "Green" else nil)

	local prev = MonetizationConfig.ByTier[pass.Tier - 1]
	local locked = state == "Locked" and prev ~= nil
	card.NeedText.Visible = locked
	card.NeedValue.Visible = locked
	card.NeedValue.Text = if prev then multText(prev.Multiplier) else ""

	card.Status.Visible = state == "Owned" or state == "Soon"
	card.Status.Text = if state == "Owned" then "Owned" else "Coming soon"
	card:SetAttribute("State", state)
	local dim = state == "Locked" or state == "Soon"
	setDim(card, dim)
	card.BackgroundTransparency = if dim then 0.35 else 0
end

-- G49: görünüm kartı (Looks sekmesi). Sahiplik, kuşanma ve fiyat/açılım bilgisi ayrı etiketlerde.
local function ownedSkins(): { [string]: boolean }
	local owned: { [string]: boolean } = {}
	for _, def in SkinsConfig.List do
		if def.Default then
			owned[def.Id] = true
		end
	end
	local raw = player:GetAttribute(SkinsConfig.Attributes.Owned)
	if type(raw) == "string" then
		for id in string.gmatch(raw, "[^,]+") do
			owned[id] = true
		end
	end
	return owned
end

local function equippedSkin(kind: string): string
	local attr = (SkinsConfig.Attributes :: any)[kind]
	local v = if attr then player:GetAttribute(attr) else nil
	if type(v) == "string" and v ~= "" then
		return v
	end
	return SkinsConfig.DefaultByKind[kind] or ""
end

local function refreshSkinCard(card: Frame, def: SkinsConfig.Skin)
	local owned = ownedSkins()
	local isOwned = owned[def.Id] == true
	local isEquipped = equippedSkin(def.Kind) == def.Id
	local leaves = (player:GetAttribute("Leaves") or 0) :: number
	local buy = card.BuyButton :: TextButton

	local state: string
	if isEquipped then
		state = "Equipped"
	elseif isOwned then
		state = "Equip"
	elseif type(def.Price) == "number" and def.Price > 0 then
		state = "Buy"
	else
		state = "Locked"
	end

	local isBuy = state == "Buy"
	local isEquip = state == "Equip"
	local isLocked = state == "Locked"
	local canAfford = isBuy and def.Price ~= nil and leaves >= def.Price
	local unlockInfo = if isLocked and def.Unlock then SkinsConfig.UnlockInfo[def.Unlock] else nil

	;(card:FindFirstChild("Name") :: TextLabel).Text = def.DisplayName
	if isLocked then
		card.Desc.Text = if unlockInfo then unlockInfo.Text else ""
	else
		card.Desc.Text = if def.Default then "" elseif def.Kind == "Container" then "Container look" else "Camel look"
	end

	card.PriceIcon.Visible = isBuy
	card.PriceValue.Visible = isBuy
	card.PriceValue.Text = if isBuy and def.Price then Format.Number(def.Price) else ""

	local showBtn = isBuy or isEquip
	buy.Visible = showBtn
	buy.Active = showBtn
	buy.Selectable = showBtn
	if isEquip then
		buy.Text = "Equip"
		setBuyTags(buy, "Green")
	elseif isBuy then
		buy.Text = "Buy"
		setBuyTags(buy, if canAfford then "Green" else "Gray")
	else
		setBuyTags(buy, nil)
	end

	if isBuy and not canAfford then
		card.NeedText.Visible = true
		card.NeedText.Text = "Need"
		card.NeedValue.Visible = true
		card.NeedValue.Text = Format.Number(math.max((def.Price or 0) - leaves, 0))
	elseif isLocked and unlockInfo then
		card.NeedText.Visible = true
		card.NeedText.Text = "Unlock"
		card.NeedValue.Visible = true
		card.NeedValue.Text = unlockInfo.Value
	else
		card.NeedText.Visible = false
		card.NeedValue.Visible = false
	end

	card.Status.Visible = state == "Equipped" or isLocked
	card.Status.Text = if state == "Equipped" then "Equipped" else "Locked"

	card:SetAttribute("State", state)
	setDim(card, isLocked)
	card.BackgroundTransparency = if isLocked then 0.35 else 0
end

-- G46: Robux fiyatları bir kez istemcide okunur (rehber: fiyat optimizasyonu istemcide doğru fiyatı gösterir).
local pricesRequested = false
local function loadPassPrices(onDone: () -> ())
	if pricesRequested then
		return
	end
	pricesRequested = true
	for _, pass in MonetizationConfig.Passes do
		if MonetizationConfig.IsAvailable(pass) then
			task.spawn(function()
				local ok, info = pcall(MarketplaceService.GetProductInfo, MarketplaceService, pass.GamePassId, Enum.InfoType.GamePass)
				local robux = if ok and type(info) == "table" then info.PriceInRobux else nil
				passPrices[pass.Tier] = if type(robux) == "number" then robux else false
				onDone()
			end)
		end
	end
end

local function render()
	local leaves0 = player:GetAttribute("Leaves") or 0
	if leavesValueLabel then
		leavesValueLabel.Text = Format.Number(math.floor(leaves0 + 0.5))
	end
	if pipeCard then
		refreshPipeCard(pipeCard, leaves0)
		pipeCard.Visible = currentTab == "Structures"
	end
	for _, def in StructuresConfig.List do
		local card = structureCards[def.Id]
		if card then
			refreshStructureCard(card, def, leaves0)
			card.Visible = currentTab == "Structures"
		end
	end
	for _, def in UpgradesConfig.List do
		local card = upgradeCards[def.Id]
		if card then
			refreshUpgradeCard(card, def, leaves0)
			card.Visible = currentTab == "Upgrades"
		end
	end
	for _, def in MountsConfig.List do
		local card = mountCards[def.Id]
		if card then
			refreshMountCard(card, def, leaves0)
			card.Visible = currentTab == "Upgrades"
		end
	end
	if hoseCard then
		refreshHoseCard(hoseCard, leaves0)
		hoseCard.Visible = currentTab == "Upgrades"
	end
	local droneLvls = droneLevels()
	for index = 1, DroneConfig.MaxCount do
		local card = droneCards[index]
		if card then
			refreshDroneCard(card, index, droneLvls, leaves0)
			card.Visible = currentTab == "Upgrades"
		end
	end
	for _, pass in MonetizationConfig.Passes do
		local card = passCards[pass.Tier]
		if card then
			refreshPassCard(card, pass)
			card.Visible = currentTab == "Boosts"
		end
	end
	if rebirthCard then
		rebirthCard.Visible = currentTab == "Boosts" -- G48
	end
	for _, header in skinHeaders do
		header.Visible = currentTab == "Looks"
	end
	for _, def in SkinsConfig.List do
		local card = skinCards[def.Id]
		if card then
			refreshSkinCard(card, def)
			card.Visible = currentTab == "Looks"
		end
	end
	for name, button in tabButtons do
		setBuyTags(button, if name == currentTab then "Green" else "Gray")
	end

	local owned = getOwned()
	local best = getBest(owned)
	local equippedId = player:GetAttribute("Container")
	local leaves = player:GetAttribute("Leaves") or 0
	local nextDef = if best then ContainersConfig.GetNext(best.Id) else nil
	for _, def in ContainersConfig.List do
		local card = cards[def.Id]
		if card then
			card.Visible = currentTab == "Containers"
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
		AudioController.Purchase()
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(ERROR_TOAST[reason] or "PurchaseFailed")
		render()
	end
end

local function ensureScale(label: GuiObject): UIScale
	local scale = label:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	scale.Parent = label
	return scale
end

local function onBuyUpgrade(def: UpgradesConfig.Upgrade)
	if pending then
		return
	end
	local card = upgradeCards[def.Id]
	if not card or card:GetAttribute("State") ~= "Buy" then
		return
	end
	local price = UpgradesConfig.GetPrice(def.Id, getLevel(def.Id))
	if price and (player:GetAttribute("Leaves") or 0) < price then
		HUDController:Toast("NotEnough")
		return
	end
	pending = true
	local buy = card.BuyButton :: TextButton
	buy.Active = false
	setBuyTags(buy, "Gray")

	local remote = ReplicatedStorage.Remotes.BuyUpgrade :: RemoteFunction
	local ok, result = pcall(function()
		return remote:InvokeServer(def.Id)
	end)
	pending = false

	if ok and type(result) == "table" and result.Ok == true then
		render()
		UIAnim.Pop(ensureScale(card.LevelValue), 0.35)
		AudioController.Purchase()
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(ERROR_TOAST[reason] or "PurchaseFailed")
		render()
	end
end

-- G20: boru kartının "Place"ı boru moduna girer (her parçanın ücreti onayda, sunucuda).
local function onPlacePipe()
	if pending then
		return
	end
	local P = StructuresConfig.Pipe
	if PlacementController:CountPlaced("Pipe") >= P.MaxPipes then
		HUDController:Toast("Limit")
		return
	end
	if (player:GetAttribute("Leaves") or 0) < StructuresConfig.PipeCost(P.MinSegmentLength) then
		HUDController:Toast("NotEnough")
		return
	end
	ShopController:Close()
	PlacementController:BeginPipe()
end

-- "Place" / sınır doluysa "Find": sınır doluysa mağazayı kapatıp kurulu yapıları altın ışıkla parlatır.
local function onPlace(def: StructuresConfig.Kind)
	if pending then
		return
	end
	if PlacementController:CountPlaced(def.Id) >= def.MaxCount then
		ShopController:Close()
		local found = StructureController.LocateKind(def.Id)
		HUDController:Toast(if found > 0 then "LimitLocate" else "Limit")
		return
	end
	local price = StructuresConfig.Cost(def.Id, 1) or 0
	if (player:GetAttribute("Leaves") or 0) < price then
		HUDController:Toast("NotEnough")
		return
	end
	ShopController:Close()
	PlacementController:Begin(def.Id)
end

local function onBuyMount(def: MountsConfig.Mount)
	if pending then
		return
	end
	local card = mountCards[def.Id]
	if not card or card:GetAttribute("State") ~= "Buy" then
		return
	end
	local price = MountsConfig.GetPrice(def.Id, mountLevel(def.Id))
	if price and (player:GetAttribute("Leaves") or 0) < price then
		HUDController:Toast("NotEnough")
		return
	end
	pending = true
	local buy = card.BuyButton :: TextButton
	buy.Active = false
	setBuyTags(buy, "Gray")
	local remote = ReplicatedStorage.Remotes.BuyMount :: RemoteFunction
	local ok, result = pcall(function()
		return remote:InvokeServer(def.Id)
	end)
	pending = false
	if ok and type(result) == "table" and result.Ok == true then
		render()
		UIAnim.Pop(ensureScale(card.LevelValue), 0.35)
		AudioController.Purchase()
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(ERROR_TOAST[reason] or "PurchaseFailed")
		render()
	end
end

-- G44: hortum satın alma / geliştirme
local function onBuyHose()
	if pending then
		return
	end
	local card = hoseCard
	if not card or card:GetAttribute("State") ~= "Buy" then
		return
	end
	local price = HoseConfig.GetPrice(hoseLevel())
	if price and (player:GetAttribute("Leaves") or 0) < price then
		HUDController:Toast("NotEnough")
		return
	end
	pending = true
	local buy = card.BuyButton :: TextButton
	buy.Active = false
	setBuyTags(buy, "Gray")
	local remote = ReplicatedStorage.Remotes.BuyHose :: RemoteFunction
	local ok, result = pcall(function()
		return remote:InvokeServer()
	end)
	pending = false
	if ok and type(result) == "table" and result.Ok == true then
		render()
		UIAnim.Pop(ensureScale(card.LevelValue), 0.35)
		AudioController.Purchase()
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(ERROR_TOAST[reason] or "PurchaseFailed")
		render()
	end
end

-- G47: drone satın alma / geliştirme
local function onBuyDrone(index: number)
	if pending then
		return
	end
	local card = droneCards[index]
	if not card or card:GetAttribute("State") ~= "Buy" then
		return
	end
	local levels = droneLevels()
	local owned = #levels
	local price = if index == owned + 1
		then DroneConfig.GetBuyPrice(owned)
		elseif index <= owned then DroneConfig.GetUpgradePrice(levels[index])
		else nil
	if price and (player:GetAttribute("Leaves") or 0) < price then
		HUDController:Toast("NotEnough")
		return
	end
	pending = true
	local buy = card.BuyButton :: TextButton
	buy.Active = false
	setBuyTags(buy, "Gray")
	local remote = ReplicatedStorage.Remotes.BuyDrone :: RemoteFunction
	local ok, result = pcall(function()
		return remote:InvokeServer(index)
	end)
	pending = false
	if ok and type(result) == "table" and result.Ok == true then
		render()
		UIAnim.Pop(ensureScale(card.LevelValue), 0.35)
		AudioController.Purchase()
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(ERROR_TOAST[reason] or "PurchaseFailed")
		render()
	end
end

-- G46: sıradaki pass'i iste. Sunucu sırayı doğrular ve Roblox satın alma penceresini açar;
-- sonuç PassTier attribute'u ile gelir (kutlama orada).
local function onBuyPass(pass: MonetizationConfig.Pass)
	if pending then
		return
	end
	local card = passCards[pass.Tier]
	if not card or card:GetAttribute("State") ~= "Buy" then
		return
	end
	pending = true
	local remote = ReplicatedStorage.Remotes:FindFirstChild("BuyPass") :: RemoteFunction?
	local ok, result = false, nil
	if remote then
		ok, result = pcall(function()
			return remote:InvokeServer(pass.Tier)
		end)
	end
	pending = false
	if ok and type(result) == "table" and result.Ok == true then
		awaitingPass = true
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(PASS_ERROR_TOAST[reason] or "PurchaseFailed")
		render()
	end
end

-- G49: görünüm satın alma / kuşanma
local function onSkinAction(def: SkinsConfig.Skin, action: string)
	if pending then
		return
	end
	local card = skinCards[def.Id]
	if not card or card:GetAttribute("State") ~= action then
		return
	end
	if action == "Buy" then
		local price = def.Price or 0
		if (player:GetAttribute("Leaves") or 0) < price then
			HUDController:Toast("NotEnough")
			return
		end
	end
	pending = true
	local buy = card.BuyButton :: TextButton
	buy.Active = false
	setBuyTags(buy, "Gray")

	local remote = ReplicatedStorage.Remotes:FindFirstChild("SkinAction") :: RemoteFunction?
	local ok, result = false, nil
	if remote then
		ok, result = pcall(function()
			return remote:InvokeServer(action, def.Id)
		end)
	end
	pending = false

	if ok and type(result) == "table" and result.Ok == true then
		render()
		if action == "Buy" then
			celebrate(card)
			AudioController.Purchase()
		end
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
	for _, def in UpgradesConfig.List do
		local card = upgradeTemplate:Clone()
		card.Name = "Upgrade_" .. def.Id
		card.LayoutOrder = 100 + def.Order
		card.Visible = false
		card.Parent = list
		upgradeCards[def.Id] = card
		;(card.BuyButton :: TextButton).Activated:Connect(function()
			onBuyUpgrade(def)
		end)
	end
	for _, def in MountsConfig.List do
		local card = upgradeTemplate:Clone()
		card.Name = "Mount_" .. def.Id
		card.LayoutOrder = 150 + def.Order
		card.Visible = false
		card.Parent = list
		mountCards[def.Id] = card
		;(card.BuyButton :: TextButton).Activated:Connect(function()
			onBuyMount(def)
		end)
	end
	do
		local card = upgradeTemplate:Clone()
		card.Name = "Hose"
		card.LayoutOrder = 180
		card.Visible = false
		card.Parent = list
		hoseCard = card
		;(card.BuyButton :: TextButton).Activated:Connect(onBuyHose)
	end
	-- G47: dron kartları (Upgrades sekmesinde, hortumun ardından)
	for index = 1, DroneConfig.MaxCount do
		local card = upgradeTemplate:Clone()
		card.Name = "Drone_" .. tostring(index)
		card.LayoutOrder = 190 + index
		card.Visible = false
		card.Parent = list
		droneCards[index] = card
		;(card.BuyButton :: TextButton).Activated:Connect(function()
			onBuyDrone(index)
		end)
	end
	for _, def in StructuresConfig.List do
		local card = structureTemplate:Clone()
		card.Name = "Structure_" .. def.Id
		card.LayoutOrder = 200 + def.Order
		card.Visible = false
		card.Parent = list
		structureCards[def.Id] = card
		;(card.BuyButton :: TextButton).Activated:Connect(function()
			onPlace(def)
		end)
	end
	-- G46: pass kartları (Boosts sekmesi)
	if passTemplate then
		for _, pass in MonetizationConfig.Passes do
			local card = passTemplate:Clone()
			card.Name = "Pass_" .. tostring(pass.Tier)
			card.LayoutOrder = 300 + pass.Tier
			card.Visible = false
			card.Parent = list
			passCards[pass.Tier] = card
			;(card.BuyButton :: TextButton).Activated:Connect(function()
				onBuyPass(pass)
			end)
		end
		-- G48: Rebirth tanıtımı. Satın alınamaz, sadece "Coming soon" (mantık yok). Pass kartının kopyası, fiyat/çarpan gizli.
		local rebirth = passTemplate:Clone()
		rebirth.Name = "Rebirth"
		rebirth.LayoutOrder = 399
		rebirth.Visible = false
		for _, name in { "PriceIcon", "PriceValue", "MultLabel", "MultValue", "NeedText", "NeedValue", "BuyButton" } do
			local part = rebirth:FindFirstChild(name) :: GuiObject?
			if part then
				part.Visible = false
			end
		end
		;(rebirth:FindFirstChild("Name") :: TextLabel).Text = "Rebirth"
		rebirth.Desc.Text = "Start a new desert with a lasting bonus."
		rebirth.Status.Text = "Coming soon"
		rebirth.Status.Visible = true
		setDim(rebirth, true)
		rebirth.BackgroundTransparency = 0.35
		rebirth.Parent = list
		rebirthCard = rebirth
		-- G49: görünüm bölüm başlıkları ve kartları (Looks sekmesi)
		local function addSkinHeader(text: string, layoutOrder: number)
			local header = Instance.new("Frame")
			header.Name = "SkinHeader_" .. tostring(layoutOrder)
			header.BackgroundTransparency = 1
			header.Size = UDim2.new(1, 0, 0, 36)
			header.LayoutOrder = layoutOrder
			header.Visible = false
			local nameTpl = passTemplate:FindFirstChild("Name")
			if nameTpl and nameTpl:IsA("TextLabel") then
				local label = nameTpl:Clone()
				label.Text = text
				label.Position = UDim2.new(0.02, 0, 0, 0)
				label.Size = UDim2.new(0.96, 0, 1, 0)
				label.Parent = header
			end
			header.Parent = list
			table.insert(skinHeaders, header)
		end
		addSkinHeader("Container looks", 500)
		addSkinHeader("Camel looks", 600)

		for _, def in SkinsConfig.List do
			local card = passTemplate:Clone()
			card.Name = "Skin_" .. def.Id
			card.LayoutOrder = (if def.Kind == "Container" then 500 else 600) + (def.Order or 0)
			card.Visible = false
			-- Fiyat Leaves ile: pass kartının Robux simgesi yerine kap kartındaki yaprak simgesi
			local icon = card:FindFirstChild("PriceIcon") :: TextLabel?
			local leafIcon = template:FindFirstChild("PriceIcon") :: TextLabel?
			if icon and leafIcon then
				icon.Text = leafIcon.Text
				for _, tag in { "Dark", "Leaf", "Text" } do
					CollectionService:RemoveTag(icon, tag)
				end
				for _, tag in CollectionService:GetTags(leafIcon) do
					CollectionService:AddTag(icon, tag)
				end
			end
			for _, childName in { "MultLabel", "MultValue" } do
				local part = card:FindFirstChild(childName) :: GuiObject?
				if part then
					part.Visible = false
				end
			end

			local swatch = Instance.new("Frame")
			swatch.Name = "Swatch"
			swatch.BackgroundTransparency = 1
			swatch.Size = UDim2.fromOffset(84, 24)
			swatch.Position = UDim2.new(0.04, 0, 0.62, 0)
			local layout = Instance.new("UIListLayout")
			layout.FillDirection = Enum.FillDirection.Horizontal
			layout.Padding = UDim.new(0, 4)
			layout.Parent = swatch
			local colors = if def.Default then CLASSIC_SWATCH else SkinsConfig.GetSwatch(def)
			for i = 1, math.min(#colors, 3) do
				local chip = Instance.new("Frame")
				chip.Name = "Color" .. tostring(i)
				chip.Size = UDim2.fromOffset(24, 24)
				chip.BackgroundColor3 = colors[i]
				chip.BorderSizePixel = 0
				Instance.new("UICorner").Parent = chip
				chip.Parent = swatch
			end
			swatch.Parent = card

			card.Parent = list
			skinCards[def.Id] = card
			;(card.BuyButton :: TextButton).Activated:Connect(function()
				local state = card:GetAttribute("State")
				if state == "Buy" then
					onSkinAction(def, "Buy")
				elseif state == "Equip" then
					onSkinAction(def, "Equip")
				end
			end)
		end
	end
	-- G20: boru kartı yapıların başında
	local card = structureTemplate:Clone()
	card.Name = "Structure_Pipe"
	card.LayoutOrder = 200
	card.Visible = false
	card.Parent = list
	pipeCard = card
	;(card.BuyButton :: TextButton).Activated:Connect(onPlacePipe)
end

local function setTab(name: string)
	if currentTab == name then
		return
	end
	AudioController.PlayClick()
	currentTab = name
	list.CanvasPosition = Vector2.zero
	render()
	if GuiService.SelectedObject and UserInputService.PreferredInput == Enum.PreferredInput.Gamepad then
		GuiService.SelectedObject = tabButtons[name]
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
		local target: GuiObject = tabButtons[currentTab] or closeButton
		if currentTab == "Boosts" then
			for _, pass in MonetizationConfig.Passes do
				local card = passCards[pass.Tier]
				if card and card:GetAttribute("State") == "Buy" then
					target = card.BuyButton
					break
				end
			end
			GuiService.SelectedObject = target
			return
		end
		if currentTab == "Looks" then
			local ordered: { Frame } = {}
			for _, card in skinCards do
				table.insert(ordered, card)
			end
			table.sort(ordered, function(a, b)
				return a.LayoutOrder < b.LayoutOrder
			end)
			for _, card in ordered do
				local buy = card.BuyButton :: TextButton
				if buy.Selectable then
					target = buy
					break
				end
			end
			GuiService.SelectedObject = target
			return
		end
		local group: { [string]: Frame } = if currentTab == "Upgrades" then upgradeCards elseif currentTab == "Structures" then structureCards else cards
		local order: { { Id: string } } = if currentTab == "Upgrades" then UpgradesConfig.List elseif currentTab == "Structures" then StructuresConfig.List else ContainersConfig.List
		local mountGroup = if currentTab == "Upgrades" then mountCards else {}
		for _, def in order do
			local card = group[def.Id]
			if card and card:GetAttribute("State") == "Buy" and (card.BuyButton :: TextButton).Selectable then
				target = card.BuyButton
				break
			end
		end
		if target == tabButtons[currentTab] and currentTab == "Upgrades" and hoseCard and hoseCard:GetAttribute("State") == "Buy" then
			target = hoseCard.BuyButton -- G44 (devenin önüne geçmesin diye sona bırakıldı: aşağıdaki döngü üstüne yazar)
		end
		if target == tabButtons[currentTab] or (hoseCard and target == hoseCard.BuyButton) then
			for _, def in MountsConfig.List do
				local card = mountGroup[def.Id]
				if card and card:GetAttribute("State") == "Buy" and (card.BuyButton :: TextButton).Selectable then
					target = card.BuyButton
					break
				end
			end
		end
		GuiService.SelectedObject = target
	end)
end

-- G32: Roblox oyuncu listesi gizlenir (Tab mağazayı açar, Leaves zaten HUD'da). CoreGui hazır olmadan
-- çağrı hata verebilir, birkaç kez denenir.
local function hidePlayerList()
	task.spawn(function()
		for _ = 1, 20 do
			if pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.PlayerList, false) then
				return
			end
			task.wait(0.5)
		end
	end)
end

-- Eski yüzen mağaza dairesi gizlenir; mağaza alt-sol ActionDock'ta görünür.
local function refreshShopButton()
	if shopButtonGui then
		shopButtonGui.Enabled = false
	end
	local blocked = menuContext.Enabled or placementContext.Enabled
	ActionDock.Update("Shop", {
		Visible = not blocked,
	})
end

function ShopController:Open()
	if isOpen then
		return
	end
	isOpen = true
	AudioController.PlayPanel(true)
	loadPassPrices(function()
		if isOpen then
			render()
		end
	end)
	openToken += 1
	render()
	menuContext.Enabled = true
	if backdrop then
		backdrop.Visible = true
	end
	root.Visible = true
	list.CanvasPosition = Vector2.zero
	if GuiService.ReducedMotionEnabled then
		popScale.Scale = 1
	else
		popScale.Scale = 0.94
		UIAnim.Tween(popScale, OPEN_TIME, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	end
	focusEntry()
end

function ShopController:Close()
	if not isOpen then
		return
	end
	isOpen = false
	AudioController.PlayPanel(false)
	openToken += 1
	local token = openToken
	menuContext.Enabled = false
	GuiService.SelectedObject = nil
	if backdrop then
		backdrop.Visible = false
	end
	if GuiService.ReducedMotionEnabled then
		root.Visible = false
		return
	end
	UIAnim.Tween(popScale, CLOSE_TIME, { Scale = 0.94 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In).Completed:Once(function()
		if openToken == token then
			root.Visible = false
		end
	end)
end

function ShopController:Init()
	local playerGui = player:WaitForChild("PlayerGui")
	gui = playerGui:WaitForChild("Shop") :: ScreenGui
	backdrop = gui:FindFirstChild("Backdrop") :: GuiButton?
	root = gui:WaitForChild("Root") :: Frame
	list = root:WaitForChild("List") :: ScrollingFrame
	template = gui:WaitForChild("CardTemplate") :: Frame
	upgradeTemplate = gui:WaitForChild("UpgradeTemplate") :: Frame
	structureTemplate = gui:WaitForChild("StructureTemplate") :: Frame
	passTemplate = gui:WaitForChild("PassTemplate", 10) :: Frame? -- G46
	structuresFolder = workspace:WaitForChild("Map"):WaitForChild("Structures")
	pipesFolder = workspace:WaitForChild("Map"):WaitForChild("Pipes")
	local tabsFrame = root:WaitForChild("Tabs")
	for _, name in TABS do
		tabButtons[name] = tabsFrame:WaitForChild("Tab_" .. name, 10) :: TextButton
	end
	local header = root:WaitForChild("Header")
	closeButton = header:WaitForChild("CloseButton") :: TextButton
	local pill = header:FindFirstChild("LeavesPill")
	leavesValueLabel = if pill then pill:FindFirstChild("Value") :: TextLabel? else nil
	popScale = root:WaitForChild("Pop") :: UIScale
	-- Gamepad odağını mağaza penceresi içinde tut
	root.SelectionGroup = true
	root.SelectionBehaviorUp = Enum.SelectionBehavior.Stop
	root.SelectionBehaviorDown = Enum.SelectionBehavior.Stop
	root.SelectionBehaviorLeft = Enum.SelectionBehavior.Stop
	root.SelectionBehaviorRight = Enum.SelectionBehavior.Stop
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	closeAction = menuContext:WaitForChild("Close") :: InputAction
	placementContext = contexts:WaitForChild("Placement") :: InputContext
	shopAction = contexts:WaitForChild("Gameplay"):WaitForChild("Shop") :: InputAction
	shopButtonGui = playerGui:WaitForChild("ShopButton", 10) :: ScreenGui?
	local map = workspace:WaitForChild("Map")
	local counter = map:WaitForChild("Shop"):WaitForChild("Counter") :: BasePart
	prompt = counter:WaitForChild("ProximityPrompt") :: ProximityPrompt
end

function ShopController:Start()
	buildCards()
	for name, button in tabButtons do
		button.Activated:Connect(function()
			setTab(name)
		end)
	end
	render()

	prompt.Triggered:Connect(function()
		ShopController:Open()
	end)
	-- Yapı sayısı değişince (yerleştirme / kaldırma) Structures kartları güncellensin
	local function onStructuresChanged()
		if isOpen then
			render()
		end
	end
	structuresFolder.ChildAdded:Connect(onStructuresChanged)
	structuresFolder.ChildRemoved:Connect(onStructuresChanged)
	pipesFolder.ChildAdded:Connect(onStructuresChanged)
	pipesFolder.ChildRemoved:Connect(onStructuresChanged)
	closeButton.Activated:Connect(function()
		ShopController:Close()
	end)
	if backdrop then
		backdrop.Visible = false
		backdrop.Activated:Connect(function()
			ShopController:Close()
		end)
	end
	ActionDock.Register({
		Id = "Shop",
		Order = 1,
		Label = "Shop",
		KeyDesktop = "Tab",
		Visible = true,
		OnActivate = function()
			if isOpen then
				ShopController:Close()
			elseif not menuContext.Enabled and not placementContext.Enabled then
				ShopController:Open()
			end
		end,
	})
	closeAction.Pressed:Connect(function()
		ShopController:Close()
	end)
	-- Escape Roblox menüsünü açar; mağaza da kapansın
	GuiService.MenuOpened:Connect(function()
		ShopController:Close()
	end)

	local watched = { "Leaves", "OwnedContainers", "Container" }
	for _, def in UpgradesConfig.List do
		table.insert(watched, UpgradesConfig.AttributeName(def.Id))
	end
	table.insert(watched, MountsConfig.AttributeName("Camel"))
	table.insert(watched, HoseConfig.AttributeName) -- G44
	table.insert(watched, DroneConfig.AttributeName) -- G47
	table.insert(watched, MonetizationConfig.AttributeName) -- G46
	table.insert(watched, SkinsConfig.Attributes.Owned) -- G49
	table.insert(watched, SkinsConfig.Attributes.Container)
	table.insert(watched, SkinsConfig.Attributes.Camel)
	for _, attr in watched do
		player:GetAttributeChangedSignal(attr):Connect(function()
			if isOpen then
				render()
			end
		end)
	end

	-- G46: pass alınınca kartında kutlama (sonuç sunucudan PassTier ile gelir)
	local lastTier = passTier()
	player:GetAttributeChangedSignal(MonetizationConfig.AttributeName):Connect(function()
		local tier = passTier()
		if tier > lastTier and awaitingPass then
			awaitingPass = false
			local card = passCards[tier]
			if card and isOpen then
				render()
				celebrate(card)
			end
			AudioController.Purchase()
		end
		lastTier = tier
	end)

	-- G32: Tab / gamepad / telefon düğmesi ile aç-kapat (mağaza her yerden açılır, tezgâha uzaklık kapatmaz)
	shopAction.Pressed:Connect(function()
		if UserInputService:GetFocusedTextBox() then
			return
		end
		if isOpen then
			ShopController:Close()
		elseif not menuContext.Enabled and not placementContext.Enabled then
			ShopController:Open()
		end
	end)
	menuContext:GetPropertyChangedSignal("Enabled"):Connect(refreshShopButton)
	placementContext:GetPropertyChangedSignal("Enabled"):Connect(refreshShopButton)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refreshShopButton)
	refreshShopButton()
	hidePlayerList()

	-- Gamepad'e geçilince odak ver
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(function()
		if isOpen and GuiService.SelectedObject == nil then
			focusEntry()
		end
	end)
end

return ShopController
