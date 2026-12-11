-- ClientMain (lobi, G30): Controllers klasöründeki modülleri başlatır. Önce tüm Init'ler, sonra tüm Start'lar.
if not game:IsLoaded() then
	game.Loaded:Wait()
end

local controllersFolder = script.Parent:WaitForChild("Controllers")

local modules = {}
for _, child in controllersFolder:GetChildren() do
	if child:IsA("ModuleScript") then
		table.insert(modules, child)
	end
end
table.sort(modules, function(a, b)
	return a.Name < b.Name
end)

local controllers = {}
for _, module in modules do
	local ok, result = pcall(require, module)
	if ok and type(result) == "table" then
		table.insert(controllers, { Name = module.Name, Controller = result })
	else
		warn("[ClientMain] require hatası:", module.Name, result)
	end
end

local function callAll(method)
	for _, entry in controllers do
		local fn = entry.Controller[method]
		if type(fn) == "function" then
			local ok, err = pcall(fn, entry.Controller)
			if not ok then
				warn("[ClientMain]", entry.Name .. ":" .. method, "hatası:", err)
			end
		end
	end
end

callAll("Init")
callAll("Start")
