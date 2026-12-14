--!strict
-- Drone (G47). Mağazadan alınır ve seviyelenir (en çok 3 adet, her biri 1..5 seviye). Oyuncu drone'u bir çöl
-- bölgesine yollar; drone bölgenin üstünde uçar, kuru 2x2 hücrelik blokları yavaşça sular, deposu bitince vahaya
-- ya da vahaya bağlı bir kanala gidip dolar ve geri döner.
-- Kayıt: oyuncu kaydında Drones = { { Level, ZoneId } } (ZoneId 0 = boşta). Oyuncu attribute'u "DroneLevels" seviyeleri
-- virgüllü metin olarak yayınlar (örn. "3,1").
-- Sunucu ve istemci aynı fonksiyonları kullanır.
--
-- Çalışma zamanı attribute sözleşmesi (sunucu yazar, istemci okur):
--   workspace[DroneConfig.FolderName] bir Folder'dır. Her aktif drone, bu klasörün altında "<OwnerUserId>_<Index>"
--   adlı bir alt Folder olarak durur ve şu attribute'ları taşır:
--     OwnerUserId (number): drone'un sahibi oyuncunun UserId'si
--     Index       (number): oyuncunun kaçıncı drone'u (1..MaxCount)
--     Level       (number): drone seviyesi (1..MaxLevel)
--     State       (string): "Idle" | "Flying" | "Working" | "Filling" | "Shelter"
--     ZoneId      (number): hedef bölge Id'si (0 = hedef yok)
--     Tank        (number): depo doluluk oranı (0..1, 0.01'e yuvarlanmış)
--     From        (Vector3): geçerli uçuş parçasının başlangıç dünya konumu
--     To          (Vector3): geçerli uçuş parçasının bitiş dünya konumu
--     T0          (number): geçerli parçanın başladığı sunucu zamanı (workspace:GetServerTimeNow())
--     Dur         (number): parçanın süresi (sn); istemci T0..T0+Dur boyunca From->To arası enterpole eder, sonra To'da kalır
--     Spray       (boolean): su püskürtülürken true

export type Level = {
	Tank: number, -- su birimi; tek dolumda taşıdığı su
	Rate: number, -- su/sn; püskürtme hızı
	Speed: number, -- stud/sn; uçuş hızı
}

local DroneConfig = {}

DroneConfig.DisplayName = "Drone"
DroneConfig.Description = "Waters a zone for you"
DroneConfig.MaxCount = 3
DroneConfig.MaxLevel = 5
DroneConfig.AttributeName = "DroneLevels"
DroneConfig.FolderName = "Drones"

-- Fiyatlar: yeni drone alımı sayıya göre artar; seviye yükseltme her drone için kendi seviyesinden hesaplanır.
DroneConfig.BuyPrices = { 600, 1800, 5400 } :: { number }
DroneConfig.UpgradeBase = 500 -- Lv1 -> Lv2 yükseltme fiyatı
DroneConfig.UpgradeGrowth = 1.8 -- seviye başına yükseltme fiyat çarpanı

assert(#DroneConfig.BuyPrices == DroneConfig.MaxCount, "DroneConfig: BuyPrices sayısı MaxCount ile aynı olmalı")

DroneConfig.Levels = {
	{ Tank = 30, Rate = 0.6, Speed = 16 },
	{ Tank = 45, Rate = 0.8, Speed = 20 },
	{ Tank = 65, Rate = 1.1, Speed = 24 },
	{ Tank = 90, Rate = 1.5, Speed = 28 },
	{ Tank = 135, Rate = 2.0, Speed = 32 },
} :: { Level }

assert(#DroneConfig.Levels == DroneConfig.MaxLevel, "DroneConfig: Levels sayısı MaxLevel ile aynı olmalı")

-- Davranış (sunucu simülasyonu)
DroneConfig.TickInterval = 0.2 -- sn; sunucu simülasyon adımı
DroneConfig.BlockCells = 2 -- bir sulama bloğunun kenarındaki su hücresi sayısı (2x2 hücre)
DroneConfig.MinDryFraction = 0.5 -- bloğun boş su oranı en az bu kadarsa "yeterince kuru" sayılır
DroneConfig.FillSeconds = 4 -- sn; kaynakta deponun tam dolma süresi
DroneConfig.RainFillMultiplier = 2 -- yağmurda dolum hızı çarpanı
DroneConfig.FlyHeight = 14 -- stud; seyir yüksekliği (zemin üstü)
DroneConfig.WorkHeight = 7 -- stud; sulama yüksekliği
DroneConfig.SourceHeight = 6 -- stud; kaynakta dolum yüksekliği
DroneConfig.HomeHeight = 4 -- stud; boştayken bekleme yüksekliği
DroneConfig.HomeOffset = 8 -- stud; vaha su kenarının dışında bekleme uzaklığı (Index'e göre yayılır)
DroneConfig.ArriveDistance = 1 -- stud; hedefe varış eşiği
DroneConfig.SeparationDistance = 14 -- stud; aynı bölgedeki drone'lar arası en az yatay ayrım (iç içe girmesin)
DroneConfig.SourceSpread = 3.2 -- stud; kaynakta dolum yaparken drone'lar arası yatay açılma
DroneConfig.AltitudeStep = 0.7 -- stud; birden fazla drone aynı bölgedeyken hafif irtifa katmanı
DroneConfig.ActionCooldown = 0.4 -- sn; oyuncu başına uzak çağrı aralığı

-- Görünüm (yalnızca istemci, denge sayısı değil)
DroneConfig.Visual = {
	Scale = 1.65, -- drone boyut ölçeği (uzaktan daha net ve gösterişli)
	ShowDistance = 450, -- stud; kameradan bundan uzak drone gizlenir
	SprayDistance = 155, -- stud; su parçacıkları yalnızca kamera bundan yakınsa açılır
	FarDistance = 120, -- stud; bundan uzak drone seyrek güncellenir
	FarEvery = 3, -- FarDistance ötesinde her N karede bir güncelleme
	PropellerSpeed = 40, -- rad/sn; pervane dönüş hızı
	BobAmplitude = 0.48, -- stud; havada süzülme genliği
	BobSpeed = 2, -- rad/sn; süzülme hızı
	TiltMax = 0.25, -- rad; uçarken öne yatma üst sınırı
	-- Drone bir bölgeye çağrılınca hedefte beliren ışıklı uyarı sütunu ve nabız halkaları
	Beacon = {
		Duration = 4.6, -- sn; ışıklı uyarının toplam süresi
		BeamHeight = 36, -- stud; göğe yükselen ışık sütunu boyu
		BeamRadius = 1.35, -- stud; ışık sütunu yarıçapı
		RingStartRadius = 3.5, -- stud; yerdeki ışıklı halka başlangıç yarıçapı
		RingEndRadius = 18.0, -- stud; genişleyen halka bitiş yarıçapı
		PulseHz = 1.35, -- Hz; halka nabız hızı
		LightRange = 28, -- stud; taban PointLight menzili
		LightBrightness = 2.6,
		Color = Color3.fromRGB(92, 238, 224), -- parlak vaha turkuazı
		AccentColor = Color3.fromRGB(255, 224, 108), -- sıcak altın parıltı
	},
	Colors = {
		Body = Color3.fromRGB(242, 238, 224),
		Accent = Color3.fromRGB(62, 188, 102),
		Rotor = Color3.fromRGB(54, 56, 62),
		Water = Color3.fromRGB(110, 205, 255),
		StatusGlow = Color3.fromRGB(92, 240, 222),
	},
}

-- Seviyeyi 0..MaxLevel arası tam sayıya kısar; bozuk değer 0 olur.
function DroneConfig.ClampLevel(level: any): number
	if type(level) ~= "number" or level ~= level or level == math.huge or level == -math.huge then
		return 0
	end
	return math.clamp(math.floor(level), 0, DroneConfig.MaxLevel)
end

-- Seviyenin etkileri (0 = yok: nil).
function DroneConfig.Stats(level: any): Level?
	local l = DroneConfig.ClampLevel(level)
	if l < 1 then
		return nil
	end
	return DroneConfig.Levels[l]
end

-- Yeni drone satın alma fiyatı (ownedCount = mevcut drone sayısı). MaxCount dolunca nil.
function DroneConfig.GetBuyPrice(ownedCount: any): number?
	if type(ownedCount) ~= "number" or ownedCount ~= ownedCount or ownedCount == math.huge or ownedCount == -math.huge then
		return nil
	end
	local n = math.floor(ownedCount)
	if n < 0 or n >= DroneConfig.MaxCount then
		return nil
	end
	return DroneConfig.BuyPrices[n + 1]
end

-- L -> L+1 yükseltme fiyatı. Geçersiz ya da son seviyede nil.
function DroneConfig.GetUpgradePrice(level: any): number?
	local l = DroneConfig.ClampLevel(level)
	if l < 1 or l >= DroneConfig.MaxLevel then
		return nil
	end
	return math.floor(DroneConfig.UpgradeBase * DroneConfig.UpgradeGrowth ^ (l - 1) + 1e-9)
end

-- Virgüllü seviye metnini (örn. "3,1") 1..MaxLevel aralığında en çok MaxCount elemanlı diziye çevirir; bozuk parçalar atlanır.
function DroneConfig.ParseLevels(raw: any): { number }
	local out: { number } = {}
	if type(raw) ~= "string" or raw == "" then
		return out
	end
	for _, part in string.split(raw, ",") do
		local l = DroneConfig.ClampLevel(tonumber(part))
		if l >= 1 then
			table.insert(out, l)
			if #out >= DroneConfig.MaxCount then
				break
			end
		end
	end
	return out
end

-- Seviye dizisini attribute/kayıt metnine (örn. "3,1") çevirir.
function DroneConfig.FormatLevels(levels: { number }): string
	if type(levels) ~= "table" then
		return ""
	end
	local parts: { string } = {}
	for _, v in levels do
		local l = DroneConfig.ClampLevel(v)
		if l >= 1 then
			table.insert(parts, tostring(l))
			if #parts >= DroneConfig.MaxCount then
				break
			end
		end
	end
	return table.concat(parts, ",")
end

return table.freeze(DroneConfig)
