--!strict
-- Genel oyun sabitleri.

local GameConfig = {
	-- Su sadece döküm noktasına bu mesafedeki karolara gider (stud, G14). G24: en büyük tek döküm (Tank Cart + Carry 5 = 54 su,
	-- karo başına 0.375 su ile 144 karo) bölge içinde tam daireye sığar (28 stud = ~154 karo).
	PourRadius = 28,
	-- G25: oyuncu dökümü sadece döküm noktasının bu mesafesinde (stud) dolmamış karo varsa kabul edilir, yoksa "NoDrySand".
	-- Islak diskin boyu kadar: ıslak/yeşil yere dökünce uzaktaki kuru karolar yeşillenmez. Su yine PourRadius içinde dağılır.
	DryCheckRadius = 6,
	PourRange = 6, -- karakterin bölge sınırına mesafe toleransı (stud)
	CompletionBonusRatio = 0.4, -- bölge tamamlanınca ihtiyacın bu oranı kadar bonus Yaprak (G24: 150 x 0.4 = 60)
	CompletionThreshold = 0.9, -- bölge, ihtiyacın bu oranı dökülünce tamamlanır (G10)
	IncomeInterval = 1, -- pasif gelir ödeme aralığı (sn, G22)
	ZoneIncome = 0.02, -- G24: tamamlanmış her bölgenin pasif geliri (Leaves/sn, her bölgede aynı ve küçük)
	AutosaveInterval = 120, -- saniye
	-- G32: Pour basılı tutuldukça su sabit hızla akar. Sunucu her istekte en çok birikmiş hakkı döker
	-- (PourRate x geçen süre, en çok PourRate x PourTick x 2). İstemci basılıyken PourTick aralıkla istek yollar.
	PourRate = 10, -- su/sn; dökme hızı (Tank Cart + Carry 5 = 54 su ~5.4 sn)
	PourTick = 0.25, -- sn; basılıyken istek aralığı (sunucu da bu adımla döker)
	StartingContainer = "Spoon",
	BaseWalkSpeed = 16, -- yürüyüş hızı geliştirmesinin tabanı (G11)

	-- Harita (G09)
	ZoneCellSize = 80, -- bir bölge hücresinin kenarı (stud)
	ZoneTileSize = 4, -- karo kenarı (stud); hücre / karo = kenar başına karo sayısı
	ZoneSignMaxDistance = 90, -- bölge tabelasının görünme mesafesi (stud)
	ZoneSignMaxVisible = 2, -- G26: aynı anda görünen en çok tabela (içinde durulan bölge, sonra tamamlanmamış, sonra yakın)
	ZoneSignInterval = 0.4, -- G26: tabela seçimi kontrol sıklığı (sn)
	ConnectedToastWindow = 15, -- G26: "Connected!" toast'u oyuncunun son kurma isteğinden en çok bu kadar sn sonra çıkar
	PlacementInputGrace = 0.4, -- G26: yerleştirme modu açılınca bu kadar sn Place/Cancel girdisi yok sayılır (telefonda ilk dokunuş iptali)
	ZoneTileChunkSize = 5, -- karo durumu bu kenarlıktaki parçalarla yayınlanır (teknik, G10)

	-- Karo yeşillenmesi (G04, G10; istemcide çizilir)
	SandColor = Color3.fromRGB(237, 203, 137),
	WetSandColor = Color3.fromRGB(168, 128, 78), -- kısmen dolu karonun en koyu tonu
	WetSandMinBlend = 0.3, -- az ıslak karo da görünsün: kısmi ton en az bu oranda ıslak kuma kayar
	GrassColors = {
		Color3.fromRGB(96, 200, 70),
		Color3.fromRGB(80, 184, 62),
		Color3.fromRGB(112, 214, 84),
		Color3.fromRGB(64, 170, 72),
		Color3.fromRGB(130, 222, 92),
	},
	TileTweenTime = 0.4, -- bir karonun renk geçişi (sn)
	TileWaveSpeed = 60, -- döküm dalgasının yayılma hızı (stud/sn)
	PourWaveTime = 0.5, -- döküm dalgasında en uzun gecikme (sn)
	CompleteWaveTime = 1.2, -- tamamlanma dalgasının toplam süresi (sn)
	-- G18b: otomasyon suyu (pompa, fıskiye) karo yayınını bölge başına en çok bu aralıkta bir yapar (sn).
	-- Veri ve kayıt hemen güncellenir; oyuncu dökümü ve tamamlanma bekleyen karoları hemen yayınlar.
	AutoPublishInterval = 3,
	-- G18b (istemci): otomasyon karoları dalgasız, anında boyanır. Kameraya bu mesafeden (stud) yakın
	-- bölgelerde dolan karonun çimen öbeği yine büyüyerek çıkar, uzakta animasyonsuz.
	AutoAnimDistance = 250,
	-- G25 (istemci): bölge ilerlemesi (hedefe oranı) Threshold'u geçince kalan kuru karolar Color'a boyanır.
	-- Tek seferlik mesh yazısı (eşik geçilince ve karo dolunca), her karede yazılmaz (G18b).
	DryHint = {
		Threshold = 0.75,
		Color = Color3.fromRGB(250, 170, 80), -- kumdan daha sıcak/turuncu ton
	},

	-- Bölge zemini (G15, istemci): bölge başına tek low-poly EditableMesh yüzeyi.
	-- Yükseklikler kum zemininin (Y = 0) üstündedir. Oyuncu kumda yürür, yüzey görseldir.
	ZoneGround = {
		MeshEnabled = true, -- false: her bölge yedek düz parçayla çizilir (yedek yol testi)
		BaseHeight = 0.12, -- en alçak köşe; sunucu bitkileri bu yüksekliğe diker
		HeightJitter = 0.22, -- köşe yüksekliği BaseHeight .. BaseHeight + bu
		CornerJitter = 0.9, -- köşelerin yatay kayması (stud), kare kenarları kırar (< ZoneTileSize / 2)
		Seed = 7331, -- köşe ve köşegen tohumu (dünya koordinatından; komşu bölgelerin kenarı aynı)
		PopFlash = 0.45, -- dolan karo kısa süre bu oranda açık renge parlar
		FallbackThickness = 0.2, -- yedek düz parçanın kalınlığı
	},

	-- Döküm efekti (G12, istemci, havuzlu): sıçrama + zeminde genişleyen ıslak disk.
	PourFx = {
		PoolSize = 8, -- eşzamanlı efekt sayısı (döngüsel yeniden kullanım)
		MinInterval = 0.5, -- G32: bölge başına sıçrama + ıslak disk en çok bu aralıkta (sn); basılı dökümde her tikte değil
		SplashMin = 6, -- en az parçacık
		SplashPerSqrtWater = 1.5, -- sqrt(dökülen su) başına ek parçacık
		SplashMax = 30,
		SplashColor = Color3.fromRGB(90, 205, 235),
		RingMinRadius = 3, -- stud; tek karo değişse de görünür
		RingPerSqrtWater = 0.6, -- sqrt(dökülen su) başına ek yarıçap
		RingMaxRadius = 14,
		RingStartScale = 0.35, -- başlangıç boyutu (son yarıçapın oranı)
		RingTime = 1.4, -- sn
		RingColor = Color3.fromRGB(105, 78, 48),
		RingStartTransparency = 0.45,
		RingHeight = 0.12, -- disk kalınlığı
		RingLift = 0.1, -- karonun üstünden yükseklik (z-fight olmasın)
	},

	-- Çimen öbekleri (G12, istemci, dolu karolara). Öbek = tek WedgePart, çiçek = tek Ball.
	Tufts = {
		BudgetPerZone = 150, -- bölge başına öbek + çiçek parçası üst sınırı
		TileFraction = 0.8, -- bütçenin bu oranı kadar karo öbek alır (kalanı çiçeğe ayrılır)
		FlowerFraction = 0.2, -- öbekli karoların bu oranına çiçek eklenir (bütçeyle sınırlı)
		Overhang = 1.6, -- öbek merkezi karo kenarını en çok bu kadar aşar (stud)
		Size = { Min = 1.0, Max = 1.9 }, -- öbek boyu
		Colors = {
			Color3.fromRGB(58, 150, 62),
			Color3.fromRGB(88, 190, 64),
			Color3.fromRGB(140, 226, 96),
			Color3.fromRGB(110, 205, 80),
		},
		FlowerSize = 0.8,
		GrowTime = 0.35, -- öbeğin büyüyerek çıkma süresi
		-- G23: kameraya uzak bölgelerin öbekleri oluşturulmaz/silinir (parça sayısı ve çizim yükü). Mesafe: kameradan bölge merkezine (stud).
		-- Bölge merkezi uzaklığı ShowDistance içindeyse öbekler açılır, HideDistance'tan uzaksa kapanır (aradaki bant titremeyi önler).
		ShowDistance = 170,
		HideDistance = 210,
		VisibilityInterval = 0.5, -- sn, kontrol sıklığı (her karede değil)
		RebuildPerStep = 48, -- açılırken kare başına en çok bu kadar karo öbeği kurulur
	},

	-- G33: grafik cilası (sadece görünüş, istemci ağırlıklı). Oyun kuralına dokunmaz.
	Visuals = {
		-- Yeni bitki türleri (sunucuda kurulur, ZoneService): renk çeşitliliği ve uzun ot
		PlantTint = 0.12, -- bitki renginin kanal başına en çok bu oranda sapması (tohumlu)
		TallGrassBlades = 5,
		GrassBladeColors = {
			Color3.fromRGB(120, 205, 70),
			Color3.fromRGB(165, 205, 70),
			Color3.fromRGB(90, 185, 80),
		},
		-- Rüzgârda sallanma (WindController): sadece yakındaki bitkiler, en çok MaxPlants model, Hz sıklığıyla
		Wind = {
			Enabled = true,
			Distance = 70, -- kameradan bu uzaklıktaki bitkiler sallanır (stud)
			MaxPlants = 30, -- aynı anda sallanan en çok bitki modeli (en yakınlar)
			Hz = 15, -- güncelleme sıklığı
			Amplitude = 0.035, -- radyan; en büyük eğim
			Speed = 1.3, -- dalga hızı
			Wavelength = 60, -- stud; dalganın uzayda yayılımı
			RescanInterval = 1, -- sn; yakın bitki listesi yenileme
		},
		-- Kuru kumda taş / dal / kemik (ZoneController, yeşillenince kaybolur). Öbek gizlemeyle aynı uzaklık kuralı.
		Rubble = {
			Enabled = true,
			ShowDistance = 130, -- bölge merkezi kameraya bu kadar yakınsa detaylar kurulur (stud)
			HideDistance = 165, -- bundan uzaksa kaldırılır
			TileFraction = 0.10, -- kuru karoların bu oranında bir detay (tohumlu)
			StickFraction = 0.30, -- detayların bu oranı kuru dal
			BoneFraction = 0.06, -- detayların bu oranı kemik
			RockColors = {
				Color3.fromRGB(160, 130, 100),
				Color3.fromRGB(140, 112, 88),
				Color3.fromRGB(184, 156, 120),
			},
			StickColor = Color3.fromRGB(110, 78, 50),
			BoneColor = Color3.fromRGB(240, 232, 210),
			RockSize = { Min = 0.5, Max = 1.4 },
		},
	},

	-- Tamamlanma kutlaması ve bitkilerin büyüyerek çıkışı (G12, istemci)
	CompleteFx = {
		LeafCount = 40,
		SparkleCount = 30,
		Height = 5, -- bölge ortasının üstünde
		LeafColors = { Color3.fromRGB(120, 225, 80), Color3.fromRGB(70, 190, 70), Color3.fromRGB(255, 220, 90) },
		PlantGrowTime = 0.7, -- bir bitkinin büyüme süresi
		PlantGrowSpread = 1.2, -- bitkilerin başlama gecikmesi 0..bu kadar
		PlantStartScale = 0.05,
	},

	-- G27: satın almada karakterden yükselen küçük yaprak parçacığı (istemci, tek yayıcı, telefonda ucuz)
	PurchaseFx = {
		LeafCount = 8,
		Height = 3, -- kök parçanın üstünde (stud)
		LeafColors = { Color3.fromRGB(120, 225, 80), Color3.fromRGB(70, 190, 70), Color3.fromRGB(255, 220, 90) },
		Lifetime = { Min = 0.9, Max = 1.4 },
		Speed = { Min = 6, Max = 11 },
		Size = 0.7,
	},

	-- Bitkiler (G04, sunucuda oluşur). G12: halka başına karışım (Ring attribute'u).
	-- Weights: tür ağırlıkları (Tree, Bush, Flower, Palm, FruitTree). Halka 3 (M3) için buraya [3] eklenir.
	PlantSets = {
		[1] = {
			Count = { Min = 12, Max = 19 },
			Weights = { Tree = 1, Bush = 1, Flower = 1, TallGrass = 1, Shrub = 0.8, Bloom = 0.8 },
			SizeScale = 1,
		},
		[2] = {
			Count = { Min = 14, Max = 20 },
			Weights = { Tree = 1, Bush = 0.5, Flower = 1, Palm = 1.2, FruitTree = 0.8, TallGrass = 0.9, Shrub = 0.7, Bloom = 0.8 },
			SizeScale = 1.35,
		},
		[3] = {
			Count = { Min = 16, Max = 22 },
			Weights = { Tree = 0.6, Bush = 0.3, Flower = 0.8, Palm = 1.6, FruitTree = 1.4, TallGrass = 0.8, Shrub = 0.6, Bloom = 0.8 },
			SizeScale = 1.6,
		},
		[4] = {
			Count = { Min = 18, Max = 24 },
			Weights = { Tree = 0.5, Bush = 0.25, Flower = 0.8, Palm = 1.7, FruitTree = 1.6, TallGrass = 0.8, Shrub = 0.6, Bloom = 0.8 },
			SizeScale = 1.8,
		},
		[5] = {
			Count = { Min = 20, Max = 26 },
			Weights = { Tree = 0.4, Bush = 0.2, Flower = 0.8, Palm = 1.8, FruitTree = 1.8, TallGrass = 0.8, Shrub = 0.6, Bloom = 0.8 },
			SizeScale = 2.0,
		},
	},
	FruitColors = {
		Color3.fromRGB(235, 60, 50),
		Color3.fromRGB(255, 165, 30),
		Color3.fromRGB(255, 220, 60),
	},
	PalmFrondCount = 6,
	PlantMargin = 5, -- bölge kenarından uzaklık (stud)
	PlantMinSpacing = 7, -- bitkiler arası en az mesafe (stud)
	TrunkColor = Color3.fromRGB(139, 94, 60),
	LeafColors = {
		Color3.fromRGB(70, 180, 60),
		Color3.fromRGB(46, 150, 66),
		Color3.fromRGB(104, 205, 80),
	},
	FlowerColors = {
		Color3.fromRGB(255, 50, 120),
		Color3.fromRGB(255, 200, 0),
		Color3.fromRGB(170, 70, 255),
		Color3.fromRGB(255, 120, 20),
		Color3.fromRGB(40, 170, 255),
	},
	FlowerBloomSize = 1.4, -- çiçek başı çapı (Ball şekli tek çap kullanır; G07'de 0.7 -> 1.4)
	FlowerStemHeight = { Min = 2.2, Max = 3.4 },
	FlowerStemWidth = 0.35,

	-- G28: kamera (istemci). Oyun hep birinci şahıs (StarterPlayer.CameraMode = LockFirstPerson).
	-- Yerleştirme modunda kamera oyuncunun üstüne, aşağı bakan açıya çıkar ve onu izler.
	Camera = {
		PlacementHeight = 46, -- stud; oyuncunun üstünde
		PlacementBack = 26, -- stud; oyuncunun gerisinde (yatay), aşağı ~60° bakış
		PlacementZoom = { Min = 0.6, Max = 1.6, Step = 0.1 }, -- tekerlek / iki parmak çarpanı (yükseklik ve geri)
		TweenTime = 0.35, -- sn; kuşbakışına çıkış ve birinci şahsa dönüş
		MountOffset = Vector3.new(0, 0.4, 0.6), -- devedeyken Humanoid.CameraOffset (stud): biraz yukarı ve geri, devenin başı görünsün
	},

	-- G28: elde kap modelleri (istemci). Modeller ReplicatedStorage/Assets/Containers/<ContainerId>.
	-- Her modelde Handle parçası, Grip (tutma) ve Spout (ağız) attachment'ları var.
	-- Hold: "Hand" sağ elde, "Chest" iki elle göğüs önünde, "Push" önde itilir (HumanoidRootPart'a göre).
	-- World: üçüncü şahısta Grip'in eldeki / kökteki konumu. View: birinci şahısta Grip'in kameraya göre konumu.
	HeldItem = {
		ShowDistance = 150, -- stud; kameraya bundan uzak karakterlerin kabı güncellenmez (gizlenir)
		TiltAngle = 60, -- derece; dökerken kabın öne eğilmesi (kabın kendi TiltAngle'ı varsa o geçerli)
		TiltIn = 0.12, -- sn; eğilme
		TiltHold = 0.35, -- sn; eğik kalma (G32: PourTick + ağ dalgalanmasından uzun, basılıyken kap eğik kalır)
		TiltOut = 0.25, -- sn; düzelme
		Sway = 0.04, -- birinci şahısta yürürken kabın hafif sallanması (stud)
		Containers = {
			Spoon = { Hold = "Hand", World = CFrame.new(0, -0.15, 0), View = CFrame.new(1.3, -0.9, -2.0) * CFrame.Angles(0, math.rad(20), 0) },
			Cup = { Hold = "Hand", World = CFrame.new(0, -0.15, 0), View = CFrame.new(1.35, -1.1, -2.2) * CFrame.Angles(0, math.rad(20), 0) },
			Bottle = { Hold = "Hand", World = CFrame.new(0, -0.2, 0), View = CFrame.new(1.35, -1.25, -2.3) * CFrame.Angles(0, math.rad(20), 0) },
			Bucket = { Hold = "Hand", World = CFrame.new(0, -0.1, 0), View = CFrame.new(1.5, -0.55, -2.8) * CFrame.Angles(0, math.rad(25), 0), TiltAngle = 45 },
			WateringCan = { Hold = "Hand", World = CFrame.new(0, -0.1, 0), View = CFrame.new(1.45, -0.6, -2.7) * CFrame.Angles(0, math.rad(70), 0), TiltAngle = 40 },
			Jerrycan = { Hold = "Hand", World = CFrame.new(0, -0.1, 0), View = CFrame.new(1.5, -0.55, -2.8) * CFrame.Angles(0, math.rad(40), 0), TiltAngle = 45 },
			Barrel = { Hold = "Chest", World = CFrame.new(0, 0.1, -0.7), View = CFrame.new(0.9, -0.95, -1.2), TiltAngle = 40 },
			TankCart = { Hold = "Push", World = CFrame.new(0, -0.6, -1.1), View = CFrame.new(0, -0.55, -1.4), TiltAngle = 18 },
		},
	},

	-- Su görselleri (G29, istemci): sadece görsel taklit, oyun kuralına dokunmaz. Sayılar kulakla/gözle ayarlanır.
	WaterFx = {
		-- Dökerken akan su: kabın ağzından yere kavis çizen huzme (Beam) + damlalar (ParticleEmitter).
		-- Kapasiteye göre ölçek: t = (sqrt(Capacity) - 1) / 5 (Spoon 0, Tank Cart 1), değerler Min..Max arası.
		Pour = {
			MaxStreams = 6, -- aynı anda çizilen en çok akış (en yakınlar önce)
			ShowDistance = 150, -- kameradan uzak oyuncunun akışı çizilmez (stud)
			StartDelay = 0.04, -- sn; eğilme başladıktan sonra akış başlar
			FlowFraction = 0.75, -- akış, toplam eğilme süresinin bu oranı kadar sürer
			FadeIn = 0.06,
			FadeOut = 0.12,
			Gravity = 55, -- stud/sn²; huzmenin ve damlaların kavisi
			LandingMin = 6, -- stud; kapasiteye göre karakterin önünde yere değdiği uzaklık
			LandingMax = 10,
			BeamWidthMin = 0.12,
			BeamWidthMax = 1.2,
			DropRateMin = 8, -- damla/sn
			DropRateMax = 70,
			DropSizeMin = 0.15,
			DropSizeMax = 0.4,
			Color = Color3.fromRGB(50, 165, 230),
			BeamTransparency = 0.08,
			ImpactInterval = 0.1, -- sn; yere değince sıçrama aralığı
			ImpactMin = 2, -- parçacık
			ImpactMax = 9,
			SnapRadius = 14, -- G12 sıçraması bu yarıçaptaki yeni bir akışın değdiği yerde oynar (stud)
			SnapWindow = 1.0, -- sn
			RayHeight = 12, -- zemin ışını bu kadar yukarıdan atılır
		},
		-- Canlı vaha: ayrı küçük EditableMesh yüzeyi (zeminin ortak mesh'ine dokunmaz). Sadece kamera yakınken güncellenir.
		Oasis = {
			Enabled = true, -- false: eski düz su parçası kalır
			Grid = 24, -- hücre sayısı (kenar başına); köşe = (Grid+1)²
			UpdateHz = 12,
			ActiveDistance = 140, -- kamera vaha merkezinden bundan uzaksa güncelleme yok (stud)
			Lift = 0.03, -- yüzey eski su parçasının üstünden bu kadar yüksek
			Transparency = 0.3,
			BaseColor = Color3.fromRGB(28, 165, 190),
			ShimmerColor = Color3.fromRGB(170, 240, 245), -- dalga tepesi bu renge kayar
			ShimmerAmount = 0.7,
			WaveHeight = 0.09, -- stud
			WaveSpeed = 1.0,
			-- Girişte ve suda yürürken halka dalga
			RippleMax = 4, -- aynı anda en çok halka
			RippleInterval = 0.4, -- sn; yürürken halka aralığı
			RippleMinSpeed = 3, -- stud/sn
			RippleLife = 1.8, -- sn
			RippleSpeed = 6, -- stud/sn; halka büyüme hızı
			RippleWidth = 2.0, -- stud; halka kalınlığı
			RippleHeight = 0.3, -- stud
			RippleBrighten = 1.0,
			EnterSplash = 14, -- suya girişte sıçrama parçacığı
			StepSplash = 4,
		},
		-- Fıskiye: dönen namlulardan yarıçapın kenarına düşen kavisli hüzmeler.
		Fountain = {
			LandingFraction = 0.92, -- hüzme ucu yarıçapın bu oranında yere düşer
			Gravity = 30,
			BeamWidth = 0.45,
			DropRate = 14,
			SplashRate = 8,
		},
		-- Pompa: ağızdan düşen kalın akış, dibinde sıçrama.
		Pump = {
			Gravity = 60,
			Reach = 1.5, -- stud; akışın ileri düştüğü uzaklık
			BeamWidth = 0.95,
			DropRate = 22,
			SplashRate = 16,
		},
	},
}

return table.freeze(GameConfig)
