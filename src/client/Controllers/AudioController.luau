-- AudioController (G27 + ses cilası): oyundaki tüm sesler buradan çalar (istemci).
-- Roblox Audio API + DSP bus mimarisi:
--   2D sesler: AudioPlayer -> Bus (AudioFader + AudioEqualizer / AudioReverb) -> MasterCompressor -> AudioDeviceOutput
--   3D sesler: AudioPlayer -> AudioEmitter (anchored gizli parçada; sıcak EQ isteğe bağlı).
-- Yeni özellikler (oyun kuralına dokunmaz, yeni remote yok):
--   * Her tek seferlik seste organik perde/düzey çeşitlemesi (PitchJitter / VolumeJitter).
--   * Doldururken (Fill) su doluluk oranıyla yükselen perde + %100 dolunca 2 notalı parlak sinyal (ContainerFull).
--   * Basılı dökümde yumuşak giriş/çıkışlı sürekli su akışı döngüsü (PourLoop), akış hızına göre perde/düzey uyarlamalı.
--   * Hızlı yeşillendirmede pentatonik yükselen Pop kombosu.
--   * Bölge tamamlamada 3 notalı armonik akor + hafif vaha yankısı; satın almada ışıltı katmanı.
--   * Tüm döngülerde tık/patlama yapmayan yumuşak fade-in/out.
--   * UI tıklama / panel aç-kapa + Deve / Hortum geçiş sesleri.
--
-- Dışarıya açılan fonksiyonlar (nokta ile çağrılır, `:` değil):
--   AudioController.PlayAt(name, position, delay?)   3D tek seferlik ses
--   AudioController.Play2D(name, speedScale?)        2D tek seferlik ses
--   AudioController.PlayComplete(center)             bölge tamamlandı (3 notalı armonik akor)
--   AudioController.Purchase()                       satın alma sesi + parıltı katmanı + yaprak parçacığı
--   AudioController.PlayClick()                      UI düğme/sekme tıklaması
--   AudioController.PlayPanel(open)                  UI panel açılma/kapanma sesi
--   AudioController.SetRain(level)                   yağmur döngüsü (0..1)
--   AudioController.SetStorm(level)                  kum fırtınası döngüsü (0..1)

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AudioConfig = require(Shared:WaitForChild("Config"):WaitForChild("AudioConfig"))
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))

local player = Players.LocalPlayer

type Voice = {
	Name: string,
	Player: AudioPlayer,
	Part: Part?,
	BusyUntil: number,
	FadeTween: Tween?,
}

local AudioController = {}

local audioFolder: Folder -- SoundService/GameAudio (2D oyuncular, bus'lar, tel, çıkış)
local worldFolder: Folder -- workspace/ClientAudio (3D ses parçaları)
local output: AudioDeviceOutput
local buses: { [string]: AudioFader } = {}
local voices: { [string]: { Voice } } = {} -- tek seferlik ses havuzları
local lastPlay: { [string]: number } = {}
local started = false
local inputController: any = nil -- geç yüklenir (döngüsel require yok)

-- Pop kombo ve tek-tık dökme kilidi (basılı tutarken "dınk/pop" sadece ilk tıklamada çalar)
local popComboStep = 0
local popLastTime = 0
local pourPressPopped = false

local function isLocalPouring(): boolean
	if inputController and inputController.IsPouring then
		return inputController.IsPouring() == true
	end
	return player:GetAttribute("Pouring") == true
end

-- ===== Altyapı =====

local function bump(prefix: string, name: string)
	local key = prefix .. "_" .. name
	audioFolder:SetAttribute(key, (audioFolder:GetAttribute(key) or 0) + 1)
end

local function assetOf(def): string
	return "rbxassetid://" .. tostring(def.Id)
end

local function wireUp(source: Instance, target: Instance, parent: Instance, name: string): Wire
	local w = Instance.new("Wire")
	w.Name = name
	w.SourceInstance = source
	w.TargetInstance = target
	w.Parent = parent
	return w
end

local function jitter(amount: number?): number
	if not amount or amount <= 0 then
		return 1
	end
	return 1 + (math.random() * 2 - 1) * amount
end

local function cancelFade(voice: Voice)
	if voice.FadeTween then
		voice.FadeTween:Cancel()
		voice.FadeTween = nil
	end
end

-- Döngü sesini tık/patlama yapmadan yumuşakça hedef düzeye çeker; hedef <= 0 ise bitince durdurur.
local function fadeLoop(voice: Voice, targetVol: number, duration: number, startRandom: boolean?)
	cancelFade(voice)
	local p = voice.Player
	if targetVol > 0.002 then
		if not p.IsPlaying then
			p.Volume = 0
			if startRandom and p.TimeLength > 0.2 then
				p.TimePosition = math.random() * math.max(p.TimeLength - 0.15, 0)
			else
				p.TimePosition = 0
			end
			p:Play()
			bump("Played", voice.Name)
		end
		if duration <= 0.01 then
			p.Volume = targetVol
		else
			local tw = TweenService:Create(p, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Volume = targetVol })
			voice.FadeTween = tw
			tw:Play()
		end
	else
		if not p.IsPlaying then
			p.Volume = 0
			return
		end
		if duration <= 0.01 then
			p:Stop()
			p.Volume = 0
			return
		end
		local tw = TweenService:Create(p, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Volume = 0 })
		voice.FadeTween = tw
		tw.Completed:Once(function(state)
			if state == Enum.PlaybackState.Completed and voice.FadeTween == tw then
				voice.FadeTween = nil
				p:Stop()
			end
		end)
		tw:Play()
	end
end

-- DSP bus zinciri: Bus(AudioFader) -> [EQ / Reverb] -> MasterCompressor -> GameOutput
local function buildBuses()
	local bcfg = AudioConfig.Buses
	local master: Instance = output

	if bcfg and bcfg.MasterCompressor then
		local mc = bcfg.MasterCompressor
		local comp = Instance.new("AudioCompressor")
		comp.Name = "MasterLimiter"
		comp.Threshold = mc.Threshold
		comp.Ratio = mc.Ratio
		comp.Attack = mc.Attack
		comp.Release = mc.Release
		comp.Parent = audioFolder
		wireUp(comp, output, audioFolder, "MasterLimiterWire")
		master = comp
	end

	for busName, cfg in pairs(bcfg or {}) do
		if busName == "MasterCompressor" or type(cfg) ~= "table" then
			continue
		end
		local fader = Instance.new("AudioFader")
		fader.Name = busName .. "Bus"
		fader.Volume = cfg.Volume or 1
		fader.Parent = audioFolder
		local tail: Instance = fader

		if cfg.EQ then
			local eq = Instance.new("AudioEqualizer")
			eq.Name = busName .. "EQ"
			eq.LowGain = cfg.EQ.LowGain or 0
			eq.MidGain = cfg.EQ.MidGain or 0
			eq.HighGain = cfg.EQ.HighGain or 0
			eq.Parent = audioFolder
			wireUp(tail, eq, audioFolder, busName .. "EQWire")
			tail = eq
		end

		if cfg.Reverb then
			local rev = Instance.new("AudioReverb")
			rev.Name = busName .. "Reverb"
			rev.DecayTime = cfg.Reverb.DecayTime or 1.0
			rev.WetLevel = cfg.Reverb.WetLevel or -14
			rev.DryLevel = cfg.Reverb.DryLevel or 0
			rev.Parent = audioFolder
			wireUp(tail, rev, audioFolder, busName .. "ReverbWire")
			tail = rev
		end

		wireUp(tail, master, audioFolder, busName .. "OutWire")
		buses[busName] = fader
	end
end

-- def'e göre bir ses kopyası kurar. 3D ise (def.Emitter varsa) gizli bir parçada AudioEmitter'a bağlanır.
local function makeVoice(name: string, def): Voice
	local p = Instance.new("AudioPlayer")
	p.Name = name
	p.Asset = assetOf(def)
	p.Volume = def.Volume * AudioConfig.MasterVolume
	p.PlaybackSpeed = def.Speed or 1
	p.Looping = def.Loop == true

	local part: Part? = nil
	if def.Emitter then
		part = Instance.new("Part")
		part.Name = name
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.CastShadow = false
		part.Transparency = 1
		part.Size = Vector3.one * 0.2
		local emitter = Instance.new("AudioEmitter")
		emitter.Name = name .. "Emitter"
		emitter:SetDistanceAttenuation(def.Emitter)
		emitter.Parent = part
		p.Parent = part
		-- 3D döngülerde (fıskiye vb.) sert tizliği yumuşat
		if def.Loop then
			local eq = Instance.new("AudioEqualizer")
			eq.Name = name .. "EQ"
			eq.HighGain = -3.5
			eq.MidGain = 0
			eq.LowGain = 0.5
			eq.Parent = part
			wireUp(p, eq, part, name .. "WireIn")
			wireUp(eq, emitter, part, name .. "WireOut")
		else
			wireUp(p, emitter, part, name .. "Wire")
		end
		part.Parent = worldFolder
	else
		local target: Instance = buses[def.Bus or "SFX"] or output
		p.Parent = audioFolder
		wireUp(p, target, audioFolder, name .. "Wire")
	end
	return { Name = name, Player = p, Part = part, BusyUntil = 0, FadeTween = nil }
end

local function playVoice(voice: Voice, def, position: Vector3?, volumeScale: number?, speedScale: number?)
	if position and voice.Part then
		voice.Part.Position = position
	end
	local vol = def.Volume * AudioConfig.MasterVolume * (volumeScale or 1) * jitter(def.VolumeJitter)
	local spd = (def.Speed or 1) * (speedScale or 1) * jitter(def.PitchJitter)
	voice.Player.Volume = math.max(0, vol)
	voice.Player.PlaybackSpeed = math.clamp(spd, 0.25, 3.0)
	voice.Player.TimePosition = 0
	voice.Player:Play()
	local length = voice.Player.TimeLength
	if length <= 0 then
		length = 0.8
	end
	voice.BusyUntil = os.clock() + length / math.max(spd, 0.25) + 0.04
end

-- Tek seferlik ses: aralık ve havuz sınırı uygulanır. bypassInterval: akor notaları için.
local function playOneShot(name: string, position: Vector3?, volumeScale: number?, speedScale: number?, bypassInterval: boolean?): boolean
	if not started then
		return false
	end
	local def = AudioConfig.Sounds[name]
	local pool = voices[name]
	if not def or not pool then
		return false
	end
	local now = os.clock()
	if not bypassInterval then
		local last = lastPlay[name]
		if last and now - last < (def.MinInterval or 0) then
			bump("Blocked", name)
			return false
		end
	end
	for _, voice in pool do
		if now >= voice.BusyUntil then
			if not bypassInterval then
				lastPlay[name] = now
			end
			playVoice(voice, def, position, volumeScale, speedScale)
			bump("Played", name)
			return true
		end
	end
	bump("Blocked", name)
	return false
end

-- ===== Dışa açılan çağrılar =====

function AudioController.PlayAt(name: string, position: Vector3, delay: number?)
	-- Basılı dökümde "Pop" (dınk/bloop) sadece ilk tıklamada bir kez çalar; bırakıp tekrar basınca yenilenir.
	if name == "Pop" and isLocalPouring() then
		if pourPressPopped then
			bump("Blocked", name)
			return
		end
		pourPressPopped = true
	end
	local function fire()
		local speedScale: number? = nil
		if name == "Pop" then
			local combo = AudioConfig.Dynamics.PopCombo
			local now = os.clock()
			if now - popLastTime <= combo.Window then
				popComboStep = math.min(popComboStep + 1, #combo.Steps)
			else
				popComboStep = 1
			end
			popLastTime = now
			speedScale = combo.Steps[popComboStep]
		end
		playOneShot(name, position, nil, speedScale, false)
	end
	if delay and delay > 0 then
		task.delay(delay, fire)
	else
		fire()
	end
end

function AudioController.Play2D(name: string, speedScale: number?)
	playOneShot(name, nil, nil, speedScale, false)
end

function AudioController.PlayClick()
	playOneShot("UIClick", nil, nil, nil, false)
end

function AudioController.PlayPanel(open: boolean)
	playOneShot(if open then "UIOpen" else "UIClose", nil, nil, nil, false)
end

function AudioController.PlayComplete(center: Vector3)
	local char = player.Character
	local rootPart = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local near = true
	if rootPart then
		near = (rootPart.Position - center).Magnitude <= AudioConfig.CompleteNearDistance
	end
	local soundName = if near then "Complete" else "CompleteFar"
	local pos: Vector3? = if near then center else nil
	local chord = AudioConfig.Dynamics.CompleteChord
	for i, d in ipairs(chord.Delays) do
		local spd = chord.Speeds[i] or 1
		local vol = chord.Volumes[i] or 1
		if d <= 0 then
			playOneShot(soundName, pos, vol, spd, false)
		else
			task.delay(d, playOneShot, soundName, pos, vol, spd, true)
		end
	end
end

-- Satın almada karakterden yükselen küçük yaprak parçacığı (tek yayıcı, G27)
local leafAttachment: Attachment? = nil
local leafEmitter: ParticleEmitter? = nil

local function leafBurst()
	local char = player.Character
	local rootPart = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not rootPart then
		return
	end
	local cfg = GameConfig.PurchaseFx
	if not leafAttachment or leafAttachment.Parent ~= rootPart then
		if leafAttachment then
			leafAttachment:Destroy()
		end
		local att = Instance.new("Attachment")
		att.Name = "PurchaseFx"
		att.Position = Vector3.new(0, cfg.Height, 0)
		att.Parent = rootPart
		local e = Instance.new("ParticleEmitter")
		e.Rate = 0
		e.Enabled = false
		local keys = {}
		for k, c in cfg.LeafColors do
			table.insert(keys, ColorSequenceKeypoint.new((k - 1) / math.max(#cfg.LeafColors - 1, 1), c))
		end
		e.Color = ColorSequence.new(keys)
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, cfg.Size), NumberSequenceKeypoint.new(1, 0.15) })
		e.Lifetime = NumberRange.new(cfg.Lifetime.Min, cfg.Lifetime.Max)
		e.Speed = NumberRange.new(cfg.Speed.Min, cfg.Speed.Max)
		e.SpreadAngle = Vector2.new(55, 55)
		e.EmissionDirection = Enum.NormalId.Top
		e.Acceleration = Vector3.new(0, -9, 0)
		e.RotSpeed = NumberRange.new(-180, 180)
		e.Rotation = NumberRange.new(0, 360)
		e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.7, 0), NumberSequenceKeypoint.new(1, 1) })
		e.Parent = att
		leafAttachment, leafEmitter = att, e
	end
	if leafEmitter then
		leafEmitter:Emit(cfg.LeafCount)
	end
end

function AudioController.Purchase()
	playOneShot("Purchase", nil, nil, nil, false)
	local layer = AudioConfig.Dynamics.PurchaseLayer
	if layer then
		task.delay(layer.Delay, playOneShot, "ContainerFull", nil, layer.Volume, layer.Speed, true)
	end
	leafBurst()
end

-- ===== Döngüler =====

-- Doldurma: Water artarken döngü çalar, doldukça tizleşir; %100 dolunca parlak 2 notalı sinyal çalar.
local fillVoice: Voice? = nil
local fillLast: number? = nil
local fillLastIncrease = 0
local fillActive = false

local function playFullChime()
	local ch = AudioConfig.Dynamics.FullChime
	for i, d in ipairs(ch.Delays) do
		local spd = ch.Speeds[i] or 1
		local vol = ch.Volumes[i] or 1
		if d <= 0 then
			playOneShot("ContainerFull", nil, vol, spd, false)
		else
			task.delay(d, playOneShot, "ContainerFull", nil, vol, spd, true)
		end
	end
end

local function updateFillPitch(water: number)
	local voice = fillVoice
	if not voice then
		return
	end
	local cap = player:GetAttribute("Capacity")
	local frac = if type(cap) == "number" and cap > 0 then math.clamp(water / cap, 0, 1) else 0
	local fp = AudioConfig.Dynamics.FillPitch
	voice.Player.PlaybackSpeed = fp.Min + (fp.Max - fp.Min) * frac
end

local function setFillPlaying(on: boolean)
	local voice = fillVoice
	if not voice or on == fillActive then
		return
	end
	fillActive = on
	local lf = AudioConfig.Dynamics.LoopFade
	if on then
		fadeLoop(voice, AudioConfig.Sounds.Fill.Volume * AudioConfig.MasterVolume, lf.In, false)
	else
		fadeLoop(voice, 0, lf.Out, false)
	end
end

local function onWaterChanged()
	local water = player:GetAttribute("Water")
	if type(water) ~= "number" then
		return
	end
	local cap = player:GetAttribute("Capacity")
	if fillLast ~= nil and water > fillLast + 1e-4 then
		fillLastIncrease = os.clock()
		updateFillPitch(water)
		setFillPlaying(true)
		-- Kap tam dolduğunda (önceden dolu değilken) parlak 2 notalı sinyal
		if player:GetAttribute("DataLoaded") == true and type(cap) == "number" and cap > 0 and fillLast < cap - 1e-3 and water >= cap - 1e-3 then
			playFullChime()
		end
	end
	fillLast = water
end

-- Sürekli dökme akışı (PourLoop): basılı dökümde su akarken yumuşakça çalar, akış hızına göre tonu değişir.
local pourLoopVoice: Voice? = nil
local pourLoopActive = false

local function updatePourLoop()
	local voice = pourLoopVoice
	if not voice then
		return
	end
	local pouring = isLocalPouring()
	if not pouring then
		pourPressPopped = false
	end
	local water = player:GetAttribute("Water")
	local hoseOn = player:GetAttribute("HoseOn") == true
	local hasWater = hoseOn or (type(water) == "number" and water > 0.01)
	local want = pouring and hasWater

	local cfg = AudioConfig.Dynamics.PourLoop
	if want then
		local rate = player:GetAttribute("PourRate")
		local r = if type(rate) == "number" and rate > 0 then rate else 2
		local t = math.clamp(math.sqrt(r / cfg.RateRef), 0, 1)
		voice.Player.PlaybackSpeed = cfg.SpeedMin + (cfg.SpeedMax - cfg.SpeedMin) * t
		local targetVol = AudioConfig.Sounds.PourLoop.Volume * AudioConfig.MasterVolume * (cfg.VolMin + (cfg.VolMax - cfg.VolMin) * t)
		if not pourLoopActive then
			pourLoopActive = true
			fadeLoop(voice, targetVol, cfg.FadeIn, true)
		elseif not voice.FadeTween then
			voice.Player.Volume = targetVol
		end
	elseif pourLoopActive then
		pourLoopActive = false
		fadeLoop(voice, 0, cfg.FadeOut, false)
	end
end

-- Rüzgâr: 2D döngü (kullanıcı tercihiyle kapalı kalır)
local windVoice: Voice? = nil
local oasisPos: Vector3? = nil

local function windTarget(): number
	local cfg = AudioConfig.Wind
	local def = AudioConfig.Sounds.Wind
	local char = player.Character
	local rootPart = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local scale = cfg.NearScale
	if rootPart and oasisPos then
		local d = (Vector3.new(rootPart.Position.X, 0, rootPart.Position.Z) - Vector3.new(oasisPos.X, 0, oasisPos.Z)).Magnitude
		local t = math.clamp((d - cfg.NearDistance) / (cfg.FarDistance - cfg.NearDistance), 0, 1)
		scale = cfg.NearScale + (cfg.FarScale - cfg.NearScale) * t
	end
	return def.Volume * AudioConfig.MasterVolume * scale
end

local function updateWind()
	local voice = windVoice
	if not voice or not AudioConfig.Wind.Enabled then
		return
	end
	fadeLoop(voice, windTarget(), AudioConfig.Wind.FadeTime, false)
end

-- G41: yağmur döngüsü (2D)
local rainVoice: Voice? = nil

function AudioController.SetRain(level: number)
	local voice = rainVoice
	if not voice then
		return
	end
	if level <= 0.01 then
		fadeLoop(voice, 0, AudioConfig.Dynamics.LoopFade.Out, false)
		return
	end
	cancelFade(voice)
	voice.Player.Volume = AudioConfig.Sounds.Rain.Volume * AudioConfig.MasterVolume * level
	if not voice.Player.IsPlaying then
		voice.Player.TimePosition = 0
		voice.Player:Play()
		bump("Played", "Rain")
	end
end

-- G42: kum fırtınası uğultusu (2D)
local stormVoice: Voice? = nil

function AudioController.SetStorm(level: number)
	local voice = stormVoice
	if not voice then
		return
	end
	if level <= 0.01 then
		fadeLoop(voice, 0, AudioConfig.Dynamics.LoopFade.Out, false)
		return
	end
	cancelFade(voice)
	voice.Player.Volume = AudioConfig.Sounds.Storm.Volume * AudioConfig.MasterVolume * level
	if not voice.Player.IsPlaying then
		voice.Player.TimePosition = 0
		voice.Player:Play()
		bump("Played", "Storm")
	end
end

-- Fıskiye / pompa: çalışan ve yakın yapılar için (tür başına en çok MaxLoops) 3D yumuşak döngü.
local structuresFolder: Instance? = nil
local structureLoops: { [string]: { [Instance]: Voice } } = { Sprinkler = {}, Pump = {} }
local loopPool: { [string]: { Voice } } = { Sprinkler = {}, Pump = {} }

local function scanStructures()
	local folder = structuresFolder
	local camera = workspace.CurrentCamera
	if not folder or not camera then
		return
	end
	local cfg = AudioConfig.StructureLoops
	local lf = AudioConfig.Dynamics.LoopFade
	local camPos = camera.CFrame.Position
	for kind, active in structureLoops do
		local candidates = {}
		for _, model in folder:GetChildren() do
			if model:IsA("Model") and model:GetAttribute("Kind") == kind and model:GetAttribute("Working") == true and model.PrimaryPart then
				local d = (model.PrimaryPart.Position - camPos).Magnitude
				if d <= cfg.CullDistance then
					table.insert(candidates, { Model = model, Distance = d })
				end
			end
		end
		table.sort(candidates, function(a, b)
			return a.Distance < b.Distance
		end)
		local wanted: { [Instance]: boolean } = {}
		for i = 1, math.min(#candidates, cfg.MaxLoops) do
			wanted[candidates[i].Model] = true
		end
		for model, voice in active do
			if not wanted[model] or not model.Parent then
				fadeLoop(voice, 0, lf.Out, false)
				active[model] = nil
				table.insert(loopPool[kind], voice)
			end
		end
		for model in wanted do
			if not active[model] then
				local voice = table.remove(loopPool[kind])
				if voice then
					if voice.Part and model:IsA("Model") and model.PrimaryPart then
						voice.Part.Position = model.PrimaryPart.Position
					end
					-- Yapılar arası faz ve hafif perde farkı: mekanik koro efekti oluşmasın
					voice.Player.PlaybackSpeed = (AudioConfig.Sounds[kind].Speed or 1) * jitter(0.05)
					fadeLoop(voice, AudioConfig.Sounds[kind].Volume * AudioConfig.MasterVolume, lf.In, true)
					active[model] = voice
				end
			end
		end
	end
end

-- ===== Başlatma =====

function AudioController:Init()
	audioFolder = Instance.new("Folder")
	audioFolder.Name = "GameAudio"
	audioFolder.Parent = SoundService

	worldFolder = Instance.new("Folder")
	worldFolder.Name = "ClientAudio"
	worldFolder.Parent = workspace

	output = Instance.new("AudioDeviceOutput")
	output.Name = "GameOutput"
	output.Parent = audioFolder

	buildBuses()

	-- Tek seferlik havuzlar
	local toPreload: { Instance } = {}
	for name, def in AudioConfig.Sounds do
		if def.Loop then
			continue
		end
		voices[name] = {}
		for _ = 1, def.MaxVoices or 1 do
			local voice = makeVoice(name, def)
			table.insert(voices[name], voice)
			table.insert(toPreload, voice.Player)
		end
	end
	-- Döngü sesleri
	fillVoice = makeVoice("Fill", AudioConfig.Sounds.Fill)
	fillVoice.Player.Volume = 0
	table.insert(toPreload, fillVoice.Player)
	pourLoopVoice = makeVoice("PourLoop", AudioConfig.Sounds.PourLoop)
	pourLoopVoice.Player.Volume = 0
	table.insert(toPreload, pourLoopVoice.Player)
	windVoice = makeVoice("Wind", AudioConfig.Sounds.Wind)
	windVoice.Player.Volume = 0
	table.insert(toPreload, windVoice.Player)
	rainVoice = makeVoice("Rain", AudioConfig.Sounds.Rain)
	rainVoice.Player.Volume = 0
	table.insert(toPreload, rainVoice.Player)
	stormVoice = makeVoice("Storm", AudioConfig.Sounds.Storm)
	stormVoice.Player.Volume = 0
	table.insert(toPreload, stormVoice.Player)
	for kind, pool in loopPool do
		for _ = 1, AudioConfig.StructureLoops.MaxLoops do
			local voice = makeVoice(kind, AudioConfig.Sounds[kind])
			voice.Player.Volume = 0
			table.insert(pool, voice)
			table.insert(toPreload, voice.Player)
		end
	end

	-- Önceden yükle (ilk çalışta gecikme olmasın)
	task.spawn(function()
		local ok, err = pcall(ContentProvider.PreloadAsync, ContentProvider, toPreload)
		if not ok then
			warn("[AudioController] ses ön yükleme hatası:", err)
		end
	end)
end

function AudioController:Start()
	started = true

	-- InputController'ı güvenle bağla (PourLoop için anlık basılı tutma bilgisi)
	local okInput, mod = pcall(function()
		return require(script.Parent:WaitForChild("InputController", 5))
	end)
	if okInput then
		inputController = mod
	end

	-- Doldurma
	player:GetAttributeChangedSignal("Water"):Connect(onWaterChanged)
	fillLast = player:GetAttribute("Water")

	-- Deve ve hortum aç/kapa geri bildirimi (ilk kayıt yüklemesinde çalmaz)
	local lastMounted = player:GetAttribute("Mounted") == true
	player:GetAttributeChangedSignal("Mounted"):Connect(function()
		local nowMounted = player:GetAttribute("Mounted") == true
		if nowMounted ~= lastMounted then
			lastMounted = nowMounted
			if player:GetAttribute("DataLoaded") == true then
				local tp = AudioConfig.Dynamics.TogglePitch
				playOneShot("MountToggle", nil, nil, if nowMounted then tp.On else tp.Off, false)
			end
		end
	end)

	local lastHose = player:GetAttribute("HoseOn") == true
	player:GetAttributeChangedSignal("HoseOn"):Connect(function()
		local nowHose = player:GetAttribute("HoseOn") == true
		if nowHose ~= lastHose then
			lastHose = nowHose
			if player:GetAttribute("DataLoaded") == true then
				local tp = AudioConfig.Dynamics.TogglePitch
				playOneShot("HoseToggle", nil, nil, if nowHose then tp.On else tp.Off, false)
			end
		end
	end)

	-- Hata sesi: sadece Notify "Error"
	local Notify = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Notify") :: RemoteEvent
	Notify.OnClientEvent:Connect(function(payload)
		if type(payload) == "table" and payload.Type == "Error" then
			playOneShot("Error", nil, nil, nil, false)
		end
	end)

	-- Vaha ambiyansı (kapalıysa oluşturulmaz) ve yapı tarama
	task.spawn(function()
		local map = workspace:WaitForChild("Map")
		local oasis = map:WaitForChild("Oasis")
		local area = oasis:WaitForChild("WaterArea", 10) :: BasePart?
		oasisPos = if area then area.Position else oasis:GetPivot().Position
		for _, name in { "OasisWater", "OasisBirds" } do
			if AudioConfig.Sounds[name].Enabled == false then
				continue
			end
			local voice = makeVoice(name, AudioConfig.Sounds[name])
			if voice.Part then
				voice.Part.Position = (oasisPos :: Vector3) + Vector3.new(0, 3, 0)
			end
			fadeLoop(voice, AudioConfig.Sounds[name].Volume * AudioConfig.MasterVolume, AudioConfig.Dynamics.LoopFade.In, true)
		end
		structuresFolder = map:WaitForChild("Structures")
		updateWind()
	end)
	if windVoice and AudioConfig.Wind.Enabled then
		fadeLoop(windVoice, windTarget(), AudioConfig.Wind.FadeTime, true)
	end

	local sinceWind, sinceScan = 0, 0
	RunService.Heartbeat:Connect(function(dt)
		if fillActive and os.clock() - fillLastIncrease > AudioConfig.FillStopDelay then
			setFillPlaying(false)
		end
		updatePourLoop()
		sinceWind += dt
		if sinceWind >= AudioConfig.Wind.UpdateInterval then
			sinceWind = 0
			updateWind()
		end
		sinceScan += dt
		if sinceScan >= AudioConfig.StructureLoops.ScanInterval then
			sinceScan = 0
			scanStructures()
		end
	end)
end

return AudioController
