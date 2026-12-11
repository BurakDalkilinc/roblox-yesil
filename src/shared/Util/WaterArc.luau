-- WaterArc (G29): yerçekimiyle düşen su huzmesini (parabol) Beam'in Bezier eğrisine çevirir.
-- Parabol tam olarak kübik Bezier ile gösterilir: C1 = P0 + v0*T/3, C2 = P1 - v1*T/3.
-- Beam'in kontrol noktası ataşmanın Axis'i (X ekseni) boyunca CurveSize kadar uzaktadır.

local WaterArc = {}

local function axisCFrame(pos: Vector3, xDir: Vector3): CFrame
	local x = xDir.Unit
	local ref = if math.abs(x.Y) > 0.95 then Vector3.xAxis else Vector3.yAxis
	local z = x:Cross(ref).Unit
	local y = z:Cross(x)
	return CFrame.fromMatrix(pos, x, y, z)
end

-- p0: çıkış, v0: ilk hız, g: yerçekimi ivmesi (pozitif), T: yere varış süresi.
-- Dönüş: bitiş noktası, ataşman 0 CFrame'i, ataşman 1 CFrame'i, CurveSize0, CurveSize1 (hepsi dünya uzayında).
function WaterArc.Solve(p0: Vector3, v0: Vector3, g: number, T: number): (Vector3, CFrame, CFrame, number, number)
	local p1 = p0 + v0 * T + Vector3.new(0, -0.5 * g * T * T, 0)
	local v1 = v0 + Vector3.new(0, -g * T, 0)
	local c1 = v0 * (T / 3) -- P0'dan C1'e
	local c2 = -v1 * (T / 3) -- P1'den C2'ye
	local s1 = math.max(c1.Magnitude, 1e-3)
	local s2 = math.max(c2.Magnitude, 1e-3)
	return p1, axisCFrame(p0, c1), axisCFrame(p1, c2), s1, s2
end

-- Düşüş süresi: p0'dan zeminin h yüksekliğine, ilk dikey hız vy (yukarı pozitif).
function WaterArc.FallTime(h: number, vy: number, g: number): number
	return (vy + math.sqrt(vy * vy + 2 * g * h)) / g
end

return WaterArc
