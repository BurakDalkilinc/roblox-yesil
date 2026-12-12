-- ShopService (G06, G11): kap ve karakter geliştirmesi satın alma. Fiyat ve sıra kuralı sadece sunucuda, Config'den okunur.
-- İstemci yalnızca Id yollar. Sonuç her zaman bir tablodur:
--   BuyContainer: { Ok = true, ContainerId } veya { Ok = false, Error }
--   BuyUpgrade:   { Ok = true, UpgradeId, Level } veya { Ok = false, Error }
-- Hata anahtarları: Invalid, NotLoaded, Busy, Owned, Locked, Max, NotEnough, Failed.
-- Kap ve geliştirme alımları aynı kilidi ve bekleme süresini paylaşır.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ContainersConfig = require(Shared:WaitForChild("Config"):WaitForChild("ContainersConfig"))
local UpgradesConfig = require(Shared:WaitForChild("Config"):WaitForChild("UpgradesConfig"))
local BuyContainer = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("BuyContainer") :: RemoteFunction
local MountsConfig = require(Shared:WaitForChild("Config"):WaitForChild("MountsConfig"))
local BuyMount = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("BuyMount") :: RemoteFunction
local BuyUpgrade = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("BuyUpgrade") :: RemoteFunction
local HoseConfig = require(Shared:WaitForChild("Config"):WaitForChild("HoseConfig"))
local BuyHose = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("BuyHose") :: RemoteFunction
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

-- Teknik sabit (denge sayısı değil)
local BUY_COOLDOWN = 0.5 -- sn; oyuncu başına satın alma aralığı

local ShopService = {}
ShopService.Purchased = Signal.new() -- G40: (player, kind: "Container" | "Upgrade" | "Mount" | "Hose", id) başarılı satın alma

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

-- Ortak giriş: veri yüklendi mi + bekleme süresi + tek işlem kilidi (ilk yield'den önce alınır).
-- body(data) bir sonuç tablosu döndürür.
local function withLock(player: Player, body: (any) -> any)
	local data = DataService:GetData(player)
	if not data or not player:GetAttribute("DataLoaded") then
		return fail("NotLoaded")
	end
	if busy[player] then
		return fail("Busy")
	end
	local now = os.clock()
	if now - (lastBuy[player] or -math.huge) < BUY_COOLDOWN then
		return fail("Busy")
	end
	busy[player] = true
	lastBuy[player] = now

	local ok, result = pcall(body, data)
	busy[player] = nil

	if not ok then
		warn("[ShopService] satın alma hatası:", result)
		return fail("Failed")
	end
	return result
end

local function tryBuy(player: Player, containerId: any)
	-- girdi doğrulama
	if type(containerId) ~= "string" then
		return fail("Invalid")
	end
	local def = ContainersConfig.ById[containerId]
	if not def then
		return fail("Invalid")
	end

	return withLock(player, function(data)
		-- zaten sahip mi
		if table.find(data.OwnedContainers, def.Id) then
			return fail("Owned")
		end
		-- sıra kuralı: sadece en iyi kabın bir sonrakisi
		local best = getBestOwned(data)
		local nextDef = if best then ContainersConfig.GetNext(best.Id) else nil
		if not nextDef or nextDef.Id ~= def.Id then
			return fail("Locked")
		end
		-- fiyat sadece Config'den
		if not DataService:TrySpendLeaves(player, def.Price) then
			return fail("NotEnough")
		end
		-- ver ve kuşan
		table.insert(data.OwnedContainers, def.Id)
		DataService:MarkDirty(player)
		DataService:PublishOwned(player)
		WaterService:EquipBest(player)
		ShopService.Purchased:Fire(player, "Container", def.Id)
		return { Ok = true, ContainerId = def.Id }
	end)
end

local function tryBuyUpgrade(player: Player, upgradeId: any)
	if type(upgradeId) ~= "string" then
		return fail("Invalid")
	end
	local def = UpgradesConfig.ById[upgradeId]
	if not def then
		return fail("Invalid")
	end

	return withLock(player, function(data)
		-- seviye ve fiyat sadece sunucudaki veriden + Config'den
		local level = UpgradesConfig.ClampLevel(def.Id, data.Upgrades[def.Id])
		local price = UpgradesConfig.GetPrice(def.Id, level)
		if level >= def.MaxLevel or not price then
			return fail("Max")
		end
		if not DataService:TrySpendLeaves(player, price) then
			return fail("NotEnough")
		end
		DataService:SetUpgradeLevel(player, def.Id, level + 1)
		-- etki hemen: kapasite, dolum süresi, yürüyüş hızı
		WaterService:EquipBest(player)
		ShopService.Purchased:Fire(player, "Upgrade", def.Id)
		return { Ok = true, UpgradeId = def.Id, Level = level + 1 }
	end)
end

-- G21: binek satın alma / geliştirme. Seviye ve fiyat sadece sunucudaki veriden + Config'den.
local function tryBuyMount(player: Player, mountId: any)
	if type(mountId) ~= "string" then
		return fail("Invalid")
	end
	local def = MountsConfig.ById[mountId]
	if not def then
		return fail("Invalid")
	end
	return withLock(player, function(data)
		local level = MountsConfig.ClampLevel(def.Id, data.Mounts[def.Id])
		local price = MountsConfig.GetPrice(def.Id, level)
		if level >= def.MaxLevel or not price then
			return fail("Max")
		end
		if not DataService:TrySpendLeaves(player, price) then
			return fail("NotEnough")
		end
		DataService:SetMountLevel(player, def.Id, level + 1)
		-- binmişse hız hemen yenilenir
		WaterService:ApplyWalkSpeed(player)
		ShopService.Purchased:Fire(player, "Mount", def.Id)
		return { Ok = true, MountId = def.Id, Level = level + 1 }
	end)
end

-- G44: hortum satın alma / geliştirme (argümansız). Seviye ve fiyat sadece sunucudaki veriden + Config'den.
local function tryBuyHose(player: Player)
	return withLock(player, function(data)
		local level = HoseConfig.ClampLevel(data.Hose)
		local price = HoseConfig.GetPrice(level)
		if level >= HoseConfig.MaxLevel or not price then
			return fail("Max")
		end
		if not DataService:TrySpendLeaves(player, price) then
			return fail("NotEnough")
		end
		DataService:SetHoseLevel(player, level + 1)
		ShopService.Purchased:Fire(player, "Hose", "Hose")
		return { Ok = true, Level = level + 1 }
	end)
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

	BuyUpgrade.OnServerInvoke = function(player: Player, upgradeId: any)
		local ok, result = pcall(tryBuyUpgrade, player, upgradeId)
		if ok and type(result) == "table" then
			return result
		end
		warn("[ShopService] beklenmeyen hata:", result)
		return fail("Failed")
	end

	BuyMount.OnServerInvoke = function(player: Player, mountId: any)
		local ok, result = pcall(tryBuyMount, player, mountId)
		if ok and type(result) == "table" then
			return result
		end
		warn("[ShopService] beklenmeyen hata:", result)
		return fail("Failed")
	end

	BuyHose.OnServerInvoke = function(player: Player)
		local ok, result = pcall(tryBuyHose, player)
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
ShopService.TryBuyUpgrade = tryBuyUpgrade
ShopService.TryBuyMount = tryBuyMount
ShopService.TryBuyHose = tryBuyHose

return ShopService
