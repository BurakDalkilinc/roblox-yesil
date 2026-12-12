-- MountController (G21): "Camel" düğmesi (HUD, deve varsa görünür), Mount aksiyonu (C / gamepad X / dokunmatik düğme)
-- ve devenin hareketi (G38: yürüyüş, dururken kuyruk/kulak/nefes, su tulumları, binici pozu). Hiçbir değer hesaplanmaz: istek argümansızdır, sunucu binme/inmeyi belirler
-- ve hızı yazar (MountService). Bilgisayarda düğme üstünde tuş ipucu görünür (PreferredInput).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MountsConfig = require(Shared:WaitForChild("Config"):WaitForChild("MountsConfig"))

-- Görünüm sabitleri (denge değil): GameConfig.Visuals.Camel
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local CFG = GameConfig.Visuals.Camel
local MODEL_TAG = "CamelMount"
local TAU = math.pi * 2

local MountController = {}

local player = Players.LocalPlayer
local mountRequest: RemoteEvent
local mountAction: InputAction
local menuContext: InputContext
local placementContext: InputContext
local gui: ScreenGui? = nil
local button: TextButton? = nil

-- G38: deve rig'i (model başına). Joint: ad -> { W = Weld, Base = C0 }.
type Joint = { W: Weld, Base: CFrame }
type Rig = {
	Model: Model,
	Body: BasePart,
	Ride: Weld,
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
	Owner: Player?,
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
local LEG_IDS = { "FL", "BR", "FR", "BL" }
local LEG_OFFSET = { 0, 0, math.pi, math.pi } -- çapraz çiftler: FL+BR, FR+BL
local RIDER_JOINTS = { "RightHip", "LeftHip", "RightKnee", "LeftKnee", "RightShoulder", "LeftShoulder", "RightElbow", "LeftElbow" }

local function level(): number
	return MountsConfig.ClampLevel("Camel", player:GetAttribute(MountsConfig.AttributeName("Camel")))
end

local function refreshButton()
	if not gui or not button then
		return
	end
	local blocked = menuContext.Enabled or placementContext.Enabled
	gui.Enabled = level() >= 1 and not blocked and UserInputService.PreferredInput == Enum.PreferredInput.Touch
	-- Bilgisayar ve gamepad'de de HUD düğmesi görünür (tıklanabilir), dokunmatikte zaten Pour'un yanında
	if level() >= 1 and not blocked then
		gui.Enabled = true
	end
	local mounted = player:GetAttribute("Mounted") == true
	local name = if mounted then "Get off" else "Camel"
	local input = UserInputService.PreferredInput
	if input == Enum.PreferredInput.KeyboardAndMouse then
		name ..= " [C]"
	elseif input == Enum.PreferredInput.Gamepad then
		name ..= " [X]"
	end
	button.Text = name
end

local function request()
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if level() < 1 then
		return
	end
	mountRequest:FireServer()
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
	local seed = math.random() * 100
	rigs[model] = {
		Model = model,
		Body = body,
		Ride = ride,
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
		NextWag = os.clock() + 1 + seed % 3,
		WagStart = -10,
		NextFlick = { os.clock() + 1 + seed % 2, os.clock() + 2 + seed % 3 },
		FlickStart = { -10, -10 },
		Owner = nil,
		Seed = seed,
		Rider = nil,
		RiderChar = nil,
		Dist = 0,
	}
	return true
end

local function onModelAdded(model: Instance)
	if model:IsA("Model") and not rigs[model] and not tryBuild(model) then
		pending[model] = true -- parçalar henüz gelmemiş olabilir (akış): sonra tekrar denenir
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

-- Tulum şişliği: sahibin Water / Capacity oranı (yumuşak). Boyut ve ölçek sadece değişince yazılır.
local function updateLevel(rig: Rig, dt: number)
	local owner = rig.Owner
	if not owner then
		local character = rig.Model.Parent
		owner = character and Players:GetPlayerFromCharacter(character)
		rig.Owner = owner
	end
	local target = 0
	if owner then
		local water = owner:GetAttribute("Water")
		local cap = owner:GetAttribute("Capacity")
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
	local h = 1.15 * s -- tulum boyu
	local d = 0.8 * s -- çap
	local gaugeH = math.max(0.8 * s * rig.Level, 0.05)
	local rotInv = CFrame.Angles(0, 0, math.rad(-90))
	for _, bag in rig.Bags do
		-- Silindir ekseni X (dikey için Z'de 90°). Üst nokta sabit kalır.
		bag.Part.Size = Vector3.new(h, d, d)
		bag.W.C1 = rotInv * CFrame.new(0, h / 2, 0)
		bag.Gauge.Transparency = if rig.Level < 0.03 then 1 else 0.1
		bag.Gauge.Size = Vector3.new(0.07, gaugeH, 0.22)
		-- Şerit tulum yerel eksenlerinde: X = dünya Y, Y = -dünya X. Üste dönük kalması için ters döner.
		bag.GW.C0 = CFrame.new(-h / 2 + gaugeH / 2 + 0.08 * s, -bag.Side * (d / 2 + 0.02), 0) * rotInv
	end
end

local function animate(rig: Rig, dt: number, now: number)
	local root = rig.Ride.Part0
	local velocity = if root then root.AssemblyLinearVelocity else Vector3.zero
	local speed = math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z)
	local target = if speed < 0.5 then 0 else math.clamp(speed / 16, 0, CFG.MaxSpeedFactor)
	rig.K += (target - rig.K) * (1 - math.exp(-dt * CFG.Smooth))
	rig.Phase = (rig.Phase + dt * speed / CFG.StrideLength * TAU) % (TAU * 8)
	local k = rig.K
	local p = rig.Phase
	local breath = math.sin(now * TAU * CFG.Breath.Hz + rig.Seed) * CFG.Breath.Pitch

	-- Bacaklar: çapraz çiftler (FL+BR, FR+BL)
	for i = 1, 4 do
		local a = p + LEG_OFFSET[i]
		put(rig.LegUp[i], CFrame.Angles(math.sin(a) * CFG.LegSwing * k, 0, 0))
		put(rig.LegLow[i], CFrame.Angles(-math.max(0, math.cos(a)) * CFG.KneeBend * k, 0, 0))
	end

	-- Gövde: iniş-kalkış ve yana sallanma (köke bağlı Weld)
	rig.Ride.C0 = rig.RideBase
		* CFrame.new(0, math.abs(math.sin(p)) * CFG.BodyBob * k + breath * 0.8, 0)
		* CFrame.Angles(0, 0, math.sin(p) * CFG.BodyRoll * k)

	-- Boyun ve baş: öne arkaya iner kalkar, sağa sola salınır
	local nb = math.sin(2 * p + 0.6)
	set(rig, "NeckLow", CFrame.Angles(nb * CFG.NeckBob * k + breath, math.sin(p) * CFG.NeckYaw * k, math.sin(p + 0.5) * 0.03 * k))
	set(rig, "NeckUp", CFrame.Angles(-nb * CFG.NeckBob * 0.8 * k - breath * 0.5, math.sin(p + 0.3) * CFG.NeckYaw * 0.6 * k, 0))
	set(rig, "Head", CFrame.Angles(math.sin(2 * p + 1.2) * CFG.NeckBob * 0.7 * k, 0, math.sin(p) * 0.04 * k))
	set(rig, "Hump", CFrame.Angles(math.sin(2 * p + 0.4) * CFG.HumpSway * k + breath * 0.5, 0, math.sin(p) * 0.02 * k))
	local bagRot = CFrame.Angles(math.sin(2 * p + 0.2) * CFG.BagSway * 0.5 * k, 0, math.sin(p + 0.8) * CFG.BagSway * k)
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

-- Binici pozu: kalça ve diz açık, kollar rahat. Karakter eklemleri Motor6D ya da AnimationConstraint olabilir
-- (ikisinde de Transform var); animasyondan sonra, PreSimulation'da her karede yazılır.
local function findRider(rig: Rig): { [string]: Instance }?
	local character = rig.Model.Parent
	if not character or not character:IsA("Model") then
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
	-- yürürken gövde hafif öne arkaya: bacaklar da biraz oynar
	local bounce = math.sin(2 * rig.Phase) * 0.05 * rig.K
	local function put(name: string, cf: CFrame)
		local joint: any = j[name]
		if joint then
			joint.Transform = cf
		end
	end
	put("RightHip", CFrame.Angles(R.HipFlex + bounce, 0, sp))
	put("LeftHip", CFrame.Angles(R.HipFlex + bounce, 0, -sp))
	put("RightKnee", CFrame.Angles(-R.Knee, 0, -sp * 0.9))
	put("LeftKnee", CFrame.Angles(-R.Knee, 0, sp * 0.9))
	put("RightShoulder", CFrame.Angles(R.ShoulderFlex, 0, 0.1))
	put("LeftShoulder", CFrame.Angles(R.ShoulderFlex, 0, -0.1))
	put("RightElbow", CFrame.Angles(R.Elbow, 0, 0))
	put("LeftElbow", CFrame.Angles(R.Elbow, 0, 0))
end

-- Teşhis: workspace attribute "ProfileCamel" = true olunca "Prof_Camel" (ms/kare, hareket + binici pozu) yazılır.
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
		-- Yakında her kare, uzakta her 3. kare (G37 kuralı); kendi devem her zaman
		local mine = model.Parent == player.Character
		local idle = rig.K < 0.02 -- dururken hareket yavaş: her 3. kare yeter
		local turn = (frameCount + rig.Seed // 1) % 3 == 0
		local run = turn
		if not idle and (mine or dist <= CFG.NearDistance) then
			run = true
		end
		if run then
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
	mountAction = contexts:WaitForChild("Gameplay"):WaitForChild("Mount") :: InputAction
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext
	local playerGui = player:WaitForChild("PlayerGui")
	gui = playerGui:WaitForChild("MountButton") :: ScreenGui
	button = (gui :: ScreenGui):WaitForChild("Button") :: TextButton
end

function MountController:Start()
	mountAction.Pressed:Connect(request)
	refreshButton()
	player:GetAttributeChangedSignal(MountsConfig.AttributeName("Camel")):Connect(refreshButton)
	player:GetAttributeChangedSignal("Mounted"):Connect(refreshButton)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refreshButton)
	menuContext:GetPropertyChangedSignal("Enabled"):Connect(refreshButton)
	placementContext:GetPropertyChangedSignal("Enabled"):Connect(refreshButton)

	for _, model in CollectionService:GetTagged(MODEL_TAG) do
		onModelAdded(model)
	end
	CollectionService:GetInstanceAddedSignal(MODEL_TAG):Connect(onModelAdded)
	CollectionService:GetInstanceRemovedSignal(MODEL_TAG):Connect(onModelRemoved)
	RunService.RenderStepped:Connect(step)
	RunService.PreSimulation:Connect(stepRider)
end

return MountController
