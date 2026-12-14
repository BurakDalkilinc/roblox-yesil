-- WeatherService (G41, G42): yağmur ve kum fırtınası olayları (sadece sunucu). Gün-gece tamamen istemcide,
-- sunucu saatinden hesaplanır.
-- Durum workspace attribute'larıyla yayınlanır, geç giren oyuncu da doğru durumu ve kalan süreyi görür:
--   RainState   "Clear" | "Warning" | "Rain"
--   RainEndsAt  o fazın bitiş zamanı (workspace:GetServerTimeNow())
--   StormState  "Clear" | "Warning" | "Storm"   (G42)
--   StormEndsAt o fazın bitiş zamanı            (G42)
-- İstemci hiçbir şey başlatamaz: remote yok. Etki BoostService üzerinden gelir (kapasite, Leaves, hız).
-- Yağmur ve fırtına aynı anda olmaz: biri uyarıda ya da sürerken öbürünün zamanı gelirse ertelenir.
-- Bölgeler yağmurda kendiliğinden yeşillenmez. Fırtına bitmemiş bölgelerin yeşilini kenardan biraz geri alır
-- (ZoneService:ErodeEdges, payı fırtına başında sabitlenir, fırtına boyunca küçük adımlarla).
-- Test kancası: GameConfig.Debug.Enabled iken workspace attribute'ları DebugHour / DebugRain / DebugRainNow /
-- DebugStorm / DebugStormNow dinlenir.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))

local WeatherService = {}
-- Ölçüm (G42): son aşınma adımının süresi ve fırtınada alınan toplam su.
WeatherService.Stats = { ErodeMs = 0, ErodeMaxMs = 0, ErodedWater = 0, ErodedZones = 0 }

local BoostService
local ZoneService

local rainConfig = GameConfig.Weather.Rain
local stormConfig = GameConfig.Weather.Storm
local state = "Clear"
local stormState = "Clear"
local nextRainAt = 0 -- Clear iken yağmur uyarısının başlayacağı an
local nextStormAt = 0 -- Clear iken fırtına uyarısının başlayacağı an
local random = Random.new()

-- Fırtınanın aşınma planı: fırtına başında bitmemiş ve ilerlemesi olan bölgeler, bölge başına sabit pay.
type ErodePlan = { Zone: Model, Budget: number, Taken: number }
local erosion: { ErodePlan } = {}
local stormStart, stormLength = 0, 1
local nextErodeAt = 0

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

local function setStormState(newState: string, endsAt: number)
	stormState = newState
	workspace:SetAttribute("StormEndsAt", endsAt)
	workspace:SetAttribute("StormState", newState)
	BoostService:NotifyChanged()
end

function WeatherService:IsRaining(): boolean
	return state == "Rain"
end

function WeatherService:IsStorming(): boolean
	return stormState == "Storm"
end

-- Yağmuru başlatır (warn = uyarı süresi, duration = yağmur süresi). Sadece sunucu içinden / test kancasından çağrılır.
-- Fırtına sürüyorsa başlamaz.
function WeatherService:StartRain(warn: number, duration: number): boolean
	if stormState ~= "Clear" then
		return false
	end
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
	return true
end

function WeatherService:StopRain()
	setState("Clear", 0)
	nextRainAt = now() + rangeRandom(rainConfig.Gap)
end

-- Aşınma ---------------------------------------------------------------------

-- Fırtına başında: bitmemiş, Progress >= MinProgress bölgelere pay = min(floor(Progress x MaxFraction), MaxWater).
local function planErosion()
	table.clear(erosion)
	local cfg = stormConfig.Erosion
	if not cfg.Enabled then
		return
	end
	for _, def in ZonesConfig.List do
		local zone = ZoneService:GetZoneById(def.Id)
		if zone and zone:GetAttribute("Completed") ~= true then
			local progress = zone:GetAttribute("Progress")
			if type(progress) == "number" and progress >= cfg.MinProgress then
				local budget = math.min(math.floor(progress * cfg.MaxFraction + 1e-9), cfg.MaxWater)
				if budget > 0 then
					table.insert(erosion, { Zone = zone, Budget = budget, Taken = 0 })
				end
			end
		end
	end
end

-- Pay, fırtınanın geçen süresiyle orantılı alınır: adım başına floor(pay x oran) - alınan (tam sayı).
-- final = true: fırtına bitti, kalan pay alınır.
local function erodeStep(final: boolean)
	if #erosion == 0 then
		return
	end
	local t0 = os.clock()
	local chunkStart = t0
	local perFrame = stormConfig.Erosion.ZonesPerFrame
	local done = 0
	local ratio = if final then 1 else math.clamp((now() - stormStart) / stormLength, 0, 1)
	for _, plan in table.clone(erosion) do
		local due = math.floor(plan.Budget * ratio + 1e-6)
		local take = due - plan.Taken
		if take > 0 then
			-- G44b: çok bölgede tek kare uzamasın, iş karelere bölünür (bölge sayısı 112)
			if done > 0 and done % perFrame == 0 then
				WeatherService.Stats.ErodeMaxMs = math.max(WeatherService.Stats.ErodeMaxMs, (os.clock() - chunkStart) * 1000)
				RunService.Heartbeat:Wait()
				chunkStart = os.clock()
			end
			done += 1
			plan.Taken = due -- alınamasa da (bölge bitti, su yok) pay tükenir: sınır aşılmaz
			if plan.Zone.Parent and plan.Zone:GetAttribute("Completed") ~= true then
				local got = ZoneService:ErodeEdges(plan.Zone, take)
				if got > 0 then
					WeatherService.Stats.ErodedWater += got
				end
			end
		end
	end
	WeatherService.Stats.ErodeMs = (os.clock() - t0) * 1000 -- karelere bölünmüş adımın toplam süresi (bekleme dahil)
	WeatherService.Stats.ErodeMaxMs = math.max(WeatherService.Stats.ErodeMaxMs, (os.clock() - chunkStart) * 1000) -- en uzun kare parçası
end

-- Fırtına ---------------------------------------------------------------------

local function beginStorm(duration: number)
	stormStart = now()
	stormLength = math.max(duration, 1)
	WeatherService.Stats.ErodedWater = 0
	planErosion()
	WeatherService.Stats.ErodedZones = #erosion
	nextErodeAt = stormStart + stormConfig.Erosion.StepInterval
	setStormState("Storm", stormStart + duration)
end

-- Fırtınayı başlatır. Yağmur uyarıda ya da sürüyorsa başlamaz.
function WeatherService:StartStorm(warn: number, duration: number): boolean
	if state ~= "Clear" or stormState ~= "Clear" then
		return false
	end
	if warn > 0 then
		setStormState("Warning", now() + warn)
		task.delay(warn, function()
			if stormState == "Warning" then
				beginStorm(duration)
			end
		end)
	else
		beginStorm(duration)
	end
	return true
end

function WeatherService:StopStorm()
	if stormState == "Storm" then
		erodeStep(true)
	end
	table.clear(erosion)
	setStormState("Clear", 0)
	nextStormAt = now() + rangeRandom(stormConfig.Gap)
	-- Yağmur fırtınanın hemen ardından gelmesin
	nextRainAt = math.max(nextRainAt, now() + stormConfig.ClashDelay)
end

local function step()
	local t = now()
	-- Yağmur
	if state == "Clear" then
		if rainConfig.Enabled and t >= nextRainAt then
			if stormState == "Clear" then
				WeatherService:StartRain(rainConfig.WarnTime, rangeRandom(rainConfig.Duration))
			else
				nextRainAt = t + stormConfig.ClashDelay
			end
		end
	elseif state == "Rain" then
		local endsAt = workspace:GetAttribute("RainEndsAt")
		if type(endsAt) == "number" and t >= endsAt then
			WeatherService:StopRain()
			nextStormAt = math.max(nextStormAt, now() + stormConfig.ClashDelay)
		end
	end
	-- Fırtına
	if stormState == "Clear" then
		if stormConfig.Enabled and t >= nextStormAt then
			if state == "Clear" then
				WeatherService:StartStorm(stormConfig.WarnTime, rangeRandom(stormConfig.Duration))
			else
				nextStormAt = t + stormConfig.ClashDelay
			end
		end
	elseif stormState == "Storm" then
		local endsAt = workspace:GetAttribute("StormEndsAt")
		if type(endsAt) == "number" and t >= endsAt then
			WeatherService:StopStorm()
		elseif t >= nextErodeAt then
			nextErodeAt = t + stormConfig.Erosion.StepInterval
			erodeStep(false)
		end
	end
end

-- Saat ayarlar (0..24); tüm oyuncular ClockOffset üzerinden aynı saati görür.
function WeatherService:SetTimeOfDay(hour: number): boolean
	if type(hour) ~= "number" or hour ~= hour or hour == math.huge or hour == -math.huge then
		return false
	end
	local clamped = math.clamp(hour, 0, 24)
	local cfg = GameConfig.DayNight
	local phase = (now() + cfg.StartHourShift / 24 * cfg.DayLength) % cfg.DayLength
	workspace:SetAttribute("ClockOffset", clamped / 24 * cfg.DayLength - phase)
	return true
end

local function connectDebug()
	workspace:GetAttributeChangedSignal("DebugHour"):Connect(function()
		local hour = workspace:GetAttribute("DebugHour")
		if type(hour) == "number" then
			WeatherService:SetTimeOfDay(hour)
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
	workspace:GetAttributeChangedSignal("DebugStorm"):Connect(function()
		local seconds = workspace:GetAttribute("DebugStorm")
		if type(seconds) ~= "number" then
			return
		end
		if seconds <= 0 then
			WeatherService:StopStorm()
		else
			WeatherService:StartStorm(stormConfig.WarnTime, seconds)
		end
	end)
	workspace:GetAttributeChangedSignal("DebugStormNow"):Connect(function()
		local seconds = workspace:GetAttribute("DebugStormNow")
		if type(seconds) == "number" and seconds > 0 then
			WeatherService:StartStorm(0, seconds)
		end
	end)
end

function WeatherService:Init()
	BoostService = require(script.Parent:WaitForChild("BoostService"))
	ZoneService = require(script.Parent:WaitForChild("ZoneService"))
end

function WeatherService:Start()
	BoostService:RegisterSource("Rain", function()
		if state == "Rain" then
			return {
				Capacity = rainConfig.CapacityMultiplier,
				Leaves = rainConfig.LeavesMultiplier,
				FillSpeed = rainConfig.FillSpeedMultiplier,
			}
		end
		return nil
	end)
	BoostService:RegisterSource("Storm", function()
		if stormState == "Storm" then
			return { Speed = stormConfig.SpeedMultiplier }
		end
		return nil
	end)

	workspace:SetAttribute("RainState", "Clear")
	workspace:SetAttribute("RainEndsAt", 0)
	workspace:SetAttribute("StormState", "Clear")
	workspace:SetAttribute("StormEndsAt", 0)
	workspace:SetAttribute("ClockOffset", 0)
	nextRainAt = now() + rangeRandom(rainConfig.FirstDelay)
	nextStormAt = now() + rangeRandom(stormConfig.FirstDelay)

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
