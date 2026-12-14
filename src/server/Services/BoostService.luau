-- BoostService (G41): kazanç ve kapasite çarpanlarının TEK yeri (sadece sunucu).
-- Kaynaklar RegisterSource ile kaydolur: fn(player) -> { Capacity: number?, Leaves: number?, Speed: number? }? (nil = etkisiz).
-- Kaynaklar: yağmur ve kum fırtınası (WeatherService), Robux paketi "GamePass" (G46, MonetizationService: sahip olunan en yüksek pass).
-- G42: Speed = yürüyüş/binek hızı çarpanı (fırtınada < 1), WaterService:ApplyWalkSpeed uygular.
--
-- Birleşme kuralı:
--   * Kaynaklar birbirleriyle ÇARPILIR (yağmur 2x x paket 4x = 8x). Bir kaynak kendi içinde (paket kademeleri) en yükseğini seçer.
--   * Leaves: AwardLeaves kaynak çarpımını LeafBonus geliştirmesiyle de çarpar (DataService).
--   * Kapasite: kaynak çarpımı GameConfig.Boost.MaxCapacityBoost ile sınırlanır; Carry geliştirmesi bu sınırın dışındadır.
-- Çarpan değişince Changed ateşlenir (WaterService kapasiteyi yeniler).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

local BoostService = {}
BoostService.Changed = Signal.new() -- () çarpanlar değişti

local sources: { [string]: (Player) -> { Capacity: number?, Leaves: number?, Speed: number?, FillSpeed: number? }? } = {}

function BoostService:RegisterSource(name: string, fn: (Player) -> { Capacity: number?, Leaves: number?, Speed: number?, FillSpeed: number? }?)
	sources[name] = fn
end

-- Çarpanlar değişti, dinleyiciler yenilesin.
function BoostService:NotifyChanged()
	BoostService.Changed:Fire()
end

local function product(player: Player, key: string): number
	local total = 1
	for _, fn in sources do
		local ok, result = pcall(fn, player)
		if ok and result then
			local value = result[key]
			if type(value) == "number" and value > 0 and value == value then
				total *= value
			end
		end
	end
	return total
end

function BoostService:GetLeavesMultiplier(player: Player): number
	return product(player, "Leaves")
end

function BoostService:GetSpeedMultiplier(player: Player): number
	return product(player, "Speed")
end

function BoostService:GetFillSpeedMultiplier(player: Player): number
	return product(player, "FillSpeed")
end

function BoostService:GetCapacityMultiplier(player: Player): number
	return math.min(product(player, "Capacity"), GameConfig.Boost.MaxCapacityBoost)
end

return BoostService
