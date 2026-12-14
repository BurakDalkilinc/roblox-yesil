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
--   Bus           2D sesler için hedef bus: "SFX" | "UI" | "Chime" | "Ambience" | "Pour" | "Footsteps" (varsayılan "SFX")
--   MinInterval   aynı sesin art arda çalma aralığı (sn)
--   MaxVoices     tek seferlik havuz boyutu
--   Loop          döngü sesi mi
--   Emitter       3D ses için AudioEmitter mesafe eğrisi: { [uzaklık stud] = düzey çarpanı }
--   EQ            isteğe bağlı 3D ses EQ ayarları: { LowGain, MidGain, HighGain }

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
	-- İpeksi, berrak ve havadar su dökme bus'ı (AudioFader -> AudioEqualizer -> hafif AudioReverb -> MasterLimiter)
	Pour = {
		Volume = 0.96,
		EQ = { LowGain = 1.5, MidGain = -0.8, HighGain = -2.2 },
		Reverb = { DecayTime = 0.55, WetLevel = -19, DryLevel = 0 },
	},
	-- Rahatlatıcı, sıcak ve yumuşak adım bus'ı (AudioFader -> tiz törpüleyen EQ -> hafif havadar Reverb -> MasterLimiter)
	Footsteps = {
		Volume = 0.92,
		EQ = { LowGain = 1.5, MidGain = -1.2, HighGain = -4.5 },
		Reverb = { DecayTime = 0.38, WetLevel = -22, DryLevel = 0 },
	},
	-- Sıcak, yumuşak arka plan müziği bus'ı (su ve adım seslerini asla bastırmaz)
	Music = {
		Volume = 0.85,
		EQ = { LowGain = -1.0, MidGain = -1.5, HighGain = -3.0 },
	},
}

-- Arka plan müziği (APMOfficial ücretsiz lisanslı Roblox kütüphanesi)
AudioConfig.Music = {
	Enabled = true,
	FadeIn = 2.5, -- sn; yumuşak giriş
	FadeOut = 2.5, -- sn; yumuşak çıkış / gece-gündüz geçişi
	PauseBetween = 3.5, -- sn; parçalar arası kısa nefes
	DuckDuringPour = 0.72, -- su dökerken müziği hafifçe geri çek, ASMR su sesleri önde kalsın
	DuckSmooth = 2.5, -- 1/sn
	DayStart = 6, -- ClockTime >= 6 ve < 19.5 gündüz listesi
	NightStart = 19.5,
	LoadTimeout = 8, -- sn; yüklenemeyen parça atlanır
	MuteKey = Enum.KeyCode.N, -- M harita tuşuna ayrıldığı için müzik aç/kapa N tuşunda
	DayTracks = {
		{ Id = 9043853700, Name = "Holiday Guitar", Source = "APMOfficial", Volume = 0.22 },
		{ Id = 1842176789, Name = "Carefree", Source = "APMOfficial", Volume = 0.20 },
		{ Id = 1842634454, Name = "Springtime", Source = "APMOfficial", Volume = 0.20 },
		{ Id = 1838903796, Name = "Peacefulness", Source = "APMOfficial", Volume = 0.22 },
	},
	NightTracks = {
		{ Id = 1838199820, Name = "Silent Valley", Source = "APMOfficial", Volume = 0.22 },
		{ Id = 1844433775, Name = "Strange Cloud", Source = "APMOfficial", Volume = 0.20 },
	},
	LobbyTracks = {
		{ Id = 1839661586, Name = "Daisy Flower Guitar", Source = "APMOfficial", Volume = 0.20 },
		{ Id = 9043853700, Name = "Holiday Guitar", Source = "APMOfficial", Volume = 0.18 },
	},
}

-- 3D döngüler (fıskiye, pompa) için varsayılan tiz yumuşatma EQ'su
AudioConfig.Loop3DEQ = {
	LowGain = 0.5,
	MidGain = 0,
	HighGain = -3.5,
}

-- Kap başına 3 katmanlı dinamik döküm profilleri (ContainersConfig.List + Nozzle + Default)
-- Trickle: ince parıltılı şırıltı | Stream: havadar bahçe akışı | Heavy: dolgun basınçlı gövde
-- Pitch: akış temel perdesi | Volume: genel düzey çarpanı | WetScale/WetPitch: zemin ıslanma damlacığı ölçeği
-- TailPitch: bırakış son damla perdesi | EmptyPitch: kap boşaldı oyuk ses perdesi
AudioConfig.PourProfiles = {
	Spoon = { Trickle = 0.85, Stream = 0.10, Heavy = 0.00, Pitch = 1.22, Volume = 0.78, WetScale = 0.70, WetPitch = 1.12, TailPitch = 1.24, EmptyPitch = 1.28 },
	Cup = { Trickle = 0.78, Stream = 0.26, Heavy = 0.00, Pitch = 1.12, Volume = 0.86, WetScale = 0.80, WetPitch = 1.08, TailPitch = 1.15, EmptyPitch = 1.18 },
	Bottle = { Trickle = 0.38, Stream = 0.70, Heavy = 0.05, Pitch = 1.06, Volume = 0.94, WetScale = 0.88, WetPitch = 1.04, TailPitch = 1.08, EmptyPitch = 1.10 },
	Bucket = { Trickle = 0.26, Stream = 0.78, Heavy = 0.24, Pitch = 0.98, Volume = 1.00, WetScale = 1.00, WetPitch = 1.00, TailPitch = 1.00, EmptyPitch = 0.98 },
	WateringCan = { Trickle = 0.42, Stream = 0.86, Heavy = 0.10, Pitch = 1.03, Volume = 1.00, WetScale = 1.08, WetPitch = 1.03, TailPitch = 1.06, EmptyPitch = 1.02 },
	Jerrycan = { Trickle = 0.20, Stream = 0.76, Heavy = 0.38, Pitch = 0.94, Volume = 1.04, WetScale = 1.05, WetPitch = 0.97, TailPitch = 0.96, EmptyPitch = 0.92 },
	Barrel = { Trickle = 0.14, Stream = 0.58, Heavy = 0.68, Pitch = 0.86, Volume = 1.08, WetScale = 1.14, WetPitch = 0.92, TailPitch = 0.88, EmptyPitch = 0.82 },
	TankCart = { Trickle = 0.12, Stream = 0.52, Heavy = 0.84, Pitch = 0.82, Volume = 1.14, WetScale = 1.20, WetPitch = 0.88, TailPitch = 0.84, EmptyPitch = 0.76 },
	Nozzle = { Trickle = 0.26, Stream = 0.62, Heavy = 0.74, Pitch = 0.92, Volume = 1.12, WetScale = 1.18, WetPitch = 0.98, TailPitch = 0.98, EmptyPitch = 0.94 },
	Default = { Trickle = 0.35, Stream = 0.70, Heavy = 0.15, Pitch = 1.00, Volume = 0.95, WetScale = 0.95, WetPitch = 1.00, TailPitch = 1.00, EmptyPitch = 1.00 },
}

-- Dinamik perde, akor ve yumuşak geçiş ayarları
AudioConfig.Dynamics = {
	-- Doldururken doluluk oranına (0..1) göre yükselen perde
	FillPitch = { Min = 0.86, Max = 1.24 },
	-- 3 katmanlı sürekli su dökme mikseri (PourTrickle + PourStream + PourHeavy)
	PourMixer = {
		FadeIn = 0.08, -- sn; yumuşak akış başlangıcı
		FadeOut = 0.14, -- sn; görsel TailDrainTime (0.14 sn) ile uyumlu süzülüş
		GapGrace = 0.22, -- sn; tuş basılıyken yürürken kısa bölge boşluğunda akışı kesip yeniden başlatma
		LayerSmooth = 10, -- 1/sn; katmanlar arası çapraz geçiş hızı
		FillSmooth = 7, -- 1/sn; Water/Capacity azalma yumuşatması
		EmptyPitchLift = 0.09, -- kap boşaldıkça perde artışı (gerçek kap gibi hafif tizleşme)
		EmptyTrickleBoost = 0.18, -- kap azaldıkça ince şırıltı oranı artışı
		EmptyHeavyDrop = 0.22, -- kap azaldıkça dolgun gövdenin incelmesi
		BreathHz = 1.35, -- Hz; uzun dökümde tekdüzeliği kıran hafif organik nefes
		BreathPitchAmp = 0.018, -- ±perde nefes genliği
		BreathVolAmp = 0.04, -- ±düzey nefes genliği
		WetLocalMargin = 8, -- stud; yerel dökümde PourWet profili bu menzil içinde uygulanır
		SpeedMin = 0.45,
		SpeedMax = 2.4,
	},
	-- Döküm bırakılınca (su kalmışsa ve en az MinHold döküldüyse) 2 damlalı süzülme kuyruğu
	PourTail = {
		MinHold = 0.15, -- sn; çok kısa dokunuşta kuyruk damlası çalmaz
		Delays = { 0.03, 0.13 }, -- sn; görsel 0.14 sn kuyruk süzülmesiyle uyumlu
		Speeds = { 1.18, 0.96 }, -- hafif alçalan 2 berrak damla
		Volumes = { 0.85, 0.56 },
	},
	-- Hızlı yeşillendirmede pentatonik yükselen pop kombosu (geriye dönük uyumluluk)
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
	-- Hortum aç/kapa ve deve bin/in perde ayrımı
	TogglePitch = { On = 1.22, Off = 0.94 },
	MountPitch = { On = 1.05, Off = 0.90 },
	-- Rahatlatıcı, yüzeye duyarlı adım motoru (AudioController)
	Footsteps = {
		MinSpeed = 1.2, -- stud/sn; bu yatay hızın altında adım çalmaz
		StepDistance = 4.6, -- stud; yaya sakin adım mesafesi (yüksek hızda bile telaşsız)
		CamelStepDistance = 5.8, -- stud; devede ağırbaşlı, sakin adım aralığı
		MinInterval = 0.24, -- sn; hızlı yürüyüş yükseltmelerinde makine tüfeği tıklaması olmasın
		CamelMinInterval = 0.30, -- sn; devede en kısa adım aralığı
		LeftPitch = 0.97, -- sol/sağ ayak arası ince doğal perde farkı
		RightPitch = 1.03,
		SpeedRef = 16, -- stud/sn; temel yürüyüş hızı referansı
		SpeedVolMin = 0.72, -- yavaş yürürken fısıltı gibi yumuşak
		SpeedVolMax = 1.08, -- hızlı koşuda bile kulak tırmalamayan üst sınır
		CamelPitch = 0.84, -- devede daha sıcak ve tok tını
		CamelVolume = 0.92,
		LandVolume = 0.72, -- inişte tek yumuşak adım düzeyi
		LandPitch = 0.92, -- inişte hafif tok perde
		LandMinInterval = 0.28, -- sn; arka arkaya iniş titreşimini engeller
		IdleCarry = 0.35, -- dururken birikmiş mesafeyi bu orana kıs (yeniden başlarken doğal gecikme)
		-- Yüzey algılama yarıçapları / yedekleri (harita parçası yoksa kullanılır)
		OasisWaterRadius = 18, -- stud (Map.Oasis.WaterArea yarıçapı)
		OasisGrassRadius = 30, -- stud (Map.Oasis.GrassRing dış yarıçapı)
		CanalWaterRadius = 8, -- stud (bağlı kanal havuzu yedek yarıçapı)
		WaterMarginY = 10, -- stud; yaya ve deve binicisi için dikey su toleransı
		CanalScanInterval = 0.5, -- sn; bağlı kanal havuzu önbelleği yenileme aralığı
	},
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
	-- 3 katmanlı su dökme döngüleri (2D, Pour bus; PourProfiles ile çapraz karışır)
	-- Katman 1: ince, berrak, parıltılı şırıltı (Spoon, Cup + üst hava parıltısı)
	PourTrickle = {
		Id = 9126175737,
		Source = "Water Dribble Trickle In Bath Cu Clean Drippy 3 (SFX), ProSoundEffects",
		Bus = "Pour",
		Volume = 0.44,
		Speed = 1.0,
		Loop = true,
	},
	-- Katman 2: havadar, ferahlatıcı bahçe sulama akışı (Bottle, Bucket, WateringCan, Jerrycan)
	PourStream = {
		Id = 9120564947,
		Source = "Watering Can Large Plastic 3 (SFX), ProSoundEffects",
		Bus = "Pour",
		Volume = 0.42,
		Speed = 1.0,
		Loop = true,
	},
	-- Katman 3: dolgun, sıcak, basınçlı su gövdesi (Barrel, TankCart, Nozzle)
	PourHeavy = {
		Id = 9126195443,
		Source = "Water Movement Splashing Drips Bathtub Constant 5 (SFX), ProSoundEffects",
		Bus = "Pour",
		Volume = 0.40,
		Speed = 0.92,
		Loop = true,
	},
	-- Zemin ıslanma damlacıkları (3D; basılı dökümde yumuşak organik serpinti, tekrarlayan başlangıç atağı yok)
	PourWet = {
		Id = 9120542082,
		Source = "Water Drips Leaf Small Single Drops 16 (SFX), ProSoundEffects",
		Volume = 0.16,
		Speed = 1.06,
		PitchJitter = 0.14,
		VolumeJitter = 0.12,
		RandomStart = 0.45,
		MinInterval = 0.75,
		MaxVoices = 4,
		Emitter = { [0] = 1, [35] = 0.52, [95] = 0 },
		EQ = { LowGain = 0.5, MidGain = -1.2, HighGain = -2.5 },
	},
	-- Döküm bırakış son damla kuyruğu (2D, Pour bus; 2 damlalı alçalan süzülme)
	PourTail = {
		Id = 9120543413,
		Source = "Water Drips Leaf Small Splatting Drops 8 (SFX), ProSoundEffects",
		Bus = "Pour",
		Volume = 0.32,
		Speed = 1.0,
		PitchJitter = 0.05,
		VolumeJitter = 0.06,
		MinInterval = 0.14,
		MaxVoices = 4,
	},
	-- Kap dökerken boşaldı geri bildirimi (2D, SFX bus; sıcak, yumuşak oyuk kap tınısı)
	ContainerEmpty = {
		Id = 9114611730,
		Source = "Glass Pot Set Down 21 (SFX), ProSoundEffects",
		Bus = "SFX",
		Volume = 0.40,
		Speed = 1.0,
		PitchJitter = 0.04,
		VolumeJitter = 0.05,
		MinInterval = 0.35,
		MaxVoices = 2,
	},
	-- Dökme: geriye dönük uyumluluk için hafif temiz su damlacığı (3D)
	Pour = {
		Id = 9117944686,
		Source = "Puddle Impact Small Footsteps 17 (SFX), ProSoundEffects",
		Volume = 0.26,
		Speed = 1.06,
		PitchJitter = 0.12,
		VolumeJitter = 0.10,
		MinInterval = 0.55,
		MaxVoices = 4,
		Emitter = { [0] = 1, [40] = 0.55, [110] = 0 },
	},
	-- Geriye dönük uyumluluk: basılı dökümde çalmaz, sadece doğrudan çağrılırsa (3D)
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
	-- Deveye binme / inme (2D; yumuşak eyer/kumaş yerleşme sesi, keskin kırbaç/swish yok)
	MountToggle = {
		Id = 9113824230,
		Source = "Cloth Movement 24 (SFX), ProSoundEffects",
		Bus = "SFX",
		Volume = 0.22,
		Speed = 0.96,
		PitchJitter = 0.04,
		VolumeJitter = 0.05,
		MinInterval = 0.24,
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
	-- Adım sesleri: yumuşak, sıcak ve yüzeye göre ayrışan çoklu havuzlar (2D, Footsteps bus)
	-- Kum adımları (ipeksi, sıcak ve boğuk çöl kumu)
	StepSand1 = {
		Id = 98912102275037,
		Source = "Sand Footstep (Creator Store)",
		Bus = "Footsteps",
		Volume = 0.21,
		Speed = 0.96,
		PitchJitter = 0.05,
		VolumeJitter = 0.07,
		MinInterval = 0.12,
		MaxVoices = 3,
	},
	StepSand2 = {
		Id = 139482312225716,
		Source = "Sand Footstep 3 (Creator Store)",
		Bus = "Footsteps",
		Volume = 0.21,
		Speed = 0.98,
		PitchJitter = 0.05,
		VolumeJitter = 0.07,
		MinInterval = 0.12,
		MaxVoices = 3,
	},
	StepSand3 = {
		Id = 9118768193,
		Source = "Sand Impacts 5 (SFX), ProSoundEffects",
		Bus = "Footsteps",
		Volume = 0.17,
		Speed = 1.08,
		PitchJitter = 0.05,
		VolumeJitter = 0.07,
		MinInterval = 0.12,
		MaxVoices = 3,
	},
	StepSand4 = {
		Id = 9114165561,
		Source = "Dragon Footsteps 7 (SFX), ProSoundEffects",
		Bus = "Footsteps",
		Volume = 0.18,
		Speed = 1.30,
		PitchJitter = 0.05,
		VolumeJitter = 0.07,
		MinInterval = 0.12,
		MaxVoices = 3,
	},
	-- Çimen adımları (yumuşak, taze ve huzurlu çimen hışırtısı)
	StepGrass1 = {
		Id = 82667401006591,
		Source = "walk_grass_right (Creator Store)",
		Bus = "Footsteps",
		Volume = 0.22,
		Speed = 0.98,
		PitchJitter = 0.05,
		VolumeJitter = 0.07,
		MinInterval = 0.12,
		MaxVoices = 3,
	},
	StepGrass2 = {
		Id = 106672010112184,
		Source = "walk_grass_left (Creator Store)",
		Bus = "Footsteps",
		Volume = 0.22,
		Speed = 1.00,
		PitchJitter = 0.05,
		VolumeJitter = 0.07,
		MinInterval = 0.12,
		MaxVoices = 3,
	},
	StepGrass3 = {
		Id = 102870135066164,
		Source = "crouch_grass_right (Creator Store)",
		Bus = "Footsteps",
		Volume = 0.24,
		Speed = 1.02,
		PitchJitter = 0.05,
		VolumeJitter = 0.07,
		MinInterval = 0.12,
		MaxVoices = 3,
	},
	-- Su adımları (hafif, duru ve serinletici sığ su şıpırtısı)
	StepWater1 = {
		Id = 9117942768,
		Source = "Puddle Impact Small Footsteps 1 (SFX), ProSoundEffects",
		Bus = "Footsteps",
		Volume = 0.18,
		Speed = 1.02,
		PitchJitter = 0.05,
		VolumeJitter = 0.07,
		MinInterval = 0.12,
		MaxVoices = 4,
	},
	StepWater2 = {
		Id = 9117943121,
		Source = "Puddle Impact Small Footsteps 2 (SFX), ProSoundEffects",
		Bus = "Footsteps",
		Volume = 0.18,
		Speed = 1.04,
		PitchJitter = 0.05,
		VolumeJitter = 0.07,
		MinInterval = 0.12,
		MaxVoices = 4,
	},
	StepWater3 = {
		Id = 9117943083,
		Source = "Puddle Impact Small Footsteps 3 (SFX), ProSoundEffects",
		Bus = "Footsteps",
		Volume = 0.17,
		Speed = 1.00,
		PitchJitter = 0.05,
		VolumeJitter = 0.07,
		MinInterval = 0.12,
		MaxVoices = 4,
	},
	StepWater4 = {
		Id = 9117943470,
		Source = "Puddle Impact Small Footsteps 5 (SFX), ProSoundEffects",
		Bus = "Footsteps",
		Volume = 0.18,
		Speed = 1.06,
		PitchJitter = 0.05,
		VolumeJitter = 0.07,
		MinInterval = 0.12,
		MaxVoices = 4,
	},
}

-- Yüzeye göre adım ses havuzları (AudioController aynı klibi art arda çalmaz)
AudioConfig.FootstepPools = {
	Sand = { "StepSand1", "StepSand2", "StepSand3", "StepSand4" },
	Grass = { "StepGrass1", "StepGrass2", "StepGrass3" },
	Water = { "StepWater1", "StepWater2", "StepWater3", "StepWater4" },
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
