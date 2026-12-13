-- MountController (G21 + canlı dünya devesi):
-- C tuşu ve HUD düğmesi yoktur; deve dünyada yaşayan bir varlıktır.
-- Yaklaşıp E (ProximityPrompt) ile binilir, üstündeyken Space / JumpRequest ile yumuşakça yanına inilir (deve üstünde zıplama kapalı).
-- Hem park halindeyken (nefes, etrafa bakınış, yaklaşan oyuncuya baş çevirme, kulak/kuyruk) hem biniliyken (yürüyüş, tulumlar, binici pozu) canlandırır.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local CFG = GameConfig.Visuals.Camel
local MODEL_TAG = "CamelMount"
local TAU = math.pi * 2

local MountController = {}

local player = Players.LocalPlayer
local mountRequest: RemoteEvent
local menuContext: InputContext
local placementContext: InputContext
local gui: ScreenGui? = nil
local lastDismountSend = 0

-- G38 + canlı park hali: deve rig'i (model başına). Joint: ad -> { W = Weld, Base = C0 }.
type Joint = { W: Weld, Base: CFrame }
type Rig = {
	Model: Model,
	Body: BasePart,
	Ride: Weld,
	RidePart0: BasePart?,
	RideBase: CFrame,
	J: { [string]: Joint },
	LegUp: { Joint },
	LegLow: { Joint },
	Ears: { Joint },
	BagJ: { Joint },
	Bags: { { Part: BasePart, W: Weld, Gauge: BasePart, GW: Weld, Side: number } },
	Phase: number,
	K: number,
	Accum: number,
	Level: number,
	LevelSet: number,
	NextWag: number,
	WagStart: number,
	NextFlick: { number },
	FlickStart: { number },
	NextLook: number,
	TargetLookYaw: number,
	TargetLookPitch: number,
	LookYaw: number,
	LookPitch: number,
	Seed: number,
	Rider: { [string]: Instance }?,
	RiderChar: Model?,
	Dist: number,
}
local rigs: { [Model]: Rig } = {}
local pending: { [Model]: boolean } = {}
local pendingClock = 0
local frameCount = 0

local JOINT_NAMES = {
	"LegFL_Up", "LegFL_Low", "LegFR_Up", "LegFR_Low", "LegBL_Up", "LegBL_Low", "LegBR_Up", "LegBR_Low",
	"Hump", "NeckLow", "NeckUp", "Head", "EarL", "EarR", "Tail",
}
local LEG_OFFSET = { 0, 0, math.pi, math.pi } -- çapraz çiftler: FL+BR, FR+BL
local RIDER_JOINTS = { "RightHip", "LeftHip", "RightKnee", "LeftKnee", "RightShoulder", "LeftShoulder", "RightElbow", "LeftElbow" }

-- Deve üstündeyken zıplamayı kapatır; inince geri açar (Space sadece yumuşak iniş yapar).
local function applyJumpLock()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	local mounted = player:GetAttribute("Mounted") == true
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, not mounted)
	if mounted then
		humanoid.Jump = false
	end
end

local function requestDismount()
	if player:GetAttribute("Mounted") ~= true then
		return
	end
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if (menuContext and menuContext.Enabled) or (placementContext and placementContext.Enabled) then
		return
	end
	local now = os.clock()
	if now - lastDismountSend < 0.25 then
		return
	end
	lastDismountSend = now
	mountRequest:FireServer("Dismount")
end

local function tryBuild(model: Model): boolean
	local body = model:FindFirstChild("Body")
	local ride = body and body:FindFirstChild("RideWeld")
	if not (body and body:IsA("BasePart") and ride and ride:IsA("Weld")) then
		return false
	end
	local joints: { [string]: Joint } = {}
	for _, name in JOINT_NAMES do
		local part = model:FindFirstChild(name)
		local w = part and part:FindFirstChild("Joint")
		if not (w and w:IsA("Weld")) then
			return false
		end
		joints[name] = { W = w, Base = w.C0 }
	end
	local bags = {}
	for _, side in { "L", "R" } do
		local part = model:FindFirstChild("Bag" .. side)
		local gauge = model:FindFirstChild("Gauge" .. side)
		local w = part and part:FindFirstChild("Joint")
		local gw = gauge and gauge:FindFirstChild("Joint")
		if not (part and gauge and w and gw and w:IsA("Weld") and gw:IsA("Weld")) then
			return false
		end
		table.insert(bags, { Part = part, W = w, Gauge = gauge, GW = gw, Side = part:GetAttribute("Side") or 1 })
		joints["Bag" .. side] = { W = w, Base = w.C0 }
	end
	local now = os.clock()
	local seed = math.random() * 100
	rigs[model] = {
		Model = model,
		Body = body,
		Ride = ride,
		RidePart0 = ride.Part0,
		RideBase = ride.C0,
		J = joints,
		LegUp = {
			joints.LegFL_Up, joints.LegBR_Up, joints.LegFR_Up, joints.LegBL_Up,
		},
		LegLow = {
			joints.LegFL_Low, joints.LegBR_Low, joints.LegFR_Low, joints.LegBL_Low,
		},
		Ears = { joints.EarL, joints.EarR },
		BagJ = { joints.BagL, joints.BagR },
		Bags = bags,
		Phase = seed,
		K = 0,
		Accum = 0,
		Level = -1,
		LevelSet = -1,
		NextWag = now + 1 + seed % 3,
		WagStart = -10,
		NextFlick = { now + 1 + seed % 2, now + 2 + seed % 3 },
		FlickStart = { -10, -10 },
		NextLook = now + 1.5 + seed % 2.5,
		TargetLookYaw = 0,
		TargetLookPitch = 0,
		LookYaw = 0,
		LookPitch = 0,
		Seed = seed,
		Rider = nil,
		RiderChar = nil,
		Dist = 0,
	}
	return true
end

local function onModelAdded(model: Instance)
	if model:IsA("Model") and not rigs[model] and not tryBuild(model) then
		pending[model] = true
	end
end

local function onModelRemoved(model: Instance)
	rigs[model :: Model] = nil
	pending[model :: Model] = nil
end

local function set(rig: Rig, name: string, rot: CFrame)
	local j = rig.J[name]
	j.W.C0 = j.Base * rot
end

local function put(j: Joint, rot: CFrame)
	j.W.C0 = j.Base * rot
end

local function getRiderPlayer(model: Model): Player?
	local uid = model:GetAttribute("RiderUserId")
	if type(uid) == "number" and uid > 0 then
		return Players:GetPlayerByUserId(uid)
	end
	return nil
end

local function getBagSourcePlayer(model: Model): Player?
	local rider = getRiderPlayer(model)
	if rider then
		return rider
	end
	local ownerId = model:GetAttribute("OwnerUserId")
	if type(ownerId) == "number" and ownerId > 0 then
		return Players:GetPlayerByUserId(ownerId)
	end
	return nil
end

-- Tulum şişliği: binicinin (parktaysa sahibin) Water / Capacity oranı.
local function updateLevel(rig: Rig, dt: number)
	local src = getBagSourcePlayer(rig.Model)
	local target = 0
	if src then
		local water = src:GetAttribute("Water")
		local cap = src:GetAttribute("Capacity")
		if type(water) == "number" and type(cap) == "number" and cap > 0 then
			target = math.clamp(water / cap, 0, 1)
		end
	end
	if rig.Level < 0 then
		rig.Level = target
	else
		rig.Level += (target - rig.Level) * (1 - math.exp(-dt * 6))
	end
	if math.abs(rig.Level - rig.LevelSet) < 0.004 then
		return
	end
	rig.LevelSet = rig.Level
	local s = CFG.BagEmpty + (CFG.BagFull - CFG.BagEmpty) * rig.Level
	local h = 1.15 * s
	local d = 0.8 * s
	local gaugeH = math.max(0.8 * s * rig.Level, 0.05)
	local rotInv = CFrame.Angles(0, 0, math.rad(-90))
	for _, bag in rig.Bags do
		bag.Part.Size = Vector3.new(h, d, d)
		bag.W.C1 = rotInv * CFrame.new(0, h / 2, 0)
		bag.Gauge.Transparency = if rig.Level < 0.03 then 1 else 0.1
		bag.Gauge.Size = Vector3.new(0.07, gaugeH, 0.22)
		bag.GW.C0 = CFrame.new(-h / 2 + gaugeH / 2 + 0.08 * s, -bag.Side * (d / 2 + 0.02), 0) * rotInv
	end
end

-- Park halindeki devenin canlı baş/boyun hedef açısı (yaklaşan oyuncuya nazikçe bakar, yoksa etrafı süzer).
local function computeIdleLook(rig: Rig, now: number): (number, number)
	local lookCfg = CFG.LookAround
	local char = player.Character
	local myRoot = char and char:FindFirstChild("HumanoidRootPart")
	if myRoot and myRoot:IsA("BasePart") then
		local localPos = rig.Body.CFrame:PointToObjectSpace(myRoot.Position)
		local horizDist = math.sqrt(localPos.X * localPos.X + localPos.Z * localPos.Z)
		-- Ön yarı alandaki yakın oyuncuya başını çevirir (-Z devenin önüdür)
		if horizDist <= CFG.PlayerLookDistance and localPos.Z < 3.5 then
			local yaw = math.clamp(math.atan2(-localPos.X, math.max(-localPos.Z, 1.5)), -lookCfg.YawMax, lookCfg.YawMax)
			local pitch = math.clamp((localPos.Y - 2.6) / math.max(horizDist, 4) * 0.45, lookCfg.PitchMin, lookCfg.PitchMax)
			return yaw, pitch
		end
	end

	if now >= rig.NextLook then
		rig.NextLook = now + lookCfg.Min + math.random() * (lookCfg.Max - lookCfg.Min)
		if math.random() < 0.35 then
			rig.TargetLookYaw = 0
			rig.TargetLookPitch = 0
		else
			rig.TargetLookYaw = (math.random() * 2 - 1) * lookCfg.YawMax
			rig.TargetLookPitch = lookCfg.PitchMin + math.random() * (lookCfg.PitchMax - lookCfg.PitchMin)
		end
	end
	return rig.TargetLookYaw, rig.TargetLookPitch
end

local function animate(rig: Rig, dt: number, now: number)
	local root = rig.Ride.Part0
	-- Binici değiştiğinde (veya yeni binildiğinde) sunucunun yazdığı RideWeld.C0 tabanını yakala
	if root ~= rig.RidePart0 then
		rig.RidePart0 = root
		if root then
			rig.RideBase = rig.Ride.C0
		end
	end

	local ridden = root ~= nil
	local speed = 0
	if ridden and root then
		local velocity = root.AssemblyLinearVelocity
		speed = math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z)
	end

	local target = if speed < 0.5 then 0 else math.clamp(speed / 16, 0, CFG.MaxSpeedFactor)
	rig.K += (target - rig.K) * (1 - math.exp(-dt * CFG.Smooth))
	if speed > 0.2 then
		rig.Phase = (rig.Phase + dt * speed / CFG.StrideLength * TAU) % (TAU * 8)
	end
	local k = rig.K
	local p = rig.Phase
	local breath = math.sin(now * TAU * CFG.Breath.Hz + rig.Seed) * CFG.Breath.Pitch

	-- Parkta etrafa bakınma / biniliyken öne dönüş
	local goalYaw, goalPitch = 0, 0
	if not ridden then
		goalYaw, goalPitch = computeIdleLook(rig, now)
	end
	local lookAlpha = 1 - math.exp(-dt * CFG.LookAround.Smooth)
	rig.LookYaw += (goalYaw - rig.LookYaw) * lookAlpha
	rig.LookPitch += (goalPitch - rig.LookPitch) * lookAlpha

	-- Bacaklar: yürürken çapraz çiftler, parkta yere sağlam basar
	for i = 1, 4 do
		local a = p + LEG_OFFSET[i]
		put(rig.LegUp[i], CFrame.Angles(math.sin(a) * CFG.LegSwing * k, 0, 0))
		put(rig.LegLow[i], CFrame.Angles(-math.max(0, math.cos(a)) * CFG.KneeBend * k, 0, 0))
	end

	-- Gövde sallanması sadece biniliyken (köke bağlı RideWeld)
	if ridden then
		rig.Ride.C0 = rig.RideBase
			* CFrame.new(0, math.abs(math.sin(p)) * CFG.BodyBob * k + breath * 0.8, 0)
			* CFrame.Angles(0, 0, math.sin(p) * CFG.BodyRoll * k)
	end

	-- Boyun ve baş: yürüyüş salınımı + parkta nefes ve canlı etrafa bakınma
	local idleShift = if not ridden then math.sin(now * TAU * CFG.IdleShift.Hz + rig.Seed) * CFG.IdleShift.Roll else 0
	local nb = math.sin(2 * p + 0.6)
	set(
		rig,
		"NeckLow",
		CFrame.Angles(nb * CFG.NeckBob * k + breath + rig.LookPitch * 0.35, math.sin(p) * CFG.NeckYaw * k + rig.LookYaw * 0.45, math.sin(p + 0.5) * 0.03 * k + idleShift)
	)
	set(
		rig,
		"NeckUp",
		CFrame.Angles(-nb * CFG.NeckBob * 0.8 * k - breath * 0.5 + rig.LookPitch * 0.35, math.sin(p + 0.3) * CFG.NeckYaw * 0.6 * k + rig.LookYaw * 0.35, 0)
	)
	set(
		rig,
		"Head",
		CFrame.Angles(math.sin(2 * p + 1.2) * CFG.NeckBob * 0.7 * k + rig.LookPitch * 0.5, rig.LookYaw * 0.45, math.sin(p) * 0.04 * k - idleShift * 0.5)
	)
	set(rig, "Hump", CFrame.Angles(math.sin(2 * p + 0.4) * CFG.HumpSway * k + breath * 0.6, 0, math.sin(p) * 0.02 * k + idleShift))
	local bagRot = CFrame.Angles(math.sin(2 * p + 0.2) * CFG.BagSway * 0.5 * k + breath * 0.2, 0, math.sin(p + 0.8) * CFG.BagSway * k + idleShift * 0.8)
	put(rig.BagJ[1], bagRot)
	put(rig.BagJ[2], bagRot)

	-- Kuyruk: yürürken hafif, dururken ara sıra sallanır
	local wag = 0
	if now >= rig.NextWag then
		rig.WagStart = now
		rig.NextWag = now + CFG.TailWag.Duration + CFG.TailWag.Min + math.random() * (CFG.TailWag.Max - CFG.TailWag.Min)
	end
	local wt = (now - rig.WagStart) / CFG.TailWag.Duration
	if wt >= 0 and wt < 1 then
		wag = math.sin(wt * TAU * 3) * (1 - wt) * CFG.TailWag.Swing
	end
	set(rig, "Tail", CFrame.Angles(math.sin(2 * p) * 0.1 * k, 0, math.sin(p + 1) * CFG.TailSwing * k + wag))

	-- Kulaklar: ara sıra biri oynar
	for i = 1, 2 do
		if now >= rig.NextFlick[i] then
			rig.FlickStart[i] = now
			rig.NextFlick[i] = now + CFG.EarFlick.Duration + CFG.EarFlick.Min + math.random() * (CFG.EarFlick.Max - CFG.EarFlick.Min)
		end
		local ft = (now - rig.FlickStart[i]) / CFG.EarFlick.Duration
		local flick = if ft >= 0 and ft < 1 then math.sin(ft * math.pi) * CFG.EarFlick.Angle * (if i == 1 then -1 else 1) else 0
		put(rig.Ears[i], CFrame.Angles(math.sin(p * 2 + i) * 0.05 * k, 0, flick))
	end

	updateLevel(rig, dt)
end

-- Binici pozu: sadece biri biniyorken (RiderUserId > 0) o karakterin eklemlerine uygulanır.
local function findRider(rig: Rig): { [string]: Instance }?
	local riderPlayer = getRiderPlayer(rig.Model)
	local character = riderPlayer and riderPlayer.Character
	if not character then
		rig.RiderChar = nil
		rig.Rider = nil
		return nil
	end
	if rig.RiderChar == character and rig.Rider then
		return rig.Rider
	end
	local found: { [string]: Instance } = {}
	for _, d in character:GetDescendants() do
		if table.find(RIDER_JOINTS, d.Name) and (d:IsA("Motor6D") or d:IsA("AnimationConstraint")) then
			found[d.Name] = d
		end
	end
	if not found.RightHip or not found.LeftHip then
		return nil
	end
	rig.RiderChar = character
	rig.Rider = found
	return found
end

local function poseRider(rig: Rig)
	local j = findRider(rig)
	if not j then
		return
	end
	local R = CFG.Rider
	local sp = R.HipSpread
	local bounce = math.sin(2 * rig.Phase) * 0.05 * rig.K
	local function applyJoint(name: string, cf: CFrame)
		local joint: any = j[name]
		if joint then
			joint.Transform = cf
		end
	end
	applyJoint("RightHip", CFrame.Angles(R.HipFlex + bounce, 0, sp))
	applyJoint("LeftHip", CFrame.Angles(R.HipFlex + bounce, 0, -sp))
	applyJoint("RightKnee", CFrame.Angles(-R.Knee, 0, -sp * 0.9))
	applyJoint("LeftKnee", CFrame.Angles(-R.Knee, 0, sp * 0.9))
	applyJoint("RightShoulder", CFrame.Angles(R.ShoulderFlex, 0, 0.1))
	applyJoint("LeftShoulder", CFrame.Angles(R.ShoulderFlex, 0, -0.1))
	applyJoint("RightElbow", CFrame.Angles(R.Elbow, 0, 0))
	applyJoint("LeftElbow", CFrame.Angles(R.Elbow, 0, 0))
end

-- Teşhis: workspace attribute "ProfileCamel" = true olunca "Prof_Camel" yazılır.
local profTotal, profFrames, profSince = 0, 0, 0
local stepInner

local function step(dt: number)
	if workspace:GetAttribute("ProfileCamel") ~= true then
		stepInner(dt)
		return
	end
	local t0 = os.clock()
	stepInner(dt)
	profTotal += os.clock() - t0
	profFrames += 1
	profSince += dt
	if profSince >= 1 then
		workspace:SetAttribute("Prof_Camel", profTotal / profFrames * 1000)
		profTotal, profFrames, profSince = 0, 0, 0
	end
end

stepInner = function(dt: number)
	local camera = workspace.CurrentCamera
	local now = os.clock()
	frameCount += 1
	if next(pending) and now - pendingClock > 0.25 then
		pendingClock = now
		for model in pending do
			if not model.Parent then
				pending[model] = nil
			elseif tryBuild(model) then
				pending[model] = nil
			end
		end
	end
	local camPos = if camera then camera.CFrame.Position else nil
	for model, rig in rigs do
		if not model.Parent or not rig.Body.Parent then
			rigs[model] = nil
			continue
		end
		local dist = if camPos then (camPos - rig.Body.Position).Magnitude else 0
		rig.Dist = dist
		if dist > CFG.FarDistance then
			continue
		end
		rig.Accum += dt
		-- Yakında (ve kendi bindiğim devede) her kare, uzakta her 3. kare
		local mine = model:GetAttribute("RiderUserId") == player.UserId
		local near = mine or dist <= CFG.NearDistance
		local turn = (frameCount + rig.Seed // 1) % 3 == 0
		if near or turn then
			animate(rig, math.min(rig.Accum, 0.1), now)
			rig.Accum = 0
		end
	end
end

local function stepRider()
	local t0 = if workspace:GetAttribute("ProfileCamel") == true then os.clock() else nil
	for model, rig in rigs do
		if model.Parent and rig.Dist <= CFG.FarDistance then
			poseRider(rig)
		end
	end
	if t0 then
		workspace:SetAttribute("Prof_CamelRider", (os.clock() - t0) * 1000)
	end
end

function MountController:Init()
	mountRequest = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("MountRequest") :: RemoteEvent
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext
	local playerGui = player:WaitForChild("PlayerGui")
	local mb = playerGui:FindFirstChild("MountButton")
	if mb and mb:IsA("ScreenGui") then
		gui = mb
		gui.Enabled = false
	end
end

function MountController:Start()
	-- Eski yüzen düğme her zaman kapalı kalır; C tuşu / ActionDock düğmesi tamamen kalktı.
	if gui then
		gui.Enabled = false
	end

	-- Space (PC), A (Gamepad) veya dokunmatik zıplama tuşu: devedeyken zıplamadan yumuşakça indirir.
	UserInputService.JumpRequest:Connect(requestDismount)
	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if gameProcessed then
			return
		end
		if input.KeyCode == Enum.KeyCode.Space or input.KeyCode == Enum.KeyCode.ButtonA then
			requestDismount()
		end
	end)

	player:GetAttributeChangedSignal("Mounted"):Connect(applyJumpLock)
	player.CharacterAdded:Connect(function(character)
		character:WaitForChild("Humanoid", 10)
		applyJumpLock()
	end)
	applyJumpLock()

	for _, model in CollectionService:GetTagged(MODEL_TAG) do
		onModelAdded(model)
	end
	CollectionService:GetInstanceAddedSignal(MODEL_TAG):Connect(onModelAdded)
	CollectionService:GetInstanceRemovedSignal(MODEL_TAG):Connect(onModelRemoved)
	RunService.RenderStepped:Connect(step)
	RunService.PreSimulation:Connect(stepRider)
end

return MountController
