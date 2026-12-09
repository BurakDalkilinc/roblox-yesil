-- SessionService: sunucunun host'unu belirler ve host'un çölünü yükletir (PLAN.md 3).
-- Host: TeleportData.HostUserId varsa o, yoksa ilk giren oyuncu. Bir kez belirlenir.
-- Not: TeleportData istemci tarafından değiştirilebilir; lobi (M4) reserved server ile güvenli hale getirecek.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signal = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("Signal"))


local SessionService = {}
SessionService.DesertLoaded = Signal.new()

local DataService
local hostUserId = nil

local function isValidUserId(value)
	return type(value) == "number"
		and value == value
		and value > 0
		and value < math.huge
		and value == math.floor(value)
end

local function readTeleportHost(player)
	local ok, joinData = pcall(function()
		return player:GetJoinData()
	end)
	if not ok or type(joinData) ~= "table" then
		return nil
	end
	local teleportData = joinData.TeleportData
	if type(teleportData) ~= "table" then
		return nil
	end
	local id = teleportData.HostUserId
	return if isValidUserId(id) then id else nil
end

local function onPlayerAdded(player)
	if hostUserId then
		return
	end
	hostUserId = readTeleportHost(player) or player.UserId
	workspace:SetAttribute("HostUserId", hostUserId)

	local desertData = DataService:LoadDesert(hostUserId)
	workspace:SetAttribute("DesertLoaded", true)
	SessionService.DesertLoaded:Fire(desertData)
end

function SessionService:GetHostUserId()
	return hostUserId
end

function SessionService:IsHost(player)
	return hostUserId ~= nil and player.UserId == hostUserId
end

function SessionService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
end

function SessionService:Start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

return SessionService
