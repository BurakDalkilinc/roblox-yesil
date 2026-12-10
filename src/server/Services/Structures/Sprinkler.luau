-- Fıskiye işleyicisi (G18): tamamlanmış bölgenin ortasından, kenar paylaşan TAMAMLANMAMIŞ komşu bölgelere
-- sınırdan yavaşça su verir (yeşil alan kendi kendine yayılır).
-- Her Tick: WaterPerSecond * dt suyu tamamlanmamış komşulara eşit böler (komşu başına birikim State.Acc[ZoneId]).
-- AddAutoWater(komşu, pay, fıskiye konumu, false): origin komşunun kutusuna sıkıştırılır, su ortak sınırdan başlar.
-- Kabul edilen su AwardAll ile Leaves olur. Kendi bölgesi tamamlanmamışsa (eski kayıt) sessizce bekler.
-- Yuva Part'ına Working, Status ve Targets (çalışılan komşu bölge adları) yazılır.

local StructureService
local ZoneService
local ZonesConfig

-- Teknik: komşu başına birikim üst sınırı (saniye cinsinden hız çarpanı)
local ACC_CAP_SECONDS = 3

local Sprinkler = {}

local function setStatus(structure, working: boolean, status: string, targets: string)
	local slot = structure.Slot
	if slot:GetAttribute("Working") ~= working then
		slot:SetAttribute("Working", working)
	end
	if slot:GetAttribute("Status") ~= status then
		slot:SetAttribute("Status", status)
	end
	if slot:GetAttribute("Targets") ~= targets then
		slot:SetAttribute("Targets", targets)
	end
end

function Sprinkler.Init(service)
	StructureService = service
	ZoneService = require(script.Parent.Parent:WaitForChild("ZoneService"))
	local shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
	ZonesConfig = require(shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
end

function Sprinkler.OnChanged(structure)
	structure.State.Acc = structure.State.Acc or {}
	setStatus(structure, false, "Starting", "")
end

function Sprinkler.Tick(structure, dt: number)
	local state = structure.State
	local acc = state.Acc
	if not acc then
		acc = {}
		state.Acc = acc
	end

	local zone = structure.Zone
	if not zone or not zone.Parent or zone:GetAttribute("Completed") ~= true then
		table.clear(acc)
		setStatus(structure, false, "Complete this zone first", "")
		return
	end

	local def = ZonesConfig.ById[structure.ZoneId]
	if not def then
		table.clear(acc)
		setStatus(structure, false, "No dry neighbors", "")
		return
	end

	-- Tamamlanmamış komşular
	local dry = {}
	for _, neighborDef in ZonesConfig.GetNeighbors(def) do
		local neighbor = ZoneService:GetZoneById(neighborDef.Id)
		if neighbor and neighbor:GetAttribute("Completed") ~= true then
			table.insert(dry, { Def = neighborDef, Zone = neighbor })
		end
	end
	if #dry == 0 then
		table.clear(acc)
		setStatus(structure, false, "No dry neighbors", "")
		return
	end

	local rate = structure.Stats.WaterPerSecond
	local share = rate * dt / #dry
	local cap = rate * ACC_CAP_SECONDS
	local alive = {}
	local names = {}
	local total = 0
	for _, entry in dry do
		local id = entry.Def.Id
		alive[id] = true
		acc[id] = math.min((acc[id] or 0) + share, cap)
		local whole = math.floor(acc[id])
		if whole >= 1 then
			local accepted = ZoneService:AddAutoWater(entry.Zone, whole, structure.Position, false)
			if accepted > 0 then
				acc[id] -= accepted
				total += accepted
			else
				acc[id] = 0
			end
		end
		if entry.Zone:GetAttribute("Completed") ~= true then
			table.insert(names, entry.Def.DisplayName)
		else
			acc[id] = nil
		end
	end
	-- Artık kuru olmayan (tamamlanan) komşuların birikimi atılır
	for id in acc do
		if not alive[id] then
			acc[id] = nil
		end
	end
	if total > 0 then
		StructureService:AwardAll(total)
	end
	if #names == 0 then
		setStatus(structure, false, "No dry neighbors", "")
	else
		setStatus(structure, true, "Working", table.concat(names, ", "))
	end
end

return Sprinkler
