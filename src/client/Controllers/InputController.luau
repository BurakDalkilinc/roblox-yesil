-- InputController: "Pour" aksiyonunu (Input Action System) dinler ve sunucuya dökme isteği yollar.
-- Aksiyon basılı tutuldukça her PourCooldown saniyede bir istek gider. Sunucu her şeyi doğrular.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local GameConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("GameConfig"))

-- Sunucudaki bekleme süresine takılmamak için küçük pay (ağ gecikmesi dalgalanması).
local CLIENT_MARGIN = 0.05

local InputController = {}

local player = Players.LocalPlayer
local pourRequest: RemoteEvent
local pourAction: InputAction
local held = false
local menuContext: InputContext?
local placementContext: InputContext? -- G19: yerleştirme modu
local loopRunning = false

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

local function pourLoop()
	if loopRunning then
		return
	end
	loopRunning = true
	while held do
		pourRequest:FireServer()
		task.wait(GameConfig.PourCooldown + CLIENT_MARGIN)
	end
	loopRunning = false
end

local function onPressed()
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) and isPointerOverUi() then
		return
	end
	held = true
	task.spawn(pourLoop)
end

local function onReleased()
	held = false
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

end

return InputController
