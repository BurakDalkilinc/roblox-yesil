--!strict
-- Genel oyun sabitleri.

local GameConfig = {
	-- G14/G24: ZoneService:AddAutoWater'ın yarıçaplı modu (useRadius = true). G35b'den beri oyuncu dökümü bunu kullanmaz.
	PourRadius = 28,
	PourRange = 6, -- karakterin bölge sınırına mesafe toleransı (stud)
	-- G35b: nişanlı dökme. Su, nişangâhın baktığı zemin noktasına düşer ve sadece oradaki lekeyi ıslatır.
	PourReach = 14, -- stud (yatay); nişan noktası karakterden en çok bu kadar uzakta olabilir
	PourReachSlack = 4, -- stud; sunucu ağ gecikmesi için bu kadar fazlasına izin verir, ötesini PourReach'e kısar
	-- G39: fırça izi. Su nişan noktası etrafında bu çaptaki dairenin hücrelerine yazılır (merkez önce dolar).
	-- Nişan iki istek arasında kaydıysa fırça iki nokta arasındaki kapsüle uygulanır (iz kopmaz).
	PourBrush = {
		Diameter = 6, -- stud
		EdgeWeight = 0.15, -- dairenin kenarındaki hücrenin ağırlığı (merkez 1); merkez önce dolar
		StrokeGap = 0.6, -- sn; önceki nokta bundan eskiyse kapsül yok (yeni basış)
		StrokeMaxLength = 24, -- stud; iki nokta bundan uzaksa kapsül yok (sadece daire)
	},
	PourStopDelay = 0.4, -- sn; bu kadar süre geçerli istek gelmezse sunucu Pouring'i false yapar
	CompletionBonusRatio = 0.5, -- bölge tamamlanınca ihtiyacın bu oranı kadar bonus Yaprak (150 x 0.5 = 75)
	CompletionThreshold = 0.9, -- bölge, ihtiyacın bu oranı dökülünce tamamlanır (G10)
	IncomeInterval = 1, -- pasif gelir ödeme aralığı (sn, G22)
	ZoneIncome = 0.15, -- tamamlanmış her bölgenin hissedilir pasif geliri (Leaves/sn)
	AutosaveInterval = 120, -- saniye
	-- G32: Pour basılı tutuldukça su sabit hızla akar. Sunucu her istekte en çok birikmiş hakkı döker
	-- (PourRate x geçen süre, en çok PourRate x PourTick x 2). İstemci basılıyken PourTick aralıkla istek yollar.
	-- G35b: hak kesirli harcanır (lekeye kesirli su yazılır), kaptan tam sayı düşülür.
	PourRate = 3, -- su/sn; dökme hızı (G35b: 10 -> 3; Bucket 11 su ~3.7 sn, Tank Cart + Carry 5 = 54 su ~18 sn)
	PourTick = 0.25, -- sn; basılıyken istek aralığı (sunucu da bu adımla döker)
	StartingContainer = "Spoon",
	BaseWalkSpeed = 16, -- yürüyüş hızı geliştirmesinin tabanı (G11)

	-- Harita (G09)
	ZoneCellSize = 80, -- bir bölge hücresinin kenarı (stud)
	ZoneTileSize = 4, -- zemin mesh'inin low-poly karo kenarı (stud; G39'dan beri sadece görünüş)
	ZoneWaterCellSize = 2, -- G39: su hücresinin kenarı (stud); bölge başına 40x40 = 1.600 hücre
	ZoneSignMaxDistance = 90, -- bölge tabelasının görünme mesafesi (stud)
	ZoneSignMaxVisible = 0, -- gökyüzünde yüzen 3D bölge tabelaları kapalı (sağ HUD ZonePanel zaten gösterir)
	ZoneSignInterval = 0.4, -- G26: tabela seçimi kontrol sıklığı (sn)
	ConnectedToastWindow = 15, -- G26: "Connected!" toast'u oyuncunun son kurma isteğinden en çok bu kadar sn sonra çıkar
	PlacementInputGrace = 0.4, -- G26: yerleştirme modu açılınca bu kadar sn Place/Cancel girdisi yok sayılır (telefonda ilk dokunuş iptali)
	ZoneCellChunkSize = 8, -- G39: hücre durumu bu kenarlıktaki parçalarla yayınlanır (8x8 = 64 hücre, 25 parça; teknik)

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
		-- G39: zemin rengi bölge başına bir dokudan gelir (hücre değerlerinden yumuşatılmış + gürültülü eşik).
		-- Kısmi bölgeler kendi EditableImage'ini alır, boş ve tamamlanmış bölgeler iki ortak dokuyu paylaşır.
		Texture = {
			Size = 160, -- piksel (bölge 80 stud: stud başına 2 piksel)
			LowSize = 40, -- bütçe dolarsa bölge bu boyda doku alır (hücre başına 1 piksel)
			WriteInterval = 0.1, -- sn; bir bölgenin dokusuna en sık yazma aralığı (~10 Hz, G18b)
			MaxWritesPerFrame = 3, -- bir karede en çok bu kadar bölge dokusu yazılır
			MaxPixelsPerWrite = 2048, -- tek yazımda en çok bu kadar piksel; büyük çizim şeritlere bölünür (telefon)
			FrameBudgetMs = 1.5, -- bir karede doku yazmaya en çok bu kadar süre (ms); aşılınca kalan bölgeler sonraki kareye
			GrassFrom = 0.48, -- yumuşatılmış doluluk + gürültü bu değerden ...
			GrassTo = 0.62, -- ... bu değere kadar ıslak kumdan çimene geçer
			WetFrom = 0.01, -- doluluk bundan sonra ıslak kum başlar
			WetTo = 0.12,
			EdgeNoise = 0.2, -- kenar gürültüsünün genliği (doluluk biriminde): kenar dalgalı ve düzensiz
			ToneScale = 6, -- çimen tonu gürültüsünün bölge kenarı başına dalga sayısı (yumuşak lekeler)
			ToneDark = Color3.fromRGB(74, 176, 58), -- çimen tonu aralığı (düz, low-poly renk)
			ToneLight = Color3.fromRGB(116, 214, 82),
			-- Çöl kumu dokusu (bölge kenarında periyodik, dikişsiz rüzgâr dalgaları + sıcak kumul gölge/ışık)
			SandDark = Color3.fromRGB(216, 178, 110),
			SandLight = Color3.fromRGB(248, 220, 158),
			SandDuneScale = 5, -- geniş sıcak kumul tonu dalga sayısı
			SandRippleU = 7, -- çapraz rüzgâr kum dalgası X frekansı (tam sayı = dikişsiz)
			SandRippleV = 4, -- çapraz rüzgâr kum dalgası Z frekansı (tam sayı = dikişsiz)
			SandRippleWarp = 1.65, -- kum dalgalarını organik kıvıran bükülme
			SandRippleWeight = 0.42, -- rüzgâr dalgası ağırlığı
			SandDuneWeight = 0.44, -- geniş kumul gölge/ışık ağırlığı
			SandGrainWeight = 0.14, -- ince kum tanesi ağırlığı
			SandWetRipple = 0.35, -- ıslak kumda korunan dalga kontrastı
			SandHintRipple = 0.45, -- %75+ kuru ipucunda korunan dalga kontrastı
		},
	},

	-- Döküm efekti (G12, istemci, havuzlu): sıçrama + zeminde genişleyen ıslak disk.
	PourFx = {
		PoolSize = 8, -- eşzamanlı efekt sayısı (döngüsel yeniden kullanım)
		MinInterval = 0.5, -- G32: bölge başına sıçrama + ıslak disk en çok bu aralıkta (sn); basılı dökümde her tikte değil
		SplashMin = 6, -- en az parçacık
		SplashPerSqrtWater = 1.5, -- sqrt(dökülen su) başına ek parçacık
		SplashMax = 30,
		SplashColor = Color3.fromRGB(90, 205, 235),
		RingRadius = 3.2, -- stud; G39: ıslak disk fırça (6 stud çap) boyunda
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
		TileFraction = 0.8, -- bütçenin bu oranı kadar hücre öbek alır (kalanı çiçeğe ayrılır; G39: karo yerine su hücresi)
		FlowerFraction = 0.2, -- öbekli karoların bu oranına çiçek eklenir (bütçeyle sınırlı)
		Overhang = 0.4, -- öbek merkezi hücre kenarını en çok bu kadar aşar (stud; G39: 2 stud hücre, iz içinde kalsın)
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
		TallGrassBlades = 6,
		GrassBladeColors = {
			Color3.fromRGB(112, 198, 66),
			Color3.fromRGB(154, 206, 72),
			Color3.fromRGB(84, 182, 76),
			Color3.fromRGB(132, 214, 86),
		},
		TrunkBarkDark = Color3.fromRGB(112, 74, 46),
		CoconutColor = Color3.fromRGB(108, 68, 38),
		PistilColor = Color3.fromRGB(255, 224, 78),
		BerryColors = {
			Color3.fromRGB(232, 68, 84),
			Color3.fromRGB(255, 174, 52),
			Color3.fromRGB(184, 82, 232),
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
		-- Kuru kumda çöl taşları / kuru ot / çatlak kil / dal / kemik (ZoneController, yeşillenince kaybolur).
		Rubble = {
			Enabled = true,
			ShowDistance = 135, -- bölge merkezi kameraya bu kadar yakınsa detaylar kurulur (stud)
			HideDistance = 170, -- bundan uzaksa kaldırılır
			TileFraction = 0.14, -- 4x4 stud başına detay olasılığı (tohumlu)
			DryScrubFraction = 0.28, -- kuru çöl çalısı/otu oranı
			ClayPatchFraction = 0.18, -- güneşten kavrulmuş koyu kil/toprak yaması oranı
			StickFraction = 0.18, -- kuru dal oranı
			BoneFraction = 0.05, -- kemik oranı (kalanı sıcak çöl kumtaşı)
			RockColors = {
				Color3.fromRGB(186, 138, 92),
				Color3.fromRGB(164, 118, 78),
				Color3.fromRGB(204, 158, 108),
				Color3.fromRGB(152, 112, 82),
			},
			DryScrubColors = {
				Color3.fromRGB(196, 166, 98),
				Color3.fromRGB(178, 148, 86),
				Color3.fromRGB(210, 182, 112),
			},
			ClayColors = {
				Color3.fromRGB(192, 148, 90),
				Color3.fromRGB(178, 134, 80),
			},
			StickColor = Color3.fromRGB(122, 86, 54),
			BoneColor = Color3.fromRGB(242, 234, 212),
			RockSize = { Min = 0.55, Max = 1.45 },
			ScrubSize = { Min = 0.7, Max = 1.35 },
			ClaySize = { Min = 1.4, Max = 2.6 },
		},
		-- G37: yapı cilası (StructureModels + StructureFxController + PipeFxController, sadece görünüş).
		-- Derece = derece, süre = sn, uzaklık = stud. Oyun kuralına ve denge sayılarına dokunmaz.
		Structures = {
			Enabled = true,
			NearDistance = 220, -- yapı hareketi ve efektleri kameraya bu kadar yakınken (G18'den beri)
			FreshWindow = 5, -- sn; sunucunun yazdığı BornAt / UpgradedAt bundan eskiyse animasyon yok (kayıt yükleme, sonradan giren)
			-- Model kademeleri: Lv1-2 tahta ve ip, Lv3 taş + tahta + metal çember, Lv4-5 metal ve bakır
			TierOfLevel = { 1, 1, 2, 3, 3 },
			-- Hareket (hepsi sadece Working iken, kameraya yakınken)
			MoveNearDistance = 60, -- bundan yakın yapılar MovePeriodNear karede bir, uzaktakiler MovePeriodFar karede bir güncellenir
			MovePeriodNear = 3,
			MovePeriodFar = 6,
			MoveDistance = 150, -- parça hareketi (çark, kol, dalga) sadece kameraya bu kadar yakınken; efektler NearDistance'a kadar
			Ease = 1.6, -- 1/sn; hareket hızı hedefe bu hızla kayar (boşta yavaşça durur)
			WheelSpin = 55, -- pompa çarkı derece/sn, seviyede +WheelSpinPerLevel
			WheelSpinPerLevel = 12,
			SprinklerSpin = 70, -- fıskiye başı derece/sn, seviyede +SprinklerSpinPerLevel
			SprinklerSpinPerLevel = 28,
			PistonAngle = 15, -- pompa kolu genliği (derece)
			PistonHz = 1.1, -- pompa kolu iner kalkar/sn, seviyede +PistonHzPerLevel
			PistonHzPerLevel = 0.22,
			CanalSwirlSpin = 22, -- kanal suyundaki dönen dalga çizgisi derece/sn
			CanalBob = 0.035, -- kanal su yüzeyi inip kalkma (stud)
			CanalBobHz = 0.7,
			TankSplashRate = 9, -- pompa deposundan sıçrayan damla/sn
			InletRate = 14, -- kanal girişinden akan damla/sn
			-- Kurulma / kaldırma / geliştirme
			BuildTime = 0.5, -- yapı yerden yükselir
			BuildDust = 16, -- toz parçacık sayısı
			RemoveTime = 0.3, -- yapı batar
			UpgradeTime = 0.45, -- geliştirmede yeni model küçükten büyür
			UpgradeFromScale = 0.8,
			UpgradeGlow = 0.35, -- parlama saydamlığı başlangıcı (0 = tam beyaz)
			DustColor = Color3.fromRGB(226, 205, 160),
			-- Borular
			PipeLayTime = 0.28, -- boru uçtan uca döşenir
			PipeRemoveTime = 0.22,
			FlowDistance = 150, -- akış çizgisi sadece kameraya bu kadar yakın bağlı borularda
			FlowSpeed = 1.6, -- doku kayma hızı (doku boyu/sn)
			FlowTextureLength = 1.8,
			FlowWidth = 0.7,
			FlowColor = Color3.fromRGB(200, 240, 255),
			FlowTransparency = 0.1,
			FlowInterval = 0.3, -- sn; yakınlık kontrolü
		},
		-- G35: elde kap cilası (HeldItemController, sadece görünüş). Derece = derece, süre = sn, uzaklık = stud.
		-- G38: deve cilası (sadece görünüş). Model sunucuda kurulur (MountService), hareket istemcide (MountController).
		Camel = {
			SeatTop = 3.13, -- eyer oturağının üstü (devenin zemininden, stud); binicinin kalçası buraya oturur
			HipLift = 0.12, -- kalça eklemi oturağın bu kadar üstünde
			Colors = {
				Body = Color3.fromRGB(205, 170, 115),
				Dark = Color3.fromRGB(150, 115, 75),
				Hoof = Color3.fromRGB(70, 55, 42),
				Blanket = Color3.fromRGB(176, 58, 46),
				Stripe = Color3.fromRGB(240, 205, 120),
				Leather = Color3.fromRGB(110, 72, 44),
				Bag = Color3.fromRGB(150, 100, 60),
				Tassel = Color3.fromRGB(235, 190, 70),
				Eye = Color3.fromRGB(30, 25, 22),
				Water = Color3.fromRGB(70, 200, 220),
			},
			-- Hareket (istemci)
			NearDistance = 25, -- bu içinde (ve kendi devem) her karede, ötesinde seyrek (her 3. kare)
			FarDistance = 150, -- bundan uzakta hareket yok
			StrideLength = 6.5, -- stud; bir bacak döngüsünün (iki adım) yeri
			MaxSpeedFactor = 1.5, -- genlik hız/16 oranının üst sınırı
			Smooth = 8, -- 1/sn; hareket genliği yumuşatma
			LegSwing = 0.55, -- radyan; üst bacak
			KneeBend = 0.6, -- radyan; diz
			BodyBob = 0.09, -- stud
			BodyRoll = 0.035, -- radyan
			NeckBob = 0.07, -- radyan
			NeckYaw = 0.05, -- radyan
			HumpSway = 0.05,
			BagSway = 0.12,
			TailSwing = 0.3,
			Breath = { Pitch = 0.015, Hz = 0.28 },
			TailWag = { Min = 2.5, Max = 6, Duration = 1.3, Swing = 0.55 },
			EarFlick = { Min = 2, Max = 5, Duration = 0.3, Angle = 0.45 },
			-- Park halindeyken canlı etrafa bakınma ve yaklaşan oyuncuya baş çevirme
			LookAround = { Min = 2.2, Max = 5.4, Smooth = 3.2, YawMax = 0.44, PitchMin = -0.14, PitchMax = 0.16 },
			PlayerLookDistance = 14, -- stud; oyuncu bu mesafeye yaklaşınca deve başını ona çevirir
			IdleShift = { Hz = 0.18, Roll = 0.014 },
			BagFull = 1, -- dolu tulum ölçeği; boşken BagEmpty
			BagEmpty = 0.55,
			-- Binici pozu (radyan): kalça açılması, öne bükülme, diz
			Rider = {
				HipSpread = 0.85,
				HipFlex = 0.35,
				Knee = 0.5,
				ShoulderFlex = 0.45,
				Elbow = 0.5,
			},
		},
		Held = {
			Enabled = true,
			DripDistance = 60, -- damla ve parıltı sadece kameraya bu kadar yakın kaplarda (kap gizleme sınırı HeldItem.ShowDistance)
			DetailDistance = 60, -- kameraya bundan uzak kaplarda sallanma, daldırma, silkelenme ve su yüzeyi kapalı (sadece eğilme kalır)
			-- Kabın içindeki su yüzeyi
			Level = {
				Smooth = 9, -- 1/sn; seviye hedefe bu hızla kayar
				MinFraction = 0.02, -- bundan az doluluk: yüzey görünmez
			},
			-- Yürürken iniş-kalkış / yana sallanma. Dururken "nefes". Hız Humanoid kökünün yatay hızından gelir.
			Walk = {
				StepsPerStud = 0.115, -- hız (stud/sn) başına tam adım döngüsü/sn
				RunSpeed = 20, -- bu hızın üstü "koşu"
				RunScale = 1.35, -- koşuda genlik çarpanı
				Smooth = 8, -- 1/sn; genlik geçişi
				BusyScale = 0.3, -- dökerken / dolarken kalan sallanma oranı
				MountedScale = 0.35, -- devedeyken sallanma oranı (deve yürüyüşü G38'de gelecek)
				-- genlikler (stud, derece)
				World = { X = 0.04, Y = 0.07, Roll = 3, Pitch = 2 },
				View = { X = 0.03, Y = 0.04, Roll = 1, Pitch = 0.6 }, -- birinci şahıs: mide bulandırmasın diye az
				Breath = { Y = 0.012, Pitch = 0.5, Hz = 0.32 },
			},
			-- Dökme: eğilme açısı doluluğa bağlı. Dolu kap en büyük açının MinScale'i kadar, boş kap tam açıyla eğilir.
			PourTilt = { MinScale = 0.45, Smooth = 9 },
			-- Boşalınca silkelenme
			Shake = { Duration = 0.55, Cycles = 2.5, Pitch = 10, Roll = 3 },
			-- Vahada / kanalda dolarken daldırma
			Dip = {
				GraceTime = 0.6, -- Water bu kadar süre artmazsa dolum bitti sayılır
				Period = 1.5, -- bir daldırma döngüsü
				DownFrac = 0.25, -- döngünün inen, bekleyen, çıkan kesirleri (kalanı dinlenme)
				HoldFrac = 0.15,
				UpFrac = 0.3,
				Angle = 28, -- derece; öne eğilme
				Drop = 0.3, -- stud; aşağı iniş
				ViewAngle = 20, -- birinci şahısta daha az: kap ekrandan çıkmasın
				ViewDrop = 0.08,
				LiftDrops = 2, -- kaldırırken süzülen damla
				FinishDrops = 3, -- dolum bitince süzülen damla
				Smooth = 10,
			},
			-- Büyük kaplar (Fill = "Shake"): daldırma yerine hafif sallanır, ağzına su damlar
			Pour = { Roll = 2, Bounce = 0.04, Hz = 5.5, MouthInterval = 0.12, MouthHeight = 0.9 },
			Drips = {
				WalkMinFraction = 0.5, -- doluluk bu orandan fazlaysa yürürken ara sıra damlar
				WalkInterval = { Min = 5, Max = 11 }, -- sn
				PourDrops = 3, -- döküm sonrası ağızdan süzülen damla
				DropInterval = 0.2,
				PoolSize = 6, -- paylaşılan damla yayıcı sayısı (kap başına yayıcı yok)
				Color = Color3.fromRGB(70, 195, 235),
				Size = 0.16,
			},
			-- Yeni kap ya da geliştirme parlaması. Kayıt yüklemesinde ve ilk girişte çalmaz.
			Pop = {
				Time = 0.45, -- ölçek "pop" süresi
				StartScale = 0.35,
				Overshoot = 1.9, -- easeOutBack aşımı
				SparkCount = 10,
				Glow = { Color = Color3.fromRGB(255, 245, 170), Time = 0.7, FillStart = 0.45 },
			},
			Upgrade = {
				Time = 0.6,
				Pulse = 0.12, -- ölçek vurgusu
				SparkCount = 7,
				Glow = { Color = Color3.fromRGB(150, 255, 215), Time = 0.7, FillStart = 0.4 },
			},
			ReadyDelay = 2, -- DataLoaded sonrası bu kadar sn efekt yok (kayıt yüklemesi)
			-- Kap başına ayar. Fill: "Dip" (varsayılan) ya da "Shake". ViewLean: birinci şahısta açık kapların içi görünsün diye
			-- kabın ağzını kameraya doğru yatırır (derece).
			Containers = {
				Spoon = { ViewLean = 14 },
				Cup = { ViewLean = 22 },
				Bottle = { ViewLean = 0 },
				Bucket = { ViewLean = 18 },
				WateringCan = { ViewLean = 16 },
				Jerrycan = { ViewLean = 0 },
				Barrel = { Fill = "Shake", ViewLean = 0 },
				TankCart = { Fill = "Shake", ViewLean = 0 },
				Nozzle = { ViewLean = 0 }, -- G44: hortum ucu (kap değil, su seviyesi yok)
			},
		},
	},

	-- G41: gün-gece döngüsü (sadece görsel, istemci). Saat sunucu saatinden (GetServerTimeNow) hesaplanır, herkeste aynıdır.
	-- Gündüz tabanı Studio'daki G33 ışığından okunur; Day/Dusk/Night eğrileri ve vaha fenerleri buradan ayarlanır.
	DayNight = {
		Enabled = true,
		DayLength = 1080, -- sn; bir günün gerçek süresi (18 dk)
		StartHourShift = 0, -- saat; 0 = sunucu saatine göre sabit (tüm sunucular aynı saati görür)
		UpdateInterval = 0.15, -- sn; ışık güncelleme aralığı (kare başına değil)
		-- Güneş yüksekliği (sin) bu aralıkta gündüzden geceye geçer
		NightFrom = -0.12,
		DayFrom = 0.30,
		DuskWidth = 0.28, -- alacakaranlık (turuncu) bandının genişliği (güneş yüksekliği birimi)
		Day = {
			WarmthMix = 0.72, -- Studio gündüz tabanını sıcak altın çöl tonlarına yaklaştırma oranı
			Ambient = Color3.fromRGB(132, 114, 96),
			OutdoorAmbient = Color3.fromRGB(174, 152, 126),
			ColorShiftTop = Color3.fromRGB(255, 236, 198),
			ColorShiftBottom = Color3.fromRGB(224, 186, 126), -- kumdan seken sıcak altın alt ışık
			AtmosphereColor = Color3.fromRGB(238, 214, 178),
			AtmosphereDecay = Color3.fromRGB(246, 200, 134),
			AtmosphereGlare = 0.34,
			TintColor = Color3.fromRGB(255, 245, 226),
			SunRaysIntensity = 0.12, -- öğlen görünür ama yumuşak güneş huzmeleri
			SunRaysSpread = 0.76,
			SunRaysHorizonPad = 0.02, -- ufuk yakınında yumuşak sönme payı
			SunRaysFadeWidth = 0.18,
			GoldenPeakHeight = 0.22, -- altın saat güneş yüksekliği (sin)
			GoldenWidth = 0.32,
		},
		Night = {
			Brightness = 0.58, -- temiz gümüş-mavi ay ışığı (ağaçlar ve zemin gecede de okunaklı)
			Ambient = Color3.fromRGB(86, 108, 156),
			OutdoorAmbient = Color3.fromRGB(108, 134, 190),
			ColorShiftTop = Color3.fromRGB(178, 206, 252),
			ColorShiftBottom = Color3.fromRGB(64, 84, 128), -- yumuşak gece gölge dolgu ışığı
			ExposureCompensation = 0.08,
			AtmosphereColor = Color3.fromRGB(84, 112, 168),
			AtmosphereDecay = Color3.fromRGB(44, 62, 112),
			AtmosphereDensity = 0.24,
			AtmosphereHaze = 0.42,
			AtmosphereGlare = 0,
			Saturation = 0.08,
			Contrast = 0.06,
			Brightness_CC = 0.01,
			TintColor = Color3.fromRGB(218, 234, 255),
			CloudColor = Color3.fromRGB(92, 110, 156),
			CloudCover = 0.28,
			BloomIntensity = 0.18, -- yumuşak gece fener ve ateş böceği parıltısı (çadır/mağaza patlamaz)
		},
		Dawn = {
			-- Sabah gündoğumu: taze gül-altın şafak ışığı
			AtmosphereColor = Color3.fromRGB(248, 198, 168),
			AtmosphereDecay = Color3.fromRGB(238, 152, 128),
			TintColor = Color3.fromRGB(255, 234, 214),
			ColorShiftTop = Color3.fromRGB(255, 208, 174),
			ColorShiftBottom = Color3.fromRGB(196, 152, 136),
			CloudColor = Color3.fromRGB(255, 214, 188),
			Amount = 0.68,
			SunRaysIntensity = 0.15,
			BloomIntensity = 0.22,
		},
		Dusk = {
			-- Akşam günbatımı: zengin kayısı-kehribar altın saat
			AtmosphereColor = Color3.fromRGB(250, 176, 118),
			AtmosphereDecay = Color3.fromRGB(242, 122, 72),
			TintColor = Color3.fromRGB(255, 222, 184),
			ColorShiftTop = Color3.fromRGB(255, 186, 118),
			ColorShiftBottom = Color3.fromRGB(214, 136, 92),
			CloudColor = Color3.fromRGB(255, 196, 144),
			Amount = 0.78, -- alacakaranlık renginin en yüksek karışımı
			SunRaysIntensity = 0.17, -- altın saatte dramatik güneş huzmeleri
			BloomIntensity = 0.24,
		},
		-- Haritadaki "OasisLantern" etiketli fenerler (vaha direkleri ve mağaza fenerleri; ClockTime ile otomatik yanar)
		Lanterns = {
			Enabled = true,
			Tag = "OasisLantern",
			DuskStart = 17.2, -- saat; akşam üstü yavaşça yanmaya başlar
			DuskEnd = 19.0, -- saat; tam sıcak kehribar parıltısına ulaşır
			DawnStart = 5.5, -- saat; gün doğarken kısılmaya başlar
			DawnEnd = 7.2, -- saat; gündüz tamamen söner
			MinGlow = 0.01, -- bundan küçükken PointLight kapalı
			NeonThreshold = 0.12, -- bu eşikten sonra ampul malzemesi Glass -> Neon olur
			DefaultBrightness = 0.50, -- BaseBrightness attribute'u yoksa dengeli sıcak parlaklık
			DayColor = Color3.fromRGB(245, 224, 178), -- gündüz sıcak cam rengi
			DuskColor = Color3.fromRGB(206, 142, 68), -- düşük yanışta yumuşak amber
			NightColor = Color3.fromRGB(242, 186, 102), -- gece göz yormayan sıcak bal kehribarı
			DayTransparency = 0.22,
			NightTransparency = 0,
			ShimmerAmount = 0.04, -- ±%4 yumuşak mum / fener nefes titremesi
			ShimmerSpeed = 2.1, -- rad/sn
			ShimmerSecondarySpeed = 3.7, -- rad/sn
			ShimmerSecondaryWeight = 0.35,
			ShimmerPhaseRatio = 1.7,
		},
		-- Gece ışıkları (10 fiziksel fener vaha/kamp/mağazayı zaten aydınlattığı için hayalet lambalar kapalı; sadece kamp ateşi)
		Lights = {
			Enabled = true,
			LampCount = 0,
			LampRadius = 31, -- stud (vaha merkezinden)
			LampHeight = 7,
			LampColor = Color3.fromRGB(255, 200, 120),
			LampBrightness = 0.25,
			LampRange = 16,
			FirePosition = Vector3.new(-21, 0, -25.5), -- kamp alanı ateş çukuru (vaha merkezine göre XZ)
			FireBrightness = 0.45,
			FireRange = 15,
			FireColor = Color3.fromRGB(255, 148, 66),
			FlickerAmount = 0.18,
			MinNight = 0.04, -- gecelik bu değerin altında ışıklar kapalı
		},
		-- Ateş böcekleri: vaha + kameraya en yakın tamamlanmış bölgeler (bütçeli)
		Fireflies = {
			Enabled = true,
			MaxZones = 3, -- vaha dışında en çok bu kadar bölgede
			Distance = 170, -- bölge merkezi kameraya bu kadar yakınsa
			Rate = 7, -- bölge/vaha başına parçacık/sn
			RateTouch = 3, -- dokunmatik cihazda
			Area = Vector3.new(52, 5, 52),
			Color = Color3.fromRGB(215, 255, 120),
			ScanInterval = 1,
		},
		-- Telefonda ışık ve parçacık sayısı azalır
		TouchLampCount = 0,
	},

	-- G41: nadir hava olayları. Yağmur sunucu olayıdır, istemci başlatamaz.
	Weather = {
		Rain = {
			Enabled = true,
			FirstDelay = { Min = 480, Max = 900 }, -- sn; sunucu açılınca ilk yağmura kadar
			Gap = { Min = 1500, Max = 2400 }, -- sn; yağmur bitince sonrakine kadar (25-40 dk)
			Duration = { Min = 120, Max = 180 }, -- sn
			WarnTime = 20, -- sn; "Rain is coming!" uyarısı süresi
			CapacityMultiplier = 2, -- kap kapasitesi çarpanı (sadece yağmurda)
			LeavesMultiplier = 2, -- kazanılan Leaves çarpanı (görev ödülleri ve iadeler hariç)
			FillSpeedMultiplier = 2, -- yağmurda 2x doldurma hızı (dolum süresi yarıya iner)
			-- Görsel (istemci)
			FadeTime = 6, -- sn; yağmur seviyesi bu sürede 0 <-> 1 olur
			Darken = 0.2, -- yağmurda ışığın karartılma oranı
			CloudCover = 0.92,
			CloudDensity = 0.75,
			CloudColor = Color3.fromRGB(120, 128, 140),
			HazeAdd = 1.2,
			DensityAdd = 0.22,
			SaturationDrop = 0.3,
			SpecularAdd = 0.5, -- ıslak parlaklık (EnvironmentSpecularScale)
			BloomDrop = 0.25, -- yağmurda bloom yumuşatması
			TintColor = Color3.fromRGB(215, 228, 245),
			-- Parçacık: kameranın üstünde tek yayıcı, kameraya bağlı
			Particles = {
				Rate = 480,
				RateTouch = 180,
				Height = 38, -- kameranın üstü (stud)
				Area = Vector3.new(70, 1, 70),
				Speed = 85,
				Lifetime = 0.8,
				Color = Color3.fromRGB(190, 215, 240),
				Transparency = 0.3,
				Size = 0.5,
				Squash = -4,
			},
			Volume = 0.7, -- yağmur sesi düzeyi (AudioConfig'teki Volume ile çarpılır)
		},
		-- G42: kum fırtınası. Nadir sunucu olayı, yağmurla aynı anda olmaz (biri sürerken öbürü ertelenir).
		Storm = {
			Enabled = true,
			FirstDelay = { Min = 1200, Max = 2400 }, -- sn; sunucu açılınca ilk fırtınaya kadar (20-40 dk)
			Gap = { Min = 2100, Max = 3600 }, -- sn; fırtına bitince sonrakine kadar (35-60 dk)
			Duration = { Min = 60, Max = 90 }, -- sn
			WarnTime = 20, -- sn; "Sandstorm is coming!" uyarısı
			ClashDelay = 90, -- sn; öbür hava olayı sürerken başlama zamanı gelirse, o bittikten bu kadar sonraya ertelenir
			SpeedMultiplier = 0.85, -- fırtınada yürüyüş ve binek hızı çarpanı (sunucuda, BoostService)
			-- Yeşili geri alma (ZoneService:ErodeEdges). Sadece fırtına başında bitmemiş ve Progress >= MinProgress olan bölgeler.
			-- Bölge başına fırtına payı = min(floor(Progress x MaxFraction), MaxWater) su. Pay fırtına boyunca
			-- StepInterval'da bir, süreyle orantılı küçük tam sayı adımlarla alınır. Leaves geri alınmaz.
			Erosion = {
				Enabled = true,
				MaxFraction = 0.04, -- bölgenin fırtına başındaki Progress'inin en çok bu oranı
				MaxWater = 5, -- bölge başına fırtınada en çok bu kadar su
				MinProgress = 1,
				StepInterval = 3, -- sn
				ZonesPerFrame = 8, -- G44b: bir karede en çok bu kadar bölge aşınır, kalanı sonraki karelere (sunucu tiki)
			},
			-- Görsel (istemci)
			FadeTime = 5, -- sn; fırtına seviyesi bu sürede 0 <-> 1 olur
			WarningLevel = 0.15, -- uyarıda hafif toz
			SandColor = Color3.fromRGB(214, 168, 108),
			DensityAdd = 0.42, -- Atmosphere.Density artışı (sis yaklaşır)
			HazeAdd = 2.2,
			Darken = 0.18,
			SaturationDrop = 0.12,
			BloomDrop = 0.35, -- fırtınada bloom azaltması
			TintColor = Color3.fromRGB(255, 220, 170),
			CloudCover = 0.85,
			CloudColor = Color3.fromRGB(205, 165, 115),
			WindDirection = Vector3.new(1, 0, 0.35), -- kumun savrulduğu yön (yatay)
			-- Parçacık: kameranın çevresinde, rüzgâr yönünde savrulan kum ve toz bulutu
			Particles = {
				Rate = 320, -- kum taneleri / sn
				RateTouch = 110,
				DustRate = 14, -- büyük toz bulutları / sn
				DustRateTouch = 5,
				Area = Vector3.new(70, 14, 70),
				Offset = Vector3.new(0, 2, 0), -- kameranın konumuna göre
				Speed = { Min = 45, Max = 70 },
				Lifetime = { Min = 0.9, Max = 1.5 },
				Size = { Min = 0.2, Max = 0.45 },
				DustSize = { Min = 9, Max = 16 },
				DustTransparency = 0.72,
				Color = Color3.fromRGB(226, 186, 128),
			},
			Volume = 1, -- rüzgâr uğultusu düzeyi (AudioConfig.Sounds.Storm.Volume ile çarpılır)
			-- Rüzgâr (WindController): fırtınada bitkiler sertçe sallanır, yakındaki çimen öbekleri de katılır
			WindAmplitude = 0.13, -- radyan (normalde Visuals.Wind.Amplitude)
			WindSpeed = 3.2, -- dalga hızı (normalde Visuals.Wind.Speed)
			TuftDistance = 40, -- stud; kameraya bu kadar yakın öbekler de sallanır
			MaxTufts = 70,
			MaxTuftsTouch = 25,
			-- Aşınan kenar (ZoneController): hücre rengi yavaşça kuma döner, yakında kum savrulması
			ErodeFadeTime = 1.6, -- sn
			ErodeSpread = 1.2, -- sn; hücrelerin başlama gecikmesi 0..bu kadar
			ErodeDustDistance = 160, -- stud; bölge merkezi kameraya bu kadar yakınsa efekt
			ErodeDustPoints = 6, -- değişiklik başına en çok bu kadar noktada savrulma
			ErodeDustPerPoint = 5,
		},
	},

	-- G43: hayvanlar (sadece görsel, tamamen istemci: AnimalController). Tamamlanmış bölgelerde yaşarlar, oynanışa etkisi yok.
	-- Fizik ve Humanoid yok: parçalar Anchored, tek BulkMoveTo ile CFrame'den hareket eder. Yakında canlı, uzakta yok.
	Animals = {
		Enabled = true,
		-- Bölge dikdörtgenine kameradan mesafe (stud): ShowDistance içindeki bölgelerde hayvan kurulur, HideDistance'tan uzakta silinir.
		ShowDistance = 170,
		HideDistance = 200,
		MaxAnimals = 32, -- aynı anda en çok hayvan (en yakın bölgelerden başlar)
		-- Dokunmatik cihazda daha az hayvan ve daha kısa mesafe
		ShowDistanceTouch = 120,
		HideDistanceTouch = 145,
		MaxAnimalsTouch = 14,
		EvictMargin = 10, -- sınır doluyken, bölgesi kameraya bu kadar daha yakın olan yeni hayvan en uzaktakinin yerini alır (stud)
		ScanInterval = 0.5, -- sn; hangi hayvanlar olmalı kontrolü
		SpawnPerFrame = 2, -- karede en çok bu kadar hayvan kurulur
		Margin = 4, -- hayvan bölge kenarından en az bu kadar içeride kalır (stud)
		GroundOffset = 0.2, -- zemin yüksekliği (ZoneGround.BaseHeight 0.12 .. +0.22 arası dalgalı)
		-- Güncelleme sıklığı mesafeye göre azalır (kameradan hayvana)
		Lod = { Near = 25, Mid = 80, MidEvery = 2, FarEvery = 4 },
		-- Kare bütçesi: hayvan kodunun ortalama maliyeti (ms/kare) BudgetMs'i aşarsa güncelleme aralıkları 1 kademe uzar
		-- (en çok MaxSlow kat), BudgetMs'in %55'inin altına inince geri kısalır. Yavaş cihazda kendiliğinden hafifler.
		BudgetMs = 0.4,
		MaxSlow = 4,
		-- Bölge canlı tamamlandığında hayvanlar kenardan gelir (bu süre içinde kurulanlar)
		IntroWindow = 25, -- sn
		IntroDelay = 2.5, -- sn; bitkiler büyürken hayvanlar bu kadar sonra yola çıkar (kurulum gecikmesi)
		IntroOutside = 16, -- zıplayan ve yürüyen hayvanlar bölge kenarının bu kadar dışından başlar
		IntroBirdOutside = 60, -- kuşlar bu kadar dışından, yüksekten gelir
		-- Halkaya göre bölge başına sayı (indeks = halka 1..7; sonrası son değeri kullanır). 0 = yok.
		-- G44b: halka 6-7 halka 5 kadar (görünür sayı MaxAnimals ile sınırlı, bölge sayısı maliyeti artırmaz)
		Counts = {
			Bird = { 2, 2, 3, 3, 3, 3, 3 },
			Butterfly = { 2, 3, 3, 4, 4, 4, 4 },
			Rabbit = { 1, 2, 2, 2, 3, 3, 3 },
			Deer = { 0, 0, 1, 1, 2, 2, 2 }, -- ceylan dış halkalarda
		},
		-- Hava uyumu (WeatherController seviyeleri 0..1). From: gizle/uyu, Back: geri dön (titreşim olmasın)
		Weather = {
			ShelterNightFrom = 0.55, -- gece kuşlar konar, ground hayvanlar sakinleşir
			ShelterNightBack = 0.35,
			ShelterRainFrom = 0.35, -- yağmurda kuşlar sığınır
			ShelterRainBack = 0.12,
			ButterflyHideNight = 0.55, ButterflyShowNight = 0.4, -- gece kelebek yok
			ButterflyHideRain = 0.25, ButterflyShowRain = 0.1, -- yağmurda yok
			HideStorm = 0.25, ShowStorm = 0.08, -- fırtınada kuşlar ve kelebekler gizlenir
			CalmStorm = 0.25, -- fırtınada yerdekiler yatıp hareketsiz kalır (başı eğik)
			CalmIdleMul = 3, -- sakin havada bekleme süresi çarpanı
			CalmMoveChance = 0.25, -- sakin havada bekleme bitince yürüme olasılığı
		},
		-- Tavşan: zıplayarak gezer, oyuncuya FleeRadius'tan yaklaşılırsa kaçar
		Rabbit = {
			HopTime = 0.36, HopLength = 2.3, HopHeight = 0.7,
			FleeHopTime = 0.26, FleeHopLength = 3.4, FleeHopHeight = 0.85,
			FleeRadius = 14, FleeCalm = 1.5, -- FleeCalm: bırakma mesafesi çarpanı
			Idle = { Min = 1.5, Max = 5 }, -- sn
			Run = { Min = 2, Max = 5 }, -- bir yürüyüşteki zıplama sayısı
			Pause = { Min = 0.05, Max = 0.3 }, -- zıplamalar arası
			TurnRate = 14, -- rad/sn
			Colors = { Color3.fromRGB(176, 140, 100), Color3.fromRGB(150, 150, 156), Color3.fromRGB(222, 202, 168), Color3.fromRGB(128, 100, 74) },
		},
		-- Ceylan: yavaş yürür, otlar, yaklaşınca uzaklaşır
		Deer = {
			WalkSpeed = 2.4, RunSpeed = 10,
			FleeRadius = 24, FleeCalm = 1.4,
			Idle = { Min = 4, Max = 10 },
			Walk = { Min = 8, Max = 22 }, -- yürüme mesafesi (stud)
			Graze = { Min = 2.5, Max = 6 }, -- başı eğik süre
			Look = { Min = 1.2, Max = 3 }, -- başı kaldırma süresi
			TurnRate = 2.6, RunTurnRate = 6,
			Body = Color3.fromRGB(198, 150, 96), Belly = Color3.fromRGB(240, 226, 200), Leg = Color3.fromRGB(152, 110, 72), Dark = Color3.fromRGB(70, 52, 40),
		},
		-- Kuş: bölgenin üstünde daire çizer, ara sıra ağaca konar
		Bird = {
			FlySpeed = 10, -- stud/sn (daire boyunca)
			Radius = { Min = 9, Max = 16 }, -- bölge başına tohumlu; kuşlar +2 stud farklı
			CenterOffset = 8, -- daire merkezi bölge merkezinden en çok bu kadar kayar
			Altitude = { Min = 13, Max = 17 }, AltStep = 2.4, -- kuş başına yükseklik farkı
			FlapRate = 38, -- rad/sn
			PerchEvery = { Min = 25, Max = 55 }, -- sn; ağaca konma aralığı
			PerchTime = { Min = 10, Max = 25 }, -- sn
			PerchSpeed = 8, TakeoffSpeed = 9, ArriveSpeed = 15,
			Colors = {
				Color3.fromRGB(88, 148, 214), Color3.fromRGB(214, 92, 80), Color3.fromRGB(236, 196, 84),
				Color3.fromRGB(226, 226, 230), Color3.fromRGB(120, 180, 120),
			},
			Beak = Color3.fromRGB(240, 150, 60),
		},
		-- Kelebek: çiçeklerin çevresinde dolaşır, sadece gündüz ve açık havada
		Butterfly = {
			Speed = 2.6, -- stud/sn
			FlapRate = 40, -- rad/sn
			Height = { Min = 1.2, Max = 3.2 },
			Linger = { Min = 1, Max = 3 },
			Colors = {
				Color3.fromRGB(255, 160, 60), Color3.fromRGB(255, 120, 170), Color3.fromRGB(110, 170, 255),
				Color3.fromRGB(255, 230, 90), Color3.fromRGB(245, 245, 250),
			},
		},
	},

	-- G41: çarpan katmanı (BoostService). Kaynaklar (yağmur, G46 Robux paketi) birbirleriyle ÇARPILIR.
	-- Kap kapasitesi için bu çarpanların çarpımı MaxCapacityBoost ile sınırlanır (geliştirme seviyesi bunun dışındadır).
	Boost = {
		MaxCapacityBoost = 16,
	},

	-- G48: günlük giriş ödülü (DailyLoginService). Rewards[gün] = Leaves, çarpansız (AddLeaves). Seri bozulmaz: kaçırılan
	-- gün sayılmaz, kalınan yerden devam eder; son günden sonra 1. güne döner. Her günlük ödül UTC gününde bir kez verilir.
	-- BonusSkin: son gün için G49 görünüm Id'si (şimdilik nil = sadece Leaves; G49 doldurur ve Claimed sinyalini dinler).
	DailyLogin = {
		Rewards = { 50, 75, 100, 150, 200, 300, 500 },
		BonusSkin = "Golden" :: string?, -- G49: 7. gün kap görünümü (SkinsConfig Id, Unlock = "Login7")
		CheckInterval = 15, -- sn; açık oyunda gün dönümü kontrolü
	},

	-- G41: test kancası. Sadece Studio testinde true yapılır, yayında KAPALI kalmalı.
	-- Açıkken sunucu workspace attribute'larını dinler: DebugHour (saat 0-24), DebugRain (sn; 0 = bitir), DebugRainNow (sn; uyarısız).
	-- G42: DebugStorm (sn; 0 = bitir), DebugStormNow (sn; uyarısız).
	Debug = {
		Enabled = false,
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
	-- Weights: tür ağırlıkları (Tree, Bush, Flower, Palm, FruitTree, ...). Yeni halka için buraya [n] eklenir.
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
		-- G44b: dış çöl. Halka 6 vaha bahçesi (meyve, çiçek), halka 7 palmiye kıyısı (uzaktan görünen iri palmiyeler).
		-- Bitki sayısı halka 5'ten fazla değil (akış ve telefon bütçesi).
		[6] = {
			Count = { Min = 20, Max = 26 },
			Weights = { Tree = 0.5, Bush = 0.3, Flower = 1.2, Palm = 1.3, FruitTree = 2.0, TallGrass = 0.9, Shrub = 0.6, Bloom = 1.2 },
			SizeScale = 2.05,
		},
		[7] = {
			Count = { Min = 20, Max = 26 },
			Weights = { Tree = 0.3, Bush = 0.3, Flower = 0.7, Palm = 2.4, FruitTree = 1.3, TallGrass = 1.0, Shrub = 0.8, Bloom = 0.7 },
			SizeScale = 2.1,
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
		MountOffset = Vector3.new(0, 0.9, 0.3), -- devedeyken Humanoid.CameraOffset (stud): G38: biraz yukarı, devenin başı nişangâhın altında kalsın
	},

	-- G28: elde kap modelleri (istemci). Modeller ReplicatedStorage/Assets/Containers/<ContainerId>.
	-- Her modelde Handle parçası, Grip (tutma) ve Spout (ağız) attachment'ları var. Barrel ve TankCart'ta ayrıca GripL / GripR.
	-- Hold: "Hand" sağ elde, "Chest" iki elle göğüs önünde, "Push" önde itilir.
	-- World (G36): üçüncü şahısta Grip'in HumanoidRootPart'a göre yeri (konum karakter boyuyla ölçeklenir). Kollar IKControl
	-- ile kaba uzanır. View: birinci şahısta Grip'in kameraya göre konumu.
	-- HandR / HandL (G36): elin tutma çerçevesi (RightGripAttachment / LeftGripAttachment), Grip'e (iki elde GripR / GripL)
	-- göre. Konum kısmı her yerde, dönüş kısmı birinci şahıs kolunda kullanılır (çerçevenin "bakış"ı parmak yönü,
	-- "yukarı"sı elin önü). Gerçek kollarda el yönünü IK çözer (bilek sınırları).
	HeldItem = {
		ShowDistance = 150, -- stud; kameraya bundan uzak karakterlerin kabı güncellenmez (gizlenir), kol IK'sı kapanır
		TiltAngle = 60, -- derece; dökerken kabın öne eğilmesi (kabın kendi TiltAngle'ı varsa o geçerli)
		TiltIn = 0.12, -- sn; eğilme
		-- G35b: kap, Pouring sürdükçe eğik kalır (Water azalmasına değil, dökme durumuna bağlı).
		TiltOut = 0.25, -- sn; düzelme
		-- Yürürken sallanma G35'te Visuals.Held.Walk'a taşındı.
		Containers = {
			Spoon = { Hold = "Hand", World = CFrame.new(0.75, -0.3, -0.95), View = CFrame.new(1.3, -0.9, -2.0) * CFrame.Angles(0, math.rad(20), 0), HandR = CFrame.identity },
			Cup = { Hold = "Hand", World = CFrame.new(0.75, -0.35, -0.95), View = CFrame.new(1.35, -1.1, -2.2) * CFrame.Angles(0, math.rad(20), 0), HandR = CFrame.identity },
			Bottle = { Hold = "Hand", World = CFrame.new(0.75, -0.4, -0.95), View = CFrame.new(1.35, -1.25, -2.3) * CFrame.Angles(0, math.rad(20), 0), HandR = CFrame.identity },
			Bucket = { Hold = "Hand", World = CFrame.new(1.05, -0.65, -0.4), View = CFrame.new(1.5, -0.55, -2.8) * CFrame.Angles(0, math.rad(25), 0), TiltAngle = 45, HandR = CFrame.Angles(math.rad(-90), 0, 0) },
			WateringCan = { Hold = "Hand", World = CFrame.new(1.05, -0.65, -0.4), View = CFrame.new(1.45, -0.6, -2.7) * CFrame.Angles(0, math.rad(70), 0), TiltAngle = 40, HandR = CFrame.Angles(math.rad(-90), 0, 0) },
			Jerrycan = { Hold = "Hand", World = CFrame.new(1.05, -0.65, -0.4), View = CFrame.new(1.5, -0.55, -2.8) * CFrame.Angles(0, math.rad(40), 0), TiltAngle = 45, HandR = CFrame.Angles(math.rad(-90), 0, 0) },
			Barrel = { Hold = "Chest", World = CFrame.new(0, 0.15, -0.55), View = CFrame.new(0, -1.0, -1.1), TiltAngle = 40, HandR = CFrame.new(0.15, 0.3, 0), HandL = CFrame.new(-0.15, 0.3, 0) },
			TankCart = { Hold = "Push", World = CFrame.new(0, -0.45, -0.9), View = CFrame.new(0, -0.55, -1.4), TiltAngle = 18, HandR = CFrame.Angles(0, 0, math.rad(90)), HandL = CFrame.Angles(0, 0, math.rad(-90)) },
			-- G44: hortum takılıyken elde nozul (model koddan kurulur: Util/HoseModels)
			Nozzle = { Hold = "Hand", World = CFrame.new(0.75, -0.35, -0.95), View = CFrame.new(1.2, -1.0, -2.2) * CFrame.Angles(0, math.rad(12), 0), TiltAngle = 14, HandR = CFrame.identity },
		},
		-- G36: eller. Başkalarında (ve kuşbakışında kendinde) karakterin gerçek kolları IKControl ile kaba uzanır.
		-- Birinci şahısta kameraya bağlı ayrı bir kol modeli (avatarın kol parçaları, Shirt ve BodyColors kopyası) kabı tutar.
		Arms = {
			Enabled = true,
			IKSmooth = 0, -- sn; IKControl.SmoothTime (0: kap sallanırken el kaptan kaçmaz)
			Pole = Vector3.new(1.6, -2.0, 0.8), -- kök uzayında sağ dirseğin kırıldığı yön (sol için X ters; boyla ölçekli)
			ReachFit = 0.9, -- kabın tutma noktası omuzdan kol boyunun bu oranından uzaksa kap omza doğru çekilir
			View = {
				Length = 2.4, -- stud; birinci şahıs kolunda omuz-bilek boyu (kol bu boya uzar, omuz ekranın dışında kalsın)
				Thickness = 0.55, -- kol kalınlığı ve el boyu, avatarınkinin katı (ekranı kapatmasın)
				ShoulderR = Vector3.new(1.6, -1.9, -0.5), -- kameraya göre omuz (ekranın altında, görünmez)
				ShoulderL = Vector3.new(-1.6, -1.9, -0.5),
				PoleR = Vector3.new(1, -1, 0.5), -- dirsek bu yöne kırılır (kameraya göre)
				PoleL = Vector3.new(-1, -1, 0.5),
				Reach = 0.97, -- kol boyunun bu oranından uzak hedefte omuz hedefe doğru kayar (kol gerilmez, el kaptan kopmaz)
				AppearanceDelay = 0.5, -- sn; avatar görünüşü değişince kol modeli bu kadar sonra yeniden kurulur
			},
		},
	},

	-- Su görselleri (G29, istemci): sadece görsel taklit, oyun kuralına dokunmaz. Sayılar kulakla/gözle ayarlanır.
	WaterFx = {
		-- Dökerken akan su: çok katmanlı kavisli huzme (Core + Shimmer + Spray) + ataletli yörünge + damlalar + zemin halkaları ve seken su boncukları.
		-- Ölçek (G35b): t = sqrt(PourRate / RateRef), değerler Min..Max arası; ayrıca kap profili (Profiles) ile çeşitlenir.
		Pour = {
			MaxStreams = 6, -- aynı anda çizilen en çok akış (en yakınlar önce)
			ShowDistance = 150, -- kameradan uzak oyuncunun akışı çizilmez (stud)
			DetailDistance = 75, -- bu mesafeden yakında zemin halkaları ve 3B seken damla boncukları açılır
			FadeIn = 0.06,
			FadeOut = 0.12,
			HeadTravelTime = 0.12, -- sn; başlarken su ucu ağızdan zemine bu sürede akar
			TailDrainTime = 0.14, -- sn; durunca akış ağızdan kopup bu sürede zemine süzülür
			Gravity = 55, -- stud/sn²; huzmenin ve damlaların kavisi
			MinFlightTime = 0.16, -- sn; çok yakına dökerken aşırı dik çubuk olmasın
			MaxFlightTime = 0.65, -- sn
			-- Hareket ataleti ve ağız hızı aktarımı (yürürken / dönerken su doğal kıvrılır)
			VelocityInherit = 0.28, -- ağız dünya hızının ilk hıza aktarılma oranı
			MaxSpoutSpeed = 28, -- stud/sn; ani kamera dönüşlerinde hızı kırpar
			SpoutVelSmooth = 14, -- 1/sn; ağız hızı yumuşatma
			LandingLagSpeed = 16, -- 1/sn; iniş noktasının nişanı takip etme hızı (kıvrım hissi)
			MaxLandingLag = 3.2, -- stud; hızlı dönüşlerde en çok yatay gecikme
			MaxLateralAccel = 48, -- stud/sn²; yanal kıvrılma ivmesi üst sınırı
			PulseHz = 11, -- Hz; canlı akış titreşimi
			-- G35b: akış nişan noktasına (PourAim) düşer. Kalınlık akış hızına göre: t = sqrt(PourRate / RateRef).
			RateRef = 12,
			BeamWidthMin = 0.09,
			BeamWidthMax = 0.34,
			BeamSegments = 18,
			WidthTaperSpout = 0.62, -- ağızda sıkı, parlak çekirdek (birinci şahısta geniş kağıt şerit olmaz)
			WidthTaperImpact = 1.22, -- inişte genişleyen köpüklü akış
			ShimmerWidthScale = 0.54, -- parlak beyaz-turkuaz köpük şeridi kalınlık oranı
			ShimmerTextureLength = 2.2, -- stud; kayan köpük dokusu boyu
			ShimmerSpeedScale = 0.24, -- akış hızına göre doku kayma çarpanı
			SprayWidthSpout = 1.45, -- yumuşak kenarlı dış su/serpinti kılıfı (ağızda ince, inişe doğru açılır)
			SprayWidthImpact = 2.85,
			SprayTextureLength = 1.6,
			SpraySpeedScale = 0.18,
			Color = Color3.fromRGB(48, 198, 238),
			CoreColorSpout = Color3.fromRGB(34, 186, 232),
			CoreColorMid = Color3.fromRGB(78, 224, 248),
			CoreColorTip = Color3.fromRGB(190, 246, 255),
			ShimmerColor = Color3.fromRGB(242, 253, 255),
			SprayColor = Color3.fromRGB(196, 246, 255),
			BeamTransparency = 0.12,
			-- Havada kırılan ve düşen damlalar
			DropRateMin = 12, -- damla/sn
			DropRateMax = 65,
			DropSizeMin = 0.12,
			DropSizeMax = 0.30,
			DropSquash = -1.1, -- hız yönünde damla uzaması
			BreakupU = 0.66, -- kavisin bu oranında damlalar akıştan ayrılmaya başlar
			BreakupRateMin = 10,
			BreakupRateMax = 44,
			BreakupSpread = 16, -- derece
			-- Zemin çarpma: sıçrama, sis, genişleyen turkuaz halka, ıslak parıltı ve seken 3B damla boncukları
			ImpactInterval = 0.08, -- sn; yere değince sıçrama aralığı
			ImpactMin = 3, -- parçacık
			ImpactMax = 10,
			MistRateMin = 8,
			MistRateMax = 26,
			RippleEnabled = false, -- yerde yapay büyük mavi halka UI açılmasın (3B sıçrama ve boncuklar yeterli)
			RipplePoolSize = 14,
			RipplePoolSizeTouch = 8,
			RippleInterval = 0.14, -- sn; iniş noktasında yeni halka aralığı
			RippleLife = 0.48, -- sn
			RippleStartRadius = 0.35, -- stud
			RippleEndRadius = 2.35, -- stud (kap profiliyle ölçeklenir)
			RippleColor = Color3.fromRGB(220, 252, 255),
			RippleInnerColor = Color3.fromRGB(76, 222, 245),
			RippleStrokePx = 9,
			WetSheenEnabled = false, -- yerde düz mavi disk açılmasın
			WetSheenRadius = 1.25, -- stud; inişte ıslak parıltı diski
			WetSheenColor = Color3.fromRGB(72, 214, 242),
			WetSheenTransparency = 0.52,
			WetSheenFadeOut = 0.35, -- sn
			BeadPoolSize = 28,
			BeadPoolSizeTouch = 12,
			BeadInterval = 0.045, -- sn; seken 3B damla boncuğu aralığı
			BeadGravity = 52, -- stud/sn²
			BeadBounce = 0.38, -- yerden sekme katsayısı
			BeadLifeMin = 0.28,
			BeadLifeMax = 0.52,
			BeadSpeedMin = 5.5,
			BeadSpeedMax = 11.5,
			BeadSizeMin = 0.12,
			BeadSizeMax = 0.22,
			BeadColor = Color3.fromRGB(120, 236, 255),
			SnapRadius = 14, -- G12 sıçraması bu yarıçaptaki yeni bir akışın değdiği yerde oynar (stud)
			SnapWindow = 1.0, -- sn
			-- Kap başına akış profili (Width: kalınlık, Lift: ilk yukarı kalkış, Spread: dağılma, Splash: zemin etkisi, Pulse: glug titreşimi, Pressure: kayma hızı)
			Profiles = {
				Spoon = { Width = 0.62, Lift = 1.2, Spread = 0.75, Splash = 0.72, Pulse = 0.05, Pressure = 0.85 },
				Cup = { Width = 0.76, Lift = 1.6, Spread = 0.85, Splash = 0.84, Pulse = 0.05, Pressure = 0.92 },
				Bottle = { Width = 0.82, Lift = 2.2, Spread = 0.72, Splash = 0.90, Pulse = 0.11, Pressure = 1.05 },
				Bucket = { Width = 1.15, Lift = 1.8, Spread = 1.25, Splash = 1.18, Pulse = 0.08, Pressure = 1.00 },
				WateringCan = { Width = 1.05, Lift = 3.2, Spread = 1.45, Splash = 1.14, Pulse = 0.04, Pressure = 1.15 },
				Jerrycan = { Width = 1.12, Lift = 2.4, Spread = 1.05, Splash = 1.15, Pulse = 0.12, Pressure = 1.08 },
				Barrel = { Width = 1.35, Lift = 2.0, Spread = 1.30, Splash = 1.32, Pulse = 0.09, Pressure = 1.05 },
				TankCart = { Width = 1.48, Lift = 2.8, Spread = 1.35, Splash = 1.42, Pulse = 0.06, Pressure = 1.18 },
				Nozzle = { Width = 0.92, Lift = 4.5, Spread = 0.65, Splash = 1.25, Pulse = 0.03, Pressure = 1.45 },
				Default = { Width = 1.00, Lift = 2.0, Spread = 1.00, Splash = 1.00, Pulse = 0.06, Pressure = 1.00 },
			},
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

	-- Tam ekran etkileşimli çöl haritası (MapController; M tuşu veya ActionDock Map ile açılır)
	Map = {
		OpenKey = Enum.KeyCode.M,
		RefreshInterval = 0.08, -- sn (~12.5 Hz; sadece harita açıkken güncellenir)
		WorldPadding = 0.65, -- tam haritada dış halka etrafında ek hücre payı
	},

	-- Kap boşalınca en yakın su kaynaklarını parlatan rehber (WaterGuideController)
	WaterGuide = {
		Enabled = true,
		MaxSources = 2, -- aynı anda en yakın kaç su kaynağı parlasın
		MaxDistance = 260, -- stud; en yakın kaynak her zaman gösterilir, ikincisi bu menzil içindeyse
		UpdateInterval = 0.25, -- sn
		PulseHz = 1.6, -- yumuşak nefes alan turkuaz parlama frekansı
		FillColor = Color3.fromRGB(48, 226, 245),
		OutlineColor = Color3.fromRGB(190, 252, 255),
		BeamHeight = 12, -- stud; ağaçların arasından bile görünen zarif su parıltısı sütunu
	},

	-- Yapı sınırına ulaşınca kurulu yapıları altın ışıkla gösteren bulucu (StructureController.LocateKind)
	StructureLocate = {
		Duration = 12, -- sn; parlama süresi
		PulseHz = 2.0,
		FillColor = Color3.fromRGB(255, 204, 58),
		OutlineColor = Color3.fromRGB(255, 248, 200),
		BeamHeight = 22, -- stud; uzak halkalardaki eski yapıları görmek için göğe ışık sütunu
	},
}

return table.freeze(GameConfig)
