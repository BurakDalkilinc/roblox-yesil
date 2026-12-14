-- StructureService (G17, G19): otomasyon yapılarının ortak altyapısı.
--   * G19: yuvalar kalktı. Yapılar mağazadan alınır ve çölde istenen yere konur (serbest yerleşim).
--   * Dünyada: Workspace/Map/Structures/<Id> (Model, Persistent). Attribute'lar: Id, Kind, Level, Yaw,
--     OwnerUserId, Radius (pompa/fıskiye), Working, Status. PrimaryPart "Anchor" (görünmez, istemci
--     ProximityPrompt'u buna koyar). Görünüm alt modeli "Visual" yükseltmede yeniden kurulur.
--   * Kayıt: host'un çöl verisinde Structures = { [Id] = { Kind, Level, X, Z, Yaw, OwnerUserId, Spent } }.
--     Id: sunucunun verdiği kalıcı kısa kimlik (8 hex). Yaw: derece. Spent: bu yapıya harcanan toplam Leaves.
--   * İstek: StructureAction (RemoteFunction).
--       { Action = "Place", Kind, X, Z, Yaw }  -> { Ok = true, Id, Level = 1 }
--       { Action = "Upgrade", Id, Level? }     -> { Ok = true, Id, Level }   (Level: istemcinin gördüğü seviye)
--       { Action = "Remove", Id }              -> { Ok = true, Id, Refund }
--       { Action = "PlacePipe", AX, AZ, BX, BZ } ve { Action = "RemovePipe", Id }: PipeService'e devredilir (G20).
--       Hata: { Ok = false, Error }. Error: NotLoaded, ReadOnly, Invalid, Outside, TooFar, Overlap, Limit,
--       MaxLevel, Changed, NotOwner, NotEnough, Busy, Failed.
--   * Otomasyon döngüsü: her TickInterval'da her yapı için Structures/<Kind> işleyicisinin Tick(structure, dt).
--   * AwardAll(amount): o an sunucudaki herkese AwardLeaves (otomasyon suyu, pasif gelir).
--
-- İşleyici arayüzü (Structures/<Kind>.luau ModuleScript'i bir tablo döndürür):
--   Init(service)?        kayıt sırasında bir kez (StructureService:Start içinde)
--   Tick(structure, dt)   her tick; hata döngüyü durdurmaz
--   OnChanged(structure)? yapı konunca, yükseltilince veya kayıttan yüklenince
-- structure tablosu (işleyici okur; State işleyiciye aittir, diğerlerini değiştirmez):
--   Id: string, Kind: string, Level: number, Stats: { [string]: number } (o seviyenin etkileri),
--   Position: Vector3 (zemindeki merkez), Yaw: number (derece), Radius: number? (Stats.Radius),
--   OwnerUserId: number, Model: Model (kalıcı; Working/Status attribute'ları buna yazılır),
--   Connected: boolean (G20: vahaya boruyla bağlı mı; PipeService yazar, Model'de "Connected" attribute'u),
--   State: { [any]: any }

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local StructureModels = require(Shared:WaitForChild("Util"):WaitForChild("StructureModels"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local StructureAction = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("StructureAction") :: RemoteFunction
local Notify = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Notify") :: RemoteEvent

-- Teknik sabitler (denge sayısı değil)
local ACTION_COOLDOWN = 0.5 -- sn; oyuncu başına istek aralığı (ShopService ile aynı)
local MAX_ID_LENGTH = 16
local HANDLER_WARN_INTERVAL = 30 -- sn; aynı türün işleyici hatası en fazla bu aralıkla yazılır
local STATUS_NO_HANDLER = "Coming soon" -- davranışı henüz olmayan türler (şu an yok, kanal G21'de işleyici aldı)
local STATUS_NOT_CONNECTED = "Not connected" -- G20: boruyla vahaya bağlı değil

local StructureService = {}
StructureService.StructureChanged = Signal.new() -- (structure) konunca / yükseltilince / yüklenince
StructureService.StructureRemoved = Signal.new() -- (id, kind)
StructureService.PlayerBuilt = Signal.new() -- G40: (player, kind, action: "Place" | "Upgrade") oyuncu bir yapı kurdu / yükseltti

export type Structure = {
	Id: string,
	Kind: string,
	Level: number,
	Stats: { [string]: number },
	Position: Vector3,
	Yaw: number,
	Radius: number?,
	OwnerUserId: number,
	Model: Model,
	Connected: boolean,
	State: { [any]: any },
}

local DataService
local ZoneService
local PipeService

local structures: { [string]: Structure } = {}
local handlers: { [string]: any } = {}
local handlerErrors: { [string]: { Count: number, LastWarn: number } } = {}
local structuresFolder: Folder? = nil
local started = false

-- Oyuncu başına kilit ve bekleme. Yerleşim tek bir çöl kilidiyle sıralanır (çakışma ve sayı kontrolü
-- harcamadan önce yapılır, TrySpendLeaves yield etmez ama kilit yine de iki yerleşimi ayırır).
local busy: { [Player]: boolean } = {}
local lastAction: { [Player]: number } = {}
local idBusy: { [string]: boolean } = {}
local placeBusy = false

local function fail(key: string)
	return { Ok = false, Error = key }
end

-- Görünüm ----------------------------------------------------------------------

local function getStructuresFolder(): Folder
	if structuresFolder and structuresFolder.Parent then
		return structuresFolder
	end
	local map = workspace:WaitForChild("Map")
	local folder = map:FindFirstChild("Structures")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Structures"
		folder.Parent = map
	end
	structuresFolder = folder :: Folder
	return folder :: Folder
end

local function buildVisual(structure: Structure)
	local model = structure.Model
	local old = model:FindFirstChild("Visual")
	if old then
		old:Destroy()
	end
	local visual = Instance.new("Model")
	visual.Name = "Visual"
	local base = StructuresConfig.BaseCFrame(structure.Position.X, structure.Position.Z, structure.Yaw)
	StructureModels.Build(structure.Kind, visual, base, structure.Level)
	visual.Parent = model
end

local function newStructureModel(id: string, kind: string, x: number, z: number, yaw: number, owner: number): Model
	local model = Instance.new("Model")
	model.Name = id
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent -- istemci hepsini görür (sayı, çakışma, panel)
	local anchor = Instance.new("Part")
	anchor.Name = "Anchor"
	anchor.Size = Vector3.new(2, 1, 2)
	anchor.CFrame = StructuresConfig.BaseCFrame(x, z, yaw) * CFrame.new(0, 0.5, 0)
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.Transparency = 1
	anchor.CastShadow = false
	anchor.Parent = model
	model.PrimaryPart = anchor
	model:SetAttribute("Id", id)
	model:SetAttribute("Kind", kind)
	model:SetAttribute("Yaw", yaw)
	model:SetAttribute("OwnerUserId", owner)
	model:SetAttribute("Connected", false) -- G20: yeni yapı bağlantısız başlar, PipeService hesaplar
	return model
end

-- Yapı tablosu -----------------------------------------------------------------

local function notifyHandler(structure: Structure)
	local handler = handlers[structure.Kind]
	if handler and type(handler.OnChanged) == "function" then
		local ok, err = pcall(handler.OnChanged, structure)
		if not ok then
			warn("[StructureService] OnChanged hatası:", structure.Kind, err)
		end
	elseif not handler then
		structure.Model:SetAttribute("Working", false)
		structure.Model:SetAttribute("Status", if structure.Connected then STATUS_NO_HANDLER else STATUS_NOT_CONNECTED)
	end
	StructureService.StructureChanged:Fire(structure)
end

-- Yapıyı dünyada oluşturur (kayda yazmaz, çağıran yazar).
local function createStructure(id: string, kind: string, level: number, x: number, z: number, yaw: number, owner: number): Structure
	local model = newStructureModel(id, kind, x, z, yaw, owner)
	local structure: Structure = {
		Id = id,
		Kind = kind,
		Level = level,
		Stats = {},
		Position = Vector3.new(x, StructuresConfig.GroundY, z),
		Yaw = yaw,
		Radius = nil,
		OwnerUserId = owner,
		Model = model,
		Connected = false,
		State = {},
	}
	structures[id] = structure
	return structure
end

-- Seviyeyi uygular: yapı tablosu, model attribute'ları ve görünüm.
local function setLevel(structure: Structure, level: number)
	structure.Level = level
	structure.Stats = StructuresConfig.Stats(structure.Kind, level) or {}
	structure.Radius = structure.Stats.Radius
	structure.Model:SetAttribute("Level", level)
	structure.Model:SetAttribute("Radius", structure.Radius)
	buildVisual(structure)
	if not structure.Model.Parent then
		structure.Model.Parent = getStructuresFolder()
	end
end

local function destroyStructure(id: string)
	local structure = structures[id]
	if not structure then
		return
	end
	structures[id] = nil
	structure.Model:Destroy()
	StructureService.StructureRemoved:Fire(id, structure.Kind)
end

local function clearAll()
	for id in table.clone(structures) do
		destroyStructure(id)
	end
end

-- Yerleşim kontrolü için mevcut yapılar.
local function placedList(): { StructuresConfig.Placed }
	local list = {}
	for _, s in structures do
		table.insert(list, { Kind = s.Kind, X = s.Position.X, Z = s.Position.Z })
	end
	return list
end

local function newId(): string
	for _ = 1, 20 do
		local guid = string.gsub(HttpService:GenerateGUID(false), "-", "")
		local id = string.lower(string.sub(guid, 1, 8))
		local desertData = DataService:GetDesert()
		local taken = structures[id] or (desertData and (desertData.Structures[id] or (type(desertData.Pipes) == "table" and desertData.Pipes[id])))
		if not taken and not (PipeService and PipeService:HasId(id)) then
			return id
		end
	end
	error("yapı kimliği üretilemedi")
end

-- Kayıttan yükleme. Geçersiz tür, konum veya kayıt atlanır + warn (kayıttan silinmez, G17 kuralı).
-- Seviye 1..MaxLevel'a kısılır, açı normalize edilir (kayıt düzeltilir).
local function loadFromDesert(desertData)
	clearAll()
	if type(desertData) ~= "table" or type(desertData.Structures) ~= "table" then
		return
	end
	local dirty = false
	local ids = {}
	for id in desertData.Structures do
		table.insert(ids, id)
	end
	table.sort(ids, function(a, b)
		return tostring(a) < tostring(b)
	end)
	for _, id in ids do
		local record = desertData.Structures[id]
		local def = type(record) == "table" and type(record.Kind) == "string" and StructuresConfig.ById[record.Kind]
		if type(id) ~= "string" or #id > MAX_ID_LENGTH then
			warn("[StructureService] kayıtta geçersiz yapı kimliği, atlandı:", id)
		elseif not def then
			warn("[StructureService] kayıtta bilinmeyen yapı türü, atlandı:", id, type(record) == "table" and record.Kind or record)
		elseif not StructuresConfig.IsFinite(record.X) or not StructuresConfig.IsFinite(record.Z) or StructuresConfig.ValidatePlacement(def.Id, record.X, record.Z, nil, {}) ~= nil then
			warn("[StructureService] kayıtta geçersiz yapı konumu, atlandı:", id, record.X, record.Z)
		else
			local level = math.max(StructuresConfig.ClampLevel(def.Id, record.Level), 1)
			local yaw = if StructuresConfig.IsFinite(record.Yaw) then StructuresConfig.NormalizeYaw(record.Yaw) else 0
			local owner = if StructuresConfig.IsFinite(record.OwnerUserId) then record.OwnerUserId else 0
			local spent = if StructuresConfig.IsFinite(record.Spent) and record.Spent >= 0 then record.Spent else 0
			if level ~= record.Level or yaw ~= record.Yaw or owner ~= record.OwnerUserId or spent ~= record.Spent then
				record.Level, record.Yaw, record.OwnerUserId, record.Spent = level, yaw, owner, spent
				dirty = true
			end
			local structure = createStructure(id, def.Id, level, record.X, record.Z, yaw, owner)
			setLevel(structure, level)
			notifyHandler(structure)
		end
	end
	if dirty then
		DataService:MarkDesertDirty()
	end
end

-- İstekler -------------------------------------------------------------------------

local function getRoot(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid or humanoid.Health <= 0 then
		return nil
	end
	return root
end

local function nearStructure(root: BasePart, structure: Structure): boolean
	local p = structure.Model.PrimaryPart
	local pos = if p then p.Position else structure.Position
	return (root.Position - pos).Magnitude <= StructuresConfig.PromptDistance + StructuresConfig.InteractSlack
end

local function doPlace(player: Player, request: any, root: BasePart)
	local kind, x, z, yaw = request.Kind, request.X, request.Z, request.Yaw
	if type(kind) ~= "string" or not StructuresConfig.ById[kind] then
		return fail("Invalid")
	end
	if not StructuresConfig.IsFinite(x) or not StructuresConfig.IsFinite(z) or not StructuresConfig.IsFinite(yaw) then
		return fail("Invalid")
	end
	if placeBusy then
		return fail("Busy")
	end
	placeBusy = true
	local ok, result = pcall(function()
		-- 4–7: bölge, uzaklık, çakışma, sayı (ortak kural, istemcideki hayaletle aynı)
		local err = StructuresConfig.ValidatePlacement(kind, x, z, root.Position, placedList())
		if err then
			return fail(err)
		end
		-- 8: fiyat
		local cost = StructuresConfig.Cost(kind, 1) :: number
		if not DataService:TrySpendLeaves(player, cost) then
			return fail("NotEnough")
		end
		local id = newId()
		local nyaw = StructuresConfig.NormalizeYaw(yaw)
		local desertData = DataService:GetDesert()
		desertData.Structures[id] = { Kind = kind, Level = 1, X = x, Z = z, Yaw = nyaw, OwnerUserId = player.UserId, Spent = cost }
		DataService:MarkDesertDirty()
		local def = StructuresConfig.ById[kind]
		ZoneService:ClearPlantsAround(x, z, def.Footprint + StructuresConfig.PlantClearance)
		local structure = createStructure(id, kind, 1, x, z, nyaw, player.UserId)
		structure.Model:SetAttribute("BornAt", workspace:GetServerTimeNow()) -- G37: istemci kurulma animasyonu (kayıt yüklemede yok)
		setLevel(structure, 1)
		notifyHandler(structure)
		StructureService.PlayerBuilt:Fire(player, kind, "Place")
		return { Ok = true, Id = id, Level = 1 }
	end)
	placeBusy = false
	if not ok then
		warn("[StructureService] yerleştirme hatası:", result)
		return fail("Failed")
	end
	return result
end

local function doUpgrade(player: Player, request: any, root: BasePart)
	local id = request.Id
	local expected = request.Level
	if expected ~= nil and (not StructuresConfig.IsFinite(expected) or expected ~= math.floor(expected)) then
		return fail("Invalid")
	end
	local structure = structures[id]
	if not structure then
		return fail("Invalid")
	end
	if not nearStructure(root, structure) then
		return fail("TooFar")
	end
	local def = StructuresConfig.ById[structure.Kind]
	-- Seviye kilitliyken okunur: kontrol + artış atomik (yield yok)
	local level = structure.Level
	if expected ~= nil and expected ~= level then
		return fail(if level >= def.MaxLevel then "MaxLevel" else "Changed")
	end
	if level >= def.MaxLevel then
		return fail("MaxLevel")
	end
	local cost = StructuresConfig.Cost(def.Id, level + 1)
	if not cost then
		return fail("MaxLevel")
	end
	if not DataService:TrySpendLeaves(player, cost) then
		return fail("NotEnough")
	end
	local record = DataService:GetDesert().Structures[id]
	if type(record) == "table" then
		record.Level = level + 1
		record.Spent = (if StructuresConfig.IsFinite(record.Spent) then record.Spent else 0) + cost
		DataService:MarkDesertDirty()
	end
	structure.Model:SetAttribute("UpgradedAt", workspace:GetServerTimeNow()) -- G37: istemci dönüşüm animasyonu
	setLevel(structure, level + 1)
	notifyHandler(structure)
	StructureService.PlayerBuilt:Fire(player, structure.Kind, "Upgrade")
	return { Ok = true, Id = id, Level = level + 1 }
end

local function doRemove(player: Player, request: any, root: BasePart)
	local id = request.Id
	local structure = structures[id]
	if not structure then
		return fail("Invalid")
	end
	if structure.OwnerUserId ~= player.UserId then
		return fail("NotOwner")
	end
	if not nearStructure(root, structure) then
		return fail("TooFar")
	end
	local desertData = DataService:GetDesert()
	local record = desertData.Structures[id]
	local spent = if type(record) == "table" and StructuresConfig.IsFinite(record.Spent) then math.max(record.Spent, 0) else 0
	local refund = math.floor(spent * StructuresConfig.RefundRatio)
	desertData.Structures[id] = nil
	DataService:MarkDesertDirty()
	destroyStructure(id)
	if refund > 0 then
		DataService:AddLeaves(player, refund) -- iade: Leaf Bonus uygulanmaz
	end
	return { Ok = true, Id = id, Refund = refund }
end

-- Biten bölgedeki sulama yapısını (Pump / Sprinkler) otomatik satar ve harcanan Leaves'i sahibine iade eder.
-- Sahip sunucuda değilse veya çöl salt okunursa iade kaybolmasın diye satılmaz.
function StructureService:AutoSell(id: string): boolean
	if DataService:IsDesertReadOnly() then
		return false
	end
	local desertData = DataService:GetDesert()
	if not desertData then
		return false
	end
	local structure = structures[id]
	if not structure then
		return false
	end
	local owner = Players:GetPlayerByUserId(structure.OwnerUserId)
	if not owner or not DataService:GetData(owner) then
		return false
	end
	local record = desertData.Structures[id]
	local spent = if type(record) == "table" and StructuresConfig.IsFinite(record.Spent) then math.max(record.Spent, 0) else 0
	local refund = math.floor(spent * StructuresConfig.RefundRatio)
	desertData.Structures[id] = nil
	DataService:MarkDesertDirty()
	destroyStructure(id)
	if refund > 0 then
		DataService:AddLeaves(owner, refund)
	end
	Notify:FireClient(owner, { Type = "Info", Key = "AutoSold" })
	return true
end

-- G20: boru istekleri PipeService'te (aynı kilit ve bekleme kuralı).
local function doPlacePipe(player: Player, request: any, root: BasePart)
	return PipeService:PlacePipe(player, request, root)
end

local function doRemovePipe(player: Player, request: any, root: BasePart)
	return PipeService:RemovePipe(player, request, root)
end

local ACTIONS = { Place = doPlace, Upgrade = doUpgrade, Remove = doRemove, PlacePipe = doPlacePipe, RemovePipe = doRemovePipe }
local NO_ID_ACTIONS = { Place = true, PlacePipe = true } -- Id istemeyen istekler

local function tryAction(player: Player, request: any)
	-- 1. Veri ve çöl yüklü, çöl yazılabilir
	if not player:GetAttribute("DataLoaded") or not DataService:GetData(player) then
		return fail("NotLoaded")
	end
	if not workspace:GetAttribute("DesertLoaded") or not DataService:GetDesert() then
		return fail("NotLoaded")
	end
	if DataService:IsDesertReadOnly() then
		return fail("ReadOnly")
	end
	-- 2. İstek biçimi
	if type(request) ~= "table" then
		return fail("Invalid")
	end
	local handler = type(request.Action) == "string" and ACTIONS[request.Action]
	if not handler then
		return fail("Invalid")
	end
	local id = request.Id
	if not NO_ID_ACTIONS[request.Action] and (type(id) ~= "string" or #id > MAX_ID_LENGTH) then
		return fail("Invalid")
	end
	-- 3. Karakter (sunucudaki konum)
	local root = getRoot(player)
	if not root then
		return fail("TooFar")
	end

	-- Kilit: oyuncu başına (bekleme ile) ve yapı başına. İlk yield'den önce alınır.
	if busy[player] or (id and idBusy[id]) then
		return fail("Busy")
	end
	local now = os.clock()
	if now - (lastAction[player] or -math.huge) < ACTION_COOLDOWN then
		return fail("Busy")
	end
	busy[player] = true
	lastAction[player] = now
	local lockedId = if type(id) == "string" and not NO_ID_ACTIONS[request.Action] then id else nil
	if lockedId then
		idBusy[lockedId] = true
	end
	local ok, result = pcall(handler, player, request, root)
	busy[player] = nil
	if lockedId then
		idBusy[lockedId] = nil
	end
	if not ok then
		warn("[StructureService] istek hatası:", result)
		return fail("Failed")
	end
	return result
end

-- Otomasyon döngüsü ----------------------------------------------------------------

local function reportHandlerError(kind: string, err: any)
	local entry = handlerErrors[kind]
	if not entry then
		entry = { Count = 0, LastWarn = -math.huge }
		handlerErrors[kind] = entry
	end
	entry.Count += 1
	local now = os.clock()
	if now - entry.LastWarn >= HANDLER_WARN_INTERVAL then
		local extra = if entry.Count > 1 then string.format(" (son uyarıdan beri %d hata)", entry.Count) else ""
		warn("[StructureService] işleyici hatası:", kind, err, extra)
		entry.LastWarn = now
		entry.Count = 0
	end
end

local function tick(dt: number)
	if not workspace:GetAttribute("DesertLoaded") then
		return
	end
	local ids = {}
	for id in structures do
		table.insert(ids, id)
	end
	table.sort(ids)
	for _, id in ids do
		local structure = structures[id]
		local handler = structure and handlers[structure.Kind]
		if handler and type(handler.Tick) == "function" then
			local ok, err = pcall(handler.Tick, structure, dt)
			if not ok then
				reportHandlerError(structure.Kind, err)
			end
		end
	end
end

-- Genel arayüz ----------------------------------------------------------------------

-- Bir yapı türünün işleyicisini kaydeder (Structures/<Kind> modülleri Start'ta otomatik kaydedilir).
function StructureService:RegisterHandler(kind: string, handler: any)
	assert(StructuresConfig.ById[kind], "bilinmeyen yapı türü: " .. tostring(kind))
	assert(type(handler) == "table" and type(handler.Tick) == "function", "işleyici Tick(structure, dt) içermeli")
	handlers[kind] = handler
	handlerErrors[kind] = nil
	if type(handler.Init) == "function" then
		local ok, err = pcall(handler.Init, StructureService)
		if not ok then
			warn("[StructureService] işleyici Init hatası:", kind, err)
		end
	end
end

function StructureService:UnregisterHandler(kind: string)
	handlers[kind] = nil
end

-- Kurulu yapılar (salt okunur kullanın).
function StructureService:GetStructure(id: string): Structure?
	return structures[id]
end

function StructureService:GetStructures(kind: string?): { Structure }
	local list = {}
	for _, structure in structures do
		if not kind or structure.Kind == kind then
			table.insert(list, structure)
		end
	end
	table.sort(list, function(a, b)
		return a.Id < b.Id
	end)
	return list
end

-- Otomasyonun ödülü: o an sunucudaki her oyuncuya kendi Leaf Bonus'uyla. Dönüş: [Player] = eklenen.
function StructureService:AwardAll(amount: number): { [Player]: number }
	local given = {}
	if type(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return given
	end
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("DataLoaded") then
			given[player] = DataService:AwardLeaves(player, amount)
		end
	end
	return given
end

-- G20: PipeService her ağ hesabında çağırır. Bağlantı değişince işleyici bir sonraki Tick'te tepki verir,
-- işleyicisi olmayan türün (kanal) durumu hemen güncellenir.
function StructureService:SetConnected(structure: Structure, connected: boolean): boolean
	if structure.Connected == connected then
		return false
	end
	structure.Connected = connected
	structure.Model:SetAttribute("Connected", connected)
	if not handlers[structure.Kind] then
		structure.Model:SetAttribute("Status", if connected then STATUS_NO_HANDLER else STATUS_NOT_CONNECTED)
	end
	return true
end

-- G20: yapı ve boru kimlikleri aynı ad alanındadır (kilit tablosu ortak).
function StructureService:NewId(): string
	return newId()
end

-- Test ve yeniden yükleme için.
StructureService.TryAction = tryAction
StructureService.LoadFromDesert = function(_, desertData)
	loadFromDesert(desertData)
end

function StructureService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	ZoneService = require(script.Parent:WaitForChild("ZoneService"))
	PipeService = require(script.Parent:WaitForChild("PipeService"))
end

local function registerFolderHandlers()
	local folder = script.Parent:FindFirstChild("Structures")
	if not folder then
		return
	end
	for _, def in StructuresConfig.List do
		local module = folder:FindFirstChild(def.Id)
		if module and module:IsA("ModuleScript") then
			local ok, handler = pcall(require, module)
			if ok and type(handler) == "table" and type(handler.Tick) == "function" then
				StructureService:RegisterHandler(def.Id, handler)
			else
				warn("[StructureService] işleyici yüklenemedi:", def.Id, handler)
			end
		end
	end
end

function StructureService:Start()
	if started then
		return
	end
	started = true
	getStructuresFolder()
	registerFolderHandlers()

	local SessionService = require(script.Parent:WaitForChild("SessionService"))
	SessionService.DesertLoaded:Connect(loadFromDesert)
	local existing = DataService:GetDesert()
	if existing then
		loadFromDesert(existing)
	end

	StructureAction.OnServerInvoke = function(player: Player, request: any)
		local ok, result = pcall(tryAction, player, request)
		if ok and type(result) == "table" then
			return result
		end
		warn("[StructureService] beklenmeyen hata:", result)
		return fail("Failed")
	end

	Players.PlayerRemoving:Connect(function(player)
		busy[player] = nil
		lastAction[player] = nil
	end)

	task.spawn(function()
		local last = os.clock()
		while true do
			task.wait(StructuresConfig.TickInterval)
			local now = os.clock()
			local dt = now - last
			last = now
			tick(dt)
		end
	end)
end

return StructureService
