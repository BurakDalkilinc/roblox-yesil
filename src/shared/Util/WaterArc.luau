--!strict
-- WaterArc (G29): yerçekimi ve yanal ivmeyle düşen su huzmesini (parabol) Beam'in Bezier eğrisine çevirir.
-- Sabit 3B ivmeli herhangi bir eğri P(t) = P0 + v0*t + 0.5*a*t^2 herhangi bir [tA, tB] alt aralığında
-- tam olarak kübik Bezier ile gösterilir: C1 = PA + vA*dt/3, C2 = PB - vB*dt/3.
-- Beam'in kontrol noktası ataşmanın Axis'i (X ekseni) boyunca CurveSize kadar uzaktadır.

local WaterArc = {}

local function axisCFrame(pos: Vector3, xDir: Vector3): CFrame
	local mag = xDir.Magnitude
	local x = if mag > 1e-5 then xDir / mag else Vector3.new(0, -1, 0)
	local ref = if math.abs(x.Y) > 0.95 then Vector3.xAxis else Vector3.yAxis
	local z = x:Cross(ref).Unit
	local y = z:Cross(x)
	return CFrame.fromMatrix(pos, x, y, z)
end

-- Eğrinin t anındaki konumu ve hızı.
function WaterArc.Eval(p0: Vector3, v0: Vector3, acc: Vector3, t: number): (Vector3, Vector3)
	local pos = p0 + v0 * t + acc * (0.5 * t * t)
	local vel = v0 + acc * t
	return pos, vel
end

-- Sabit 3B ivmeli (yerçekimi + yanal atalet) eğrinin [u0, u1] (0..1) alt aralığını kübik Bezier'e çevirir.
-- Roblox Beam formülü: P1 = A0 + A0.Axis*CurveSize0, P2 = A1 - A1.Axis*CurveSize1.
-- Bu yüzden her iki ataşmanın X ekseni (Axis) eğrinin gidiş yönüne (+vA ve +vB) bakar.
-- Başlangıçta su ucunun akması (u0=0, u1: 0->1) ve bitişte kuyruğun süzülmesi (u0: 0->1, u1=1) için kullanılır.
function WaterArc.SolveAccel(
	p0: Vector3,
	v0: Vector3,
	acc: Vector3,
	T: number,
	u0: number?,
	u1: number?
): (Vector3, Vector3, CFrame, CFrame, number, number)
	local a = math.clamp(u0 or 0, 0, 1)
	local b = math.clamp(u1 or 1, a, 1)
	local tA = a * T
	local tB = b * T
	local dt = math.max(tB - tA, 1e-4)
	local pA, vA = WaterArc.Eval(p0, v0, acc, tA)
	local pB, vB = WaterArc.Eval(p0, v0, acc, tB)
	local c1 = vA * (dt / 3)
	local c2 = vB * (dt / 3) -- P2 = pB - A1.Axis * s2 -> Axis = +vB.Unit
	local fallback = pB - pA
	local s1 = math.max(c1.Magnitude, 1e-3)
	local s2 = math.max(c2.Magnitude, 1e-3)
	local d1 = if c1.Magnitude > 1e-5 then c1 else fallback
	local d2 = if c2.Magnitude > 1e-5 then c2 else fallback
	return pA, pB, axisCFrame(pA, d1), axisCFrame(pB, d2), s1, s2
end

-- p0: çıkış, v0: ilk hız, g: yerçekimi ivmesi (pozitif), T: yere varış süresi.
-- Dönüş: bitiş noktası, ataşman 0 CFrame'i, ataşman 1 CFrame'i, CurveSize0, CurveSize1 (hepsi dünya uzayında).
function WaterArc.Solve(p0: Vector3, v0: Vector3, g: number, T: number): (Vector3, CFrame, CFrame, number, number)
	local _, p1, cf0, cf1, s1, s2 = WaterArc.SolveAccel(p0, v0, Vector3.new(0, -g, 0), T, 0, 1)
	return p1, cf0, cf1, s1, s2
end

-- Düşüş süresi: p0'dan zeminin h yüksekliğine, ilk dikey hız vy (yukarı pozitif).
function WaterArc.FallTime(h: number, vy: number, g: number): number
	local disc = math.max(vy * vy + 2 * g * h, 0)
	return (vy + math.sqrt(disc)) / g
end

-- p0'dan target'a liftVy kalkış hızıyla düşen parabolün ilk hızı (v0) ve uçuş süresi (T).
-- T [minT, maxT] aralığına kısılırsa dikey hız yeniden çözülür, böylece eğri her zaman target'a iner.
function WaterArc.SolveBallistic(
	p0: Vector3,
	target: Vector3,
	g: number,
	liftVy: number,
	minT: number,
	maxT: number
): (Vector3, number)
	local h = math.max(p0.Y - target.Y, 0.25)
	local T = math.clamp(WaterArc.FallTime(h, liftVy, g), minT, maxT)
	local vx = (target.X - p0.X) / T
	local vz = (target.Z - p0.Z) / T
	local vy = (target.Y - p0.Y + 0.5 * g * T * T) / T
	return Vector3.new(vx, vy, vz), T
end

return WaterArc
