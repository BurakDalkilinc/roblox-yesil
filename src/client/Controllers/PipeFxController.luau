-- PipeFxController (G37): boruların görünüş efektleri (istemci, sadece görünüş, yeni remote yok).
--   * Akış: bağlı borularda suyun akış yönünü gösteren, GPU'da kayan dokulu bir Beam. Yön sunucunun yazdığı
--     "FlowFrom" ("A" ya da "B": vahaya daha yakın uç, PipeService BFS'i) attribute'undan gelir. Sadece kameraya
--     FlowDistance içindeki bağlı borularda var olur, hareket için kare başına iş yapılmaz (doku kaymasını motor yapar).
--   * Döşenme: sunucunun BornAt damgası yeniyse boru A'dan B'ye hızla uzar. Kayıt yüklemede ve sonradan girende yok.
--   * Kaldırma: yerinde geçici bir kopya batar, toz ve ses.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local BuildFx = require(Shared:WaitForChild("Util"):WaitForChild("BuildFx"))
local StructureModels = require(Shared:WaitForChild("Util"):WaitForChild("StructureModels"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))
local V = GameConfig.Visuals.Structures

local FLOW_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"

type Rec = {
	Model: Model,
	Body: BasePart,
	JointB: BasePart?,
	A: Vector3,
	B: Vector3,
	Mid: Vector3,
	Cf: CFrame,
	Len: number,
	Connected: boolean,
	Beam: Beam?,
	AttA: Attachment?,
	AttB: Attachment?,
	Dir: string?, -- Beam'in şu anki yönü ("A": A'dan B'ye)
	AnimStart: number?,
}

local recs: { [Model]: Rec } = {}
local pipesFolder: Instance
local sinks: { { Model: Model, Base: CFrame, Start: number, Duration: number } } = {}
local lastAnimated: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
local startClock = os.clock()
local burstStart, burstCount = 0, 0

local function cameraDistance(pos: Vector3): number
	local camera = workspace.CurrentCamera
	return if camera then (camera.CFrame.Position - pos).Magnitude else math.huge
end

local function isFresh(model: Model): boolean
	local stamp = model:GetAttribute("BornAt")
	if type(stamp) ~= "number" or lastAnimated[model] == stamp then
		return false
	end
	local age = workspace:GetServerTimeNow() - stamp
	if age > V.FreshWindow or age < -2 then
		return false
	end
	lastAnimated[model] = stamp
	return true
end

-- Döşenme: t 0..1. Gövde A'dan B'ye uzar, B ucundaki halka ucu izler.
local function applyLay(rec: Rec, t: number)
	local P = StructuresConfig.Pipe
	local e = math.max(BuildFx.EaseOutCubic(t), 0.02)
	local len = rec.Len * e
	local dir = (rec.B - rec.A) / rec.Len
	rec.Body.Size = Vector3.new(len, P.Diameter, P.Diameter)
	rec.Body.CFrame = CFrame.new(rec.A + dir * (len / 2)) * rec.Cf.Rotation
	if rec.JointB then
		rec.JointB.CFrame = CFrame.new(rec.A + dir * len) * rec.Cf.Rotation
	end
end

local function finishLay(rec: Rec)
	local P = StructuresConfig.Pipe
	rec.AnimStart = nil
	rec.Body.Size = Vector3.new(rec.Len, P.Diameter, P.Diameter)
	rec.Body.CFrame = rec.Cf
	if rec.JointB then
		rec.JointB.CFrame = CFrame.new(rec.B) * rec.Cf.Rotation
	end
	BuildFx.Dust(rec.B + Vector3.new(0, 0.2, 0), 1, 4)
end

local function watchPipe(model: Instance)
	if not model:IsA("Model") or recs[model] then
		return
	end
	local body = model:WaitForChild("Body", 5)
	if not body or not body:IsA("BasePart") or not model.Parent then
		return
	end
	local ax, az, bx, bz = model:GetAttribute("AX"), model:GetAttribute("AZ"), model:GetAttribute("BX"), model:GetAttribute("BZ")
	if type(ax) ~= "number" or type(az) ~= "number" or type(bx) ~= "number" or type(bz) ~= "number" then
		return
	end
	local cf, len, a, b = StructureModels.PipeFrame(ax, az, bx, bz)
	local jointB = model:FindFirstChild("JointB")
	local rec: Rec = {
		Model = model,
		Body = body,
		JointB = if jointB and jointB:IsA("BasePart") then jointB else nil,
		A = a,
		B = b,
		Mid = (a + b) / 2,
		Cf = cf,
		Len = len,
		Connected = model:GetAttribute("Connected") == true,
		Beam = nil,
		AttA = nil,
		AttB = nil,
		Dir = nil,
		AnimStart = nil,
	}
	recs[model] = rec
	model:GetAttributeChangedSignal("Connected"):Connect(function()
		rec.Connected = model:GetAttribute("Connected") == true
	end)
	if V.Enabled and len > 0.5 and isFresh(model) and cameraDistance(rec.Mid) <= V.FlowDistance * 2 then
		rec.AnimStart = os.clock()
		applyLay(rec, 0)
		AudioController.PlayAt("PipeLay", a)
	end
end

local function ensureBeam(rec: Rec)
	if rec.Beam then
		return
	end
	local P = StructuresConfig.Pipe
	local attA, attB = Instance.new("Attachment"), Instance.new("Attachment")
	attA.Name, attB.Name = "FlowA", "FlowB"
	attA.Position = rec.Cf:PointToObjectSpace(rec.A)
	attB.Position = rec.Cf:PointToObjectSpace(rec.B)
	attA.Parent, attB.Parent = rec.Body, rec.Body
	local beam = Instance.new("Beam")
	beam.Name = "Flow"
	beam.Texture = FLOW_TEXTURE
	beam.TextureMode = Enum.TextureMode.Static
	beam.TextureLength = V.FlowTextureLength
	beam.TextureSpeed = V.FlowSpeed
	beam.Width0, beam.Width1 = V.FlowWidth, V.FlowWidth
	beam.FaceCamera = true
	beam.Segments = 1
	beam.LightEmission = 1
	beam.Color = ColorSequence.new(V.FlowColor)
	beam.Transparency = NumberSequence.new(V.FlowTransparency)
	beam.ZOffset = P.Diameter * 0.5
	beam.Enabled = false
	beam.Attachment0, beam.Attachment1 = attA, attB
	beam.Parent = rec.Body
	rec.Beam, rec.AttA, rec.AttB, rec.Dir = beam, attA, attB, "A"
end

-- Bağlı ve yakın borularda akış çizgisi açık, yön "FlowFrom"a göre.
local function refreshFlow()
	for model, rec in recs do
		if not model.Parent then
			recs[model] = nil
			continue
		end
		local flow = model:GetAttribute("FlowFrom")
		local want = V.Enabled and rec.AnimStart == nil and rec.Connected and (flow == "A" or flow == "B") and cameraDistance(rec.Mid) <= V.FlowDistance
		if want then
			ensureBeam(rec)
			local beam = rec.Beam :: Beam
			if rec.Dir ~= flow then
				rec.Dir = flow
				if flow == "A" then
					beam.Attachment0, beam.Attachment1 = rec.AttA, rec.AttB
				else
					beam.Attachment0, beam.Attachment1 = rec.AttB, rec.AttA
				end
			end
			if not beam.Enabled then
				beam.Enabled = true
			end
		elseif rec.Beam and rec.Beam.Enabled then
			rec.Beam.Enabled = false
		end
	end
end

local function playRemoval(model: Instance)
	local rec = recs[model :: Model]
	recs[model :: Model] = nil
	if not rec or not V.Enabled or os.clock() - startClock < 8 then
		return
	end
	local now = os.clock()
	if now - burstStart > 0.5 then
		burstStart, burstCount = now, 0
	end
	burstCount += 1
	if burstCount > 6 or cameraDistance(rec.Mid) > V.NearDistance then
		return
	end
	local P = StructuresConfig.Pipe
	local ghost = Instance.new("Model")
	ghost.Name = "RemovedPipe"
	StructureModels.SetPipe(ghost, rec.A.X, rec.A.Z, rec.B.X, rec.B.Z, if rec.Connected then P.ConnectedColor else P.DisconnectedColor)
	ghost.PrimaryPart = ghost:FindFirstChild("Body") :: BasePart
	ghost.Parent = workspace
	local base = ghost:GetPivot()
	table.insert(sinks, { Model = ghost, Base = base, Start = now, Duration = V.PipeRemoveTime })
	BuildFx.Dust(rec.Mid + Vector3.new(0, 0.2, 0), math.min(rec.Len / 2, 3), math.clamp(math.floor(rec.Len / 2), 3, 10))
	AudioController.PlayAt("StructureRemove", rec.Mid)
end

local PipeFxController = {}

function PipeFxController:Init()
	pipesFolder = workspace:WaitForChild("Map"):WaitForChild("Pipes")
end

function PipeFxController:Start()
	for _, model in pipesFolder:GetChildren() do
		task.spawn(watchPipe, model)
	end
	pipesFolder.ChildAdded:Connect(function(model)
		task.spawn(watchPipe, model)
	end)
	pipesFolder.ChildRemoved:Connect(playRemoval)

	-- Teşhis: workspace.Map.Pipes'a Profile = true yazılınca kare başına ortalama ms "Prof_Pipe" olarak yayınlanır.
	local profTotal, profFrames = 0, 0
	local sinceFlow = V.FlowInterval
	RunService.Heartbeat:Connect(function(dt)
		local profiling = pipesFolder:GetAttribute("Profile") == true
		local clock0 = if profiling then os.clock() else 0
		sinceFlow += dt
		if sinceFlow >= V.FlowInterval then
			sinceFlow = 0
			refreshFlow()
		end
		local now = os.clock()
		for model, rec in recs do
			local start = rec.AnimStart
			if start then
				if not model.Parent then
					rec.AnimStart = nil
					continue
				end
				local t = math.clamp((now - start) / V.PipeLayTime, 0, 1)
				if t >= 1 then
					finishLay(rec)
				else
					applyLay(rec, t)
				end
			end
		end
		for i = #sinks, 1, -1 do
			local sink = sinks[i]
			local t = math.clamp((now - sink.Start) / sink.Duration, 0, 1)
			if t >= 1 then
				sink.Model:Destroy()
				table.remove(sinks, i)
			else
				sink.Model:PivotTo(sink.Base * CFrame.new(0, -1.2 * t * t, 0))
			end
		end
		if profiling then
			profTotal += os.clock() - clock0
			profFrames += 1
			if profFrames >= 60 then
				pipesFolder:SetAttribute("Prof_Pipe", profTotal / profFrames * 1000)
				profTotal, profFrames = 0, 0
			end
		end
	end)
end

return PipeFxController
