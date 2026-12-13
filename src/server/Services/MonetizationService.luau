-- MonetizationService (G46, PLAN 11.7): üç kalıcı game pass (2x / 4x / 8x Leaves ve kap kapasitesi).
--
-- Sahiplik:
--   * Girişte her pass için UserOwnsGamePassAsync (pcall, birkaç deneme). Hata olursa o pass "bilinmiyor" kalır,
--     oyun bozulmaz, bir süre sonra yeniden denenir.
--   * Oyun içinde satın alınca PromptGamePassPurchaseFinished (sunucuda sonuç güvenilir) ile anında açılır.
--   * RefreshInterval'da bir yeniden kontrol edilir: ücretsiz deneme (free trial) biter ya da pass web'den alınırsa
--     durum güncellenir. Rehber: pass faydası kayda yazılmaz, her oturumda canlı kontrolden kurulur.
-- Çarpan: BoostService'e "GamePass" kaynağı, { Leaves = m, Capacity = m }. m = sahip olunan EN YÜKSEK pass'in
--   çarpanı (pass'ler birbiriyle çarpılmaz). Yağmurla çarpılır, kapasite BoostService'te MaxCapacityBoost ile sınırlı.
-- Sıra: oyun içinde sadece sıradaki pass (en yüksek sahip olunan + 1) için satın alma penceresi açılır, sunucu doğrular.
--   Web'den sırasız alınan pass'te de en yüksek geçerlidir (oyuncu cezalandırılmaz).
-- Gösterim: Player attribute "PassTier" (sadece istemci UI'ı içindir; çarpan sunucudaki tablodan okunur).
-- Remote: Remotes.BuyPass (RemoteFunction, Studio nesnesi): istemci Tier yollar, dönüş { Ok } veya { Ok = false, Error }.
--   Error: Invalid, NotLoaded, Busy, Unavailable, Owned, Locked, Failed.
-- Test kancası: GameConfig.Debug.Enabled iken workspace attribute'u "DebugPassTier" (0-3) sahipliği API yerine
--   bu değerle kurar (attribute silinince API'ye döner). Yayında Debug kapalıdır.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local MonetizationConfig = require(Config:WaitForChild("MonetizationConfig"))
local GameConfig = require(Config:WaitForChild("GameConfig"))

local MonetizationService = {}

local BoostService
local BuyPass: RemoteFunction

local owned: { [Player]: { [number]: boolean } } = {} -- [tier] = true/false (nil = henüz bilinmiyor)
local tiers: { [Player]: number } = {} -- sunucudaki gerçek değer (çarpan buradan)
local checking: { [Player]: boolean } = {}
local loaded: { [Player]: boolean } = {} -- ilk kontrol bitti mi
local lastRequest: { [Player]: number } = {}

local function fail(key: string)
	return { Ok = false, Error = key }
end

local function debugTier(): number?
	if not GameConfig.Debug.Enabled then
		return nil
	end
	local value = workspace:GetAttribute("DebugPassTier")
	if type(value) == "number" and value == value then
		return math.clamp(math.floor(value), 0, #MonetizationConfig.Passes)
	end
	return nil
end

-- Sahip olunan en yüksek Tier'ı hesaplar; değiştiyse attribute'u yazar ve çarpanları yeniler.
local function recompute(player: Player)
	local set = owned[player]
	if not set or player.Parent ~= Players then
		return
	end
	local best = 0
	for _, pass in MonetizationConfig.Passes do
		if set[pass.Tier] == true and pass.Tier > best then
			best = pass.Tier
		end
	end
	player:SetAttribute(MonetizationConfig.AttributeName, best)
	if tiers[player] ~= best then
		tiers[player] = best
		BoostService:NotifyChanged()
	end
end

-- Tek pass için sahiplik (pcall + denemeler). Dönüş: true/false, hata sürerse nil.
local function queryOwns(player: Player, pass: MonetizationConfig.Pass): boolean?
	for attempt = 0, #MonetizationConfig.RetryDelays do
		if attempt > 0 then
			task.wait(MonetizationConfig.RetryDelays[attempt])
		end
		if player.Parent ~= Players then
			return nil
		end
		local ok, result = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, pass.GamePassId)
		if ok and type(result) == "boolean" then
			return result
		end
		warn("[MonetizationService] sahiplik kontrolü başarısız:", pass.Tier, result)
	end
	return nil
end

-- Tüm pass'lerin sahipliğini kontrol eder. Bir pass bilinemezse FailedRetryDelay sonra yeniden denenir.
local function refresh(player: Player)
	if checking[player] or not owned[player] then
		return
	end
	checking[player] = true
	local forced = debugTier()
	local anyFailed = false
	for _, pass in MonetizationConfig.Passes do
		local set = owned[player]
		if not set then
			break
		end
		if forced then
			-- Test: sahiplik debug değerinden, ama oyun içi test satın almalarını koru
			set[pass.Tier] = pass.Tier <= forced or set[pass.Tier] == true
		elseif not MonetizationConfig.IsAvailable(pass) then
			set[pass.Tier] = false -- Id 0: etkisiz
		else
			local result = queryOwns(player, pass)
			if result == nil then
				anyFailed = true -- önceki değer korunur (bilinmiyorsa etkisiz)
			elseif owned[player] then
				owned[player][pass.Tier] = result
			end
		end
	end
	checking[player] = nil
	if owned[player] then
		loaded[player] = true
	end
	recompute(player)
	if anyFailed then
		task.delay(MonetizationConfig.FailedRetryDelay, function()
			if owned[player] then
				refresh(player)
			end
		end)
	end
end

local function onPlayerAdded(player: Player)
	if owned[player] then
		return
	end
	owned[player] = {}
	tiers[player] = 0
	player:SetAttribute(MonetizationConfig.AttributeName, 0)
	task.spawn(refresh, player)
end

local function onPlayerRemoving(player: Player)
	owned[player] = nil
	tiers[player] = nil
	checking[player] = nil
	loaded[player] = nil
	lastRequest[player] = nil
end

-- Sıradaki pass: en yüksek sahip olunanın bir üstü (yoksa nil).
local function nextTier(player: Player): number?
	local t = (tiers[player] or 0) + 1
	return if MonetizationConfig.ByTier[t] then t else nil
end

local function onBuyRequest(player: Player, tier: any)
	-- sıklık sınırı (ilk iş, yield yok)
	local now = os.clock()
	if now - (lastRequest[player] or -math.huge) < MonetizationConfig.RequestCooldown then
		return fail("Busy")
	end
	lastRequest[player] = now

	if type(tier) ~= "number" or tier ~= tier or tier % 1 ~= 0 then
		return fail("Invalid")
	end
	local pass = MonetizationConfig.ByTier[tier]
	if not pass then
		return fail("Invalid")
	end
	if not owned[player] or not loaded[player] then
		return fail("NotLoaded")
	end
	if not MonetizationConfig.IsAvailable(pass) then
		return fail("Unavailable")
	end
	if (tiers[player] or 0) >= tier then
		return fail("Owned")
	end
	if nextTier(player) ~= tier then
		return fail("Locked") -- sırası gelmeyen pass için pencere açılmaz
	end
	local ok, err = pcall(MarketplaceService.PromptGamePassPurchase, MarketplaceService, player, pass.GamePassId)
	if not ok then
		warn("[MonetizationService] satın alma penceresi açılamadı:", err)
		return fail("Failed")
	end
	return { Ok = true }
end

-- Sunucuda wasPurchased sonucu kesindir (rehber). Ücretsiz denemede de true gelir: fayda kayda yazılmadığı için
-- deneme bitince RefreshInterval kontrolü kaldırır.
local function onPurchaseFinished(player: Player, gamePassId: number, wasPurchased: boolean)
	local pass = MonetizationConfig.ById[gamePassId]
	if not pass or not wasPurchased then
		return
	end
	local set = owned[player]
	if not set then
		return
	end
	set[pass.Tier] = true
	recompute(player)
end

-- Kaynağın çarpanı (sunucu tablosundan; istemcinin yazdığı attribute etkisizdir).
function MonetizationService:GetMultiplier(player: Player): number
	return MonetizationConfig.GetMultiplier(tiers[player])
end

function MonetizationService:Init()
	BoostService = require(script.Parent:WaitForChild("BoostService"))
	BuyPass = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("BuyPass") :: RemoteFunction
end

function MonetizationService:Start()
	BoostService:RegisterSource("GamePass", function(player: Player)
		local m = MonetizationService:GetMultiplier(player)
		if m > 1 then
			return { Leaves = m, Capacity = m }
		end
		return nil
	end)

	BuyPass.OnServerInvoke = onBuyRequest
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(onPurchaseFinished)

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end

	-- Periyodik yeniden kontrol (deneme süresi bitişi, web'den alım, iade)
	task.spawn(function()
		while true do
			task.wait(MonetizationConfig.RefreshInterval)
			for _, player in Players:GetPlayers() do
				task.spawn(refresh, player)
			end
		end
	end)

	if GameConfig.Debug.Enabled then
		workspace:GetAttributeChangedSignal("DebugPassTier"):Connect(function()
			-- Değer değişince sahiplik baştan kurulur (silinince API'ye dönülür)
			for _, player in Players:GetPlayers() do
				if owned[player] then
					owned[player] = {}
				end
				task.spawn(refresh, player)
			end
		end)
	end
end

return MonetizationService
