--!strict
-- Kap tablosu (PLAN.md 4.1). Tüm kap denge sayıları burada durur.
-- Fiyatlar G13 simülasyonuyla kesinleşti. Tank Cart M2'de alınmaz (M3).

export type Container = {
	Id: string,
	DisplayName: string,
	Capacity: number,
	FillTime: number,
	Price: number,
	Order: number,
}

local ContainersConfig = {}

ContainersConfig.List = {
	{ Id = "Spoon", DisplayName = "Spoon", Capacity = 1, FillTime = 0.5, Price = 0, Order = 1 },
	{ Id = "Cup", DisplayName = "Cup", Capacity = 5, FillTime = 2, Price = 12, Order = 2 }, -- G07 dengesi
	{ Id = "Bottle", DisplayName = "Bottle", Capacity = 15, FillTime = 3, Price = 300, Order = 3 }, -- G07 dengesi
	{ Id = "Bucket", DisplayName = "Bucket", Capacity = 50, FillTime = 4, Price = 1_000, Order = 4 },
	{ Id = "WateringCan", DisplayName = "Watering Can", Capacity = 150, FillTime = 5, Price = 5_000, Order = 5 },
	{ Id = "Jerrycan", DisplayName = "Jerrycan", Capacity = 500, FillTime = 7, Price = 15_000, Order = 6 },
	{ Id = "Barrel", DisplayName = "Barrel", Capacity = 2_000, FillTime = 10, Price = 80_000, Order = 7 },
	{ Id = "TankCart", DisplayName = "Tank Cart", Capacity = 8_000, FillTime = 14, Price = 1_200_000, Order = 8 },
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
