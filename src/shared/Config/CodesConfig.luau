--!strict
-- Hediye kodları ve topluluk hedefi ayarları (CodesConfig).
-- Tüm kodlar büyük harfle karşılaştırılır; her kod bir dünya kaydında tek kez kullanılabilir.
-- Beğeni hedefi tutunca yeni kodu buraya tek satırda ekleyip yayınlaman yeterli!

export type CodeDef = {
	Code: string,
	Leaves: number,
	Active: boolean,
}

local CodesConfig = {}

CodesConfig.RedeemCooldown = 1.5 -- sn; oyuncu başına kod deneme aralığı
CodesConfig.MaxLength = 24

CodesConfig.List = {
	-- Açılış teşekkür kodu (herkese açık)
	{ Code = "WELCOME", Leaves = 50, Active = true },
	-- Topluluk beğeni hedefleri (hedefe ulaşınca Active = true yapıp yayınla):
	{ Code = "GREEN50", Leaves = 100, Active = false },
	{ Code = "OASIS100", Leaves = 200, Active = false },
	{ Code = "DESERT250", Leaves = 400, Active = false },
} :: { CodeDef }

CodesConfig.ByCode = {} :: { [string]: CodeDef }
for _, entry in CodesConfig.List do
	CodesConfig.ByCode[string.upper(entry.Code)] = entry
end

return table.freeze(CodesConfig)
