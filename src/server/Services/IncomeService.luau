-- IncomeService (G22): pasif gelir. Tamamlanmış her bölge saniyede ZonesConfig'teki Income kadar
-- Leaves üretir ve bu o an çöldeki herkese gider (StructureService:AwardAll, her oyuncunun kendi Leaf Bonus'u).
-- Çevrimdışı kazanç yok: sadece sunucu açıkken akar. Salt okunur çölde de akar (oyuncu verisi kendi kaydında).
-- Yayın: workspace attribute'u "IncomePerSecond" (toplam, Leaf Bonus'suz). Pompa/fıskiye suyundan gelen Leaves dahil değil.
-- Kesirli Income desteklenir: kesir State'te birikir, AwardAll'a tam sayı gider.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))

local IncomeService = {}

local StructureService
local ZoneService

local acc = 0 -- henüz verilmemiş kesirli gelir

-- Tamamlanmış bölgelerin Income toplamı (saniyede).
function IncomeService:GetTotal(): number
	local map = workspace:FindFirstChild("Map")
	local zones = map and map:FindFirstChild("Zones")
	if not zones then
		return 0
	end
	local total = 0
	for _, zone in zones:GetChildren() do
		if zone:GetAttribute("Completed") == true then
			local def = ZonesConfig.ById[zone:GetAttribute("ZoneId") :: number]
			if def then
				total += def.Income
			end
		end
	end
	return total
end

local function step(dt: number)
	local total = IncomeService:GetTotal()
	if workspace:GetAttribute("IncomePerSecond") ~= total then
		workspace:SetAttribute("IncomePerSecond", total)
	end
	if total <= 0 then
		acc = 0
		return
	end
	acc += total * dt
	local whole = math.floor(acc)
	if whole >= 1 then
		acc -= whole
		StructureService:AwardAll(whole)
	end
end

function IncomeService:Init()
	StructureService = require(script.Parent:WaitForChild("StructureService"))
	ZoneService = require(script.Parent:WaitForChild("ZoneService"))
end

function IncomeService:Start()
	workspace:SetAttribute("IncomePerSecond", 0)
	-- Bölge tamamlanınca yayın hemen güncellensin (gelir de bir sonraki adımda başlar)
	ZoneService.ZoneCompleted:Connect(function()
		workspace:SetAttribute("IncomePerSecond", IncomeService:GetTotal())
	end)
	task.spawn(function()
		local last = os.clock()
		while true do
			task.wait(GameConfig.IncomeInterval)
			local now = os.clock()
			local dt = math.min(now - last, 5) -- uzun duraksamada birikmiş gelir verilmez
			last = now
			if #Players:GetPlayers() > 0 then
				local ok, err = pcall(step, dt)
				if not ok then
					warn("[IncomeService] hata:", err)
				end
			end
		end
	end)
end

return IncomeService
