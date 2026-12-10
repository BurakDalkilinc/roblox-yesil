-- Pompa işleyicisi (G18): kurulduğu bölgeyi kendi sular, yarıçapsız (su yapıdan dışa doğru yayılır).
-- Her Tick: WaterPerSecond * dt suyu State.Acc'de biriktirir, tam kısmını ZoneService:AddAutoWater ile döker,
-- kabul edileni StructureService:AwardAll ile herkese Leaves olarak verir (TotalPoured'a sayılmaz).
-- Bölge tamamlanınca durur. Yuva Part'ına Working (bool) ve Status (kısa İngilizce metin) yazılır, istemci dinler.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StructureService
local ZoneService

-- Teknik: birikim üst sınırı (saniye cinsinden hız çarpanı). Tick gecikmesinde su kaybolmasın ama birikim büyümesin.
local ACC_CAP_SECONDS = 3

local Pump = {}

local function setStatus(structure, working: boolean, status: string)
	local slot = structure.Slot
	if slot:GetAttribute("Working") ~= working then
		slot:SetAttribute("Working", working)
	end
	if slot:GetAttribute("Status") ~= status then
		slot:SetAttribute("Status", status)
	end
end

function Pump.Init(service)
	StructureService = service
	ZoneService = require(script.Parent.Parent:WaitForChild("ZoneService"))
end

function Pump.OnChanged(structure)
	structure.State.Acc = structure.State.Acc or 0
	-- Bölge durumuna göre ilk durum; Tick 1 sn içinde düzeltir
	local zone = structure.Zone
	if zone and zone:GetAttribute("Completed") == true then
		setStatus(structure, false, "Zone complete")
	else
		setStatus(structure, false, "Starting")
	end
end

function Pump.Tick(structure, dt: number)
	local state = structure.State
	local zone = structure.Zone
	if not zone or not zone.Parent then
		state.Acc = 0
		setStatus(structure, false, "No zone")
		return
	end
	if zone:GetAttribute("Completed") == true then
		state.Acc = 0 -- bitmiş bölgede biriktirme
		setStatus(structure, false, "Zone complete")
		return
	end

	local rate = structure.Stats.WaterPerSecond
	state.Acc = math.min((state.Acc or 0) + rate * dt, rate * ACC_CAP_SECONDS)
	local whole = math.floor(state.Acc)
	if whole < 1 then
		setStatus(structure, true, "Working")
		return
	end
	local accepted, reason = ZoneService:AddAutoWater(zone, whole, structure.Position, false)
	if accepted > 0 then
		state.Acc -= accepted
		StructureService:AwardAll(accepted)
		if zone:GetAttribute("Completed") == true then
			state.Acc = 0
			setStatus(structure, false, "Zone complete")
		else
			setStatus(structure, true, "Working")
		end
	elseif reason == "ZoneComplete" then
		state.Acc = 0
		setStatus(structure, false, "Zone complete")
	else
		-- Beklenmedik ret: biriktirmeyi sıfırla (sınırsız büyümesin), döngüyü bozma
		state.Acc = 0
		setStatus(structure, false, "Waiting")
	end
end

return Pump
