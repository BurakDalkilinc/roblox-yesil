-- WaterGuideController: oyuncunun kabındaki su bitince (< 1) en yakın kullanılabilir su kaynaklarını
-- (Vaha, bağlı Musluk, bağlı Kanal, dolu Su Kulesi) yumuşak nefes alan turkuaz bir parıltıyla işaretler.
-- Yalnızca görsel istemci denetleyicisidir; yeni remote yoktur. Kap dolmaya başlayınca anında kapanır.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local GameConfig = require(Config:WaitForChild("GameConfig"))
local StructuresConfig = require(Config:WaitForChild("StructuresConfig"))

local WCFG = GameConfig.WaterGuide
local TWO_PI = math.pi * 2

type GuideSlot = {
	Highlight: Highlight,
	Ring: Part,
	Beam: Part,
	Light: PointLight,
	Active: boolean,
}

type SourceCandidate = {
	Adornee: Instance?,
	Pos: Vector3,
	RingSize: number,
	Dist: number,
}

local WaterGuideController = {}

local player = Players.LocalPlayer
local fxFolder: Folder
local slots: { GuideSlot } = {}
local oasisModel: Instance? = nil
local structuresFolder: Instance? = nil
local isGuiding = false
local activeCount = 0

local function makePart(name: string, shape: Enum.PartType, size: Vector3, color: Color3, mat: Enum.Material, tr: number): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = shape
	p.Size = size
	p.Color = color
	p.Material = mat
	p.Transparency = tr
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.Parent = fxFolder
	return p
end

local function buildSlots()
	fxFolder = Instance.new("Folder")
	fxFolder.Name = "WaterGuideFx"
	fxFolder.Parent = workspace

	for i = 1, WCFG.MaxSources do
		local hl = Instance.new("Highlight")
		hl.Name = "WaterGuideHL_" .. i
		hl.DepthMode = Enum.HighlightDepthMode.Occluded
		hl.FillColor = WCFG.FillColor
		hl.OutlineColor = WCFG.OutlineColor
		hl.FillTransparency = 0.65
		hl.OutlineTransparency = 0.15
		hl.Enabled = false
		hl.Parent = fxFolder

		local ring = makePart(
			"GuideRing_" .. i,
			Enum.PartType.Cylinder,
			Vector3.new(0.14, 5, 5),
			WCFG.FillColor,
			Enum.Material.Neon,
			1
		)
		local beam = makePart(
			"GuideBeam_" .. i,
			Enum.PartType.Cylinder,
			Vector3.new(WCFG.BeamHeight, 1.35, 1.35),
			WCFG.OutlineColor,
			Enum.Material.Neon,
			1
		)
		local light = Instance.new("PointLight")
		light.Color = WCFG.FillColor
		light.Brightness = 0.75
		light.Range = 14
		light.Shadows = false
		light.Enabled = false
		light.Parent = ring

		table.insert(slots, {
			Highlight = hl,
			Ring = ring,
			Beam = beam,
			Light = light,
			Active = false,
		})
	end
end

local function hideAll()
	activeCount = 0
	for _, s in slots do
		if s.Active then
			s.Active = false
			s.Highlight.Enabled = false
			s.Highlight.Adornee = nil
			s.Ring.Transparency = 1
			s.Beam.Transparency = 1
			s.Light.Enabled = false
		end
	end
end

local function shouldGuide(): boolean
	if not WCFG.Enabled then
		return false
	end
	if player:GetAttribute("DataLoaded") ~= true then
		return false
	end
	if player:GetAttribute("HoseOn") == true then
		return false
	end
	local water = player:GetAttribute("Water")
	local cap = player:GetAttribute("Capacity")
	if type(cap) ~= "number" or cap <= 0 then
		return false
	end
	return (if type(water) == "number" then water else 0) < 1
end

local function getPlayerPos(): Vector3?
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

local function collectNearestSources(pPos: Vector3): { SourceCandidate }
	local list: { SourceCandidate } = {}

	-- 1) Vaha (her zaman geçerli kaynak; ışığı oyuncuya bakan havuz kenarına koy)
	local ox, oz = StructuresConfig.Pipe.OasisX, StructuresConfig.Pipe.OasisZ
	local oasisR = StructuresConfig.Pipe.OasisWaterRadius
	local toPlayer = Vector3.new(pPos.X - ox, 0, pPos.Z - oz)
	local oasisDist = math.max(toPlayer.Magnitude - oasisR, 0)
	local dir = if toPlayer.Magnitude > 0.1 then toPlayer.Unit else Vector3.new(0, 0, 1)
	local edgePos = Vector3.new(ox, 1.05, oz) + dir * math.max(oasisR - 1.2, 1)
	local oasisAdornee: Instance? = nil
	if oasisModel then
		oasisAdornee = oasisModel:FindFirstChild("PoolBed") or oasisModel:FindFirstChild("Water")
	end
	table.insert(list, {
		Adornee = oasisAdornee,
		Pos = edgePos,
		RingSize = 6.5,
		Dist = oasisDist,
	})

	-- 2) Bağlı Kanal, bağlı Musluk ve dolu Su Kulesi
	if structuresFolder then
		for _, model in structuresFolder:GetChildren() do
			if not model:IsA("Model") or not model.PrimaryPart then
				continue
			end
			local kind = model:GetAttribute("Kind")
			local usable = false
			local ringSize = 5.5
			if kind == "Faucet" then
				usable = model:GetAttribute("Working") == true
				ringSize = 4.4
			elseif kind == "Canal" then
				usable = model:GetAttribute("Working") == true
				ringSize = 7.4
			elseif kind == "WaterTower" then
				local tw = model:GetAttribute("Water")
				usable = type(tw) == "number" and tw >= 1
				ringSize = 6.2
			end
			if usable then
				local pos = model.PrimaryPart.Position
				local d = Vector3.new(pPos.X - pos.X, 0, pPos.Z - pos.Z).Magnitude
				local visual = model:FindFirstChild("Visual")
				table.insert(list, {
					Adornee = visual or model,
					Pos = Vector3.new(pos.X, 0.35, pos.Z),
					RingSize = ringSize,
					Dist = d,
				})
			end
		end
	end

	table.sort(list, function(a, b)
		return a.Dist < b.Dist
	end)

	local picked: { SourceCandidate } = {}
	for i = 1, math.min(#list, WCFG.MaxSources) do
		local cand = list[i]
		if i == 1 or cand.Dist <= WCFG.MaxDistance then
			table.insert(picked, cand)
		end
	end
	return picked
end

local function refreshTargets()
	local want = shouldGuide()
	if not want then
		if isGuiding then
			isGuiding = false
			hideAll()
		end
		return
	end
	local pPos = getPlayerPos()
	if not pPos then
		hideAll()
		return
	end

	isGuiding = true
	local targets = collectNearestSources(pPos)
	activeCount = #targets

	for i, s in slots do
		local t = targets[i]
		if t then
			s.Active = true
			if t.Adornee then
				s.Highlight.Adornee = t.Adornee
				s.Highlight.Enabled = true
			else
				s.Highlight.Enabled = false
				s.Highlight.Adornee = nil
			end
			s.Ring.Size = Vector3.new(0.14, t.RingSize, t.RingSize)
			s.Ring.CFrame = CFrame.new(t.Pos) * CFrame.Angles(0, 0, math.rad(90))
			s.Beam.CFrame = CFrame.new(t.Pos + Vector3.new(0, WCFG.BeamHeight * 0.5, 0)) * CFrame.Angles(0, 0, math.rad(90))
			s.Light.Enabled = true
		elseif s.Active then
			s.Active = false
			s.Highlight.Enabled = false
			s.Highlight.Adornee = nil
			s.Ring.Transparency = 1
			s.Beam.Transparency = 1
			s.Light.Enabled = false
		end
	end
end

local function animatePulse(now: number)
	if not isGuiding or activeCount == 0 then
		return
	end
	local wave = 0.5 + 0.5 * math.sin(now * TWO_PI * WCFG.PulseHz)
	for _, s in slots do
		if s.Active then
			s.Highlight.FillTransparency = 0.78 - wave * 0.24 -- 0.54..0.78 arası yumuşak nefes
			s.Highlight.OutlineTransparency = 0.28 - wave * 0.22
			s.Ring.Transparency = 0.52 - wave * 0.24
			s.Beam.Transparency = 0.86 - wave * 0.10
			s.Light.Brightness = 0.45 + wave * 0.45
		end
	end
end

function WaterGuideController:Init()
	buildSlots()
end

function WaterGuideController:Start()
	task.spawn(function()
		local map = workspace:WaitForChild("Map", 30)
		if map then
			oasisModel = map:FindFirstChild("Oasis")
			structuresFolder = map:FindFirstChild("Structures")
			map.ChildAdded:Connect(function(c)
				if c.Name == "Oasis" then
					oasisModel = c
				elseif c.Name == "Structures" then
					structuresFolder = c
				end
			end)
		end
	end)

	for _, attr in { "Water", "Capacity", "HoseOn", "DataLoaded" } do
		player:GetAttributeChangedSignal(attr):Connect(refreshTargets)
	end

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		if isGuiding then
			animatePulse(os.clock())
		end
		acc += dt
		if acc >= WCFG.UpdateInterval then
			acc = 0
			refreshTargets()
		end
	end)
end

return WaterGuideController
