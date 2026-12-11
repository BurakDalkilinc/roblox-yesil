-- FriendsController (lobi, G30): "Join friend" paneli. Liste ve katılma sunucudan gelir (JoinFriend RemoteFunction):
--   ("List") -> { Ok, List = { { UserId, Name, Count, Full } } }, ("Join", userId) -> { Ok, Error? }.
-- Panel LobbyHUD/FriendsButton (veya gamepad Y) ile açılır, CloseButton / gamepad B ile kapanır.
-- Satır: ad, çöldeki kişi sayısı ("2 / 4") ve "Join" düğmesi (dolu ise "Full", kapalı).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LobbyConfig = require(Shared:WaitForChild("Config"):WaitForChild("LobbyConfig"))

local REFRESH_OPEN = 10 -- sn; panel açıkken liste bu aralıkla yenilenir

local FriendsController = {}

local player = Players.LocalPlayer
local joinFriend: RemoteFunction
local friendsAction: InputAction
local button: TextButton
local panel: GuiObject
local list: ScrollingFrame
local empty: TextLabel
local closeButton: TextButton
local template: Frame
local LobbyHUDController
local isOpen = false
local busy = false
local openToken = 0

local function usesGamepad(): boolean
	local input = UserInputService.PreferredInput
	return input == Enum.PreferredInput.Gamepad or input == Enum.PreferredInput.MicroGamepad
end

local function refreshButton()
	button.Text = if usesGamepad() then "Join friend [Y]" else "Join friend"
end

local function clearRows()
	for _, child in list:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
end

local function join(userId: number)
	if busy then
		return
	end
	busy = true
	local ok, result = pcall(function()
		return joinFriend:InvokeServer("Join", userId)
	end)
	busy = false
	if not ok or type(result) ~= "table" then
		LobbyHUDController:Toast("TeleportFailed")
	elseif not result.Ok then
		LobbyHUDController:Toast(tostring(result.Error))
	else
		FriendsController:Close()
	end
end

local function render(entries)
	clearRows()
	local first: GuiObject? = nil
	for index, entry in entries do
		if type(entry) ~= "table" or type(entry.UserId) ~= "number" then
			continue
		end
		local row = template:Clone()
		row.Name = "Row_" .. entry.UserId
		row.LayoutOrder = index
		row.Visible = true
		local nameLabel = row:FindFirstChild("FriendName") :: TextLabel
		local countLabel = row:FindFirstChild("Count") :: TextLabel
		local joinButton = row:FindFirstChild("Join") :: TextButton
		nameLabel.Text = tostring(entry.Name)
		countLabel.Text = ("%d / %d"):format(tonumber(entry.Count) or 0, LobbyConfig.MaxPlayersPerDesert)
		if entry.Full then
			joinButton.Text = "Full"
			joinButton.Active = false
			joinButton.AutoButtonColor = false
			joinButton:AddTag("Gray")
			joinButton:RemoveTag("Green")
		else
			joinButton.Text = "Join"
			joinButton.Activated:Connect(function()
				join(entry.UserId)
			end)
			first = first or joinButton
		end
		row.Parent = list
	end
	empty.Visible = #list:GetChildren() <= 2 -- sadece UIListLayout + UIPadding
	return first
end

local function refresh(focus: boolean)
	local token = openToken
	local ok, result = pcall(function()
		return joinFriend:InvokeServer("List")
	end)
	if not isOpen or token ~= openToken then
		return
	end
	if not ok or type(result) ~= "table" or not result.Ok then
		return -- sıklık sınırı veya hata: mevcut liste kalır
	end
	local first = render(result.List or {})
	if focus and usesGamepad() then
		RunService.PreRender:Wait()
		GuiService.SelectedObject = first or closeButton
	end
end

function FriendsController:IsOpen(): boolean
	return isOpen
end

function FriendsController:Close()
	if not isOpen then
		return
	end
	isOpen = false
	openToken += 1
	panel.Visible = false
	if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(panel) then
		GuiService.SelectedObject = nil
	end
end

function FriendsController:Open()
	if isOpen then
		return
	end
	isOpen = true
	openToken += 1
	local token = openToken
	panel.Visible = true
	empty.Visible = false
	task.spawn(refresh, true)
	task.spawn(function()
		while isOpen and token == openToken do
			task.wait(REFRESH_OPEN)
			if isOpen and token == openToken then
				refresh(false)
			end
		end
	end)
end

function FriendsController:Init()
	joinFriend = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("JoinFriend") :: RemoteFunction
	friendsAction = ReplicatedStorage:WaitForChild("InputContexts"):WaitForChild("Lobby"):WaitForChild("Friends") :: InputAction
	local hud = player:WaitForChild("PlayerGui"):WaitForChild("LobbyHUD")
	button = hud:WaitForChild("FriendsButton") :: TextButton
	panel = hud:WaitForChild("FriendsPanel") :: GuiObject
	list = panel:WaitForChild("List") :: ScrollingFrame
	empty = panel:WaitForChild("Empty") :: TextLabel
	closeButton = panel:WaitForChild("CloseButton") :: TextButton
	template = hud:WaitForChild("RowTemplate") :: Frame
	template.Visible = false
	LobbyHUDController = require(script.Parent:WaitForChild("LobbyHUDController"))
end

function FriendsController:Start()
	panel.Visible = false
	button.Activated:Connect(function()
		if isOpen then
			FriendsController:Close()
		else
			FriendsController:Open()
		end
	end)
	closeButton.Activated:Connect(function()
		FriendsController:Close()
	end)
	friendsAction.Pressed:Connect(function()
		if isOpen then
			FriendsController:Close()
		else
			FriendsController:Open()
		end
	end)
	GuiService.MenuOpened:Connect(function()
		FriendsController:Close()
	end)
	refreshButton()
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refreshButton)
end

return FriendsController
