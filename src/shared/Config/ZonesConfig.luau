--!strict
-- Bölge tanımları (PLAN.md 4.3, 8.2). Vaha merkez hücrededir (0,0).
-- Hücre koordinatı: X = dünya X ekseni, Y = dünya Z ekseni. Halka = vahaya Manhattan uzaklığı.
-- Required değerleri G09'da geçicidir, G13'te kesinleşir.

local GameConfig = require(script.Parent:WaitForChild("GameConfig"))

export type Zone = {
	Id: number,
	DisplayName: string,
	Ring: number,
	Cell: Vector2,
	Required: number,
}

local ZonesConfig = {}

ZonesConfig.List = {
	-- Halka 1
	{ Id = 1, DisplayName = "Zone 1", Ring = 1, Cell = Vector2.new(1, 0), Required = 150 },
	{ Id = 2, DisplayName = "Zone 2", Ring = 1, Cell = Vector2.new(0, 1), Required = 1_000 },
	{ Id = 3, DisplayName = "Zone 3", Ring = 1, Cell = Vector2.new(-1, 0), Required = 2_000 },
	{ Id = 4, DisplayName = "Zone 4", Ring = 1, Cell = Vector2.new(0, -1), Required = 3_500 },
	-- Halka 2
	{ Id = 5, DisplayName = "Zone 5", Ring = 2, Cell = Vector2.new(2, 0), Required = 6_000 },
	{ Id = 6, DisplayName = "Zone 6", Ring = 2, Cell = Vector2.new(1, 1), Required = 9_000 },
	{ Id = 7, DisplayName = "Zone 7", Ring = 2, Cell = Vector2.new(0, 2), Required = 13_000 },
	{ Id = 8, DisplayName = "Zone 8", Ring = 2, Cell = Vector2.new(-1, 1), Required = 18_000 },
	{ Id = 9, DisplayName = "Zone 9", Ring = 2, Cell = Vector2.new(-2, 0), Required = 25_000 },
	{ Id = 10, DisplayName = "Zone 10", Ring = 2, Cell = Vector2.new(-1, -1), Required = 33_000 },
	{ Id = 11, DisplayName = "Zone 11", Ring = 2, Cell = Vector2.new(0, -2), Required = 42_000 },
	{ Id = 12, DisplayName = "Zone 12", Ring = 2, Cell = Vector2.new(1, -1), Required = 55_000 },
} :: { Zone }

ZonesConfig.ById = {} :: { [number]: Zone }
for _, z in ZonesConfig.List do
	ZonesConfig.ById[z.Id] = z
end

-- Bölgenin dünya merkezi (zemin seviyesi, Y = 0).
function ZonesConfig.GetCenter(def: Zone): Vector3
	return Vector3.new(def.Cell.X * GameConfig.ZoneCellSize, 0, def.Cell.Y * GameConfig.ZoneCellSize)
end

-- Bölgenin tamamlanması için gereken su: ceil(Required * CompletionThreshold).
-- Küçük pay, kayan nokta hatasının (150 * 0.9 = 135.00000000000003) bir fazla yuvarlamasını önler.
function ZonesConfig.GetTarget(required: number): number
	return math.max(1, math.ceil(required * GameConfig.CompletionThreshold - 1e-9))
end

-- Bir bölgenin kenarındaki karo sayısı.
function ZonesConfig.GetGridSize(): number
	return GameConfig.ZoneCellSize // GameConfig.ZoneTileSize
end

return ZonesConfig
