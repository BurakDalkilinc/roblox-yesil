-- HUDController (G05): Leaves sayacı, kap paneli, bölge paneli, toast ve afiş.
-- HUD sadece gösterir: hiçbir değer hesaplanmaz veya sunucuya gönderilmez.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ContainersConfig = require(Shared:WaitForChild("Config"):WaitForChild("ContainersConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
local MonetizationConfig = require(Shared:WaitForChild("Config"):WaitForChild("MonetizationConfig"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))
local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local Notify = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Notify") :: RemoteEvent

-- UI sabitleri (denge sayısı değildir)
local COUNT_TIME = 0.3 -- Leaves sayma süresi
local FILL_TWEEN = 0.2 -- su çubuğu akışı
local TOAST_TIME = 1.5
local FLOAT_MERGE = 0.25 -- "+N" birleştirme penceresi
local FLOAT_TIME = 0.9
local BANNER_TIME = 2.5
local HOSE_NAME = "Hose" -- G44b: hortum takılıyken kap panelinin başlığı
local HINT_HIDE_POURED = 50 -- bu kadar su dökülünce ipucu gizlenir (TotalPoured)
local ZONE_POLL = 0.1
local POP_INTERVAL = 1.2 -- Leaves sayacı pop'unun en sık tekrarı (pasif gelir her saniye gelir)

local TOAST_TEXT = {
	Empty = "Your container is empty",
	NotInZone = "Aim at a zone to pour",
	ZoneComplete = "This zone is already green",
	NotEnough = "Not enough Leaves",
	PurchaseFailed = "Purchase failed",
	MaxLevel = "Max level",
	NewContainer = "New container available!",
	-- G17: yapılar
	TooFar = "Move closer",
	ReadOnly = "Only in your own desert",
	Built = "Built!",
	Upgraded = "Upgraded!",
	Changed = "Already upgraded",
	-- G19: serbest yerleştirme
	Placed = "Placed!",
	Removed = "Removed",
	Outside = "Place it on a zone",
	TooFarPlace = "Too far away",
	Overlap = "Too close to another structure",
	Limit = "Limit reached",
	NotOwner = "Only the builder can remove it",
	Busy = "Please wait",
	-- G20: boru
	NoStart = "Start at the oasis or a pipe end",
	TooShort = "Too short",
	TooLong = "Too long",
	Water = "Can't go through the water",
	Connected = "Connected!",
	-- G21: deve ve deve çadırı
	NoMount = "Buy a camel in the shop",
	CamelRecalled = "Camel returned to camp!",
	-- G30: lobiye dönüş
	NoLobby = "Not available here",
	TeleportFailed = "Teleport failed. Try again.",
	-- G40: görevler
	QuestDone = "Quest complete!",
	TeamQuestDone = "Team quest complete!", -- G45
	-- G41: hava
	RainComing = "Rain is coming!",
	RainStarted = "It's raining!",
	RainEnded = "The rain stopped",
	-- G42: kum fırtınası
	StormComing = "Sandstorm is coming!",
	StormStarted = "Sandstorm! Green edges are drying.",
	StormEnded = "The sandstorm passed",
	-- G44: hortum
	NoHose = "Buy a hose in the shop",
	NoHoseSource = "Stand by the oasis or a connected canal",
	HoseAttached = "Hose attached!",
	HoseSnapped = "The hose is too short. It snapped back.",
	HoseLost = "The canal lost its water",
	-- G47: dron
	NoDrone = "Buy a drone in the shop",
	NoDroneZone = "Stand inside a zone to send a drone",
	DroneZoneDone = "This zone is already green",
	DroneSent = "Drone sent!",
	DroneRecalled = "Drone called back",
	DroneDone = "Your drone finished a zone",
	-- G48: günlük giriş ödülü ve Rebirth tanıtımı
	DailyReward = "Daily reward collected!",
	RebirthSoon = "Rebirth is coming soon!",
	-- G49: görünümler
	SkinUnlocked = "New look unlocked!",
	-- G46: Robux paketleri
	PassOwned = "You already have this boost",
	PassLocked = "Get the previous boost first",
	PassUnavailable = "Coming soon",
}

local HUDController = {}

local player = Players.LocalPlayer
local hud: ScreenGui
local notifications: ScreenGui -- toast, "+N" ve afiş; DisplayOrder 10, her zaman en üstte
local ui = {}
local shownLeaves = 0
local displayedLeaves = 0 -- ekranda o an görünen sayı (sayma sürerken hedeften farklı)
local lastPop = 0
local pulseTween: Tween? = nil
local activeToasts = {} -- [key] = { Frame, ExpireAt }
local pendingFloat = 0
local floatScheduled = false
local bannerToken = 0
local announced = {} -- [kapId] = true; "yeni kap" toast'u kap başına bir kez

local function fmt(n: number): string
	return Format.Number(math.floor(n + 0.5))
end

-- ===== Leaves =====
local function updateLeaves(instant: boolean)
	local leaves = player:GetAttribute("Leaves") or 0
	-- Sık güncellemede (pasif gelir her saniye) sayma ekrandaki değerden devam eder, geri sıçramaz.
	local from = displayedLeaves
	local gained = leaves - shownLeaves
	shownLeaves = leaves
	if instant or leaves == from then
		displayedLeaves = leaves
		ui.LeavesValue.Text = fmt(leaves)
	else
		UIAnim.CountTo(ui.LeavesValue, from, leaves, COUNT_TIME, function(v)
			displayedLeaves = v
			return fmt(v)
		end)
		-- Pop sık güncellemede göz yormasın: en çok POP_INTERVAL'da bir
		local now = os.clock()
		if gained > 0 and now - lastPop >= POP_INTERVAL then
			lastPop = now
			UIAnim.Pop(ui.LeavesPop, 0.12)
		end
	end
end

-- ===== Pasif gelir (G22) =====
local function updateIncome()
	if not ui.Income then
		return
	end
	local income = workspace:GetAttribute("IncomePerSecond") or 0
	-- Yerleştirme bilgi çubuğu açıkken (aynı yere denk gelir) etiket gizlenir
	local placing = ui.PlacementInfo ~= nil and ui.PlacementInfo.Visible
	ui.Income.Visible = income > 0 and not placing
	if income > 0 then
		ui.IncomeValue.Text = "+" .. Format.Rate(income) -- G24: küçük gelir (0.02/s)
	end
end

-- ===== Robux paketi rozeti (G46) =====
-- Leaves sayacının sağında: aktif pass çarpanı ("Boost" + "8x"). Pass yoksa gizli.
local function updatePassBadge()
	local badge = ui.PassBadge
	if not badge then
		return
	end
	local tier = player:GetAttribute(MonetizationConfig.AttributeName)
	local m = MonetizationConfig.GetMultiplier(if type(tier) == "number" then tier else 0)
	badge.Visible = m > 1
	local mult = badge:FindFirstChild("Multiplier") :: TextLabel?
	if mult then
		mult.Text = tostring(m) .. "x"
	end
end

-- ===== Kap paneli =====
local function updateContainer()
	-- G44b: hortum takılıyken panel kabı değil hortumu gösterir (su sınırsız: sayı yok, çubuk dolu)
	local hose = player:GetAttribute("HoseOn") == true
	local id = player:GetAttribute("Container")
	local def = if id then ContainersConfig.ById[id] else nil
	ui.ContainerName.Text = if hose then HOSE_NAME elseif def then def.DisplayName else ""
	ui.WaterCount.Visible = not hose
	local capacity = player:GetAttribute("Capacity") or 0
	local water = player:GetAttribute("Water") or 0
	-- G41: yağmur bitince kapta kalan fazla su sayıda "kapasite / kapasite" görünür (su yine de dökülebilir)
	ui.WaterCount.Text = Format.Number(math.floor(math.min(water, capacity))) .. " / " .. Format.Number(capacity)
	local ratio = if hose then 1 elseif capacity > 0 then math.clamp(water / capacity, 0, 1) else 0
	UIAnim.Tween(ui.WaterFill, FILL_TWEEN, { Size = UDim2.fromScale(ratio, 1) }, Enum.EasingStyle.Linear)

	local full = not hose and capacity > 0 and water >= capacity
	ui.Hint.Text = if hose or full then "Pour it on a zone" else "Fill up at the oasis or a canal"
	ui.Hint.Visible = (player:GetAttribute("TotalPoured") or 0) < HINT_HIDE_POURED

	-- Dolunca hafif vaha parıltısı (ReducedMotion açıksa durağan)
	if full and not GuiService.ReducedMotionEnabled and not pulseTween then
		pulseTween = game:GetService("TweenService"):Create(ui.WaterFill, TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { BackgroundColor3 = Color3.fromRGB(96, 238, 228) })
		pulseTween:Play()
	elseif (not full or GuiService.ReducedMotionEnabled) and pulseTween then
		pulseTween:Cancel()
		pulseTween = nil
		ui.WaterFill.BackgroundColor3 = ui.WaterFillColor
	end

	-- Pour butonu: boşken soluk
	if ui.PourButton then
		local empty = not hose and water < 1
		ui.PourButton.BackgroundTransparency = if empty then 0.55 else 0
		ui.PourButton.TextTransparency = if empty then 0.4 else 0
	end
end

-- ===== Bölge paneli =====
local function findZoneAt(position: Vector3): Model?
	local zones = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Zones")
	if not zones then
		return nil
	end
	for _, zone in zones:GetChildren() do
		local bounds = zone:FindFirstChild("Bounds")
		if bounds and bounds:IsA("BasePart") then
			local rel = bounds.CFrame:PointToObjectSpace(position)
			local half = bounds.Size / 2
			if math.abs(rel.X) <= half.X and math.abs(rel.Y) <= half.Y and math.abs(rel.Z) <= half.Z then
				return zone :: Model
			end
		end
	end
	return nil
end

local function updateZonePanel()
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local zone = if root then findZoneAt((root :: BasePart).Position) else nil
	local panel = ui.ZonePanel
	if not zone then
		panel.Visible = false
		return
	end
	panel.Visible = true
	local id = zone:GetAttribute("ZoneId")
	local def = if id then ZonesConfig.ById[id] else nil
	ui.ZoneName.Text = if def then def.DisplayName else zone.Name
	-- Yüzde, tamamlanma hedefine göre (G10): %90 su = %100 / Complete.
	local target = ZonesConfig.GetTarget(zone:GetAttribute("Required") or 1)
	local progress = zone:GetAttribute("Progress") or 0
	local completed = zone:GetAttribute("Completed") == true
	local ratio = if completed then 1 else math.clamp(progress / target, 0, 1)
	if completed then
		ui.ZoneStatus.Text = "Complete"
	else
		ui.ZoneStatus.Text = string.format("%d%%", math.floor(ratio * 100))
	end
	ui.ZoneProgress.Text = Format.Number(if completed then target else progress) .. " / " .. Format.Number(target)
	UIAnim.Tween(ui.ZoneFill, 0.2, { Size = UDim2.fromScale(ratio, 1) })
end

-- ===== Toast =====
local function showToast(key: string, message: string)
	local now = os.clock()
	local active = activeToasts[key]
	if active then
		active.ExpireAt = now + TOAST_TIME
		return
	end
	local toast = ui.ToastTemplate:Clone()
	toast.Name = "Toast_" .. key
	toast.Visible = true
	toast.GroupTransparency = 1
	toast.Label.Text = message
	toast.Parent = ui.ToastHolder
	local entry = { Frame = toast, ExpireAt = now + TOAST_TIME }
	activeToasts[key] = entry
	UIAnim.Tween(toast, 0.15, { GroupTransparency = 0 })
	task.spawn(function()
		while os.clock() < entry.ExpireAt do
			task.wait(0.05)
		end
		activeToasts[key] = nil
		UIAnim.Tween(toast, 0.2, { GroupTransparency = 1 }).Completed:Wait()
		toast:Destroy()
	end)
end

-- Başka controller'lar için: TOAST_TEXT'teki anahtarla toast gösterir.
function HUDController:Toast(key: string)
	local text = TOAST_TEXT[key]
	if text then
		showToast(key, text)
	end
end

-- Leaves sıradaki kabın fiyatına yetince bir kez bildirir.
local function checkNewContainer()
	local raw = player:GetAttribute("OwnedContainers")
	if type(raw) ~= "string" then
		return
	end
	local best = nil
	for id in string.gmatch(raw, "[^,]+") do
		local def = ContainersConfig.ById[id]
		if def and (not best or def.Order > best.Order) then
			best = def
		end
	end
	local nextDef = if best then ContainersConfig.GetNext(best.Id) else nil
	if nextDef and not announced[nextDef.Id] and (player:GetAttribute("Leaves") or 0) >= nextDef.Price then
		announced[nextDef.Id] = true
		HUDController:Toast("NewContainer")
	end
end

-- ===== "+N" yüzen yazı =====
local function flushFloat()
	floatScheduled = false
	local amount = pendingFloat
	pendingFloat = 0
	if amount <= 0 then
		return
	end
	local label = Instance.new("TextLabel")
	label.Text = "+" .. Format.Number(amount)
	label.Size = UDim2.fromScale(0.8, 0.6)
	label.Position = UDim2.fromScale(0.6, 0.9)
	label.AnchorPoint = Vector2.new(0, 0.5)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.ZIndex = 5
	label.Parent = ui.Floaters
	label:AddTag("Text")
	label:AddTag("Leaf")
	UIAnim.Tween(label, FLOAT_TIME, { Position = UDim2.fromScale(0.6, -0.4), TextTransparency = 1, TextStrokeTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In).Completed:Once(function()
		label:Destroy()
	end)
end

local function onPoured(amount: number)
	pendingFloat += amount
	if not floatScheduled then
		floatScheduled = true
		task.delay(FLOAT_MERGE, flushFloat)
	end
end

-- ===== Afiş =====
local function showBanner(zoneId: number, bonus: number)
	local banner = ui.Banner
	local def = ZonesConfig.ById[zoneId]
	banner.ZoneName.Text = if def then def.DisplayName else ""
	banner.Bonus.Text = "+" .. Format.Number(bonus)
	bannerToken += 1
	local token = bannerToken
	local restPos = UDim2.fromScale(0.5, 0.16)
	banner.Position = UDim2.fromScale(0.5, -0.1)
	banner.GroupTransparency = 1
	banner.Visible = true
	UIAnim.Tween(banner, 0.45, { Position = restPos, GroupTransparency = 0 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	task.delay(BANNER_TIME, function()
		if bannerToken ~= token then
			return
		end
		local out = UIAnim.Tween(banner, 0.35, { Position = UDim2.fromScale(0.5, -0.1), GroupTransparency = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.In)
		out.Completed:Once(function()
			if bannerToken == token then
				banner.Visible = false
			end
		end)
	end)
end

local function onNotify(payload)
	if type(payload) ~= "table" then
		return
	end
	if payload.Type == "Poured" then
		onPoured(payload.Amount or 0)
	elseif payload.Type == "Error" then
		HUDController:Toast(payload.Key)
	elseif payload.Type == "Info" then -- G44: sessiz bilgi toast'u
		HUDController:Toast(payload.Key)
	elseif payload.Type == "ZoneCompleted" then
		showBanner(payload.ZoneId, payload.Bonus or 0)
	end
end

function HUDController:Init()
	local playerGui = player:WaitForChild("PlayerGui")
	hud = playerGui:WaitForChild("HUD") :: ScreenGui
	local leaves = hud:WaitForChild("LeavesCounter")
	local cp = hud:WaitForChild("ContainerPanel")
	local zp = hud:WaitForChild("ZonePanel")
	notifications = playerGui:WaitForChild("Notifications") :: ScreenGui
	ui.LeavesValue = leaves:WaitForChild("Value")
	ui.LeavesPop = leaves:WaitForChild("Pop")
	ui.Income = leaves:FindFirstChild("IncomeLabel") :: GuiObject? -- G22: "+X" + "/s" (Studio'da kurulur)
	ui.IncomeValue = if ui.Income then ui.Income:WaitForChild("Value") else nil
	ui.PassBadge = leaves:FindFirstChild("PassBadge") :: Frame? -- G46 (Studio nesnesi)
	ui.Floaters = notifications:WaitForChild("FloatAnchor"):WaitForChild("Floaters")
	ui.ContainerName = cp:WaitForChild("Name")
	ui.WaterCount = cp:WaitForChild("Count")
	ui.WaterFill = cp:WaitForChild("WaterBar"):WaitForChild("Fill")
	ui.Hint = cp:WaitForChild("Hint")
	ui.ZonePanel = zp
	ui.ZoneName = zp:WaitForChild("Name")
	ui.ZoneStatus = zp:WaitForChild("Status")
	ui.ZoneFill = zp:WaitForChild("ProgressBar"):WaitForChild("Fill")
	ui.ZoneProgress = zp:WaitForChild("Progress")
	ui.ToastHolder = notifications:WaitForChild("ToastHolder")
	ui.ToastTemplate = ui.ToastHolder:WaitForChild("ToastTemplate")
	ui.Banner = notifications:WaitForChild("Banner")
	local pb = playerGui:FindFirstChild("PourButton")
	ui.PourButton = if pb then pb:FindFirstChild("Button") else nil
end

function HUDController:Start()
	-- StyleSheet uygulandıktan sonra gerçek renk okunur (nabız bitişinde geri dönmek için).
	task.defer(function()
		ui.WaterFillColor = ui.WaterFill.BackgroundColor3
	end)
	ui.WaterFillColor = Color3.fromRGB(30, 198, 188)

	updateLeaves(true)
	updateContainer()
	player:GetAttributeChangedSignal("Leaves"):Connect(function()
		updateLeaves(false)
		updateContainer()
		checkNewContainer()
	end)
	for _, attr in { "Container", "Capacity", "Water", "TotalPoured", "HoseOn" } do
		player:GetAttributeChangedSignal(attr):Connect(updateContainer)
	end
	updateIncome()
	workspace:GetAttributeChangedSignal("IncomePerSecond"):Connect(updateIncome)
	updatePassBadge()
	player:GetAttributeChangedSignal(MonetizationConfig.AttributeName):Connect(updatePassBadge)
	local placement = player.PlayerGui:FindFirstChild("Placement")
	ui.PlacementInfo = if placement then placement:FindFirstChild("Info") else nil
	if ui.PlacementInfo then
		ui.PlacementInfo:GetPropertyChangedSignal("Visible"):Connect(updateIncome)
	end
	player:GetAttributeChangedSignal("OwnedContainers"):Connect(checkNewContainer)
	checkNewContainer()

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= ZONE_POLL then
			acc = 0
			updateZonePanel()
		end
	end)

	Notify.OnClientEvent:Connect(onNotify)
end

return HUDController
