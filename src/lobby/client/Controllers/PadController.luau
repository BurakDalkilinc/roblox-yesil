-- PadController (lobi, G30 + 3 dünya yuvası): ped tabelaları, oyuncunun ped paneli ve host'un dünya seçim penceresi.
-- Hiçbir karar istemcide verilmez: ped durumu ped Part'ının attribute'larından (PadService) okunur,
-- istekler PadAction (RemoteEvent) ve WorldSlots (RemoteFunction) ile sunucuya gider.
--   * Tabela (Pad_N/Billboard/Panel): Count ("2 / 4"), Status ("Step on to join" / "Picking world" / "Starting" / "Teleporting" / "Full"),
--     Timer (kalan sn, sadece geri sayımda).
--   * LobbyHUD/SlotPanel: host "Selecting" durumundayken açılır. 3 dünya yuvasını (Slot 1..3) gösterir:
--     seçme (Create / Play / Rejoin) ve iki tıklamalı silme (Delete -> Confirm?).
--   * LobbyHUD/PadPanel: oyuncu pedde iken (SlotPanel kapalıysa) görünür. Host için Start + Worlds, herkes için Leave.
--   * Girdi (Lobby InputContext): Start = gamepad X, Leave = gamepad B. Fareyle ve dokunarak düğmelere basılır.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LobbyConfig = require(Shared:WaitForChild("Config"):WaitForChild("LobbyConfig"))

local REFRESH = 0.1
local DELETE_CONFIRM_TIME = 4

local COLOR_GREEN = Color3.fromRGB(62, 188, 98)
local COLOR_TURQUOISE = Color3.fromRGB(36, 175, 186)
local COLOR_RED = Color3.fromRGB(216, 78, 64)
local COLOR_RED_DARK = Color3.fromRGB(180, 42, 34)
local COLOR_GRAY = Color3.fromRGB(160, 146, 126)
local COLOR_BADGE_NEW = Color3.fromRGB(228, 172, 56)
local COLOR_BADGE_SAVED = Color3.fromRGB(62, 188, 98)
local COLOR_BADGE_LIVE = Color3.fromRGB(36, 175, 186)

local PadController = {}

local player = Players.LocalPlayer
local padAction: RemoteEvent
local worldSlots: RemoteFunction
local pads: { BasePart } = {}

local panel: GuiObject
local ui = {}

local slotPanel: GuiObject
local slotLoading: TextLabel
local slotCancel: TextButton
local slotCards: { [number]: any } = {}

local startAction: InputAction
local leaveAction: InputAction
local FriendsController
local LobbyHUDController

local slotOpen = false
local slotToken = 0
local slotsBusy = false
local slotsData: { [number]: any } = {}
local armedDeleteSlot: number? = nil
local armedDeleteUntil = 0

local function usesGamepad(): boolean
	local input = UserInputService.PreferredInput
	return input == Enum.PreferredInput.Gamepad or input == Enum.PreferredInput.MicroGamepad
end

local function remaining(part: BasePart): number
	local endsAt = part:GetAttribute("EndsAt")
	if type(endsAt) ~= "number" then
		return 0
	end
	return math.max(0, math.ceil(endsAt - workspace:GetServerTimeNow()))
end

local function statusText(part: BasePart): string
	local state = part:GetAttribute("State")
	local count = part:GetAttribute("Count") or 0
	local capacity = part:GetAttribute("Capacity") or LobbyConfig.PadCapacity
	if state == "Teleporting" then
		return "Teleporting"
	elseif count >= capacity then
		return "Full"
	elseif state == "Selecting" then
		return "Picking world"
	elseif state == "Counting" then
		return "Starting"
	end
	return "Step on to join"
end

local function updateBillboard(part: BasePart)
	local board = part:FindFirstChild("Billboard")
	local p = board and board:FindFirstChild("Panel")
	if not p then
		return
	end
	local count = part:GetAttribute("Count") or 0
	local capacity = part:GetAttribute("Capacity") or LobbyConfig.PadCapacity
	local counting = part:GetAttribute("State") == "Counting"
	p.Count.Text = ("%d / %d"):format(count, capacity)
	p.Status.Text = statusText(part)
	p.Timer.Visible = counting
	p.Timer.Text = tostring(remaining(part))
end

local function myPad(): BasePart?
	local id = player:GetAttribute("PadId")
	if type(id) ~= "number" then
		return nil
	end
	return pads[id]
end

local function isHost(part: BasePart): boolean
	return part:GetAttribute("HostUserId") == player.UserId
end

local function hint(name: string, key: string): string
	if usesGamepad() then
		return name .. " [" .. key .. "]"
	end
	return name
end

local function renderSlotCard(slot: number, info: any?)
	local card = slotCards[slot]
	if not card then
		return
	end
	card.Root.Visible = true
	card.SlotNum.Text = tostring(slot)

	if not info then
		card.Badge.Text = "..."
		card.Badge.BackgroundColor3 = COLOR_GRAY
		card.StateLabel.Text = "Loading"
		card.PercentLabel.Text = ""
		card.ZonesLabel.Text = ""
		card.BarBg.Visible = false
		card.SelectButton.Visible = false
		card.DeleteButton.Visible = false
		return
	end

	local isEmpty = info.Empty == true
	local isActive = info.Active == true
	local percent = tonumber(info.Percent) or 0
	local completed = tonumber(info.CompletedZones) or 0
	local total = tonumber(info.TotalZones) or 0

	if isActive then
		card.Badge.Text = "LIVE"
		card.Badge.BackgroundColor3 = COLOR_BADGE_LIVE
		card.StateLabel.Text = "Active"
		card.SelectButton.Text = "Rejoin"
		card.SelectButton.BackgroundColor3 = COLOR_TURQUOISE
	elseif isEmpty then
		card.Badge.Text = "NEW"
		card.Badge.BackgroundColor3 = COLOR_BADGE_NEW
		card.StateLabel.Text = "Empty"
		card.SelectButton.Text = "Create"
		card.SelectButton.BackgroundColor3 = COLOR_GREEN
	else
		card.Badge.Text = "SAVED"
		card.Badge.BackgroundColor3 = COLOR_BADGE_SAVED
		card.StateLabel.Text = "Saved"
		card.SelectButton.Text = "Play"
		card.SelectButton.BackgroundColor3 = COLOR_GREEN
	end

	card.SelectButton.Visible = true
	card.BarBg.Visible = not isEmpty
	if isEmpty then
		card.PercentLabel.Text = ""
		card.ZonesLabel.Text = ""
		card.BarFill.Size = UDim2.fromScale(0, 1)
	else
		card.PercentLabel.Text = ("%d%%"):format(percent)
		card.ZonesLabel.Text = ("%d / %d"):format(completed, total)
		card.BarFill.Size = UDim2.fromScale(math.clamp(percent / 100, 0, 1), 1)
	end

	-- Silme düğmesi: boş yuvada gizli, canlı sunucuda gri, ilk tıklamada "Confirm?"
	if isEmpty then
		card.DeleteButton.Visible = false
	else
		card.DeleteButton.Visible = true
		if isActive then
			card.DeleteButton.Text = "Live"
			card.DeleteButton.BackgroundColor3 = COLOR_GRAY
		elseif armedDeleteSlot == slot and os.clock() < armedDeleteUntil then
			card.DeleteButton.Text = "Confirm?"
			card.DeleteButton.BackgroundColor3 = COLOR_RED_DARK
		else
			card.DeleteButton.Text = "Delete"
			card.DeleteButton.BackgroundColor3 = COLOR_RED
		end
	end
end

local function renderAllSlots()
	for slot = 1, LobbyConfig.MaxSaveSlots do
		renderSlotCard(slot, slotsData[slot])
	end
end

local function closeSlotPanel()
	if not slotOpen then
		return
	end
	slotOpen = false
	slotToken += 1
	armedDeleteSlot = nil
	armedDeleteUntil = 0
	slotPanel.Visible = false
	if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(slotPanel) then
		GuiService.SelectedObject = nil
	end
end

local function fetchSlots(token: number)
	slotLoading.Visible = true
	for slot = 1, LobbyConfig.MaxSaveSlots do
		if slotCards[slot] then
			slotCards[slot].Root.Visible = false
		end
	end

	local ok, result = pcall(function()
		return worldSlots:InvokeServer("List")
	end)
	if not slotOpen or token ~= slotToken then
		return
	end
	slotLoading.Visible = false
	if not ok or type(result) ~= "table" or not result.Ok or type(result.Slots) ~= "table" then
		LobbyHUDController:Toast("LoadSlotsFailed")
		-- Hata olsa bile oyuncu slot seçebilsin
		slotsData = {}
		for slot = 1, LobbyConfig.MaxSaveSlots do
			slotsData[slot] = { Slot = slot, Empty = true, Percent = 0, CompletedZones = 0, TotalZones = 0, Active = false }
		end
	else
		slotsData = result.Slots
	end
	renderAllSlots()
	if usesGamepad() and slotCards[1] then
		RunService.PreRender:Wait()
		GuiService.SelectedObject = slotCards[1].SelectButton
	end
end

local function openSlotPanel()
	if slotOpen then
		return
	end
	if FriendsController:IsOpen() then
		FriendsController:Close()
	end
	slotOpen = true
	slotToken += 1
	armedDeleteSlot = nil
	armedDeleteUntil = 0
	slotsData = {}
	slotPanel.Visible = true
	task.spawn(fetchSlots, slotToken)
end

local function onSelectSlot(slot: number)
	if slotsBusy then
		return
	end
	local part = myPad()
	if not part or not isHost(part) then
		return
	end
	armedDeleteSlot = nil
	padAction:FireServer("SelectSlot", slot)
end

local function onDeleteSlot(slot: number)
	if slotsBusy then
		return
	end
	local info = slotsData[slot]
	if not info or info.Empty then
		return
	end
	if info.Active then
		LobbyHUDController:Toast("WorldActive")
		return
	end
	local now = os.clock()
	if armedDeleteSlot ~= slot or now >= armedDeleteUntil then
		armedDeleteSlot = slot
		armedDeleteUntil = now + DELETE_CONFIRM_TIME
		renderAllSlots()
		return
	end

	-- İkinci tıklama: sunucuda sil
	armedDeleteSlot = nil
	armedDeleteUntil = 0
	slotsBusy = true
	local token = slotToken
	local card = slotCards[slot]
	if card then
		card.DeleteButton.Text = "..."
	end
	local ok, result = pcall(function()
		return worldSlots:InvokeServer("Delete", slot)
	end)
	slotsBusy = false
	if not slotOpen or token ~= slotToken then
		return
	end
	if not ok or type(result) ~= "table" then
		LobbyHUDController:Toast("DeleteFailed")
		renderAllSlots()
	elseif not result.Ok then
		LobbyHUDController:Toast(tostring(result.Error))
		renderAllSlots()
	else
		LobbyHUDController:Toast("WorldDeleted")
		if type(result.Slots) == "table" then
			slotsData = result.Slots
		end
		renderAllSlots()
	end
end

local function updatePanel()
	local part = myPad()
	local state = if part then part:GetAttribute("State") else nil
	local host = if part then isHost(part) else false
	local shouldOpenSlots = part ~= nil and host and state == "Selecting"

	if shouldOpenSlots and not slotOpen then
		openSlotPanel()
	elseif not shouldOpenSlots and slotOpen then
		closeSlotPanel()
	end

	-- Silme onayı süresi dolduysa düğmeyi sıfırla
	if slotOpen and armedDeleteSlot and os.clock() >= armedDeleteUntil then
		armedDeleteSlot = nil
		armedDeleteUntil = 0
		renderAllSlots()
	end

	-- Host slot seçerken alt PadPanel'i gizle (çakışmasın); misafirler bekleme bilgisini görsün
	panel.Visible = part ~= nil and not slotOpen
	if not part or not panel.Visible then
		return
	end

	local count = part:GetAttribute("Count") or 0
	local capacity = part:GetAttribute("Capacity") or LobbyConfig.PadCapacity
	local slot = tonumber(part:GetAttribute("Slot")) or 0

	ui.Count.Text = ("%d / %d"):format(count, capacity)
	ui.Timer.Text = tostring(remaining(part))
	ui.Timer.Visible = state == "Counting"
	ui.Start.Visible = host and state == "Counting"
	ui.Leave.Visible = state == "Selecting" or state == "Counting"

	if ui.Change then
		ui.Change.Visible = host and state == "Counting"
	end
	if ui.SlotNum then
		local showSlot = slot >= 1 and (state == "Counting" or state == "Teleporting")
		ui.SlotNum.Visible = showSlot
		if ui.SlotTag then
			ui.SlotTag.Visible = showSlot
		end
		if showSlot then
			ui.SlotNum.Text = tostring(slot)
		end
	end

	if state == "Teleporting" then
		ui.Hint.Text = "Teleporting"
	elseif state == "Selecting" then
		ui.Hint.Text = "Host is picking a world"
	elseif host then
		ui.Hint.Text = "You are the host"
	else
		ui.Hint.Text = "Waiting for the host"
	end
	ui.Start.Text = hint("Start", "X")
	ui.Leave.Text = hint("Leave", "B")
end

local function requestStart()
	local part = myPad()
	if part and isHost(part) and part:GetAttribute("State") == "Counting" then
		padAction:FireServer("Start")
	end
end

local function requestChangeSlot()
	local part = myPad()
	if part and isHost(part) and part:GetAttribute("State") == "Counting" then
		padAction:FireServer("ChangeSlot")
	end
end

local function requestLeave()
	if myPad() then
		padAction:FireServer("Leave")
	end
end

function PadController:IsSlotPickerOpen(): boolean
	return slotOpen
end

function PadController:Init()
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	padAction = remotes:WaitForChild("PadAction") :: RemoteEvent
	worldSlots = remotes:WaitForChild("WorldSlots") :: RemoteFunction

	local folder = workspace:WaitForChild("Lobby"):WaitForChild("Pads")
	for i = 1, LobbyConfig.PadCount do
		pads[i] = folder:WaitForChild("Pad_" .. i) :: BasePart
	end

	local hud = player:WaitForChild("PlayerGui"):WaitForChild("LobbyHUD")
	panel = hud:WaitForChild("PadPanel") :: GuiObject
	ui.Count = panel:WaitForChild("Count")
	ui.Timer = panel:WaitForChild("Timer")
	ui.Hint = panel:WaitForChild("Hint")
	ui.Start = panel:WaitForChild("StartButton")
	ui.Leave = panel:WaitForChild("LeaveButton")
	ui.Change = panel:FindFirstChild("ChangeButton")
	ui.SlotTag = panel:FindFirstChild("SlotTag")
	ui.SlotNum = panel:FindFirstChild("SlotNum")

	slotPanel = hud:WaitForChild("SlotPanel") :: GuiObject
	slotLoading = slotPanel:WaitForChild("Loading") :: TextLabel
	slotCancel = slotPanel:WaitForChild("CancelButton") :: TextButton
	local list = slotPanel:WaitForChild("SlotList")
	for slot = 1, LobbyConfig.MaxSaveSlots do
		local root = list:WaitForChild("Slot_" .. slot) :: Frame
		local barBg = root:WaitForChild("BarBg") :: Frame
		slotCards[slot] = {
			Root = root,
			SlotNum = root:WaitForChild("SlotNum") :: TextLabel,
			Badge = root:WaitForChild("Badge") :: TextLabel,
			StateLabel = root:WaitForChild("StateLabel") :: TextLabel,
			PercentLabel = root:WaitForChild("PercentLabel") :: TextLabel,
			ZonesLabel = root:WaitForChild("ZonesLabel") :: TextLabel,
			BarBg = barBg,
			BarFill = barBg:WaitForChild("BarFill") :: Frame,
			SelectButton = root:WaitForChild("SelectButton") :: TextButton,
			DeleteButton = root:WaitForChild("DeleteButton") :: TextButton,
		}
	end

	local context = ReplicatedStorage:WaitForChild("InputContexts"):WaitForChild("Lobby")
	startAction = context:WaitForChild("Start") :: InputAction
	leaveAction = context:WaitForChild("Leave") :: InputAction
	FriendsController = require(script.Parent:WaitForChild("FriendsController"))
	LobbyHUDController = require(script.Parent:WaitForChild("LobbyHUDController"))
end

function PadController:Start()
	slotPanel.Visible = false
	ui.Start.Activated:Connect(requestStart)
	ui.Leave.Activated:Connect(requestLeave)
	if ui.Change then
		ui.Change.Activated:Connect(requestChangeSlot)
	end
	slotCancel.Activated:Connect(requestLeave)

	for slot = 1, LobbyConfig.MaxSaveSlots do
		local card = slotCards[slot]
		card.SelectButton.Activated:Connect(function()
			onSelectSlot(slot)
		end)
		card.DeleteButton.Activated:Connect(function()
			onDeleteSlot(slot)
		end)
	end

	startAction.Pressed:Connect(function()
		if not FriendsController:IsOpen() and not slotOpen then
			requestStart()
		end
	end)
	leaveAction.Pressed:Connect(function()
		-- B: önce arkadaş paneli kapanır, sonra pedden inilir
		if FriendsController:IsOpen() then
			FriendsController:Close()
		else
			requestLeave()
		end
	end)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < REFRESH then
			return
		end
		acc = 0
		for _, part in pads do
			updateBillboard(part)
		end
		updatePanel()
	end)
end

return PadController
