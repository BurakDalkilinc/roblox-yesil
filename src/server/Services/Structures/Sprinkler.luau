-- Fıskiye işleyicisi (G18, G19): G19'dan beri pompayla aynı davranış, konduğu yerin çevresindeki Radius
-- dairesini sular (ZoneService:AddAreaWater). Fark sadece StructuresConfig'teki sayılardır: daha büyük daire,
-- daha yüksek hız, daha pahalı. G18'in komşu bölge mantığı kalktı (ZonesConfig.GetNeighbors duruyor).
-- Ayrı bir modül olarak kalır, böylece G20'de türe özel davranış (boru) buraya eklenebilir.

return require(script.Parent:WaitForChild("Pump"))
