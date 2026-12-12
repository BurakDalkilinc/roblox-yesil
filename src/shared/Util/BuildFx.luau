-- BuildFx (G37): kurulma / kaldırma animasyonları için ortak istemci yardımcıları (toz bulutu, yumuşatma eğrileri).
-- Sadece görünüş. Sunucuda kullanılmaz (parçacık nesnesi istemcide, tek bir paylaşılan yayıcıyla kurulur).

local GameConfig = require(script.Parent.Parent:WaitForChild("Config"):WaitForChild("GameConfig"))

local BuildFx = {}

local dustPart: Part? = nil
local dustEmitter: ParticleEmitter? = nil

local function ensureDust()
	if dustPart and dustPart.Parent and dustEmitter then
		return
	end
	local V = GameConfig.Visuals.Structures
	local part = Instance.new("Part")
	part.Name = "BuildDust"
	part.Anchored = true
	part.CanCollide, part.CanQuery, part.CanTouch, part.CastShadow = false, false, false, false
	part.Transparency = 1
	part.Size = Vector3.new(2, 0.2, 2)
	local e = Instance.new("ParticleEmitter")
	e.Name = "Dust"
	e.Rate = 0
	e.Enabled = false
	e.Texture = "rbxasset://textures/particles/smoke_main.dds"
	e.Color = ColorSequence.new(V.DustColor)
	e.LightEmission = 0
	e.Lifetime = NumberRange.new(0.55, 1)
	e.Speed = NumberRange.new(3, 7)
	e.SpreadAngle = Vector2.new(75, 75)
	e.EmissionDirection = Enum.NormalId.Top
	e.Acceleration = Vector3.new(0, -3, 0)
	e.Drag = 2
	e.RotSpeed = NumberRange.new(-90, 90)
	e.Rotation = NumberRange.new(0, 360)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 3.6) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(0.6, 0.7), NumberSequenceKeypoint.new(1, 1) })
	e.Parent = part
	part.Parent = workspace
	dustPart, dustEmitter = part, e
end

-- (pos) çevresinde, yarıçap kadar geniş bir alandan count tane toz parçacığı çıkarır.
function BuildFx.Dust(pos: Vector3, radius: number, count: number)
	ensureDust()
	local part, emitter = dustPart :: Part, dustEmitter :: ParticleEmitter
	part.Size = Vector3.new(math.max(radius * 2, 0.5), 0.2, math.max(radius * 2, 0.5))
	part.CFrame = CFrame.new(pos)
	emitter:Emit(count)
end

function BuildFx.EaseOutCubic(t: number): number
	return 1 - (1 - t) ^ 3
end

-- Hafif aşan yumuşatma (geliştirmede model biraz büyüyüp oturur)
function BuildFx.EaseOutBack(t: number): number
	local c1, c3 = 1.2, 2.2
	return 1 + c3 * (t - 1) ^ 3 + c1 * (t - 1) ^ 2
end

return BuildFx
