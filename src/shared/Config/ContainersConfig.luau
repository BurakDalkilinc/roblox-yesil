--!strict
-- Kap tablosu (PLAN.md 4.1). Tüm kap denge sayıları burada durur.
-- G24 (PLAN 9.7): bölge 150 su ister, en büyük kap bir bölgenin ~1/4'ü. Sayılar G24 simülasyonuyla kesinleşti.

export type Container = {
	Id: string,
	DisplayName: string,
	Capacity: number,
	FillTime: number,
	PourRate: number, -- su/sn; yeni kapla dökme hızı da hissedilir biçimde artar
	BrushDiameter: number, -- stud; büyük kap daha geniş alanı tek seferde yeşillendirir
	Price: number,
	Order: number,
}

local ContainersConfig = {}

ContainersConfig.List = {
	{ Id = "Spoon", DisplayName = "Spoon", Capacity = 1, FillTime = 0.30, PourRate = 2.5, BrushDiameter = 5.5, Price = 0, Order = 1 },
	{ Id = "Cup", DisplayName = "Cup", Capacity = 4, FillTime = 0.65, PourRate = 3.6, BrushDiameter = 6.4, Price = 10, Order = 2 },
	{ Id = "Bottle", DisplayName = "Bottle", Capacity = 8, FillTime = 1.10, PourRate = 4.8, BrushDiameter = 7.2, Price = 50, Order = 3 },
	{ Id = "Bucket", DisplayName = "Bucket", Capacity = 14, FillTime = 1.60, PourRate = 6.4, BrushDiameter = 8.4, Price = 200, Order = 4 },
	{ Id = "WateringCan", DisplayName = "Watering Can", Capacity = 22, FillTime = 2.10, PourRate = 8.2, BrushDiameter = 9.6, Price = 450, Order = 5 },
	{ Id = "Jerrycan", DisplayName = "Jerrycan", Capacity = 32, FillTime = 2.60, PourRate = 10.5, BrushDiameter = 10.8, Price = 900, Order = 6 },
	{ Id = "Barrel", DisplayName = "Barrel", Capacity = 44, FillTime = 3.10, PourRate = 13.0, BrushDiameter = 12.0, Price = 1_600, Order = 7 },
	{ Id = "TankCart", DisplayName = "Tank Cart", Capacity = 60, FillTime = 3.60, PourRate = 16.5, BrushDiameter = 13.5, Price = 2_600, Order = 8 },
} :: { Container }

ContainersConfig.ById = {} :: { [string]: Container }
for _, c in ContainersConfig.List do
	ContainersConfig.ById[c.Id] = c
end

-- Verilen kaptan sonraki kabı döndürür; son kapsa veya id geçersizse nil.
function ContainersConfig.GetNext(id: string): Container?
	local current = ContainersConfig.ById[id]
	if not current then
		return nil
	end
	return ContainersConfig.List[current.Order + 1]
end

return ContainersConfig
