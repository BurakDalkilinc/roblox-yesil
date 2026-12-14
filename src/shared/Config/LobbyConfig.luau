--!strict
-- Lobi ve çöl arası oturum ayarları (G30). Lobi ve çöl place'i bu modülü ortak kullanır.

local LobbyConfig = {
	-- Place Id'leri: yayından sonra doldurulur (0 = yayınlanmamış / Studio). Biri 0 iken ışınlama yapılmaz,
	-- lobi "Teleport (Studio)" bilgisi verir, çöl "Lobby" düğmesinde "Not available here" gösterir.
	DesertPlaceId = 130480777741764,
	LobbyPlaceId = 99070208938467,

	-- Pedler
	PadCount = 4,
	PadCapacity = 4, -- bir pedde en çok kişi
	Countdown = 15, -- sn; pede ilk basılınca başlar, yeni gelen sıfırlamaz
	PadRadius = 7, -- stud; ped merkezine yatay uzaklık (ped yarıçapı 6 + tolerans)
	PadHeight = 8, -- stud; ped yüzeyinin üstünde bu yüksekliğe kadar duran oyuncu pedde sayılır
	PadPollInterval = 0.2, -- sn; pedde kim var kontrolü
	TeleportTimeout = 20, -- sn; ışınlanma bu sürede bitmezse ped yeniden açılır

	-- Çöl ve kayıt yuvaları
	MaxPlayersPerDesert = 4, -- bir çöl sunucusunda en çok kişi (dolu ise "Full")
	MaxSaveSlots = 3, -- host başına dünya kayıt yuvası sayısı (Slot 1..3)

	-- MemoryStore süreleri (sn)
	SessionTtl = 2 * 60 * 60, -- reserved sunucu -> host kaydı; çöl açıkken yenilenir
	ActiveTtl = 3 * 60, -- host -> aktif çöl kaydı; çöl her ActiveHeartbeat'te yeniler, kapanırken siler
	ActiveHeartbeat = 60,

	-- Arkadaş listesi (Join friend)
	FriendsRefresh = 15, -- sn; lobi sunucusu aktif çöl listesini en çok bu sıklıkla okur
	FriendsCacheTime = 120, -- sn; oyuncunun arkadaş listesi bu süre önbellekte kalır

	-- Remote sıklık sınırları (sn)
	PadActionCooldown = 0.5,
	JoinFriendCooldown = 1,
	SlotActionCooldown = 0.8,
	ReturnToLobbyCooldown = 3,
}

return LobbyConfig
