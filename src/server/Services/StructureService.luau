-- StructureService (G17): otomasyon yapılarının ortak altyapısı.
--   * Yuvalar: Workspace/Map/StructureSlots (Part, attribute: SlotId, Kind, ZoneId?). Sunucu her yuvaya
--     Level (0 = boş) yazar, istemci bunu dinler.
--   * Kayıt: host'un çöl verisinde Structures = { [SlotId] = { Kind, Level } }.
--   * Kurma / yükseltme: StructureAction (RemoteFunction), istek { SlotId, Level? }.
--     Level: istemcinin panelde gördüğü mevcut seviye. Verilirse ve sunucudaki seviye farklıysa (başka biri
--     arada yükseltmiş) istek "Changed" ile reddedilir: oyuncu görmediği bir fiyatı ödemez.
--     Yanıt { Ok = true, SlotId, Level } veya { Ok = false, Error }.
--     Error: NotLoaded, ReadOnly, Invalid, TooFar, MaxLevel, ZoneNotComplete, Changed, NotEnough, Busy, Failed.
--   * Otomasyon döngüsü: her TickInterval'da kurulu her yapı için Structures/<Kind> işleyicisinin
--     Tick(structure, dt) fonksiyonu çağrılır (G18–G20 yazar). İşleyici yoksa yapı sadece durur.
--   * AwardAll(amount): o an sunucudaki herkese AwardLeaves (otomasyon suyu, pasif gelir).
--
-- İşleyici arayüzü (Structures/<Kind>.luau ModuleScript'i bir tablo döndürür):
--   Init(service)?        kayıt sırasında bir kez (StructureService:Start içinde)
--   Tick(structure, dt)   her tick; hata döngüyü durdurmaz
--   OnChanged(structure)? yapı kurulunca, yükseltilince veya kayıttan yüklenince
-- structure tablosu (işleyici okur; State alanı işleyiciye aittir, diğerlerini değiştirmez):
--   SlotId: string, Kind: string, Level: number, Stats: { [string]: number } (o seviyenin etkileri),
--   Slot: BasePart (yuva), Position: Vector3 (yuvanın üst yüzeyi), ZoneId: number?, Zone: Model?,
--   Model: Model (yer tutucu görünüm, yükseltmede yeniden kurulur), State: { [any]: any }

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local StructureAction = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("StructureAction") :: RemoteFunction

-- Teknik sabitler (denge sayısı değil)
local ACTION_COOLDOWN = 0.5 -- sn; oyuncu başına istek aralığı (ShopService ile aynı)
local MAX_SLOT_ID_LENGTH = 32
local HANDLER_WARN_INTERVAL = 30 -- sn; aynı türün işleyici hatası en fazla bu aralıkla yazılır

local StructureService = {}
StructureService.StructureChanged = Signal.new() -- (structure) kurulunca / yükseltilince / yüklenince

export type Structure = {
	SlotId: string,
	Kind: string,
	Level: number,
	Stats: { [string]: number },
	Slot: BasePart,
	Position: Vector3,
	ZoneId: number?,
	Zone: Model?,
	Model: Model?,
	State: { [any]: any },
}

local DataService
local SessionService
local ZoneService

local slots: { [string]: BasePart } = {}
local structures: { [string]: Structure } = {}
local handlers: { [string]: any } = {}
local handlerErrors: { [string]: { Count: number, LastWarn: number } } = {}
local structuresFolder: Folder? = nil
local started = false

-- Oyuncu başına kilit ve bekleme (ShopService.withLock kalıbı), ayrıca yuva başına kilit.
local busy: { [Player]: boolean } = {}
local lastAction: { [Player]: number } = {}
local slotBusy: { [string]: boolean } = {}

local function fail(key: string)
	return { Ok = false, Error = key }
end

-- Görünüm (yer tutucu, low-poly) -------------------------------------------

local function newPart(parent: Instance, name: string, shape: Enum.PartType, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?)
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = shape
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- Görünmez efekt noktası: istemci buraya parçacık ekler (sunucu efekt nesnesi oluşturmaz).
local function newFxPoint(parent: Instance, name: string, cf: CFrame): Part
	local p = newPart(parent, name, Enum.PartType.Block, Vector3.new(0.2, 0.2, 0.2), cf, Color3.new(1, 1, 1))
	p.Transparency = 1
	p.CastShadow = false
	return p
end

-- Dönen grup: Hub'ın yerel Y ekseni etrafında (istemci, Working iken) SpinSpeed derece/sn döner.
local function newRotor(parent: Instance, name: string, hubCF: CFrame, spinSpeed: number): Model
	local rotor = Instance.new("Model")
	rotor.Name = name
	local hub = newPart(rotor, "Hub", Enum.PartType.Block, Vector3.new(0.2, 0.2, 0.2), hubCF, Color3.new(1, 1, 1))
	hub.Transparency = 1
	hub.CastShadow = false
	rotor.PrimaryPart = hub
	rotor:SetAttribute("SpinSpeed", spinSpeed)
	rotor.Parent = parent
	return rotor
end

local UPRIGHT = CFrame.Angles(0, 0, math.rad(90)) -- silindir eksenini dikey yapar
local STONE = Color3.fromRGB(150, 140, 125)
local WOOD = Color3.fromRGB(139, 94, 60)
local METAL = Color3.fromRGB(95, 110, 125)
local WATER = Color3.fromRGB(70, 190, 225)
local CAMEL = Color3.fromRGB(205, 160, 100)

-- base: yuvanın üst yüzeyinin ortası, yüzünü vaha yönüne çevirmiş CFrame. s: boyut çarpanı. flag: seviye rengi.
local builders = {
	Pump = function(m: Model, base: CFrame, s: number, flag: Color3)
		-- G18: taş kaide, ahşap su deposu, yandan su çarkı (çalışırken döner), -Z'ye uzanan borunun ucunda su akar.
		newPart(m, "Base", Enum.PartType.Block, Vector3.new(4.6, 0.6, 4.6) * s, base * CFrame.new(0, 0.3 * s, 0), STONE)
		newPart(m, "Tank", Enum.PartType.Cylinder, Vector3.new(2.6, 3.2, 3.2) * s, base * CFrame.new(-0.4 * s, 2.2 * s, 0.4 * s) * UPRIGHT, WOOD)
		newPart(m, "TankBand", Enum.PartType.Cylinder, Vector3.new(0.4, 3.4, 3.4) * s, base * CFrame.new(-0.4 * s, 2.7 * s, 0.4 * s) * UPRIGHT, METAL, Enum.Material.Metal)
		newPart(m, "TankCap", Enum.PartType.Cylinder, Vector3.new(0.3, 2.6, 2.6) * s, base * CFrame.new(-0.4 * s, 3.9 * s, 0.4 * s) * UPRIGHT, WATER, Enum.Material.Glass)
		newPart(m, "Pipe", Enum.PartType.Block, Vector3.new(0.6, 0.6, 2.6) * s, base * CFrame.new(-0.4 * s, 1.1 * s, -1.6 * s), METAL, Enum.Material.Metal)
		newPart(m, "Spout", Enum.PartType.Block, Vector3.new(0.9, 0.3, 0.9) * s, base * CFrame.new(-0.4 * s, 0.9 * s, -3 * s), METAL, Enum.Material.Metal)
		newPart(m, "Puddle", Enum.PartType.Cylinder, Vector3.new(0.12, 2.2, 2.2) * s, base * CFrame.new(-0.4 * s, 0.66 * s, -3 * s) * UPRIGHT, WATER, Enum.Material.Glass).Transparency = 0.25
		newPart(m, "Post", Enum.PartType.Block, Vector3.new(0.3, 4.6, 0.3) * s, base * CFrame.new(1.7 * s, 2.9 * s, 1.7 * s), WOOD)
		newPart(m, "Flag", Enum.PartType.Block, Vector3.new(1.1, 0.7, 0.1) * s, base * CFrame.new(2.25 * s, 4.9 * s, 1.7 * s), flag)
		-- Çark: hub'ın yerel Y ekseni dünya X'ine bakar (OnClient: PivotTo ile döner)
		local rotor = newRotor(m, "Rotor", base * CFrame.new(2.2 * s, 2.2 * s, 0) * CFrame.Angles(0, 0, math.rad(90)), 70)
		newPart(rotor, "Wheel", Enum.PartType.Cylinder, Vector3.new(0.3, 3.4, 3.4) * s, base * CFrame.new(2.2 * s, 2.2 * s, 0), WOOD)
		newPart(rotor, "Axle", Enum.PartType.Cylinder, Vector3.new(0.9, 0.6, 0.6) * s, base * CFrame.new(2.2 * s, 2.2 * s, 0), METAL, Enum.Material.Metal)
		for k = 0, 5 do
			local a = CFrame.Angles(math.rad(60 * k), 0, 0)
			newPart(rotor, "Paddle" .. k, Enum.PartType.Block, Vector3.new(0.35, 1, 1.1) * s, base * CFrame.new(2.2 * s, 2.2 * s, 0) * a * CFrame.new(0, 1.75 * s, 0), WATER, Enum.Material.Glass)
		end
		-- Su akışı noktası (istemci akış parçacığını buraya ekler)
		newFxPoint(m, "FxSpout", base * CFrame.new(-0.4 * s, 0.85 * s, -3 * s))
	end,
	Sprinkler = function(m: Model, base: CFrame, s: number, flag: Color3)
		-- G18: geniş taş kaide, ince direk, dönen dört kollu baş. Namlular dışa ve yukarı bakar (istemci su püskürtür).
		newPart(m, "Base", Enum.PartType.Cylinder, Vector3.new(0.6, 3.6, 3.6) * s, base * CFrame.new(0, 0.3 * s, 0) * UPRIGHT, STONE)
		newPart(m, "BaseTop", Enum.PartType.Cylinder, Vector3.new(0.4, 2.4, 2.4) * s, base * CFrame.new(0, 0.8 * s, 0) * UPRIGHT, WATER, Enum.Material.Glass)
		newPart(m, "Pole", Enum.PartType.Cylinder, Vector3.new(3.4, 0.5, 0.5) * s, base * CFrame.new(0, 2.5 * s, 0) * UPRIGHT, METAL, Enum.Material.Metal)
		newPart(m, "Collar", Enum.PartType.Cylinder, Vector3.new(0.5, 1.2, 1.2) * s, base * CFrame.new(0, 1.2 * s, 0) * UPRIGHT, flag)
		local top = base * CFrame.new(0, 4.5 * s, 0)
		local rotor = newRotor(m, "Rotor", top, 90)
		newPart(rotor, "Head", Enum.PartType.Cylinder, Vector3.new(0.7, 1.6, 1.6) * s, top * UPRIGHT, flag)
		for k = 1, 4 do
			local yaw = top * CFrame.Angles(0, math.rad(90 * k), 0)
			newPart(rotor, "Arm" .. k, Enum.PartType.Block, Vector3.new(0.3, 0.3, 2) * s, yaw * CFrame.new(0, 0, -1.3 * s), METAL, Enum.Material.Metal)
			newPart(rotor, "Nozzle" .. k, Enum.PartType.Ball, Vector3.new(0.6, 0.6, 0.6) * s, yaw * CFrame.new(0, 0, -2.4 * s) * CFrame.Angles(math.rad(35), 0, 0), WATER, Enum.Material.Glass)
		end
	end,
	Camel = function(m: Model, base: CFrame, s: number, flag: Color3)
		newPart(m, "Body", Enum.PartType.Block, Vector3.new(1.8, 1.6, 3.6) * s, base * CFrame.new(0, 2.8 * s, 0), CAMEL)
		newPart(m, "Hump", Enum.PartType.Ball, Vector3.new(1.6, 1.4, 1.8) * s, base * CFrame.new(0, 3.7 * s, 0.2 * s), CAMEL)
		newPart(m, "Neck", Enum.PartType.Block, Vector3.new(0.7, 2, 0.7) * s, base * CFrame.new(0, 3.9 * s, -1.9 * s) * CFrame.Angles(math.rad(-25), 0, 0), CAMEL)
		newPart(m, "Head", Enum.PartType.Block, Vector3.new(0.8, 0.8, 1.4) * s, base * CFrame.new(0, 4.9 * s, -2.6 * s), CAMEL)
		for k, off in { Vector3.new(0.6, 0, 1.3), Vector3.new(-0.6, 0, 1.3), Vector3.new(0.6, 0, -1.3), Vector3.new(-0.6, 0, -1.3) } do
			newPart(m, "Leg" .. k, Enum.PartType.Block, Vector3.new(0.45, 2, 0.45) * s, base * CFrame.new(off.X * s, 1 * s, off.Z * s), CAMEL)
		end
		newPart(m, "Saddle", Enum.PartType.Block, Vector3.new(1.9, 0.3, 1.2) * s, base * CFrame.new(0, 3.65 * s, 1.1 * s), flag)
	end,
	Canal = function(m: Model, base: CFrame, s: number, flag: Color3)
		newPart(m, "Bed", Enum.PartType.Block, Vector3.new(3, 0.4, 5) * s, base * CFrame.new(0, 0.2 * s, 0), STONE)
		newPart(m, "WallL", Enum.PartType.Block, Vector3.new(0.5, 1.2, 5) * s, base * CFrame.new(-1.5 * s, 0.8 * s, 0), STONE)
		newPart(m, "WallR", Enum.PartType.Block, Vector3.new(0.5, 1.2, 5) * s, base * CFrame.new(1.5 * s, 0.8 * s, 0), STONE)
		newPart(m, "Water", Enum.PartType.Block, Vector3.new(2.5, 0.5, 4.8) * s, base * CFrame.new(0, 0.6 * s, 0), WATER, Enum.Material.Glass).Transparency = 0.2
		newPart(m, "Pool", Enum.PartType.Cylinder, Vector3.new(0.4, 3.6, 3.6) * s, base * CFrame.new(0, 0.35 * s, -3.6 * s) * UPRIGHT, WATER, Enum.Material.Glass).Transparency = 0.2
		newPart(m, "Post", Enum.PartType.Block, Vector3.new(0.4, 2.2, 0.4) * s, base * CFrame.new(1.9 * s, 1.1 * s, 2.4 * s), WOOD)
		newPart(m, "Flag", Enum.PartType.Block, Vector3.new(0.9, 0.6, 0.1) * s, base * CFrame.new(2.4 * s, 2 * s, 2.4 * s), flag)
	end,
}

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

local function buildModel(structure: Structure)
	if structure.Model then
		structure.Model:Destroy()
		structure.Model = nil
	end
	local build = builders[structure.Kind]
	if not build then
		return
	end
	local slot = structure.Slot
	local top = slot.Position + Vector3.new(0, slot.Size.Y / 2, 0)
	-- Ön yüz (-Z) vahaya baksın; vahadaki develer dışarı (kuzeye) baksın.
	local look = Vector3.new(-top.X, 0, -top.Z)
	if structure.ZoneId == nil or look.Magnitude < 1 then
		look = Vector3.new(0, 0, 1)
	end
	local base = CFrame.lookAt(top, top + look.Unit)
	local visual = StructuresConfig.Visual
	local s = 1 + visual.LevelScaleStep * (structure.Level - 1)
	local flag = visual.LevelColors[math.clamp(structure.Level, 1, #visual.LevelColors)]

	local model = Instance.new("Model")
	model.Name = structure.SlotId
	model:SetAttribute("SlotId", structure.SlotId)
	model:SetAttribute("Kind", structure.Kind)
	model:SetAttribute("Level", structure.Level)
	build(model, base, s, flag)
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model.Parent = getStructuresFolder()
	structure.Model = model
end

-- Yapı tablosu ---------------------------------------------------------------

local function zoneOfSlot(slot: BasePart): (number?, Model?)
	local zoneId = slot:GetAttribute("ZoneId")
	if type(zoneId) ~= "number" then
		return nil, nil
	end
	return zoneId, ZoneService:GetZoneById(zoneId)
end

local function notifyHandler(structure: Structure)
	local handler = handlers[structure.Kind]
	if handler and type(handler.OnChanged) == "function" then
		local ok, err = pcall(handler.OnChanged, structure)
		if not ok then
			warn("[StructureService] OnChanged hatası:", structure.Kind, err)
		end
	end
	StructureService.StructureChanged:Fire(structure)
end

-- Yuvaya seviye yazar: yapı tablosu, yuva attribute'u ve model. Kayda yazmaz (çağıran yazar).
local function setLevel(slotId: string, kind: string, level: number): Structure
	local slot = slots[slotId]
	local structure = structures[slotId]
	if not structure then
		local zoneId, zone = zoneOfSlot(slot)
		structure = {
			SlotId = slotId,
			Kind = kind,
			Level = level,
			Stats = {},
			Slot = slot,
			Position = slot.Position + Vector3.new(0, slot.Size.Y / 2, 0),
			ZoneId = zoneId,
			Zone = zone,
			Model = nil,
			State = {},
		}
		structures[slotId] = structure
	end
	structure.Level = level
	structure.Stats = StructuresConfig.Stats(kind, level) or {}
	slot:SetAttribute("Level", level)
	buildModel(structure)
	return structure
end

local function clearAll()
	for _, structure in structures do
		if structure.Model then
			structure.Model:Destroy()
		end
	end
	table.clear(structures)
	for _, slot in slots do
		slot:SetAttribute("Level", 0)
	end
end

-- Kayıttan yükleme. Haritada olmayan SlotId ve bilinmeyen Kind atlanır + warn (kayıttan silinmez).
-- Kind yuvanınkiyle uyuşmuyorsa yuvanınki geçerlidir (kayıt düzeltilir) + warn.
local function loadFromDesert(desertData)
	clearAll()
	if type(desertData) ~= "table" or type(desertData.Structures) ~= "table" then
		return
	end
	local dirty = false
	local ids = {}
	for slotId in desertData.Structures do
		table.insert(ids, slotId)
	end
	table.sort(ids, function(a, b)
		return tostring(a) < tostring(b)
	end)
	for _, slotId in ids do
		local record = desertData.Structures[slotId]
		local slot = type(slotId) == "string" and slots[slotId]
		if not slot then
			warn("[StructureService] kayıttaki yuva haritada yok, atlandı:", slotId)
		elseif type(record) ~= "table" or type(record.Kind) ~= "string" or not StructuresConfig.ById[record.Kind] then
			warn("[StructureService] kayıtta bilinmeyen yapı türü, atlandı:", slotId, type(record) == "table" and record.Kind or record)
		else
			local kind = slot:GetAttribute("Kind") :: string
			if record.Kind ~= kind then
				warn("[StructureService] kayıttaki tür yuvayla uyuşmuyor, yuvanınki geçerli:", slotId, record.Kind, "->", kind)
				record.Kind = kind
				dirty = true
			end
			local level = StructuresConfig.ClampLevel(kind, record.Level)
			if level ~= record.Level then
				record.Level = level
				dirty = true
			end
			if level >= 1 then
				notifyHandler(setLevel(slotId, kind, level))
			end
		end
	end
	if dirty then
		DataService:MarkDesertDirty()
	end
end

-- Kurma / yükseltme ----------------------------------------------------------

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
	-- 2. Geçerli yuva
	local slotId = type(request) == "table" and request.SlotId
	if type(slotId) ~= "string" or #slotId > MAX_SLOT_ID_LENGTH then
		return fail("Invalid")
	end
	local expected = request.Level
	if expected ~= nil and (type(expected) ~= "number" or expected ~= math.floor(expected)) then
		return fail("Invalid")
	end
	local slot = slots[slotId]
	if not slot or not slot.Parent then
		return fail("Invalid")
	end
	local kind = slot:GetAttribute("Kind")
	local def = type(kind) == "string" and StructuresConfig.ById[kind]
	if not def then
		return fail("Invalid")
	end
	-- 3. Yakınlık (sunucudaki karakter konumu)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid or humanoid.Health <= 0 then
		return fail("TooFar")
	end
	if (root.Position - slot.Position).Magnitude > StructuresConfig.PromptDistance + StructuresConfig.InteractSlack then
		return fail("TooFar")
	end

	-- Kilit: oyuncu başına (bekleme ile) ve yuva başına. İlk yield'den önce alınır.
	if busy[player] or slotBusy[slotId] then
		return fail("Busy")
	end
	local now = os.clock()
	if now - (lastAction[player] or -math.huge) < ACTION_COOLDOWN then
		return fail("Busy")
	end
	busy[player] = true
	slotBusy[slotId] = true
	lastAction[player] = now

	local ok, result = pcall(function()
		-- 4. Seviye sınırı ve yuva kuralı (seviye kilitliyken okunur: kontrol + artış atomik)
		local current = structures[slotId]
		local level = if current then current.Level else 0
		if expected ~= nil and expected ~= level then
			return fail(if level >= def.MaxLevel then "MaxLevel" else "Changed")
		end
		if level >= def.MaxLevel then
			return fail("MaxLevel")
		end
		if def.RequiresCompleted then
			local _, zone = zoneOfSlot(slot)
			if not zone or zone:GetAttribute("Completed") ~= true then
				return fail("ZoneNotComplete")
			end
		end
		-- 5. Fiyat
		local cost = StructuresConfig.Cost(def.Id, level + 1)
		if not cost then
			return fail("MaxLevel")
		end
		if not DataService:TrySpendLeaves(player, cost) then
			return fail("NotEnough")
		end
		-- Uygula: kayıt, yapı, model
		local desertData = DataService:GetDesert()
		desertData.Structures[slotId] = { Kind = def.Id, Level = level + 1 }
		DataService:MarkDesertDirty()
		local structure = setLevel(slotId, def.Id, level + 1)
		notifyHandler(structure)
		return { Ok = true, SlotId = slotId, Level = level + 1 }
	end)
	busy[player] = nil
	slotBusy[slotId] = nil

	if not ok then
		warn("[StructureService] kurma hatası:", result)
		return fail("Failed")
	end
	return result
end

-- Otomasyon döngüsü ----------------------------------------------------------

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
	for slotId in structures do
		table.insert(ids, slotId)
	end
	table.sort(ids)
	for _, slotId in ids do
		local structure = structures[slotId]
		local handler = structure and handlers[structure.Kind]
		if handler and type(handler.Tick) == "function" then
			local ok, err = pcall(handler.Tick, structure, dt)
			if not ok then
				reportHandlerError(structure.Kind, err)
			end
		end
	end
end

-- Genel arayüz ----------------------------------------------------------------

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
function StructureService:GetStructure(slotId: string): Structure?
	return structures[slotId]
end

function StructureService:GetStructures(kind: string?): { Structure }
	local list = {}
	for _, structure in structures do
		if not kind or structure.Kind == kind then
			table.insert(list, structure)
		end
	end
	table.sort(list, function(a, b)
		return a.SlotId < b.SlotId
	end)
	return list
end

function StructureService:GetSlot(slotId: string): BasePart?
	return slots[slotId]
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

-- Test ve yeniden yükleme için.
StructureService.TryAction = tryAction
StructureService.LoadFromDesert = function(_, desertData)
	loadFromDesert(desertData)
end

function StructureService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	SessionService = require(script.Parent:WaitForChild("SessionService"))
	ZoneService = require(script.Parent:WaitForChild("ZoneService"))
end

local function indexSlots()
	local map = workspace:WaitForChild("Map")
	local folder = map:FindFirstChild("StructureSlots")
	if not folder then
		warn("[StructureService] Workspace/Map/StructureSlots yok")
		return
	end
	for _, slot in folder:GetChildren() do
		local slotId = slot:GetAttribute("SlotId")
		local kind = slot:GetAttribute("Kind")
		if slot:IsA("BasePart") and type(slotId) == "string" and type(kind) == "string" and StructuresConfig.ById[kind] then
			if slots[slotId] then
				warn("[StructureService] aynı SlotId iki kez:", slotId)
			else
				slots[slotId] = slot
				slot:SetAttribute("Level", 0)
			end
		else
			warn("[StructureService] geçersiz yuva:", slot:GetFullName())
		end
	end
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
	indexSlots()
	getStructuresFolder()
	registerFolderHandlers()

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
