--!strict
-- SkinService (G49): kap ve deve görünümleri (sahiplik, kuşanma, satın alma ve ödül açılımları).
-- Sunucu yetkilidir: tür, varlık, sahiplik ve fiyat sadece sunucuda doğrulanır.
-- Kayıt: data.Skins = { Owned = { [skinId] = true }, Container = "", Camel = "" }
-- Varsayılan (Default = true) görünümler kayıtta tutulmaz; her zaman sahiplidir ve kuşanılınca "" olur.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local SkinsConfig = require(Config:WaitForChild("SkinsConfig"))
local ZonesConfig = require(Config:WaitForChild("ZonesConfig"))
local QuestsConfig = require(Config:WaitForChild("QuestsConfig"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local SkinAction = Remotes:WaitForChild("SkinAction") :: RemoteFunction
local Notify = Remotes:WaitForChild("Notify") :: RemoteEvent

local SkinService = {}

local DataService: any
local ShopService: any
local DailyLoginService: any
local QuestService: any
local ZoneService: any

local lastEquip: { [Player]: number } = {}

type SkinsData = {
	Owned: { [string]: boolean },
	Container: string,
	Camel: string,
}

local function fail(key: string)
	return { Ok = false, Error = key }
end

local function setIfChanged(player: Player, name: string, value: any)
	if player:GetAttribute(name) ~= value then
		player:SetAttribute(name, value)
	end
end

-- Kayıttaki Skins tablosunu doğrular: bilinmeyen veya varsayılan Id'leri Owned'dan atar,
-- geçersiz veya sahip olunmayan kuşanılmış görünümleri "" yapar.
local function sanitizeSkins(data: any): SkinsData
	if type(data.Skins) ~= "table" then
		data.Skins = { Owned = {}, Container = "", Camel = "" }
	end
	local skins = data.Skins
	local cleanOwned: { [string]: boolean } = {}
	if type(skins.Owned) == "table" then
		for id, flag in skins.Owned do
			if type(id) == "string" and flag == true then
				local def = SkinsConfig.ById[id]
				if def and not def.Default then
					cleanOwned[id] = true
				end
			end
		end
	end
	skins.Owned = cleanOwned

	for _, kind in SkinsConfig.Kinds do
		local eq = skins[kind]
		if type(eq) ~= "string" then
			skins[kind] = ""
		elseif eq ~= "" then
			local def = SkinsConfig.ById[eq]
			if not def or def.Kind ~= kind or def.Default or not cleanOwned[eq] then
				skins[kind] = ""
			end
		end
	end

	return skins
end

-- Sahiplik ve kuşanılan görünümleri Player attribute'larına yazar (sadece değiştiyse).
local function publish(player: Player)
	local data = DataService:GetData(player)
	if not data then
		return
	end
	local skins = sanitizeSkins(data)
	local ownedList: { string } = {}
	for _, def in SkinsConfig.List do
		if not def.Default and skins.Owned[def.Id] == true then
			table.insert(ownedList, def.Id)
		end
	end
	setIfChanged(player, SkinsConfig.Attributes.Owned, table.concat(ownedList, ","))
	setIfChanged(player, SkinsConfig.Attributes.Container, skins.Container)
	setIfChanged(player, SkinsConfig.Attributes.Camel, skins.Camel)
end

-- Verilen halkadaki tüm bölgeler tamamlandı mı?
local function isRingCompleted(ring: number): boolean
	local count = 0
	for _, z in ZonesConfig.List do
		if z.Ring == ring then
			count += 1
			local zone = ZoneService:GetZoneById(z.Id)
			if not zone or zone:GetAttribute("Completed") ~= true then
				return false
			end
		end
	end
	return count > 0
end

function SkinService:IsOwned(player: Player, skinId: string): boolean
	if type(skinId) ~= "string" then
		return false
	end
	local def = SkinsConfig.ById[skinId]
	if not def then
		return false
	end
	if def.Default then
		return true
	end
	local data = DataService:GetData(player)
	if not data or type(data.Skins) ~= "table" or type(data.Skins.Owned) ~= "table" then
		return false
	end
	return data.Skins.Owned[def.Id] == true
end

function SkinService:Grant(player: Player, skinId: string, silent: boolean?): boolean
	if type(skinId) ~= "string" then
		return false
	end
	local def = SkinsConfig.ById[skinId]
	if not def or def.Default then
		return false
	end
	local data = DataService:GetData(player)
	if not data or not player:GetAttribute("DataLoaded") then
		return false
	end
	local skins = sanitizeSkins(data)
	if skins.Owned[def.Id] == true then
		return false
	end

	skins.Owned[def.Id] = true
	DataService:MarkDirty(player)
	publish(player)
	if not silent then
		Notify:FireClient(player, { Type = "Info", Key = "SkinUnlocked" })
	end
	return true
end

function SkinService:Equip(player: Player, skinId: string): (boolean, string?)
	if type(skinId) ~= "string" then
		return false, "Invalid"
	end
	local def = SkinsConfig.ById[skinId]
	if not def then
		return false, "Invalid"
	end
	local data = DataService:GetData(player)
	if not data or not player:GetAttribute("DataLoaded") then
		return false, "NotLoaded"
	end

	local now = os.clock()
	if now - (lastEquip[player] or -math.huge) < SkinsConfig.EquipCooldown then
		return false, "Busy"
	end

	local skins = sanitizeSkins(data)
	if not def.Default and skins.Owned[def.Id] ~= true then
		return false, "NotOwned"
	end

	lastEquip[player] = now
	local value = if def.Default then "" else def.Id
	if (skins :: any)[def.Kind] ~= value then
		(skins :: any)[def.Kind] = value
		DataService:MarkDirty(player)
		publish(player)
	end
	return true, nil
end

function SkinService:Buy(player: Player, skinId: string)
	if type(skinId) ~= "string" then
		return fail("Invalid")
	end
	local def = SkinsConfig.ById[skinId]
	if not def then
		return fail("Invalid")
	end

	return ShopService.WithLock(player, function(data: any)
		local skins = sanitizeSkins(data)
		if def.Default or skins.Owned[def.Id] == true then
			return fail("Owned")
		end
		if type(def.Price) ~= "number" or def.Price <= 0 then
			return fail("NoPrice")
		end
		if not DataService:TrySpendLeaves(player, def.Price) then
			return fail("NotEnough")
		end
		SkinService:Grant(player, def.Id, true)
		ShopService.Purchased:Fire(player, "Skin", def.Id)
		return { Ok = true, SkinId = def.Id }
	end)
end

local function handleAction(player: Player, action: any, skinId: any)
	if type(action) ~= "string" or type(skinId) ~= "string" then
		return fail("Invalid")
	end
	if action == "Buy" then
		return SkinService:Buy(player, skinId)
	elseif action == "Equip" then
		local ok, err = SkinService:Equip(player, skinId)
		if ok then
			return { Ok = true, SkinId = skinId }
		end
		return fail(err or "Failed")
	end
	return fail("Invalid")
end

local function onProfileLoaded(player: Player)
	local data = DataService:GetData(player)
	if not data then
		return
	end
	sanitizeSkins(data)
	-- Hikaye zinciri zaten bitmişse ödül görünümlerini sessizce ver.
	if
		type(data.Quests) == "table"
		and type(data.Quests.Story) == "table"
		and type(data.Quests.Story.Step) == "number"
		and data.Quests.Story.Step > #QuestsConfig.Story
	then
		for _, skin in SkinsConfig.GetByUnlock("Story") do
			SkinService:Grant(player, skin.Id, true)
		end
	end
	publish(player)
end

function SkinService:Init()
	DataService = require(script.Parent:WaitForChild("DataService"))
	ShopService = require(script.Parent:WaitForChild("ShopService"))
	DailyLoginService = require(script.Parent:WaitForChild("DailyLoginService"))
	QuestService = require(script.Parent:WaitForChild("QuestService"))
	ZoneService = require(script.Parent:WaitForChild("ZoneService"))
end

function SkinService:Start()
	SkinAction.OnServerInvoke = function(player: Player, action: any, skinId: any)
		local ok, result = pcall(handleAction, player, action, skinId)
		if ok and type(result) == "table" then
			return result
		end
		warn("[SkinService] beklenmeyen hata:", result)
		return fail("Failed")
	end

	DataService.ProfileLoaded:Connect(function(player: Player)
		onProfileLoaded(player)
	end)
	for _, player in Players:GetPlayers() do
		if DataService:GetData(player) and player:GetAttribute("DataLoaded") then
			task.spawn(onProfileLoaded, player)
		end
	end

	-- Günlük giriş 7. gün ödül görünümü
	DailyLoginService.Claimed:Connect(function(player: Player, _day: number, _reward: number, skin: string?)
		if type(skin) == "string" then
			local def = SkinsConfig.ById[skin]
			if def and def.Unlock == "Login7" then
				SkinService:Grant(player, def.Id, false)
			end
		end
	end)

	-- Halka tamamlama ödül görünümleri (çöldeki verisi yüklü tüm oyunculara)
	ZoneService.ZoneCompleted:Connect(function(_zone: Model, zoneId: number)
		local zoneDef = ZonesConfig.ById[zoneId]
		if not zoneDef then
			return
		end
		for unlockName, ring in SkinsConfig.UnlockRing do
			if ring == zoneDef.Ring and isRingCompleted(ring) then
				local rewardSkins = SkinsConfig.GetByUnlock(unlockName)
				if #rewardSkins > 0 then
					for _, player in Players:GetPlayers() do
						if DataService:GetData(player) and player:GetAttribute("DataLoaded") then
							for _, skin in rewardSkins do
								SkinService:Grant(player, skin.Id, false)
							end
						end
					end
				end
			end
		end
	end)

	-- Hikaye finali ödül görünümleri
	local lastStory = QuestsConfig.Story[#QuestsConfig.Story]
	QuestService.QuestCompleted:Connect(function(player: Player, kind: string, id: string, _reward: number)
		if kind == "Story" and lastStory and id == lastStory.Id then
			for _, skin in SkinsConfig.GetByUnlock("Story") do
				SkinService:Grant(player, skin.Id, false)
			end
		end
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		lastEquip[player] = nil
	end)
end

return SkinService
