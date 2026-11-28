--!strict
-- CROSSWIRE server entry point: the only server Script.
-- Two-phase startup: every system's init() (wiring, no long loops) runs before any start().

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.CrosswireShared.Net)
Net.init()

local Systems = script.Systems
local ORDER = { "MapSystem", "ArenaSystem", "TeamSystem", "SwitchSystem", "CoreSystem", "WeaponSystem", "GadgetSystem", "BotSystem", "MatchSystem", "DevCommands" }

local loaded: { [string]: any } = {}
for _, name in ORDER do
	local module = Systems:FindFirstChild(name)
	assert(module and module:IsA("ModuleScript"), "[Crosswire] missing system module " .. name)
	loaded[name] = require(module)
end

for _, name in ORDER do
	local system = loaded[name]
	if typeof(system.init) == "function" then
		system.init()
	end
end

for _, name in ORDER do
	local system = loaded[name]
	if typeof(system.start) == "function" then
		task.spawn(system.start)
	end
end

print("[Crosswire] server ready")
