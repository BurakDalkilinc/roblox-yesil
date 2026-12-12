-- AudioConfig (G27): ses Id'leri, düzeyleri ve ses sınırları. Sesler istemcide `AudioController` ile çalar.
-- Hepsi Roblox Creator Store'daki "Pro Sound Effects" (yükleyen: ProSoundEffects) ücretsiz ses kütüphanesindendir.
-- Düzey (Volume) 0..1+ arası AudioPlayer.Volume değeridir. Denge sayısı değildir, kulakla ayarlanır.
--
-- Alanlar:
--   Id          Roblox ses Id'si (rbxassetid)
--   Source      kaynak adı (rapor ve izlenebilirlik için)
--   Volume      AudioPlayer.Volume
--   Speed       AudioPlayer.PlaybackSpeed (perde ve hız birlikte değişir)
--   MinInterval aynı sesin art arda çalma aralığı (sn). Daha sık istek yok sayılır.
--   MaxVoices   aynı anda çalabilecek en çok kopya (tek seferlik sesler için havuz boyutu)
--   Loop        döngü sesi mi
--   Emitter     3D ses için AudioEmitter'ın mesafe eğrisi: { [uzaklık stud] = düzey çarpanı }

local AudioConfig = {}

AudioConfig.Sounds = {
	-- Su doldurma şıpırtısı (2D, döngü; Water artarken çalar)
	Fill = {
		Id = 9117643084,
		Source = "Plastic Water Jug Glugs 1 (SFX), ProSoundEffects",
		Volume = 0.35,
		Speed = 1,
		Loop = true,
	},
	-- Dökme: döküm noktasında kısa sıçrama (3D)
	Pour = {
		Id = 9125703162,
		Source = "Mud Puddle Splash Shallow Water Impacts Hits 19 (SFX), ProSoundEffects",
		Volume = 0.7,
		Speed = 1,
		MinInterval = 0.45, -- G32: basılı dökümde tik başına üst üste binmesin
		MaxVoices = 4,
		Emitter = { [0] = 1, [40] = 0.55, [110] = 0 },
	},
	-- Yeşillenme "pop"u: döküm başına bir kez, döküm noktasında (3D)
	Pop = {
		Id = 9112751536,
		Source = "Bubble Bloop High Pitched Cute 1 (SFX), ProSoundEffects",
		Volume = 0.5,
		Speed = 1,
		MinInterval = 0.25,
		MaxVoices = 3,
		Emitter = { [0] = 1, [40] = 0.5, [110] = 0 },
	},
	-- Bölge tamamlandı: yakındaysa 3D, uzaktaysa daha sessiz 2D
	Complete = {
		Id = 9116163448,
		Source = "Key Dings Metal Clinking 9 (SFX), ProSoundEffects",
		Volume = 1,
		Speed = 1,
		MinInterval = 0.3,
		MaxVoices = 2,
		Emitter = { [0] = 1, [60] = 0.8, [150] = 0 },
	},
	-- Bölge tamamlandı, uzaktaki bölge: aynı ses, 2D ve daha sessiz
	CompleteFar = {
		Id = 9116163448,
		Source = "Key Dings Metal Clinking 9 (SFX), ProSoundEffects",
		Volume = 0.3,
		Speed = 1,
		MinInterval = 0.3,
		MaxVoices = 1,
	},
	-- Satın alma (kap, geliştirme, deve, yapı kurma/yükseltme, boru) (2D)
	Purchase = {
		Id = 9113849651,
		Source = "Coin Throws 3 (SFX), ProSoundEffects",
		Volume = 0.6,
		Speed = 1,
		MinInterval = 0.12,
		MaxVoices = 2,
	},
	-- G35: yeni kap geldi (3D, kabı tutanın yerinde). Yeni asset yok: "Pop" sesinin daha tiz hali.
	ContainerNew = {
		Id = 9112751536,
		Source = "Bubble Bloop High Pitched Cute 1 (SFX), ProSoundEffects",
		Volume = 0.55,
		Speed = 1.25,
		MinInterval = 0.3,
		MaxVoices = 2,
		Emitter = { [0] = 1, [30] = 0.5, [90] = 0 },
	},
	-- G35: Carry / Fill Speed geliştirmesi (3D). Yeni asset yok: "Complete" dinginin kısa, tiz hali.
	UpgradeShine = {
		Id = 9116163448,
		Source = "Key Dings Metal Clinking 9 (SFX), ProSoundEffects",
		Volume = 0.4,
		Speed = 1.6,
		MinInterval = 0.3,
		MaxVoices = 2,
		Emitter = { [0] = 1, [30] = 0.5, [90] = 0 },
	},
	-- G37: yapı kurulurken yerden yükselme (3D). Yeni asset yok: "Error" taş sesinin alçak, ağır hali. Öneri: gerçek bir "toprak gümbürtüsü".
	StructureBuild = {
		Id = 9118619557,
		Source = "Rock Impacts 18 (SFX), ProSoundEffects",
		Volume = 0.8,
		Speed = 0.55,
		MinInterval = 0.2,
		MaxVoices = 3,
		Emitter = { [0] = 1, [50] = 0.5, [150] = 0 },
	},
	-- G37: yapı kaldırılırken batma (3D): aynı ses, biraz daha tiz ve kısık.
	StructureRemove = {
		Id = 9118619557,
		Source = "Rock Impacts 18 (SFX), ProSoundEffects",
		Volume = 0.5,
		Speed = 0.8,
		MinInterval = 0.2,
		MaxVoices = 2,
		Emitter = { [0] = 1, [40] = 0.5, [120] = 0 },
	},
	-- G37: boru döşenirken metal "tink" (3D). Yeni asset yok: "Complete" sesinin çok tiz hali.
	PipeLay = {
		Id = 9116163448,
		Source = "Key Dings Metal Clinking 9 (SFX), ProSoundEffects",
		Volume = 0.35,
		Speed = 1.9,
		MinInterval = 0.12,
		MaxVoices = 3,
		Emitter = { [0] = 1, [40] = 0.5, [110] = 0 },
	},
	-- Hata: yumuşak "tık" (2D). Sadece Notify "Error" bildiriminde.
	Error = {
		Id = 9118619557,
		Source = "Rock Impacts 18 (SFX), ProSoundEffects",
		Volume = 0.5,
		Speed = 0.8,
		MinInterval = 0.25,
		MaxVoices = 1,
	},
	-- Çöl rüzgârı (2D döngü)
	Wind = {
		Id = 9113286969,
		Source = "Barstow Wind Light Blustery Low Howl 2 (SFX), ProSoundEffects",
		Volume = 0.2, -- AudioController bunu mesafeye göre çarpar
		Speed = 1,
		Loop = true,
	},
	-- G41: yağmur (2D döngü). Düzey AudioController.SetRain ile yağmur seviyesine (0..1) göre kayar.
	Rain = {
		Id = 6657181480,
		Source = "Rain loop (Creator Store 8803148010, ROGIRL_ROCATMYTH)",
		Volume = 0.5,
		Speed = 1,
		Loop = true,
	},
	-- G42: kum fırtınası rüzgâr uğultusu (2D döngü). Rüzgâr ambiyansıyla aynı kayıt, sadece fırtınada ve daha yüksek.
	-- Düzey AudioController.SetStorm ile fırtına seviyesine (0..1) göre kayar.
	Storm = {
		Id = 9113286969,
		Source = "Barstow Wind Light Blustery Low Howl 2 (SFX), ProSoundEffects",
		Volume = 0.6,
		Speed = 0.9,
		Loop = true,
	},
	-- Vaha ambiyansı: akan su (3D döngü, vaha merkezinde)
	OasisWater = {
		Id = 9120552671,
		Source = "Waterfall Steady Stream 2 (SFX), ProSoundEffects",
		Enabled = false, -- kullanıcı sürekli "fışş" sesini sevmedi (G27 dinleme), kapalı
		Volume = 0.35,
		Speed = 1,
		Loop = true,
		Emitter = { [0] = 1, [45] = 0.5, [130] = 0 },
	},
	-- Vaha ambiyansı: kuşlar (3D döngü, vaha merkezinde)
	OasisBirds = {
		Id = 9112832297,
		Source = "Mountain Birds 2 (SFX), ProSoundEffects",
		Enabled = false, -- "Heavy Air" kayıtı uğultu yapıyor, kullanıcı sevmedi (G27 dinleme), kapalı
		Volume = 0.3,
		Speed = 1,
		Loop = true,
		Emitter = { [0] = 1, [55] = 0.5, [140] = 0 },
	},
	-- Fıskiye (3D döngü, çalışan yapıda)
	Sprinkler = {
		Id = 9120591870,
		Source = "Water Spray Metal 3 (SFX), ProSoundEffects",
		Volume = 0.25,
		Speed = 1,
		Loop = true,
		Emitter = { [0] = 1, [30] = 0.5, [80] = 0 },
	},
	-- Pompa (3D döngü, çalışan yapıda)
	Pump = {
		Id = 9116609549,
		Source = "Metal Drinking Fountain 7 (SFX), ProSoundEffects",
		Volume = 0.25,
		Speed = 1,
		Loop = true,
		Emitter = { [0] = 1, [25] = 0.5, [70] = 0 },
	},
}

-- Doldurma: Water bu süre artmazsa döngü durur
AudioConfig.FillStopDelay = 0.45

-- Yeşillenme pop'u dökümden bu kadar sonra çalar (karo dalgası yetişsin)
AudioConfig.PopDelay = 0.22

-- Bölge tamamlandı: oyuncu bu mesafeden yakındaysa 3D, değilse 2D (daha sessiz)
AudioConfig.CompleteNearDistance = 150

-- Rüzgâr: vahaya uzaklıkla düzey çarpanı (kumda daha belirgin). Yakın = vahada, uzak = çölün içinde.
AudioConfig.Wind = {
	Enabled = false, -- kullanıcı sürekli "fışş" sesini sevmedi (G27 dinleme), kapalı
	NearDistance = 30, -- stud; bu mesafeden yakın: NearScale
	FarDistance = 220, -- bu mesafeden uzak: FarScale
	NearScale = 0.35,
	FarScale = 1,
	UpdateInterval = 0.3,
	FadeTime = 0.8, -- düzey geçişi (sn)
}

-- Yapı döngüleri (fıskiye, pompa): kameraya bu mesafeden yakınsa ve Working ise, en yakın MaxLoops yapı için çalar
AudioConfig.StructureLoops = {
	CullDistance = 70,
	MaxLoops = 3, -- tür başına
	ScanInterval = 0.5,
}

-- Genel
AudioConfig.MasterVolume = 1

return table.freeze(AudioConfig)
