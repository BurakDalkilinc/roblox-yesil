-- WaterService: kap kuşanma, vahada dolum ve dökme (PLAN.md 2, 5.3).
-- Su, kap ve Yaprak hesapları sadece sunucuda. Anlık durum Player attribute'larındadır:
-- Container, Capacity, FillTime, Water. İstemci yalnızca "dök" der, argüman göndermez.
-- G32: Pour basılı tutuldukça istemci her PourTick'te bir istek yollar. Sunucu oyuncu başına bir "dökme hakkı"
-- biriktirir (PourRate x geçen süre, en çok PourRate x PourTick x 2) ve her istekte en çok bu hakkın tam kısmını
-- döker. İstek sıklığını artırmak fazla su döktürmez.
-- G35b: istek nişan noktasını (Vector3) taşır. Sunucu doğrular (tip, NaN/sonsuz, karaktere yatay uzaklık, bölge),
-- yüksekliği kendisi belirler. Su sadece fırça izine gider (G39: önceki nişan noktasından bu noktaya ~6 stud
-- kapsül, ZoneService:AddWater). Dolu ize dökünce su harcanmaz, uyarı çıkmaz, akış yine görünür. Dökme durumu herkese Player attribute'larıyla yayınlanır:
-- Pouring (bool) ve PourAim (Vector3, zemine oturmuş nokta). PourRequest:FireServer(false) = bıraktım.
-- G44: hortum. HoseRequest:FireServer(true) takar (vahaya ya da bağlı kanala yakınken), false çıkarır. Takılıyken
-- dökme aynı yoldan (nişan, fırça, kesir) ama kaptan değil sınırsız kaynaktan, HoseConfig hızıyla akar.
-- Sunucu her dolum adımında oyuncunun takılma noktasına uzaklığını ve kaynağın (kanal bağlı mı) geçerliliğini
-- kontrol eder; uzunluk aşılırsa hortum kopar ("HoseSnapped"). Player attribute'ları: HoseOn (bool), HoseAnchor (Vector3).
-- G44: su kulesi. Kuleye yakın oyuncunun kabı vahayla aynı hızla kuleden dolar, kuledeki su azalır.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ContainersConfig = require(Shared:WaitForChild("Config"):WaitForChild("ContainersConfig"))
local UpgradesConfig = require(Shared:WaitForChild("Config"):WaitForChild("UpgradesConfig"))
local MountsConfig = require(Shared:WaitForChild("Config"):WaitForChild("MountsConfig"))
local HoseConfig = require(Shared:WaitForChild("Config"):WaitForChild("HoseConfig"))
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local PourRequest = Remotes:WaitForChild("PourRequest") :: RemoteEvent
local Notify = Remotes:WaitForChild("Notify") :: RemoteEvent
local HoseRequest = Remotes:WaitForChild("HoseRequest") :: RemoteEvent

-- Teknik sabitler (denge sayısı değil)
local FILL_STEP = 0.2 -- sn; dolum döngüsü aralığı, attribute en fazla 5 kez/sn yazılır
local ERROR_NOTIFY_INTERVAL = 1.5 -- sn; hata bildirimi oyuncu başına
local MIN_REQUEST_GAP = 0.1 -- sn; bundan sık gelen dökme istekleri işlenmeden atılır (spam koruması, G32)
local AIM_MIN_MOVE = 0.25 -- stud; PourAim bundan az değiştiyse yeniden yazılmaz (ağ)
local AIM_LIMIT = 1e6 -- stud; bundan büyük koordinat geçersiz
local SPAM_WINDOW = 1 -- sn
local SPAM_LIMIT = 20 -- bu penceredeki istek sayısı aşılırsa bir kez uyarı
local HOSE_WATER = 1e6 -- hortumda "kaptaki su" yerine geçen sınırsız miktar (AddWater sınırı)
local TOWER_NEAR_Y = 10 -- stud; kuleden dolumda dikey tolerans

local WaterService = {}
-- G40: görev olayları (sadece sunucu)
WaterService.Filled = Signal.new() -- (player, atCanal: boolean) kap tamamen doldu
WaterService.Poured = Signal.new() -- (player, charged: number, zoneId: number) kaptan (G44: ya da hortumdan) düşülen su
WaterService.HoseAttached = Signal.new() -- G44: (player, source: string) hortum takıldı

local DataService
local ZoneService
local StructureService
local BoostService
local WaterTowerHandler

-- G44: takılı hortumlar. Source: "Oasis" ya da kanalın yapı Id'si. Anchor: zemindeki takılma noktası.
type Hose = { Source: string, Anchor: Vector3 }
local hoses: { [Player]: Hose } = {}
local lastHoseRequest: { [Player]: number } = {}

type PlayerState = {
	LastPour: number, -- son işlenen istek
	LastValid: number, -- son geçerli dökme isteği (Pouring bununla düşer, G35b)
	HoldPoured: boolean, -- bu basılı tutuşta (kesintisiz istekler) su döküldü mü (G32)
	Credit: number, -- birikmiş dökme hakkı (su, kesirli)
	CreditTime: number, -- hakkın son güncellendiği an
	LastError: number,
	WindowStart: number,
	WindowCount: number,
	SpamWarned: boolean,
}
local states: { [Player]: PlayerState } = {}

local function getState(player: Player): PlayerState
	local state = states[player]
	if not state then
		state = {
			LastPour = -math.huge,
			LastValid = -math.huge,
			HoldPoured = false,
			Credit = 0,
			CreditTime = -math.huge,
			LastError = -math.huge,
			WindowStart = 0,
			WindowCount = 0,
			SpamWarned = false,
		}
		states[player] = state
	end
	return state
end

local function notifyError(player: Player, state: PlayerState, key: string)
	local now = os.clock()
	if now - state.LastError < ERROR_NOTIFY_INTERVAL then
		return
	end
	state.LastError = now
	Notify:FireClient(player, { Type = "Error", Key = key })
end

local function getRoot(player: Player): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then
		return nil
	end
	return root
end

-- Kap kuşanma ---------------------------------------------------------------

-- Yürüyüş hızı geliştirmesi: Character Controller Library projede seçili değil (Avatar Settings'te
-- kullanıcı seçer), bu yüzden sunucuda Humanoid.WalkSpeed yazılır.
function WaterService:ApplyWalkSpeed(player: Player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	local level = player:GetAttribute(UpgradesConfig.AttributeName("WalkSpeed"))
	local speed = GameConfig.BaseWalkSpeed * UpgradesConfig.GetMultiplier("WalkSpeed", if type(level) == "number" then level else 0)
	-- G21 + canlı deve: binmişse binilen devenin seviye çarpanı (başkasının devesi de olabilir)
	if player:GetAttribute("Mounted") == true then
		local rideLevel = player:GetAttribute("RidingCamelLevel")
		if type(rideLevel) ~= "number" then
			rideLevel = player:GetAttribute(MountsConfig.AttributeName("Camel"))
		end
		speed *= MountsConfig.GetSpeedMultiplier("Camel", rideLevel)
	end
	-- G42: hava çarpanı (kum fırtınasında yavaşlama); binekte de aynı oran
	if BoostService then
		speed *= BoostService:GetSpeedMultiplier(player)
	end
	humanoid.WalkSpeed = speed
end

-- Oyuncunun sahip olduğu en yüksek Order'lı kabı kuşanır, Carry ve FillSpeed etkisini uygular
-- ve yürüyüş hızını yeniler. Kaptaki su yeni kapasiteye göre kısılır.
-- G41: keepExcess = true (çarpan değişince): kapta kalan fazla su korunur, yeni dolum normal sınıra kadar.
function WaterService:EquipBest(player: Player, keepExcess: boolean?)
	local data = DataService:GetData(player)
	if not data then
		return
	end
	local best = ContainersConfig.ById[GameConfig.StartingContainer]
	for _, id in data.OwnedContainers do
		local container = ContainersConfig.ById[id]
		if container and (not best or container.Order > best.Order) then
			best = container
		end
	end
	if not best then
		return
	end
	local water = player:GetAttribute("Water")
	if type(water) ~= "number" then
		water = 0
	end
	player:SetAttribute("Container", best.Id)
	local carryLevel = DataService:GetUpgradeLevel(player, "Carry")
	local fillLevel = DataService:GetUpgradeLevel(player, "FillSpeed")
	-- G41: Carry geliştirmesi x BoostService kapasite çarpanı (yağmur, ileride Robux paketi). Dolum süresi aynı kalır:
	-- su/sn da çarpanla artar (kap daha büyük, aynı sürede dolar).
	local boost = BoostService:GetCapacityMultiplier(player)
	local fillBoost = BoostService:GetFillSpeedMultiplier(player)
	local capacity = UpgradesConfig.ApplyCarry(best.Capacity, carryLevel, boost)
	local fillTime = (best.FillTime * UpgradesConfig.GetMultiplier("FillSpeed", fillLevel)) / math.max(fillBoost, 0.01)
	player:SetAttribute("Capacity", capacity)
	player:SetAttribute("FillTime", fillTime)
	player:SetAttribute("Water", if keepExcess then water else math.min(water, capacity))
	WaterService:ApplyWalkSpeed(player)
end

-- Dolum ---------------------------------------------------------------------

-- G21: dolum kaynakları vahanın WaterArea'sı (bonus 0) ve vahaya BAĞLI kanalların FillArea'ları.
-- Kanal listesi sunucudaki StructureService'ten gelir, istemciden hiçbir şey okunmaz. Kanalda hız × (1 + FillBonus).
-- Kanal başına GetPartsInPart yalnızca yakınında oyuncu varsa çağrılır (en çok MaxCount = 4 kanal).
local CANAL_NEAR = 12 -- stud; kanal merkezine bu kadar yakın oyuncu yoksa kanal sorgulanmaz

local REFILL_KINDS = { "Canal", "Faucet" }

local function collectSources(waterArea: BasePart, roots: { BasePart }): { { Part: BasePart, Bonus: number } }
	local sources = { { Part = waterArea, Bonus = 0 } }
	for _, kind in REFILL_KINDS do
		for _, structure in StructureService:GetStructures(kind) do
			if structure.Connected then
				local visual = structure.Model:FindFirstChild("Visual")
				local area = visual and visual:FindFirstChild("FillArea")
				if area and area:IsA("BasePart") then
					local near = false
					for _, root in roots do
						if (root.Position - structure.Position).Magnitude <= CANAL_NEAR then
							near = true
							break
						end
					end
					if near then
						local bonus = structure.Stats.FillBonus
						table.insert(sources, { Part = area, Bonus = if type(bonus) == "number" then bonus else 0 })
					end
				end
			end
		end
	end
	return sources
end

local function fillStep(waterArea: BasePart, dt: number)
	local roots = {}
	local owners: { [Instance]: Player } = {}
	for _, player in Players:GetPlayers() do
		local root = getRoot(player)
		if root and player:GetAttribute("DataLoaded") and player:GetAttribute("Capacity") then
			table.insert(roots, root)
			owners[root] = player
		end
	end
	if #roots == 0 then
		return
	end

	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = roots

	-- Oyuncu başına en yüksek bonus (kaynaklar üst üste binse de bonuslar toplanmaz)
	local inside: { [Player]: number } = {}
	for _, source in collectSources(waterArea, roots) do
		for _, part in workspace:GetPartsInPart(source.Part, params) do
			local player = owners[part]
			if player and (inside[player] == nil or source.Bonus > inside[player]) then
				inside[player] = source.Bonus
			end
		end
	end
	-- G44: kaynakta olmayan oyuncular yakındaki bağlı ya da dolu kulelerden dolar (en çok MaxCount = 4 kule).
	local towers = StructureService:GetStructures("WaterTower")
	if #towers > 0 and WaterTowerHandler then
		local reach = StructuresConfig.TowerFillDistance
		for _, root in roots do
			local player = owners[root]
			if inside[player] == nil then
				local capacity = player:GetAttribute("Capacity") :: number
				local fillTime = player:GetAttribute("FillTime") :: number
				local water = player:GetAttribute("Water")
				water = if type(water) == "number" then water else 0
				if water < capacity and fillTime > 0 then
					for _, tower in towers do
						local d = root.Position - tower.Position
						if Vector3.new(d.X, 0, d.Z).Magnitude <= reach and math.abs(d.Y) <= TOWER_NEAR_Y then
							local want = math.min(capacity - water, capacity / fillTime * dt)
							local taken = WaterTowerHandler.Take(tower, want)
							if taken > 0 then
								local newWater = math.min(capacity, water + taken)
								player:SetAttribute("Water", newWater)
								if newWater >= capacity - 1e-6 then
									WaterService.Filled:Fire(player, false)
								end
								break
							end
						end
					end
				end
			end
		end
	end
	for player, bonus in inside do
		local capacity = player:GetAttribute("Capacity") :: number
		local fillTime = player:GetAttribute("FillTime") :: number
		local water = player:GetAttribute("Water")
		if type(water) ~= "number" then
			water = 0
		end
		if water < capacity and fillTime > 0 then
			local newWater = math.min(capacity, water + capacity / fillTime * (1 + bonus) * dt)
			player:SetAttribute("Water", newWater)
			if newWater >= capacity then
				WaterService.Filled:Fire(player, bonus > 0)
			end
		end
	end
end

-- Hortum (G44) ---------------------------------------------------------------

local function hoseLevel(player: Player): number
	return DataService:GetHoseLevel(player)
end

local function setHoseAttributes(player: Player, hose: Hose?)
	if hose then
		player:SetAttribute("HoseAnchor", hose.Anchor)
		player:SetAttribute("HoseOn", true)
	else
		player:SetAttribute("HoseOn", false)
		player:SetAttribute("HoseAnchor", nil)
	end
end

-- Hortumu çıkarır. reason verilirse oyuncuya bildirilir (kopma, kaynak kayboldu).
function WaterService:DetachHose(player: Player, reason: string?)
	if not hoses[player] then
		return
	end
	hoses[player] = nil
	setHoseAttributes(player, nil)
	if player:GetAttribute("Pouring") == true then
		player:SetAttribute("Pouring", false)
	end
	if reason and player.Parent then
		Notify:FireClient(player, { Type = "Error", Key = reason })
	end
end

function WaterService:IsHoseAttached(player: Player): boolean
	return hoses[player] ~= nil
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Oyuncuya en yakın geçerli kaynak ve takılma noktası (sunucudaki konumdan). Yoksa nil.
local function findHoseSource(root: BasePart): (string?, Vector3?)
	local P = StructuresConfig.Pipe
	local pos = root.Position
	local groundY = HoseConfig.Visual.GroundY
	local bestSource, bestAnchor, bestGap = nil, nil, math.huge
	-- Vaha: suyun kenarı (oyuncu suyun içindeyse de olur)
	local center = Vector3.new(P.OasisX, 0, P.OasisZ)
	local off = flat(pos) - center
	local gap = off.Magnitude - P.OasisWaterRadius
	if gap <= HoseConfig.AttachDistance then
		local dir = if off.Magnitude > 1e-3 then off.Unit else Vector3.xAxis
		bestSource = "Oasis"
		bestAnchor = center + dir * P.OasisWaterRadius + Vector3.yAxis * groundY
		bestGap = gap
	end
	-- Vahaya bağlı kanallar ve musluklar: hortum bağlanabilir
	for _, kind in REFILL_KINDS do
		local def = StructuresConfig.ById[kind]
		if not def then
			continue
		end
		for _, structure in StructureService:GetStructures(kind) do
			if structure.Connected then
				local o = flat(pos - structure.Position)
				local g = o.Magnitude - def.Footprint
				if g <= HoseConfig.AttachDistance and g < bestGap then
					local dir = if o.Magnitude > 1e-3 then o.Unit else Vector3.xAxis
					local edge = structure.Position + dir * (def.Footprint * 0.75)
					bestSource = structure.Id
					bestAnchor = Vector3.new(edge.X, groundY, edge.Z)
					bestGap = g
				end
			end
		end
	end
	return bestSource, bestAnchor
end

local function onHoseRequest(player: Player, attach: any)
	if type(attach) ~= "boolean" then
		return
	end
	local now = os.clock()
	if now - (lastHoseRequest[player] or -math.huge) < HoseConfig.RequestCooldown then
		return
	end
	lastHoseRequest[player] = now
	if not attach then
		WaterService:DetachHose(player)
		return
	end
	if hoses[player] or not player:GetAttribute("DataLoaded") or not workspace:GetAttribute("DesertLoaded") then
		return
	end
	if hoseLevel(player) < 1 then
		Notify:FireClient(player, { Type = "Error", Key = "NoHose" })
		return
	end
	local root = getRoot(player)
	if not root then
		return
	end
	local source, anchor = findHoseSource(root)
	if not source or not anchor then
		Notify:FireClient(player, { Type = "Error", Key = "NoHoseSource" })
		return
	end
	local hose: Hose = { Source = source, Anchor = anchor }
	hoses[player] = hose
	setHoseAttributes(player, hose)
	Notify:FireClient(player, { Type = "Info", Key = "HoseAttached" })
	WaterService.HoseAttached:Fire(player, source)
end

-- Her dolum adımında: uzunluk, kaynak ve karakter kontrolü.
local function hoseWatch()
	for player, hose in hoses do
		local root = getRoot(player)
		if not root or player.Parent == nil then
			WaterService:DetachHose(player)
			continue
		end
		if hose.Source ~= "Oasis" then
			local canal = StructureService:GetStructure(hose.Source)
			if not canal or not canal.Connected then
				WaterService:DetachHose(player, "HoseLost")
				continue
			end
		end
		local stats = HoseConfig.Stats(hoseLevel(player))
		if not stats then
			WaterService:DetachHose(player)
			continue
		end
		if flat(root.Position - hose.Anchor).Magnitude > stats.Length + HoseConfig.Slack then
			WaterService:DetachHose(player, "HoseSnapped")
		end
	end
end

-- Dökme ---------------------------------------------------------------------

-- G35b: dökme durumunun yayını (herkes görür). Su harcanmasa da (dolu iz) yazılır.
local function setPouring(player: Player, pouring: boolean, aim: Vector3?)
	if aim then
		local old = player:GetAttribute("PourAim")
		if typeof(old) ~= "Vector3" or (old - aim).Magnitude >= AIM_MIN_MOVE then
			player:SetAttribute("PourAim", aim)
		end
	end
	if player:GetAttribute("Pouring") ~= pouring then
		player:SetAttribute("Pouring", pouring)
	end
end

local function stopPouring(player: Player)
	if player:GetAttribute("Pouring") == true then
		player:SetAttribute("Pouring", false)
	end
end

local function isFiniteNumber(x: number): boolean
	return x == x and x > -AIM_LIMIT and x < AIM_LIMIT
end

-- İstemcinin nişan noktasını doğrular: tip, NaN/sonsuz. Yatayda karakterden en çok PourReach + PourReachSlack;
-- ötesi PourReach'e kısılır (reddedilmez, ağ gecikmesinde akış kesilmesin). Y kullanılmaz.
-- Nokta yoksa (argümansız eski istek) istek geçersizdir.
local function validateAim(aim: any, root: BasePart): Vector3?
	if typeof(aim) ~= "Vector3" then
		return nil
	end
	if not isFiniteNumber(aim.X) or not isFiniteNumber(aim.Z) then
		return nil
	end
	local origin = root.Position
	local offset = Vector3.new(aim.X - origin.X, 0, aim.Z - origin.Z)
	local dist = offset.Magnitude
	if dist > GameConfig.PourReach + GameConfig.PourReachSlack then
		offset = offset.Unit * GameConfig.PourReach
	end
	return Vector3.new(origin.X + offset.X, 0, origin.Z + offset.Z)
end

-- Nişan noktasının zemin yüksekliği (sunucu belirler): bölge zemin yüzeyinin üstü.
local AIM_GROUND_Y = GameConfig.ZoneGround.BaseHeight + GameConfig.ZoneGround.HeightJitter

local function onPourRequest(player: Player, aimArg: any)
	local now = os.clock()
	local state = getState(player)

	-- Bıraktım (G35b): sadece durum yayını, su ve hak değişmez.
	if aimArg == false then
		stopPouring(player)
		return
	end

	-- Spam sayacı
	if now - state.WindowStart >= SPAM_WINDOW then
		state.WindowStart = now
		state.WindowCount = 0
		state.SpamWarned = false
	end
	state.WindowCount += 1
	if state.WindowCount > SPAM_LIMIT and not state.SpamWarned then
		state.SpamWarned = true
		warn(("[WaterService] %s dökme isteğini spamlıyor"):format(player.Name))
	end

	-- 1. veri yüklendi mi
	if not player:GetAttribute("DataLoaded") or not workspace:GetAttribute("DesertLoaded") then
		return
	end
	-- 2. sıklık sınırı (ilk yield'den önce alınır; bu handler hiç yield etmez)
	if now - state.LastPour < MIN_REQUEST_GAP then
		return
	end
	-- İstekler PourTick aralıkla kesintisiz geliyorsa aynı basılı tutuştur, uzun aradan sonra yeni basış.
	if now - state.LastPour > GameConfig.PourTick * 2 then
		state.HoldPoured = false
	end
	state.LastPour = now

	-- 2b. dökme hakkı (G32). Uzun aradan sonra (yeni basış) hak bir tiklik miktarla başlar: kısa basış da
	-- hemen döker, art arda bas-bırak da PourRate'i geçemez. G35b: hak kesirli harcanır.
	-- G44: hortum takılıysa hız ve fırça çapı hortum seviyesinden; yoksa oyuncunun kabından (büyük kap daha hızlı ve geniş döker)
	local hose = hoses[player]
	local hoseStats = if hose then HoseConfig.Stats(hoseLevel(player)) else nil
	local containerId = player:GetAttribute("Container")
	local containerDef = if type(containerId) == "string" then ContainersConfig.ById[containerId] else nil
	local rate = if hoseStats
		then hoseStats.Rate
		elseif containerDef and containerDef.PourRate then containerDef.PourRate
		else GameConfig.PourRate
	local brushDiam = if hoseStats
		then hoseStats.BrushDiameter
		elseif containerDef and containerDef.BrushDiameter then containerDef.BrushDiameter
		else GameConfig.PourBrush.Diameter
	local tick = GameConfig.PourTick
	local elapsed = now - state.CreditTime
	if elapsed > tick * 2 then
		state.Credit = math.max(state.Credit, rate * tick)
	else
		state.Credit = math.min(state.Credit + rate * elapsed, rate * tick * 2)
	end
	state.CreditTime = now

	-- 3. karakter ve nişan noktası
	local root = getRoot(player)
	if not root then
		stopPouring(player)
		return
	end
	local aim = validateAim(aimArg, root)
	if not aim then
		stopPouring(player)
		return
	end

	-- 4. su var mı (hortumda kaynak sınırsız)
	local water = if hoseStats then HOSE_WATER else player:GetAttribute("Water")
	if type(water) ~= "number" or water ~= water or math.floor(water) < 1 then
		stopPouring(player)
		-- Kap bu basılı tutuşta boşaldıysa uyarı yok, akış sessizce biter. Boş kapla yeni basışta uyarı çıkar.
		if not state.HoldPoured then
			notifyError(player, state, "Empty")
		end
		return
	end

	-- 5. bölge: nişan noktasının bölgesi (yükseklik karakterinki, bölge kutusu kontrolü için)
	local zone = ZoneService:GetZoneAt(Vector3.new(aim.X, root.Position.Y, aim.Z))
	if not zone then
		stopPouring(player)
		notifyError(player, state, "NotInZone")
		return
	end

	-- 6. su ekle: sadece fırça izine, sığan kadar. Dolu izde hiçbir şey harcanmaz ama akış görünür.
	local flow = math.min(state.Credit, math.floor(water))
	local charged, poured, point = ZoneService:AddWater(zone, flow, math.floor(water), player, aim, brushDiam)
	if not point then
		stopPouring(player)
		return
	end
	state.LastValid = now
	state.HoldPoured = true
	setPouring(player, true, Vector3.new(point.X, AIM_GROUND_Y, point.Z))
	if poured <= 0 then
		return -- dolu iz / bitmiş bölge: uyarı yok (G35b)
	end
	state.Credit = math.max(state.Credit - poured, 0)
	if charged > 0 then
		if not hoseStats then
			player:SetAttribute("Water", water - charged)
		end
		DataService:AwardLeaves(player, charged)
		DataService:AddPoured(player, charged)
		Notify:FireClient(player, { Type = "Poured", Amount = charged, ZoneId = zone:GetAttribute("ZoneId"), Position = point })
		WaterService.Poured:Fire(player, charged, zone:GetAttribute("ZoneId"))
	end
end

-- G35b: istek kesilince (bırakma mesajı kaybolsa, karakter ölse) Pouring kısa süre sonra düşer.
local function pourWatch()
	local now = os.clock()
	for player, state in states do
		if now - state.LastValid > GameConfig.PourStopDelay and player:GetAttribute("Pouring") == true then
			player:SetAttribute("Pouring", false)
		end
	end
end

function WaterService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	ZoneService = require(script.Parent:WaitForChild("ZoneService"))
	StructureService = require(script.Parent:WaitForChild("StructureService"))
	BoostService = require(script.Parent:WaitForChild("BoostService"))
	WaterTowerHandler = require(script.Parent:WaitForChild("Structures"):WaitForChild("WaterTower"))
end

function WaterService:Start()
	DataService.ProfileLoaded:Connect(function(player)
		getState(player)
		WaterService:EquipBest(player)
	end)
	for _, player in Players:GetPlayers() do
		if DataService:GetData(player) then
			getState(player)
			WaterService:EquipBest(player)
		end
	end
	-- G41: çarpan değişince (yağmur başladı/bitti) kapasite yenilenir, kaptaki su korunur
	BoostService.Changed:Connect(function()
		for _, player in Players:GetPlayers() do
			if DataService:GetData(player) then
				WaterService:EquipBest(player, true)
			end
		end
	end)
	-- Yeniden doğunca yürüyüş hızı korunur
	local function watchCharacters(player: Player)
		player.CharacterAdded:Connect(function(character)
			character:WaitForChild("Humanoid", 10)
			WaterService:ApplyWalkSpeed(player)
		end)
		if player.Character then
			WaterService:ApplyWalkSpeed(player)
		end
	end
	Players.PlayerAdded:Connect(watchCharacters)
	for _, player in Players:GetPlayers() do
		watchCharacters(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
		hoses[player] = nil
		lastHoseRequest[player] = nil
	end)
	-- G44: ölünce / yeniden doğunca hortum çıkar
	local function watchHoseCharacter(player: Player)
		player.CharacterRemoving:Connect(function()
			WaterService:DetachHose(player)
		end)
	end
	Players.PlayerAdded:Connect(watchHoseCharacter)
	for _, player in Players:GetPlayers() do
		watchHoseCharacter(player)
	end
	HoseRequest.OnServerEvent:Connect(onHoseRequest) -- argüman: true (tak) / false (çıkar)

	PourRequest.OnServerEvent:Connect(onPourRequest) -- argüman: nişan noktası (Vector3) ya da false (bıraktım)

	task.spawn(function()
		local map = workspace:WaitForChild("Map")
		local oasis = map:WaitForChild("Oasis")
		local waterArea = oasis:WaitForChild("WaterArea") :: BasePart
		local last = os.clock()
		while true do
			task.wait(FILL_STEP)
			local now = os.clock()
			local dt = now - last
			last = now
			local ok, err = pcall(fillStep, waterArea, dt)
			if not ok then
				warn("[WaterService] dolum hatası:", err)
			end
			pourWatch()
			hoseWatch()
		end
	end)
end

return WaterService
