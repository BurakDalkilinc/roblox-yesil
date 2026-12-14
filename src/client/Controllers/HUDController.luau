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
local ActionDock = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ActionDock"))
local Notify = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Notify") :: RemoteEvent

-- UI sabitleri (denge sayısı değildir)
local COUNT_TIME = 0.3 -- Leaves sayma süresi
local FILL_TWEEN = 0.2 -- su çubuğu akışı
local TOAST_TIME = 1.5
local FLOAT_MERGE = 0.25 -- "+N" birleştirme penceresi
local FLOAT_TIME = 0.9
local BANNER_TIME = 2.5
local ANNOUNCEMENT_TIME = 5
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
	AutoSold = "Zone finished! Watering structure refunded.",
	Outside = "Place it on a zone",
	TooFarPlace = "Too far away",
	Overlap = "Too close to another structure",
	Limit = "Limit reached",
	LimitLocate = "Limit reached. Highlighting placed ones.",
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
	NoHoseSource = "Stand by the oasis, a canal, or a faucet",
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
	-- Hediye kodları ve destek
	CodeRedeemed = "Gift code redeemed!",
	CodeInvalid = "Invalid or inactive code",
	CodeUsed = "You already used this code",
	FavoriteThanks = "Thank you for supporting the game!",
	NotifyAlready = "Notifications are already enabled",
	NotifyUnavailable = "Not available right now",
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
local announcementToken = 0
local announcementTween: Tween? = nil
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

-- Leaves sıradaki kabın fiyatına yetince bildirir ve üstteki "Next Goal" ilerleme çubuğunu canlı günceller.
local function updateNextGoal()
	local raw = player:GetAttribute("OwnedContainers")
	if type(raw) ~= "string" then
		if ui.GoalRoot then
			ui.GoalRoot.Visible = false
		end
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
	local leaves = player:GetAttribute("Leaves") or 0
	local canBuy = nextDef ~= nil and leaves >= nextDef.Price

	if nextDef and canBuy and not announced[nextDef.Id] then
		announced[nextDef.Id] = true
		HUDController:Toast("NewContainer")
	end

	-- Mağazada yeni kap alınabiliyorsa alt çubuktaki Shop düğmesini parlat
	ActionDock.Update("Shop", {
		Active = canBuy,
	})

	if not ui.GoalRoot then
		return
	end
	local placing = ui.PlacementInfo ~= nil and ui.PlacementInfo.Visible
	if not nextDef or placing then
		ui.GoalRoot.Visible = false
		return
	end
	ui.GoalRoot.Visible = true
	-- IncomeLabel açıksa biraz aşağı kaydır ki üst üste binmesin
	local hasIncome = ui.Income ~= nil and ui.Income.Visible
	ui.GoalRoot.Position = UDim2.new(0.5, 0, 0, if hasIncome then 90 else 64)
	ui.GoalName.Text = nextDef.DisplayName
	if canBuy then
		ui.GoalCount.Text = "Ready!"
		ui.GoalCount.TextColor3 = Color3.fromRGB(36, 158, 72)
		ui.GoalFill.BackgroundColor3 = Color3.fromRGB(238, 178, 44)
	else
		ui.GoalCount.Text = Format.Number(math.floor(leaves)) .. " / " .. Format.Number(nextDef.Price)
		ui.GoalCount.TextColor3 = Color3.fromRGB(112, 78, 48)
		ui.GoalFill.BackgroundColor3 = Color3.fromRGB(62, 188, 98)
	end
	local ratio = math.clamp(leaves / math.max(nextDef.Price, 1), 0, 1)
	UIAnim.Tween(ui.GoalFill, 0.2, { Size = UDim2.fromScale(ratio, 1) }, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
end

local function checkNewContainer()
	updateNextGoal()
end

local function buildGoalBar()
	if ui.GoalRoot then
		return
	end
	local root = Instance.new("Frame")
	root.Name = "NextGoal"
	root.AnchorPoint = Vector2.new(0.5, 0)
	root.Position = UDim2.new(0.5, 0, 0, 64)
	root.Size = UDim2.fromOffset(212, 28)
	root.BackgroundColor3 = Color3.fromRGB(250, 238, 202)
	root.BackgroundTransparency = 0.08
	root.Visible = false
	root.ZIndex = 3
	root.Parent = hud

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = root

	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2
	stroke.Color = Color3.fromRGB(78, 50, 32)
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = root

	local tag = Instance.new("TextLabel")
	tag.BackgroundTransparency = 1
	tag.Position = UDim2.fromOffset(8, 2)
	tag.Size = UDim2.fromOffset(30, 15)
	tag.Font = Enum.Font.GothamBold
	tag.Text = "Next"
	tag.TextColor3 = Color3.fromRGB(112, 78, 48)
	tag.TextScaled = true
	tag.TextXAlignment = Enum.TextXAlignment.Left
	tag.ZIndex = 4
	tag.Parent = root

	local nameLbl = Instance.new("TextLabel")
	nameLbl.BackgroundTransparency = 1
	nameLbl.Position = UDim2.fromOffset(40, 1)
	nameLbl.Size = UDim2.fromOffset(92, 16)
	nameLbl.Font = Enum.Font.FredokaOne
	nameLbl.Text = "Cup"
	nameLbl.TextColor3 = Color3.fromRGB(62, 38, 22)
	nameLbl.TextScaled = true
	nameLbl.TextXAlignment = Enum.TextXAlignment.Left
	nameLbl.ZIndex = 4
	nameLbl.Parent = root

	local countLbl = Instance.new("TextLabel")
	countLbl.BackgroundTransparency = 1
	countLbl.AnchorPoint = Vector2.new(1, 0)
	countLbl.Position = UDim2.new(1, -8, 0, 2)
	countLbl.Size = UDim2.fromOffset(72, 15)
	countLbl.Font = Enum.Font.FredokaOne
	countLbl.Text = "0 / 10"
	countLbl.TextColor3 = Color3.fromRGB(112, 78, 48)
	countLbl.TextScaled = true
	countLbl.TextXAlignment = Enum.TextXAlignment.Right
	countLbl.ZIndex = 4
	countLbl.Parent = root

	local barBg = Instance.new("Frame")
	barBg.Position = UDim2.new(0, 8, 1, -7)
	barBg.Size = UDim2.new(1, -16, 0, 4)
	barBg.BackgroundColor3 = Color3.fromRGB(214, 190, 138)
	barBg.BorderSizePixel = 0
	barBg.ClipsDescendants = true
	barBg.ZIndex = 4
	barBg.Parent = root

	local bc = Instance.new("UICorner")
	bc.CornerRadius = UDim.new(0, 99)
	bc.Parent = barBg

	local barFill = Instance.new("Frame")
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.BackgroundColor3 = Color3.fromRGB(62, 188, 98)
	barFill.BorderSizePixel = 0
	barFill.ZIndex = 5
	barFill.Parent = barBg

	local fc = Instance.new("UICorner")
	fc.CornerRadius = UDim.new(0, 99)
	fc.Parent = barFill

	ui.GoalRoot = root
	ui.GoalName = nameLbl
	ui.GoalCount = countLbl
	ui.GoalFill = barFill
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

-- ===== Yönetici duyurusu =====
local function buildAnnouncementBanner()
	if ui.Announcement then
		return
	end
	local box = Instance.new("CanvasGroup")
	box.Name = "AdminAnnouncement"
	box.AnchorPoint = Vector2.new(0.5, 0)
	box.Position = UDim2.fromScale(0.5, 0.18)
	box.Size = UDim2.new(0.54, 0, 0, 74)
	box.BackgroundColor3 = Color3.fromRGB(252, 239, 198)
	box.GroupTransparency = 1
	box.Visible = false
	box.ZIndex = 30
	box.Parent = notifications

	local limit = Instance.new("UISizeConstraint")
	limit.MinSize = Vector2.new(280, 64)
	limit.MaxSize = Vector2.new(540, 92)
	limit.Parent = box

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 16)
	corner.Parent = box

	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 3
	stroke.Color = Color3.fromRGB(224, 160, 32)
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = box

	local badge = Instance.new("TextLabel")
	badge.Name = "Badge"
	badge.AnchorPoint = Vector2.new(0.5, 0)
	badge.Position = UDim2.new(0.5, 0, 0, 6)
	badge.Size = UDim2.fromOffset(132, 18)
	badge.BackgroundColor3 = Color3.fromRGB(242, 184, 58)
	badge.Font = Enum.Font.FredokaOne
	badge.Text = "ANNOUNCEMENT"
	badge.TextColor3 = Color3.fromRGB(62, 38, 22)
	badge.TextScaled = true
	badge.ZIndex = 31
	badge.Parent = box

	local badgeCorner = Instance.new("UICorner")
	badgeCorner.CornerRadius = UDim.new(0, 8)
	badgeCorner.Parent = badge

	local badgeStroke = Instance.new("UIStroke")
	badgeStroke.Thickness = 1.5
	badgeStroke.Color = Color3.fromRGB(78, 50, 32)
	badgeStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	badgeStroke.Parent = badge

	local msg = Instance.new("TextLabel")
	msg.Name = "Message"
	msg.BackgroundTransparency = 1
	msg.Position = UDim2.new(0, 14, 0, 26)
	msg.Size = UDim2.new(1, -28, 1, -32)
	msg.Font = Enum.Font.FredokaOne
	msg.Text = ""
	msg.TextColor3 = Color3.fromRGB(62, 38, 22)
	msg.TextScaled = true
	msg.TextWrapped = true
	msg.TextXAlignment = Enum.TextXAlignment.Center
	msg.TextYAlignment = Enum.TextYAlignment.Center
	msg.ZIndex = 31
	msg.Parent = box

	local textLimit = Instance.new("UITextSizeConstraint")
	textLimit.MinTextSize = 12
	textLimit.MaxTextSize = 22
	textLimit.Parent = msg

	ui.Announcement = box
	ui.AnnouncementText = msg
end

local function showAnnouncement(text: string)
	if not ui.Announcement then
		buildAnnouncementBanner()
	end
	local box = ui.Announcement
	ui.AnnouncementText.Text = text
	announcementToken += 1
	local token = announcementToken
	if announcementTween then
		announcementTween:Cancel()
		announcementTween = nil
	end
	local restPos = UDim2.fromScale(0.5, 0.18)
	box.Visible = true
	if GuiService.ReducedMotionEnabled then
		box.Position = restPos
		box.GroupTransparency = 0
	else
		box.Position = UDim2.fromScale(0.5, 0.08)
		box.GroupTransparency = 1
		announcementTween = UIAnim.Tween(box, 0.35, { Position = restPos, GroupTransparency = 0 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	end
	task.delay(ANNOUNCEMENT_TIME, function()
		if announcementToken ~= token then
			return
		end
		if GuiService.ReducedMotionEnabled then
			box.GroupTransparency = 1
			box.Visible = false
			return
		end
		local out = UIAnim.Tween(box, 0.3, { Position = UDim2.fromScale(0.5, 0.08), GroupTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		announcementTween = out
		out.Completed:Once(function()
			if announcementToken == token then
				box.Visible = false
				announcementTween = nil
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
	elseif payload.Type == "AdminAnnouncement" then
		if type(payload.Text) == "string" and #payload.Text > 0 then
			showAnnouncement(payload.Text)
		end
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
	buildGoalBar()
	buildAnnouncementBanner()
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
	workspace:GetAttributeChangedSignal("IncomePerSecond"):Connect(function()
		updateIncome()
		updateNextGoal()
	end)
	updatePassBadge()
	player:GetAttributeChangedSignal(MonetizationConfig.AttributeName):Connect(updatePassBadge)
	local placement = player.PlayerGui:FindFirstChild("Placement")
	ui.PlacementInfo = if placement then placement:FindFirstChild("Info") else nil
	if ui.PlacementInfo then
		ui.PlacementInfo:GetPropertyChangedSignal("Visible"):Connect(function()
			updateIncome()
			updateNextGoal()
		end)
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
