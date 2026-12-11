-- Main (lobi, G30): Services klasöründeki tüm servisleri başlatır. Önce tüm Init'ler, sonra tüm Start'lar (alfabetik).

local ServicesFolder = script.Parent:WaitForChild("Services")

local modules = {}
for _, child in ServicesFolder:GetChildren() do
	if child:IsA("ModuleScript") then
		table.insert(modules, child)
	end
end
table.sort(modules, function(a, b)
	return a.Name < b.Name
end)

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
