-- WindController (G33): yakındaki bitkilerin rüzgârda hafifçe sallanması. Sadece görsel, sadece istemci.
-- Kameraya Wind.Distance içindeki en yakın Wind.MaxPlants bitki modeli, Wind.Hz sıklığıyla taban noktası etrafında
-- küçük bir açıyla eğilir (BulkMoveTo, tek çağrı). Zemin mesh'ine dokunmaz. Çarpışmalı parçalara (gövde) dokunulmaz.
-- G42: kum fırtınasında (WeatherController.StormLevel) eğim ve hız Weather.Storm.WindAmplitude/WindSpeed'e kayar,
-- kameraya Storm.TuftDistance içindeki en yakın MaxTufts çimen öbeği de (Zone_X/Tufts) aynı tek çağrıda sallanır.
-- Öbeğin konumu ilk görüldüğünde kaydedilir; büyüme tween'i sürerken (konum değişiyorsa) sallanmaya alınmaz.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))

local WeatherController -- G42: fırtına seviyesi (Init'te)

local WindController = {}
WindController.Stats = { Active = 0, UpdateMs = 0 }

type Entry = { Model: Model, Base: Vector3, Parts: { BasePart }, Origins: { CFrame } }

function WindController:Init()
	local ok, mod = pcall(require, script.Parent:WaitForChild("WeatherController"))
	if ok then
		WeatherController = mod
	end
end

function WindController:Start()
	local cfg = GameConfig.Visuals.Wind
	if not cfg.Enabled then
		return
	end
	local plantsRoot = workspace:WaitForChild("Map"):WaitForChild("Plants")
	local active: { Entry } = {}
	local cache: { [Model]: Entry } = {} -- parça listesi bir kez çıkarılır
	local lastScan = -math.huge
	local acc = 0
	local step = 1 / cfg.Hz
	local scanRadius2 = cfg.Distance * cfg.Distance
	local storm = GameConfig.Weather.Storm
	local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	local maxTufts = if isTouch then storm.MaxTuftsTouch else storm.MaxTufts
	local zonesFolder = workspace:WaitForChild("Map"):WaitForChild("Zones")
	-- Öbekler: [parça] = { Origin, Base, Seen } (Seen: konumu ilk görüldüğünden beri sabit mi)
	type Tuft = { Part: BasePart, Origin: CFrame, Base: Vector3, Stable: boolean }
	local tuftCache: { [BasePart]: Tuft } = {}
	local activeTufts: { Tuft } = {}

	local function stormLevel(): number
		return if WeatherController then WeatherController.StormLevel or 0 else 0
	end

	local function restoreTufts(list: { Tuft }, keep: { [Tuft]: boolean }?)
		local parts, cfs = {}, {}
		for _, t in list do
			if (not keep or not keep[t]) and t.Part.Parent then
				table.insert(parts, t.Part)
				table.insert(cfs, t.Origin)
			end
		end
		if #parts > 0 then
			workspace:BulkMoveTo(parts, cfs, Enum.BulkMoveMode.FireCFrameChanged)
		end
	end

	local function rescanTufts(camPos: Vector3)
		local r = storm.TuftDistance
		local reach = GameConfig.ZoneCellSize / 2 * 1.42 + r
		local found: { { T: Tuft, D: number } } = {}
		for _, zone in zonesFolder:GetChildren() do
			local bounds = zone:FindFirstChild("Bounds")
			local folder = zone:FindFirstChild("Tufts")
			if folder and bounds and bounds:IsA("BasePart") then
				local bp = bounds.Position
				if (Vector3.new(bp.X, 0, bp.Z) - Vector3.new(camPos.X, 0, camPos.Z)).Magnitude <= reach then
					for _, part in folder:GetChildren() do
						if part:IsA("BasePart") then
							local cf = part.CFrame
							local dx, dz = cf.X - camPos.X, cf.Z - camPos.Z
							local d2 = dx * dx + dz * dz
							if d2 <= r * r then
								local t = tuftCache[part]
								if not t then
									t = { Part = part, Origin = cf, Base = Vector3.new(cf.X, cf.Y - part.Size.Y / 2, cf.Z), Stable = false }
									tuftCache[part] = t
								elseif not t.Stable then
									-- büyüme bitti mi: konum son taramadan beri aynıysa sallanmaya alınır
									if cf == t.Origin then
										t.Stable = true
									else
										t.Origin = cf
										t.Base = Vector3.new(cf.X, cf.Y - part.Size.Y / 2, cf.Z)
									end
								end
								if t.Stable then
									table.insert(found, { T = t, D = d2 })
								end
							end
						end
					end
				end
			end
		end
		table.sort(found, function(a, b)
			return a.D < b.D
		end)
		local keep: { [Tuft]: boolean } = {}
		local nextActive: { Tuft } = {}
		for k = 1, math.min(#found, maxTufts) do
			table.insert(nextActive, found[k].T)
			keep[found[k].T] = true
		end
		restoreTufts(activeTufts, keep)
		activeTufts = nextActive
		for part in tuftCache do
			if not part.Parent then
				tuftCache[part] = nil
			end
		end
	end

	local function entryFor(model: Model, pos: Vector3): Entry?
		local e = cache[model]
		if e then
			return e
		end
		local parts, origins = {}, {}
		for _, d in model:GetChildren() do
			if d:IsA("BasePart") and not d.CanCollide then
				table.insert(parts, d)
				table.insert(origins, d.CFrame)
			end
		end
		if #parts == 0 then
			return nil
		end
		e = { Model = model, Base = pos, Parts = parts, Origins = origins }
		cache[model] = e
		return e
	end

	local function restore(e: Entry)
		if e.Model.Parent then
			workspace:BulkMoveTo(e.Parts, e.Origins, Enum.BulkMoveMode.FireCFrameChanged)
		end
	end

	local function rescan(camPos: Vector3)
		local found: { { E: Entry, D: number } } = {}
		for _, folder in plantsRoot:GetChildren() do
			for _, model in folder:GetChildren() do
				local pos = model:GetAttribute("PlantPos")
				if typeof(pos) == "Vector3" and model:IsA("Model") and not model:GetAttribute("Growing") then
					local dx, dz = pos.X - camPos.X, pos.Z - camPos.Z
					local d2 = dx * dx + dz * dz
					if d2 <= scanRadius2 then
						local e = entryFor(model, pos)
						if e then
							table.insert(found, { E = e, D = d2 })
						end
					end
				end
			end
		end
		table.sort(found, function(a, b)
			return a.D < b.D
		end)
		local keep: { [Entry]: boolean } = {}
		local nextActive: { Entry } = {}
		for k = 1, math.min(#found, cfg.MaxPlants) do
			table.insert(nextActive, found[k].E)
			keep[found[k].E] = true
		end
		-- listeden çıkanlar eski duruşa döner
		for _, e in active do
			if not keep[e] then
				restore(e)
			end
		end
		active = nextActive
		-- silinmiş modelleri önbellekten at
		for model in cache do
			if not model.Parent then
				cache[model] = nil
			end
		end
	end

	local stormTime = 0 -- fırtına hızında ilerleyen faz (hız değişince sıçrama olmasın)
	local lastT = os.clock()
	local function update(t: number)
		local list, cfs = {}, {}
		local s = stormLevel()
		local amp = cfg.Amplitude + (storm.WindAmplitude - cfg.Amplitude) * s
		local speed = cfg.Speed + (storm.WindSpeed - cfg.Speed) * s
		local wl = cfg.Wavelength
		stormTime += (t - lastT) * speed
		lastT = t
		t = stormTime
		speed = 1
		for _, e in active do
			if e.Model.Parent and not e.Model:GetAttribute("Growing") then
				local b = e.Base
				local phase = t * speed + (b.X + b.Z * 0.6) / wl * math.pi * 2
				local ax = math.sin(phase) * amp
				local az = math.sin(phase * 0.8 + 1.7) * amp * 0.7
				local pivot = CFrame.new(b) * CFrame.Angles(ax, 0, az) * CFrame.new(-b)
				for k, part in e.Parts do
					if part.Parent then
						table.insert(list, part)
						table.insert(cfs, pivot * e.Origins[k])
					end
				end
			end
		end
		-- G42: fırtınada yakın öbekler (rüzgâr yönünde daha çok eğilir)
		if s > 0.02 then
			local tamp = amp * 1.3 * s
			for _, tf in activeTufts do
				if tf.Part.Parent then
					local b = tf.Base
					local phase = t * speed * 1.4 + (b.X + b.Z * 0.6) / wl * math.pi * 2
					local ax = (0.5 + math.sin(phase) * 0.5) * tamp
					local az = math.sin(phase * 1.3 + 0.6) * tamp * 0.5
					local pivot = CFrame.new(b) * CFrame.Angles(az, 0, -ax) * CFrame.new(-b)
					table.insert(list, tf.Part)
					table.insert(cfs, pivot * tf.Origin)
				end
			end
		end
		if #list > 0 then
			workspace:BulkMoveTo(list, cfs, Enum.BulkMoveMode.FireCFrameChanged)
		end
	end

	RunService.Heartbeat:Connect(function(dt)
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		acc += dt
		if acc < step then
			return
		end
		acc = 0
		local now = os.clock()
		if now - lastScan >= cfg.RescanInterval then
			lastScan = now
			rescan(cam.CFrame.Position)
			if stormLevel() > 0.02 then
				rescanTufts(cam.CFrame.Position)
			elseif #activeTufts > 0 then
				restoreTufts(activeTufts, nil) -- fırtına bitti: öbekler eski duruşuna
				activeTufts = {}
			end
		end
		local t0 = os.clock()
		update(now)
		WindController.Stats.Active = #active
		WindController.Stats.UpdateMs = (os.clock() - t0) * 1000
		-- Teşhis: workspace'e "WindProfile" = true yazılınca ölçüm attribute olarak yayınlanır.
		if workspace:GetAttribute("WindProfile") == true then
			workspace:SetAttribute("WindActive", #active)
			workspace:SetAttribute("WindMs", WindController.Stats.UpdateMs)
		end
	end)
end

return WindController
