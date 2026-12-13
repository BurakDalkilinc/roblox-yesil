-- WeatherController (G41, istemci): gün-gece döngüsü ve yağmur görselleri. Sadece görsel, oyun kuralına dokunmaz.
--   * Saat: workspace:GetServerTimeNow() (+ test için ClockOffset) -> herkeste aynı saat. Lighting 0.15 sn'de bir güncellenir.
--   * Gündüz değerleri Start'ta Studio'daki G33 ışığından okunur, gece değerleri GameConfig.DayNight.Night'tadır.
--   * Gece ışıkları: haritadaki "OasisLantern" etiketli fenerler ClockTime ile yumuşak yanıp söner; yoksa yedek direkler + kamp ateşi.
--   * Yağmur: sunucu workspace attribute'ları (RainState, RainEndsAt). Parçacık kameranın üstünde tek yayıcı, ses AudioController.SetRain.
--   * HUD: StarterGui/HUD/LeavesCounter/RainBadge (Title, Multiplier, Time).
--   * G42 kum fırtınası: StormState / StormEndsAt. Sis yaklaşır ve kum rengine döner, kameranın çevresinde rüzgâr
--     yönünde savrulan kum ve toz bulutu (tek parça, iki yayıcı, telefonda az), uğultu (AudioController.SetStorm),
--     HUD: LeavesCounter/StormBadge (Title, Time). WindController sertliği StormLevel'dan okur.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))

local dn = GameConfig.DayNight
local lanternCfg = dn.Lanterns
local rainCfg = GameConfig.Weather.Rain
local stormCfg = GameConfig.Weather.Storm

local RAIN_GRAY = Color3.fromRGB(70, 76, 88)
local BLACK = Color3.new(0, 0, 0)
local GOLDEN_ANGLE = 2.39996323

local WeatherController = {}
WeatherController.StormLevel = 0 -- 0..1, yumuşatılmış (WindController okur)
WeatherController.RainLevel = 0 -- 0..1 (G43 AnimalController okur)
WeatherController.NightLevel = 0 -- 0 gündüz, 1 gece (G43)

local player = Players.LocalPlayer
local HUDController
local AudioController

local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

-- Gündüz taban değerleri (Start'ta Studio'dan okunur) ve sıcak gündüz hedefleri
local base = {}
local dayTarget = {}
local atmosphere: Atmosphere?
local colorCorrection: ColorCorrectionEffect?
local sunRays: SunRaysEffect?
local bloom: BloomEffect?
local clouds: Clouds?

local rainLevel = 0 -- 0..1, yumuşatılmış
local lastRainState = nil
local lightsOn = false

-- Gece ışıkları (eski yordamsal direkler yalnızca haritada "OasisLantern" yoksa kurulur)
local lamps: { { Light: PointLight, Lantern: BasePart, Brightness: number } } = {}
local legacyLampsFolder: Folder? = nil
local fire: { Light: PointLight, Emitters: { ParticleEmitter }, Logs: { BasePart } }? = nil
local fireflyEmitters: { { Part: Part, Emitter: ParticleEmitter } } = {}
local oasisCenter = Vector3.zero
local nightFactor = 0

-- Haritadaki "OasisLantern" etiketli fenerler (vaha direkleri + mağaza fenerleri)
type OasisLanternEntry = {
	Instance: Instance,
	Light: PointLight,
	Bulb: BasePart?,
	BaseBrightness: number,
	Phase: number,
	Lit: boolean,
	Neon: boolean,
}
local oasisLanterns: { OasisLanternEntry } = {}
local lanternIndex: { [Instance]: number } = {}
local pendingLanternConns: { [Instance]: RBXScriptConnection } = {}
local lanternPhaseSeq = 0
local currentLanternGlow = 0
local elapsedTime = 0

local rainPart: Part? = nil
local rainEmitter: ParticleEmitter? = nil

-- G42: kum fırtınası
local stormLevel = 0
local lastStormState = nil
local stormPart: Part? = nil
local sandEmitter: ParticleEmitter? = nil
local dustEmitter: ParticleEmitter? = nil
local windDir = Vector3.new(stormCfg.WindDirection.X, 0, stormCfg.WindDirection.Z).Unit

local badge: Frame? = nil
local stormBadge: Frame? = nil

local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function currentHour(): number
	local offset = workspace:GetAttribute("ClockOffset")
	local t = workspace:GetServerTimeNow() + (if type(offset) == "number" then offset else 0) + dn.StartHourShift / 24 * dn.DayLength
	return (t % dn.DayLength) / dn.DayLength * 24
end

-- ===== Taban ve ışık =====

local function readBase()
	base.Brightness = Lighting.Brightness
	base.Ambient = Lighting.Ambient
	base.OutdoorAmbient = Lighting.OutdoorAmbient
	base.ColorShiftTop = Lighting.ColorShift_Top
	base.Exposure = Lighting.ExposureCompensation
	base.Specular = Lighting.EnvironmentSpecularScale
	atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	colorCorrection = Lighting:FindFirstChildOfClass("ColorCorrectionEffect")
	sunRays = Lighting:FindFirstChildOfClass("SunRaysEffect")
	bloom = Lighting:FindFirstChildOfClass("BloomEffect")
	clouds = workspace.Terrain:FindFirstChildOfClass("Clouds")
	if atmosphere then
		base.AtmColor, base.AtmDecay = atmosphere.Color, atmosphere.Decay
		base.AtmDensity, base.AtmHaze, base.AtmGlare = atmosphere.Density, atmosphere.Haze, atmosphere.Glare
	end
	if colorCorrection then
		base.Sat, base.Con, base.CCBright, base.Tint = colorCorrection.Saturation, colorCorrection.Contrast, colorCorrection.Brightness, colorCorrection.TintColor
	end
	if sunRays then
		base.Rays = sunRays.Intensity
	end
	if bloom then
		base.Bloom = bloom.Intensity
	end
	if clouds then
		base.CloudCover, base.CloudDensity, base.CloudColor = clouds.Cover, clouds.Density, clouds.Color
	end

	-- Gündüz sıcak çöl cilası: Studio tabanını Day hedefleriyle bir kez harmanla
	local day = dn.Day
	local mix = day.WarmthMix
	dayTarget.Ambient = base.Ambient:Lerp(day.Ambient, mix)
	dayTarget.OutdoorAmbient = base.OutdoorAmbient:Lerp(day.OutdoorAmbient, mix)
	dayTarget.ColorShiftTop = base.ColorShiftTop:Lerp(day.ColorShiftTop, mix)
	dayTarget.ColorShiftBottom = day.ColorShiftBottom
	if atmosphere then
		dayTarget.AtmColor = base.AtmColor:Lerp(day.AtmosphereColor, mix)
		dayTarget.AtmDecay = base.AtmDecay:Lerp(day.AtmosphereDecay, mix)
		dayTarget.AtmGlare = lerp(base.AtmGlare, day.AtmosphereGlare, mix)
	end
	if colorCorrection then
		dayTarget.Tint = base.Tint:Lerp(day.TintColor, mix)
	end
	if sunRays then
		sunRays.Spread = day.SunRaysSpread
	end
end

-- Güneş yüksekliği (-1..1) ve gündüz oranı (0 gece, 1 gündüz)
local function sunState(hour: number): (number, number)
	local height = math.sin(math.pi * (hour - 6) / 12)
	local d = smooth((height - dn.NightFrom) / (dn.DayFrom - dn.NightFrom))
	return height, d
end

local function applyLighting(hour: number)
	local D = dn.Day
	local N = dn.Night
	local height, d = sunState(hour)
	local night = 1 - d
	nightFactor = night
	-- Sabah (hour < 12) gül-altın şafak, akşam (hour >= 12) sıcak kayısı-kehribar günbatımı
	local horizonCfg = if hour < 12 and dn.Dawn then dn.Dawn else dn.Dusk
	local dusk = math.clamp(1 - math.abs(height) / dn.DuskWidth, 0, 1) * horizonCfg.Amount
	local r = rainLevel

	Lighting.ClockTime = hour
	Lighting.Brightness = lerp(N.Brightness, base.Brightness, d) * (1 - rainCfg.Darken * r)
	Lighting.Ambient = N.Ambient:Lerp(dayTarget.Ambient, d):Lerp(RAIN_GRAY, 0.25 * r)
	Lighting.OutdoorAmbient = N.OutdoorAmbient:Lerp(dayTarget.OutdoorAmbient, d):Lerp(RAIN_GRAY, 0.3 * r)
	Lighting.ColorShift_Top = N.ColorShiftTop:Lerp(dayTarget.ColorShiftTop, d):Lerp(horizonCfg.ColorShiftTop, dusk):Lerp(RAIN_GRAY, 0.35 * r)
	Lighting.ColorShift_Bottom = N.ColorShiftBottom:Lerp(dayTarget.ColorShiftBottom, d):Lerp(horizonCfg.ColorShiftBottom, dusk):Lerp(RAIN_GRAY, 0.35 * r)
	Lighting.ExposureCompensation = lerp(N.ExposureCompensation, base.Exposure, d)
	Lighting.EnvironmentSpecularScale = base.Specular + rainCfg.SpecularAdd * r

	if atmosphere then
		local color = N.AtmosphereColor:Lerp(dayTarget.AtmColor, d):Lerp(horizonCfg.AtmosphereColor, dusk):Lerp(rainCfg.CloudColor, 0.55 * r)
		atmosphere.Color = color
		atmosphere.Decay = N.AtmosphereDecay:Lerp(dayTarget.AtmDecay, d):Lerp(horizonCfg.AtmosphereDecay, dusk):Lerp(RAIN_GRAY, 0.5 * r)
		atmosphere.Density = lerp(N.AtmosphereDensity, base.AtmDensity, d) + rainCfg.DensityAdd * r
		atmosphere.Haze = lerp(N.AtmosphereHaze, base.AtmHaze, d) + rainCfg.HazeAdd * r
		atmosphere.Glare = lerp(N.AtmosphereGlare, dayTarget.AtmGlare, d) * (1 - r)
	end
	if colorCorrection then
		colorCorrection.Saturation = lerp(N.Saturation, base.Sat, d) - rainCfg.SaturationDrop * r
		colorCorrection.Contrast = lerp(N.Contrast, base.Con, d)
		colorCorrection.Brightness = lerp(N.Brightness_CC, base.CCBright, d)
		colorCorrection.TintColor = N.TintColor:Lerp(dayTarget.Tint, d):Lerp(horizonCfg.TintColor, dusk):Lerp(rainCfg.TintColor, 0.6 * r)
	end
	if sunRays then
		local sunAbove = smooth((height + D.SunRaysHorizonPad) / D.SunRaysFadeWidth)
		local golden = math.clamp(1 - math.abs(height - D.GoldenPeakHeight) / D.GoldenWidth, 0, 1)
		local targetRays = lerp(D.SunRaysIntensity, horizonCfg.SunRaysIntensity, golden)
		sunRays.Intensity = targetRays * sunAbove * (1 - r)
	end
	if bloom then
		local bloomVal = lerp(lerp(N.BloomIntensity, base.Bloom, d), horizonCfg.BloomIntensity, dusk)
		bloom.Intensity = bloomVal * (1 - rainCfg.BloomDrop * r)
	end
	if clouds then
		clouds.Cover = lerp(lerp(N.CloudCover, base.CloudCover, d), rainCfg.CloudCover, r)
		clouds.Density = lerp(base.CloudDensity, rainCfg.CloudDensity, r)
		clouds.Color = N.CloudColor:Lerp(base.CloudColor, d):Lerp(horizonCfg.CloudColor, dusk * 0.85):Lerp(rainCfg.CloudColor, r)
	end

	-- G42: kum fırtınası, yağmur ve gecenin üstüne eklenir (ikisi aynı anda olmaz). Gece kum rengi koyulaşır.
	local s = stormLevel
	if s > 0.001 then
		local sand = stormCfg.SandColor
		local sandLit = BLACK:Lerp(sand, lerp(0.3, 1, d))
		Lighting.Brightness *= 1 - stormCfg.Darken * s
		Lighting.OutdoorAmbient = Lighting.OutdoorAmbient:Lerp(sandLit, 0.3 * s)
		if atmosphere then
			atmosphere.Color = atmosphere.Color:Lerp(sandLit, 0.85 * s)
			atmosphere.Decay = atmosphere.Decay:Lerp(sandLit, 0.75 * s)
			atmosphere.Density += stormCfg.DensityAdd * s
			atmosphere.Haze += stormCfg.HazeAdd * s
			atmosphere.Glare *= 1 - s
		end
		if colorCorrection then
			colorCorrection.Saturation -= stormCfg.SaturationDrop * s
			colorCorrection.TintColor = colorCorrection.TintColor:Lerp(stormCfg.TintColor, 0.6 * s)
		end
		if sunRays then
			sunRays.Intensity *= 1 - s
		end
		if bloom then
			bloom.Intensity *= 1 - stormCfg.BloomDrop * s
		end
		if clouds then
			clouds.Cover = lerp(clouds.Cover, stormCfg.CloudCover, s)
			clouds.Color = clouds.Color:Lerp(stormCfg.CloudColor:Lerp(BLACK, 1 - lerp(0.3, 1, d)), s)
		end
	end
end

-- ===== Gece ışıkları =====

local function makePart(name: string, size: Vector3, color: Color3, material: Enum.Material, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = material
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.Parent = parent
	return p
end

local function clearLegacyLamps()
	if legacyLampsFolder then
		legacyLampsFolder:Destroy()
		legacyLampsFolder = nil
	end
	table.clear(lamps)
end

-- ===== "OasisLantern" otomatik fener aydınlatması =====

local function computeLanternGlow(hour: number): number
	local h = hour % 24
	if h >= lanternCfg.DuskEnd or h <= lanternCfg.DawnStart then
		return 1
	elseif h > lanternCfg.DuskStart then
		return smooth((h - lanternCfg.DuskStart) / (lanternCfg.DuskEnd - lanternCfg.DuskStart))
	elseif h < lanternCfg.DawnEnd then
		return 1 - smooth((h - lanternCfg.DawnStart) / (lanternCfg.DawnEnd - lanternCfg.DawnStart))
	end
	return 0
end

local function lanternShimmer(elapsed: number, phase: number): number
	local w2 = lanternCfg.ShimmerSecondaryWeight
	local w1 = 1 - w2
	local wave = math.sin(elapsed * lanternCfg.ShimmerSpeed + phase) * w1
		+ math.sin(elapsed * lanternCfg.ShimmerSecondarySpeed + phase * lanternCfg.ShimmerPhaseRatio) * w2
	return 1 + wave * lanternCfg.ShimmerAmount
end

local function applyLanternEntry(entry: OasisLanternEntry, glow: number, elapsed: number, updateBulb: boolean, force: boolean)
	local lit = glow > lanternCfg.MinGlow
	if lit then
		if force or not entry.Lit then
			entry.Lit = true
			entry.Light.Enabled = true
		end
		entry.Light.Brightness = entry.BaseBrightness * glow * lanternShimmer(elapsed, entry.Phase)
	else
		if force or entry.Lit then
			entry.Lit = false
			entry.Light.Brightness = 0
			entry.Light.Enabled = false
		end
	end

	local bulb = entry.Bulb
	if bulb and (updateBulb or force) then
		if not lit then
			if force or entry.Neon or bulb.Material ~= Enum.Material.Glass then
				entry.Neon = false
				bulb.Material = Enum.Material.Glass
			end
			bulb.Color = lanternCfg.DayColor
			bulb.Transparency = lanternCfg.DayTransparency
		elseif glow < lanternCfg.NeonThreshold then
			if force or entry.Neon or bulb.Material ~= Enum.Material.Glass then
				entry.Neon = false
				bulb.Material = Enum.Material.Glass
			end
			local t = glow / lanternCfg.NeonThreshold
			bulb.Color = lanternCfg.DayColor:Lerp(lanternCfg.DuskColor, t)
			bulb.Transparency = lerp(lanternCfg.DayTransparency, lanternCfg.NightTransparency, t)
		else
			if force or not entry.Neon or bulb.Material ~= Enum.Material.Neon then
				entry.Neon = true
				bulb.Material = Enum.Material.Neon
			end
			local t = (glow - lanternCfg.NeonThreshold) / (1 - lanternCfg.NeonThreshold)
			bulb.Color = lanternCfg.DuskColor:Lerp(lanternCfg.NightColor, t)
			bulb.Transparency = lanternCfg.NightTransparency
		end
	end
end

local function updateLanterns(hour: number, elapsed: number, force: boolean)
	if not lanternCfg.Enabled then
		return
	end
	local glow = computeLanternGlow(hour)
	local wasLit = currentLanternGlow > lanternCfg.MinGlow
	local isLit = glow > lanternCfg.MinGlow
	local changed = force or (wasLit ~= isLit) or math.abs(glow - currentLanternGlow) > 0.0005
	currentLanternGlow = glow
	if not changed and not isLit then
		return
	end
	for i = 1, #oasisLanterns do
		applyLanternEntry(oasisLanterns[i], glow, elapsed, changed, force)
	end
end

local function updateLanternShimmer(elapsed: number)
	local glow = currentLanternGlow
	for i = 1, #oasisLanterns do
		local entry = oasisLanterns[i]
		if entry.Lit then
			entry.Light.Brightness = entry.BaseBrightness * glow * lanternShimmer(elapsed, entry.Phase)
		end
	end
end

local function resolveLanternParts(inst: Instance): (PointLight?, BasePart?)
	local light: PointLight? = nil
	local bulb: BasePart? = nil
	if inst:IsA("PointLight") then
		light = inst
		if inst.Parent and inst.Parent:IsA("BasePart") then
			bulb = inst.Parent
		end
	elseif inst:IsA("BasePart") then
		bulb = inst
		local named = inst:FindFirstChild("Light")
		if named and named:IsA("PointLight") then
			light = named
		else
			light = inst:FindFirstChildOfClass("PointLight")
		end
	else
		local namedBulb = inst:FindFirstChild("Bulb", true)
		if namedBulb and namedBulb:IsA("BasePart") then
			bulb = namedBulb
		end
		if bulb then
			local namedLight = bulb:FindFirstChild("Light")
			if namedLight and namedLight:IsA("PointLight") then
				light = namedLight
			else
				light = bulb:FindFirstChildOfClass("PointLight")
			end
		end
		if not light then
			local namedLight = inst:FindFirstChild("Light", true)
			if namedLight and namedLight:IsA("PointLight") then
				light = namedLight
			else
				light = inst:FindFirstChildWhichIsA("PointLight", true)
			end
		end
		if not bulb and light and light.Parent and light.Parent:IsA("BasePart") and light.Parent ~= inst then
			bulb = light.Parent
		end
	end
	return light, bulb
end

local function readLanternBrightness(inst: Instance, light: PointLight): number
	local attr = inst:GetAttribute("BaseBrightness")
	if type(attr) == "number" and attr > 0 then
		return attr
	end
	local lightAttr = light:GetAttribute("BaseBrightness")
	if type(lightAttr) == "number" and lightAttr > 0 then
		return lightAttr
	end
	if light.Brightness > 0 then
		return light.Brightness
	end
	return lanternCfg.DefaultBrightness
end

local function registerLantern(inst: Instance)
	if not lanternCfg.Enabled or lanternIndex[inst] ~= nil then
		return
	end
	if inst:IsDescendantOf(ReplicatedStorage) then
		return
	end
	local light, bulb = resolveLanternParts(inst)
	if not light then
		-- Streaming ile alt nesneler sonradan gelirse tek seferlik yakala
		if not pendingLanternConns[inst] then
			pendingLanternConns[inst] = inst.DescendantAdded:Connect(function()
				local l = resolveLanternParts(inst)
				if l then
					local conn = pendingLanternConns[inst]
					if conn then
						conn:Disconnect()
						pendingLanternConns[inst] = nil
					end
					registerLantern(inst)
				end
			end)
		end
		return
	end
	if pendingLanternConns[inst] then
		pendingLanternConns[inst]:Disconnect()
		pendingLanternConns[inst] = nil
	end

	-- Haritada gerçek fenerler varken eski yordamsal direkleri kaldır
	clearLegacyLamps()

	lanternPhaseSeq += 1
	local entry: OasisLanternEntry = {
		Instance = inst,
		Light = light,
		Bulb = bulb,
		BaseBrightness = readLanternBrightness(inst, light),
		Phase = lanternPhaseSeq * GOLDEN_ANGLE,
		Lit = light.Enabled,
		Neon = bulb ~= nil and bulb.Material == Enum.Material.Neon,
	}
	table.insert(oasisLanterns, entry)
	lanternIndex[inst] = #oasisLanterns
	applyLanternEntry(entry, currentLanternGlow, elapsedTime, true, true)
end

local function unregisterLantern(inst: Instance)
	local pending = pendingLanternConns[inst]
	if pending then
		pending:Disconnect()
		pendingLanternConns[inst] = nil
	end
	local idx = lanternIndex[inst]
	if not idx then
		return
	end
	local lastIdx = #oasisLanterns
	if idx ~= lastIdx then
		local last = oasisLanterns[lastIdx]
		oasisLanterns[idx] = last
		lanternIndex[last.Instance] = idx
	end
	oasisLanterns[lastIdx] = nil
	lanternIndex[inst] = nil
end

local function initLanterns()
	if not lanternCfg.Enabled then
		return
	end
	local tag = lanternCfg.Tag
	for _, inst in CollectionService:GetTagged(tag) do
		registerLantern(inst)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(registerLantern)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(unregisterLantern)
end

local function buildLights(center: Vector3)
	local cfg = dn.Lights
	local folder = Instance.new("Folder")
	folder.Name = "NightLights"
	folder.Parent = workspace

	-- Haritada "OasisLantern" fenerleri yoksa eski yordamsal direkleri yedek olarak kur
	if #oasisLanterns == 0 then
		local lampFolder = Instance.new("Folder")
		lampFolder.Name = "LegacyLamps"
		lampFolder.Parent = folder
		legacyLampsFolder = lampFolder

		local count = if isTouch then dn.TouchLampCount else cfg.LampCount
		local made = 0
		local step = 0
		-- Güneyde (-Z) tabela/dükkân koridoru var: o yönü atla
		while made < count and step < count * 4 do
			step += 1
			local angle = (step - 1) / cfg.LampCount * math.pi * 2 + 0.3
			local dir = Vector3.new(math.sin(angle), 0, -math.cos(angle)) -- -Z'den başlar
			if dir.Z < -0.8 then
				continue
			end
			made += 1
			local pos = Vector3.new(center.X, 0, center.Z) + dir * cfg.LampRadius
			local pole = makePart("Pole", Vector3.new(0.5, cfg.LampHeight, 0.5), Color3.fromRGB(92, 64, 42), Enum.Material.Wood, lampFolder)
			pole.Position = pos + Vector3.new(0, cfg.LampHeight / 2, 0)
			local lantern = makePart("Lantern", Vector3.new(1.5, 1.8, 1.5), Color3.fromRGB(255, 226, 160), Enum.Material.SmoothPlastic, lampFolder)
			lantern.Position = pos + Vector3.new(0, cfg.LampHeight + 0.7, 0)
			local cap = makePart("Cap", Vector3.new(2, 0.4, 2), Color3.fromRGB(60, 44, 34), Enum.Material.Wood, lampFolder)
			cap.Position = lantern.Position + Vector3.new(0, 1.1, 0)
			local light = Instance.new("PointLight")
			light.Color = cfg.LampColor
			light.Range = cfg.LampRange
			light.Brightness = 0
			light.Shadows = false
			light.Enabled = false
			light.Parent = lantern
			table.insert(lamps, { Light = light, Lantern = lantern, Brightness = cfg.LampBrightness })
		end
	end

	-- Kamp ateşi
	local firePos = Vector3.new(center.X + cfg.FirePosition.X, 0.35, center.Z + cfg.FirePosition.Z)
	local firePart = makePart("FireBase", Vector3.new(1, 1, 1), Color3.fromRGB(40, 30, 26), Enum.Material.Slate, folder)
	firePart.Transparency = 1
	firePart.Position = firePos + Vector3.new(0, 1, 0)
	local logs = {}
	for i = 1, 3 do
		local log = makePart("Log", Vector3.new(3.2, 0.7, 0.7), Color3.fromRGB(96, 66, 42), Enum.Material.Wood, folder)
		log.CFrame = CFrame.new(firePos + Vector3.new(0, 0.4, 0)) * CFrame.Angles(0, math.rad(i * 60), 0) * CFrame.Angles(0, 0, math.rad(8))
		table.insert(logs, log)
	end
	for i = 1, 6 do
		local stone = makePart("Stone", Vector3.new(1.1, 0.8, 1.1), Color3.fromRGB(122, 112, 104), Enum.Material.Slate, folder)
		local a = i / 6 * math.pi * 2
		stone.CFrame = CFrame.new(firePos + Vector3.new(math.cos(a) * 2.6, 0.3, math.sin(a) * 2.6)) * CFrame.Angles(0, a, 0)
	end
	-- Alev ve kor: parçacık (şeffaf parçada eski Fire nesnesi görünmüyor)
	local flame = Instance.new("ParticleEmitter")
	flame.Texture = "rbxasset://textures/particles/fire_main.dds"
	flame.Rate = 26
	flame.Color = ColorSequence.new(Color3.fromRGB(255, 190, 70), Color3.fromRGB(235, 70, 30))
	flame.LightEmission = 1
	flame.LightInfluence = 0
	flame.Lifetime = NumberRange.new(0.5, 0.9)
	flame.Speed = NumberRange.new(2.5, 4.5)
	flame.SpreadAngle = Vector2.new(14, 14)
	flame.EmissionDirection = Enum.NormalId.Top
	flame.Rotation = NumberRange.new(0, 360)
	flame.RotSpeed = NumberRange.new(-60, 60)
	flame.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.6), NumberSequenceKeypoint.new(1, 0.2) })
	flame.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
	flame.Enabled = false
	flame.Parent = firePart
	local embers = Instance.new("ParticleEmitter")
	embers.Rate = 5
	embers.Color = ColorSequence.new(Color3.fromRGB(255, 200, 90))
	embers.LightEmission = 1
	embers.LightInfluence = 0
	embers.Lifetime = NumberRange.new(1.2, 2.2)
	embers.Speed = NumberRange.new(3, 6)
	embers.SpreadAngle = Vector2.new(30, 30)
	embers.EmissionDirection = Enum.NormalId.Top
	embers.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 0.05) })
	embers.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
	embers.Enabled = false
	embers.Parent = firePart
	local light = Instance.new("PointLight")
	light.Color = cfg.FireColor
	light.Range = cfg.FireRange
	light.Brightness = 0
	light.Shadows = false
	light.Enabled = false
	light.Parent = firePart
	fire = { Light = light, Emitters = { flame, embers }, Logs = logs }
end

local function setLights(night: number)
	local cfg = dn.Lights
	local on = night > cfg.MinNight
	local k = smooth(night)
	for _, lamp in lamps do
		lamp.Light.Brightness = lamp.Brightness * k
		lamp.Light.Enabled = on
	end
	if fire then
		local flicker = 1 + (math.random() - 0.5) * 2 * cfg.FlickerAmount
		fire.Light.Brightness = cfg.FireBrightness * k * flicker
		fire.Light.Enabled = on
		for _, e in fire.Emitters do
			e.Enabled = on
		end
	end
	if on ~= lightsOn then
		lightsOn = on
		for _, lamp in lamps do
			lamp.Lantern.Material = if on then Enum.Material.Neon else Enum.Material.SmoothPlastic
		end
	end
end

-- ===== Ateş böcekleri =====

local function makeFireflyEmitter(parent: Instance): { Part: Part, Emitter: ParticleEmitter }
	local cfg = dn.Fireflies
	local part = Instance.new("Part")
	part.Name = "Fireflies"
	part.Size = cfg.Area
	part.Transparency = 1
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Parent = parent
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	e.Color = ColorSequence.new(cfg.Color)
	e.LightEmission = 1
	e.LightInfluence = 0
	e.Lifetime = NumberRange.new(3.5, 6)
	e.Speed = NumberRange.new(0.3, 1.4)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Acceleration = Vector3.new(0, 0.25, 0)
	e.Drag = 0.8
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(0.5, 0.55), NumberSequenceKeypoint.new(1, 0.15) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.2, 0.1), NumberSequenceKeypoint.new(0.8, 0.1), NumberSequenceKeypoint.new(1, 1) })
	e.Parent = part
	return { Part = part, Emitter = e }
end

local function scanFireflies()
	if not dn.Fireflies.Enabled or #fireflyEmitters == 0 then
		return
	end
	local camera = workspace.CurrentCamera
	local zones = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Zones")
	if not camera or not zones then
		return
	end
	local camPos = camera.CFrame.Position
	local candidates = {}
	for _, zone in zones:GetChildren() do
		if zone:GetAttribute("Completed") == true then
			local bounds = zone:FindFirstChild("Bounds")
			if bounds and bounds:IsA("BasePart") then
				local d = (Vector3.new(bounds.Position.X, 0, bounds.Position.Z) - Vector3.new(camPos.X, 0, camPos.Z)).Magnitude
				if d <= dn.Fireflies.Distance then
					table.insert(candidates, { Position = bounds.Position, Distance = d })
				end
			end
		end
	end
	table.sort(candidates, function(a, b)
		return a.Distance < b.Distance
	end)
	-- 1. yayıcı vaha, sonrakiler zonlar
	for i = 2, #fireflyEmitters do
		local c = candidates[i - 1]
		local entry = fireflyEmitters[i]
		if c then
			entry.Part.Position = Vector3.new(c.Position.X, 3, c.Position.Z)
			entry.Part:SetAttribute("Active", true)
		else
			entry.Part:SetAttribute("Active", false)
		end
	end
end

local function setFireflies(night: number)
	local cfg = dn.Fireflies
	local rate = if isTouch then cfg.RateTouch else cfg.Rate
	local k = if night > 0.35 then smooth((night - 0.35) / 0.4) else 0
	for i, entry in fireflyEmitters do
		local active = i == 1 or entry.Part:GetAttribute("Active") == true
		entry.Emitter.Rate = if active then rate * k else 0
	end
end

-- ===== Yağmur =====

local function buildRain()
	local cfg = rainCfg.Particles
	local part = Instance.new("Part")
	part.Name = "RainEmitter"
	part.Size = cfg.Area
	part.Transparency = 1
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Parent = workspace
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	e.Lifetime = NumberRange.new(cfg.Lifetime)
	e.Speed = NumberRange.new(cfg.Speed, cfg.Speed * 1.15)
	e.EmissionDirection = Enum.NormalId.Bottom
	e.SpreadAngle = Vector2.new(2, 2)
	e.Orientation = Enum.ParticleOrientation.VelocityParallel
	e.Size = NumberSequence.new(cfg.Size)
	e.Squash = NumberSequence.new(cfg.Squash)
	e.Color = ColorSequence.new(cfg.Color)
	e.Transparency = NumberSequence.new(cfg.Transparency)
	e.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	e.LightEmission = 0.5
	e.LightInfluence = 0.2
	e.Parent = part
	rainPart, rainEmitter = part, e
end

-- ===== Kum fırtınası (G42) =====

local function buildStorm()
	local cfg = stormCfg.Particles
	local part = Instance.new("Part")
	part.Name = "StormEmitter"
	part.Size = cfg.Area
	part.Transparency = 1
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Parent = workspace
	-- Kum taneleri: parçanın hacminden rüzgâr yönünde (parça rüzgâra bakar, Front)
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	e.Shape = Enum.ParticleEmitterShape.Box
	e.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	e.EmissionDirection = Enum.NormalId.Front
	e.Lifetime = NumberRange.new(cfg.Lifetime.Min, cfg.Lifetime.Max)
	e.Speed = NumberRange.new(cfg.Speed.Min, cfg.Speed.Max)
	e.SpreadAngle = Vector2.new(8, 4)
	e.Orientation = Enum.ParticleOrientation.VelocityParallel
	e.Size = NumberSequence.new(cfg.Size.Min, cfg.Size.Max)
	e.Squash = NumberSequence.new(-2)
	e.Color = ColorSequence.new(cfg.Color)
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.15, 0.25), NumberSequenceKeypoint.new(0.85, 0.35), NumberSequenceKeypoint.new(1, 1) })
	e.LightInfluence = 0.8
	e.Acceleration = Vector3.new(0, -3, 0)
	e.Parent = part
	-- Toz bulutları: büyük, yavaş, saydam
	local dust = Instance.new("ParticleEmitter")
	dust.Rate = 0
	dust.Shape = Enum.ParticleEmitterShape.Box
	dust.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	dust.EmissionDirection = Enum.NormalId.Front
	dust.Texture = "rbxasset://textures/particles/smoke_main.dds"
	dust.Lifetime = NumberRange.new(2.2, 3.4)
	dust.Speed = NumberRange.new(cfg.Speed.Min * 0.35, cfg.Speed.Max * 0.35)
	dust.SpreadAngle = Vector2.new(10, 6)
	dust.Rotation = NumberRange.new(0, 360)
	dust.RotSpeed = NumberRange.new(-25, 25)
	dust.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, cfg.DustSize.Min), NumberSequenceKeypoint.new(1, cfg.DustSize.Max) })
	dust.Color = ColorSequence.new(cfg.Color)
	dust.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.3, cfg.DustTransparency), NumberSequenceKeypoint.new(0.7, cfg.DustTransparency), NumberSequenceKeypoint.new(1, 1) })
	dust.LightInfluence = 1
	dust.Parent = part
	stormPart, sandEmitter, dustEmitter = part, e, dust
end

local function stormTarget(state: string): number
	if state == "Storm" then
		return 1
	elseif state == "Warning" then
		return stormCfg.WarningLevel -- ufukta hafif toz
	end
	return 0
end

local function formatTime(seconds: number): string
	seconds = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

local function updateBadge(state: string)
	local frame = badge
	if not frame then
		return
	end
	local ends = workspace:GetAttribute("RainEndsAt")
	local remaining = if type(ends) == "number" then ends - workspace:GetServerTimeNow() else 0
	frame.Visible = state ~= "Clear"
	if state == "Clear" then
		return
	end
	local title = frame:FindFirstChild("Title") :: TextLabel?
	local mult = frame:FindFirstChild("Multiplier") :: TextLabel?
	local time = frame:FindFirstChild("Time") :: TextLabel?
	if title then
		title.Text = if state == "Rain" then "Rain!" else "Rain is coming!"
	end
	if mult then
		mult.Visible = state == "Rain"
		mult.Text = tostring(rainCfg.LeavesMultiplier) .. "x"
	end
	if time then
		time.Text = formatTime(remaining)
	end
end

local function updateStormBadge(state: string)
	local frame = stormBadge
	if not frame then
		return
	end
	frame.Visible = state ~= "Clear"
	if state == "Clear" then
		return
	end
	local ends = workspace:GetAttribute("StormEndsAt")
	local remaining = if type(ends) == "number" then ends - workspace:GetServerTimeNow() else 0
	local title = frame:FindFirstChild("Title") :: TextLabel?
	local time = frame:FindFirstChild("Time") :: TextLabel?
	if title then
		title.Text = if state == "Storm" then "Sandstorm!" else "Sandstorm is coming!"
	end
	if time then
		time.Text = formatTime(remaining)
	end
end

local function rainTarget(state: string): number
	if state == "Rain" then
		return 1
	elseif state == "Warning" then
		return 0.2 -- bulutlar toplanır
	end
	return 0
end

-- ===== Döngü =====

local sinceTick = 0
local sinceScan = 0

local function tick(dt: number)
	local state = workspace:GetAttribute("RainState")
	if type(state) ~= "string" then
		state = "Clear"
	end

	-- Bildirimler (ilk okuma sessiz: geç giren oyuncu toast görmez)
	if lastRainState ~= nil and state ~= lastRainState and HUDController then
		if state == "Warning" then
			HUDController:Toast("RainComing")
		elseif state == "Rain" then
			HUDController:Toast("RainStarted")
		elseif lastRainState == "Rain" and state == "Clear" then
			HUDController:Toast("RainEnded")
		end
	end
	if lastRainState == nil then
		-- geç giren: yağmur seviyesi hemen hedefe
		rainLevel = rainTarget(state :: string)
	end
	lastRainState = state :: string

	-- Yağmur seviyesi hedefe yumuşak kayar
	local target = rainTarget(state :: string)
	local maxStep = dt / rainCfg.FadeTime
	rainLevel += math.clamp(target - rainLevel, -maxStep, maxStep)

	-- G42: kum fırtınası durumu, bildirimler ve seviye
	local sState = workspace:GetAttribute("StormState")
	if type(sState) ~= "string" then
		sState = "Clear"
	end
	if lastStormState ~= nil and sState ~= lastStormState and HUDController then
		if sState == "Warning" then
			HUDController:Toast("StormComing")
		elseif sState == "Storm" then
			HUDController:Toast("StormStarted")
		elseif lastStormState == "Storm" and sState == "Clear" then
			HUDController:Toast("StormEnded")
		end
	end
	if lastStormState == nil then
		stormLevel = stormTarget(sState :: string) -- geç giren: hemen hedefe
	end
	lastStormState = sState :: string
	local sMax = dt / stormCfg.FadeTime
	stormLevel += math.clamp(stormTarget(sState :: string) - stormLevel, -sMax, sMax)
	WeatherController.StormLevel = stormLevel
	WeatherController.RainLevel = rainLevel -- G43: hayvanlar okur

	if dn.Enabled then
		applyLighting(currentHour())
		WeatherController.NightLevel = nightFactor
		if dn.Lights.Enabled then
			setLights(nightFactor)
		end
		setFireflies(nightFactor)
	else
		WeatherController.NightLevel = nightFactor
	end
	if lanternCfg.Enabled then
		updateLanterns(Lighting.ClockTime, elapsedTime, false)
	end

	if rainEmitter then
		local cfg = rainCfg.Particles
		local rate = if isTouch then cfg.RateTouch else cfg.Rate
		rainEmitter.Rate = if rainLevel > 0.05 and state == "Rain" then rate * rainLevel else 0
	end
	if sandEmitter and dustEmitter then
		local cfg = stormCfg.Particles
		local on = stormLevel > 0.05
		sandEmitter.Rate = if on then (if isTouch then cfg.RateTouch else cfg.Rate) * stormLevel else 0
		dustEmitter.Rate = if on then (if isTouch then cfg.DustRateTouch else cfg.DustRate) * stormLevel else 0
	end
	if AudioController then
		AudioController.SetRain(rainLevel * rainCfg.Volume)
		if AudioController.SetStorm then
			AudioController.SetStorm(stormLevel * stormCfg.Volume)
		end
	end
	updateBadge(state :: string)
	updateStormBadge(sState :: string)
end

function WeatherController:Init()
	HUDController = require(script.Parent:WaitForChild("HUDController"))
	local ok, audio = pcall(require, script.Parent:WaitForChild("AudioController"))
	if ok then
		AudioController = audio
	end
end

function WeatherController:Start()
	readBase()

	task.spawn(function()
		local hud = player:WaitForChild("PlayerGui"):WaitForChild("HUD", 15)
		local counter = if hud then hud:FindFirstChild("LeavesCounter") else nil
		badge = if counter then counter:FindFirstChild("RainBadge") :: Frame? else nil
		if badge then
			badge.Visible = false
		end
		stormBadge = if counter then counter:FindFirstChild("StormBadge") :: Frame? else nil
		if stormBadge then
			stormBadge.Visible = false
		end
	end)

	buildRain()
	buildStorm()

	-- İlk saat ve "OasisLantern" fenerlerini hemen eşle (eski direkler kurulmadan önce)
	currentLanternGlow = computeLanternGlow(if dn.Enabled then currentHour() else Lighting.ClockTime)
	initLanterns()

	-- Vaha: ışıklar ve ilk ateş böceği yayıcısı
	task.spawn(function()
		local map = workspace:WaitForChild("Map")
		local oasis = map:WaitForChild("Oasis")
		local area = oasis:WaitForChild("WaterArea", 10) :: BasePart?
		oasisCenter = if area then area.Position else oasis:GetPivot().Position
		if dn.Lights.Enabled then
			buildLights(oasisCenter)
		end
		if dn.Fireflies.Enabled then
			local folder = Instance.new("Folder")
			folder.Name = "Fireflies"
			folder.Parent = workspace
			for i = 1, dn.Fireflies.MaxZones + 1 do
				local entry = makeFireflyEmitter(folder)
				entry.Part.Position = Vector3.new(oasisCenter.X, 3, oasisCenter.Z)
				table.insert(fireflyEmitters, entry)
			end
		end
	end)

	RunService.Heartbeat:Connect(function(dt)
		elapsedTime += dt
		-- Yağmur yayıcısı kameranın üstünde (ucuz: tek CFrame)
		local camera = workspace.CurrentCamera
		if rainPart and camera and rainLevel > 0.05 then
			local p = camera.CFrame.Position
			rainPart.Position = Vector3.new(p.X, p.Y + rainCfg.Particles.Height, p.Z)
		end
		-- G42: kum yayıcısı kameranın çevresinde, rüzgâra bakar; tanecikler rüzgârın geldiği yandan girer
		if stormPart and camera and stormLevel > 0.05 then
			local p = camera.CFrame.Position + stormCfg.Particles.Offset - windDir * (stormCfg.Particles.Area.Z * 0.35)
			stormPart.CFrame = CFrame.lookAt(p, p + windDir)
		end
		-- Fener nefes titremesi: sadece yanıkken ve sıfır bellek ayırmayla
		if lanternCfg.Enabled and #oasisLanterns > 0 and currentLanternGlow > lanternCfg.MinGlow then
			updateLanternShimmer(elapsedTime)
		end
		sinceTick += dt
		sinceScan += dt
		if sinceTick >= dn.UpdateInterval then
			local step = sinceTick
			sinceTick = 0
			local ok, err = pcall(tick, step)
			if not ok then
				warn("[WeatherController] hata:", err)
			end
		end
		if sinceScan >= dn.Fireflies.ScanInterval then
			sinceScan = 0
			scanFireflies()
		end
	end)
end

return WeatherController
