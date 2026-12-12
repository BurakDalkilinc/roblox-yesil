-- WeatherService (G41): yağmur olayı (sadece sunucu). Gün-gece tamamen istemcide, sunucu saatinden hesaplanır.
-- Durum workspace attribute'larıyla yayınlanır, geç giren oyuncu da doğru durumu ve kalan süreyi görür:
--   RainState   "Clear" | "Warning" | "Rain"
--   RainEndsAt  o fazın bitiş zamanı (workspace:GetServerTimeNow())
-- İstemci hiçbir şey başlatamaz: remote yok. Etki BoostService üzerinden gelir (kapasite ve Leaves çarpanı).
-- Bölgeler yağmurda kendiliğinden yeşillenmez (ZoneService'e dokunulmaz).
-- Test kancası: GameConfig.Debug.Enabled iken workspace attribute'ları DebugHour / DebugRain / DebugRainNow dinlenir.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))

local WeatherService = {}

local BoostService

local rainConfig = GameConfig.Weather.Rain
local state = "Clear"
local nextRainAt = 0 -- Clear iken yağmur uyarısının başlayacağı an
local random = Random.new()

local function now(): number
	return workspace:GetServerTimeNow()
end

local function rangeRandom(range: { Min: number, Max: number }): number
	return random:NextNumber(range.Min, range.Max)
end

local function setState(newState: string, endsAt: number)
	state = newState
	workspace:SetAttribute("RainEndsAt", endsAt)
	workspace:SetAttribute("RainState", newState)
	BoostService:NotifyChanged()
end

function WeatherService:IsRaining(): boolean
	return state == "Rain"
end

-- Yağmuru başlatır (warn = uyarı süresi, duration = yağmur süresi). Sadece sunucu içinden / test kancasından çağrılır.
function WeatherService:StartRain(warn: number, duration: number)
	local t = now()
	if warn > 0 then
		setState("Warning", t + warn)
		task.delay(warn, function()
			if state == "Warning" then
				setState("Rain", now() + duration)
			end
		end)
	else
		setState("Rain", t + duration)
	end
end

function WeatherService:StopRain()
	setState("Clear", 0)
	nextRainAt = now() + rangeRandom(rainConfig.Gap)
end

local function step()
	local t = now()
	if state == "Clear" then
		if rainConfig.Enabled and t >= nextRainAt then
			WeatherService:StartRain(rainConfig.WarnTime, rangeRandom(rainConfig.Duration))
		end
	elseif state == "Rain" then
		local endsAt = workspace:GetAttribute("RainEndsAt")
		if type(endsAt) == "number" and t >= endsAt then
			WeatherService:StopRain()
		end
	end
end

local function connectDebug()
	local cfg = GameConfig.DayNight
	workspace:GetAttributeChangedSignal("DebugHour"):Connect(function()
		local hour = workspace:GetAttribute("DebugHour")
		if type(hour) == "number" then
			local phase = now() % cfg.DayLength
			workspace:SetAttribute("ClockOffset", hour / 24 * cfg.DayLength - phase)
		end
	end)
	workspace:GetAttributeChangedSignal("DebugRain"):Connect(function()
		local seconds = workspace:GetAttribute("DebugRain")
		if type(seconds) ~= "number" then
			return
		end
		if seconds <= 0 then
			WeatherService:StopRain()
		else
			WeatherService:StartRain(rainConfig.WarnTime, seconds)
		end
	end)
	workspace:GetAttributeChangedSignal("DebugRainNow"):Connect(function()
		local seconds = workspace:GetAttribute("DebugRainNow")
		if type(seconds) == "number" and seconds > 0 then
			WeatherService:StartRain(0, seconds)
		end
	end)
end

function WeatherService:Init()
	BoostService = require(script.Parent:WaitForChild("BoostService"))
end

function WeatherService:Start()
	BoostService:RegisterSource("Rain", function()
		if state == "Rain" then
			return { Capacity = rainConfig.CapacityMultiplier, Leaves = rainConfig.LeavesMultiplier }
		end
		return nil
	end)

	workspace:SetAttribute("RainState", "Clear")
	workspace:SetAttribute("RainEndsAt", 0)
	workspace:SetAttribute("ClockOffset", 0)
	nextRainAt = now() + rangeRandom(rainConfig.FirstDelay)

	if GameConfig.Debug.Enabled then
		connectDebug()
	end

	task.spawn(function()
		while true do
			task.wait(1)
			local ok, err = pcall(step)
			if not ok then
				warn("[WeatherService] hata:", err)
			end
		end
	end)
end

return WeatherService
