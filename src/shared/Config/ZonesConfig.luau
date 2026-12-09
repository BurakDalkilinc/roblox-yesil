--!strict
-- Bölge tanımları (PLAN.md 4.3). Vaha merkezi (0,0,0).

export type Zone = {
	Id: number,
	DisplayName: string,
	Required: number,
	UnlockedBy: number?,
	Center: Vector3,
	GridSize: number,
	TileSize: number,
}

local ZonesConfig = {}

ZonesConfig.List = {
	{ Id = 1, DisplayName = "Zone 1", Required = 150, UnlockedBy = nil, Center = Vector3.new(72, 0, 0), GridSize = 8, TileSize = 8 },
	{ Id = 2, DisplayName = "Zone 2", Required = 1_000, UnlockedBy = 1, Center = Vector3.new(0, 0, 72), GridSize = 8, TileSize = 8 },
	{ Id = 3, DisplayName = "Zone 3", Required = 5_500, UnlockedBy = 2, Center = Vector3.new(-72, 0, 0), GridSize = 8, TileSize = 8 },
} :: { Zone }

ZonesConfig.ById = {} :: { [number]: Zone }
for _, z in ZonesConfig.List do
	ZonesConfig.ById[z.Id] = z
end

return ZonesConfig
