-- HoseController (G44): hortum düğmesi ve girdi + herkesin hortumunun görünüşü (istemci).
-- Girdi: Gameplay/Hose aksiyonu (H, gamepad DPadUp, dokunmatik HoseButton). Hiçbir değer hesaplanmaz: istek sadece
-- "tak" (true) ya da "çıkar" (false) der; kaynağı, uzunluğu ve kopmayı sunucu (WaterService) belirler.
-- Görünüş: HoseOn olan her oyuncu için takılma noktasından (HoseAnchor) eldeki nozula uzanan, yerde yatan ve
-- elde yükselen parçalı bir hortum. Gevşekken yana kıvrılır, uzunluğun sonuna yaklaşınca gerilir ve kızarır.
-- Parçalar çarpışmasız, sorgusuz, Anchored; uzaktakiler seyrek güncellenir, ShowDistance ötesi gizlenir.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local HoseConfig = require(Shared:WaitForChild("Config"):WaitForChild("HoseConfig"))
local HeldItemController = require(script.Parent:WaitForChild("HeldItemController"))
local ActionDock = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ActionDock"))

local V = HoseConfig.Visual
local BIND_NAME = "G44Hose"
local TO_X = CFrame.Angles(0, math.rad(90), 0) -- lookAt'in -Z'sini silindir eksenine (X) çevirir
local RISE_BACK = 1.4 -- stud; hortumun yerden kalktığı nokta elin bu kadar gerisinde
local OVERLAP = 0.15 -- stud; parçalar arasında boşluk görünmesin

local HoseController = {}

local player = Players.LocalPlayer
local hoseRequest: RemoteEvent
local hoseAction: InputAction
local menuContext: InputContext
local placementContext: InputContext
local gui: ScreenGui? = nil
local button: TextButton? = nil
local folder: Folder

type Visual = { Parts: { Part }, Shown: boolean, Frame: number }
local visuals: { [Player]: Visual } = {}
local frame = 0

-- ===================== Düğme ve girdi =====================

local function level(): number
	return HoseConfig.ClampLevel(player:GetAttribute(HoseConfig.AttributeName))
end

local function refreshButton()
	-- Eski yüzen daire düğme kapalı kalır; eylem alt-sol ActionDock'ta görünür.
	if gui then
		gui.Enabled = false
	end
	local blocked = menuContext.Enabled or placementContext.Enabled
	local on = player:GetAttribute("HoseOn") == true
	ActionDock.Update("Hose", {
		Visible = level() >= 1 and not blocked,
		Label = if on then "Drop hose" else "Hose",
		Active = on,
	})
end

local function request()
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if menuContext.Enabled or placementContext.Enabled then
		return
	end
	if level() < 1 then
		hoseRequest:FireServer(true) -- sunucu "Buy a hose" der
		return
	end
	hoseRequest:FireServer(player:GetAttribute("HoseOn") ~= true)
end

-- ===================== Görünüş =====================

local function newSegment(): Part
	local p = Instance.new("Part")
	p.Name = "HoseSegment"
	p.Shape = Enum.PartType.Cylinder
	p.Size = Vector3.new(1, V.Diameter, V.Diameter)
	p.Color = V.Color
	p.Material = Enum.Material.SmoothPlastic
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	return p
end

local function getVisual(owner: Player): Visual
	local v = visuals[owner]
	if not v then
		local parts = {}
		for i = 1, V.Segments + 2 do
			local p = newSegment()
			p.Parent = folder
			parts[i] = p
		end
		v = { Parts = parts, Shown = true, Frame = 0 }
		visuals[owner] = v
	end
	return v
end

local function hide(v: Visual)
	if v.Shown then
		v.Shown = false
		for _, p in v.Parts do
			p.Transparency = 1
		end
	end
end

local function destroyVisual(owner: Player)
	local v = visuals[owner]
	if v then
		for _, p in v.Parts do
			p:Destroy()
		end
		visuals[owner] = nil
	end
end

-- Hortumun eldeki ucu: nozulun arka ucu (görünen modelden), yoksa karakterin sağ eli.
local function handPoint(owner: Player): Vector3?
	local spout = HeldItemController:GetSpout(owner)
	local handle = spout and spout.Parent
	if handle and handle:IsA("BasePart") then
		return (handle.CFrame * CFrame.new(0, 0, 0.95)).Position
	end
	local character = owner.Character
	local hand = character and (character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm"))
	return if hand and hand:IsA("BasePart") then hand.Position else nil
end

local function place(part: Part, a: Vector3, b: Vector3, parts: { BasePart }, cframes: { CFrame })
	local len = (b - a).Magnitude
	local mid = (a + b) / 2
	local size = Vector3.new(len + OVERLAP, V.Diameter, V.Diameter)
	if part.Size ~= size then
		part.Size = size
	end
	table.insert(parts, part)
	table.insert(cframes, if len > 1e-3 then CFrame.lookAt(mid, b) * TO_X else CFrame.new(mid))
end

local function updateVisual(owner: Player, v: Visual, anchor: Vector3, hand: Vector3, length: number, parts: { BasePart }, cframes: { CFrame })
	local gy = V.GroundY
	local a = Vector3.new(anchor.X, gy, anchor.Z)
	local handFlat = Vector3.new(hand.X, gy, hand.Z)
	local toHand = handFlat - a
	local dist = toHand.Magnitude
	local dir = if dist > 1e-3 then toHand / dist else Vector3.xAxis
	local rise = a:Lerp(handFlat, math.max(dist - RISE_BACK, 0) / math.max(dist, 1e-3))
	-- Gevşeklik: kalan uzunluk kadar yana S kıvrımı
	local slack = math.max(length - dist, 0)
	local amp = math.min(slack * V.Wiggle, V.MaxWiggle)
	local side = Vector3.new(-dir.Z, 0, dir.X)
	local n = V.Segments
	local prev = a
	for i = 1, n do
		local t = i / n
		local p = a:Lerp(rise, t) + side * (amp * math.sin(t * math.pi * 2) * (1 - t * 0.3))
		if i == n then
			p = rise
		end
		place(v.Parts[i], prev, p, parts, cframes)
		prev = p
	end
	-- Elde yükselen iki parça (hafif kavis)
	local mid = rise:Lerp(hand, 0.5) - dir * 0.35 + Vector3.yAxis * 0.1
	place(v.Parts[n + 1], rise, mid, parts, cframes)
	place(v.Parts[n + 2], mid, hand, parts, cframes)
	-- Gerginlik rengi
	local ratio = if length > 0 then dist / length else 0
	local k = math.clamp((ratio - V.TautFrom) / math.max(1 - V.TautFrom, 1e-3), 0, 1)
	local color = V.Color:Lerp(V.TautColor, k)
	if not v.Shown or v.Parts[1].Color ~= color then
		for _, p in v.Parts do
			p.Color = color
			p.Transparency = 0
		end
	end
	v.Shown = true
end

local function step()
	frame += 1
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local camPos = camera.CFrame.Position
	local parts: { BasePart } = {}
	local cframes: { CFrame } = {}
	for _, owner in Players:GetPlayers() do
		local anchor = owner:GetAttribute("HoseAnchor")
		if owner:GetAttribute("HoseOn") == true and typeof(anchor) == "Vector3" then
			local v = getVisual(owner)
			local hand = handPoint(owner)
			local stats = HoseConfig.Stats(owner:GetAttribute(HoseConfig.AttributeName))
			if not hand or not stats then
				hide(v)
				continue
			end
			local camDist = math.min((hand - camPos).Magnitude, (anchor - camPos).Magnitude)
			if camDist > V.ShowDistance then
				hide(v)
				continue
			end
			if owner ~= player and camDist > V.FarDistance and v.Shown and frame - v.Frame < V.FarEvery then
				continue
			end
			v.Frame = frame
			updateVisual(owner, v, anchor, hand, stats.Length, parts, cframes)
		elseif visuals[owner] then
			destroyVisual(owner)
		end
	end
	if #parts > 0 then
		workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function HoseController:Init()
	hoseRequest = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("HoseRequest") :: RemoteEvent
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	hoseAction = contexts:WaitForChild("Gameplay"):WaitForChild("Hose") :: InputAction
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext
	local playerGui = player:WaitForChild("PlayerGui")
	gui = playerGui:WaitForChild("HoseButton") :: ScreenGui
	button = (gui :: ScreenGui):WaitForChild("Button") :: TextButton
	folder = Instance.new("Folder")
	folder.Name = "Hoses"
	folder.Parent = workspace
end

function HoseController:Start()
	hoseAction.Pressed:Connect(request)
	ActionDock.Register({
		Id = "Hose",
		Order = 3,
		Label = "Hose",
		KeyDesktop = "H",
		KeyGamepad = "Up",
		Visible = false,
		Active = false,
		OnActivate = request,
	})
	refreshButton()
	player:GetAttributeChangedSignal(HoseConfig.AttributeName):Connect(refreshButton)
	player:GetAttributeChangedSignal("HoseOn"):Connect(refreshButton)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refreshButton)
	menuContext:GetPropertyChangedSignal("Enabled"):Connect(refreshButton)
	placementContext:GetPropertyChangedSignal("Enabled"):Connect(refreshButton)
	Players.PlayerRemoving:Connect(destroyVisual)
	-- Kap/nozul çiziminden sonra (HeldItemController Camera + 2)
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 3, step)
end

return HoseController
