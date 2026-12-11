-- WaterFxController (G29): su görselleri (istemci, sadece görsel taklit; oyun kuralına dokunmaz, yeni remote yok).
--  1) Dökerken akan su: HeldItemController.OnPour gelince kabın ağzından (Spout) yere kavis çizen Beam + damla
--     parçacıkları. Büyüklük kap kapasitesine göre ölçeklenir. Akış, eğilme süresi kadar sürer, art arda dökümde
--     kesilmeden uzar. Ağzı kameraya 150 studdan uzak oyuncuların akışı çizilmez.
--  2) Canlı vaha: Oasis/Water yerine ayrı, küçük bir EditableMesh yüzey (24x24 hücre). Seyrek güncellenir (12 Hz) ve
--     sadece kamera yakınken. Zeminin ortak mesh'ine dokunulmaz (G18b). Suya girince / suda yürürken halka dalga.
-- Ayarlar GameConfig.WaterFx. workspace.WaterFx'e "Profile" = true yazılınca Prof_* attribute'ları (sn/sn) yayınlanır.

local AssetService = game:GetService("AssetService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ContainersConfig = require(Shared:WaitForChild("Config"):WaitForChild("ContainersConfig"))
local WaterArc = require(Shared:WaitForChild("Util"):WaitForChild("WaterArc"))
local HeldItemController = require(script.Parent:WaitForChild("HeldItemController"))

local CFG = GameConfig.WaterFx
local PCFG = CFG.Pour
local OCFG = CFG.Oasis
local HELD = GameConfig.HeldItem
local BIND_NAME = "G29WaterFx"
local DROP_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"

local WaterFxController = {}

local player = Players.LocalPlayer
local fxFolder: Folder
local Prof = { Pour = 0, Oasis = 0 }
local profClock = 0

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function newHolder(name: string): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = Vector3.one * 0.2
	p.Transparency = 1
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Parent = fxFolder
	return p
end

-- ===================== 1) Dökerken akan su =====================

type Stream = {
	Drops: Part,
	Land: Part,
	A0: Attachment,
	A1: Attachment,
	Beam: Beam,
	DropEm: ParticleEmitter,
	ImpactEm: ParticleEmitter,
	Start: number,
	End: number,
	LastPour: number,
	Scale: number, -- 0..1 (kapasite)
	Landing: Vector3,
	NextImpact: number,
	Shown: boolean,
}

local streams: { [Instance]: Stream } = {}

local function capacityScale(containerId: any): number
	local c = type(containerId) == "string" and ContainersConfig.ById[containerId]
	local cap = if c then c.Capacity else 1
	return math.clamp((math.sqrt(cap) - 1) / 5, 0, 1)
end

local function createStream(): Stream
	local drops = newHolder("PourSpout")
	local land = newHolder("PourLand")
	local a0 = Instance.new("Attachment")
	a0.Parent = drops
	local a1 = Instance.new("Attachment")
	a1.Parent = land

	local beam = Instance.new("Beam")
	beam.Attachment0, beam.Attachment1 = a0, a1
	beam.FaceCamera = true
	beam.Segments = 14
	beam.Color = ColorSequence.new(PCFG.Color)
	beam.LightEmission = 0.25
	beam.Transparency = NumberSequence.new(PCFG.BeamTransparency)
	beam.Enabled = false
	beam.Parent = drops

	local dropEm = Instance.new("ParticleEmitter")
	dropEm.Texture = DROP_TEXTURE
	dropEm.Color = ColorSequence.new(PCFG.Color)
	dropEm.LightEmission = 0.2
	dropEm.EmissionDirection = Enum.NormalId.Front
	dropEm.Acceleration = Vector3.new(0, -PCFG.Gravity, 0)
	dropEm.SpreadAngle = Vector2.new(3, 3)
	dropEm.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 0.8) })
	dropEm.Rate = 0
	dropEm.Enabled = false
	dropEm.Parent = drops

	local impactEm = Instance.new("ParticleEmitter")
	impactEm.Texture = DROP_TEXTURE
	impactEm.Color = ColorSequence.new(PCFG.Color)
	impactEm.LightEmission = 0.25
	impactEm.EmissionDirection = Enum.NormalId.Top
	impactEm.Acceleration = Vector3.new(0, -45, 0)
	impactEm.SpreadAngle = Vector2.new(40, 40)
	impactEm.Lifetime = NumberRange.new(0.3, 0.5)
	impactEm.Speed = NumberRange.new(5, 11)
	impactEm.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) })
	impactEm.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	impactEm.Rate = 0
	impactEm.Enabled = false
	impactEm.Parent = land

	return {
		Drops = drops,
		Land = land,
		A0 = a0,
		A1 = a1,
		Beam = beam,
		DropEm = dropEm,
		ImpactEm = impactEm,
		Start = 0,
		End = 0,
		LastPour = -math.huge,
		Scale = 0,
		Landing = Vector3.zero,
		NextImpact = 0,
		Shown = false,
	}
end

local function destroyStream(owner: Instance)
	local s = streams[owner]
	if s then
		s.Drops:Destroy()
		s.Land:Destroy()
		streams[owner] = nil
	end
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = false

-- Düşeceği yer: karakterin önünde (kapasiteyle uzar), zemine ışınla. Dönüş: hedef (XZ), zemin yüksekliği.
local function landingPoint(owner: Instance, s: any, camera: Camera, rayParams: RaycastParams, root: BasePart, character: Instance, p0: Vector3): (Vector3, number)
	local look = if owner == player then camera.CFrame.LookVector else root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = if flat.Magnitude > 0.01 then flat.Unit else Vector3.zAxis
	local dist = lerp(PCFG.LandingMin, PCFG.LandingMax, s.Scale)
	local target = root.Position + flat * dist
	rayParams.FilterDescendantsInstances = { fxFolder, character, workspace:FindFirstChild("HeldItems"), workspace:FindFirstChild("ClientFx") }
	local hit = workspace:Raycast(target + Vector3.new(0, PCFG.RayHeight, 0), Vector3.new(0, -PCFG.RayHeight * 3, 0), rayParams)
	local groundY = if hit then hit.Position.Y + 0.05 else root.Position.Y - 3
	groundY = math.min(groundY, p0.Y - 0.6)
	return target, groundY
end

local function onPour(owner: Instance, _spout: Attachment, tiltTime: number, _amount: number)
	local camera = workspace.CurrentCamera
	local spout = HeldItemController:GetSpout(owner)
	if not camera or not spout then
		return
	end
	if (spout.WorldPosition - camera.CFrame.Position).Magnitude > PCFG.ShowDistance then
		return
	end
	local s = streams[owner]
	if not s then
		local count = 0
		for _ in streams do
			count += 1
		end
		if count >= PCFG.MaxStreams then
			return
		end
		s = createStream()
		streams[owner] = s
	end
	local now = os.clock()
	local flowEnd = now + tiltTime * PCFG.FlowFraction
	if now > s.End then
		s.Start = now + PCFG.StartDelay
	end
	s.End = math.max(s.End, flowEnd)
	s.LastPour = now
	s.Scale = capacityScale(owner:GetAttribute("Container"))
	-- G12 sıçraması aynı karede akışın değdiği yeri okuyabilsin diye düşme noktası hemen hesaplanır
	local character = if owner:IsA("Player") then owner.Character else owner
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if character and root and root:IsA("BasePart") then
		local target, groundY = landingPoint(owner, s, camera, rayParams, root, character, spout.WorldPosition)
		s.Landing = Vector3.new(target.X, groundY, target.Z)
	end
end

local function setShown(s: Stream, on: boolean)
	if s.Shown ~= on then
		s.Shown = on
		s.Beam.Enabled = on
		s.DropEm.Enabled = on
		s.ImpactEm.Enabled = on
		if not on then
			s.DropEm.Rate = 0
		end
	end
end

local function stepStream(owner: Instance, s: Stream, now: number, camera: Camera, rayParams: RaycastParams)
	local flow = 0
	if now >= s.Start and now <= s.End + PCFG.FadeOut then
		flow = math.min((now - s.Start) / PCFG.FadeIn, 1)
		if now > s.End then
			flow = math.min(flow, 1 - (now - s.End) / PCFG.FadeOut)
		end
	end
	if flow <= 0 then
		setShown(s, false)
		return flow
	end
	local spout = HeldItemController:GetSpout(owner)
	local character = if owner:IsA("Player") then owner.Character else owner
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not spout or not root or not root:IsA("BasePart") then
		setShown(s, false)
		return 0
	end
	local p0 = spout.WorldPosition
	if (p0 - camera.CFrame.Position).Magnitude > PCFG.ShowDistance then
		setShown(s, false)
		return 0
	end

	local target, groundY = landingPoint(owner, s, camera, rayParams, root, character, p0)
	local g = PCFG.Gravity
	local h = p0.Y - groundY
	local T = math.max(math.sqrt(2 * h / g), 0.12)
	local toTarget = Vector3.new(target.X - p0.X, 0, target.Z - p0.Z)
	local v0 = toTarget / T
	local p1, cf0, cf1, c0, c1 = WaterArc.Solve(p0, v0, g, T)
	s.Landing = Vector3.new(p1.X, groundY, p1.Z)

	s.A0.WorldCFrame = cf0
	s.A1.WorldCFrame = cf1
	s.Beam.CurveSize0, s.Beam.CurveSize1 = c0, c1
	local width = lerp(PCFG.BeamWidthMin, PCFG.BeamWidthMax, s.Scale) * flow
	s.Beam.Width0, s.Beam.Width1 = width, width * 0.8

	s.Drops.CFrame = if v0.Magnitude > 0.01 then CFrame.lookAt(p0, p0 + v0) else CFrame.new(p0)
	s.Land.CFrame = CFrame.new(s.Landing)
	local de = s.DropEm
	de.Speed = NumberRange.new(v0.Magnitude * 0.97, v0.Magnitude * 1.03)
	de.Lifetime = NumberRange.new(T * 0.92, T)
	local dsize = lerp(PCFG.DropSizeMin, PCFG.DropSizeMax, s.Scale)
	de.Size = NumberSequence.new(dsize, dsize * 0.6)
	de.Rate = lerp(PCFG.DropRateMin, PCFG.DropRateMax, s.Scale) * flow
	local spread = lerp(2, 5, s.Scale)
	de.SpreadAngle = Vector2.new(spread, spread)

	setShown(s, true)
	if now >= s.NextImpact then
		s.NextImpact = now + PCFG.ImpactInterval
		s.ImpactEm:Emit(math.floor(lerp(PCFG.ImpactMin, PCFG.ImpactMax, s.Scale) * flow + 0.5))
	end
	return flow
end

-- G12 sıçraması için: yakında yeni bir akış değdiyse onun yeri (akış ve sıçrama aynı noktada görünsün).
function WaterFxController.GetImpact(point: Vector3): Vector3?
	local now = os.clock()
	local best, bestDist = nil, PCFG.SnapRadius
	for _, s in streams do
		if now - s.LastPour <= PCFG.SnapWindow then
			local d = (s.Landing - point).Magnitude
			if d <= bestDist then
				best, bestDist = s.Landing, d
			end
		end
	end
	return best
end

-- ===================== 2) Canlı vaha =====================

type Ripple = { X: number, Z: number, Born: number, Amp: number }

local oasis = {
	Part = nil :: Part?, -- orijinal Water
	Mesh = nil :: EditableMesh?,
	Surface = nil :: MeshPart?,
	VertexIds = {} :: { number },
	ColorIds = {} :: { number },
	Local = {} :: { { number } }, -- { x, z } yerel köşe konumları
	Ready = false,
	Extent = Vector3.zero,
	Ripples = {} :: { Ripple },
	Splash = nil :: ParticleEmitter?,
	SplashPart = nil :: Part?,
}
local playersInWater: { [Player]: { Inside: boolean, Last: number } } = {}

local function buildOasis()
	local map = workspace:WaitForChild("Map", 30)
	local oasisModel = map and map:WaitForChild("Oasis", 30)
	local water = oasisModel and oasisModel:WaitForChild("Water", 30)
	if not water or not water:IsA("BasePart") then
		return
	end
	local okCreate, em = pcall(function()
		return AssetService:CreateEditableMesh()
	end)
	if not okCreate or not em then
		warn("[WaterFx] vaha mesh'i kurulamadı:", em)
		return
	end
	local mesh = em :: EditableMesh
	local N = OCFG.Grid
	local W = N + 1
	-- Su parçası döndürülmüş olabilir (bu haritada kalınlık X ekseninde): dünya eksenindeki boyutlar alınır
	local cf, size = water.CFrame, water.Size
	local ext = Vector3.new(
		math.abs(cf.RightVector.X) * size.X + math.abs(cf.UpVector.X) * size.Y + math.abs(cf.LookVector.X) * size.Z,
		math.abs(cf.RightVector.Y) * size.X + math.abs(cf.UpVector.Y) * size.Y + math.abs(cf.LookVector.Y) * size.Z,
		math.abs(cf.RightVector.Z) * size.X + math.abs(cf.UpVector.Z) * size.Y + math.abs(cf.LookVector.Z) * size.Z
	)
	local sx, sz = ext.X, ext.Z
	oasis.Extent = ext
	local ok, err = pcall(function()
		local positions, locals, colors, alphas = {}, {}, {}, {}
		for row = 0, N do
			for col = 0, N do
				local x = (col / N - 0.5) * sx
				local z = (row / N - 0.5) * sz
				table.insert(positions, Vector3.new(x, 0, z))
				table.insert(locals, { x, z })
				table.insert(colors, OCFG.BaseColor)
				table.insert(alphas, 1)
			end
		end
		local vids = mesh:BatchAdd(Enum.MeshAttribute.Vertex, positions)
		local faces = {}
		local faceVerts = {}
		for row = 0, N - 1 do
			for col = 0, N - 1 do
				local a = row * W + col + 1
				local b, c = a + W, a + 1
				local d = b + 1
				-- ZoneController ile aynı sıra: üstten bakınca önyüz
				local flip = (row + col) % 2 == 0
				local tris = if flip then { { a, b, d }, { a, d, c } } else { { a, b, c }, { c, b, d } }
				for _, t in tris do
					table.insert(faces, { vids[t[1]], vids[t[2]], vids[t[3]] })
					table.insert(faceVerts, t)
				end
			end
		end
		local fids = mesh:BatchAdd(Enum.MeshAttribute.Face, faces)
		local nids = mesh:BatchAdd(Enum.MeshAttribute.Normal, { Vector3.yAxis })
		local cids = mesh:BatchAdd(Enum.MeshAttribute.Color, colors, alphas)
		local nAttr, cAttr = table.create(#fids), table.create(#fids)
		for f in fids do
			local t = faceVerts[f]
			nAttr[f] = { nids[1], nids[1], nids[1] }
			cAttr[f] = { cids[t[1]], cids[t[2]], cids[t[3]] }
		end
		mesh:BatchSetFaceAttributes(fids, nAttr)
		mesh:BatchSetFaceAttributes(fids, cAttr)
		mesh:RemoveUnused()
		local part = AssetService:CreateMeshPartAsync(Content.fromObject(mesh), {
			CollisionFidelity = Enum.CollisionFidelity.Box,
			RenderFidelity = Enum.RenderFidelity.Precise,
		})
		part.CFrame = CFrame.new(water.Position + Vector3.new(0, ext.Y / 2 + OCFG.Lift, 0))
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.CastShadow = false
		part.Material = Enum.Material.SmoothPlastic
		part.Color = Color3.new(1, 1, 1) -- köşe renkleri parça rengiyle çarpılır
		part.Transparency = OCFG.Transparency
		part.Name = "OasisSurface"
		part.Parent = fxFolder
		oasis.Surface = part
		oasis.VertexIds, oasis.ColorIds, oasis.Local = vids, cids, locals
	end)
	if not ok then
		warn("[WaterFx] vaha mesh hatası:", err)
		mesh:Destroy()
		return
	end
	oasis.Mesh = mesh
	oasis.Part = water
	water.Transparency = 1 -- eski düz yüzey gizlenir (WaterArea ve sunucu etkilenmez, sadece istemci görünümü)
	oasis.Ready = true

	local sp = newHolder("OasisSplash")
	local e = Instance.new("ParticleEmitter")
	e.Texture = DROP_TEXTURE
	e.Color = ColorSequence.new(PCFG.Color)
	e.LightEmission = 0.25
	e.EmissionDirection = Enum.NormalId.Top
	e.Acceleration = Vector3.new(0, -40, 0)
	e.SpreadAngle = Vector2.new(35, 35)
	e.Lifetime = NumberRange.new(0.35, 0.6)
	e.Speed = NumberRange.new(5, 11)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	e.Rate = 0
	e.Parent = sp
	oasis.Splash, oasis.SplashPart = e, sp
end

local function addRipple(worldPos: Vector3, amp: number, splashCount: number)
	local water = oasis.Part
	if not water then
		return
	end
	local rel = worldPos - water.Position
	local list = oasis.Ripples
	if #list >= OCFG.RippleMax then
		table.remove(list, 1)
	end
	table.insert(list, { X = rel.X, Z = rel.Z, Born = os.clock(), Amp = amp })
	if oasis.SplashPart and oasis.Splash then
		oasis.SplashPart.CFrame = CFrame.new(worldPos.X, water.Position.Y + oasis.Extent.Y / 2 + 0.1, worldPos.Z)
		oasis.Splash:Emit(splashCount)
	end
end

local function updateOasisMesh(now: number)
	local mesh = oasis.Mesh :: EditableMesh
	local vids, cids, loc = oasis.VertexIds, oasis.ColorIds, oasis.Local
	local ripples = oasis.Ripples
	for i = #ripples, 1, -1 do
		if now - ripples[i].Born > OCFG.RippleLife then
			table.remove(ripples, i)
		end
	end
	local A = OCFG.WaveHeight
	local t = now * OCFG.WaveSpeed
	local base, shimmer = OCFG.BaseColor, OCFG.ShimmerColor
	local nRip = #ripples
	local rw = OCFG.RippleWidth
	for i = 1, #vids do
		local x, z = loc[i][1], loc[i][2]
		local h = (math.sin(x * 0.33 + t * 1.3) + 0.8 * math.sin(z * 0.41 - t * 1.1 + 1) + 0.5 * math.sin((x + z) * 0.19 + t * 0.7)) / 2.3
		local bright = h * 0.5 + 0.5
		local height = h * A
		for r = 1, nRip do
			local rp = ripples[r]
			local age = now - rp.Born
			local dx, dz = x - rp.X, z - rp.Z
			local d = math.sqrt(dx * dx + dz * dz)
			local off = (d - age * OCFG.RippleSpeed) / rw
			local e = math.exp(-off * off) * (1 - age / OCFG.RippleLife) * rp.Amp
			height += e * OCFG.RippleHeight * math.cos(off * 2.2)
			bright += e * OCFG.RippleBrighten
		end
		mesh:SetPosition(vids[i], Vector3.new(x, height, z))
		mesh:SetColor(cids[i], base:Lerp(shimmer, math.clamp(bright * OCFG.ShimmerAmount, 0, 1)))
	end
end

local function stepPlayersInWater(now: number)
	local water = oasis.Part
	if not water then
		return
	end
	local halfX, halfZ = oasis.Extent.X / 2 - 1, oasis.Extent.Z / 2 - 1
	local topY = water.Position.Y + oasis.Extent.Y / 2
	for _, p in Players:GetPlayers() do
		local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
		local st = playersInWater[p]
		if not st then
			st = { Inside = false, Last = -math.huge }
			playersInWater[p] = st
		end
		if root and root:IsA("BasePart") then
			local rel = root.Position - water.Position
			local inside = math.abs(rel.X) < halfX and math.abs(rel.Z) < halfZ and root.Position.Y < topY + 4.5
			if inside and not st.Inside then
				addRipple(root.Position, 1, OCFG.EnterSplash)
				st.Last = now
			elseif inside and now - st.Last >= OCFG.RippleInterval then
				local v = root.AssemblyLinearVelocity
				if Vector3.new(v.X, 0, v.Z).Magnitude >= OCFG.RippleMinSpeed then
					addRipple(root.Position, 0.6, OCFG.StepSplash)
					st.Last = now
				end
			end
			st.Inside = inside
		else
			st.Inside = false
		end
	end
end

-- ===================== döngü =====================

local function renderStep(dt: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local t0 = os.clock()
	local now = t0
	for owner, s in streams do
		local alive = owner.Parent ~= nil
		if not alive then
			destroyStream(owner)
		else
			stepStream(owner, s, now, camera, rayParams)
		end
	end
	local t1 = os.clock()
	Prof.Pour += t1 - t0

	if oasis.Ready then
		local water = oasis.Part :: Part
		if (water.Position - camera.CFrame.Position).Magnitude <= OCFG.ActiveDistance then
			WaterFxController._acc = (WaterFxController._acc or 0) + dt
			if WaterFxController._acc >= 1 / OCFG.UpdateHz then
				WaterFxController._acc = 0
				stepPlayersInWater(now)
				updateOasisMesh(now)
				Prof.Oasis += os.clock() - t1
			end
		end
	end

	profClock += dt
	if profClock >= 1 then
		local scale = 1 / profClock
		profClock = 0
		if fxFolder:GetAttribute("Profile") == true then
			fxFolder:SetAttribute("Prof_Pour", Prof.Pour * scale)
			fxFolder:SetAttribute("Prof_Oasis", Prof.Oasis * scale)
		end
		Prof.Pour, Prof.Oasis = 0, 0
	end
end

function WaterFxController:Init()
	fxFolder = Instance.new("Folder")
	fxFolder.Name = "WaterFx"
	fxFolder.Parent = workspace
end

function WaterFxController:Start()
	HeldItemController.OnPour:Connect(onPour)
	Players.PlayerRemoving:Connect(function(p)
		destroyStream(p)
		playersInWater[p] = nil
	end)
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 3, renderStep)
	if OCFG.Enabled then
		task.spawn(buildOasis) -- CreateMeshPartAsync yield eder
	end
end

return WaterFxController
