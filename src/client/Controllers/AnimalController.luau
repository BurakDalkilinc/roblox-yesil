-- AnimalController (G43): tamamlanan bölgelere gelen hayvanlar. Sadece görsel, tamamen istemci. Remote, fizik, Humanoid yok.
--   * Türler: kuş (daire çizer, ağaca konar), kelebek (çiçeklerde dolaşır), tavşan (zıplar, kaçar), ceylan (yürür, otlar, kaçar).
--     Hepsi koddan kurulan düz renkli low-poly parçalardır (Model başına 3-16 parça), Anchored, CFrame ile hareket eder.
--   * Hangi bölgede kaç hayvan: GameConfig.Animals.Counts (halkaya göre). Konum ve renk bölge id'sinden tohumlu.
--   * Sadece kameraya ShowDistance içindeki tamamlanmış bölgelerde kurulur, HideDistance'tan uzakta silinir.
--     Aynı anda en çok MaxAnimals (telefonda MaxAnimalsTouch). Hareket mesafeye göre seyrek güncellenir (Lod).
--   * Tüm parçalar karede tek BulkMoveTo ile taşınır. Hayvan bölge dikdörtgeninin Margin içinde kalır.
--   * Bölge canlı tamamlanınca (PourPoint varken Completed) hayvanlar kenardan gelir, kayıttan yüklenende hazır durur.
--   * Hava: WeatherController.NightLevel/RainLevel/StormLevel (gece kelebek yok, kuşlar konar; yağmurda kuşlar sığınır;
--     fırtınada kuş ve kelebek gizlenir, yerdekiler başı eğik durur).
--   * Teşhis: workspace'e "AnimalProfile" = true yazılınca AnimalCount, AnimalParts, AnimalMs, AnimalMsMax yayınlanır.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))

local cfg = GameConfig.Animals
local wcfg = cfg.Weather
local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local AnimalController = {}
AnimalController.Stats = { Active = 0, Parts = 0, Ms = 0 }

local WeatherController -- Init'te

local PI2 = math.pi * 2
local IDENT = CFrame.new()

-- Çalışma zamanı durumu ----------------------------------------------------

local env = {
	Night = 0,
	Rain = 0,
	Storm = 0,
	Shelter = false, -- gece ya da yağmur: kuşlar konar, yerdekiler sakin
	HideButterflies = false,
	HideBirds = false, -- fırtına
	Calm = false, -- yerdekiler: sakin hava (gece, yağmur ya da fırtına)
	Crouch = false, -- fırtına
	Threats = {} :: { Vector3 },
}

type ZoneInfo = {
	Id: number,
	Ring: number,
	Model: Instance,
	Center: Vector3,
	HalfX: number,
	HalfZ: number,
	X0: number,
	X1: number,
	Z0: number,
	Z1: number,
	Completed: boolean,
	Dist: number,
	IntroAt: number?,
	Flock: { Center: Vector3, R: number, Dir: number },
	Slots: { { Key: string, Species: string, Index: number, SpeciesIndex: number } },
	Trees: { { Model: Model, Pos: Vector3, Top: number } }?,
	Flowers: { Vector3 }?,
	SpotStamp: number,
}

local zoneList: { ZoneInfo } = {}
local animals: { [string]: any } = {}
local pending: { [string]: boolean } = {}
local spawnQueue: { any } = {}
local animalsFolder: Folder
local plantsRoot: Instance? = nil

-- Yardımcılar ---------------------------------------------------------------

local function between(rng: Random, r: { Min: number, Max: number }): number
	return rng:NextNumber(r.Min, r.Max)
end

local function pick(rng: Random, list: { Color3 }): Color3
	return list[rng:NextInteger(1, #list)]
end

local function flat(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude < 1e-4 then
		return Vector3.new(0, 0, -1)
	end
	return f.Unit
end

local function rotY(v: Vector3, a: number): Vector3
	local c, s = math.cos(a), math.sin(a)
	return Vector3.new(v.X * c + v.Z * s, 0, -v.X * s + v.Z * c)
end

-- Model ileri yönü -Z. Yön vektöründen Y dönüşü (CFrame.Angles(0, yaw, 0) ileriyi bu yöne çevirir).
local function yawOf(d: Vector3): number
	return math.atan2(-d.X, -d.Z)
end

local function approachAngle(cur: number, target: number, maxStep: number): number
	local d = (target - cur + math.pi) % PI2 - math.pi
	return cur + math.clamp(d, -maxStep, maxStep)
end

local function approach(cur: number, target: number, step: number): number
	return cur + math.clamp(target - cur, -step, step)
end

-- Eklem etrafında dönüş (model uzayında)
local function rotAt(j: Vector3, rx: number, ry: number, rz: number): CFrame
	return CFrame.new(j) * CFrame.Angles(rx, ry, rz) * CFrame.new(-j)
end

local function P(name: string, size: Vector3, color: Color3, cf: CFrame)
	return { Name = name, Size = size, Color = color, CF = cf }
end

local function randomInRect(z: ZoneInfo, rng: Random): Vector3
	return Vector3.new(rng:NextNumber(z.X0, z.X1), 0, rng:NextNumber(z.Z0, z.Z1))
end

-- Bölge dikdörtgeninin dışında, kenardan `out` stud uzakta rastgele bir nokta (giriş animasyonu)
local function edgePoint(z: ZoneInfo, rng: Random, out: number): Vector3
	local side = rng:NextInteger(1, 4)
	local u = rng:NextNumber(-0.8, 0.8)
	local c = z.Center
	if side == 1 then
		return Vector3.new(c.X + z.HalfX + out, 0, c.Z + u * z.HalfZ)
	elseif side == 2 then
		return Vector3.new(c.X - z.HalfX - out, 0, c.Z + u * z.HalfZ)
	elseif side == 3 then
		return Vector3.new(c.X + u * z.HalfX, 0, c.Z + z.HalfZ + out)
	end
	return Vector3.new(c.X + u * z.HalfX, 0, c.Z - z.HalfZ - out)
end

-- Yer hayvanını bölge sınırında tutar. Duvara değince o yöndeki hareket kaybolur (kayar), köşede içeri döner.
local function constrain(e, pos: Vector3, dir: Vector3): (Vector3, Vector3)
	local z: ZoneInfo = e.Zone
	local x, zz = pos.X, pos.Z
	if e.Intro then
		if x >= z.X0 and x <= z.X1 and zz >= z.Z0 and zz <= z.Z1 then
			e.Intro = false
		end
		return pos, dir
	end
	local cx = math.clamp(x, z.X0, z.X1)
	local cz = math.clamp(zz, z.Z0, z.Z1)
	if cx == x and cz == zz then
		return pos, dir
	end
	local dx, dz = dir.X, dir.Z
	if cx ~= x then
		dx = 0
	end
	if cz ~= zz then
		dz = 0
	end
	local nd = Vector3.new(dx, 0, dz)
	if nd.Magnitude < 0.35 then
		nd = rotY(flat(z.Center - Vector3.new(cx, 0, cz)), e.Rng:NextNumber(-0.8, 0.8))
	else
		nd = nd.Unit
	end
	return Vector3.new(cx, 0, cz), nd
end

-- En yakın tehdit (oyuncu) konumu ve uzaklığı
local function threatNear(pos: Vector3, radius: number): (Vector3?, number)
	local best: Vector3? = nil
	local bd = radius * radius
	for _, tp in env.Threats do
		local dx, dz = tp.X - pos.X, tp.Z - pos.Z
		local d2 = dx * dx + dz * dz
		if d2 < bd then
			bd = d2
			best = tp
		end
	end
	return best, math.sqrt(bd)
end

-- Bölgenin ağaç ve çiçek noktaları (bitkiler tamamlanınca sunucuda kurulur, Map/Plants/Plants_<id>)
local function ensureSpots(z: ZoneInfo)
	local now = os.clock()
	local has = z.Trees ~= nil and (#z.Trees > 0 or (z.Flowers ~= nil and #z.Flowers > 0))
	if z.Trees ~= nil and now - z.SpotStamp < (if has then 30 else 4) then
		return
	end
	z.SpotStamp = now
	local trees, flowers = {}, {}
	z.Trees, z.Flowers = trees, flowers
	if not plantsRoot then
		return
	end
	local folder = plantsRoot:FindFirstChild("Plants_" .. z.Id)
	if not folder then
		return
	end
	for _, m in folder:GetChildren() do
		if m:IsA("Model") and not m:GetAttribute("Growing") then
			local pos = m:GetAttribute("PlantPos")
			if typeof(pos) == "Vector3" then
				local n = m.Name
				if n == "Tree" or n == "FruitTree" or n == "Palm" then
					table.insert(trees, { Model = m, Pos = pos })
				elseif n == "Flower" or n == "Bloom" or n == "Bush" or n == "Shrub" then
					table.insert(flowers, pos)
				end
			end
		end
	end
end

-- Hayvan türleri ---------------------------------------------------------------

local Defs: { [string]: any } = {}

------------------------------------------------------------------ Tavşan
-- Orijin: ayakların yere bastığı nokta. İleri -Z.
Defs.Rabbit = {}

function Defs.Rabbit.Build(e)
	local c = pick(e.Rng, cfg.Rabbit.Colors)
	local ear = CFrame.Angles(math.rad(15), 0, math.rad(8))
	local earR = CFrame.Angles(math.rad(15), 0, math.rad(-8))
	return {
		P("Haunch", Vector3.new(0.95, 0.95, 0.95), c, CFrame.new(0, 0.6, 0.35)),
		P("Chest", Vector3.new(0.72, 0.7, 0.85), c, CFrame.new(0, 0.55, -0.4)),
		P("Head", Vector3.new(0.62, 0.58, 0.68), c, CFrame.new(0, 0.95, -0.95)),
		P("Snout", Vector3.new(0.3, 0.24, 0.26), Color3.fromRGB(240, 190, 185), CFrame.new(0, 0.86, -1.34)),
		P("EarL", Vector3.new(0.16, 0.8, 0.12), c, CFrame.new(-0.17, 1.5, -0.82) * ear),
		P("EarR", Vector3.new(0.16, 0.8, 0.12), c, CFrame.new(0.17, 1.5, -0.82) * earR),
		P("Tail", Vector3.new(0.34, 0.34, 0.34), Color3.fromRGB(245, 242, 235), CFrame.new(0, 0.78, 0.86)),
	}
end

function Defs.Rabbit.Init(e, intro: boolean)
	local rc = cfg.Rabbit
	local z: ZoneInfo = e.Zone
	local rng: Random = e.Rng
	e.State = "Idle"
	e.Timer = rng:NextNumber(0.5, 3)
	e.HopPhase, e.HopsLeft, e.Pause, e.HopH, e.Crouch = 0, 0, 0, 0, 0
	e.Dir = Vector3.new(0, 0, -1)
	if intro then
		e.Pos = edgePoint(z, rng, cfg.IntroOutside)
		e.Intro = true
		local target = randomInRect(z, rng)
		e.Dir = flat(target - e.Pos)
		e.State = "Hop"
		e.HopsLeft = math.ceil((target - e.Pos).Magnitude / rc.HopLength) + 1
		e.Yaw = yawOf(e.Dir)
	else
		e.Pos = randomInRect(z, rng)
		e.Yaw = rng:NextNumber(0, PI2)
	end
end

local function rabbitIdle(e)
	e.State = "Idle"
	e.Timer = between(e.Rng, cfg.Rabbit.Idle) * (if env.Calm then wcfg.CalmIdleMul else 1)
end

local function rabbitFlee(e, thr: Vector3)
	local away = Vector3.new(e.Pos.X - thr.X, 0, e.Pos.Z - thr.Z)
	if away.Magnitude < 0.1 then
		away = Vector3.new(e.Rng:NextNumber(-1, 1), 0, e.Rng:NextNumber(-1, 1))
	end
	e.Dir = rotY(flat(away), e.Rng:NextNumber(-0.5, 0.5))
	e.State = "Flee"
	e.HopsLeft = 3
	e.Pause = 0
end

function Defs.Rabbit.Step(e, dt: number): boolean
	local rc = cfg.Rabbit
	local rng: Random = e.Rng
	local thr = threatNear(e.Pos, if e.State == "Flee" then rc.FleeRadius * rc.FleeCalm else rc.FleeRadius)
	if thr and (e.State ~= "Flee" or e.HopsLeft <= 0) then
		rabbitFlee(e, thr)
	end

	if e.State == "Idle" then
		e.Timer -= dt
		if e.Timer <= 0 then
			if env.Calm and rng:NextNumber() > wcfg.CalmMoveChance then
				rabbitIdle(e)
			else
				-- yeni yürüyüş: bölge içinde bir hedefe doğru zıplamalar
				local target = randomInRect(e.Zone, rng)
				local to = target - e.Pos
				if to.Magnitude > 12 then
					target = e.Pos + to.Unit * 12
				end
				e.Dir = flat(target - e.Pos)
				e.State = "Hop"
				e.HopsLeft = math.clamp(math.ceil((target - e.Pos).Magnitude / rc.HopLength), rc.Run.Min, rc.Run.Max * 2)
				e.Pause = 0
			end
		end
		-- fırtınada çömelme
		local crouchTarget = if env.Crouch then 1 else 0
		local changed = e.Crouch ~= crouchTarget
		e.Crouch = approach(e.Crouch, crouchTarget, dt * 3)
		return changed
	end

	-- Hop / Flee
	local flee = e.State == "Flee"
	e.Crouch = approach(e.Crouch, 0, dt * 6)
	e.Yaw = approachAngle(e.Yaw, yawOf(e.Dir), rc.TurnRate * dt)
	if e.Pause > 0 then
		e.Pause -= dt
		e.HopH = 0
		return true
	end
	local hopT = if flee then rc.FleeHopTime else rc.HopTime
	local hopL = if flee then rc.FleeHopLength else rc.HopLength
	e.HopH = if flee then rc.FleeHopHeight else rc.HopHeight
	e.HopPhase += dt / hopT
	local np = e.Pos + e.Dir * (hopL / hopT * dt)
	e.Pos, e.Dir = constrain(e, np, e.Dir)
	if e.HopPhase >= 1 then
		e.HopPhase = 0
		e.HopsLeft -= 1
		if flee then
			if e.HopsLeft <= 0 then
				local again = threatNear(e.Pos, rc.FleeRadius * rc.FleeCalm)
				if again then
					rabbitFlee(e, again)
				else
					rabbitIdle(e)
				end
			end
		else
			e.Pause = between(rng, rc.Pause)
			if e.HopsLeft <= 0 then
				rabbitIdle(e)
			end
		end
	end
	return true
end

function Defs.Rabbit.Pose(e, t: number)
	local hopping = e.State ~= "Idle" and e.Pause <= 0
	local y = cfg.GroundOffset
	local pitch = 0
	if hopping then
		y += e.HopH * math.sin(math.pi * math.clamp(e.HopPhase, 0, 1))
		pitch = (0.5 - e.HopPhase) * 0.8
	end
	y -= e.Crouch * 0.12
	pitch -= e.Crouch * 0.12
	local root = CFrame.new(e.Pos.X, y, e.Pos.Z) * CFrame.Angles(0, e.Yaw, 0) * CFrame.Angles(pitch, 0, 0)
	local cfs, base = e.Cfs, e.Base
	for i = 1, e.N do
		cfs[i] = root * base[i]
	end
end

------------------------------------------------------------------ Ceylan
-- Orijin: ayakların yere bastığı nokta. İleri -Z. Roller: 0 sabit, 1 boyun, 2 baş grubu, 3-6 bacaklar.
Defs.Deer = {}
local DEER = {}
DEER.N0 = Vector3.new(0, 3.0, -1.25) -- boyun tabanı
DEER.NeckRest = -0.5
DEER.NeckLen = 1.6
local neckRot = CFrame.new(DEER.N0) * CFrame.Angles(DEER.NeckRest, 0, 0)
DEER.T0 = (neckRot * CFrame.new(0, DEER.NeckLen, 0)).Position -- boyun ucu
local headRot = CFrame.new(DEER.T0) * CFrame.Angles(-0.4, 0, 0)
DEER.LegJoints = {
	[3] = Vector3.new(-0.36, 2.1, -1.05),
	[4] = Vector3.new(0.36, 2.1, -1.05),
	[5] = Vector3.new(-0.36, 2.1, 1.05),
	[6] = Vector3.new(0.36, 2.1, 1.05),
}
DEER.LegSign = { [3] = 1, [4] = -1, [5] = -1, [6] = 1 } -- çapraz çift
DEER.Roles = { 0, 0, 0, 3, 4, 5, 6, 1, 2, 2, 2, 2, 2, 2, 0 }

function Defs.Deer.Build(e)
	local dc = cfg.Deer
	local body, belly, leg, dark = dc.Body, dc.Belly, dc.Leg, dc.Dark
	local legSize = Vector3.new(0.36, 2.1, 0.36)
	return {
		P("Body", Vector3.new(1.2, 1.2, 2.8), body, CFrame.new(0, 2.65, 0)),
		P("Belly", Vector3.new(0.96, 0.3, 2.5), belly, CFrame.new(0, 2.1, 0)),
		P("Rump", Vector3.new(1.22, 0.9, 0.4), belly, CFrame.new(0, 2.7, 1.2)),
		P("LegFL", legSize, leg, CFrame.new(-0.36, 1.05, -1.05)),
		P("LegFR", legSize, leg, CFrame.new(0.36, 1.05, -1.05)),
		P("LegBL", legSize, leg, CFrame.new(-0.36, 1.05, 1.05)),
		P("LegBR", legSize, leg, CFrame.new(0.36, 1.05, 1.05)),
		P("Neck", Vector3.new(0.46, DEER.NeckLen, 0.5), body, neckRot * CFrame.new(0, DEER.NeckLen / 2, 0)),
		P("Head", Vector3.new(0.56, 0.56, 1.0), body, headRot * CFrame.new(0, 0.05, -0.38)),
		P("Snout", Vector3.new(0.38, 0.36, 0.28), dark, headRot * CFrame.new(0, -0.02, -0.9)),
		P("EarL", Vector3.new(0.1, 0.5, 0.28), body, headRot * CFrame.new(-0.34, 0.32, 0.12) * CFrame.Angles(0.5, 0, 0.8)),
		P("EarR", Vector3.new(0.1, 0.5, 0.28), body, headRot * CFrame.new(0.34, 0.32, 0.12) * CFrame.Angles(0.5, 0, -0.8)),
		P("HornL", Vector3.new(0.09, 0.8, 0.09), dark, headRot * CFrame.new(-0.16, 0.46, 0.14) * CFrame.Angles(0.45, 0, 0.15)),
		P("HornR", Vector3.new(0.09, 0.8, 0.09), dark, headRot * CFrame.new(0.16, 0.46, 0.14) * CFrame.Angles(0.45, 0, -0.15)),
		P("Tail", Vector3.new(0.2, 0.5, 0.2), belly, CFrame.new(0, 2.95, 1.5)),
	}
end

function Defs.Deer.Init(e, intro: boolean)
	local z: ZoneInfo = e.Zone
	local rng: Random = e.Rng
	e.State = "Idle"
	e.Timer = rng:NextNumber(1, 5)
	e.Speed, e.Gait, e.Amp, e.Bob = 0, rng:NextNumber(0, PI2), 0, 0
	e.Graze = if rng:NextNumber() < 0.6 then 1 else 0
	e.GrazeTarget = e.Graze
	e.GrazeTimer = rng:NextNumber(1, 4)
	if intro then
		e.Pos = edgePoint(z, rng, cfg.IntroOutside)
		e.Intro = true
		e.Target = randomInRect(z, rng)
		e.State = "Walk"
		e.Yaw = yawOf(flat(e.Target - e.Pos))
		e.Graze, e.GrazeTarget = 0, 0
	else
		e.Pos = randomInRect(z, rng)
		e.Yaw = rng:NextNumber(0, PI2)
	end
end

local function deerFlee(e, thr: Vector3)
	local away = Vector3.new(e.Pos.X - thr.X, 0, e.Pos.Z - thr.Z)
	if away.Magnitude < 0.1 then
		away = Vector3.new(e.Rng:NextNumber(-1, 1), 0, e.Rng:NextNumber(-1, 1))
	end
	e.State = "Flee"
	e.Dir = rotY(flat(away), e.Rng:NextNumber(-0.4, 0.4))
end

function Defs.Deer.Step(e, dt: number): boolean
	local dc = cfg.Deer
	local rng: Random = e.Rng
	local thr = threatNear(e.Pos, if e.State == "Flee" then dc.FleeRadius * dc.FleeCalm else dc.FleeRadius)
	if thr then
		deerFlee(e, thr)
	elseif e.State == "Flee" then
		e.State = "Idle"
		e.Timer = rng:NextNumber(1, 3)
	end

	local targetSpeed = 0
	local turn = dc.TurnRate
	local desiredYaw = e.Yaw
	if e.State == "Flee" then
		targetSpeed = dc.RunSpeed
		turn = dc.RunTurnRate
		desiredYaw = yawOf(e.Dir)
	elseif e.State == "Walk" then
		local to = e.Target - e.Pos
		if to.Magnitude < 1.2 then
			e.State = "Idle"
			e.Timer = between(rng, dc.Idle)
		else
			targetSpeed = dc.WalkSpeed
			desiredYaw = yawOf(flat(to))
		end
	else
		e.Timer -= dt
		if e.Timer <= 0 then
			if env.Calm and rng:NextNumber() > wcfg.CalmMoveChance then
				e.Timer = between(rng, dc.Idle) * wcfg.CalmIdleMul
			else
				local dist = between(rng, dc.Walk)
				local ang = rng:NextNumber(0, PI2)
				local tp = e.Pos + Vector3.new(math.cos(ang), 0, math.sin(ang)) * dist
				e.Target = Vector3.new(math.clamp(tp.X, e.Zone.X0, e.Zone.X1), 0, math.clamp(tp.Z, e.Zone.Z0, e.Zone.Z1))
				e.State = "Walk"
			end
		end
	end

	-- baş: otlarken eğik, ara sıra kalkar (sakin havada hep eğik)
	e.GrazeTimer -= dt
	if e.GrazeTimer <= 0 then
		if e.GrazeTarget == 1 then
			e.GrazeTarget = 0
			e.GrazeTimer = between(rng, dc.Look)
		else
			e.GrazeTarget = 1
			e.GrazeTimer = between(rng, dc.Graze)
		end
	end
	local grazeGoal = e.GrazeTarget
	if env.Calm then
		grazeGoal = 1
	end
	if targetSpeed > dc.WalkSpeed * 1.1 then
		grazeGoal = 0 -- koşarken baş yukarı
	elseif targetSpeed > 0 and not env.Calm then
		grazeGoal = if e.State == "Walk" then math.min(grazeGoal, 0.0) else grazeGoal
	end
	local oldGraze = e.Graze
	e.Graze = approach(e.Graze, grazeGoal, dt * 1.8)

	local moving = targetSpeed > 0 or e.Speed > 0.01
	e.Speed = approach(e.Speed, targetSpeed, dt * (if targetSpeed > e.Speed then 7 else 10))
	local turned = false
	if e.Speed > 0.01 or targetSpeed > 0 then
		local oldYaw = e.Yaw
		e.Yaw = approachAngle(e.Yaw, desiredYaw, turn * dt)
		turned = e.Yaw ~= oldYaw
		-- ilerleme: yüzün baktığı yönde, dönüş büyükse yavaş
		local diff = math.abs((desiredYaw - e.Yaw + math.pi) % PI2 - math.pi)
		local f = math.clamp(1 - diff / 1.2, 0, 1)
		local fwd = Vector3.new(-math.sin(e.Yaw), 0, -math.cos(e.Yaw))
		local np = e.Pos + fwd * (e.Speed * f * dt)
		-- sınır her durumda geçerli (koşu bitince yavaşlarken de dışarı taşmasın); sadece kaçışta yön güncellenir
		local nd
		e.Pos, nd = constrain(e, Vector3.new(np.X, 0, np.Z), if e.State == "Flee" then e.Dir else fwd)
		if e.State == "Flee" then
			e.Dir = nd
		end
		e.Gait += e.Speed * 2.2 * dt
	end
	local ampTarget = math.clamp(e.Speed / dc.WalkSpeed, 0, 1) * 0.42 + math.clamp((e.Speed - dc.WalkSpeed) / (dc.RunSpeed - dc.WalkSpeed), 0, 1) * 0.3
	e.Amp = ampTarget
	e.Bob = math.abs(math.sin(e.Gait)) * 0.05 * math.clamp(e.Speed / dc.WalkSpeed, 0, 2)
	return moving or turned or e.Graze ~= oldGraze
end

function Defs.Deer.Pose(e, t: number)
	local y = cfg.GroundOffset + e.Bob
	local root = CFrame.new(e.Pos.X, y, e.Pos.Z) * CFrame.Angles(0, e.Yaw, 0)
	local cfs, base = e.Cfs, e.Base
	local g = e.Graze
	local group, head = nil, nil
	if g > 0.001 then
		group = rotAt(DEER.N0, -1.6 * g, 0, 0)
		head = group * rotAt(DEER.T0, 0.3 * g, 0, 0)
	end
	local sw = math.sin(e.Gait) * e.Amp
	local roles = DEER.Roles
	for i = 1, e.N do
		local r = roles[i]
		if r == 0 then
			cfs[i] = root * base[i]
		elseif r == 1 then
			cfs[i] = if group then root * group * base[i] else root * base[i]
		elseif r == 2 then
			cfs[i] = if head then root * head * base[i] else root * base[i]
		else
			cfs[i] = root * rotAt(DEER.LegJoints[r], sw * DEER.LegSign[r], 0, 0) * base[i]
		end
	end
end

------------------------------------------------------------------ Kuş
-- Orijin: gövde merkezi. İleri -Z. Roller: 0 sabit, 1 sol kanat, 2 sağ kanat.
Defs.Bird = {}
local BIRD = {}
BIRD.JL = Vector3.new(-0.25, 0.1, 0)
BIRD.JR = Vector3.new(0.25, 0.1, 0)
BIRD.Roles = { 0, 0, 0, 0, 1, 2 }

function Defs.Bird.Build(e)
	local bc = cfg.Bird
	local c = pick(e.Rng, bc.Colors)
	local dark = c:Lerp(Color3.new(0, 0, 0), 0.25)
	return {
		P("Body", Vector3.new(0.55, 0.5, 1.0), c, CFrame.new(0, 0, 0)),
		P("Head", Vector3.new(0.42, 0.42, 0.42), c, CFrame.new(0, 0.28, -0.56)),
		P("Beak", Vector3.new(0.16, 0.12, 0.3), bc.Beak, CFrame.new(0, 0.22, -0.88)),
		P("Tail", Vector3.new(0.4, 0.08, 0.6), dark, CFrame.new(0, 0.08, 0.78) * CFrame.Angles(math.rad(14), 0, 0)),
		P("WingL", Vector3.new(1.1, 0.08, 0.55), dark, CFrame.new(-0.8, 0.1, 0)),
		P("WingR", Vector3.new(1.1, 0.08, 0.55), dark, CFrame.new(0.8, 0.1, 0)),
	}
end

local function circlePos(e, a: number, t: number): Vector3
	local f = e.Zone.Flock
	return Vector3.new(f.Center.X + math.cos(a) * e.R, e.Alt + math.sin(t * 1.3 + e.BobPhase) * 0.8, f.Center.Z + math.sin(a) * e.R)
end

local function pickPerch(e): Vector3
	local z: ZoneInfo = e.Zone
	ensureSpots(z)
	local trees = z.Trees
	if trees and #trees > 0 then
		for _ = 1, 5 do
			local tr = trees[e.Rng:NextInteger(1, #trees)]
			if tr.Model.Parent and not tr.Model:GetAttribute("Growing") then
				-- tepe yüksekliği konma anında okunur (ağaç büyüyorsa ya da küçük kaldıysa atlanır)
				local cf, size = tr.Model:GetBoundingBox()
				if size.Y >= 3 then
					local j = if tr.Model.Name == "Palm" then 0.25 else 0.7
					return Vector3.new(tr.Pos.X + e.Rng:NextNumber(-j, j), cf.Y + size.Y / 2 + 0.28, tr.Pos.Z + e.Rng:NextNumber(-j, j))
				end
			end
		end
	end
	-- ağaç yok: yerde bir nokta
	local p = randomInRect(z, e.Rng)
	return Vector3.new(p.X, cfg.GroundOffset + 0.28, p.Z)
end

function Defs.Bird.Init(e, intro: boolean)
	local bc = cfg.Bird
	local z: ZoneInfo = e.Zone
	local rng: Random = e.Rng
	local f = z.Flock
	e.R = math.clamp(f.R + (e.Index - 1) * 2, 7, 24)
	e.Alt = between(rng, bc.Altitude) + (e.Index - 1) * bc.AltStep
	e.BobPhase = rng:NextNumber(0, PI2)
	e.Angle = rng:NextNumber(0, PI2)
	e.Flap = rng:NextNumber(0, PI2)
	e.Fold = 0
	e.Pitch, e.Roll = 0, 0
	e.PerchIn = between(rng, bc.PerchEvery)
	e.Timer = 0
	local t = os.clock()
	if intro then
		local p = edgePoint(z, rng, cfg.IntroBirdOutside)
		e.Pos = Vector3.new(p.X, e.Alt + 18, p.Z)
		e.State = "Arrive"
		e.Yaw = yawOf(flat(z.Center - e.Pos))
	elseif env.Shelter then
		e.Perch = pickPerch(e)
		e.Pos = e.Perch
		e.State = "Perched"
		e.Fold = 1
		e.Yaw = rng:NextNumber(0, PI2)
		e.Timer = math.huge
	else
		e.Pos = circlePos(e, e.Angle, t)
		e.State = "Circle"
		e.Yaw = yawOf(Vector3.new(-math.sin(e.Angle), 0, math.cos(e.Angle)) * f.Dir)
	end
end

-- hedefe doğru uçar, kalan uzaklığı döndürür
local function flyToward(e, target: Vector3, speed: number, dt: number): number
	local to = target - e.Pos
	local dist = to.Magnitude
	if dist < 0.02 then
		return 0
	end
	local dir = to / dist
	local step = math.min(dist, speed * dt)
	e.Pos += dir * step
	if Vector3.new(dir.X, 0, dir.Z).Magnitude > 0.05 then
		e.Yaw = approachAngle(e.Yaw, yawOf(dir), 5 * dt)
	end
	e.Pitch = approach(e.Pitch, math.clamp(math.asin(math.clamp(dir.Y, -1, 1)), -0.6, 0.6), 3 * dt)
	e.Roll = approach(e.Roll, 0, 2 * dt)
	return dist - step
end

function Defs.Bird.Step(e, dt: number): boolean
	local bc = cfg.Bird
	local rng: Random = e.Rng
	local f = e.Zone.Flock
	local t = os.clock()
	local st = e.State

	if st == "Perched" then
		e.Fold = approach(e.Fold, 1, dt * 3)
		if env.Shelter then
			e.Timer = math.huge
			return e.Fold < 1
		end
		if e.Timer == math.huge then
			e.Timer = rng:NextNumber(0, 6) -- hava açtı: kuşlar aynı anda kalkmaz
		end
		e.Timer -= dt
		if e.Timer <= 0 then
			e.State = "Takeoff"
			e.Angle = math.atan2(e.Pos.Z - f.Center.Z, e.Pos.X - f.Center.X) + f.Dir * 0.5
		end
		return e.Fold < 1
	end

	e.Fold = approach(e.Fold, 0, dt * 4)
	e.Flap += bc.FlapRate * dt

	if st == "Circle" then
		e.Angle += f.Dir * (bc.FlySpeed / e.R) * dt
		local np = circlePos(e, e.Angle, t)
		local d = Vector3.new(-math.sin(e.Angle), 0, math.cos(e.Angle)) * f.Dir
		e.Pos = np
		e.Yaw = approachAngle(e.Yaw, yawOf(d), 4 * dt)
		e.Pitch = approach(e.Pitch, 0, 2 * dt)
		e.Roll = approach(e.Roll, -0.35 * f.Dir, 2 * dt)
		-- sığınma ya da ara sıra ağaca konma
		e.PerchIn -= dt
		if env.Shelter or e.PerchIn <= 0 then
			e.PerchIn = between(rng, bc.PerchEvery)
			e.Perch = pickPerch(e)
			e.State = "ToPerch"
		end
	elseif st == "ToPerch" then
		local remain = flyToward(e, e.Perch, math.clamp((e.Perch - e.Pos).Magnitude * 1.2, 2.5, bc.PerchSpeed), dt)
		if remain < 0.3 then
			e.Pos = e.Perch
			e.Pitch, e.Roll = 0, 0
			e.State = "Perched"
			e.Timer = if env.Shelter then math.huge else between(rng, bc.PerchTime)
			e.Yaw = rng:NextNumber(0, PI2)
		end
	elseif st == "Takeoff" or st == "Arrive" then
		if env.Shelter then
			e.Perch = pickPerch(e)
			e.State = "ToPerch"
		else
			local speed = if st == "Arrive" then bc.ArriveSpeed else bc.TakeoffSpeed
			local ahead = circlePos(e, e.Angle, t)
			local remain = flyToward(e, ahead, speed, dt)
			-- daireye katılınca açıyı konumdan al
			if remain < 2.5 then
				-- daireye katılınca açı konumdan alınır (sıçrama olmasın)
				e.Angle = math.atan2(e.Pos.Z - f.Center.Z, e.Pos.X - f.Center.X)
				e.State = "Circle"
			else
				e.Angle = math.atan2(e.Pos.Z - f.Center.Z, e.Pos.X - f.Center.X) + f.Dir * (if st == "Arrive" then 0.8 else 0.5)
			end
		end
	end
	return true
end

function Defs.Bird.Pose(e, t: number)
	local root = CFrame.new(e.Pos) * CFrame.Angles(0, e.Yaw, 0) * CFrame.Angles(e.Pitch, 0, e.Roll)
	local a
	if e.Fold > 0.001 then
		a = (-1.25) * e.Fold + (1 - e.Fold) * (math.sin(e.Flap) * 0.75 + 0.1)
	elseif math.sin(t * 0.6 + e.BobPhase) > 0.55 and e.State == "Circle" then
		a = 0.12 -- süzülme
	else
		a = math.sin(e.Flap) * 0.75 + 0.1
	end
	local wl = rotAt(BIRD.JL, 0, 0, -a)
	local wr = rotAt(BIRD.JR, 0, 0, a)
	local cfs, base = e.Cfs, e.Base
	local roles = BIRD.Roles
	for i = 1, e.N do
		local r = roles[i]
		if r == 0 then
			cfs[i] = root * base[i]
		elseif r == 1 then
			cfs[i] = root * wl * base[i]
		else
			cfs[i] = root * wr * base[i]
		end
	end
end

------------------------------------------------------------------ Kelebek
-- Orijin: gövde merkezi. İleri -Z. Roller: 0 gövde, 1 sol kanat, 2 sağ kanat.
Defs.Butterfly = {}
local BUTTERFLY = { JL = Vector3.new(-0.05, 0, 0), JR = Vector3.new(0.05, 0, 0), Roles = { 0, 1, 2 } }

function Defs.Butterfly.Build(e)
	local c = pick(e.Rng, cfg.Butterfly.Colors)
	return {
		P("Body", Vector3.new(0.09, 0.09, 0.46), Color3.fromRGB(60, 46, 40), CFrame.new(0, 0, 0)),
		P("WingL", Vector3.new(0.5, 0.03, 0.42), c, CFrame.new(-0.3, 0, 0)),
		P("WingR", Vector3.new(0.5, 0.03, 0.42), c, CFrame.new(0.3, 0, 0)),
	}
end

local function butterflyTarget(e): Vector3
	local z: ZoneInfo = e.Zone
	ensureSpots(z)
	local rng: Random = e.Rng
	local bc = cfg.Butterfly
	local p
	local flowers = z.Flowers
	if flowers and #flowers > 0 then
		p = flowers[rng:NextInteger(1, #flowers)]
	else
		p = randomInRect(z, rng)
	end
	return Vector3.new(
		math.clamp(p.X + rng:NextNumber(-1.5, 1.5), z.X0, z.X1),
		cfg.GroundOffset + between(rng, bc.Height),
		math.clamp(p.Z + rng:NextNumber(-1.5, 1.5), z.Z0, z.Z1)
	)
end

function Defs.Butterfly.Init(e, intro: boolean)
	local z: ZoneInfo = e.Zone
	local rng: Random = e.Rng
	e.Flap = rng:NextNumber(0, PI2)
	e.BobPhase = rng:NextNumber(0, PI2)
	e.Yaw = rng:NextNumber(0, PI2)
	e.Linger = 0
	if intro then
		local p = edgePoint(z, rng, cfg.IntroOutside)
		e.Pos = Vector3.new(p.X, 2, p.Z)
	else
		local p = randomInRect(z, rng)
		e.Pos = Vector3.new(p.X, cfg.GroundOffset + between(rng, cfg.Butterfly.Height), p.Z)
	end
	e.Target = butterflyTarget(e)
end

function Defs.Butterfly.Step(e, dt: number): boolean
	local bc = cfg.Butterfly
	e.Flap += bc.FlapRate * dt * (if e.Linger > 0 then 0.55 else 1)
	if e.Linger > 0 then
		e.Linger -= dt
		if e.Linger <= 0 then
			e.Target = butterflyTarget(e)
		end
		return true
	end
	local to = e.Target - e.Pos
	local dist = to.Magnitude
	if dist < 0.4 then
		e.Linger = between(e.Rng, bc.Linger)
		return true
	end
	local dir = to / dist
	e.Pos += dir * math.min(dist, bc.Speed * dt)
	e.Yaw = approachAngle(e.Yaw, yawOf(dir), 4 * dt)
	return true
end

function Defs.Butterfly.Pose(e, t: number)
	-- salınım sadece görünüşte (konumu etkilemez)
	local pos = e.Pos + Vector3.new(0, math.sin(t * 3 + e.BobPhase) * 0.18, 0)
	local root = CFrame.new(pos) * CFrame.Angles(0, e.Yaw, 0) * CFrame.Angles(math.sin(t * 2 + e.BobPhase) * 0.12, 0, 0)
	local a = math.sin(e.Flap) * 0.85 + 0.25
	local wl = rotAt(BUTTERFLY.JL, 0, 0, -a)
	local wr = rotAt(BUTTERFLY.JR, 0, 0, a)
	local cfs, base = e.Cfs, e.Base
	for i = 1, e.N do
		local r = BUTTERFLY.Roles[i]
		if r == 0 then
			cfs[i] = root * base[i]
		elseif r == 1 then
			cfs[i] = root * wl * base[i]
		else
			cfs[i] = root * wr * base[i]
		end
	end
end

-- Kurma, silme ----------------------------------------------------------------

local function spawnAnimal(slot, z: ZoneInfo)
	local def = Defs[slot.Species]
	local rng = Random.new(z.Id * 100003 + slot.SpeciesIndex * 1009 + slot.Index * 17)
	local e: any = {
		Key = slot.Key,
		Zone = z,
		Species = slot.Species,
		Index = slot.Index,
		Rng = rng,
		Acc = 0,
		Lag = rng:NextInteger(0, 7),
		Dirty = true,
	}
	local specs = def.Build(e)
	local intro = z.IntroAt ~= nil and os.clock() - z.IntroAt <= cfg.IntroWindow
	-- yağmur ve gecede gelen yeni hayvan zaten sakin kurulur (Init Shelter'ı okur)
	local model = Instance.new("Model")
	model.Name = slot.Key
	local parts, base = {}, {}
	for i, s in specs do
		local part = Instance.new("Part")
		part.Name = s.Name
		part.Size = s.Size
		part.Color = s.Color
		part.Material = Enum.Material.SmoothPlastic
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.CastShadow = false
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Parent = model
		parts[i] = part
		base[i] = s.CF
	end
	e.Parts, e.Base, e.N, e.Cfs = parts, base, #parts, table.create(#parts, IDENT)
	e.Model = model
	def.Init(e, intro)
	def.Pose(e, os.clock())
	for i = 1, e.N do
		parts[i].CFrame = e.Cfs[i]
	end
	model.Parent = animalsFolder
	animals[slot.Key] = e
end

local function removeAnimal(e)
	animals[e.Key] = nil
	if e.Model then
		e.Model:Destroy()
	end
end

local function removeZoneAnimals(z: ZoneInfo)
	for _, e in animals do
		if e.Zone == z then
			removeAnimal(e)
		end
	end
	for i = #spawnQueue, 1, -1 do
		local q = spawnQueue[i]
		if q.Zone == z then
			pending[q.Slot.Key] = nil
			table.remove(spawnQueue, i)
		end
	end
end

-- Hava ve tehdit durumu ----------------------------------------------------------

local function updateEnv()
	local night, rain, storm = 0, 0, 0
	if WeatherController then
		night = WeatherController.NightLevel or 0
		rain = WeatherController.RainLevel or 0
		storm = WeatherController.StormLevel or 0
	end
	env.Night, env.Rain, env.Storm = night, rain, storm
	if not env.Shelter then
		if night >= wcfg.ShelterNightFrom or rain >= wcfg.ShelterRainFrom then
			env.Shelter = true
		end
	elseif night <= wcfg.ShelterNightBack and rain <= wcfg.ShelterRainBack then
		env.Shelter = false
	end
	if not env.HideButterflies then
		if night >= wcfg.ButterflyHideNight or rain >= wcfg.ButterflyHideRain or storm >= wcfg.HideStorm then
			env.HideButterflies = true
		end
	elseif night <= wcfg.ButterflyShowNight and rain <= wcfg.ButterflyShowRain and storm <= wcfg.ShowStorm then
		env.HideButterflies = false
	end
	if not env.HideBirds then
		if storm >= wcfg.HideStorm then
			env.HideBirds = true
		end
	elseif storm <= wcfg.ShowStorm then
		env.HideBirds = false
	end
	env.Crouch = storm >= wcfg.CalmStorm
	env.Calm = env.Shelter or env.Crouch
end

local function updateThreats()
	local list = env.Threats
	table.clear(list)
	for _, pl in Players:GetPlayers() do
		local ch = pl.Character
		local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
		if hrp and hrp:IsA("BasePart") then
			table.insert(list, hrp.Position)
		end
	end
end

local function speciesAllowed(sp: string): boolean
	if sp == "Bird" then
		return not env.HideBirds
	elseif sp == "Butterfly" then
		return not env.HideButterflies and not env.HideBirds
	end
	return true
end

local function rectDist(z: ZoneInfo, cam: Vector3): number
	local dx = math.max(z.Center.X - z.HalfX - cam.X, 0, cam.X - (z.Center.X + z.HalfX))
	local dz = math.max(z.Center.Z - z.HalfZ - cam.Z, 0, cam.Z - (z.Center.Z + z.HalfZ))
	return math.sqrt(dx * dx + dz * dz)
end

-- Hangi hayvanlar olmalı: yakın tamamlanmış bölgeler, üst sınır kadar
local function scan(cam: Vector3)
	local showD = if isTouch then cfg.ShowDistanceTouch else cfg.ShowDistance
	local hideD = if isTouch then cfg.HideDistanceTouch else cfg.HideDistance
	local maxN = if isTouch then cfg.MaxAnimalsTouch else cfg.MaxAnimals

	local near: { ZoneInfo } = {}
	for _, z in zoneList do
		z.Dist = rectDist(z, cam)
		if z.Completed and z.Dist <= showD then
			table.insert(near, z)
		end
	end
	table.sort(near, function(a, b)
		return a.Dist < b.Dist
	end)

	-- silinecekler: uzak, tamamlanmamış ya da şu an izinsiz tür
	local count = 0
	for _, e in animals do
		local z: ZoneInfo = e.Zone
		if not z.Completed or z.Dist > hideD or not speciesAllowed(e.Species) then
			removeAnimal(e)
		else
			count += 1
		end
	end
	for _, q in spawnQueue do
		if pending[q.Slot.Key] then
			count += 1
		end
	end

	local function farthest()
		local fe, fd = nil, -1
		for _, e in animals do
			if e.Zone.Dist > fd then
				fe, fd = e, e.Zone.Dist
			end
		end
		return fe, fd
	end

	-- sınırı aşanlar (kamera hızlı gitti): en uzaklar silinir
	while count > maxN do
		local fe = farthest()
		if not fe then
			break
		end
		removeAnimal(fe)
		count -= 1
	end

	for _, z in near do
		for _, slot in z.Slots do
			if not animals[slot.Key] and not pending[slot.Key] and speciesAllowed(slot.Species) then
				if count >= maxN then
					-- yer yok: kameradan çok daha uzaktaki bir hayvanın yerini al
					local fe, fd = farthest()
					if fe and fd > z.Dist + cfg.EvictMargin then
						removeAnimal(fe)
						count -= 1
					else
						break
					end
				end
				pending[slot.Key] = true
				table.insert(spawnQueue, { Slot = slot, Zone = z })
				count += 1
			end
		end
	end
end

-- Bölge kaydı -------------------------------------------------------------------

local function countFor(list: { number }, ring: number): number
	return list[math.min(ring, #list)] or 0
end

local SPECIES_ORDER = { "Bird", "Butterfly", "Rabbit", "Deer" }

local function registerZone(model: Instance)
	local bounds = model:FindFirstChild("Bounds")
	local id = model:GetAttribute("ZoneId")
	if not (bounds and bounds:IsA("BasePart") and type(id) == "number") then
		return
	end
	local ring = model:GetAttribute("Ring")
	if type(ring) ~= "number" then
		ring = 1
	end
	local c = bounds.Position
	local hx, hz = bounds.Size.X / 2, bounds.Size.Z / 2
	local m = cfg.Margin
	local rng = Random.new(id * 7919 + 13)
	local flock = {
		Center = Vector3.new(c.X + rng:NextNumber(-cfg.Bird.CenterOffset, cfg.Bird.CenterOffset), 0, c.Z + rng:NextNumber(-cfg.Bird.CenterOffset, cfg.Bird.CenterOffset)),
		R = between(rng, cfg.Bird.Radius),
		Dir = if rng:NextInteger(0, 1) == 0 then 1 else -1,
	}
	local slots = {}
	for si, sp in SPECIES_ORDER do
		local n = countFor(cfg.Counts[sp], ring)
		for k = 1, n do
			table.insert(slots, { Key = `{id}_{sp}_{k}`, Species = sp, Index = k, SpeciesIndex = si })
		end
	end
	local z: ZoneInfo = {
		Id = id,
		Ring = ring,
		Model = model,
		Center = Vector3.new(c.X, 0, c.Z),
		HalfX = hx,
		HalfZ = hz,
		X0 = c.X - hx + m,
		X1 = c.X + hx - m,
		Z0 = c.Z - hz + m,
		Z1 = c.Z + hz - m,
		Completed = model:GetAttribute("Completed") == true,
		Dist = math.huge,
		IntroAt = nil,
		Flock = flock,
		Slots = slots,
		Trees = nil,
		Flowers = nil,
		SpotStamp = -math.huge,
	}
	table.insert(zoneList, z)
	model:GetAttributeChangedSignal("Completed"):Connect(function()
		local now = model:GetAttribute("Completed") == true
		if now and not z.Completed then
			-- canlı tamamlanma (sunucu PourPoint yazar): hayvanlar kenardan gelir. Kayıttan yüklemede yok.
			if typeof(model:GetAttribute("PourPoint")) == "Vector3" then
				z.IntroAt = os.clock()
			end
			z.Trees, z.Flowers = nil, nil
		elseif not now then
			removeZoneAnimals(z)
			z.IntroAt = nil
		end
		z.Completed = now
	end)
end

-- Ana döngü --------------------------------------------------------------------

function AnimalController:Init()
	local ok, mod = pcall(require, script.Parent:WaitForChild("WeatherController"))
	if ok then
		WeatherController = mod
	end
end

function AnimalController:Start()
	if not cfg.Enabled then
		return
	end
	task.spawn(function()
		local map = workspace:WaitForChild("Map")
		local zonesFolder = map:WaitForChild("Zones")
		plantsRoot = map:WaitForChild("Plants")
		animalsFolder = Instance.new("Folder")
		animalsFolder.Name = "Animals"
		animalsFolder.Parent = workspace
		for _, zm in zonesFolder:GetChildren() do
			registerZone(zm)
		end
		zonesFolder.ChildAdded:Connect(registerZone)

		local plist: { BasePart } = {}
		local clist: { CFrame } = {}
		local lastN = 0
		local sinceScan = math.huge
		local sinceThreat = math.huge
		local frame = 0
		local lod = cfg.Lod
		local near2 = lod.Near * lod.Near
		local mid2 = lod.Mid * lod.Mid
		local msAvg, msMax, msCount = 0, 0, 0
		local bulkMs, movedParts = 0, 0
		-- Bütçe (BudgetMs): ortalama kare maliyeti aşılırsa güncelleme aralıkları ikiye katlanır (en çok MaxSlow), rahatlayınca azalır.
		-- Yavaş cihazda hayvanlar daha seyrek güncellenir ama kare süresi sınırda kalır.
		local slow = 1
		local avgMs = 0
		local sinceBudget = 0

		RunService.Heartbeat:Connect(function(dt)
			local t0 = os.clock()
			local cam = workspace.CurrentCamera
			if not cam then
				return
			end
			local camPos = cam.CFrame.Position
			frame += 1
			updateEnv()
			sinceThreat += dt
			if sinceThreat >= 0.1 then
				sinceThreat = 0
				updateThreats()
			end
			sinceScan += dt
			if sinceScan >= cfg.ScanInterval then
				sinceScan = 0
				scan(camPos)
			end

			-- yeni hayvanlar (karede en çok SpawnPerFrame)
			local made = 0
			while made < cfg.SpawnPerFrame and #spawnQueue > 0 do
				local q = table.remove(spawnQueue, 1)
				pending[q.Slot.Key] = nil
				if q.Zone.Completed and not animals[q.Slot.Key] and speciesAllowed(q.Slot.Species) then
					local ok, err = pcall(spawnAnimal, q.Slot, q.Zone)
					if not ok then
						warn("[AnimalController] kurulum hatası:", q.Slot.Key, err)
					end
					made += 1
				end
			end

			-- hareket (mesafeye göre seyrek), tek BulkMoveTo
			local n, active, parts = 0, 0, 0
			for _, e in animals do
				active += 1
				e.Acc += dt
				local p = e.Pos
				local dx, dz = p.X - camPos.X, p.Z - camPos.Z
				local d2 = dx * dx + dz * dz
				local every = (if d2 <= near2 then 1 elseif d2 <= mid2 then lod.MidEvery else lod.FarEvery) * slow
				if (frame + e.Lag) % every == 0 then
					local sdt = math.min(e.Acc, 0.2)
					e.Acc = 0
					local def = Defs[e.Species]
					local ok, dirty = pcall(def.Step, e, sdt)
					if not ok then
						warn("[AnimalController]", e.Species, dirty)
						dirty = false
					end
					if dirty or e.Dirty then
						e.Dirty = false
						def.Pose(e, t0)
						local cfs, ps = e.Cfs, e.Parts
						for i = 1, e.N do
							n += 1
							plist[n] = ps[i]
							clist[n] = cfs[i]
						end
					end
				end
				parts += e.N
			end
			if n > 0 then
				for i = n + 1, lastN do
					plist[i] = nil
					clist[i] = nil
				end
				lastN = n
				local tb = os.clock()
				workspace:BulkMoveTo(plist, clist, Enum.BulkMoveMode.FireCFrameChanged)
				bulkMs += ((os.clock() - tb) * 1000 - bulkMs) / 60
				movedParts = n
			else
				movedParts = 0
			end

			local ms = (os.clock() - t0) * 1000
			AnimalController.Stats.Active = active
			AnimalController.Stats.Parts = parts
			AnimalController.Stats.Ms = ms
			avgMs += (ms - avgMs) / 45
			sinceBudget += dt
			if sinceBudget >= 1 then
				sinceBudget = 0
				if avgMs > cfg.BudgetMs and slow < cfg.MaxSlow then
					slow += 1
				elseif avgMs < cfg.BudgetMs * 0.55 and slow > 1 then
					slow -= 1
				end
			end
			if workspace:GetAttribute("AnimalProfile") == true then
				workspace:SetAttribute("AnimalSlow", slow)
				msCount += 1
				msAvg += (ms - msAvg) / math.min(msCount, 120)
				msMax = math.max(msMax * 0.995, ms)
				workspace:SetAttribute("AnimalCount", active)
				workspace:SetAttribute("AnimalParts", parts)
				workspace:SetAttribute("AnimalMs", msAvg)
				workspace:SetAttribute("AnimalMsMax", msMax)
				workspace:SetAttribute("AnimalBulkMs", bulkMs)
				workspace:SetAttribute("AnimalMoved", movedParts)
			end
		end)
	end)
end

return AnimalController
