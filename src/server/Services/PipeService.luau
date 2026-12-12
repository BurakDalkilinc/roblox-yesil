-- PipeService (G20): oyuncunun vahadan yapılara döşediği borular ve bağlantı hesabı.
--   * Dünyada: Workspace/Map/Pipes/<Id> (Model, Persistent). Attribute'lar: Id, OwnerUserId, AX, AZ, BX, BZ,
--     Connected. Görünüm StructureModels.SetPipe (Body + JointA/JointB), renk bağlantıya göre.
--   * Kayıt: host'un çöl verisinde Pipes = { [Id] = { AX, AZ, BX, BZ, OwnerUserId, Spent } }. Uçlar düğüme
--     yapıştırılmış koordinatla tutulur. Geçersiz kayıt (NaN, uzunluk sınır dışı) atlanır + warn, kayıttan
--     silinmez (G17 kuralı).
--   * İstekler StructureAction üzerinden gelir (StructureService kilidi ve beklemesiyle):
--       { Action = "PlacePipe", AX, AZ, BX, BZ } -> { Ok = true, Id, AX, AZ, BX, BZ, Cost }
--       { Action = "RemovePipe", Id }           -> { Ok = true, Id, Refund }
--     Hatalar: NotLoaded, ReadOnly, Invalid, NoStart, Outside, TooShort, TooLong, TooFar, Water, Limit,
--     NotOwner, NotEnough, Busy, Failed. Kural: StructuresConfig.ResolvePipe (istemciyle aynı).
--   * Ağ hesabı: her yerleştirme, kaldırma, yükleme ve yapı değişiminde (bir kareye toplanır) uçlar düğümlere
--     birleştirilir (SnapDistance), vaha kaynağındaki düğümlerden BFS yapılır. Bağlı düğüme değen yapı
--     StructureService:SetConnected ile "Connected" olur. Kesişen hatlar birleşmez, sadece uçlar.

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local StructureModels = require(Shared:WaitForChild("Util"):WaitForChild("StructureModels"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

local MAX_ID_LENGTH = 16

local PipeService = {}
PipeService.NetworkChanged = Signal.new() -- ağ yeniden hesaplanınca

export type Pipe = {
	Id: string,
	AX: number,
	AZ: number,
	BX: number,
	BZ: number,
	OwnerUserId: number,
	Model: Model,
	Connected: boolean,
}

local DataService
local StructureService

local pipes: { [string]: Pipe } = {}
local pipesFolder: Folder? = nil
local recomputeQueued = false
local started = false

local function fail(key: string)
	return { Ok = false, Error = key }
end

local function getFolder(): Folder
	if pipesFolder and pipesFolder.Parent then
		return pipesFolder
	end
	local map = workspace:WaitForChild("Map")
	local folder = map:FindFirstChild("Pipes")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Pipes"
		folder.Parent = map
	end
	pipesFolder = folder :: Folder
	return folder :: Folder
end

local function pipeColor(connected: boolean): Color3
	local P = StructuresConfig.Pipe
	return if connected then P.ConnectedColor else P.DisconnectedColor
end

local function createPipe(id: string, ax: number, az: number, bx: number, bz: number, owner: number, fresh: boolean?): Pipe
	local model = Instance.new("Model")
	model.Name = id
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent -- istemci uçları görmeli (başlangıç seçimi)
	StructureModels.SetPipe(model, ax, az, bx, bz, pipeColor(false))
	model.PrimaryPart = model:FindFirstChild("Body") :: BasePart
	model:SetAttribute("Id", id)
	model:SetAttribute("OwnerUserId", owner)
	model:SetAttribute("AX", ax)
	model:SetAttribute("AZ", az)
	model:SetAttribute("BX", bx)
	model:SetAttribute("BZ", bz)
	model:SetAttribute("Connected", false)
	if fresh then
		model:SetAttribute("BornAt", workspace:GetServerTimeNow()) -- G37: istemci döşenme animasyonu (kayıt yüklemede yok)
	end
	model.Parent = getFolder()
	local pipe: Pipe = { Id = id, AX = ax, AZ = az, BX = bx, BZ = bz, OwnerUserId = owner, Model = model, Connected = false }
	pipes[id] = pipe
	return pipe
end

local function destroyPipe(id: string)
	local pipe = pipes[id]
	if pipe then
		pipes[id] = nil
		pipe.Model:Destroy()
	end
end

local function endsList(): { StructuresConfig.PipeEnd }
	local list = {}
	for _, p in pipes do
		table.insert(list, { X = p.AX, Z = p.AZ })
		table.insert(list, { X = p.BX, Z = p.BZ })
	end
	return list
end

local function countPipes(): number
	local n = 0
	for _ in pipes do
		n += 1
	end
	return n
end

-- Ağ hesabı -------------------------------------------------------------------------

-- Uçları düğümlere birleştirir, vahadan BFS yapar, boru ve yapıların Connected durumunu yazar.
local function recompute()
	local snap2 = StructuresConfig.Pipe.SnapDistance ^ 2
	local nodes: { { X: number, Z: number, Source: boolean, Pipes: { Pipe } } } = {}
	local function nodeFor(x: number, z: number, pipe: Pipe)
		for _, n in nodes do
			if (n.X - x) ^ 2 + (n.Z - z) ^ 2 <= snap2 then
				table.insert(n.Pipes, pipe)
				return n
			end
		end
		local n = { X = x, Z = z, Source = StructuresConfig.IsPipeSource(x, z), Pipes = { pipe } }
		table.insert(nodes, n)
		return n
	end
	local pipeNodes: { [Pipe]: { any } } = {}
	local ids = {}
	for id in pipes do
		table.insert(ids, id)
	end
	table.sort(ids)
	for _, id in ids do
		local p = pipes[id]
		pipeNodes[p] = { nodeFor(p.AX, p.AZ, p), nodeFor(p.BX, p.BZ, p) }
	end

	-- BFS: kaynaktaki düğümlerden borular boyunca
	local reached: { [any]: number } = {}
	local queue = {}
	for _, n in nodes do
		if n.Source then
			reached[n] = 0 -- G37: değer = vahadan uzaklık (düğüm sayısı), boru akış yönü için
			table.insert(queue, n)
		end
	end
	local head = 1
	while head <= #queue do
		local n = queue[head]
		head += 1
		for _, p in n.Pipes do
			for _, other in pipeNodes[p] do
				if reached[other] == nil then
					reached[other] = reached[n] + 1
					table.insert(queue, other)
				end
			end
		end
	end

	for p, ns in pipeNodes do
		local connected = reached[ns[1]] ~= nil
		-- G37 (sadece görünüş): akış yönü. Vahaya daha yakın uç "FlowFrom" ("A" ya da "B"); bağlı değilse kaldırılır.
		local flowFrom = if connected then (if reached[ns[1]] <= reached[ns[2]] then "A" else "B") else nil
		if p.Model:GetAttribute("FlowFrom") ~= flowFrom then
			p.Model:SetAttribute("FlowFrom", flowFrom)
		end
		if p.Connected ~= connected then
			p.Connected = connected
			p.Model:SetAttribute("Connected", connected)
			StructureModels.SetPipe(p.Model, p.AX, p.AZ, p.BX, p.BZ, pipeColor(connected))
		end
	end

	-- Yapılar: bağlı bir düğüm ayak izine değiyorsa bağlı
	for _, s in StructureService:GetStructures() do
		local connected = false
		for n in reached do
			if StructuresConfig.PipeEndTouches(s.Kind, s.Position.X, s.Position.Z, n.X, n.Z) then
				connected = true
				break
			end
		end
		StructureService:SetConnected(s, connected)
	end
	PipeService.NetworkChanged:Fire()
end

-- Aynı karedeki değişiklikleri tek hesapta toplar.
local function queueRecompute()
	if recomputeQueued then
		return
	end
	recomputeQueued = true
	task.defer(function()
		recomputeQueued = false
		local ok, err = pcall(recompute)
		if not ok then
			warn("[PipeService] ağ hesabı hatası:", err)
		end
	end)
end

-- Kayıt ---------------------------------------------------------------------------

local function loadFromDesert(desertData)
	for id in table.clone(pipes) do
		destroyPipe(id)
	end
	if type(desertData) ~= "table" or type(desertData.Pipes) ~= "table" then
		queueRecompute()
		return
	end
	local dirty = false
	local ids = {}
	for id in desertData.Pipes do
		table.insert(ids, id)
	end
	table.sort(ids, function(a, b)
		return tostring(a) < tostring(b)
	end)
	local loaded = 0
	for _, id in ids do
		local r = desertData.Pipes[id]
		if type(id) ~= "string" or #id > MAX_ID_LENGTH then
			warn("[PipeService] kayıtta geçersiz boru kimliği, atlandı:", id)
		elseif type(r) ~= "table" or not StructuresConfig.IsPipeShapeValid(r.AX, r.AZ, r.BX, r.BZ) then
			warn("[PipeService] kayıtta geçersiz boru, atlandı:", id)
		elseif loaded >= StructuresConfig.Pipe.MaxPipes then
			warn("[PipeService] boru sınırı aşıldı, atlandı:", id)
		else
			local owner = if StructuresConfig.IsFinite(r.OwnerUserId) then r.OwnerUserId else 0
			local spent = if StructuresConfig.IsFinite(r.Spent) and r.Spent >= 0 then r.Spent else 0
			if owner ~= r.OwnerUserId or spent ~= r.Spent then
				r.OwnerUserId, r.Spent = owner, spent
				dirty = true
			end
			createPipe(id, r.AX, r.AZ, r.BX, r.BZ, owner)
			loaded += 1
		end
	end
	if dirty then
		DataService:MarkDesertDirty()
	end
	queueRecompute()
end

-- İstekler (StructureService.tryAction çağırır; veri, çöl, biçim ve kilit kontrolü orada) ----------

function PipeService:PlacePipe(player: Player, request: any, root: BasePart)
	local err, ax, az, bx, bz, len = StructuresConfig.ResolvePipe(request.AX, request.AZ, request.BX, request.BZ, root.Position, endsList(), countPipes())
	if err then
		return fail(err)
	end
	local cost = StructuresConfig.PipeCost(len)
	if not DataService:TrySpendLeaves(player, cost) then
		return fail("NotEnough")
	end
	local id = StructureService:NewId()
	DataService:GetDesert().Pipes[id] = { AX = ax, AZ = az, BX = bx, BZ = bz, OwnerUserId = player.UserId, Spent = cost }
	DataService:MarkDesertDirty()
	createPipe(id, ax, az, bx, bz, player.UserId, true)
	queueRecompute()
	return { Ok = true, Id = id, AX = ax, AZ = az, BX = bx, BZ = bz, Cost = cost }
end

-- Oyuncu hattın bir noktasına PlaceDistance içinde mi?
local function nearPipe(root: BasePart, p: Pipe): boolean
	local px, pz = root.Position.X, root.Position.Z
	local dx, dz = p.BX - p.AX, p.BZ - p.AZ
	local l2 = dx * dx + dz * dz
	local t = if l2 > 0 then math.clamp(((px - p.AX) * dx + (pz - p.AZ) * dz) / l2, 0, 1) else 0
	local cx, cz = p.AX + dx * t, p.AZ + dz * t
	return (px - cx) ^ 2 + (pz - cz) ^ 2 <= StructuresConfig.PlaceDistance ^ 2
end

function PipeService:RemovePipe(player: Player, request: any, root: BasePart)
	local p = pipes[request.Id]
	if not p then
		return fail("Invalid")
	end
	if p.OwnerUserId ~= player.UserId then
		return fail("NotOwner")
	end
	if not nearPipe(root, p) then
		return fail("TooFar")
	end
	local desertData = DataService:GetDesert()
	local record = desertData.Pipes[p.Id]
	local spent = if type(record) == "table" and StructuresConfig.IsFinite(record.Spent) then math.max(record.Spent, 0) else 0
	local refund = math.floor(spent * StructuresConfig.RefundRatio)
	desertData.Pipes[p.Id] = nil
	DataService:MarkDesertDirty()
	destroyPipe(p.Id)
	queueRecompute()
	if refund > 0 then
		DataService:AddLeaves(player, refund) -- iade: Leaf Bonus uygulanmaz (G19 kuralı)
	end
	return { Ok = true, Id = request.Id, Refund = refund }
end

-- Genel arayüz ----------------------------------------------------------------------

function PipeService:HasId(id: string): boolean
	return pipes[id] ~= nil
end

function PipeService:GetPipes(): { Pipe }
	local list = {}
	for _, p in pipes do
		table.insert(list, p)
	end
	table.sort(list, function(a, b)
		return a.Id < b.Id
	end)
	return list
end

-- Test için: ağı hemen hesaplar.
function PipeService:Recompute()
	recompute()
end

PipeService.LoadFromDesert = function(_, desertData)
	loadFromDesert(desertData)
end

function PipeService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	StructureService = require(script.Parent:WaitForChild("StructureService"))
	-- Haritadaki vaha suyu Config'tekiyle aynı olmalı (istemci haritayı okumaz)
	local oasis = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Oasis")
	local water = oasis and oasis:FindFirstChild("WaterArea")
	if water and water:IsA("BasePart") then
		local P = StructuresConfig.Pipe
		local radius = math.min(water.Size.Y, water.Size.Z) / 2
		if math.abs(radius - P.OasisWaterRadius) > 0.5 or math.abs(water.Position.X - P.OasisX) > 0.5 or math.abs(water.Position.Z - P.OasisZ) > 0.5 then
			warn("[PipeService] StructuresConfig.Pipe vaha değerleri haritadaki WaterArea ile uyuşmuyor")
		end
	end
end

function PipeService:Start()
	if started then
		return
	end
	started = true
	getFolder()
	local SessionService = require(script.Parent:WaitForChild("SessionService"))
	SessionService.DesertLoaded:Connect(loadFromDesert)
	local existing = DataService:GetDesert()
	if existing then
		loadFromDesert(existing)
	end
	-- Yapı konunca / yükseltilince / yüklenince bağlantı yeniden hesaplanır
	StructureService.StructureChanged:Connect(queueRecompute)
	StructureService.StructureRemoved:Connect(queueRecompute)
end

return PipeService
