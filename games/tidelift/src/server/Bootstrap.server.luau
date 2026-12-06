--!strict
-- Bootstrap: the TIDELIFT server composition root and the only server Script.
-- Builds the map and wires every service in the GAME.md order; owns no game state itself.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local Net = require(Shared:WaitForChild("Net"))

local Broadcaster = require(script.Parent.Broadcaster)
local CraneService = require(script.Parent.CraneService)
local MapBuilder = require(script.Parent.MapBuilder)
local PingService = require(script.Parent.PingService)
local PodService = require(script.Parent.PodService)
local RoundService = require(script.Parent.RoundService)
local SafetyService = require(script.Parent.SafetyService)

local remotes = Net.createServer()
local map = MapBuilder.build()
local broadcaster = Broadcaster.new(remotes)

local round = RoundService.new({ remotes = remotes, broadcaster = broadcaster, map = map })
local access = round:getAccess()

local pods = PodService.new({ map = map, broadcaster = broadcaster })
local crane = CraneService.new({
	map = map,
	remotes = remotes,
	broadcaster = broadcaster,
	pods = pods,
	round = access,
})
local pings = PingService.new({ map = map, broadcaster = broadcaster, round = access })
local _safety = SafetyService.new({ map = map }) -- runs its own fall loop for the server's lifetime

round:attach({ crane = crane, pods = pods, pings = pings })
broadcaster:setBuilder(function()
	return round:buildSnapshot()
end)
broadcaster:markDirty()

print(string.format("[Tidelift] Server ready (map layout v%d, phase Dock)", MapSpec.LayoutVersion))
