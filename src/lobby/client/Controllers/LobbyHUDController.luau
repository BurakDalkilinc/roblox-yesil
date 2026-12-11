-- LobbyHUDController (lobi, G30): toast bildirimleri. Notify'ı (sunucu -> istemci) sadece bu controller dinler.
-- Diğer controller'lar LobbyHUDController:Toast(key) veya :ToastText(text, time) kullanır.
-- Notify yükü: { Type = "Error", Key } | { Type = "Studio", Host, Players = { ad... } }.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local TOAST_TIME = 2
local STUDIO_TOAST_TIME = 5

local TOAST_TEXT = {
	PadFull = "This pad is full",
	DesertFull = "That desert is full",
	TeleportFailed = "Teleport failed. Try again.",
	NoLobby = "Not available here",
	Busy = "Please wait",
	Gone = "Your friend left the desert",
	Invalid = "Not available",
}

local LobbyHUDController = {}

local player = Players.LocalPlayer
local holder: Frame
local template: CanvasGroup
local active: { [string]: { Frame: CanvasGroup, ExpireAt: number } } = {}

local function tween(obj: Instance, time: number, props)
	local tw = TweenService:Create(obj, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
	tw:Play()
	return tw
end

function LobbyHUDController:ToastText(key: string, text: string, duration: number?)
	local now = os.clock()
	local life = duration or TOAST_TIME
	local entry = active[key]
	if entry then
		entry.ExpireAt = now + life
		local label = entry.Frame:FindFirstChild("Label") :: TextLabel?
		if label then
			label.Text = text
		end
		return
	end
	local toast = template:Clone()
	toast.Name = "Toast_" .. key
	toast.Visible = true
	toast.GroupTransparency = 1;
	(toast:WaitForChild("Label") :: TextLabel).Text = text
	toast.Parent = holder
	local newEntry = { Frame = toast, ExpireAt = now + life }
	active[key] = newEntry
	tween(toast, 0.15, { GroupTransparency = 0 })
	task.spawn(function()
		while os.clock() < newEntry.ExpireAt do
			task.wait(0.05)
		end
		active[key] = nil
		tween(toast, 0.2, { GroupTransparency = 1 }).Completed:Wait()
		toast:Destroy()
	end)
end

function LobbyHUDController:Toast(key: string)
	local text = TOAST_TEXT[key]
	if text then
		self:ToastText(key, text)
	end
end

local function onNotify(payload)
	if type(payload) ~= "table" then
		return
	end
	if payload.Type == "Error" and type(payload.Key) == "string" then
		LobbyHUDController:Toast(payload.Key)
	elseif payload.Type == "Studio" then
		-- Geliştirici bilgisi (sadece Studio): kim host, kimler ışınlanacaktı
		local names = if type(payload.Players) == "table" then table.concat(payload.Players, ", ") else ""
		local text = ("Teleport (Studio): host=%s, players=%s"):format(tostring(payload.Host), names)
		LobbyHUDController:ToastText("Studio", text, STUDIO_TOAST_TIME)
	end
end

function LobbyHUDController:Init()
	local playerGui = player:WaitForChild("PlayerGui")
	local notifications = playerGui:WaitForChild("Notifications")
	holder = notifications:WaitForChild("ToastHolder") :: Frame
	template = holder:WaitForChild("ToastTemplate") :: CanvasGroup
	template.Visible = false
end

function LobbyHUDController:Start()
	local notify = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Notify") :: RemoteEvent
	notify.OnClientEvent:Connect(onNotify)
end

return LobbyHUDController
