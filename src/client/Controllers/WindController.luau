-- WindController (G33): yakındaki bitkilerin rüzgârda hafifçe sallanması. Sadece görsel, sadece istemci.
-- Kameraya Wind.Distance içindeki en yakın Wind.MaxPlants bitki modeli, Wind.Hz sıklığıyla taban noktası etrafında
-- küçük bir açıyla eğilir (BulkMoveTo, tek çağrı). Zemin mesh'ine dokunmaz. Çarpışmalı parçalara (gövde) dokunulmaz.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))

local WindController = {}
WindController.Stats = { Active = 0, UpdateMs = 0 }

type Entry = { Model: Model, Base: Vector3, Parts: { BasePart }, Origins: { CFrame } }

function WindController:Init() end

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

	local function update(t: number)
		local list, cfs = {}, {}
		local amp, speed, wl = cfg.Amplitude, cfg.Speed, cfg.Wavelength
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
