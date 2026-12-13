-- QuestController (G40): görev kartı, günlük görev paneli, kutlama ve hafif yön işareti.
-- Sadece gösterir: durum sunucunun yazdığı Player attribute'larından okunur (QuestStep, QuestProgress,
-- QuestTarget, QuestDaily, QuestResetAt, G45: QuestShared = ortak görev JSON'u). İstemci hiçbir istek göndermez.
-- UI: StarterGui/Quests (Studio'da kurulur) > Holder > Card, DailyButton, DailyPanel.
-- Girdi: Gameplay/Quests (J, gamepad L1) ve DailyButton (fare / dokunma) paneli açar-kapatır.

local GuiService = game:GetService("GuiService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local QuestsConfig = require(Shared:WaitForChild("Config"):WaitForChild("QuestsConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))
local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local HUDController = require(script.Parent:WaitForChild("HUDController"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))

-- UI sabitleri (denge sayısı değil)
local BAR_TWEEN = 0.25
local FLOAT_TIME = 1.1
local TIMER_STEP = 1 -- sn; "Resets in" güncellemesi
local GUIDE_STEP = 0.5 -- sn; işaret hedefi ve uzaklık kontrolü
local REBIRTH_TOAST_DELAY = 2 -- sn; "Quest complete!" toast'undan sonra (G48)
local ROW_HEIGHT = 0.235 -- günlük satırlar + ortak görev satırı panele sığsın diye (şablon 0.31)

local QuestController = {}

local player = Players.LocalPlayer
local ui = {}
local rows: { Frame } = {}
local panelOpen = false
local knownStep: number? = nil -- ilk okumada kutlama yok
local knownDaily: { [string]: boolean }? = nil -- [Id] = Done (aynı gün)
local knownReset: number? = nil
local dailyList = {}
local togetherRow: Frame? = nil
local knownShared: { Id: string, Claimed: boolean }? = nil -- G45: önceki ortak görev durumu (kutlama için)
local guide: BillboardGui? = nil
local guideTween: Tween? = nil

local function fmt(n: number): string
	return Format.Number(math.floor(n))
end

-- ===== Hikaye kartı =====
local function renderStory()
	local step = player:GetAttribute("QuestStep")
	if type(step) ~= "number" or step < 1 then
		ui.Holder.Visible = false
		return
	end
	ui.Holder.Visible = true
	local def = QuestsConfig.Story[step]
	if not def then
		ui.Label.Text = QuestsConfig.StoryDoneText
		ui.Reward.Visible = false
		ui.Count.Visible = false
		UIAnim.Tween(ui.Fill, BAR_TWEEN, { Size = UDim2.fromScale(1, 1) })
		return
	end
	local progress = player:GetAttribute("QuestProgress") or 0
	local target = player:GetAttribute("QuestTarget") or 1
	ui.Label.Text = def.Text
	-- G44b: sunucunun yayınladığı gerçek ödül (Replay sırasında eski adımlar ödülsüz: etiket gizli)
	local reward = player:GetAttribute("QuestReward")
	if type(reward) ~= "number" then
		reward = def.Reward
	end
	ui.Reward.Visible = reward > 0
	ui.Reward.Text = "+" .. fmt(reward)
	ui.Count.Visible = true
	ui.Count.Text = fmt(progress) .. " / " .. fmt(target)
	local ratio = if target > 0 then math.clamp(progress / target, 0, 1) else 0
	UIAnim.Tween(ui.Fill, BAR_TWEEN, { Size = UDim2.fromScale(ratio, 1) })
end

-- ===== Kutlama =====
local function floatReward(anchor: GuiObject, amount: number)
	if amount <= 0 then
		return
	end
	local label = Instance.new("TextLabel")
	label.Name = "RewardFloat"
	label.Text = "+" .. fmt(amount)
	label.AnchorPoint = Vector2.new(1, 0.5)
	label.Size = UDim2.fromScale(0.4, 0.3)
	label.Position = UDim2.fromScale(0.95, 0.15)
	label.TextXAlignment = Enum.TextXAlignment.Right
	label.ZIndex = 5
	label:AddTag("Text")
	label:AddTag("Leaf")
	label.Parent = anchor
	UIAnim.Tween(label, FLOAT_TIME, { Position = UDim2.fromScale(0.95, -0.6), TextTransparency = 1, TextStrokeTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In).Completed:Once(function()
		label:Destroy()
	end)
end

local function celebrate(anchor: GuiObject, scale: UIScale?, reward: number, toastKey: string?)
	if scale and not GuiService.ReducedMotionEnabled then
		UIAnim.Pop(scale, 0.12)
	end
	floatReward(anchor, reward)
	HUDController:Toast(toastKey or "QuestDone")
	AudioController.Purchase()
end

local function onStepChanged()
	local step = player:GetAttribute("QuestStep")
	if type(step) ~= "number" then
		return
	end
	if knownStep and knownStep >= 1 and step > knownStep then
		-- Arada biten adımların gerçekten verilen ödülü (art arda birden çok adım bitebilir; G44b: sunucu yazar,
		-- Replay ile ödülsüz geçilen adımlar 0)
		local reward = player:GetAttribute("QuestStoryGain")
		if type(reward) ~= "number" then
			reward = 0
			for i = knownStep, step - 1 do
				local def = QuestsConfig.Story[i]
				reward += if def then def.Reward else 0
			end
		end
		celebrate(ui.Card, ui.CardPop, reward)
		-- G48: zincir bitti, Rebirth tanıtımı (sadece bildirim, mantık yok)
		if step > #QuestsConfig.Story and knownStep <= #QuestsConfig.Story then
			task.delay(REBIRTH_TOAST_DELAY, function()
				HUDController:Toast("RebirthSoon")
			end)
		end
	end
	knownStep = step
end

-- ===== Günlük =====
local function formatLeft(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	if seconds >= 3600 then
		return string.format("%dh", math.floor(seconds / 3600))
	elseif seconds >= 60 then
		return string.format("%dm", math.floor(seconds / 60))
	end
	return string.format("%ds", seconds)
end

local function renderTimer()
	local resetAt = player:GetAttribute("QuestResetAt")
	if type(resetAt) == "number" then
		ui.ResetTime.Text = formatLeft(resetAt - workspace:GetServerTimeNow())
	end
end

local function renderDaily()
	local raw = player:GetAttribute("QuestDaily")
	local ok, list = pcall(function()
		return if type(raw) == "string" then HttpService:JSONDecode(raw) else {}
	end)
	dailyList = if ok and type(list) == "table" then list else {}

	local done = 0
	for i, e in dailyList do
		local def = QuestsConfig.DailyById[e.Id]
		local row = rows[i]
		if not row then
			row = ui.RowTemplate:Clone()
			row.Name = "Row" .. i
			row.LayoutOrder = i
			row.Size = UDim2.fromScale(1, ROW_HEIGHT)
			row.Parent = ui.Rows
			rows[i] = row
		end
		row.Visible = true
		row.Label.Text = if def then def.Text else e.Id
		local target = math.max(e.Target or 1, 1)
		local count = math.clamp(e.Count or 0, 0, target)
		row.Count.Text = if e.Done then "Done" else fmt(count) .. " / " .. fmt(target)
		row.Reward.Text = "+" .. fmt(e.Reward or 0)
		row.Reward.TextTransparency = if e.Done then 0.5 else 0
		UIAnim.Tween(row.Bar.Fill, BAR_TWEEN, { Size = UDim2.fromScale(if e.Done then 1 else count / target, 1) })
		if e.Done then
			done += 1
		end
	end
	for i = #dailyList + 1, #rows do
		rows[i].Visible = false
	end
	ui.DailyCount.Text = fmt(done) .. " / " .. fmt(#dailyList)

	-- Kutlama: aynı gün içinde Done'a geçen görev
	local resetAt = player:GetAttribute("QuestResetAt")
	local newKnown = {}
	for _, e in dailyList do
		newKnown[e.Id] = e.Done == true
		if knownDaily and knownReset == resetAt and e.Done and knownDaily[e.Id] == false then
			celebrate(if panelOpen then ui.Panel else ui.DailyButton, ui.DailyPop, e.Reward or 0)
		end
	end
	knownDaily = newKnown
	knownReset = resetAt
end

-- ===== Ortak görev (G45) =====
local function renderShared()
	local raw = player:GetAttribute("QuestShared")
	local ok, info = pcall(function()
		return if type(raw) == "string" and raw ~= "" then HttpService:JSONDecode(raw) else nil
	end)
	local def = if ok and type(info) == "table" then QuestsConfig.DailyById[info.Id] else nil
	if not def then
		if togetherRow then
			togetherRow.Visible = false
		end
		knownShared = nil
		return
	end
	if not togetherRow then
		local row = ui.RowTemplate:Clone()
		row.Name = "TogetherRow"
		row.LayoutOrder = 100
		row.Size = UDim2.fromScale(1, ROW_HEIGHT)
		row.Label.Size = UDim2.fromScale(0.62, row.Label.Size.Y.Scale)
		-- katkı yapan oyuncu sayısı (Count etiketinin kopyası: aynı stil)
		local players = row.Count:Clone()
		players.Name = "Players"
		players.Position = UDim2.fromScale(0.67, row.Label.Position.Y.Scale)
		players.Size = UDim2.fromScale(0.28, row.Label.Size.Y.Scale)
		players.TextXAlignment = Enum.TextXAlignment.Right
		players.Parent = row
		row.Parent = ui.Rows
		togetherRow = row
	end
	local row = togetherRow :: Frame
	row.Visible = true
	local title = string.gsub(def.Text, " together$", "")
	row.Label.Text = "Together: " .. title
	local target = math.max(info.Target or 1, 1)
	local count = math.clamp(info.Count or 0, 0, target)
	row.Count.Text = if info.Done then "Done" else fmt(count) .. " / " .. fmt(target)
	row.Players.Text = if info.Players == 1 then "1 player" else fmt(info.Players or 0) .. " players"
	local claimed = info.Claimed == true
	row.Reward.Text = "+" .. fmt(info.Reward or 0)
	row.Reward.TextTransparency = if claimed then 0.5 else 0
	UIAnim.Tween(row.Bar.Fill, BAR_TWEEN, { Size = UDim2.fromScale(if info.Done then 1 else count / target, 1) })

	-- Kutlama: aynı görevde ödül yeni verildi
	if knownShared and knownShared.Id == info.Id and not knownShared.Claimed and claimed then
		celebrate(if panelOpen then ui.Panel else ui.DailyButton, ui.DailyPop, info.Gain or 0, "TeamQuestDone")
	end
	knownShared = { Id = info.Id, Claimed = claimed }
end

local function refreshDailyKeyHint()
	local chip = ui.DailyKeyHint
	if not chip then
		return
	end
	local preferred = UserInputService.PreferredInput
	local key: string? = nil
	if preferred == Enum.PreferredInput.KeyboardAndMouse then
		key = "J"
	elseif preferred == Enum.PreferredInput.Gamepad or preferred == Enum.PreferredInput.MicroGamepad then
		key = "L1"
	end
	chip.Visible = key ~= nil
	local lbl = chip:FindFirstChild("KeyText")
	if key and lbl and lbl:IsA("TextLabel") then
		lbl.Text = key
	end
	local title = ui.DailyButton:FindFirstChild("Title")
	if title and title:IsA("TextLabel") then
		title.Position = if key then UDim2.new(0, 38, 0, 0) else UDim2.new(0, 12, 0, 0)
	end
end

local function setPanelOpen(open: boolean)
	panelOpen = open
	ui.Panel.Visible = open
	ui.Arrow.Text = if open then "-" else "+"
	if open then
		renderTimer()
	end
end

-- ===== Yön işareti =====
local function stepTarget(): BasePart?
	local step = player:GetAttribute("QuestStep")
	local def = if type(step) == "number" then QuestsConfig.Story[step] else nil
	if not def or not def.Guide then
		return nil
	end
	local map = workspace:FindFirstChild("Map")
	if not map then
		return nil
	end
	if def.Guide == "Oasis" then
		local oasis = map:FindFirstChild("Oasis")
		return oasis and oasis:FindFirstChild("WaterArea") :: BasePart?
	elseif def.Guide == "Shop" then
		local shop = map:FindFirstChild("Shop")
		return shop and shop:FindFirstChild("Counter") :: BasePart?
	elseif def.Guide == "Zone" then
		local zones = map:FindFirstChild("Zones")
		local char = player.Character
		local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not zones or not root then
			return nil
		end
		local ring = def.Goal.Ring
		local best, bestDist = nil, math.huge
		for _, zone in zones:GetChildren() do
			local zdef = ZonesConfig.ById[zone:GetAttribute("ZoneId") or 0]
			local bounds = zone:FindFirstChild("Bounds")
			if zdef and bounds and bounds:IsA("BasePart") and zone:GetAttribute("Completed") ~= true and (ring == nil or zdef.Ring == ring) then
				local d = (bounds.Position - root.Position).Magnitude
				if d < bestDist then
					best, bestDist = bounds, d
				end
			end
		end
		return best
	end
	return nil
end

local function makeGuide(): BillboardGui
	local bb = Instance.new("BillboardGui")
	bb.Name = "QuestGuide"
	bb.Size = UDim2.fromOffset(34, 34)
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.ResetOnSpawn = false
	bb.StudsOffsetWorldSpace = Vector3.new(0, QuestsConfig.Guide.Height, 0)
	local diamond = Instance.new("Frame")
	diamond.Name = "Diamond"
	diamond.AnchorPoint = Vector2.new(0.5, 0.5)
	diamond.Position = UDim2.fromScale(0.5, 0.5)
	diamond.Size = UDim2.fromScale(0.62, 0.62)
	diamond.Rotation = 45
	-- BillboardGui ScreenGui'nin altında çizilmez, PlayerGui'de durur; HUDStyle burada uygulanmaz (renk GrassFill ile aynı)
	diamond.BackgroundColor3 = Color3.fromRGB(96, 204, 72)
	diamond.BorderSizePixel = 0
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.2, 0)
	corner.Parent = diamond
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(120, 78, 32)
	stroke.Thickness = 3
	stroke.Parent = diamond
	diamond.Parent = bb
	bb.Parent = player:WaitForChild("PlayerGui")
	return bb
end

local function updateGuide()
	local target = stepTarget()
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local show = target ~= nil and root ~= nil and (target.Position - root.Position).Magnitude > QuestsConfig.Guide.HideDistance
	if not show then
		if guide then
			guide.Enabled = false
		end
		return
	end
	if not guide then
		guide = makeGuide()
	end
	local g = guide :: BillboardGui
	g.Adornee = target
	g.Enabled = true
	if not guideTween and not GuiService.ReducedMotionEnabled then
		local tween = TweenService:Create(g, TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
			StudsOffsetWorldSpace = Vector3.new(0, QuestsConfig.Guide.Height + 1.5, 0),
		})
		tween:Play()
		guideTween = tween
	end
end

function QuestController:Init()
	local playerGui = player:WaitForChild("PlayerGui")
	local gui = playerGui:WaitForChild("Quests") :: ScreenGui
	ui.Gui = gui
	ui.Holder = gui:WaitForChild("Holder")
	ui.Card = ui.Holder:WaitForChild("Card")
	ui.CardPop = ui.Card:WaitForChild("Pop")
	ui.Label = ui.Card:WaitForChild("Label")
	ui.Reward = ui.Card:WaitForChild("Reward")
	ui.Count = ui.Card:WaitForChild("Count")
	ui.Fill = ui.Card:WaitForChild("Bar"):WaitForChild("Fill")
	ui.DailyButton = ui.Holder:WaitForChild("DailyButton")
	ui.DailyKeyHint = ui.DailyButton:FindFirstChild("KeyHint") :: GuiObject?
	ui.DailyCount = ui.DailyButton:WaitForChild("Count")
	ui.Arrow = ui.DailyButton:WaitForChild("Arrow")
	ui.DailyPop = ui.DailyButton:FindFirstChild("Pop") :: UIScale?
	if not ui.DailyPop then
		local pop = Instance.new("UIScale")
		pop.Name = "Pop"
		pop.Parent = ui.DailyButton
		ui.DailyPop = pop
	end
	ui.Panel = ui.Holder:WaitForChild("DailyPanel")
	ui.ResetTime = ui.Panel:WaitForChild("ResetTime")
	ui.Rows = ui.Panel:WaitForChild("Rows")
	ui.RowTemplate = ui.Rows:WaitForChild("RowTemplate")
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	ui.QuestsAction = contexts:WaitForChild("Gameplay"):WaitForChild("Quests") :: InputAction
end

function QuestController:Start()
	ui.Holder.Visible = false
	setPanelOpen(false)

	for _, attr in { "QuestStep", "QuestProgress", "QuestTarget", "QuestReward" } do
		player:GetAttributeChangedSignal(attr):Connect(renderStory)
	end
	player:GetAttributeChangedSignal("QuestStep"):Connect(onStepChanged)
	player:GetAttributeChangedSignal("QuestDaily"):Connect(renderDaily)
	player:GetAttributeChangedSignal("QuestResetAt"):Connect(renderTimer)
	player:GetAttributeChangedSignal("QuestShared"):Connect(renderShared)
	renderStory()
	onStepChanged()
	renderDaily()
	renderShared()

	ui.DailyButton.Activated:Connect(function()
		AudioController.PlayClick()
		setPanelOpen(not panelOpen)
	end)
	ui.QuestsAction.Pressed:Connect(function()
		if UserInputService:GetFocusedTextBox() then
			return
		end
		AudioController.PlayClick()
		setPanelOpen(not panelOpen)
	end)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refreshDailyKeyHint)
	refreshDailyKeyHint()

	task.spawn(function()
		local timerAcc, guideAcc = 0, 0
		while true do
			local dt = task.wait(0.25)
			timerAcc += dt
			guideAcc += dt
			if timerAcc >= TIMER_STEP then
				timerAcc = 0
				if panelOpen then
					renderTimer()
				end
			end
			if guideAcc >= GUIDE_STEP then
				guideAcc = 0
				updateGuide()
			end
		end
	end)
end

return QuestController
