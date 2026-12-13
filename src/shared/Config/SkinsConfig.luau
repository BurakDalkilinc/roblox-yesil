--!strict
-- Görünüm tablosu (G49): kap ve deve görünümleri. Robux ile satılmaz.
-- Her görünümde ya Price (Leaves, mağazadan alınır) ya da Unlock (ödül olarak açılır) vardır.
-- Varsayılan "Classic" görünümler (Default = true) her zaman sahiplidir, kuşanınca attribute "" olur.
-- Kap görünümü: Color (ana gövde = "Frame" parçası), Accent (şişe bağlantıları = "Fittings"), Material (isteğe bağlı).
-- Deve görünümü: Blanket (örtü), Stripe (şeritler), Tassel (püsküller), Saddle (eyer: Seat, Cantle).

export type Skin = {
	Id: string,
	Kind: string, -- "Container" | "Camel"
	DisplayName: string,
	Default: boolean?,
	Price: number?, -- Leaves
	Unlock: string?, -- "Login7" | "Ring3" | "Ring5" | "Story"
	Color: Color3?,
	Accent: Color3?,
	Material: Enum.Material?,
	Blanket: Color3?,
	Stripe: Color3?,
	Tassel: Color3?,
	Saddle: Color3?,
	Order: number?,
}

local SkinsConfig = {}

SkinsConfig.Kinds = { "Container", "Camel" }

-- Player attribute adları (sunucu yazar, istemci okur)
SkinsConfig.Attributes = {
	Owned = "SkinsOwned", -- virgüllü Id listesi
	Container = "SkinContainer", -- kuşanılan kap görünümü ("" = Classic)
	Camel = "SkinCamel", -- kuşanılan deve görünümü ("" = Classic)
}

-- Teknik sabit: kuşanma isteği aralığı (sn). Satın alma ShopService'in ortak aralığını kullanır.
SkinsConfig.EquipCooldown = 0.3

-- Ödüllü açılım koşulları. Ring: bu halkanın tüm bölgeleri yeşil olunca. Metinler mağazada gösterilir.
SkinsConfig.UnlockRing = { Ring3 = 3, Ring5 = 5 }
SkinsConfig.UnlockInfo = {
	Login7 = { Text = "Daily reward", Value = "Day 7" },
	Ring3 = { Text = "Green a ring", Value = "Ring 3" },
	Ring5 = { Text = "Green a ring", Value = "Ring 5" },
	Story = { Text = "Finish the story", Value = "Finale" },
}

SkinsConfig.List = {
	-- Kap görünümleri
	{ Id = "ClassicContainer", Kind = "Container", DisplayName = "Classic", Default = true, Order = 1 },
	{ Id = "Clay", Kind = "Container", DisplayName = "Clay", Price = 600, Color = Color3.fromRGB(176, 98, 64), Accent = Color3.fromRGB(240, 200, 160), Order = 2 },
	{ Id = "Ocean", Kind = "Container", DisplayName = "Ocean", Price = 900, Color = Color3.fromRGB(40, 120, 200), Accent = Color3.fromRGB(225, 245, 255), Order = 3 },
	{ Id = "DesertRose", Kind = "Container", DisplayName = "Desert Rose", Price = 1_500, Color = Color3.fromRGB(214, 120, 140), Accent = Color3.fromRGB(255, 220, 205), Order = 4 },
	{ Id = "NeonGreen", Kind = "Container", DisplayName = "Neon Green", Price = 2_500, Color = Color3.fromRGB(90, 240, 90), Accent = Color3.fromRGB(20, 70, 25), Order = 5 },
	{ Id = "Frost", Kind = "Container", DisplayName = "Frost", Unlock = "Ring3", Color = Color3.fromRGB(170, 225, 245), Accent = Color3.fromRGB(255, 255, 255), Order = 6 },
	{ Id = "Golden", Kind = "Container", DisplayName = "Golden", Unlock = "Login7", Color = Color3.fromRGB(240, 190, 50), Accent = Color3.fromRGB(255, 232, 140), Material = Enum.Material.Metal, Order = 7 },
	-- Deve görünümleri
	{ Id = "ClassicCamel", Kind = "Camel", DisplayName = "Classic", Default = true, Order = 1 },
	{ Id = "Nomad", Kind = "Camel", DisplayName = "Nomad", Price = 1_200, Blanket = Color3.fromRGB(96, 128, 70), Stripe = Color3.fromRGB(230, 215, 170), Tassel = Color3.fromRGB(200, 160, 80), Saddle = Color3.fromRGB(92, 60, 38), Order = 2 },
	{ Id = "Festival", Kind = "Camel", DisplayName = "Festival", Price = 3_000, Blanket = Color3.fromRGB(150, 60, 170), Stripe = Color3.fromRGB(255, 200, 60), Tassel = Color3.fromRGB(60, 200, 190), Saddle = Color3.fromRGB(120, 70, 50), Order = 3 },
	{ Id = "Royal", Kind = "Camel", DisplayName = "Royal", Unlock = "Ring5", Blanket = Color3.fromRGB(40, 70, 160), Stripe = Color3.fromRGB(245, 210, 90), Tassel = Color3.fromRGB(245, 210, 90), Saddle = Color3.fromRGB(70, 45, 90), Order = 4 },
	{ Id = "Night", Kind = "Camel", DisplayName = "Night", Unlock = "Story", Blanket = Color3.fromRGB(30, 36, 70), Stripe = Color3.fromRGB(150, 170, 255), Tassel = Color3.fromRGB(200, 210, 255), Saddle = Color3.fromRGB(40, 40, 56), Order = 5 },
} :: { Skin }

SkinsConfig.ById = {} :: { [string]: Skin }
SkinsConfig.ByKind = { Container = {}, Camel = {} } :: { [string]: { Skin } }
SkinsConfig.DefaultByKind = {} :: { [string]: string }
for _, skin in SkinsConfig.List do
	SkinsConfig.ById[skin.Id] = skin
	table.insert(SkinsConfig.ByKind[skin.Kind], skin)
	if skin.Default then
		SkinsConfig.DefaultByKind[skin.Kind] = skin.Id
	end
end

-- Kartta gösterilen renk örnekleri (en çok 3).
function SkinsConfig.GetSwatch(skin: Skin): { Color3 }
	local colors = {}
	local fields = if skin.Kind == "Container" then { "Color", "Accent" } else { "Blanket", "Stripe", "Tassel" }
	for _, field in fields do
		local c = (skin :: any)[field]
		if typeof(c) == "Color3" then
			table.insert(colors, c)
		end
	end
	return colors
end

-- Ödüllü açılım için görünüm Id'leri (koşul adına göre).
function SkinsConfig.GetByUnlock(unlock: string): { Skin }
	local result = {}
	for _, skin in SkinsConfig.List do
		if skin.Unlock == unlock then
			table.insert(result, skin)
		end
	end
	return result
end

return SkinsConfig
