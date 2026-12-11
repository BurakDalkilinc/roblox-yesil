-- SafeTeleport (G30): TeleportService:TeleportAsync sarmalayıcısı (resmi "Handle failed teleports" kalıbı). Sadece sunucuda.
--   * TeleportAsync pcall ile ATTEMPT_LIMIT kez denenir.
--   * Çağrı başarılı olup ışınlanma son anda düşerse TeleportInitFailed gelir: Flooded / Failure ise oyuncu tek başına
--     aynı seçeneklerle yeniden denenir (en çok RETRY_LIMIT kez), başka sonuçta ya da deneme bitince Failed ateşlenir.
-- Failed(player, resultName, message): çağıran taraf oyuncuya hata gösterir (ped yeniden açılır vb.).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")

local Signal = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("Signal"))

-- Teknik sabitler (denge değil)
local ATTEMPT_LIMIT = 3
local RETRY_DELAY = 1
local FLOOD_DELAY = 15
local RETRY_LIMIT = 2 -- TeleportInitFailed sonrası oyuncu başına yeniden deneme

local SafeTeleport = {}
SafeTeleport.Failed = Signal.new()

local retries: { [Player]: number } = {}

function SafeTeleport.Teleport(placeId: number, players: { Player }, options: TeleportOptions?)
	local success, result
	for attempt = 1, ATTEMPT_LIMIT do
		success, result = pcall(function()
			return TeleportService:TeleportAsync(placeId, players, options)
		end)
		if success then
			break
		end
		if attempt < ATTEMPT_LIMIT then
			task.wait(RETRY_DELAY)
		end
	end
	if not success then
		warn("[SafeTeleport] TeleportAsync başarısız:", result)
	end
	return success, result
end

local function onInitFailed(player: Player, teleportResult: Enum.TeleportResult, message: string, placeId: number, options: TeleportOptions?)
	local count = (retries[player] or 0) + 1
	retries[player] = count
	local retryable = teleportResult == Enum.TeleportResult.Flooded or teleportResult == Enum.TeleportResult.Failure
	if not retryable or count > RETRY_LIMIT then
		warn("[SafeTeleport] ışınlanma başarısız:", player.UserId, teleportResult.Name, message)
		retries[player] = nil
		SafeTeleport.Failed:Fire(player, teleportResult.Name, message)
		return
	end
	task.wait(if teleportResult == Enum.TeleportResult.Flooded then FLOOD_DELAY else RETRY_DELAY)
	if player.Parent ~= Players then
		return
	end
	local ok = SafeTeleport.Teleport(placeId, { player }, options)
	if not ok then
		retries[player] = nil
		SafeTeleport.Failed:Fire(player, "Failure", "retry failed")
	end
end

if RunService:IsServer() then
	TeleportService.TeleportInitFailed:Connect(onInitFailed)
	Players.PlayerRemoving:Connect(function(player)
		retries[player] = nil
	end)
end

return SafeTeleport
