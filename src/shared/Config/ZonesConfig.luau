--!strict
-- Bölge tanımları (PLAN.md 4.3, 8.2). Vaha merkez hücrededir (0,0).
-- Hücre koordinatı: X = dünya X ekseni, Y = dünya Z ekseni. Halka = vahaya Manhattan uzaklığı.
-- G24 (PLAN 9.7): halka 1-5 bölgeleri 150 su ister. G44b: halka 6-7 RingRequired'dan. Yayından sonra düşürülmemeli (PLAN 5.5.6).

local GameConfig = require(script.Parent:WaitForChild("GameConfig"))

export type Zone = {
	Id: number,
	DisplayName: string,
	Ring: number,
	Cell: Vector2,
	Required: number,
	Income: number, -- G22: tamamlanınca saniyede Leaves (G24: her bölgede aynı, GameConfig.ZoneIncome)
}

local ZonesConfig = {}

ZonesConfig.List = ({
	-- Halka 1
	{ Id = 1, DisplayName = "Zone 1", Ring = 1, Cell = Vector2.new(1, 0), Required = 150 },
	{ Id = 2, DisplayName = "Zone 2", Ring = 1, Cell = Vector2.new(0, 1), Required = 150 },
	{ Id = 3, DisplayName = "Zone 3", Ring = 1, Cell = Vector2.new(-1, 0), Required = 150 },
	{ Id = 4, DisplayName = "Zone 4", Ring = 1, Cell = Vector2.new(0, -1), Required = 150 },
	-- Halka 2
	{ Id = 5, DisplayName = "Zone 5", Ring = 2, Cell = Vector2.new(2, 0), Required = 150 },
	{ Id = 6, DisplayName = "Zone 6", Ring = 2, Cell = Vector2.new(1, 1), Required = 150 },
	{ Id = 7, DisplayName = "Zone 7", Ring = 2, Cell = Vector2.new(0, 2), Required = 150 },
	{ Id = 8, DisplayName = "Zone 8", Ring = 2, Cell = Vector2.new(-1, 1), Required = 150 },
	{ Id = 9, DisplayName = "Zone 9", Ring = 2, Cell = Vector2.new(-2, 0), Required = 150 },
	{ Id = 10, DisplayName = "Zone 10", Ring = 2, Cell = Vector2.new(-1, -1), Required = 150 },
	{ Id = 11, DisplayName = "Zone 11", Ring = 2, Cell = Vector2.new(0, -2), Required = 150 },
	{ Id = 12, DisplayName = "Zone 12", Ring = 2, Cell = Vector2.new(1, -1), Required = 150 },
	-- Halka 3 (G16)
	{ Id = 13, DisplayName = "Zone 13", Ring = 3, Cell = Vector2.new(3, 0), Required = 150 },
	{ Id = 14, DisplayName = "Zone 14", Ring = 3, Cell = Vector2.new(2, 1), Required = 150 },
	{ Id = 15, DisplayName = "Zone 15", Ring = 3, Cell = Vector2.new(1, 2), Required = 150 },
	{ Id = 16, DisplayName = "Zone 16", Ring = 3, Cell = Vector2.new(0, 3), Required = 150 },
	{ Id = 17, DisplayName = "Zone 17", Ring = 3, Cell = Vector2.new(-1, 2), Required = 150 },
	{ Id = 18, DisplayName = "Zone 18", Ring = 3, Cell = Vector2.new(-2, 1), Required = 150 },
	{ Id = 19, DisplayName = "Zone 19", Ring = 3, Cell = Vector2.new(-3, 0), Required = 150 },
	{ Id = 20, DisplayName = "Zone 20", Ring = 3, Cell = Vector2.new(-2, -1), Required = 150 },
	{ Id = 21, DisplayName = "Zone 21", Ring = 3, Cell = Vector2.new(-1, -2), Required = 150 },
	{ Id = 22, DisplayName = "Zone 22", Ring = 3, Cell = Vector2.new(0, -3), Required = 150 },
	{ Id = 23, DisplayName = "Zone 23", Ring = 3, Cell = Vector2.new(1, -2), Required = 150 },
	{ Id = 24, DisplayName = "Zone 24", Ring = 3, Cell = Vector2.new(2, -1), Required = 150 },
	-- Halka 4 (G23)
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
	-- Halka 5 (G23)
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
} :: any) :: { Zone } -- Income aşağıda GameConfig.ZoneIncome'dan doldurulur

-- G44b: halka 6-7 (Id 61-112) kuralla üretilir: halka n (n,0)'dan başlar, halka 2-5 ile aynı yönde döner
-- ((n,0) -> (0,n) -> (-n,0) -> (0,-n) -> (n-1,-1)). Eski Id'ler (1-60) yukarıda, değişmez.
-- Yeni halkaların su ihtiyacı (oyuncu burada hortum, kule ve otomasyonla oynar; G44b ölçümü). Yayından sonra düşürülmemeli.
ZonesConfig.RingRequired = {
	[6] = 200,
	[7] = 250,
}
ZonesConfig.GeneratedRings = { 6, 7 }

local function ringCells(n: number): { Vector2 }
	local cells = {}
	for k = 0, n - 1 do -- (n,0) -> (1,n-1)
		table.insert(cells, Vector2.new(n - k, k))
	end
	for k = 0, n - 1 do -- (0,n) -> (-n+1,1)
		table.insert(cells, Vector2.new(0 - k, n - k)) -- 0 - k: -0 olmasın
	end
	for k = 0, n - 1 do -- (-n,0) -> (-1,-n+1)
		table.insert(cells, Vector2.new(-n + k, 0 - k))
	end
	for k = 0, n - 1 do -- (0,-n) -> (n-1,-1)
		table.insert(cells, Vector2.new(k, -n + k))
	end
	return cells
end
ZonesConfig.GetRingCells = ringCells

for _, ring in ZonesConfig.GeneratedRings do
	for _, cell in ringCells(ring) do
		local id = #ZonesConfig.List + 1
		table.insert(ZonesConfig.List, {
			Id = id,
			DisplayName = "Zone " .. id,
			Ring = ring,
			Cell = cell,
			Required = ZonesConfig.RingRequired[ring],
		} :: any)
	end
end

-- En dış halka (G44b: 7). Halka sayısına bağlı yerler (tur adımı, bitki ve hayvan setleri) bunu kullanır.
ZonesConfig.RingCount = 0
for _, z in ZonesConfig.List do
	ZonesConfig.RingCount = math.max(ZonesConfig.RingCount, z.Ring)
end

-- Pasif gelir (G22, G24): tamamlanmış her bölge aynı, küçük miktarı verir (Leaves/sn, çöldeki herkese).
for _, z in ZonesConfig.List do
	z.Income = GameConfig.ZoneIncome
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

-- G39: su hücreleri (2 stud). Bölge kenarı başına hücre sayısı (40).
function ZonesConfig.GetCellGridSize(): number
	return GameConfig.ZoneCellSize // GameConfig.ZoneWaterCellSize
end

-- Hücrenin dünya merkezi (X, Z). Index 1..G*G satır-sütun sırasıdır (satır dünya Z'si, sütun dünya X'i boyunca).
-- Sunucu (dağıtım, fırça, yarıçap) ve istemci (zemin dokusu, öbekler) bu hesabı kullanır.
function ZonesConfig.GetCellCenter(def: Zone, index: number): (number, number)
	local g = ZonesConfig.GetCellGridSize()
	local cell = GameConfig.ZoneWaterCellSize
	local half = GameConfig.ZoneCellSize / 2
	local row, col = (index - 1) // g, (index - 1) % g
	return def.Cell.X * GameConfig.ZoneCellSize - half + (col + 0.5) * cell,
		def.Cell.Y * GameConfig.ZoneCellSize - half + (row + 0.5) * cell
end

-- G39: fırçanın değdiği hücreler ve ağırlıkları. Fırça (ax, az) ile (bx, bz) arasındaki doğru parçasının
-- PourBrush.Diameter çaplı kapsülüdür (iki nokta aynıysa daire). Merkezi kapsülün içinde kalan hücreler
-- alınır; ağırlık eksene uzaklıkla azalır (eksende 1, kenarda EdgeWeight): merkez önce dolar.
-- Dahil etme sınırına çeyrek hücre pay eklenir (teknik): nişan hücre köşesine düştüğünde de fırça 2x2'ye
-- (4 stud) küçülmez, 9..12 hücre alır.
-- Sadece bölgenin hücreleri döner (fırça bölge sınırında kesilir). Sunucu ve test aynı hesabı kullanır.
function ZonesConfig.GetBrushCells(def: Zone, ax: number, az: number, bx: number, bz: number, diameterOverride: number?): ({ number }, { number })
	local g = ZonesConfig.GetCellGridSize()
	local cell = GameConfig.ZoneWaterCellSize
	local diam = if type(diameterOverride) == "number" and diameterOverride > 0 then diameterOverride else GameConfig.PourBrush.Diameter
	local radius = diam / 2
	local edge = GameConfig.PourBrush.EdgeWeight
	local x0 = def.Cell.X * GameConfig.ZoneCellSize - GameConfig.ZoneCellSize / 2
	local z0 = def.Cell.Y * GameConfig.ZoneCellSize - GameConfig.ZoneCellSize / 2
	local reach = radius + cell / 8
	local col0 = math.clamp(math.floor((math.min(ax, bx) - reach - x0) / cell), 0, g - 1)
	local col1 = math.clamp(math.floor((math.max(ax, bx) + reach - x0) / cell), 0, g - 1)
	local row0 = math.clamp(math.floor((math.min(az, bz) - reach - z0) / cell), 0, g - 1)
	local row1 = math.clamp(math.floor((math.max(az, bz) + reach - z0) / cell), 0, g - 1)
	local dx, dz = bx - ax, bz - az
	local len2 = dx * dx + dz * dz
	local r2 = radius * radius
	local include = radius + cell / 8
	local include2 = include * include
	local cells, weights = {}, {}
	for row = row0, row1 do
		local cz = z0 + (row + 0.5) * cell
		for col = col0, col1 do
			local cx = x0 + (col + 0.5) * cell
			local t = if len2 > 0 then math.clamp(((cx - ax) * dx + (cz - az) * dz) / len2, 0, 1) else 0
			local px, pz = ax + dx * t - cx, az + dz * t - cz
			local d2 = px * px + pz * pz
			if d2 <= include2 then
				table.insert(cells, row * g + col + 1)
				table.insert(weights, math.max(1 - (1 - edge) * d2 / r2, edge))
			end
		end
	end
	return cells, weights
end

return ZonesConfig
