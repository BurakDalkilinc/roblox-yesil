-- Kanal işleyicisi (G21): boruya bağlı dolum havuzu. Su dökmez, AwardAll yok.
-- Dolumu WaterService yapar (bağlı kanalların FillArea'sı, hız × (1 + FillBonus)). Burası sadece durumu yazar:
--   bağlı:      Working = true,  Status = "Ready", su yüzeyi görünür
--   bağlı değil: Working = false, Status = "Not connected", su yüzeyi gizli (kuru havuz)

local WATER_VISIBLE = 0.2 -- bağlıyken su yüzeyinin saydamlığı (modeldeki ile aynı)

local Canal = {}

local function apply(structure)
	local model = structure.Model
	local connected = structure.Connected == true
	if model:GetAttribute("Working") ~= connected then
		model:SetAttribute("Working", connected)
	end
	local status = if connected then "Ready" else "Not connected"
	if model:GetAttribute("Status") ~= status then
		model:SetAttribute("Status", status)
	end
	local visual = model:FindFirstChild("Visual")
	local water = visual and visual:FindFirstChild("Water")
	if water and water:IsA("BasePart") then
		local want = if connected then WATER_VISIBLE else 1
		if water.Transparency ~= want then
			water.Transparency = want
		end
	end
end

function Canal.OnChanged(structure)
	apply(structure)
end

function Canal.Tick(structure, _dt: number)
	apply(structure)
end

return Canal
