-- Main: Services klasöründeki tüm servisleri başlatır.
-- Sıra: DataService -> SessionService -> diğerleri (alfabetik). Önce tüm Init'ler, sonra tüm Start'lar.

local ServicesFolder = script.Parent:WaitForChild("Services")

local FIRST = { "DataService", "SessionService" }

local modules = {}
for _, name in FIRST do
	local module = ServicesFolder:FindFirstChild(name)
	if module and module:IsA("ModuleScript") then
		table.insert(modules, module)
	else
		warn("[Main] servis bulunamadı:", name)
	end
end

local others = {}
for _, child in ServicesFolder:GetChildren() do
	if child:IsA("ModuleScript") and not table.find(FIRST, child.Name) then
		table.insert(others, child)
	end
end
table.sort(others, function(a, b)
	return a.Name < b.Name
end)
for _, module in others do
	table.insert(modules, module)
end

local services = {}
for _, module in modules do
	local ok, result = pcall(require, module)
	if ok and type(result) == "table" then
		table.insert(services, { Name = module.Name, Service = result })
	else
		warn("[Main] require hatası:", module.Name, result)
	end
end

local function callAll(method)
	for _, entry in services do
		local fn = entry.Service[method]
		if type(fn) == "function" then
			local ok, err = pcall(fn, entry.Service)
			if not ok then
				warn("[Main]", entry.Name .. ":" .. method, "hatası:", err)
			end
		end
	end
end

callAll("Init")
callAll("Start")
