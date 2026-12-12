-- AudioController (G27): oyundaki tüm sesler buradan çalar (istemci). Eski `Sound` nesnesi yok, Audio API var:
--   2D ses: AudioPlayer -> Wire -> AudioDeviceOutput
--   3D ses: AudioPlayer -> Wire -> AudioEmitter (anchored gizli parçada). Dinleyici motorun varsayılan AudioListener'ı
--           (SoundService.ListenerLocation = Camera).
-- Yeni remote yok: Water / PourSeq / Completed / Notify Error / mevcut satın alma sonuçları dinlenir.
-- Ayarlar `AudioConfig`'tedir. Sayaçlar `SoundService/GameAudio` attribute'larındadır (Played_<ad>, Blocked_<ad>) (test için).
--
-- Dışarıya açılan fonksiyonlar (nokta ile çağrılır, `:` değil):
--   AudioController.PlayAt(name, position, delay?)   3D tek seferlik ses
--   AudioController.Play2D(name)                     2D tek seferlik ses
--   AudioController.PlayComplete(center)             bölge tamamlandı (yakınsa 3D, uzaksa sessiz 2D)
--   AudioController.Purchase()                       satın alma sesi + küçük yaprak parçacığı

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
}

local AudioController = {}

local audioFolder: Folder -- SoundService/GameAudio (2D oyuncular, tel, çıkış)
local worldFolder: Folder -- workspace/ClientAudio (3D ses parçaları)
local output: AudioDeviceOutput
local voices: { [string]: { Voice } } = {} -- tek seferlik ses havuzları
local lastPlay: { [string]: number } = {}
local started = false

-- ===== Altyapı =====

local function bump(prefix: string, name: string)
	local key = prefix .. "_" .. name
	audioFolder:SetAttribute(key, (audioFolder:GetAttribute(key) or 0) + 1)
end

local function assetOf(def): string
	return "rbxassetid://" .. tostring(def.Id)
end

-- def'e göre bir ses kopyası kurar. 3D ise (def.Emitter varsa) gizli bir parçada AudioEmitter'a bağlanır.
local function makeVoice(name: string, def): Voice
	local p = Instance.new("AudioPlayer")
	p.Name = name
	p.Asset = assetOf(def)
	p.Volume = def.Volume * AudioConfig.MasterVolume
	p.PlaybackSpeed = def.Speed or 1
	p.Looping = def.Loop == true

	local wire = Instance.new("Wire")
	wire.Name = name .. "Wire"
	wire.SourceInstance = p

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
		wire.TargetInstance = emitter
		p.Parent = part
		wire.Parent = part
		part.Parent = worldFolder
	else
		wire.TargetInstance = output
		p.Parent = audioFolder
		wire.Parent = audioFolder
	end
	return { Name = name, Player = p, Part = part, BusyUntil = 0 }
end

local function playVoice(voice: Voice, def, position: Vector3?, volumeScale: number?)
	if position and voice.Part then
		voice.Part.Position = position
	end
	voice.Player.Volume = def.Volume * AudioConfig.MasterVolume * (volumeScale or 1)
	voice.Player.TimePosition = 0
	voice.Player:Play()
	local length = voice.Player.TimeLength
	if length <= 0 then
		length = 1
	end
	voice.BusyUntil = os.clock() + length / (def.Speed or 1) + 0.05
end

-- Tek seferlik ses: aralık ve en çok kopya sınırı uygulanır. Çalındıysa true.
local function playOneShot(name: string, position: Vector3?, volumeScale: number?): boolean
	if not started then
		return false
	end
	local def = AudioConfig.Sounds[name]
	local pool = voices[name]
	if not def or not pool then
		return false
	end
	local now = os.clock()
	local last = lastPlay[name]
	if last and now - last < (def.MinInterval or 0) then
		bump("Blocked", name)
		return false
	end
	for _, voice in pool do
		if now >= voice.BusyUntil then
			lastPlay[name] = now
			playVoice(voice, def, position, volumeScale)
			bump("Played", name)
			return true
		end
	end
	bump("Blocked", name)
	return false
end

-- ===== Dışa açılan çağrılar =====

function AudioController.PlayAt(name: string, position: Vector3, delay: number?)
	if delay and delay > 0 then
		task.delay(delay, playOneShot, name, position, nil)
	else
		playOneShot(name, position, nil)
	end
end

function AudioController.Play2D(name: string)
	playOneShot(name, nil, nil)
end

function AudioController.PlayComplete(center: Vector3)
	local char = player.Character
	local rootPart = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local near = true
	if rootPart then
		near = (rootPart.Position - center).Magnitude <= AudioConfig.CompleteNearDistance
	end
	if near then
		playOneShot("Complete", center, nil)
	else
		-- Uzaktaki bölge: aynı ses, 2D ve daha sessiz (ayrı havuz)
		playOneShot("CompleteFar", nil, nil)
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
	playOneShot("Purchase", nil, nil)
	leafBurst()
end

-- ===== Döngüler =====

-- Doldurma: Water artarken döngü çalar, artış durunca durur.
local fillVoice: Voice? = nil
local fillLast: number? = nil -- son Water değeri
local fillLastIncrease = 0

local function setFillPlaying(on: boolean)
	local voice = fillVoice
	if not voice then
		return
	end
	if on and not voice.Player.IsPlaying then
		voice.Player.TimePosition = 0
		voice.Player:Play()
		bump("Played", "Fill")
	elseif not on and voice.Player.IsPlaying then
		voice.Player:Stop()
	end
end

local function onWaterChanged()
	local water = player:GetAttribute("Water")
	if type(water) ~= "number" then
		return
	end
	if fillLast ~= nil and water > fillLast then
		fillLastIncrease = os.clock()
		setFillPlaying(true)
	end
	fillLast = water
end

-- Rüzgâr: 2D döngü, düzey vahaya uzaklığa göre kayar (kumda daha belirgin).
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
	TweenService:Create(voice.Player, TweenInfo.new(AudioConfig.Wind.FadeTime, Enum.EasingStyle.Linear), { Volume = windTarget() }):Play()
end

-- G41: yağmur döngüsü (2D). level 0..1: düzey = Volume x level, 0'da durur. WeatherController çağırır.
local rainVoice: Voice? = nil

function AudioController.SetRain(level: number)
	local voice = rainVoice
	if not voice then
		return
	end
	if level <= 0.01 then
		if voice.Player.IsPlaying then
			voice.Player:Stop()
		end
		return
	end
	voice.Player.Volume = AudioConfig.Sounds.Rain.Volume * AudioConfig.MasterVolume * level
	if not voice.Player.IsPlaying then
		voice.Player.TimePosition = 0
		voice.Player:Play()
		bump("Played", "Rain")
	end
end

-- G42: kum fırtınası uğultusu (2D). level 0..1, SetRain ile aynı kural. WeatherController çağırır.
local stormVoice: Voice? = nil

function AudioController.SetStorm(level: number)
	local voice = stormVoice
	if not voice then
		return
	end
	if level <= 0.01 then
		if voice.Player.IsPlaying then
			voice.Player:Stop()
		end
		return
	end
	voice.Player.Volume = AudioConfig.Sounds.Storm.Volume * AudioConfig.MasterVolume * level
	if not voice.Player.IsPlaying then
		voice.Player.TimePosition = 0
		voice.Player:Play()
		bump("Played", "Storm")
	end
end

-- Fıskiye / pompa: çalışan ve yakın yapılar için (tür başına en çok MaxLoops) 3D döngü.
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
	local camPos = camera.CFrame.Position
	for kind, active in structureLoops do
		-- Aday: çalışan ve yakın yapılar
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
		-- Artık istenmeyenleri bırak
		for model, voice in active do
			if not wanted[model] or not model.Parent then
				voice.Player:Stop()
				active[model] = nil
				table.insert(loopPool[kind], voice)
			end
		end
		-- Yenileri ata
		for model in wanted do
			if not active[model] then
				local voice = table.remove(loopPool[kind])
				if voice then
					if voice.Part and model:IsA("Model") and model.PrimaryPart then
						voice.Part.Position = model.PrimaryPart.Position
					end
					voice.Player.TimePosition = math.random() * math.max(voice.Player.TimeLength - 0.1, 0)
					voice.Player:Play()
					bump("Played", kind)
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

	-- Tek seferlik havuzlar (havuz boyutu = MaxVoices)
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
	table.insert(toPreload, fillVoice.Player)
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

	-- Doldurma
	player:GetAttributeChangedSignal("Water"):Connect(onWaterChanged)
	fillLast = player:GetAttribute("Water")

	-- Hata sesi: sadece Notify "Error"
	local Notify = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Notify") :: RemoteEvent
	Notify.OnClientEvent:Connect(function(payload)
		if type(payload) == "table" and payload.Type == "Error" then
			playOneShot("Error", nil, nil)
		end
	end)

	-- Vaha ambiyansı (3D döngü, vaha merkezinde) ve rüzgâr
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
			voice.Player:Play()
			bump("Played", name)
		end
		structuresFolder = map:WaitForChild("Structures")
		updateWind()
	end)
	if windVoice and AudioConfig.Wind.Enabled then
		windVoice.Player:Play()
		bump("Played", "Wind")
	end

	local sinceWind, sinceScan = 0, 0
	RunService.Heartbeat:Connect(function(dt)
		if fillVoice and fillVoice.Player.IsPlaying and os.clock() - fillLastIncrease > AudioConfig.FillStopDelay then
			setFillPlaying(false)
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
	end)
end

return AudioController
