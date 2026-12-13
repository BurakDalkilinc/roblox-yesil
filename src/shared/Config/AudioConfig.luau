-- AudioConfig (G27 + ses cilası): ses Id'leri, düzeyleri, DSP bus ayarları ve dinamik kurallar.
-- Sesler istemcide `AudioController` ile Roblox Audio API üzerinden çalar.
-- Tüm yeni ve mevcut efektler Roblox Creator Store'daki ücretsiz "Pro Sound Effects" kütüphanesindendir
-- (Rain döngüsü hariç, mevcut G41 kaydı korunur).
--
-- Alanlar:
--   Id            Roblox ses Id'si (rbxassetid)
--   Source        kaynak adı (izlenebilirlik için)
--   Volume        AudioPlayer.Volume
--   Speed         AudioPlayer.PlaybackSpeed tabanı
--   PitchJitter   her çalmada ±oran perde çeşitlemesi (robotik tekrarı önler)
--   VolumeJitter  her çalmada ±oran düzey çeşitlemesi
--   Bus           2D sesler için hedef bus: "SFX" | "UI" | "Chime" | "Ambience" (varsayılan "SFX")
--   MinInterval   aynı sesin art arda çalma aralığı (sn)
--   MaxVoices     tek seferlik havuz boyutu
--   Loop          döngü sesi mi
--   Emitter       3D ses için AudioEmitter mesafe eğrisi: { [uzaklık stud] = düzey çarpanı }

local AudioConfig = {}

-- DSP miks ve bus ayarları (AudioController:Init kurar)
AudioConfig.Buses = {
	MasterCompressor = {
		Threshold = -6,
		Ratio = 4,
		Attack = 0.01,
		Release = 0.12,
	},
	SFX = {
		Volume = 1.0,
		EQ = { LowGain = 0.5, MidGain = 1.0, HighGain = -2.0 },
	},
	UI = {
		Volume = 0.9,
		EQ = { LowGain = -1.0, MidGain = 1.0, HighGain = -1.5 },
	},
	Chime = {
		Volume = 1.0,
		Reverb = { DecayTime = 1.15, WetLevel = -13, DryLevel = 0 },
	},
	Ambience = {
		Volume = 0.9,
		EQ = { LowGain = 0.5, MidGain = 0, HighGain = -4.0 },
	},
}

-- Dinamik perde, akor ve yumuşak geçiş ayarları
AudioConfig.Dynamics = {
	-- Doldururken doluluk oranına (0..1) göre yükselen perde
	FillPitch = { Min = 0.86, Max = 1.24 },
	-- Sürekli su dökme akışı (basılı tutarken)
	PourLoop = {
		FadeIn = 0.08,
		FadeOut = 0.16,
		RateRef = 10,
		SpeedMin = 1.18, -- küçük kap: ince, daha tiz akış
		SpeedMax = 0.86, -- büyük kap / hortum: dolgun, daha tok akış
		VolMin = 0.55,
		VolMax = 1.15,
	},
	-- Hızlı yeşillendirmede pentatonik yükselen pop kombosu
	PopCombo = {
		Window = 1.4,
		Steps = { 1.00, 1.06, 1.12, 1.19, 1.26, 1.33, 1.41 },
	},
	-- Döngü giriş/çıkış yumuşatması (tık/patlama olmadan)
	LoopFade = { In = 0.10, Out = 0.22 },
	-- Bölge tamamlanınca 3 notalı yükselen armonik akor
	CompleteChord = {
		Delays = { 0, 0.09, 0.18 },
		Speeds = { 0.95, 1.18, 1.42 },
		Volumes = { 0.95, 0.78, 0.65 },
	},
	-- Kap %100 dolunca 2 notalı parlak sinyal
	FullChime = {
		Delays = { 0, 0.08 },
		Speeds = { 1.22, 1.52 },
		Volumes = { 0.72, 0.62 },
	},
	-- Satın alma parıltı katmanı (madeni para üstüne hafif tiz ışıltı)
	PurchaseLayer = {
		Delay = 0.06,
		Speed = 1.55,
		Volume = 0.30,
	},
	-- Binek ve hortum aç/kapa perde ayrımı
	TogglePitch = { On = 1.22, Off = 0.94 },
}

AudioConfig.Sounds = {
	-- Su doldurma şıpırtısı (2D, döngü; Water artarken çalar, doldukça tizleşir)
	Fill = {
		Id = 9117643084,
		Source = "Plastic Water Jug Glugs 1 (SFX), ProSoundEffects",
		Bus = "SFX",
		Volume = 0.36,
		Speed = 1,
		Loop = true,
	},
	-- Sürekli su dökme akışı (2D, döngü; basılı dökümde su akarken yumuşakça çalar)
	PourLoop = {
		Id = 9126198525,
		Source = "Water Pour Leaf Small Stream Dripping Splatting 2 (SFX), ProSoundEffects",
		Bus = "Ambience",
		Volume = 0.42,
		Speed = 1,
		Loop = true,
	},
	-- Dökme: döküm noktasında hafif su sıçraması (3D)
	Pour = {
		Id = 9125703162,
		Source = "Mud Puddle Splash Shallow Water Impacts Hits 19 (SFX), ProSoundEffects",
		Volume = 0.42,
		Speed = 1.04,
		PitchJitter = 0.12,
		VolumeJitter = 0.10,
		MinInterval = 0.55,
		MaxVoices = 4,
		Emitter = { [0] = 1, [40] = 0.55, [110] = 0 },
	},
	-- Yeşillenme "pop"u: döküm noktasında kombo perdeli (3D)
	Pop = {
		Id = 9112751536,
		Source = "Bubble Bloop High Pitched Cute 1 (SFX), ProSoundEffects",
		Volume = 0.52,
		Speed = 1,
		PitchJitter = 0.04,
		VolumeJitter = 0.08,
		MinInterval = 0.22,
		MaxVoices = 4,
		Emitter = { [0] = 1, [40] = 0.5, [110] = 0 },
	},
	-- Bölge tamamlandı: 3 notalı armonik akor (yakındaysa 3D)
	Complete = {
		Id = 9116163448,
		Source = "Key Dings Metal Clinking 9 (SFX), ProSoundEffects",
		Volume = 0.92,
		Speed = 1,
		MinInterval = 0.25,
		MaxVoices = 6,
		Emitter = { [0] = 1, [60] = 0.8, [150] = 0 },
	},
	-- Bölge tamamlandı, uzaktaki bölge: 2D yankılı akor (Chime bus)
	CompleteFar = {
		Id = 9116163448,
		Source = "Key Dings Metal Clinking 9 (SFX), ProSoundEffects",
		Bus = "Chime",
		Volume = 0.30,
		Speed = 1,
		MinInterval = 0.25,
		MaxVoices = 4,
	},
	-- Kap %100 doldu sinyali (2D, Chime bus)
	ContainerFull = {
		Id = 9116163448,
		Source = "Key Dings Metal Clinking 9 (SFX), ProSoundEffects",
		Bus = "Chime",
		Volume = 0.42,
		Speed = 1.25,
		MinInterval = 0.4,
		MaxVoices = 4,
	},
	-- Satın alma (2D, Chime bus + parıltı katmanı)
	Purchase = {
		Id = 9113849651,
		Source = "Coin Throws 3 (SFX), ProSoundEffects",
		Bus = "Chime",
		Volume = 0.56,
		Speed = 1.04,
		PitchJitter = 0.05,
		VolumeJitter = 0.06,
		MinInterval = 0.12,
		MaxVoices = 3,
	},
	-- G35: yeni kap geldi (3D)
	ContainerNew = {
		Id = 9112751536,
		Source = "Bubble Bloop High Pitched Cute 1 (SFX), ProSoundEffects",
		Volume = 0.56,
		Speed = 1.25,
		PitchJitter = 0.04,
		MinInterval = 0.3,
		MaxVoices = 2,
		Emitter = { [0] = 1, [30] = 0.5, [90] = 0 },
	},
	-- G35: Carry / Fill Speed geliştirmesi (3D)
	UpgradeShine = {
		Id = 9116163448,
		Source = "Key Dings Metal Clinking 9 (SFX), ProSoundEffects",
		Volume = 0.44,
		Speed = 1.55,
		PitchJitter = 0.05,
		MinInterval = 0.25,
		MaxVoices = 3,
		Emitter = { [0] = 1, [30] = 0.5, [90] = 0 },
	},
	-- G37: yapı kurulurken toprak/ahşap yerleşme sesi (3D)
	StructureBuild = {
		Id = 9120947086,
		Source = "Wood Pound Dirt Banging Two Poles 13 (SFX), ProSoundEffects",
		Volume = 0.78,
		Speed = 0.85,
		PitchJitter = 0.08,
		VolumeJitter = 0.08,
		MinInterval = 0.18,
		MaxVoices = 3,
		Emitter = { [0] = 1, [50] = 0.55, [150] = 0 },
	},
	-- G37: yapı kaldırılırken batma (3D)
	StructureRemove = {
		Id = 9118619557,
		Source = "Rock Impacts 18 (SFX), ProSoundEffects",
		Volume = 0.45,
		Speed = 0.82,
		PitchJitter = 0.08,
		MinInterval = 0.2,
		MaxVoices = 2,
		Emitter = { [0] = 1, [40] = 0.5, [120] = 0 },
	},
	-- G37: boru döşenirken metal "tink" (3D)
	PipeLay = {
		Id = 9116163448,
		Source = "Key Dings Metal Clinking 9 (SFX), ProSoundEffects",
		Volume = 0.34,
		Speed = 1.85,
		PitchJitter = 0.09,
		VolumeJitter = 0.08,
		MinInterval = 0.10,
		MaxVoices = 4,
		Emitter = { [0] = 1, [40] = 0.5, [110] = 0 },
	},
	-- Hata: yumuşak, tok "tık" (2D, UI bus)
	Error = {
		Id = 9118619557,
		Source = "Rock Impacts 18 (SFX), ProSoundEffects",
		Bus = "UI",
		Volume = 0.36,
		Speed = 0.72,
		PitchJitter = 0.05,
		MinInterval = 0.25,
		MaxVoices = 1,
	},
	-- UI düğme / sekme tıklaması (sıcak ahşap dokunuşu)
	UIClick = {
		Id = 9114775028,
		Source = "Hanger Wooded On Off 3 (SFX), ProSoundEffects",
		Bus = "UI",
		Volume = 0.24,
		Speed = 1.55,
		PitchJitter = 0.07,
		VolumeJitter = 0.06,
		MinInterval = 0.05,
		MaxVoices = 3,
	},
	-- UI panel açılma sesi (hafif hava geçişi)
	UIOpen = {
		Id = 9119690582,
		Source = "Swish 2 (SFX), ProSoundEffects",
		Bus = "UI",
		Volume = 0.18,
		Speed = 1.75,
		PitchJitter = 0.05,
		MinInterval = 0.08,
		MaxVoices = 2,
	},
	-- UI panel kapanma sesi
	UIClose = {
		Id = 9119690582,
		Source = "Swish 2 (SFX), ProSoundEffects",
		Bus = "UI",
		Volume = 0.14,
		Speed = 1.35,
		PitchJitter = 0.05,
		MinInterval = 0.08,
		MaxVoices = 2,
	},
	-- Deveye binme / inme (2D)
	MountToggle = {
		Id = 9119690582,
		Source = "Swish 2 (SFX), ProSoundEffects",
		Bus = "SFX",
		Volume = 0.28,
		Speed = 1.15,
		PitchJitter = 0.06,
		MinInterval = 0.22,
		MaxVoices = 2,
	},
	-- Hortum takma / bırakma (2D)
	HoseToggle = {
		Id = 9114775028,
		Source = "Hanger Wooded On Off 3 (SFX), ProSoundEffects",
		Bus = "SFX",
		Volume = 0.32,
		Speed = 1.18,
		PitchJitter = 0.05,
		MinInterval = 0.18,
		MaxVoices = 2,
	},
	-- Çöl rüzgârı (2D döngü)
	Wind = {
		Id = 9113286969,
		Source = "Barstow Wind Light Blustery Low Howl 2 (SFX), ProSoundEffects",
		Bus = "Ambience",
		Volume = 0.2,
		Speed = 1,
		Loop = true,
	},
	-- G41: yağmur (2D döngü)
	Rain = {
		Id = 6657181480,
		Source = "Rain loop (Creator Store 8803148010, ROGIRL_ROCATMYTH)",
		Bus = "Ambience",
		Volume = 0.46,
		Speed = 1,
		Loop = true,
	},
	-- G42: kum fırtınası rüzgâr uğultusu (2D döngü)
	Storm = {
		Id = 9113286969,
		Source = "Barstow Wind Light Blustery Low Howl 2 (SFX), ProSoundEffects",
		Bus = "Ambience",
		Volume = 0.54,
		Speed = 0.9,
		Loop = true,
	},
	-- Vaha ambiyansı: kullanıcı sürekli "fışş" sesini sevmediği için kapalı kalır
	OasisWater = {
		Id = 9120552671,
		Source = "Waterfall Steady Stream 2 (SFX), ProSoundEffects",
		Enabled = false,
		Volume = 0.35,
		Speed = 1,
		Loop = true,
		Emitter = { [0] = 1, [45] = 0.5, [130] = 0 },
	},
	OasisBirds = {
		Id = 9112832297,
		Source = "Mountain Birds 2 (SFX), ProSoundEffects",
		Enabled = false,
		Volume = 0.3,
		Speed = 1,
		Loop = true,
		Emitter = { [0] = 1, [55] = 0.5, [140] = 0 },
	},
	-- Fıskiye (3D döngü, çalışan yapıda)
	Sprinkler = {
		Id = 9120591870,
		Source = "Water Spray Metal 3 (SFX), ProSoundEffects",
		Volume = 0.22,
		Speed = 1,
		Loop = true,
		Emitter = { [0] = 1, [30] = 0.5, [80] = 0 },
	},
	-- Pompa (3D döngü, çalışan yapıda)
	Pump = {
		Id = 9116609549,
		Source = "Metal Drinking Fountain 7 (SFX), ProSoundEffects",
		Volume = 0.22,
		Speed = 1,
		Loop = true,
		Emitter = { [0] = 1, [25] = 0.5, [70] = 0 },
	},
}

-- Doldurma: Water bu süre artmazsa döngü yumuşakça durur
AudioConfig.FillStopDelay = 0.45

-- Yeşillenme pop'u dökümden bu kadar sonra çalar (karo dalgası yetişsin)
AudioConfig.PopDelay = 0.22

-- Bölge tamamlandı: oyuncu bu mesafeden yakındaysa 3D, değilse 2D (daha sessiz)
AudioConfig.CompleteNearDistance = 150

-- Rüzgâr: kullanıcı sürekli "fışş" sesini sevmediği için kapalı kalır
AudioConfig.Wind = {
	Enabled = false,
	NearDistance = 30,
	FarDistance = 220,
	NearScale = 0.35,
	FarScale = 1,
	UpdateInterval = 0.3,
	FadeTime = 0.8,
}

-- Yapı döngüleri (fıskiye, pompa)
AudioConfig.StructureLoops = {
	CullDistance = 70,
	MaxLoops = 3,
	ScanInterval = 0.5,
}

-- Genel
AudioConfig.MasterVolume = 1

return table.freeze(AudioConfig)
