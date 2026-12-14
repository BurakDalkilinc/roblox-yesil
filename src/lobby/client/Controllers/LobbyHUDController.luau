-- LobbyHUDController (lobi, G30): toast bildirimleri. Notify'ı (sunucu -> istemci) sadece bu controller dinler.
-- Diğer controller'lar LobbyHUDController:Toast(key) veya :ToastText(text, time) kullanır.
-- Notify yükü: { Type = "Error", Key } | { Type = "Studio", Host, Players = { ad... } }.

local AvatarEditorService = game:GetService("AvatarEditorService")
local ExperienceNotificationService = game:GetService("ExperienceNotificationService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TextChatService = game:GetService("TextChatService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AudioConfig = require(Shared:WaitForChild("Config"):WaitForChild("AudioConfig"))
local LobbyConfig = require(Shared:WaitForChild("Config"):WaitForChild("LobbyConfig"))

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
	WorldActive = "That world is currently active",
	WorldDeleted = "World deleted",
	DeleteFailed = "Could not delete world",
	LoadSlotsFailed = "Could not load worlds",
	MusicOn = "Music on",
	MusicOff = "Music off",
	FavoriteThanks = "Thank you for supporting the game!",
	NotifyAlready = "Notifications are already enabled",
	NotifyUnavailable = "Not available right now",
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
		-- Geliştirici bilgisi (sadece Studio): kim host, hangi yuva, kimler ışınlanacaktı
		local names = if type(payload.Players) == "table" then table.concat(payload.Players, ", ") else ""
		local slotStr = if type(payload.Slot) == "number" then (", slot=" .. tostring(payload.Slot)) else ""
		local text = ("Teleport (Studio): host=%s%s, players=%s"):format(tostring(payload.Host), slotStr, names)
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
	-- Türkçe klavyelerde "/" Shift+7 olduğu için lobide de T tuşu sohbeti açsın
	local chatInputBar = TextChatService:FindFirstChildOfClass("ChatInputBarConfiguration")
	local chatWindow = TextChatService:FindFirstChildOfClass("ChatWindowConfiguration")
	if chatWindow then
		chatWindow.Enabled = true
	end
	if chatInputBar then
		chatInputBar.Enabled = true
		pcall(function()
			chatInputBar.KeyboardKeyCode = Enum.KeyCode.T
		end)
	end

	-- Tek tıkla Favori ve Güncelleme Bildirimi butonları (ödül şartı olmadan, %100 Roblox kurallarına uygun)
	local lobbyHud = player:WaitForChild("PlayerGui"):FindFirstChild("LobbyHUD")
	local favBtn = lobbyHud and lobbyHud:FindFirstChild("FavoriteButton")
	if favBtn and favBtn:IsA("TextButton") then
		favBtn.Activated:Connect(function()
			local targetPlace = if LobbyConfig.LobbyPlaceId ~= 0 then LobbyConfig.LobbyPlaceId else game.PlaceId
			if targetPlace == 0 then
				LobbyHUDController:Toast("NoLobby")
				return
			end
			pcall(function()
				AvatarEditorService:PromptSetFavorite(targetPlace, Enum.AvatarItemType.Asset, true)
			end)
		end)
	end
	local notifyBtn = lobbyHud and lobbyHud:FindFirstChild("NotifyButton")
	if notifyBtn and notifyBtn:IsA("TextButton") then
		notifyBtn.Activated:Connect(function()
			task.spawn(function()
				local okCan, canPrompt = pcall(function()
					return ExperienceNotificationService:CanPromptOptInAsync()
				end)
				if not okCan then
					LobbyHUDController:Toast("NotifyUnavailable")
					return
				end
				if not canPrompt then
					LobbyHUDController:Toast("NotifyAlready")
					notifyBtn.Visible = false
					return
				end
				pcall(function()
					ExperienceNotificationService:PromptOptIn()
				end)
			end)
		end)
	end

	-- Lobi arka plan müziği (sıcak akustik döngü + M ile aç/kapa)
	local mcfg = AudioConfig.Music
	if mcfg and mcfg.Enabled and mcfg.LobbyTracks and #mcfg.LobbyTracks > 0 then
		local folder = Instance.new("Folder")
		folder.Name = "LobbyMusic"
		folder.Parent = SoundService

		local output = Instance.new("AudioDeviceOutput")
		output.Player = player
		output.Parent = folder

		local eq = Instance.new("AudioEqualizer")
		eq.LowGain = -1.0
		eq.MidGain = -1.5
		eq.HighGain = -3.0
		eq.Parent = folder

		local fader = Instance.new("AudioFader")
		fader.Volume = 0.85
		fader.Parent = folder

		local deck = Instance.new("AudioPlayer")
		deck.Volume = 0
		deck.Looping = false
		deck.Parent = folder

		local function wire(src: Instance, dst: Instance)
			local w = Instance.new("Wire")
			w.SourceInstance = src
			w.TargetInstance = dst
			w.Parent = folder
		end
		wire(deck, fader)
		wire(fader, eq)
		wire(eq, output)

		local muted = false
		local userVol = 0.75
		local function applyLobbyVol()
			fader.Volume = if muted then 0 else (0.85 * userVol)
		end
		applyLobbyVol()

		-- Lobide kompakt ses seviyesi çubuğu (sağ üstte Favorite/Notify altında)
		if lobbyHud then
			local bar = Instance.new("Frame")
			bar.Name = "MusicBar"
			bar.AnchorPoint = Vector2.new(1, 0)
			bar.Position = UDim2.new(1, -16, 0, 174)
			bar.Size = UDim2.fromOffset(124, 38)
			bar.BackgroundColor3 = Color3.fromRGB(250, 238, 202)
			bar.BackgroundTransparency = 0.04
			bar.Parent = lobbyHud
			local c = Instance.new("UICorner")
			c.CornerRadius = UDim.new(0, 14)
			c.Parent = bar
			local st = Instance.new("UIStroke")
			st.Thickness = 2.4
			st.Color = Color3.fromRGB(78, 50, 32)
			st.Parent = bar

			local minus = Instance.new("TextButton")
			minus.Position = UDim2.fromOffset(6, 5)
			minus.Size = UDim2.fromOffset(28, 28)
			minus.BackgroundColor3 = Color3.fromRGB(242, 184, 58)
			minus.Font = Enum.Font.FredokaOne
			minus.Text = "-"
			minus.TextColor3 = Color3.fromRGB(62, 38, 22)
			minus.TextScaled = true
			minus.Parent = bar
			local mc = Instance.new("UICorner")
			mc.CornerRadius = UDim.new(0, 8)
			mc.Parent = minus

			local pct = Instance.new("TextButton")
			pct.Position = UDim2.fromOffset(36, 4)
			pct.Size = UDim2.fromOffset(52, 30)
			pct.BackgroundTransparency = 1
			pct.Font = Enum.Font.FredokaOne
			pct.Text = "75%"
			pct.TextColor3 = Color3.fromRGB(62, 38, 22)
			pct.TextScaled = true
			pct.Parent = bar

			local plus = Instance.new("TextButton")
			plus.AnchorPoint = Vector2.new(1, 0)
			plus.Position = UDim2.new(1, -6, 0, 5)
			plus.Size = UDim2.fromOffset(28, 28)
			plus.BackgroundColor3 = Color3.fromRGB(242, 184, 58)
			plus.Font = Enum.Font.FredokaOne
			plus.Text = "+"
			plus.TextColor3 = Color3.fromRGB(62, 38, 22)
			plus.TextScaled = true
			plus.Parent = bar
			local pc = Instance.new("UICorner")
			pc.CornerRadius = UDim.new(0, 8)
			pc.Parent = plus

			local function syncPct()
				if muted or userVol <= 0.001 then
					pct.Text = "Off"
					pct.TextColor3 = Color3.fromRGB(216, 78, 64)
				else
					pct.Text = ("%d%%"):format(math.floor(userVol * 100 + 0.5))
					pct.TextColor3 = Color3.fromRGB(62, 38, 22)
				end
			end

			minus.Activated:Connect(function()
				muted = false
				userVol = math.max(0, math.floor(userVol * 10 + 0.5) / 10 - 0.1)
				if userVol <= 0.001 then
					muted = true
				end
				applyLobbyVol()
				syncPct()
			end)
			plus.Activated:Connect(function()
				if muted and userVol <= 0.001 then
					userVol = 0.2
				else
					userVol = math.min(1, math.floor(userVol * 10 + 0.5) / 10 + 0.1)
				end
				muted = false
				applyLobbyVol()
				syncPct()
			end)
			pct.Activated:Connect(function()
				muted = not muted
				if not muted and userVol <= 0.001 then
					userVol = 0.75
				end
				applyLobbyVol()
				syncPct()
			end)

			UserInputService.InputBegan:Connect(function(input, processed)
				if processed or input.KeyCode ~= mcfg.MuteKey then
					return
				end
				if UserInputService:GetFocusedTextBox() ~= nil then
					return
				end
				muted = not muted
				applyLobbyVol()
				syncPct()
				LobbyHUDController:Toast(if muted then "MusicOff" else "MusicOn")
			end)
		end

		task.spawn(function()
			local idx = 0
			while folder.Parent do
				idx = (idx % #mcfg.LobbyTracks) + 1
				local track = mcfg.LobbyTracks[idx]
				deck.Volume = 0
				deck.Asset = "rbxassetid://" .. tostring(track.Id)
				local deadline = os.clock() + (mcfg.LoadTimeout or 8)
				while not deck.IsReady and os.clock() < deadline do
					task.wait(0.1)
				end
				if deck.IsReady then
					deck.TimePosition = 0
					deck:Play()
					local target = (track.Volume or 0.2) * AudioConfig.MasterVolume
					TweenService:Create(deck, TweenInfo.new(mcfg.FadeIn, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), { Volume = target }):Play()
					local len = deck.TimeLength
					local waitFor = if len > 4 then (len - math.min(mcfg.FadeOut, 2)) else 60
					local endAt = os.clock() + waitFor
					while os.clock() < endAt and deck.IsPlaying do
						task.wait(0.5)
					end
					if deck.IsPlaying then
						TweenService:Create(deck, TweenInfo.new(mcfg.FadeOut, Enum.EasingStyle.Sine, Enum.EasingDirection.In), { Volume = 0 }):Play()
						task.wait(mcfg.FadeOut)
						deck:Stop()
					end
					task.wait(mcfg.PauseBetween or 3.5)
				else
					task.wait(1)
				end
			end
		end)
	end
end

return LobbyHUDController
