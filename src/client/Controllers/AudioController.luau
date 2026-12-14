-- AudioController (G27 + ses cilası): oyundaki tüm sesler buradan çalar (istemci).
-- Roblox Audio API + DSP bus mimarisi:
--   2D sesler: AudioPlayer -> Bus (AudioFader + AudioEqualizer / AudioReverb) -> MasterCompressor -> AudioDeviceOutput
--   3D sesler: AudioPlayer -> AudioEmitter (anchored gizli parçada; sıcak EQ isteğe bağlı).
-- Yeni özellikler (oyun kuralına dokunmaz, yeni remote yok):
--   * Her tek seferlik seste organik perde/düzey çeşitlemesi (PitchJitter / VolumeJitter).
--   * Doldururken (Fill) su doluluk oranıyla yükselen perde + %100 dolunca 2 notalı parlak sinyal (ContainerFull).
--   * 3 katmanlı dinamik su dökme mikseri (PourTrickle + PourStream + PourHeavy -> PourBus EQ + hafif Reverb):
--     kap profiline göre (Spoon..TankCart + Nozzle) yumuşak çapraz geçiş, Water/Capacity azaldıkça gerçekçi perde/gövde kayması.
--   * Basılı dökümde zemin ıslanma damlacıkları (PourWet); bırakınca 2 damlalı süzülme kuyruğu (PourTail);
--     kap boşalınca sıcak oyuk geri bildirim (ContainerEmpty).
--   * Bölge tamamlamada 3 notalı armonik akor + hafif vaha yankısı; satın almada ışıltı katmanı.
--   * Tüm döngülerde tık/patlama yapmayan yumuşak fade-in/out.
--   * UI tıklama / panel aç-kapa + Deve / Hortum geçiş sesleri.
--   * Yüzeye duyarlı, rahatlatıcı adım motoru (Kum / Çimen / Su, deve biniciliği ve yumuşak iniş; Roblox varsayılan adım sesi sessiz).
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
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AudioConfig = require(Shared:WaitForChild("Config"):WaitForChild("AudioConfig"))
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))

local TWO_PI = math.pi * 2

local player = Players.LocalPlayer

type Voice = {
	Name: string,
	Player: AudioPlayer,
	Part: Part?,
	BusyUntil: number,
	FadeTween: Tween?,
}

type PourLayer = {
	Key: string,
	SoundName: string,
	Voice: Voice,
	Weight: number,
	Playing: boolean,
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
local zoneController: any = nil -- geç yüklenir (ZoneController -> AudioController döngüsünü önler)

-- Pop kombo durumu (geriye dönük uyumluluk; basılı dökümde Pop engellenir)
local popComboStep = 0
local popLastTime = 0

local function isLocalPouring(): boolean
	if inputController and inputController.IsPouring then
		return inputController.IsPouring() == true
	end
	return player:GetAttribute("Pouring") == true
end

local function isPourHeld(): boolean
	if inputController and inputController.IsPourHeld then
		return inputController.IsPourHeld() == true
	end
	return isLocalPouring()
end

local function getActivePourProfileId(): string
	if player:GetAttribute("HoseOn") == true then
		return "Nozzle"
	end
	local id = player:GetAttribute("Container")
	if type(id) == "string" and AudioConfig.PourProfiles[id] then
		return id
	end
	return "Default"
end

local function getPourProfile(id: string)
	return AudioConfig.PourProfiles[id] or AudioConfig.PourProfiles.Default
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
			tw.Completed:Once(function()
				if voice.FadeTween == tw then
					voice.FadeTween = nil
				end
			end)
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
			if voice.FadeTween == tw then
				voice.FadeTween = nil
				if state == Enum.PlaybackState.Completed then
					p:Stop()
					p.Volume = 0
				end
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
		-- 3D seslerde özel EQ ya da döngü tiz yumuşatması (ayarlar AudioConfig'ten gelir)
		local eqCfg = def.EQ or (if def.Loop then AudioConfig.Loop3DEQ else nil)
		if eqCfg then
			local eq = Instance.new("AudioEqualizer")
			eq.Name = name .. "EQ"
			eq.HighGain = eqCfg.HighGain or 0
			eq.MidGain = eqCfg.MidGain or 0
			eq.LowGain = eqCfg.LowGain or 0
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
	local length = voice.Player.TimeLength
	local startPos = 0
	if def.RandomStart and def.RandomStart > 0 and length > 0.3 then
		startPos = math.random() * length * math.min(def.RandomStart, 0.7)
	end
	voice.Player.TimePosition = startPos
	voice.Player:Play()
	local remaining = if length > 0 then math.max(length - startPos, 0.2) else 0.8
	voice.BusyUntil = os.clock() + remaining / math.max(spd, 0.25) + 0.04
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
	-- Basılı dökümde tekrarlayan "Pop" (dınk/bloop) çalmaz; yerine doğal zemin ıslanma damlacıkları (PourWet) kullanılır.
	if name == "Pop" and (isLocalPouring() or isPourHeld()) then
		bump("Blocked", name)
		return
	end
	local function fire()
		local volumeScale: number? = nil
		local speedScale: number? = nil
		if name == "PourWet" and isLocalPouring() then
			local char = player.Character
			local rootPart = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
			if rootPart and (rootPart.Position - position).Magnitude <= GameConfig.PourReach + AudioConfig.Dynamics.PourMixer.WetLocalMargin then
				local profile = getPourProfile(getActivePourProfileId())
				volumeScale = profile.WetScale
				speedScale = profile.WetPitch
			end
		elseif name == "Pop" then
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
		playOneShot(name, position, volumeScale, speedScale, false)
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

-- 3 katmanlı dinamik su dökme mikseri (PourTrickle + PourStream + PourHeavy -> PourBus).
-- Kare başına Instance.new veya Tween oluşturmaz; hızlı bas-bırak spamında takılı ses bırakmaz.
local pourLayers: { PourLayer } = {}
local pourActive = false
local pourStartTime = 0
local pourLastValidTime = 0
local pourWasHose = false
local pourProfileId = "Default"
local pourEnv = 0 -- 0..1 genel akış zarfı
local smoothFillFrac = 1 -- 0..1 yumuşatılmış Water / Capacity oranı
local tailToken = 0 -- tekrar basılınca bekleyen 2. kuyruk damlasını iptal eder

local function playPourTail(profile)
	local cfg = AudioConfig.Dynamics.PourTail
	if not cfg or #cfg.Delays == 0 then
		return
	end
	tailToken += 1
	local myToken = tailToken
	local pitchMul = profile.TailPitch or 1
	local d1 = cfg.Delays[1] or 0
	local s1 = (cfg.Speeds[1] or 1) * pitchMul
	local v1 = cfg.Volumes[1] or 1

	local function fireFirst()
		if myToken ~= tailToken or pourActive then
			return
		end
		local ok = playOneShot("PourTail", nil, v1, s1, false)
		if not ok then
			return
		end
		for i = 2, #cfg.Delays do
			local waitNext = math.max((cfg.Delays[i] or 0) - d1, 0)
			local si = (cfg.Speeds[i] or 1) * pitchMul
			local vi = cfg.Volumes[i] or 1
			task.delay(waitNext, function()
				if myToken ~= tailToken or pourActive then
					return
				end
				playOneShot("PourTail", nil, vi, si, true)
			end)
		end
	end

	if d1 > 0 then
		task.delay(d1, fireFirst)
	else
		fireFirst()
	end
end

local function stopAllPourLayers()
	for _, layer in pourLayers do
		if layer.Playing or layer.Voice.Player.IsPlaying then
			layer.Voice.Player:Stop()
		end
		layer.Voice.Player.Volume = 0
		layer.Playing = false
	end
end

local function updatePourMixer(dt: number)
	if #pourLayers == 0 then
		return
	end
	local now = os.clock()
	local stepDt = math.min(dt, 0.1)
	local pouring = isLocalPouring()
	local held = isPourHeld()
	local hoseOn = player:GetAttribute("HoseOn") == true
	local water = player:GetAttribute("Water")
	local cap = player:GetAttribute("Capacity")
	local hasWater = hoseOn or (type(water) == "number" and math.floor(water) >= 1)
	local profileId = getActivePourProfileId()
	local profile = getPourProfile(profileId)
	local mcfg = AudioConfig.Dynamics.PourMixer

	if pouring and hasWater then
		pourLastValidTime = now
	end
	-- Yürürken sol tık hâlâ basılıysa bölge kenarındaki kısa boşluklarda akış sesi kesilip yeniden başlamaz
	local inGapGrace = pourActive and held and hasWater and (now - pourLastValidTime) <= (mcfg.GapGrace or 0.22)
	local want = (pouring and hasWater) or inGapGrace

	if want and not pourActive then
		-- Dökme başlangıcı
		pourActive = true
		pourStartTime = now
		pourLastValidTime = now
		pourWasHose = hoseOn
		pourProfileId = profileId
		tailToken += 1
		if pourEnv < 0.05 then
			smoothFillFrac = if hoseOn
				then 1
				elseif type(water) == "number" and type(cap) == "number" and cap > 0 then math.clamp(water / cap, 0, 1)
				else 1
			for _, layer in pourLayers do
				layer.Weight = profile[layer.Key] or 0
			end
		end
	elseif not want and pourActive then
		-- Dökme bitişi: kap mı boşaldı yoksa oyuncu mu bıraktı?
		local heldDuration = now - pourStartTime
		local prevWasHose = pourWasHose
		local prevProfileId = pourProfileId
		local prevProfile = getPourProfile(prevProfileId)
		pourActive = false

		local emptied = not prevWasHose
			and not hoseOn
			and player:GetAttribute("DataLoaded") == true
			and type(water) == "number"
			and water < 1
			and profileId == prevProfileId

		if emptied then
			tailToken += 1
			playOneShot("ContainerEmpty", nil, nil, prevProfile.EmptyPitch, false)
		elseif not held and heldDuration >= AudioConfig.Dynamics.PourTail.MinHold then
			-- Sadece oyuncu tuşu gerçekten bıraktığında son damla kuyruğu çal (yürürken bölge kenarında değil)
			playPourTail(prevProfile)
		end
	elseif pourActive then
		pourWasHose = hoseOn
		pourProfileId = profileId
	end

	if pourActive then
		pourEnv = math.min(1, pourEnv + stepDt / math.max(mcfg.FadeIn, 0.01))
		local targetFrac = if hoseOn
			then 1
			elseif type(water) == "number" and type(cap) == "number" and cap > 0 then math.clamp(water / cap, 0, 1)
			else 1
		local fillK = 1 - math.exp(-stepDt * mcfg.FillSmooth)
		smoothFillFrac += (targetFrac - smoothFillFrac) * fillK
		local layerK = 1 - math.exp(-stepDt * mcfg.LayerSmooth)
		for _, layer in pourLayers do
			local targetW = profile[layer.Key] or 0
			layer.Weight += (targetW - layer.Weight) * layerK
		end
	else
		if pourEnv <= 0 then
			return
		end
		pourEnv = math.max(0, pourEnv - stepDt / math.max(mcfg.FadeOut, 0.01))
		if pourEnv <= 0.001 then
			pourEnv = 0
			stopAllPourLayers()
			return
		end
	end

	-- Aktif profil (fade-out sırasında son aktif kabın tonunu koru)
	local activeProfile = if pourActive then profile else getPourProfile(pourProfileId)
	local envGain = pourEnv * (2 - pourEnv)
	local drain = 1 - math.clamp(smoothFillFrac, 0, 1)
	local breath = math.sin(now * mcfg.BreathHz * TWO_PI)
	local drainPitch = 1 + drain * mcfg.EmptyPitchLift + breath * mcfg.BreathPitchAmp
	local breathVol = 1 + breath * mcfg.BreathVolAmp

	for _, layer in pourLayers do
		local def = AudioConfig.Sounds[layer.SoundName]
		local drainMul = 1
		if layer.Key == "Trickle" then
			drainMul = 1 + drain * mcfg.EmptyTrickleBoost
		elseif layer.Key == "Heavy" then
			drainMul = math.max(0, 1 - drain * mcfg.EmptyHeavyDrop)
		end
		local targetVol = def.Volume * AudioConfig.MasterVolume * activeProfile.Volume * layer.Weight * drainMul * envGain * breathVol
		local targetSpeed = math.clamp((def.Speed or 1) * activeProfile.Pitch * drainPitch, mcfg.SpeedMin, mcfg.SpeedMax)
		local p = layer.Voice.Player
		if targetVol > 0.002 then
			p.PlaybackSpeed = targetSpeed
			p.Volume = targetVol
			if not layer.Playing and p.IsReady then
				if p.TimeLength > 0.25 then
					p.TimePosition = math.random() * math.max(p.TimeLength - 0.2, 0)
				else
					p.TimePosition = 0
				end
				p:Play()
				layer.Playing = true
				bump("Played", layer.SoundName)
			end
		else
			if layer.Playing or p.IsPlaying then
				p:Stop()
			end
			p.Volume = 0
			layer.Playing = false
		end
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

-- ===== Arka plan müzik motoru (gündüz/gece listesi, 2 deck crossfade, dökümde ducking, M ile aç/kapa) =====
local musicDecks: { AudioPlayer } = {}
local musicDeckIdx = 1
local musicMode = "" -- "Day" | "Night"
local musicTrackIdx = { Day = 0, Night = 0 }
local musicMuted = false
local musicUserVolume = 0.75 -- oyuncu müzik ses seviyesi (0..1)
local musicDuckMult = 1
local musicSeq = 0
local musicActivePlayer: AudioPlayer? = nil
local musicActiveBaseVol = 0

local function currentMusicMode(): string
	local mcfg = AudioConfig.Music
	if not mcfg then
		return "Day"
	end
	local ct = Lighting.ClockTime
	if ct >= mcfg.DayStart and ct < mcfg.NightStart then
		return "Day"
	end
	return "Night"
end

local function fadeAudioPlayer(p: AudioPlayer, targetVol: number, duration: number, stopAtZero: boolean)
	if duration <= 0.02 then
		p.Volume = targetVol
		if stopAtZero and targetVol <= 0.001 and p.IsPlaying then
			p:Stop()
		end
		return
	end
	local tw = TweenService:Create(p, TweenInfo.new(duration, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), { Volume = targetVol })
	tw.Completed:Once(function(state)
		if stopAtZero and state == Enum.PlaybackState.Completed and p.Volume <= 0.002 and p.IsPlaying then
			p:Stop()
		end
	end)
	tw:Play()
end

local function startNextMusicTrack(mode: string, fadeInTime: number)
	local mcfg = AudioConfig.Music
	if not mcfg or not mcfg.Enabled or #musicDecks < 2 then
		return
	end
	local list = if mode == "Night" then mcfg.NightTracks else mcfg.DayTracks
	if not list or #list == 0 then
		return
	end

	musicSeq += 1
	local seq = musicSeq
	musicMode = mode

	-- Eski deck'i yumuşakça söndür
	local prev = musicActivePlayer
	if prev and prev.IsPlaying then
		fadeAudioPlayer(prev, 0, mcfg.FadeOut, true)
	end

	task.spawn(function()
		for _ = 1, #list do
			if seq ~= musicSeq then
				return
			end
			local idx = (musicTrackIdx[mode] or 0) % #list + 1
			musicTrackIdx[mode] = idx
			local track = list[idx]

			musicDeckIdx = if musicDeckIdx == 1 then 2 else 1
			local deck = musicDecks[musicDeckIdx]
			if deck.IsPlaying then
				deck:Stop()
			end
			deck.Volume = 0
			deck.Looping = false
			deck.Asset = "rbxassetid://" .. tostring(track.Id)

			local deadline = os.clock() + (mcfg.LoadTimeout or 8)
			while not deck.IsReady and os.clock() < deadline do
				if seq ~= musicSeq then
					return
				end
				task.wait(0.1)
			end
			if seq ~= musicSeq then
				return
			end
			if deck.IsReady then
				musicActivePlayer = deck
				musicActiveBaseVol = (track.Volume or 0.2) * AudioConfig.MasterVolume
				deck.TimePosition = 0
				deck:Play()
				if not musicMuted then
					fadeAudioPlayer(deck, musicActiveBaseVol, fadeInTime, false)
				end
				local len = deck.TimeLength
				local waitFor = if len > 4 then (len - math.min(mcfg.FadeOut, 2)) else 60
				local endAt = os.clock() + waitFor
				while os.clock() < endAt do
					if seq ~= musicSeq or not deck.IsPlaying then
						break
					end
					task.wait(0.5)
				end
				if seq ~= musicSeq then
					return
				end
				if deck.IsPlaying then
					fadeAudioPlayer(deck, 0, mcfg.FadeOut, true)
				end
				task.wait(mcfg.PauseBetween or 3.5)
				if seq == musicSeq then
					startNextMusicTrack(currentMusicMode(), mcfg.FadeIn)
				end
				return
			end
		end
	end)
end

local function applyMusicBusVolume()
	local bus = buses.Music
	if not bus then
		return
	end
	local baseBusVol = (AudioConfig.Buses.Music and AudioConfig.Buses.Music.Volume) or 0.85
	local muteMult = if musicMuted then 0 else musicUserVolume
	bus.Volume = baseBusVol * musicDuckMult * muteMult
end

local function updateMusic(dt: number)
	local mcfg = AudioConfig.Music
	if not mcfg or not mcfg.Enabled then
		return
	end
	local targetDuck = if pourEnv > 0.08 then mcfg.DuckDuringPour else 1
	local k = 1 - math.exp(-dt * (mcfg.DuckSmooth or 2.5))
	musicDuckMult += (targetDuck - musicDuckMult) * k
	applyMusicBusVolume()
end

function AudioController.IsMusicMuted(): boolean
	return musicMuted or musicUserVolume <= 0.001
end

function AudioController.GetMusicVolume(): number
	return musicUserVolume
end

function AudioController.SetMusicVolume(vol: number)
	if type(vol) ~= "number" or vol ~= vol then
		return
	end
	musicUserVolume = math.clamp(vol, 0, 1)
	if musicUserVolume > 0.001 and musicMuted then
		musicMuted = false
		local p = musicActivePlayer
		if p and p.IsPlaying then
			fadeAudioPlayer(p, musicActiveBaseVol, 0.25, false)
		end
	elseif musicUserVolume <= 0.001 then
		musicMuted = true
	end
	applyMusicBusVolume()
	player:SetAttribute("MusicVolume", musicUserVolume)
	player:SetAttribute("MusicMuted", musicMuted)
end

function AudioController.ToggleMusic(): boolean
	if musicMuted or musicUserVolume <= 0.001 then
		musicMuted = false
		if musicUserVolume <= 0.001 then
			musicUserVolume = 0.75
		end
	else
		musicMuted = true
	end
	applyMusicBusVolume()
	player:SetAttribute("MusicVolume", musicUserVolume)
	player:SetAttribute("MusicMuted", musicMuted)
	local p = musicActivePlayer
	if p and p.IsPlaying then
		fadeAudioPlayer(p, if musicMuted then 0 else musicActiveBaseVol, 0.35, false)
	end
	return not musicMuted
end

-- ===== Rahatlatıcı yüzeye duyarlı adım motoru =====

type CanalPool = {
	Part: BasePart?,
	IsBox: boolean,
	X: number,
	Z: number,
	Y: number,
	RadiusSq: number,
	HalfX: number,
	HalfZ: number,
}

local oasisWaterX = 0
local oasisWaterZ = 0
local oasisWaterY = 0
local oasisWaterR2 = AudioConfig.Dynamics.Footsteps.OasisWaterRadius ^ 2
local oasisGrassX = 0
local oasisGrassZ = 0
local oasisGrassR2 = AudioConfig.Dynamics.Footsteps.OasisGrassRadius ^ 2
local canalPools: { CanalPool } = {}

local footChar: Model? = nil
local footHum: Humanoid? = nil
local footRoot: BasePart? = nil
local footConns: { RBXScriptConnection } = {}
local stepAccum = 0
local lastStepTime = 0
local lastLandTime = 0
local stepRight = false
local lastFootSurface: string? = nil
local lastFootIndex: { [string]: number } = {}

-- Yatay yarıçap hesabı (dik silindirde yerel X dikeydir, çap Y/Z eksenindedir).
local function partHorizontalRadius(part: BasePart, useMax: boolean): number
	if part:IsA("Part") and part.Shape == Enum.PartType.Cylinder and math.abs(part.CFrame.XVector.Y) > 0.7 then
		local d = if useMax then math.max(part.Size.Y, part.Size.Z) else math.min(part.Size.Y, part.Size.Z)
		return d * 0.5
	end
	local d = if useMax then math.max(part.Size.X, part.Size.Z) else math.min(part.Size.X, part.Size.Z)
	return d * 0.5
end

local function cacheOasisBounds(oasis: Instance)
	local fcfg = AudioConfig.Dynamics.Footsteps
	local water = oasis:FindFirstChild("WaterArea") or oasis:FindFirstChild("Water")
	local waterR = fcfg.OasisWaterRadius
	if water and water:IsA("BasePart") then
		oasisWaterX = water.Position.X
		oasisWaterZ = water.Position.Z
		oasisWaterY = water.Position.Y
		waterR = partHorizontalRadius(water, false)
	else
		local pivot = if oasis:IsA("Model") then oasis:GetPivot().Position else Vector3.zero
		oasisWaterX, oasisWaterZ, oasisWaterY = pivot.X, pivot.Z, pivot.Y
	end
	oasisWaterR2 = waterR * waterR

	oasisGrassX = oasisWaterX
	oasisGrassZ = oasisWaterZ
	local grassR = fcfg.OasisGrassRadius
	local grass = oasis:FindFirstChild("GrassRing")
	if grass then
		if grass:IsA("BasePart") then
			oasisGrassX = grass.Position.X
			oasisGrassZ = grass.Position.Z
			local r = partHorizontalRadius(grass, true)
			if r > waterR then
				grassR = r
			end
		elseif grass:IsA("Model") then
			local cf, size = grass:GetBoundingBox()
			oasisGrassX = cf.Position.X
			oasisGrassZ = cf.Position.Z
			local r = math.max(size.X, size.Z) * 0.5
			if r > waterR then
				grassR = r
			end
		end
	end
	oasisGrassR2 = grassR * grassR
end

local function refreshCanalPools()
	table.clear(canalPools)
	local folder = structuresFolder
	if not folder then
		return
	end
	local fallbackR = AudioConfig.Dynamics.Footsteps.CanalWaterRadius
	local fallbackR2 = fallbackR * fallbackR
	for _, model in folder:GetChildren() do
		if not model:IsA("Model") then
			continue
		end
		local kind = model:GetAttribute("Kind")
		if kind ~= "Canal" and kind ~= "Channel" then
			continue
		end
		if model:GetAttribute("Connected") ~= true and model:GetAttribute("Working") ~= true then
			continue
		end
		local visual = model:FindFirstChild("Visual")
		local poolPart = (visual and (visual:FindFirstChild("FillArea") or visual:FindFirstChild("WaterPool") or visual:FindFirstChild("Water")))
			or model:FindFirstChild("FillArea")
			or model:FindFirstChild("WaterPool")
			or model:FindFirstChild("Water")
		if poolPart and poolPart:IsA("BasePart") then
			local isCyl = poolPart:IsA("Part") and poolPart.Shape == Enum.PartType.Cylinder
			if isCyl then
				local r = partHorizontalRadius(poolPart, true)
				table.insert(canalPools, {
					Part = poolPart,
					IsBox = false,
					X = poolPart.Position.X,
					Z = poolPart.Position.Z,
					Y = poolPart.Position.Y,
					RadiusSq = r * r,
					HalfX = 0,
					HalfZ = 0,
				})
			else
				table.insert(canalPools, {
					Part = poolPart,
					IsBox = true,
					X = poolPart.Position.X,
					Z = poolPart.Position.Z,
					Y = poolPart.Position.Y,
					RadiusSq = 0,
					HalfX = poolPart.Size.X * 0.5,
					HalfZ = poolPart.Size.Z * 0.5,
				})
			end
		else
			local pos = if model.PrimaryPart then model.PrimaryPart.Position else model:GetPivot().Position
			table.insert(canalPools, {
				Part = nil,
				IsBox = false,
				X = pos.X,
				Z = pos.Z,
				Y = pos.Y,
				RadiusSq = fallbackR2,
				HalfX = 0,
				HalfZ = 0,
			})
		end
	end
end

-- Yüzey algılama (sıfır tahsisat): 1) Su (vaha / bağlı kanal)  2) Çimen (vaha halkası / yeşillenen bölge)  3) Kum
local function detectSurface(rootPos: Vector3): string
	local fcfg = AudioConfig.Dynamics.Footsteps
	local rx, ry, rz = rootPos.X, rootPos.Y, rootPos.Z

	local dx = rx - oasisWaterX
	local dz = rz - oasisWaterZ
	if dx * dx + dz * dz <= oasisWaterR2 and math.abs(ry - oasisWaterY) <= fcfg.WaterMarginY then
		return "Water"
	end

	for i = 1, #canalPools do
		local pool = canalPools[i]
		local part = pool.Part
		if part and not part.Parent then
			continue
		end
		if math.abs(ry - pool.Y) <= fcfg.WaterMarginY then
			if pool.IsBox and part then
				local rel = part.CFrame:PointToObjectSpace(rootPos)
				if math.abs(rel.X) <= pool.HalfX and math.abs(rel.Z) <= pool.HalfZ then
					return "Water"
				end
			else
				local cdx = rx - pool.X
				local cdz = rz - pool.Z
				if cdx * cdx + cdz * cdz <= pool.RadiusSq then
					return "Water"
				end
			end
		end
	end

	local gdx = rx - oasisGrassX
	local gdz = rz - oasisGrassZ
	if gdx * gdx + gdz * gdz <= oasisGrassR2 then
		return "Grass"
	end

	if zoneController and zoneController.IsGreenAt and zoneController.IsGreenAt(rx, rz) then
		return "Grass"
	end

	return "Sand"
end

local function playFootstep(rootPos: Vector3, horizSpeed: number, mounted: boolean, isLanding: boolean)
	local pools = AudioConfig.FootstepPools
	if not pools then
		return
	end
	local surface = detectSurface(rootPos)
	local pool = pools[surface] or pools.Sand
	if not pool or #pool == 0 then
		return
	end
	if surface ~= lastFootSurface then
		lastFootSurface = surface
		if audioFolder then
			audioFolder:SetAttribute("FootSurface", surface)
		end
	end

	local count = #pool
	local idx = 1
	if count > 1 then
		local prev = lastFootIndex[surface] or 0
		idx = math.random(1, count - 1)
		if idx >= prev then
			idx += 1
		end
	end

	local fcfg = AudioConfig.Dynamics.Footsteps
	local volScale: number
	local pitchScale: number
	if isLanding then
		volScale = fcfg.LandVolume
		pitchScale = fcfg.LandPitch
	else
		stepRight = not stepRight
		local lrPitch = if stepRight then fcfg.RightPitch else fcfg.LeftPitch
		local speedRatio = horizSpeed / math.max(fcfg.SpeedRef, 1)
		volScale = math.clamp(fcfg.SpeedVolMin + (1 - fcfg.SpeedVolMin) * speedRatio, fcfg.SpeedVolMin, fcfg.SpeedVolMax)
		pitchScale = lrPitch
		if mounted then
			volScale *= fcfg.CamelVolume
			pitchScale *= fcfg.CamelPitch
		end
	end

	for offset = 0, count - 1 do
		local tryIdx = (idx - 1 + offset) % count + 1
		if playOneShot(pool[tryIdx], nil, volScale, pitchScale, false) then
			lastFootIndex[surface] = tryIdx
			return
		end
	end
end

-- Roblox'un sert varsayılan karakter yürüme/iniş seslerini temizce sustur (çift adım asla olmasın).
local function silenceDefaultStepSound(inst: Instance, silenced: { [Instance]: boolean })
	if silenced[inst] or not inst:IsA("Sound") then
		return
	end
	if inst.Name ~= "Running" and inst.Name ~= "Landing" then
		return
	end
	silenced[inst] = true
	inst.Volume = 0
	inst.SoundId = ""
	if inst.IsPlaying then
		inst:Stop()
	end
	table.insert(footConns, inst:GetPropertyChangedSignal("Volume"):Connect(function()
		if inst.Volume ~= 0 then
			inst.Volume = 0
		end
	end))
end

local function clearFootstepCharacter(removingChar: Model?)
	if removingChar and removingChar ~= footChar then
		return
	end
	for _, conn in footConns do
		conn:Disconnect()
	end
	table.clear(footConns)
	footChar = nil
	footHum = nil
	footRoot = nil
	stepAccum = 0
end

local function bindFootstepCharacter(character: Model)
	clearFootstepCharacter(nil)
	footChar = character
	local silenced: { [Instance]: boolean } = {}

	local function attachRoot(root: BasePart)
		footRoot = root
		for _, child in root:GetChildren() do
			silenceDefaultStepSound(child, silenced)
		end
	end

	local function attachHumanoid(hum: Humanoid)
		footHum = hum
		table.insert(footConns, hum.StateChanged:Connect(function(_oldState, newState)
			if newState == Enum.HumanoidStateType.Landed then
				if player:GetAttribute("Mounted") == true then
					return
				end
				local now = os.clock()
				if now - lastLandTime < AudioConfig.Dynamics.Footsteps.LandMinInterval then
					return
				end
				if footRoot and footRoot.Parent and footHum and footHum.Health > 0 then
					lastLandTime = now
					lastStepTime = now
					stepAccum = 0
					playFootstep(footRoot.Position, 0, false, true)
				end
			end
		end))
	end

	local existingRoot = character:FindFirstChild("HumanoidRootPart")
	if existingRoot and existingRoot:IsA("BasePart") then
		attachRoot(existingRoot)
	end
	local existingHum = character:FindFirstChildOfClass("Humanoid")
	if existingHum then
		attachHumanoid(existingHum)
	end

	for _, desc in character:GetDescendants() do
		silenceDefaultStepSound(desc, silenced)
	end

	-- RbxCharacterSounds spawn'dan kısa süre sonra Running/Landing eklerse anında sustur.
	table.insert(footConns, character.DescendantAdded:Connect(function(desc)
		if desc.Name == "HumanoidRootPart" and desc:IsA("BasePart") then
			attachRoot(desc)
		elseif desc:IsA("Humanoid") and not footHum then
			attachHumanoid(desc)
		else
			silenceDefaultStepSound(desc, silenced)
		end
	end))
end

local function updateFootsteps(dt: number)
	local hum = footHum
	local root = footRoot
	if not hum or not root or not root.Parent then
		return
	end
	if hum.Health <= 0 or hum.FloorMaterial == Enum.Material.Air then
		stepAccum = 0
		return
	end

	local vel = root.AssemblyLinearVelocity
	local vx, vz = vel.X, vel.Z
	local horizSpeed = math.sqrt(vx * vx + vz * vz)
	local fcfg = AudioConfig.Dynamics.Footsteps
	local mounted = player:GetAttribute("Mounted") == true
	local strideDist = if mounted then fcfg.CamelStepDistance else fcfg.StepDistance

	if horizSpeed < fcfg.MinSpeed then
		local idleCap = strideDist * fcfg.IdleCarry
		if stepAccum > idleCap then
			stepAccum = idleCap
		end
		return
	end

	local stepDt = math.min(dt, 0.1)
	stepAccum += horizSpeed * stepDt
	local minInterval = if mounted then fcfg.CamelMinInterval else fcfg.MinInterval
	local now = os.clock()
	if stepAccum >= strideDist and (now - lastStepTime) >= minInterval then
		stepAccum -= strideDist
		if stepAccum > strideDist then
			stepAccum = 0
		end
		lastStepTime = now
		playFootstep(root.Position, horizSpeed, mounted, false)
	end
end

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
	for _, spec in {
		{ Key = "Trickle", SoundName = "PourTrickle" },
		{ Key = "Stream", SoundName = "PourStream" },
		{ Key = "Heavy", SoundName = "PourHeavy" },
	} do
		local voice = makeVoice(spec.SoundName, AudioConfig.Sounds[spec.SoundName])
		voice.Player.Volume = 0
		table.insert(pourLayers, {
			Key = spec.Key,
			SoundName = spec.SoundName,
			Voice = voice,
			Weight = 0,
			Playing = false,
		})
		table.insert(toPreload, voice.Player)
	end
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

	-- Arka plan müziği için 2 crossfade deck'i (Music bus'ına bağlı)
	if AudioConfig.Music and AudioConfig.Music.Enabled then
		local musicDest: Instance = buses.Music or output
		for i = 1, 2 do
			local deck = Instance.new("AudioPlayer")
			deck.Name = "MusicDeck_" .. i
			deck.Volume = 0
			deck.Looping = false
			deck.Parent = audioFolder
			wireUp(deck, musicDest, audioFolder, "MusicDeckWire_" .. i)
			table.insert(musicDecks, deck)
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

	-- InputController'ı güvenle bağla (3 katmanlı döküm mikseri için anlık basılı tutma bilgisi)
	local okInput, mod = pcall(function()
		return require(script.Parent:WaitForChild("InputController", 5))
	end)
	if okInput then
		inputController = mod
	end

	-- ZoneController'ı geç bağla (döngüsel require olmadan adım yüzeyi yeşillik sorgusu)
	local okZone, zmod = pcall(function()
		return require(script.Parent:WaitForChild("ZoneController", 5))
	end)
	if okZone then
		zoneController = zmod
	end

	-- Yerel karakter adımları (varsayılan sert ayak sesini sustur + yüzeye duyarlı rahatlatıcı adım motoru)
	player.CharacterAdded:Connect(bindFootstepCharacter)
	player.CharacterRemoving:Connect(clearFootstepCharacter)
	if player.Character then
		bindFootstepCharacter(player.Character)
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
				local mp = AudioConfig.Dynamics.MountPitch or AudioConfig.Dynamics.TogglePitch
				playOneShot("MountToggle", nil, nil, if nowMounted then mp.On else mp.Off, false)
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

	-- Hata sesi ve deve çağırma bildirimi
	local Notify = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Notify") :: RemoteEvent
	Notify.OnClientEvent:Connect(function(payload)
		if type(payload) == "table" then
			if payload.Type == "Error" then
				playOneShot("Error", nil, nil, nil, false)
			elseif payload.Type == "Info" and payload.Key == "CamelRecalled" then
				playOneShot("ContainerFull", nil, 0.65, 1.12, false)
			end
		end
	end)

	-- Vaha ambiyansı (kapalıysa oluşturulmaz) ve yapı tarama
	task.spawn(function()
		local map = workspace:WaitForChild("Map")
		local oasis = map:WaitForChild("Oasis")
		local area = oasis:WaitForChild("WaterArea", 10) :: BasePart?
		oasisPos = if area then area.Position else oasis:GetPivot().Position
		cacheOasisBounds(oasis)
		oasis.ChildAdded:Connect(function(child)
			if child.Name == "WaterArea" or child.Name == "Water" or child.Name == "GrassRing" then
				cacheOasisBounds(oasis)
			end
		end)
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
		refreshCanalPools()
		updateWind()
	end)
	if windVoice and AudioConfig.Wind.Enabled then
		fadeLoop(windVoice, windTarget(), AudioConfig.Wind.FadeTime, true)
	end

	-- Arka plan müziği: gündüz/gece otomatik geçiş (ses düzeyi ve aç/kapa MusicUIController'dan yönetilir)
	if AudioConfig.Music and AudioConfig.Music.Enabled then
		player:SetAttribute("MusicVolume", musicUserVolume)
		player:SetAttribute("MusicMuted", false)
		task.delay(1.2, function()
			startNextMusicTrack(currentMusicMode(), AudioConfig.Music.FadeIn)
		end)
	end

	local sinceWind, sinceScan, sinceCanal, sinceMusicCheck = 0, 0, 0, 0
	RunService.Heartbeat:Connect(function(dt)
		if fillActive and os.clock() - fillLastIncrease > AudioConfig.FillStopDelay then
			setFillPlaying(false)
		end
		updatePourMixer(dt)
		updateFootsteps(dt)
		updateMusic(dt)
		sinceMusicCheck += dt
		if sinceMusicCheck >= 2 then
			sinceMusicCheck = 0
			if AudioConfig.Music and AudioConfig.Music.Enabled and musicMode ~= "" then
				local wanted = currentMusicMode()
				if wanted ~= musicMode then
					startNextMusicTrack(wanted, AudioConfig.Music.FadeIn)
				end
			end
		end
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
		sinceCanal += dt
		if sinceCanal >= AudioConfig.Dynamics.Footsteps.CanalScanInterval then
			sinceCanal = 0
			refreshCanalPools()
		end
	end)
end

return AudioController
