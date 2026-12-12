-- Su kulesi işleyicisi (G44, PLAN 11.5). Boruyla vahaya bağlıyken Stats.FillRate su/sn dolar, en çok Stats.Capacity.
-- Su sunucuda structure.State.Water'da durur ve çöl kaydında yapının kaydına Water alanı olarak yazılır
-- (desert.Structures[Id].Water; eski kayıtta yoksa 0, Version değişmez). Çevrimdışı dolum yok: sadece Tick doldurur.
-- Oyuncu kabını WaterService.fillStep'te kuleden doldurur (WaterTower.Take). Hortum kuleye takılmaz.
-- Model'e yazılanlar: Water (tam sayıya yuvarlanmış), Capacity, Working, Status
--   "Not connected" | "Filling" | "Full" | "Empty" (bağlı ama henüz 1 su yok)
-- Görünüş: depodaki su yüzeyi ve önündeki gösterge doluluğa göre (StructureModels.SetTowerLevel).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local StructureModels = require(Shared:WaitForChild("Util"):WaitForChild("StructureModels"))

local DataService

local LEVEL_STEP = 0.01 -- görünüm bu kadar doluluk değişince güncellenir (ağ)

local WaterTower = {}

local function capacityOf(structure): number
	local cap = structure.Stats and structure.Stats.Capacity
	return if type(cap) == "number" and cap > 0 then cap else 0
end

local function record(structure)
	local desert = DataService and DataService:GetDesert()
	local r = desert and desert.Structures[structure.Id]
	return if type(r) == "table" then r else nil
end

-- Kayda yazar (en çok TowerSaveInterval'da bir, force ile hemen). Kayıt tam sayıya yuvarlanmaz (kesir korunur).
local function persist(structure, force: boolean?)
	local state = structure.State
	local now = os.clock()
	if not force and now - (state.SavedAt or 0) < StructuresConfig.TowerSaveInterval then
		return
	end
	local r = record(structure)
	if r and r.Water ~= state.Water then
		r.Water = state.Water
		DataService:MarkDesertDirty()
	end
	state.SavedAt = now
end

local function apply(structure)
	local model = structure.Model
	local state = structure.State
	local cap = capacityOf(structure)
	local water = state.Water or 0
	local shown = math.floor(water + 1e-6)
	if model:GetAttribute("Water") ~= shown then
		model:SetAttribute("Water", shown)
	end
	if model:GetAttribute("Capacity") ~= cap then
		model:SetAttribute("Capacity", cap)
	end
	local status
	if not structure.Connected then
		status = "Not connected"
	elseif water >= cap - 1e-6 then
		status = "Full"
	elseif shown < 1 then
		status = "Empty"
	else
		status = "Filling"
	end
	local working = structure.Connected == true and status ~= "Full"
	if model:GetAttribute("Working") ~= working then
		model:SetAttribute("Working", working)
	end
	if model:GetAttribute("Status") ~= status then
		model:SetAttribute("Status", status)
	end
	local frac = if cap > 0 then water / cap else 0
	if state.ShownFrac == nil or math.abs(frac - state.ShownFrac) >= LEVEL_STEP or (frac <= 0) ~= (state.ShownFrac <= 0) then
		local visual = model:FindFirstChild("Visual")
		if visual then
			StructureModels.SetTowerLevel(visual, frac)
			state.ShownFrac = frac
		end
	end
end

function WaterTower.Init(_service)
	DataService = require(script.Parent.Parent:WaitForChild("DataService"))
end

-- Konunca, yükseltilince (görünüm yeniden kuruldu) ve kayıttan yüklenince.
function WaterTower.OnChanged(structure)
	local state = structure.State
	if state.Water == nil then
		local r = record(structure)
		local saved = r and r.Water
		state.Water = if StructuresConfig.IsFinite(saved) and saved > 0 then saved else 0
	end
	state.Water = math.clamp(state.Water, 0, capacityOf(structure))
	state.ShownFrac = nil -- görünüm yeniden kurulmuş olabilir
	apply(structure)
end

function WaterTower.Tick(structure, dt: number)
	local state = structure.State
	state.Water = state.Water or 0
	local cap = capacityOf(structure)
	if structure.Connected and state.Water < cap then
		local rate = structure.Stats.FillRate
		if type(rate) == "number" and rate > 0 then
			state.Water = math.min(cap, state.Water + rate * math.min(dt, StructuresConfig.TickInterval * 3))
			persist(structure)
		end
	end
	apply(structure)
end

-- Kuleden en çok amount su alır (WaterService çağırır). Dönüş: alınan su (kesirli olabilir).
function WaterTower.Take(structure, amount: number): number
	if type(amount) ~= "number" or amount ~= amount or amount <= 0 then
		return 0
	end
	local state = structure.State
	local have = state.Water or 0
	local taken = math.min(have, amount)
	if taken <= 0 then
		return 0
	end
	state.Water = have - taken
	persist(structure)
	apply(structure)
	return taken
end

-- Kayıt anında (autosave / kapanış) güncel suyu yazdırmak için.
function WaterTower.Flush(structure)
	persist(structure, true)
end

return WaterTower
