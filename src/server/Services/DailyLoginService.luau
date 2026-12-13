--!strict
-- DailyLoginService (G48): günlük giriş ödülü (sunucu yetkili, remote yok).
-- Ödül UTC gününde bir kez otomatik verilir; kaçırılan gün seriyi bozmaz, son günden sonra 1. güne döner.
-- İstemciye Player attribute'larıyla gider: LoginDay, LoginSeq, LoginGain, LoginNextAt.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

local CONFIG = GameConfig.DailyLogin
local REWARDS = CONFIG.Rewards
local REWARD_COUNT = #REWARDS

local DailyLoginService = {}
DailyLoginService.Claimed = Signal.new() -- (player, day, reward, skin)

local DataService: any
local QuestService: any

local seq: { [Player]: number } = {} -- bu oturumda verilen ödül sayacı
local lastGain: { [Player]: number } = {} -- bu oturumda verilen son Leaves miktarı

local function isFinite(x: any): boolean
	return type(x) == "number" and x == x and x > -math.huge and x < math.huge
end

local function setIfChanged(player: Player, name: string, value: any)
	if player:GetAttribute(name) ~= value then
		player:SetAttribute(name, value)
	end
end

-- Kayıttan gelen Login tablosunu doğrular.
local function sanitizeLogin(data: any): { Day: number, LastClaimDay: number }
	if type(data.Login) ~= "table" then
		data.Login = { Day = 0, LastClaimDay = 0 }
	end
	local login = data.Login
	local day = if isFinite(login.Day) then math.floor(login.Day) else 0
	login.Day = math.clamp(day, 0, REWARD_COUNT)
	login.LastClaimDay = if isFinite(login.LastClaimDay) then math.floor(login.LastClaimDay) else 0
	return login
end

local function publish(player: Player, login: { Day: number, LastClaimDay: number })
	-- LoginSeq en son yazılır: istemci LoginSeq değişimini dinlediğinde diğer attribute'lar hazır olur.
	setIfChanged(player, "LoginDay", login.Day)
	setIfChanged(player, "LoginGain", lastGain[player] or 0)
	setIfChanged(player, "LoginNextAt", QuestService:GetDayEndsAt(login.LastClaimDay))
	setIfChanged(player, "LoginSeq", seq[player] or 0)
end

-- Günlük ödül hakkı varsa verir (yield yok: önce kayıt güncellenir, sonra Leaves eklenir).
local function tryClaim(player: Player)
	if REWARD_COUNT <= 0 or player.Parent ~= Players then
		return
	end
	local data = DataService:GetData(player)
	if not data then
		return
	end
	local login = sanitizeLogin(data)
	local today: number = QuestService:GetDay()
	if login.LastClaimDay >= today then
		publish(player, login)
		return
	end

	local nextDay = (login.Day % REWARD_COUNT) + 1
	local reward = REWARDS[nextDay]
	login.Day = nextDay
	login.LastClaimDay = today

	DataService:AddLeaves(player, reward)
	DataService:MarkDirty(player)

	seq[player] = (seq[player] or 0) + 1
	lastGain[player] = reward

	local skin: string? = if nextDay == REWARD_COUNT then CONFIG.BonusSkin else nil
	DailyLoginService.Claimed:Fire(player, nextDay, reward, skin)
	publish(player, login)
end

-- Test yardımcısı (sadece sunucu kodu çağırır).
function DailyLoginService:Check(player: Player)
	tryClaim(player)
end

function DailyLoginService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	QuestService = require(script.Parent:WaitForChild("QuestService"))
end

function DailyLoginService:Start()
	DataService.ProfileLoaded:Connect(function(player: Player)
		tryClaim(player)
	end)
	for _, player in Players:GetPlayers() do
		if DataService:GetData(player) then
			task.spawn(tryClaim, player)
		end
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		seq[player] = nil
		lastGain[player] = nil
	end)

	-- Açık oyunda UTC gün dönümünü yakala
	task.spawn(function()
		while true do
			task.wait(CONFIG.CheckInterval)
			for _, player in Players:GetPlayers() do
				if DataService:GetData(player) then
					tryClaim(player)
				end
			end
		end
	end)
end

return DailyLoginService
