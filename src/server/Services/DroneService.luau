-- DroneService (G47): dronların sunucu tarafı simülasyonu, yaşam döngüsü ve uzak istek işleyicisi.
-- Tüm mantık sunucudadır; istemci yalnızca workspace[DroneConfig.FolderName] altındaki klasörlerin
-- attribute'larını okuyup çizim yapar. Offline çalışma yoktur.
--
-- Durum makinesi:
--   "Idle"    : vaha çevresindeki park noktasında beklemede. ZoneId ~= 0 ise işe başlar.
--   "Flying"  : From -> To doğrusal uçuşu (Dur saniye). Varışta Next ("Work" | "Source" | "Home" | "Shelter") çalışır.
--   "Working" : hedef 2x2 bloğu suluyor (ZoneService:AddBlockWater). Blok dolunca sonraki kuru bloğa seker;
--               depo bitince en yakın kaynağa (vaha ya da bağlı kanal) uçar; bölge bitince eve döner.
--   "Filling" : kaynakta depo doluyor (yağmurda RainFillMultiplier kat hızlı). Dolunca işe döner.
--   "Shelter" : kum fırtınasında evde sığınmada. Fırtına bitince hedef bölgesi varsa işe döner, yoksa Idle olur.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local DroneConfig = require(Config:WaitForChild("DroneConfig"))
local StructuresConfig = require(Config:WaitForChild("StructuresConfig"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local DroneAction = Remotes:WaitForChild("DroneAction") :: RemoteFunction
local Notify = Remotes:WaitForChild("Notify") :: RemoteEvent

-- Teknik sabitler (denge sayısı değil)
local EPS = 1e-6 -- kayan nokta karşılaştırma payı
local DIR_EPS = 1e-3 -- sıfıra yakın yatay yön vektörü eşiği
local MIN_SEGMENT_DURATION = 0.05 -- sn; uçuş parçasının en kısa süresi
local TANK_PUBLISH_INTERVAL = 1 -- sn; Tank attribute'u dron başına en fazla bu sıklıkla yazılır
local STEP_WARN_INTERVAL = 30 -- sn; simülasyon hatası en fazla bu aralıkla uyarılır
local CANAL_EDGE_RATIO = 0.75 -- kanal ayak izinden drona doğru çekilme oranı (WaterService ile aynı)

export type Segment = {
	From: Vector3,
	To: Vector3,
	Duration: number,
	EndAt: number,
}

export type Drone = {
	Owner: Player,
	Index: number,
	Level: number,
	ZoneId: number,
	State: string,
	Tank: number,
	Pos: Vector3,
	Segment: Segment,
	Next: string?,
	CruiseTarget: Vector3?,
	Block: number?,
	FillEndAt: number,
	Folder: Folder,
	-- Gereksiz attribute yazımını önlemek için son yayınlanan değerler
	LastLevel: number?,
	LastState: string?,
	LastZoneId: number?,
	LastTankFrac: number?,
	LastTankAt: number,
	LastFrom: Vector3?,
	LastTo: Vector3?,
	LastT0: number?,
	LastDur: number?,
	LastSpray: boolean?,
}

local DroneService = {}
DroneService.Sent = Signal.new() -- (player: Player, zoneId: number)

local DataService
local ZoneService
local StructureService
local WeatherService

local dronesFolder: Folder? = nil
local dronesByPlayer: { [Player]: { Drone } } = {}
local allDrones: { Drone } = {}
local busy: { [Player]: boolean } = {}
local lastAction: { [Player]: number } = {}

local simNow = 0
local started = false
local lastStepWarn = -math.huge
local stepErrorCount = 0

local function fail(key: string)
	return { Ok = false, Error = key }
end

local function getDronesFolder(): Folder
	if dronesFolder and dronesFolder.Parent then
		return dronesFolder
	end
	local existing = workspace:FindFirstChild(DroneConfig.FolderName)
	if existing and existing:IsA("Folder") then
		dronesFolder = existing
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = DroneConfig.FolderName
	folder.Parent = workspace
	dronesFolder = folder
	return folder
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

-- i. dronun vaha çevresindeki park noktası (HomeHeight yüksekliğinde, MaxCount'a göre eşit açılı).
local function homePos(index: number): Vector3
	local P = StructuresConfig.Pipe
	local radius = P.OasisWaterRadius + DroneConfig.HomeOffset
	local angle = (index - 1) * (math.pi * 2 / DroneConfig.MaxCount)
	return Vector3.new(P.OasisX + math.cos(angle) * radius, DroneConfig.HomeHeight, P.OasisZ + math.sin(angle) * radius)
end

-- Dronun mevcut mantıksal konumu (uçuş ortasındaysa doğrusal enterpolasyon).
local function currentPos(drone: Drone): Vector3
	if drone.State ~= "Flying" then
		return drone.Pos
	end
	local seg = drone.Segment
	if seg.Duration <= 0 then
		return seg.To
	end
	local startAt = seg.EndAt - seg.Duration
	local alpha = math.clamp((simNow - startAt) / seg.Duration, 0, 1)
	return seg.From:Lerp(seg.To, alpha)
end

local function isAtHome(drone: Drone): boolean
	return (currentPos(drone) - homePos(drone.Index)).Magnitude <= DroneConfig.ArriveDistance
end

-- Attribute yardımcıları (yalnızca değer değiştiğinde yazar) ------------------

local function setStateAttr(drone: Drone, state: string)
	drone.State = state
	if drone.LastState ~= state then
		drone.LastState = state
		drone.Folder:SetAttribute("State", state)
	end
end

local function setZoneIdAttr(drone: Drone, zoneId: number)
	drone.ZoneId = zoneId
	if drone.LastZoneId ~= zoneId then
		drone.LastZoneId = zoneId
		drone.Folder:SetAttribute("ZoneId", zoneId)
	end
end

local function setLevelAttr(drone: Drone, level: number)
	drone.Level = level
	if drone.LastLevel ~= level then
		drone.LastLevel = level
		drone.Folder:SetAttribute("Level", level)
	end
end

local function setSprayAttr(drone: Drone, spray: boolean)
	if drone.LastSpray ~= spray then
		drone.LastSpray = spray
		drone.Folder:SetAttribute("Spray", spray)
	end
end

-- Depo doluluk oranını 0.01 hassasiyetle ve dron başına en fazla saniyede bir yazar.
local function publishTank(drone: Drone)
	if simNow - drone.LastTankAt < TANK_PUBLISH_INTERVAL then
		return
	end
	local stats = DroneConfig.Stats(drone.Level)
	local cap = if stats and stats.Tank > 0 then stats.Tank else 1
	local frac = math.floor(math.clamp(drone.Tank / cap, 0, 1) * 100 + 0.5) / 100
	if drone.LastTankFrac ~= frac then
		drone.LastTankFrac = frac
		drone.LastTankAt = simNow
		drone.Folder:SetAttribute("Tank", frac)
	end
end

local function publishSegmentAttrs(drone: Drone, fromPos: Vector3, toPos: Vector3, dur: number)
	local t0 = workspace:GetServerTimeNow()
	if drone.LastFrom ~= fromPos then
		drone.LastFrom = fromPos
		drone.Folder:SetAttribute("From", fromPos)
	end
	if drone.LastTo ~= toPos then
		drone.LastTo = toPos
		drone.Folder:SetAttribute("To", toPos)
	end
	if drone.LastT0 ~= t0 then
		drone.LastT0 = t0
		drone.Folder:SetAttribute("T0", t0)
	end
	if drone.LastDur ~= dur then
		drone.LastDur = dur
		drone.Folder:SetAttribute("Dur", dur)
	end
end

-- Sabit (durgun) parça yayınlar: istemci dronu pos konumunda tutar.
local function setStationary(drone: Drone, pos: Vector3, state: string)
	drone.Pos = pos
	local seg = drone.Segment
	seg.From = pos
	seg.To = pos
	seg.Duration = 0
	seg.EndAt = simNow
	setStateAttr(drone, state)
	if drone.LastFrom == pos and drone.LastTo == pos and drone.LastDur == 0 then
		return
	end
	publishSegmentAttrs(drone, pos, pos, 0)
end

-- Uçuş parçası başlatır: Dur = max(mesafe / Speed, 0.05), yalnızca değişen attribute'lar yazılır.
local function setSegment(drone: Drone, toPosition: Vector3, state: string)
	local fromPos = currentPos(drone)
	drone.Pos = fromPos
	local stats = DroneConfig.Stats(drone.Level)
	local speed = if stats and stats.Speed > 0 then stats.Speed else 1
	local dist = (toPosition - fromPos).Magnitude
	local dur = math.max(dist / speed, MIN_SEGMENT_DURATION)
	local seg = drone.Segment
	seg.From = fromPos
	seg.To = toPosition
	seg.Duration = dur
	seg.EndAt = simNow + dur
	setStateAttr(drone, state)
	publishSegmentAttrs(drone, fromPos, toPosition, dur)
end

-- Hedef ve uçuş yardımcıları --------------------------------------------------

-- En yakın su kaynağı: vaha su kenarı ile vahaya bağlı kanallar arasında yatay mesafesi en kısa olan nokta.
local function findNearestSource(drone: Drone): Vector3
	local pos = currentPos(drone)
	local P = StructuresConfig.Pipe

	-- Vaha su kenarı (merkezden drona doğru OasisWaterRadius kadar)
	local odx = pos.X - P.OasisX
	local odz = pos.Z - P.OasisZ
	local olen = math.sqrt(odx * odx + odz * odz)
	local oux, ouz = if olen > DIR_EPS then odx / olen else 1, if olen > DIR_EPS then odz / olen else 0
	local bestX = P.OasisX + oux * P.OasisWaterRadius
	local bestZ = P.OasisZ + ouz * P.OasisWaterRadius
	local ex, ez = pos.X - bestX, pos.Z - bestZ
	local bestD2 = ex * ex + ez * ez

	-- Vahaya bağlı kanallar ve musluklar (merkezden drona doğru Footprint * 0.75 kadar)
	for _, kind in { "Canal", "Faucet" } do
		local def = StructuresConfig.ById[kind]
		local pull = if def then def.Footprint * CANAL_EDGE_RATIO else 0
		for _, source in StructureService:GetStructures(kind) do
			if source.Connected then
				local cx, cz = source.Position.X, source.Position.Z
				local cdx, cdz = pos.X - cx, pos.Z - cz
				local clen = math.sqrt(cdx * cdx + cdz * cdz)
				local cux, cuz = if clen > DIR_EPS then cdx / clen else 1, if clen > DIR_EPS then cdz / clen else 0
				local px, pz = cx + cux * pull, cz + cuz * pull
				local dx, dz = pos.X - px, pos.Z - pz
				local d2 = dx * dx + dz * dz
				if d2 < bestD2 then
					bestD2, bestX, bestZ = d2, px, pz
				end
			end
		end
	end

	-- Aynı kaynaktan dolan birden fazla drone üst üste binmesin: sahip+sıraya göre hafif kenar yayılımı ve irtifa katmanı
	local slotHash = (drone.Owner.UserId % 7) * 3 + drone.Index
	local spreadAngle = slotHash * 1.15
	local spread = DroneConfig.SourceSpread or 3.2
	local altBump = ((slotHash % 3) - 1) * (DroneConfig.AltitudeStep or 0.7)
	return Vector3.new(
		bestX + math.cos(spreadAngle) * spread,
		DroneConfig.SourceHeight + altBump,
		bestZ + math.sin(spreadAngle) * spread
	)
end

-- Aynı bölgede çalışan diğer drone'ların hedef bloklarını ve konumlarını toplar (çakışma ve çift sulama önleme).
local function workHeightFor(drone: Drone): number
	local slotHash = (drone.Owner.UserId % 5) + drone.Index
	return DroneConfig.WorkHeight + (slotHash % 3) * (DroneConfig.AltitudeStep or 0.7)
end

local function avoidListFor(drone: Drone, zoneId: number)
	local minDist = DroneConfig.SeparationDistance or 14
	local list = {}
	for _, other in allDrones do
		if other ~= drone and other.ZoneId == zoneId then
			local targetPos = if other.CruiseTarget
				then other.CruiseTarget
				elseif other.Segment then other.Segment.To
				else other.Pos
			table.insert(list, {
				Block = other.Block,
				X = targetPos.X,
				Z = targetPos.Z,
				MinDist = minDist,
			})
		end
	end
	return if #list > 0 then list else nil
end

-- Doğrudan uçuş (bloklar arası WorkHeight sekmesi ve kaynağa SourceHeight uçuşu).
local function flyDirect(drone: Drone, target: Vector3, nextAction: string)
	drone.Next = nextAction
	drone.CruiseTarget = nil
	setSprayAttr(drone, false)
	setSegment(drone, target, "Flying")
end

-- Ev ile bölge arasındaki uzun uçuşlar FlyHeight seyir yüksekliğini kullanır, hedef üstünde iner.
local function flyWithCruise(drone: Drone, target: Vector3, nextAction: string)
	local fromPos = currentPos(drone)
	local dx = target.X - fromPos.X
	local dz = target.Z - fromPos.Z
	local distXZ = math.sqrt(dx * dx + dz * dz)
	drone.Next = nextAction
	setSprayAttr(drone, false)
	if distXZ > DroneConfig.FlyHeight and target.Y < DroneConfig.FlyHeight then
		drone.CruiseTarget = target
		setSegment(drone, Vector3.new(target.X, DroneConfig.FlyHeight, target.Z), "Flying")
	else
		drone.CruiseTarget = nil
		setSegment(drone, target, "Flying")
	end
end

local function flyHome(drone: Drone, nextAction: string)
	local home = homePos(drone.Index)
	drone.Block = nil
	setSprayAttr(drone, false)
	if (currentPos(drone) - home).Magnitude <= DroneConfig.ArriveDistance then
		drone.Next = nil
		drone.CruiseTarget = nil
		setStationary(drone, home, if nextAction == "Shelter" then "Shelter" else "Idle")
		return
	end
	flyWithCruise(drone, home, nextAction)
end

local function flyToSource(drone: Drone)
	local source = findNearestSource(drone)
	drone.Block = nil
	setSprayAttr(drone, false)
	if drone.State == "Filling" and (drone.Pos - source).Magnitude <= DroneConfig.ArriveDistance then
		return
	end
	flyDirect(drone, source, "Source")
end

-- Bölge görevi tamamlandığında ya da geçersiz kaldığında dronu boşa çıkarıp eve yollar.
local function finishZone(drone: Drone, notifyDone: boolean)
	setZoneIdAttr(drone, 0)
	DataService:SetDroneZone(drone.Owner, drone.Index, 0)
	drone.Block = nil
	setSprayAttr(drone, false)
	if notifyDone and drone.Owner.Parent == Players then
		Notify:FireClient(drone.Owner, { Type = "Info", Key = "DroneDone" })
	end
	local homeAction = if WeatherService:IsStorming() then "Shelter" else "Home"
	flyHome(drone, homeAction)
end

-- İşe başlama: kuru blok seçer (aynı bölgedeki diğer droneların bloklarından uzak durur); yoksa bitirir.
local function startWork(drone: Drone, zone: Model, useCruise: boolean)
	local pos = currentPos(drone)
	local blockIndex, bx, bz = ZoneService:FindDryBlock(zone, pos.X, pos.Z, DroneConfig.MinDryFraction, avoidListFor(drone, drone.ZoneId))
	if not blockIndex then
		finishZone(drone, zone:GetAttribute("Completed") == true)
		return
	end
	if drone.Tank <= EPS then
		flyToSource(drone)
		return
	end
	drone.Block = blockIndex
	local target = Vector3.new(bx, workHeightFor(drone), bz)
	if (pos - target).Magnitude <= DroneConfig.ArriveDistance then
		drone.Next = nil
		drone.CruiseTarget = nil
		setStationary(drone, target, "Working")
		setSprayAttr(drone, true)
		return
	end
	if useCruise then
		flyWithCruise(drone, target, "Work")
	else
		flyDirect(drone, target, "Work")
	end
end

-- Durum makinesi adımı --------------------------------------------------------

local function completeArrival(drone: Drone, zone: Model?)
	local nextAction = drone.Next
	drone.Next = nil
	drone.CruiseTarget = nil

	if nextAction == "Work" then
		if not zone or zone:GetAttribute("Completed") == true then
			finishZone(drone, zone ~= nil and zone:GetAttribute("Completed") == true)
			return
		end
		setStationary(drone, drone.Pos, "Working")
		setSprayAttr(drone, true)
	elseif nextAction == "Source" then
		setStationary(drone, drone.Pos, "Filling")
		setSprayAttr(drone, false)
		local stats = DroneConfig.Stats(drone.Level)
		local cap = if stats and stats.Tank > 0 then stats.Tank else 1
		local missingFrac = math.clamp(1 - drone.Tank / cap, 0, 1)
		local fillDur = DroneConfig.FillSeconds * missingFrac
		if WeatherService:IsRaining() and DroneConfig.RainFillMultiplier > 0 then
			fillDur /= DroneConfig.RainFillMultiplier
		end
		drone.FillEndAt = simNow + fillDur
	elseif nextAction == "Shelter" then
		setStationary(drone, drone.Pos, "Shelter")
		setSprayAttr(drone, false)
	else
		-- "Home" veya tanımsız
		setStationary(drone, drone.Pos, "Idle")
		setSprayAttr(drone, false)
	end
end

local function stepFlying(drone: Drone, zone: Model?)
	local seg = drone.Segment
	if simNow < seg.EndAt then
		drone.Pos = currentPos(drone)
		return
	end

	local arrivedAt = seg.EndAt
	drone.Pos = seg.To

	-- Seyir yüksekliğinden hedef yüksekliğine iniş bacağı
	local finalTarget = drone.CruiseTarget
	if finalTarget then
		drone.CruiseTarget = nil
		local stats = DroneConfig.Stats(drone.Level)
		local speed = if stats and stats.Speed > 0 then stats.Speed else 1
		local dur = math.max((finalTarget - drone.Pos).Magnitude / speed, MIN_SEGMENT_DURATION)
		local descentEnd = arrivedAt + dur
		if descentEnd > simNow then
			local remDur = math.max(descentEnd - simNow, MIN_SEGMENT_DURATION)
			seg.From = drone.Pos
			seg.To = finalTarget
			seg.Duration = remDur
			seg.EndAt = descentEnd
			setStateAttr(drone, "Flying")
			publishSegmentAttrs(drone, drone.Pos, finalTarget, remDur)
			return
		end
		drone.Pos = finalTarget
	end

	completeArrival(drone, zone)
end

local function stepDrone(drone: Drone, dt: number, storming: boolean)
	-- 1. Hedef bölgeyi çöz; silinmiş ya da tamamlanmışsa görevi bitir
	local zone: Model? = nil
	if drone.ZoneId ~= 0 then
		zone = ZoneService:GetZoneById(drone.ZoneId)
		if not zone or zone:GetAttribute("Completed") == true then
			finishZone(drone, zone ~= nil and zone:GetAttribute("Completed") == true)
			zone = nil
		end
	end

	-- 2. Kum fırtınası: aktif veya ev dışındaki dronlar eve sığınmaya gider; fırtına bitince devam eder
	if storming then
		if drone.State == "Shelter" then
			setSprayAttr(drone, false)
			return
		end
		if drone.State == "Idle" and drone.ZoneId == 0 and isAtHome(drone) then
			return
		end
		if drone.State == "Flying" and (drone.Next == "Shelter" or (drone.Next == "Home" and drone.ZoneId == 0)) then
			stepFlying(drone, zone)
			return
		end
		flyHome(drone, "Shelter")
		return
	elseif drone.State == "Shelter" then
		if drone.ZoneId ~= 0 and zone then
			startWork(drone, zone, true)
		else
			setStationary(drone, homePos(drone.Index), "Idle")
			setSprayAttr(drone, false)
		end
		return
	elseif drone.State == "Flying" and drone.Next == "Shelter" then
		if drone.ZoneId ~= 0 and zone then
			startWork(drone, zone, true)
			return
		else
			drone.Next = "Home"
		end
	end

	-- 3. Boşta ama kayıtlı bölgesi var (ör. kayıttan yüklendi): işe başla
	if drone.State == "Idle" then
		if drone.ZoneId ~= 0 and zone then
			startWork(drone, zone, true)
		end
		return
	end

	-- 4. Uçuş
	if drone.State == "Flying" then
		stepFlying(drone, zone)
		return
	end

	-- 5. Kaynakta dolum
	if drone.State == "Filling" then
		if simNow >= drone.FillEndAt then
			local stats = DroneConfig.Stats(drone.Level)
			drone.Tank = if stats then stats.Tank else 0
			publishTank(drone)
			if drone.ZoneId ~= 0 and zone then
				startWork(drone, zone, true)
			else
				flyHome(drone, "Home")
			end
		end
		return
	end

	-- 6. Sulama ("Working")
	if drone.State == "Working" then
		if not zone then
			finishZone(drone, false)
			return
		end
		local stats = DroneConfig.Stats(drone.Level)
		if not stats then
			finishZone(drone, false)
			return
		end
		if drone.Tank <= EPS then
			flyToSource(drone)
			return
		end
		if not drone.Block then
			startWork(drone, zone, false)
			return
		end
		local want = math.min(stats.Rate * dt, drone.Tank)
		if want <= 0 then
			return
		end
		local charged, poured = ZoneService:AddBlockWater(zone, drone.Block, want)
		drone.Tank = math.max(drone.Tank - poured, 0)
		if charged > 0 then
			StructureService:AwardAll(charged)
		end
		setSprayAttr(drone, poured > 0)
		publishTank(drone)

		if zone:GetAttribute("Completed") == true then
			finishZone(drone, true)
			return
		end
		if drone.Tank <= EPS then
			flyToSource(drone)
			return
		end
		if poured < want - EPS or poured == 0 then
			drone.Block = nil
			local nextBlock, bx, bz = ZoneService:FindDryBlock(zone, drone.Pos.X, drone.Pos.Z, DroneConfig.MinDryFraction, avoidListFor(drone, drone.ZoneId))
			if not nextBlock then
				finishZone(drone, zone:GetAttribute("Completed") == true)
				return
			end
			drone.Block = nextBlock
			local target = Vector3.new(bx, workHeightFor(drone), bz)
			if (target - drone.Pos).Magnitude > DroneConfig.ArriveDistance then
				flyDirect(drone, target, "Work")
			end
		end
	end
end

-- Yaşam döngüsü (Sync / temizlik) --------------------------------------------

local function removeDrone(drone: Drone)
	if drone.Folder and drone.Folder.Parent then
		drone.Folder:Destroy()
	end
	local idx = table.find(allDrones, drone)
	if idx then
		table.remove(allDrones, idx)
	end
end

local function createDrone(player: Player, index: number, level: number, zoneId: number): Drone
	local stats = DroneConfig.Stats(level)
	local cap = if stats then stats.Tank else 0
	local home = homePos(index)

	local folder = Instance.new("Folder")
	folder.Name = string.format("%d_%d", player.UserId, index)
	folder:SetAttribute("OwnerUserId", player.UserId)
	folder:SetAttribute("Index", index)

	local drone: Drone = {
		Owner = player,
		Index = index,
		Level = level,
		ZoneId = zoneId,
		State = "Idle",
		Tank = cap,
		Pos = home,
		Segment = { From = home, To = home, Duration = 0, EndAt = simNow },
		Next = nil,
		CruiseTarget = nil,
		Block = nil,
		FillEndAt = 0,
		Folder = folder,
		LastLevel = nil,
		LastState = nil,
		LastZoneId = nil,
		LastTankFrac = nil,
		LastTankAt = -math.huge,
		LastFrom = nil,
		LastTo = nil,
		LastT0 = nil,
		LastDur = nil,
		LastSpray = nil,
	}

	-- Klasör workspace'e eklenmeden önce tüm attribute'lar hazır olsun
	setLevelAttr(drone, level)
	setZoneIdAttr(drone, zoneId)
	setStationary(drone, home, "Idle")
	setSprayAttr(drone, false)
	publishTank(drone)
	folder.Parent = getDronesFolder()

	return drone
end

local function clearPlayer(player: Player)
	busy[player] = nil
	lastAction[player] = nil
	local list = dronesByPlayer[player]
	if list then
		for i = #list, 1, -1 do
			removeDrone(list[i])
		end
		dronesByPlayer[player] = nil
	end
end

-- Uzak istek (DroneAction) ----------------------------------------------------

local function handleAction(player: Player, action: string, index: number?)
	if not dronesByPlayer[player] then
		DroneService:Sync(player)
	end
	local list = dronesByPlayer[player]

	if action == "Send" then
		if not list or #list == 0 then
			Notify:FireClient(player, { Type = "Error", Key = "NoDrone" })
			return fail("NoDrone")
		end
		if index ~= nil and not list[index] then
			return fail("Invalid")
		end
		local root = getRoot(player)
		if not root then
			Notify:FireClient(player, { Type = "Error", Key = "NoDroneZone" })
			return fail("NoZone")
		end
		local zone = ZoneService:GetZoneAt(root.Position)
		if not zone then
			Notify:FireClient(player, { Type = "Error", Key = "NoDroneZone" })
			return fail("NoZone")
		end
		if zone:GetAttribute("Completed") == true then
			Notify:FireClient(player, { Type = "Error", Key = "DroneZoneDone" })
			return fail("ZoneComplete")
		end
		local zoneId = zone:GetAttribute("ZoneId")
		if type(zoneId) ~= "number" or zoneId ~= zoneId or zoneId <= 0 then
			return fail("Invalid")
		end

		local chosen: Drone? = nil
		if index ~= nil then
			chosen = list[index]
			if chosen and chosen.ZoneId == zoneId then
				return fail("AlreadyThere")
			end
		else
			-- Önce boşta olan ilk dron, yoksa bu bölgede olmayan ilk dron seçilir
			for i = 1, #list do
				if list[i].ZoneId == 0 then
					chosen = list[i]
					break
				end
			end
			if not chosen then
				for i = 1, #list do
					if list[i].ZoneId ~= zoneId then
						chosen = list[i]
						break
					end
				end
			end
			if not chosen then
				return fail("AlreadyThere")
			end
		end

		local drone = chosen :: Drone
		setZoneIdAttr(drone, zoneId)
		DataService:SetDroneZone(player, drone.Index, zoneId)
		drone.Block = nil

		if WeatherService:IsStorming() then
			-- Fırtınada sığınan dron sığınmada kalır, fırtına bitince yeni bölgesine çıkar
			if drone.State ~= "Shelter" and not (drone.State == "Flying" and drone.Next == "Shelter") then
				flyHome(drone, "Shelter")
			end
		else
			startWork(drone, zone, true)
		end

		DroneService.Sent:Fire(player, zoneId)
		Notify:FireClient(player, { Type = "Info", Key = "DroneSent" })
		return { Ok = true, Index = drone.Index, ZoneId = zoneId }
	end

	-- "Recall"
	if not list or #list == 0 then
		return fail("NoDrone")
	end
	local drone = index and list[index]
	if not drone then
		return fail("Invalid")
	end
	setZoneIdAttr(drone, 0)
	DataService:SetDroneZone(player, drone.Index, 0)
	drone.Block = nil
	flyHome(drone, "Home")
	Notify:FireClient(player, { Type = "Info", Key = "DroneRecalled" })
	return { Ok = true, Index = drone.Index, ZoneId = 0 }
end

local function tryAction(player: Player, request: any)
	if player:GetAttribute("DataLoaded") ~= true or not DataService:GetData(player) then
		return fail("NotLoaded")
	end
	if workspace:GetAttribute("DesertLoaded") ~= true then
		return fail("NotLoaded")
	end
	if type(request) ~= "table" then
		return fail("Invalid")
	end
	local action = request.Action
	if action ~= "Send" and action ~= "Recall" then
		return fail("Invalid")
	end
	local index = request.Index
	if index ~= nil then
		if
			type(index) ~= "number"
			or index ~= index
			or index == math.huge
			or index == -math.huge
			or math.floor(index) ~= index
			or index < 1
			or index > DroneConfig.MaxCount
		then
			return fail("Invalid")
		end
	end
	if action == "Recall" and index == nil then
		return fail("Invalid")
	end

	if busy[player] then
		return fail("Busy")
	end
	local now = os.clock()
	if now - (lastAction[player] or -math.huge) < DroneConfig.ActionCooldown then
		return fail("Busy")
	end
	busy[player] = true
	lastAction[player] = now

	local ok, result = pcall(handleAction, player, action, index)
	busy[player] = nil

	if not ok then
		warn("[DroneService] istek hatası:", result)
		return fail("Failed")
	end
	return result
end

-- Genel arayüz ----------------------------------------------------------------

-- Oyuncunun çalışma zamanı dronlarını DataService kaydıyla eşler (profil yükleme, satın alma, yükseltme).
function DroneService:Sync(player: Player)
	local saved = DataService:GetDrones(player)
	if not saved or #saved == 0 then
		local existing = dronesByPlayer[player]
		if existing then
			for i = #existing, 1, -1 do
				removeDrone(existing[i])
			end
			dronesByPlayer[player] = nil
		end
		return
	end

	local list = dronesByPlayer[player]
	if not list then
		list = {}
		dronesByPlayer[player] = list
	end

	local count = math.min(#saved, DroneConfig.MaxCount)
	for i = 1, count do
		local entry = saved[i]
		local level = math.max(DroneConfig.ClampLevel(entry.Level), 1)
		local stats = DroneConfig.Stats(level)
		local cap = if stats then stats.Tank else 0
		local zoneId = if type(entry.ZoneId) == "number" and entry.ZoneId == entry.ZoneId
			then math.floor(entry.ZoneId)
			else 0

		local drone = list[i]
		if not drone then
			drone = createDrone(player, i, level, zoneId)
			list[i] = drone
			table.insert(allDrones, drone)
		else
			if drone.Level ~= level then
				setLevelAttr(drone, level)
			end
			if drone.Tank > cap then
				drone.Tank = cap
				publishTank(drone)
			end
		end
	end

	for i = #list, count + 1, -1 do
		removeDrone(list[i])
		list[i] = nil
	end
end

-- Tüm simülasyonu dt saniye simülasyon zamanı ileri alır (deterministik; testler büyük dt ile çağırabilir).
function DroneService:Step(dt: number)
	if workspace:GetAttribute("DesertLoaded") ~= true then
		return
	end
	if type(dt) ~= "number" or dt ~= dt or dt < 0 or dt == math.huge then
		return
	end
	simNow += dt
	if #allDrones == 0 then
		return
	end
	local storming = WeatherService:IsStorming()
	for i = 1, #allDrones do
		stepDrone(allDrones[i], dt, storming)
	end
end

function DroneService:GetDrone(player: Player, index: number): Drone?
	local list = dronesByPlayer[player]
	return if list then list[index] else nil
end

function DroneService:GetAll(): { Drone }
	return table.clone(allDrones)
end

-- Test için: uzak çağrı mantığını doğrudan çağırır.
DroneService.TryAction = tryAction

function DroneService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	ZoneService = require(script.Parent:WaitForChild("ZoneService"))
	StructureService = require(script.Parent:WaitForChild("StructureService"))
	WeatherService = require(script.Parent:WaitForChild("WeatherService"))
end

function DroneService:Start()
	if started then
		return
	end
	started = true
	getDronesFolder()

	DataService.ProfileLoaded:Connect(function(player)
		DroneService:Sync(player)
	end)
	for _, player in Players:GetPlayers() do
		if DataService:GetData(player) then
			DroneService:Sync(player)
		end
	end

	Players.PlayerRemoving:Connect(clearPlayer)

	DroneAction.OnServerInvoke = function(player: Player, request: any)
		local ok, result = pcall(tryAction, player, request)
		if ok and type(result) == "table" then
			return result
		end
		warn("[DroneService] beklenmeyen hata:", result)
		return fail("Failed")
	end

	task.spawn(function()
		while true do
			local dt = task.wait(DroneConfig.TickInterval)
			local ok, err = pcall(DroneService.Step, DroneService, dt)
			if not ok then
				stepErrorCount += 1
				local now = os.clock()
				if now - lastStepWarn >= STEP_WARN_INTERVAL then
					local extra = if stepErrorCount > 1
						then string.format(" (son uyarıdan beri %d hata)", stepErrorCount)
						else ""
					warn("[DroneService] simülasyon hatası:", err, extra)
					lastStepWarn = now
					stepErrorCount = 0
				end
			end
		end
	end)
end

return DroneService
