--!strict
-- AdminConfig: sunucu yetkili admin paneli yapılandırması ve güvenlik sınırları.
-- Yetkilendirme listesi ve tüm limitler sadece burada durur.

local AdminConfig = {}

-- Yetkili Roblox UserId listesi (sunucu ek olarak game.CreatorId kontrolü yapar).
AdminConfig.AllowedUserIds = table.freeze({
	[603531421] = true, -- buheca (owner)
})

-- Hız sınırı, kötüye kullanım ve değer limitleri
AdminConfig.ActionCooldown = 0.35 -- sn; yetkili başına işlem aralığı
AdminConfig.MaxLeavesDelta = 100000 -- tek işlemde en çok +/- Leaves
AdminConfig.MinSpeedMultiplier = 1
AdminConfig.MaxSpeedMultiplier = 4
AdminConfig.MaxAnnouncementLen = 120
AdminConfig.MaxKickReasonLen = 120
AdminConfig.UnauthorizedKickThreshold = 5 -- pencere içinde bu kadar yetkisiz istekte kick
AdminConfig.UnauthorizedWindow = 10 -- sn; yetkisiz istek sayım penceresi
AdminConfig.OpenKey = Enum.KeyCode.F2

-- Hava süresi limitleri (sn)
AdminConfig.RainDuration = table.freeze({
	Min = 30,
	Max = 600,
	Default = 120,
})

AdminConfig.StormDuration = table.freeze({
	Min = 30,
	Max = 300,
	Default = 60,
})

-- Işınlama konumları
AdminConfig.TeleportOasisPos = Vector3.new(0, 4, -22)
AdminConfig.TeleportZoneY = 4
AdminConfig.TeleportSideOffset = 4 -- stud; oyuncunun yanına ışınlama mesafesi

-- Varsayılan oyuncu mesajları (kısa, sade İngilizce)
AdminConfig.DefaultKickReason = "Removed by admin"
AdminConfig.UnauthorizedKickReason = "Unauthorized admin request"

-- İzin verilen uzak işlem adları (açık beyaz liste)
AdminConfig.AllowedActions = table.freeze({
	GetPlayers = true,
	AddLeaves = true,
	RefillWater = true,
	UnlockAllContainers = true,
	MaxUpgrades = true,
	StartRain = true,
	StartStorm = true,
	ClearWeather = true,
	SetTime = true,
	CompleteZone = true,
	Teleport = true,
	BringPlayer = true,
	SetSpeed = true,
	KickPlayer = true,
	Announce = true,
})

-- Saf UserId yetki kontrolü (attribute, isim veya istemci bayrağı asla okunmaz).
function AdminConfig.IsAuthorizedUserId(userId: unknown): boolean
	if type(userId) ~= "number" or userId ~= userId or userId == math.huge or userId == -math.huge or math.floor(userId) ~= userId then
		return false
	end
	if AdminConfig.AllowedUserIds[userId] == true then
		return true
	end
	if game.CreatorType == Enum.CreatorType.User and game.CreatorId > 0 and userId == game.CreatorId then
		return true
	end
	return false
end

-- Oyuncu örneği için yetki kontrolü (sunucuda ek olarak player.Parent == Players doğrulanır).
function AdminConfig.IsAdmin(player: unknown): boolean
	if typeof(player) ~= "Instance" or not (player :: Instance):IsA("Player") then
		return false
	end
	return AdminConfig.IsAuthorizedUserId((player :: Player).UserId)
end

return table.freeze(AdminConfig)
