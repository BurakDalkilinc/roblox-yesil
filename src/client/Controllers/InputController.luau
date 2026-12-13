-- InputController: "Pour" aksiyonunu (Input Action System) dinler ve sunucuya dökme isteği yollar.
-- G32: aksiyon basılı tutuldukça her PourTick saniyede bir istek gider, su sabit hızla akar (GameConfig.PourRate).
-- Ne kadar suyun döküleceğine sunucu karar verir (birikmiş dökme hakkı).
-- G35b: nişanlı dökme. Her karede kameranın ortasından (nişangâh) giden ışının zemin düzlemine değdiği nokta
-- hesaplanır (karakter, kaplar, bitkiler ve yapılar ışını kesmez). Nokta karakterden en çok PourReach (yatay)
-- uzakta olabilir; daha uzağa ya da gökyüzüne bakınca bakış yönünde erişim sınırı kullanılır. İstek bu noktayı
-- taşır, bırakınca FireServer(false) gider. Sunucu noktayı yeniden doğrular. Telefon ve gamepad'de de nişangâh
-- ortada olduğu için yol aynıdır.
-- Diğer controller'lar için: InputController.GetAim() -> (Vector3?, zoneDef?) ve InputController.IsPouring()
-- (kendi kabının anında eğilmesi ve akışı için yerel tahmin; başkaları sunucunun Pouring/PourAim'ini okur).
-- Yerde nişan göstergesi yok (kullanıcı kararı, G35b): sadece ortadaki nişangâh.

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local ZonesConfig = require(Shared:WaitForChild("Config"):WaitForChild("ZonesConfig"))

local InputController = {}

local GROUND = GameConfig.ZoneGround
local AIM_Y = GROUND.BaseHeight + GROUND.HeightJitter -- nişan düzlemi: bölge yüzeyinin üstü (sunucuyla aynı)
local BIND_NAME = "G35bAim"

local player = Players.LocalPlayer
local pourRequest: RemoteEvent
local pourAction: InputAction
local held = false
local menuContext: InputContext?
local placementContext: InputContext? -- G19: yerleştirme modu
local loopRunning = false

local aimPoint: Vector3? = nil
local aimDef: any = nil
local pouring = false
local activePrompts = 0 -- ProximityPrompt (deve binme, mağaza vb.) görünürken E tuşu dökme tetiklemez

-- Fare bir arayüz düğmesinin üzerindeyse döküm tetiklenmez (mağaza vb.).
local function isPointerOverUi(): boolean
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return false
	end
	local pos = UserInputService:GetMouseLocation()
	local inset = GuiService:GetGuiInset()
	for _, obj in playerGui:GetGuiObjectsAtPosition(pos.X - inset.X, pos.Y - inset.Y) do
		if obj:IsA("GuiButton") or obj.Active then
			if obj:FindFirstAncestor("PourButton") == nil then
				return true
			end
		end
	end
	return false
end

local function menuOpen(): boolean
	return (menuContext ~= nil and menuContext.Enabled) or (placementContext ~= nil and placementContext.Enabled)
end

local function getRoot(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function hasWater(): boolean
	if player:GetAttribute("HoseOn") == true then
		return true -- G44: hortum sınırsız kaynaktan akar
	end
	local water = player:GetAttribute("Water")
	return type(water) == "number" and math.floor(water) >= 1
end

-- Noktanın bölgesi: sunucudaki ZoneService:GetZoneAt ile aynı tolerans (PourRange), en yakın bölge.
local function zoneAt(point: Vector3): any
	local half = GameConfig.ZoneCellSize / 2
	local best, bestOut = nil, math.huge
	for _, def in ZonesConfig.List do
		local c = ZonesConfig.GetCenter(def)
		local out = math.max(math.abs(point.X - c.X) - half, math.abs(point.Z - c.Z) - half, 0)
		if out <= GameConfig.PourRange and out < bestOut then
			best, bestOut = def, out
		end
	end
	return best
end

-- Kameranın ortasından giden ışının nişan düzlemine değdiği nokta (erişim sınırına kısılmış).
local function computeAim(): Vector3?
	local camera = workspace.CurrentCamera
	local root = getRoot()
	if not camera or not root then
		return nil
	end
	local vp = camera.ViewportSize
	local ray = camera:ViewportPointToRay(vp.X / 2, vp.Y / 2)
	local o, d = ray.Origin, ray.Direction
	local base = root.Position
	local point: Vector3? = nil
	if d.Y < -1e-3 then
		local t = (AIM_Y - o.Y) / d.Y
		if t > 0 then
			local hit = o + d * t
			local off = Vector3.new(hit.X - base.X, 0, hit.Z - base.Z)
			if off.Magnitude <= GameConfig.PourReach then
				point = hit
			end
		end
	end
	if not point then
		local flat = Vector3.new(d.X, 0, d.Z)
		if flat.Magnitude < 1e-3 then
			local look = root.CFrame.LookVector
			flat = Vector3.new(look.X, 0, look.Z)
		end
		flat = if flat.Magnitude > 1e-3 then flat.Unit else Vector3.zAxis
		point = base + flat * GameConfig.PourReach
	end
	local p = point :: Vector3
	return Vector3.new(p.X, AIM_Y, p.Z)
end

-- ===================== Dökme =====================

local function renderStep()
	aimPoint = computeAim()
	aimDef = if aimPoint then zoneAt(aimPoint) else nil
	pouring = held and aimDef ~= nil and hasWater() and not menuOpen()
end

local function pourLoop()
	if loopRunning then
		return
	end
	loopRunning = true
	while held do
		local aim = aimPoint or computeAim()
		if aim then
			pourRequest:FireServer(aim)
		end
		task.wait(GameConfig.PourTick)
	end
	loopRunning = false
	pourRequest:FireServer(false) -- bıraktım: sunucu Pouring'i hemen düşürür
end

local function onPressed()
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) and isPointerOverUi() then
		return
	end
	-- ProximityPrompt görünürken E tuşu (fare basılı değilse) sadece prompt'a gider, su dökmez
	if activePrompts > 0 and UserInputService:IsKeyDown(Enum.KeyCode.E) and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
		return
	end
	held = true
	task.spawn(pourLoop)
end

local function onReleased()
	held = false
end

-- Nişan noktası (zemine oturmuş) ve bölgesi; bölge dışındaysa def nil.
function InputController.GetAim(): (Vector3?, any)
	return aimPoint, aimDef
end

-- Yerel oyuncu şu an döküyor mu (basılı, kapta su var, nişan bir bölgede). Sunucunun Pouring'inden önce gelir.
function InputController.IsPouring(): boolean
	return pouring
end

-- Oyuncu dökme tuşunu hâlâ basılı tutuyor mu (yürürken bölge kenarından geçerken sesin tekrar başlamaması için).
function InputController.IsPourHeld(): boolean
	return held and not menuOpen()
end

local function updatePourButton()
	local playerGui = player:WaitForChild("PlayerGui")
	local gui = playerGui:FindFirstChild("PourButton")
	if gui and gui:IsA("ScreenGui") then
		-- Menü (Menu InputContext) veya yerleştirme modu (Placement) açıkken dokunmatik Pour butonu gizlenir
		local blocked = (menuContext and menuContext.Enabled) or (placementContext and placementContext.Enabled)
		gui.Enabled = UserInputService.PreferredInput == Enum.PreferredInput.Touch and not blocked
	end
end

function InputController:Init()
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	pourRequest = remotes:WaitForChild("PourRequest")
	local contexts = ReplicatedStorage:WaitForChild("InputContexts")
	pourAction = contexts:WaitForChild("Gameplay"):WaitForChild("Pour")
	menuContext = contexts:WaitForChild("Menu") :: InputContext
	placementContext = contexts:WaitForChild("Placement") :: InputContext
end

function InputController:Start()
	pourAction.Pressed:Connect(onPressed)
	pourAction.Released:Connect(onReleased)
	ProximityPromptService.PromptShown:Connect(function()
		activePrompts += 1
	end)
	ProximityPromptService.PromptHidden:Connect(function()
		activePrompts = math.max(0, activePrompts - 1)
	end)

	updatePourButton()
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updatePourButton)

	-- Menü açılınca basılı tutulan dökme bırakılır (Released sink'e takılabilir)
	for _, ctx in { menuContext, placementContext } do
		if ctx then
			ctx:GetPropertyChangedSignal("Enabled"):Connect(function()
				if ctx.Enabled then
					held = false
				end
				updatePourButton()
			end)
		end
	end

	-- Kameradan sonra (birinci şahıs kamerası güncellenmiş olsun), akış ve kap çiziminden önce.
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 2, renderStep)
end

return InputController
