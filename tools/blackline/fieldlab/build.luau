--!strict
local fs = require("@lune/fs")
local rb = require("@lune/roblox")
local luau = require("@lune/luau")
local path = assert(require("@lune/process").args[1])
assert(not fs.isFile(path), "Choose a fresh preview path")
local function source(name)
	return fs.readFile("tools/blackline/fieldlab/" .. name .. ".luau")
end
local function load(name)
	return luau.load(source(name), { environment = rb, injectGlobals = true })()
end
local function make(parent, class, name, code)
	local obj = rb.Instance.new(class)
	obj.Name = name
	if code then
		luau.compile(code)
		obj.Source = code
	end
	obj.Parent = parent
	return obj
end
local game = rb.Instance.new("DataModel")
local world = game:GetService("Workspace")
local shared = make(game:GetService("ReplicatedStorage"), "Folder", "CrosswireShared")
for _, k in { "Config", "Art", "Geometry" } do
	make(shared, "ModuleScript", k, source(k))
end
local net = fs.readFile("src/shared/Net.luau")
net = net:gsub("export type EventName =", 'export type EventName =\n | "FieldLab"')
net = net:gsub("local EVENTS: { EventName } = {", 'local EVENTS: { EventName } = {\n "FieldLab",')
make(shared, "ModuleScript", "Net", net)
local C = load("Config")
local g = load("Scene").build(world, C)
for mode = 1, 3 do
	for i = 1, C.maxIndex(mode) do
		local n = 0
		for x = 1, 6 do
			for y = 1, 4 do
				if C.intersects(mode, i, x, y) then
					n += 1
				end
			end
		end
		assert(n == ({ 6, 4, 8 })[mode], tostring(n))
	end
end
local spawn = make(world, "SpawnLocation", "Spawn")
spawn.CFrame = rb.CFrame.new(0, 0.15, 41)
spawn.Anchored = true
spawn.Neutral = true
spawn.Duration = 0
spawn.Size = rb.Vector3.new(9, 0.3, 8)
spawn.Color = C.Dark
local lighting = game:GetService("Lighting")
lighting.ClockTime = 14
lighting.Brightness = 2
lighting.Ambient = rb.Color3.fromRGB(124, 133, 151)
local starter = game:GetService("StarterPlayer")
starter.CameraMinZoomDistance = 0.5
starter.CameraMaxZoomDistance = 20
local function boot(parent, class, name)
	local entry = make(
		parent,
		class,
		"Blackline" .. name,
		"--!strict\nlocal app=require(script." .. name .. ")\napp.init()\napp.start()"
	)
	make(entry, "ModuleScript", name, source(name))
end
boot(game:GetService("ServerScriptService"), "Script", "Server")
boot(make(starter, "StarterPlayerScripts", "StarterPlayerScripts"), "LocalScript", "Client")
local data = rb.serializePlace(game)
local test = rb.deserializePlace(data)
assert(#test:GetService("Workspace").FieldLab.Panels:GetChildren() == 24)
assert(test:GetService("Workspace").Spawn.CFrame.Position.Z == 41)
assert(test:GetService("Workspace").FieldLab.Panels.Panel_1_1.CFrame.Position == C.center(1, 1))
fs.writeFile(path, data)
print("12 projection checks passed, 24 panels verified", path, #data)
