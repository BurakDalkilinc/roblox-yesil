-- CodeService: sunucu yetkili hediye kodu kullanımı (RedeemCode RemoteFunction).
-- Her kod bir dünya kaydında en fazla 1 kez kullanılır (DataService data.RedeemedCodes).
-- Ödül ham Leaves olarak eklenir (DataService:AddLeaves; görev ödülleri gibi çarpan uygulanmaz).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CodesConfig = require(Shared:WaitForChild("Config"):WaitForChild("CodesConfig"))

local CodeService = {}

local DataService
local RedeemCode: RemoteFunction
local lastTry: { [Player]: number } = {}

local function normalize(raw: unknown): string?
	if type(raw) ~= "string" then
		return nil
	end
	local trimmed = string.match(raw, "^%s*(.-)%s*$")
	if not trimmed or #trimmed == 0 or #trimmed > CodesConfig.MaxLength then
		return nil
	end
	return string.upper(trimmed)
end

local function onRedeem(player: Player, rawCode: unknown)
	local now = os.clock()
	if now - (lastTry[player] or -math.huge) < CodesConfig.RedeemCooldown then
		return { Ok = false, Error = "Busy" }
	end
	lastTry[player] = now

	local data = DataService:GetData(player)
	if not data then
		return { Ok = false, Error = "Busy" }
	end

	local code = normalize(rawCode)
	if not code then
		return { Ok = false, Error = "CodeInvalid" }
	end

	local def = CodesConfig.ByCode[code]
	if not def or not def.Active then
		return { Ok = false, Error = "CodeInvalid" }
	end

	if type(data.RedeemedCodes) ~= "table" then
		data.RedeemedCodes = {}
	end
	if data.RedeemedCodes[code] == true then
		return { Ok = false, Error = "CodeUsed" }
	end

	data.RedeemedCodes[code] = true
	DataService:AddLeaves(player, def.Leaves)
	DataService:MarkDirty(player)

	return { Ok = true, Reward = def.Leaves }
end

function CodeService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	RedeemCode = remotes:WaitForChild("RedeemCode") :: RemoteFunction
end

function CodeService:Start()
	RedeemCode.OnServerInvoke = onRedeem
	Players.PlayerRemoving:Connect(function(player)
		lastTry[player] = nil
	end)
end

return CodeService
