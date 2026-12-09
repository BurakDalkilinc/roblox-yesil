-- ShopService (G06): kap satın alma. Fiyat ve sıra kuralı sadece sunucuda, Config'den okunur.
-- İstemci yalnızca kap Id'si yollar. Sonuç her zaman bir tablodur: { Ok = true, ContainerId } veya { Ok = false, Error }.
-- Hata anahtarları: Invalid, NotLoaded, Busy, Owned, Locked, NotEnough, Failed.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ContainersConfig = require(Shared:WaitForChild("Config"):WaitForChild("ContainersConfig"))
local BuyContainer = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("BuyContainer") :: RemoteFunction

-- Teknik sabit (denge sayısı değil)
local BUY_COOLDOWN = 0.5 -- sn; oyuncu başına satın alma aralığı

local ShopService = {}

local DataService
local WaterService

local busy: { [Player]: boolean } = {}
local lastBuy: { [Player]: number } = {}

local function fail(key: string)
	return { Ok = false, Error = key }
end

-- Oyuncunun sahip olduğu en yüksek Order'lı kap.
local function getBestOwned(data): ContainersConfig.Container?
	local best = nil
	for _, id in data.OwnedContainers do
		local def = ContainersConfig.ById[id]
		if def and (not best or def.Order > best.Order) then
			best = def
		end
	end
	return best
end

local function tryBuy(player: Player, containerId: any)
	-- 1. girdi doğrulama
	if type(containerId) ~= "string" then
		return fail("Invalid")
	end
	local def = ContainersConfig.ById[containerId]
	if not def then
		return fail("Invalid")
	end

	-- 2. veri yüklendi mi
	local data = DataService:GetData(player)
	if not data or not player:GetAttribute("DataLoaded") then
		return fail("NotLoaded")
	end

	-- 3. bekleme süresi + tek işlem kilidi (ilk yield'den önce alınır)
	if busy[player] then
		return fail("Busy")
	end
	local now = os.clock()
	if now - (lastBuy[player] or -math.huge) < BUY_COOLDOWN then
		return fail("Busy")
	end
	busy[player] = true
	lastBuy[player] = now

	local ok, result = pcall(function()
		-- 4. zaten sahip mi
		if table.find(data.OwnedContainers, def.Id) then
			return fail("Owned")
		end
		-- 5. sıra kuralı: sadece en iyi kabın bir sonrakisi
		local best = getBestOwned(data)
		local nextDef = if best then ContainersConfig.GetNext(best.Id) else nil
		if not nextDef or nextDef.Id ~= def.Id then
			return fail("Locked")
		end
		-- 6. fiyat sadece Config'den
		if not DataService:TrySpendLeaves(player, def.Price) then
			return fail("NotEnough")
		end
		-- 7. ver ve kuşan
		table.insert(data.OwnedContainers, def.Id)
		DataService:MarkDirty(player)
		DataService:PublishOwned(player)
		WaterService:EquipBest(player)
		return { Ok = true, ContainerId = def.Id }
	end)
	busy[player] = nil

	if not ok then
		warn("[ShopService] satın alma hatası:", result)
		return fail("Failed")
	end
	return result
end

function ShopService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	WaterService = require(script.Parent:WaitForChild("WaterService"))
end

function ShopService:Start()
	BuyContainer.OnServerInvoke = function(player: Player, containerId: any)
		local ok, result = pcall(tryBuy, player, containerId)
		if ok and type(result) == "table" then
			return result
		end
		warn("[ShopService] beklenmeyen hata:", result)
		return fail("Failed")
	end

	Players.PlayerRemoving:Connect(function(player)
		busy[player] = nil
		lastBuy[player] = nil
	end)
end

-- Test için: aynı mantığı doğrudan çağırır.
ShopService.TryBuy = tryBuy

return ShopService
