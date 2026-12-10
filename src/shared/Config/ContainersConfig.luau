--!strict
-- Kap tablosu (PLAN.md 4.1). Tüm kap denge sayıları burada durur.
-- G24 (PLAN 9.7): bölge 150 su ister, en büyük kap bir bölgenin ~1/4'ü. Sayılar G24 simülasyonuyla kesinleşti.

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
	{ Id = "Cup", DisplayName = "Cup", Capacity = 4, FillTime = 1.5, Price = 10, Order = 2 },
	{ Id = "Bottle", DisplayName = "Bottle", Capacity = 7, FillTime = 3, Price = 50, Order = 3 },
	{ Id = "Bucket", DisplayName = "Bucket", Capacity = 11, FillTime = 7, Price = 200, Order = 4 },
	{ Id = "WateringCan", DisplayName = "Watering Can", Capacity = 16, FillTime = 10, Price = 450, Order = 5 },
	{ Id = "Jerrycan", DisplayName = "Jerrycan", Capacity = 22, FillTime = 13, Price = 900, Order = 6 },
	{ Id = "Barrel", DisplayName = "Barrel", Capacity = 29, FillTime = 16, Price = 1_600, Order = 7 },
	{ Id = "TankCart", DisplayName = "Tank Cart", Capacity = 36, FillTime = 19, Price = 2_600, Order = 8 },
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
