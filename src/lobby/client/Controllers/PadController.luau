-- PadController (lobi, G30): ped tabelaları ve oyuncunun ped paneli. Hiçbir karar istemcide verilmez:
-- ped durumu ped Part'ının attribute'larından (PadService) okunur, istekler PadAction ile gider.
--   * Tabela (Pad_N/Billboard/Panel): Count ("2 / 4"), Status ("Step on to join" / "Starting" / "Teleporting" / "Full"),
--     Timer (kalan sn, sadece geri sayımda).
--   * LobbyHUD/PadPanel: oyuncu bir pedde iken görünür. Start sadece host'a görünür. Leave herkese.
--   * Girdi (Lobby InputContext): Start = gamepad X, Leave = gamepad B. Fareyle ve dokunarak düğmelere basılır.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LobbyConfig = require(Shared:WaitForChild("Config"):WaitForChild("LobbyConfig"))

local REFRESH = 0.1

local PadController = {}

local player = Players.LocalPlayer
local padAction: RemoteEvent
local pads: { BasePart } = {}
local panel: GuiObject
local ui = {}
local startAction: InputAction
local leaveAction: InputAction
local FriendsController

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
	if UserInputService.PreferredInput == Enum.PreferredInput.Gamepad then
		return name .. " [" .. key .. "]"
	end
	return name
end

local function updatePanel()
	local part = myPad()
	panel.Visible = part ~= nil
	if not part then
		return
	end
	local count = part:GetAttribute("Count") or 0
	local capacity = part:GetAttribute("Capacity") or LobbyConfig.PadCapacity
	local state = part:GetAttribute("State")
	local host = isHost(part)
	ui.Count.Text = ("%d / %d"):format(count, capacity)
	ui.Timer.Text = tostring(remaining(part))
	ui.Timer.Visible = state == "Counting"
	ui.Start.Visible = host and state == "Counting"
	ui.Leave.Visible = state == "Counting"
	if state == "Teleporting" then
		ui.Hint.Text = "Teleporting"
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
	if part and isHost(part) then
		padAction:FireServer("Start")
	end
end

local function requestLeave()
	if myPad() then
		padAction:FireServer("Leave")
	end
end

function PadController:Init()
	padAction = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("PadAction") :: RemoteEvent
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
	local context = ReplicatedStorage:WaitForChild("InputContexts"):WaitForChild("Lobby")
	startAction = context:WaitForChild("Start") :: InputAction
	leaveAction = context:WaitForChild("Leave") :: InputAction
	FriendsController = require(script.Parent:WaitForChild("FriendsController"))
end

function PadController:Start()
	ui.Start.Activated:Connect(requestStart)
	ui.Leave.Activated:Connect(requestLeave)
	startAction.Pressed:Connect(function()
		if not FriendsController:IsOpen() then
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
