-- PlacementController (G19): yapı yerleştirme modu (istemci). Mağazadaki "Place" düğmesi Begin(kind) çağırır.
-- Yarı saydam hayalet model + zeminde sulama dairesi önizlemesi (ayrı parça; zemin mesh'ine yazmaz, G18b).
--   Bilgisayar: hayalet fareyi takip eder, tık onaylar, R döndürür, Q (veya Esc menüsü) iptal eder.
--   Telefon ve gamepad: hayalet karakterin önünde durur, oyuncu yürüyerek taşır; Place / Rotate / Cancel
--   düğmeleri (gamepad: R2 / X / B).
-- Girdi: ReplicatedStorage/InputContexts/Placement (Priority 2500, Sink). Mod açıkken Gameplay/Pour kapalıdır.
-- Hayalet geçersiz yerde kırmızıdır; kural StructuresConfig.ValidatePlacement (sunucuyla aynı).
-- Para sunucuda, onayda düşer; iptal ücretsizdir.
--
-- G20 boru modu (BeginPipe): başlangıç (vaha kenarı veya bir boru ucu) oyuncuya en yakın olandan otomatik
-- seçilir; bilgisayarda bir uca tıklamak başlangıcı değiştirir (hayalet geçersizken veya o uca bağlanmıyorken).
-- Hayalet boru başlangıçtan imlece (telefon/gamepad: karakterin önüne) uzanır, MaxSegmentLength'te kesilir.
-- Onaylayınca parçanın ucu sıradaki başlangıç olur (zincir). Done / Cancel modu kapatır. Remove kaldırma
-- moduna geçer: imlece (telefonda karaktere) en yakın kendi borusu seçilir, iki basışla kaldırılır.
-- Mod açıkken yapıların bağlanma halkası (ayak izi + ConnectDistance) zeminde görünür: yeşil bağlı, turuncu değil.
-- Girdi: Placement context'ine Done (Enter / L1 / DoneButton) ve Remove (X / Y / RemoveButton) eklendi.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StructuresConfig = require(Shared:WaitForChild("Config"):WaitForChild("StructuresConfig"))
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local StructureModels = require(Shared:WaitForChild("Util"):WaitForChild("StructureModels"))
local HUDController = require(script.Parent:WaitForChild("HUDController"))
local AudioController = require(script.Parent:WaitForChild("AudioController"))
local UIAnim = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("UIAnim"))
local Format = require(Shared:WaitForChild("Util"):WaitForChild("Format"))

-- UI / görsel sabitler (denge sayısı değildir)
local GHOST_TRANSPARENCY = 0.35
local FRONT_GAP = 4 -- telefonda hayalet karakterin önünde: ayak izi + bu kadar (stud)
local LIST_REFRESH = 0.25 -- sn; mevcut yapı listesinin yenilenme aralığı
local AREA_LIFT = GameConfig.ZoneGround.BaseHeight + GameConfig.ZoneGround.HeightJitter + 0.06

local PIPE_PICK = 3 -- stud; bilgisayarda bir uca tıklama yarıçapı
local REMOVE_PICK = { Mouse = 4, Other = 10 } -- stud; kaldırılacak borunun imlece / karaktere uzaklığı
local REMOVE_CONFIRM_TIME = 3 -- sn
local PIPE_FRONT = 2 -- stud; telefonda hayalet ucu karakterin bu kadar önünde
local RING_COLORS = { Connected = Color3.fromRGB(90, 220, 110), NotConnected = Color3.fromRGB(245, 160, 40) }

local REASON_TEXT = {
	Outside = "Place it on a zone",
	TooFar = "Too far away",
	Overlap = "Too close to another structure",
	Limit = "Limit reached",
	Invalid = "Can't place here",
	NoStart = "Start at the oasis or a pipe end",
	TooShort = "Too short",
	TooLong = "Too long",
	Water = "Can't go through the water",
}
local PIPE_OUTSIDE_TEXT = "Stay inside the desert" 
local REASON_TOAST = { -- sunucu hatası -> HUD toast anahtarı
	Outside = "Outside",
	TooFar = "TooFarPlace",
	Overlap = "Overlap",
	Limit = "Limit",
	NotEnough = "NotEnough",
	ReadOnly = "ReadOnly",
	Busy = "Busy",
	NoStart = "NoStart",
	TooShort = "TooShort",
	TooLong = "TooLong",
	Water = "Water",
	NotOwner = "NotOwner",
}
local HINTS = {
	[Enum.PreferredInput.KeyboardAndMouse] = "Click: Place   |   R: Rotate   |   Q: Cancel",
	[Enum.PreferredInput.Gamepad] = "Move: Walk   |   R2: Place   |   X: Rotate   |   B: Cancel",
	[Enum.PreferredInput.Touch] = "Walk to position, then tap Place",
}
local PIPE_HINTS = {
	[Enum.PreferredInput.KeyboardAndMouse] = "Click: Lay Pipe   |   X: Remove   |   Enter: Done",
	[Enum.PreferredInput.Gamepad] = "R2: Lay Pipe   |   Y: Remove   |   L1: Done",
	[Enum.PreferredInput.Touch] = "Walk to stretch pipe, then tap Place",
}
local REMOVE_HINTS = {
	[Enum.PreferredInput.KeyboardAndMouse] = "Click your pipe twice to remove   |   X: Back",
	[Enum.PreferredInput.Gamepad] = "R2 twice on your pipe to remove   |   Y: Back",
	[Enum.PreferredInput.Touch] = "Walk to your pipe, tap Place twice to remove",
}

local PlacementController = { LastBuildClock = -1e9 }
local beginClock = -1e9 -- G26: mod açıldığı an; dokunmatikte açan dokunuşun bırakılışı ilk düğmeyi tetiklemesin

local player = Players.LocalPlayer
local context: InputContext
local confirmAction: InputAction
local rotateAction: InputAction
local cancelAction: InputAction
local doneAction: InputAction
local removeAction: InputAction
local pourAction: InputAction
local gui: ScreenGui
local info: Frame
local titleLabel: TextLabel
local hintLabel: TextLabel
local reasonLabel: TextLabel
local buttons: Frame
local placeButton: GuiButton
local rotateButton: GuiButton
local doneButton: GuiButton
local removeButton: GuiButton
local pipeLabel: BillboardGui
local structuresFolder: Instance
local pipesFolder: Instance

local active = false
local kind: string? = nil
local yaw = 0
local ghost: Model? = nil
local highlight: Highlight? = nil
local area: BasePart? = nil
local current: { X: number, Z: number, Error: string? } = { X = 0, Z = 0, Error = "Invalid" }
local placed: { StructuresConfig.Placed } = {}
local listAge = math.huge
local pending = false
local renderConn: RBXScriptConnection? = nil

-- Boru modu (G20)
local mode: string? = nil -- "Structure" | "Pipe"
local pipeStart: { X: number, Z: number }? = nil
local startLocked = false
local pipeGhost: Model? = nil
local pipeHighlight: Highlight? = nil
local startMarker: BasePart? = nil
local rings: { [Model]: BasePart } = {}
local ringFolder: Folder? = nil
local pipeEnds: { StructuresConfig.PipeEnd } = {}
local pipeCount = 0
local pipeCurrent = { Error = "Invalid" :: string?, AX = 0, AZ = 0, BX = 0, BZ = 0, Len = 0 }
local removing = false
local removeTarget: Model? = nil
local removeMark: Highlight? = nil
local removeConfirmUntil = 0

function PlacementController:IsActive(): boolean
	return active
end

-- Çöldeki yapılar (Workspace/Map/Structures, Persistent modeller).
local function refreshPlaced()
	table.clear(placed)
	for _, model in structuresFolder:GetChildren() do
		local k = model:GetAttribute("Kind")
		local anchor = model:FindFirstChild("Anchor")
		if type(k) == "string" and anchor and anchor:IsA("BasePart") then
			table.insert(placed, { Kind = k, X = anchor.Position.X, Z = anchor.Position.Z })
		end
	end
	listAge = 0
end

function PlacementController:CountPlaced(kindId: string): number
	if kindId == "Pipe" then
		return #pipesFolder:GetChildren()
	end
	local n = 0
	for _, model in structuresFolder:GetChildren() do
		if model:GetAttribute("Kind") == kindId then
			n += 1
		end
	end
	return n
end

local function isPointerOverButton(): boolean
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return false
	end
	local pos = UserInputService:GetMouseLocation()
	local inset = GuiService:GetGuiInset()
	for _, obj in playerGui:GetGuiObjectsAtPosition(pos.X - inset.X, pos.Y - inset.Y) do
		if obj:IsA("GuiButton") and obj.Visible then
			return true
		end
	end
	return false
end

local function getRoot(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function updateInputUi()
	local preferred = UserInputService.PreferredInput
	local hints = if mode == "Pipe" then (if removing then REMOVE_HINTS else PIPE_HINTS) else HINTS
	hintLabel.Text = hints[preferred] or hints[Enum.PreferredInput.KeyboardAndMouse]
	buttons.Visible = active and (preferred == Enum.PreferredInput.Touch or preferred == Enum.PreferredInput.Gamepad)
	local isPipe = mode == "Pipe"
	rotateButton.Visible = not isPipe
	doneButton.Visible = isPipe
	removeButton.Visible = isPipe
	placeButton.Text = if removing then "Remove" else "Place"
	removeButton.Text = if removing then "Back" else "Remove"
end

-- Hayaletin hedef noktası: farede imlecin zemine (Y = 0) düştüğü yer, diğerlerinde karakterin önü.
local function targetPoint(root: BasePart, def: StructuresConfig.Kind): (number?, number?)
	if UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse then
		local camera = workspace.CurrentCamera
		if not camera then
			return nil
		end
		local mouse = UserInputService:GetMouseLocation()
		local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
		if math.abs(ray.Direction.Y) < 1e-4 then
			return nil
		end
		local t = (StructuresConfig.GroundY - ray.Origin.Y) / ray.Direction.Y
		if t <= 0 then
			return nil
		end
		local hit = ray.Origin + ray.Direction * t
		return hit.X, hit.Z
	end
	local look = root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = if flat.Magnitude > 1e-3 then flat.Unit else Vector3.new(0, 0, -1)
	local p = root.Position + flat * (def.Footprint + FRONT_GAP)
	return p.X, p.Z
end

local function setColor(ok: boolean)
	local color = if ok then StructuresConfig.Visual.ValidColor else StructuresConfig.Visual.InvalidColor
	if highlight then
		highlight.FillColor = color
		highlight.OutlineColor = color
	end
	if area then
		area.Color = if ok then StructuresConfig.Visual.AreaColor else StructuresConfig.Visual.InvalidColor
	end
end

local stepPipe: (number) -> ()

local function step(dt: number)
	if mode == "Pipe" then
		stepPipe(dt)
		return
	end
	if not active or not kind or not ghost then
		return
	end
	local def = StructuresConfig.ById[kind]
	local root = getRoot()
	if not root then
		return
	end
	listAge += dt
	if listAge >= LIST_REFRESH then
		refreshPlaced()
	end
	local x, z = targetPoint(root, def)
	if not x or not z then
		return
	end
	current.X, current.Z = x, z
	current.Error = StructuresConfig.ValidatePlacement(kind, x, z, root.Position, placed)
	ghost:PivotTo(StructuresConfig.BaseCFrame(x, z, yaw))
	if area then
		local stats = StructuresConfig.Stats(kind, 1)
		StructureModels.PlaceAreaDisk(area, x, z, (stats and stats.Radius) or 1, AREA_LIFT)
	end
	setColor(current.Error == nil)
	reasonLabel.Text = if current.Error then (REASON_TEXT[current.Error] or REASON_TEXT.Invalid) else ""
	reasonLabel.Visible = current.Error ~= nil
end

-- Boru modu (G20) ------------------------------------------------------------------

local function refreshPipes()
	table.clear(pipeEnds)
	pipeCount = 0
	for _, model in pipesFolder:GetChildren() do
		local ax, az, bx, bz = model:GetAttribute("AX"), model:GetAttribute("AZ"), model:GetAttribute("BX"), model:GetAttribute("BZ")
		if type(ax) == "number" and type(az) == "number" and type(bx) == "number" and type(bz) == "number" then
			table.insert(pipeEnds, { X = ax, Z = az })
			table.insert(pipeEnds, { X = bx, Z = bz })
			pipeCount += 1
		end
	end
end

-- Yapıların bağlanma halkaları: ayak izi + ConnectDistance, renk Connected'a göre.
local function refreshRings()
	if not ringFolder then
		return
	end
	local seen = {}
	for _, model in structuresFolder:GetChildren() do
		local def = StructuresConfig.ById[model:GetAttribute("Kind") or ""]
		local anchor = model:FindFirstChild("Anchor")
		if model:IsA("Model") and def and anchor and anchor:IsA("BasePart") then
			seen[model] = true
			local radius = def.Footprint + StructuresConfig.Pipe.ConnectDistance
			local ring = rings[model]
			if not ring then
				ring = StructureModels.NewAreaDisk(ringFolder :: Folder, radius)
				ring.Transparency = 0.45
				rings[model] = ring
			end
			StructureModels.PlaceAreaDisk(ring :: BasePart, anchor.Position.X, anchor.Position.Z, radius, AREA_LIFT)
			ring.Color = if model:GetAttribute("Connected") then RING_COLORS.Connected else RING_COLORS.NotConnected
		end
	end
	for model, ring in rings do
		if not seen[model] then
			ring:Destroy()
			rings[model] = nil
		end
	end
end

local function cleanupPipeVisuals()
	if pipeGhost then
		pipeGhost:Destroy()
	end
	if startMarker then
		startMarker:Destroy()
	end
	if ringFolder then
		ringFolder:Destroy()
	end
	if removeMark then
		removeMark:Destroy()
	end
	pipeGhost, pipeHighlight, startMarker, ringFolder, removeMark, removeTarget = nil, nil, nil, nil, nil, nil
	table.clear(rings)
	pipeLabel.Enabled = false
	pipeLabel.Adornee = nil
end

local function groundPoint(): (number?, number?)
	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end
	local mouse = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	if math.abs(ray.Direction.Y) < 1e-4 then
		return nil
	end
	local t = (StructuresConfig.GroundY - ray.Origin.Y) / ray.Direction.Y
	if t <= 0 then
		return nil
	end
	local hit = ray.Origin + ray.Direction * t
	return hit.X, hit.Z
end

local function usesMouse(): boolean
	return UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
end

-- Oyuncuya en yakın vaha kenarı noktası (suyun kenarında).
local function oasisPoint(px: number, pz: number): (number, number)
	local P = StructuresConfig.Pipe
	local dx, dz = px - P.OasisX, pz - P.OasisZ
	local m = math.sqrt(dx * dx + dz * dz)
	if m < 1e-3 then
		dx, dz, m = 0, -1, 1
	end
	return P.OasisX + dx / m * P.OasisWaterRadius, P.OasisZ + dz / m * P.OasisWaterRadius
end

-- Otomatik başlangıç: oyuncuya en yakın boru ucu veya vaha kenarı.
local function autoStart(px: number, pz: number): { X: number, Z: number }
	local ox, oz = oasisPoint(px, pz)
	local best = { X = ox, Z = oz }
	local bestD = (px - ox) ^ 2 + (pz - oz) ^ 2
	for _, e in pipeEnds do
		local d = (px - e.X) ^ 2 + (pz - e.Z) ^ 2
		if d < bestD then
			best, bestD = { X = e.X, Z = e.Z }, d
		end
	end
	return best
end

local function nearestOwnPipe(x: number, z: number, maxDist: number): Model?
	local best, bestD = nil, maxDist * maxDist
	for _, model in pipesFolder:GetChildren() do
		if model:GetAttribute("OwnerUserId") == player.UserId then
			local ax, az, bx, bz = model:GetAttribute("AX"), model:GetAttribute("AZ"), model:GetAttribute("BX"), model:GetAttribute("BZ")
			if type(ax) == "number" and type(az) == "number" and type(bx) == "number" and type(bz) == "number" then
				local dx, dz = bx - ax, bz - az
				local l2 = dx * dx + dz * dz
				local t = if l2 > 0 then math.clamp(((x - ax) * dx + (z - az) * dz) / l2, 0, 1) else 0
				local d = (x - (ax + dx * t)) ^ 2 + (z - (az + dz * t)) ^ 2
				if d < bestD then
					best, bestD = model, d
				end
			end
		end
	end
	return best
end

local function setRemoveTarget(model: Model?)
	if removeTarget == model then
		return
	end
	removeTarget = model
	removeConfirmUntil = 0
	if removeMark then
		removeMark:Destroy()
		removeMark = nil
	end
	if model then
		local h = Instance.new("Highlight")
		h.FillColor = StructuresConfig.Visual.InvalidColor
		h.OutlineColor = StructuresConfig.Visual.InvalidColor
		h.FillTransparency = 0.4
		h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		h.Parent = model
		removeMark = h
	end
end

function stepPipe(dt: number)
	if not active or not pipeGhost then
		return
	end
	local root = getRoot()
	if not root then
		return
	end
	listAge += dt
	if listAge >= LIST_REFRESH then
		listAge = 0
		refreshPipes()
		refreshRings()
	end
	local px, pz = root.Position.X, root.Position.Z
	-- Hedef nokta: imleç veya karakterin önü
	local tx, tz
	if usesMouse() then
		tx, tz = groundPoint()
		if not tx then
			return
		end
	else
		local look = root.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		flat = if flat.Magnitude > 1e-3 then flat.Unit else Vector3.new(0, 0, -1)
		tx, tz = px + flat.X * PIPE_FRONT, pz + flat.Z * PIPE_FRONT
	end

	if removing then
		pipeGhost.Parent = nil
		if startMarker then
			startMarker.Transparency = 1
		end
		pipeLabel.Enabled = false
		local pick = if usesMouse() then REMOVE_PICK.Mouse else REMOVE_PICK.Other
		setRemoveTarget(nearestOwnPipe(tx :: number, tz :: number, pick))
		local confirming = os.clock() < removeConfirmUntil
		reasonLabel.Text = if not removeTarget then "Point at your own pipe" elseif confirming then "Press again to remove" else ""
		reasonLabel.Visible = reasonLabel.Text ~= ""
		return
	end
	pipeGhost.Parent = workspace

	-- Kilitli başlangıç oyuncudan çok uzaklaştıysa otomatik seçime dön (telefonda başka yerden başlamak için)
	if pipeStart and startLocked then
		if (px - pipeStart.X) ^ 2 + (pz - pipeStart.Z) ^ 2 > StructuresConfig.PlaceDistance ^ 2 then
			startLocked = false
		end
	end
	if not startLocked then
		pipeStart = autoStart(px, pz)
	end
	local start = pipeStart :: { X: number, Z: number }
	-- MaxSegmentLength'te kes
	local dx, dz = (tx :: number) - start.X, (tz :: number) - start.Z
	local len = math.sqrt(dx * dx + dz * dz)
	local maxLen = StructuresConfig.Pipe.MaxSegmentLength
	if len > maxLen then
		tx, tz = start.X + dx / len * maxLen, start.Z + dz / len * maxLen
	end
	local err, ax, az, bx, bz, l = StructuresConfig.ResolvePipe(start.X, start.Z, tx, tz, root.Position, pipeEnds, pipeCount)
	pipeCurrent.Error, pipeCurrent.AX, pipeCurrent.AZ, pipeCurrent.BX, pipeCurrent.BZ, pipeCurrent.Len = err, ax, az, bx, bz, l
	local color = if err then StructuresConfig.Visual.InvalidColor else StructuresConfig.Visual.ValidColor
	StructureModels.SetPipe(pipeGhost, ax, az, bx, bz, color)
	if pipeHighlight then
		pipeHighlight.FillColor = color
		pipeHighlight.OutlineColor = color
	end
	if startMarker then
		startMarker.Transparency = 0.3
		startMarker.CFrame = CFrame.new(ax, StructuresConfig.Pipe.Height, az)
	end
	local body = pipeGhost:FindFirstChild("Body")
	pipeLabel.Adornee = body
	pipeLabel.Enabled = body ~= nil and l > 0.5
	;(pipeLabel:FindFirstChild("LengthValue", true) :: TextLabel).Text = tostring(math.floor(l + 0.5))
	;(pipeLabel:FindFirstChild("PriceValue", true) :: TextLabel).Text = Format.Number(StructuresConfig.PipeCost(l))
	local text = if err == "Outside" then PIPE_OUTSIDE_TEXT elseif err then (REASON_TEXT[err] or REASON_TEXT.Invalid) else ""
	reasonLabel.Text = text
	reasonLabel.Visible = text ~= ""
end

local function setRemoving(on: boolean)
	removing = on
	setRemoveTarget(nil)
	updateInputUi()
	stepPipe(0)
end

function PlacementController:BeginPipe()
	if active then
		PlacementController:Cancel()
	end
	active = true
	beginClock = os.clock()
	mode = "Pipe"
	pending = false
	removing = false
	startLocked = false
	pipeStart = nil
	refreshPipes()
	local model = Instance.new("Model")
	model.Name = "PipeGhost"
	StructureModels.SetPipe(model, 0, 0, 0, 1, StructuresConfig.Visual.ValidColor)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Transparency = GHOST_TRANSPARENCY
		end
	end
	local h = Instance.new("Highlight")
	h.FillTransparency = 0.6
	h.OutlineTransparency = 0.2
	h.DepthMode = Enum.HighlightDepthMode.Occluded
	h.Parent = model
	model.Parent = workspace
	pipeGhost, pipeHighlight = model, h
	local marker = Instance.new("Part")
	marker.Name = "PipeStart"
	marker.Shape = Enum.PartType.Ball
	marker.Size = Vector3.one * (StructuresConfig.Pipe.Diameter * 2.2)
	marker.Color = StructuresConfig.Visual.ValidColor
	marker.Material = Enum.Material.Neon
	marker.Anchored, marker.CanCollide, marker.CanTouch, marker.CanQuery, marker.CastShadow = true, false, false, false, false
	marker.Parent = workspace
	startMarker = marker
	local folder = Instance.new("Folder")
	folder.Name = "PipeRings"
	folder.Parent = workspace
	ringFolder = folder
	refreshRings()
	titleLabel.Text = StructuresConfig.Pipe.DisplayName
	info.Visible = true
	context.Enabled = true
	pourAction.Enabled = false
	-- G28: kuşbakışında prompt'lara (mağaza vb.) tıklanıp açılmasın
	ProximityPromptService.Enabled = false
	updateInputUi()
	renderConn = RunService.PreRender:Connect(step)
	step(0)
end

local function invokeAction(request: { [string]: any }): (boolean, any)
	local remote = ReplicatedStorage.Remotes.StructureAction :: RemoteFunction
	PlacementController.LastBuildClock = os.clock() -- G26: "Connected!" toast'u sadece oyuncunun kendi kurmasından sonra
	return pcall(function()
		return remote:InvokeServer(request)
	end)
end

local function onPipeRemoveConfirm()
	local target = removeTarget
	if not target then
		HUDController:Toast("NotOwner")
		return
	end
	if os.clock() >= removeConfirmUntil then
		removeConfirmUntil = os.clock() + REMOVE_CONFIRM_TIME
		stepPipe(0)
		return
	end
	removeConfirmUntil = 0
	pending = true
	local ok, result = invokeAction({ Action = "RemovePipe", Id = target:GetAttribute("Id") })
	pending = false
	if ok and type(result) == "table" and result.Ok == true then
		HUDController:Toast("Removed")
		setRemoveTarget(nil)
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(REASON_TOAST[reason] or "PurchaseFailed")
	end
	listAge = math.huge
end

-- Bilgisayarda tıklanan yerde bir uç (veya vaha) varsa ve hayalet oraya bağlanmıyorsa başlangıç seçilir.
local function tryPickStart(): boolean
	if not usesMouse() then
		return false
	end
	local x, z = groundPoint()
	if not x or not z then
		return false
	end
	local joins = pipeCurrent.Error == nil
	local best, bestD = nil, PIPE_PICK * PIPE_PICK
	for _, e in pipeEnds do
		local d = (x - e.X) ^ 2 + (z - e.Z) ^ 2
		if d < bestD then
			best, bestD = e, d
		end
	end
	if best and not (joins and best.X == pipeCurrent.BX and best.Z == pipeCurrent.BZ) then
		pipeStart, startLocked = { X = best.X, Z = best.Z }, true
		return true
	end
	if not best and not joins and StructuresConfig.IsPipeSource(x, z) then
		local ox, oz = oasisPoint(x, z)
		pipeStart, startLocked = { X = ox, Z = oz }, true
		return true
	end
	return false
end

local function onPipeConfirm()
	if removing then
		onPipeRemoveConfirm()
		return
	end
	stepPipe(0)
	if tryPickStart() then
		stepPipe(0)
		return
	end
	if pipeCurrent.Error then
		HUDController:Toast(REASON_TOAST[pipeCurrent.Error] or "PurchaseFailed")
		return
	end
	local cost = StructuresConfig.PipeCost(pipeCurrent.Len)
	if (player:GetAttribute("Leaves") or 0) < cost then
		HUDController:Toast("NotEnough")
		return
	end
	pending = true
	local ok, result = invokeAction({ Action = "PlacePipe", AX = pipeCurrent.AX, AZ = pipeCurrent.AZ, BX = pipeCurrent.BX, BZ = pipeCurrent.BZ })
	pending = false
	if ok and type(result) == "table" and result.Ok == true then
		-- Zincir: yeni parçanın ucu sıradaki başlangıç
		if active and mode == "Pipe" then
			pipeStart, startLocked = { X = result.BX, Z = result.BZ }, true
		end
		HUDController:Toast("Placed")
		AudioController.Purchase()
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(REASON_TOAST[reason] or "PurchaseFailed")
		if reason == "NotEnough" or reason == "ReadOnly" then
			PlacementController:Cancel()
		end
	end
	listAge = math.huge
end

local function cleanupGhost()
	if ghost then
		ghost:Destroy()
	end
	ghost, highlight, area = nil, nil, nil
end

function PlacementController:Cancel()
	if not active then
		return
	end
	active = false
	kind = nil
	mode = nil
	removing = false
	cleanupGhost()
	cleanupPipeVisuals()
	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
	context.Enabled = false
	pourAction.Enabled = true
	ProximityPromptService.Enabled = true
	info.Visible = false
	buttons.Visible = false
	GuiService.SelectedObject = nil
end

local function buildGhost(kindId: string)
	cleanupGhost()
	local model = Instance.new("Model")
	model.Name = "PlacementGhost"
	StructureModels.Build(kindId, model, CFrame.identity, 1)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Transparency = math.max(d.Transparency, GHOST_TRANSPARENCY)
			d.CastShadow = false
			d.CanQuery = false
		end
	end
	model.WorldPivot = CFrame.identity
	local h = Instance.new("Highlight")
	h.FillTransparency = 0.6
	h.OutlineTransparency = 0.2
	h.DepthMode = Enum.HighlightDepthMode.Occluded
	h.Parent = model
	local stats = StructuresConfig.Stats(kindId, 1)
	if stats and stats.Radius then
		area = StructureModels.NewAreaDisk(model, stats.Radius)
	end
	model.Parent = workspace
	ghost, highlight = model, h
end

function PlacementController:Begin(kindId: string)
	local def = StructuresConfig.ById[kindId]
	if not def then
		return
	end
	if active then
		PlacementController:Cancel()
	end
	active = true
	beginClock = os.clock()
	mode = "Structure"
	kind = kindId
	yaw = 0
	pending = false
	refreshPlaced()
	buildGhost(kindId)
	titleLabel.Text = def.DisplayName
	info.Visible = true
	local infoScale = info:FindFirstChildOfClass("UIScale")
	if not infoScale then
		infoScale = Instance.new("UIScale")
		infoScale.Parent = info
	end
	UIAnim.Pop(infoScale :: UIScale, 0.14)
	AudioController.PlayPanel(true)
	context.Enabled = true
	pourAction.Enabled = false
	-- G28: kuşbakışında prompt'lara (mağaza vb.) tıklanıp açılmasın
	ProximityPromptService.Enabled = false
	updateInputUi()
	renderConn = RunService.PreRender:Connect(step)
	step(0)
end

local function onConfirm()
	if not active or pending then
		return
	end
	if os.clock() - beginClock < GameConfig.PlacementInputGrace then
		return
	end
	if UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse and isPointerOverButton() then
		return
	end
	if mode == "Pipe" then
		onPipeConfirm()
		return
	end
	if not kind then
		return
	end
	step(0)
	if current.Error then
		HUDController:Toast(REASON_TOAST[current.Error] or "PurchaseFailed")
		return
	end
	local def = StructuresConfig.ById[kind]
	local cost = StructuresConfig.Cost(def.Id, 1) or 0
	if (player:GetAttribute("Leaves") or 0) < cost then
		HUDController:Toast("NotEnough")
		return
	end
	pending = true
	local placingKind = kind
	local remote = ReplicatedStorage.Remotes.StructureAction :: RemoteFunction
	PlacementController.LastBuildClock = os.clock()
	local ok, result = pcall(function()
		return remote:InvokeServer({ Action = "Place", Kind = placingKind, X = current.X, Z = current.Z, Yaw = yaw })
	end)
	pending = false
	if ok and type(result) == "table" and result.Ok == true then
		HUDController:Toast("Placed")
		AudioController.Purchase()
		PlacementController:Cancel()
	else
		local reason = if ok and type(result) == "table" then result.Error else nil
		HUDController:Toast(REASON_TOAST[reason] or "PurchaseFailed")
		if reason == "NotEnough" or reason == "ReadOnly" then
			PlacementController:Cancel()
		else
			refreshPlaced()
		end
	end
end

function PlacementController:Init()
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	context = contexts:WaitForChild("Placement") :: InputContext
	confirmAction = context:WaitForChild("Confirm") :: InputAction
	rotateAction = context:WaitForChild("Rotate") :: InputAction
	cancelAction = context:WaitForChild("Cancel") :: InputAction
	doneAction = context:WaitForChild("Done") :: InputAction
	removeAction = context:WaitForChild("Remove") :: InputAction
	pourAction = contexts:WaitForChild("Gameplay"):WaitForChild("Pour") :: InputAction
	gui = player:WaitForChild("PlayerGui"):WaitForChild("Placement") :: ScreenGui
	info = gui:WaitForChild("Info") :: Frame
	titleLabel = info:WaitForChild("Title") :: TextLabel
	hintLabel = info:WaitForChild("Hint") :: TextLabel
	reasonLabel = info:WaitForChild("Reason") :: TextLabel
	buttons = gui:WaitForChild("Buttons") :: Frame
	placeButton = buttons:WaitForChild("PlaceButton") :: GuiButton
	rotateButton = buttons:WaitForChild("RotateButton") :: GuiButton
	doneButton = buttons:WaitForChild("DoneButton") :: GuiButton
	removeButton = buttons:WaitForChild("RemoveButton") :: GuiButton
	-- ScreenGui içindeki BillboardGui çizilmez: etiket PlayerGui'ye taşınır (kendi StyleLink'i var)
	pipeLabel = gui:WaitForChild("PipeLabel") :: BillboardGui
	pipeLabel.Parent = gui.Parent
	structuresFolder = workspace:WaitForChild("Map"):WaitForChild("Structures")
	pipesFolder = workspace:WaitForChild("Map"):WaitForChild("Pipes")
end

function PlacementController:Start()
	context.Enabled = false
	info.Visible = false
	buttons.Visible = false
	confirmAction.Pressed:Connect(function()
		task.spawn(onConfirm)
	end)
	rotateAction.Pressed:Connect(function()
		if active and mode == "Structure" then
			yaw = StructuresConfig.NormalizeYaw(yaw + StructuresConfig.RotateStep)
			step(0)
		end
	end)
	cancelAction.Pressed:Connect(function()
		if active and os.clock() - beginClock < GameConfig.PlacementInputGrace then
			return
		end
		if mode == "Pipe" and removing then
			setRemoving(false)
			return
		end
		PlacementController:Cancel()
	end)
	doneAction.Pressed:Connect(function()
		if mode == "Pipe" then
			PlacementController:Cancel()
		end
	end)
	removeAction.Pressed:Connect(function()
		if active and mode == "Pipe" and not pending then
			setRemoving(not removing)
		end
	end)
	GuiService.MenuOpened:Connect(function()
		PlacementController:Cancel()
	end)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateInputUi)
	player.CharacterRemoving:Connect(function()
		PlacementController:Cancel()
	end)
end

return PlacementController
