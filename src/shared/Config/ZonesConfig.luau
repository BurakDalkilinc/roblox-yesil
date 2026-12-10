--!strict
-- Bölge tanımları (PLAN.md 4.3, 8.2). Vaha merkez hücrededir (0,0).
-- Hücre koordinatı: X = dünya X ekseni, Y = dünya Z ekseni. Halka = vahaya Manhattan uzaklığı.
-- Required değerleri G13 simülasyonuyla kesinleşti. Yayından sonra düşürülmemeli (PLAN 5.5.6).

local GameConfig = require(script.Parent:WaitForChild("GameConfig"))

export type Zone = {
	Id: number,
	DisplayName: string,
	Ring: number,
	Cell: Vector2,
	Required: number,
	Income: number, -- G22: tamamlanınca saniyede Leaves (halka başına RingIncome)
}

local ZonesConfig = {}

ZonesConfig.List = ({
	-- Halka 1
	{ Id = 1, DisplayName = "Zone 1", Ring = 1, Cell = Vector2.new(1, 0), Required = 150 },
	{ Id = 2, DisplayName = "Zone 2", Ring = 1, Cell = Vector2.new(0, 1), Required = 550 },
	{ Id = 3, DisplayName = "Zone 3", Ring = 1, Cell = Vector2.new(-1, 0), Required = 1_600 },
	{ Id = 4, DisplayName = "Zone 4", Ring = 1, Cell = Vector2.new(0, -1), Required = 2_800 },
	-- Halka 2
	{ Id = 5, DisplayName = "Zone 5", Ring = 2, Cell = Vector2.new(2, 0), Required = 6_000 },
	{ Id = 6, DisplayName = "Zone 6", Ring = 2, Cell = Vector2.new(1, 1), Required = 9_500 },
	{ Id = 7, DisplayName = "Zone 7", Ring = 2, Cell = Vector2.new(0, 2), Required = 18_000 },
	{ Id = 8, DisplayName = "Zone 8", Ring = 2, Cell = Vector2.new(-1, 1), Required = 26_000 },
	{ Id = 9, DisplayName = "Zone 9", Ring = 2, Cell = Vector2.new(-2, 0), Required = 38_000 },
	{ Id = 10, DisplayName = "Zone 10", Ring = 2, Cell = Vector2.new(-1, -1), Required = 54_000 },
	{ Id = 11, DisplayName = "Zone 11", Ring = 2, Cell = Vector2.new(0, -2), Required = 72_000 },
	{ Id = 12, DisplayName = "Zone 12", Ring = 2, Cell = Vector2.new(1, -1), Required = 95_000 },
	-- Halka 3 (G16). Required değerleri GEÇİCİ, G22 kesinleştirecek (yayından önce değişebilir).
	{ Id = 13, DisplayName = "Zone 13", Ring = 3, Cell = Vector2.new(3, 0), Required = 120_000 },
	{ Id = 14, DisplayName = "Zone 14", Ring = 3, Cell = Vector2.new(2, 1), Required = 150_000 },
	{ Id = 15, DisplayName = "Zone 15", Ring = 3, Cell = Vector2.new(1, 2), Required = 190_000 },
	{ Id = 16, DisplayName = "Zone 16", Ring = 3, Cell = Vector2.new(0, 3), Required = 240_000 },
	{ Id = 17, DisplayName = "Zone 17", Ring = 3, Cell = Vector2.new(-1, 2), Required = 300_000 },
	{ Id = 18, DisplayName = "Zone 18", Ring = 3, Cell = Vector2.new(-2, 1), Required = 380_000 },
	{ Id = 19, DisplayName = "Zone 19", Ring = 3, Cell = Vector2.new(-3, 0), Required = 480_000 },
	{ Id = 20, DisplayName = "Zone 20", Ring = 3, Cell = Vector2.new(-2, -1), Required = 600_000 },
	{ Id = 21, DisplayName = "Zone 21", Ring = 3, Cell = Vector2.new(-1, -2), Required = 750_000 },
	{ Id = 22, DisplayName = "Zone 22", Ring = 3, Cell = Vector2.new(0, -3), Required = 950_000 },
	{ Id = 23, DisplayName = "Zone 23", Ring = 3, Cell = Vector2.new(1, -2), Required = 1_200_000 },
	{ Id = 24, DisplayName = "Zone 24", Ring = 3, Cell = Vector2.new(2, -1), Required = 1_500_000 },
	-- Halka 4 (G23). Required 150 geçici denge (G24 kesinleştirir).
	{ Id = 25, DisplayName = "Zone 25", Ring = 4, Cell = Vector2.new(4, 0), Required = 150 },
	{ Id = 26, DisplayName = "Zone 26", Ring = 4, Cell = Vector2.new(3, 1), Required = 150 },
	{ Id = 27, DisplayName = "Zone 27", Ring = 4, Cell = Vector2.new(2, 2), Required = 150 },
	{ Id = 28, DisplayName = "Zone 28", Ring = 4, Cell = Vector2.new(1, 3), Required = 150 },
	{ Id = 29, DisplayName = "Zone 29", Ring = 4, Cell = Vector2.new(0, 4), Required = 150 },
	{ Id = 30, DisplayName = "Zone 30", Ring = 4, Cell = Vector2.new(-1, 3), Required = 150 },
	{ Id = 31, DisplayName = "Zone 31", Ring = 4, Cell = Vector2.new(-2, 2), Required = 150 },
	{ Id = 32, DisplayName = "Zone 32", Ring = 4, Cell = Vector2.new(-3, 1), Required = 150 },
	{ Id = 33, DisplayName = "Zone 33", Ring = 4, Cell = Vector2.new(-4, 0), Required = 150 },
	{ Id = 34, DisplayName = "Zone 34", Ring = 4, Cell = Vector2.new(-3, -1), Required = 150 },
	{ Id = 35, DisplayName = "Zone 35", Ring = 4, Cell = Vector2.new(-2, -2), Required = 150 },
	{ Id = 36, DisplayName = "Zone 36", Ring = 4, Cell = Vector2.new(-1, -3), Required = 150 },
	{ Id = 37, DisplayName = "Zone 37", Ring = 4, Cell = Vector2.new(0, -4), Required = 150 },
	{ Id = 38, DisplayName = "Zone 38", Ring = 4, Cell = Vector2.new(1, -3), Required = 150 },
	{ Id = 39, DisplayName = "Zone 39", Ring = 4, Cell = Vector2.new(2, -2), Required = 150 },
	{ Id = 40, DisplayName = "Zone 40", Ring = 4, Cell = Vector2.new(3, -1), Required = 150 },
	-- Halka 5 (G23). Required 150 geçici denge (G24 kesinleştirir).
	{ Id = 41, DisplayName = "Zone 41", Ring = 5, Cell = Vector2.new(5, 0), Required = 150 },
	{ Id = 42, DisplayName = "Zone 42", Ring = 5, Cell = Vector2.new(4, 1), Required = 150 },
	{ Id = 43, DisplayName = "Zone 43", Ring = 5, Cell = Vector2.new(3, 2), Required = 150 },
	{ Id = 44, DisplayName = "Zone 44", Ring = 5, Cell = Vector2.new(2, 3), Required = 150 },
	{ Id = 45, DisplayName = "Zone 45", Ring = 5, Cell = Vector2.new(1, 4), Required = 150 },
	{ Id = 46, DisplayName = "Zone 46", Ring = 5, Cell = Vector2.new(0, 5), Required = 150 },
	{ Id = 47, DisplayName = "Zone 47", Ring = 5, Cell = Vector2.new(-1, 4), Required = 150 },
	{ Id = 48, DisplayName = "Zone 48", Ring = 5, Cell = Vector2.new(-2, 3), Required = 150 },
	{ Id = 49, DisplayName = "Zone 49", Ring = 5, Cell = Vector2.new(-3, 2), Required = 150 },
	{ Id = 50, DisplayName = "Zone 50", Ring = 5, Cell = Vector2.new(-4, 1), Required = 150 },
	{ Id = 51, DisplayName = "Zone 51", Ring = 5, Cell = Vector2.new(-5, 0), Required = 150 },
	{ Id = 52, DisplayName = "Zone 52", Ring = 5, Cell = Vector2.new(-4, -1), Required = 150 },
	{ Id = 53, DisplayName = "Zone 53", Ring = 5, Cell = Vector2.new(-3, -2), Required = 150 },
	{ Id = 54, DisplayName = "Zone 54", Ring = 5, Cell = Vector2.new(-2, -3), Required = 150 },
	{ Id = 55, DisplayName = "Zone 55", Ring = 5, Cell = Vector2.new(-1, -4), Required = 150 },
	{ Id = 56, DisplayName = "Zone 56", Ring = 5, Cell = Vector2.new(0, -5), Required = 150 },
	{ Id = 57, DisplayName = "Zone 57", Ring = 5, Cell = Vector2.new(1, -4), Required = 150 },
	{ Id = 58, DisplayName = "Zone 58", Ring = 5, Cell = Vector2.new(2, -3), Required = 150 },
	{ Id = 59, DisplayName = "Zone 59", Ring = 5, Cell = Vector2.new(3, -2), Required = 150 },
	{ Id = 60, DisplayName = "Zone 60", Ring = 5, Cell = Vector2.new(4, -1), Required = 150 },
} :: any) :: { Zone } -- Income aşağıda RingIncome'dan doldurulur

-- G22: pasif gelir (Leaves/sn, tamamlanmış bölge başına, çöldeki herkese). Halka başına. GEÇİCİ: kesin sayılar G24 (halka 4–5 şimdilik halka 3 ile aynı).
ZonesConfig.RingIncome = { [1] = 2, [2] = 8, [3] = 25, [4] = 25, [5] = 25 } :: { [number]: number }
for _, z in ZonesConfig.List do
	z.Income = ZonesConfig.RingIncome[z.Ring] or 0
end

ZonesConfig.ById = {} :: { [number]: Zone }
for _, z in ZonesConfig.List do
	ZonesConfig.ById[z.Id] = z
end

-- Bölgenin dünya merkezi (zemin seviyesi, Y = 0).
function ZonesConfig.GetCenter(def: Zone): Vector3
	return Vector3.new(def.Cell.X * GameConfig.ZoneCellSize, 0, def.Cell.Y * GameConfig.ZoneCellSize)
end

-- Kenar paylaşan komşu bölgeler: hücre farkı (±1, 0) veya (0, ±1). Vaha hücresi (0,0) bölge değildir, listede olmaz.
-- Sıra Id'ye göredir (belirli). G18 (fıskiye), G21 ve ileride kullanılabilir.
function ZonesConfig.GetNeighbors(def: Zone): { Zone }
	local list = {}
	for _, other in ZonesConfig.List do
		if other.Id ~= def.Id then
			local dx = math.abs(other.Cell.X - def.Cell.X)
			local dy = math.abs(other.Cell.Y - def.Cell.Y)
			if dx + dy == 1 then
				table.insert(list, other)
			end
		end
	end
	return list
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

-- Karonun dünya merkezi (X, Z). Index 1..G*G satır-sütun sırasıdır:
-- satır dünya Z'si, sütun dünya X'i boyunca artar (G09 haritasıyla aynı, G15).
-- Sunucu (dağıtım, yarıçap) ve istemci (zemin, öbekler) bu hesabı kullanır, haritadaki parçaları değil.
function ZonesConfig.GetTileCenter(def: Zone, index: number): (number, number)
	local g = ZonesConfig.GetGridSize()
	local tile = GameConfig.ZoneTileSize
	local half = GameConfig.ZoneCellSize / 2
	local row, col = (index - 1) // g, (index - 1) % g
	return def.Cell.X * GameConfig.ZoneCellSize - half + (col + 0.5) * tile,
		def.Cell.Y * GameConfig.ZoneCellSize - half + (row + 0.5) * tile
end

return ZonesConfig
