-- Pompa işleyicisi (G18, G19): konduğu yerin çevresindeki Radius dairesini sular (ZoneService:AddAreaWater).
-- Daire birden çok bölgeye değiyorsa sadece dairenin içindeki karolar sulanır, su daireden taşmaz.
-- Her Tick: WaterPerSecond * dt suyu State.Acc'de biriktirir, tam kısmını döker, kabul edileni
-- StructureService:AwardAll ile herkese Leaves olarak verir (TotalPoured'a sayılmaz).
-- Daire dolunca (veya daire içindeki bölgeler tamamlanınca) durur: "Area complete".
-- Fıskiye aynı işleyiciyi kullanır (Sprinkler.luau bunu döndürür); fark sadece Config'teki sayılardır.
-- Model'e Working (bool) ve Status (kısa İngilizce metin) yazılır, istemci dinler.
-- G20: vahaya boruyla bağlı olmayan yapı (structure.Connected = false) su dökmez: "Not connected".

local StructureService
local ZoneService

-- Teknik: birikim üst sınırı (saniye cinsinden hız çarpanı). Tick gecikmesinde su kaybolmasın ama birikim büyümesin.
-- G24: hız 1 su/sn'nin altında olabilir (0.3), sınır en az 1 su olmalı yoksa birikim hiç dökülmez.
local ACC_CAP_SECONDS = 3

local STATUS = {
	Working = "Working",
	AreaFull = "Area complete",
	NotConnected = "Not connected", -- G20: boruyla vahaya bağlı değil
	Starting = "Starting",
}

local Pump = {}

local function setStatus(structure, working: boolean, status: string)
	local model = structure.Model
	if model:GetAttribute("Working") ~= working then
		model:SetAttribute("Working", working)
	end
	if model:GetAttribute("Status") ~= status then
		model:SetAttribute("Status", status)
	end
end

function Pump.Init(service)
	StructureService = service
	ZoneService = require(script.Parent.Parent:WaitForChild("ZoneService"))
end

function Pump.OnChanged(structure)
	structure.State.Acc = structure.State.Acc or 0
	-- Yükseltmede daire büyür: Tick 1 sn içinde yeniden dener
	setStatus(structure, false, if structure.Connected then STATUS.Starting else STATUS.NotConnected)
end

local function isHostZoneDone(structure): boolean
	local z = ZoneService:GetZoneAt(structure.Position)
	return z ~= nil and z:GetAttribute("Completed") == true
end

function Pump.Tick(structure, dt: number)
	local state = structure.State
	if state.AutoSelling then
		return
	end
	if not structure.Connected then
		state.Acc = 0
		if isHostZoneDone(structure) then
			state.AutoSelling = true
			task.defer(function()
				if not StructureService:AutoSell(structure.Id) then
					state.AutoSelling = nil
				end
			end)
			return
		end
		setStatus(structure, false, STATUS.NotConnected)
		return
	end
	local rate = structure.Stats.WaterPerSecond
	local radius = structure.Radius
	if type(rate) ~= "number" or type(radius) ~= "number" then
		return
	end
	state.Acc = math.min((state.Acc or 0) + rate * dt, math.max(rate * ACC_CAP_SECONDS, 1))
	local whole = math.floor(state.Acc)
	if whole < 1 then
		return
	end
	local accepted = ZoneService:AddAreaWater(structure.Position, radius, whole)
	if accepted > 0 then
		state.Acc -= accepted
		StructureService:AwardAll(accepted)
		setStatus(structure, true, STATUS.Working)
	else
		-- Dairede boş yer yok: üstünde durduğu bölge de tamamlandıysa otomatik sat ve sahibine iade et
		state.Acc = 0
		if isHostZoneDone(structure) then
			state.AutoSelling = true
			task.defer(function()
				if not StructureService:AutoSell(structure.Id) then
					state.AutoSelling = nil
				end
			end)
			return
		end
		setStatus(structure, false, STATUS.AreaFull)
	end
end

return Pump
