-- UIAnim: HUD için küçük animasyon yardımcıları (tween, sayı sayma, pop).

local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")

local UIAnim = {}

function UIAnim.Tween(obj: Instance, time: number, props: { [string]: any }, style: Enum.EasingStyle?, dir: Enum.EasingDirection?): Tween
	local tw = TweenService:Create(obj, TweenInfo.new(time, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), props)
	tw:Play()
	return tw
end

-- Etiketteki sayıyı `duration` sürede from -> to sayar. Yeni çağrı eskisini iptal eder.
local counters = setmetatable({}, { __mode = "k" })
function UIAnim.CountTo(label: TextLabel, from: number, to: number, duration: number, formatter: (number) -> string)
	local token = {}
	counters[label] = token
	if GuiService.ReducedMotionEnabled or duration <= 0 then
		label.Text = formatter(to)
		return
	end
	local start = os.clock()
	local conn
	conn = RunService.RenderStepped:Connect(function()
		if counters[label] ~= token then
			conn:Disconnect()
			return
		end
		local a = math.clamp((os.clock() - start) / duration, 0, 1)
		label.Text = formatter(from + (to - from) * a)
		if a >= 1 then
			conn:Disconnect()
		end
	end)
end

-- UIScale ile kısa "pop" (büyüyüp yerine oturur; ReducedMotion açıksa atlanır).
function UIAnim.Pop(scale: UIScale, amount: number)
	if GuiService.ReducedMotionEnabled then
		scale.Scale = 1
		return
	end
	scale.Scale = 1 + amount
	UIAnim.Tween(scale, 0.22, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
end

return UIAnim
