--!strict
-- Bootstrap: the TIDELIFT server composition root and the only server Script.
-- Builds the map and wires every service in the GAME.md order; owns no game state itself.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local Net = require(Shared:WaitForChild("Net"))

local Broadcaster = require(script.Parent.Broadcaster)
local CraneService = require(script.Parent.CraneService)
local Funnel = require(script.Parent.Funnel)
local GateService = require(script.Parent.GateService)
local MapBuilder = require(script.Parent.MapBuilder)
local PingService = require(script.Parent.PingService)
local PlayerData = require(script.Parent.PlayerData)
local PodService = require(script.Parent.PodService)
local Rewards = require(script.Parent.Rewards)
local RoundService = require(script.Parent.RoundService)
local SafetyService = require(script.Parent.SafetyService)
local TideService = require(script.Parent.TideService)

local remotes = Net.createServer()
local map = MapBuilder.build()
local broadcaster = Broadcaster.new(remotes)

local round = RoundService.new({ remotes = remotes, broadcaster = broadcaster, map = map })
local access = round:getAccess()

-- Milestone 3: saves (session lock, autosave, BindToClose), EquipPaint, then bolts at run end.
local playerData = PlayerData.new({ broadcaster = broadcaster, round = access, remotes = remotes })
local rewards = Rewards.new({ playerData = playerData, broadcaster = broadcaster })

local tide = TideService.new()
local pods = PodService.new({ map = map, broadcaster = broadcaster })
local crane = CraneService.new({
	map = map,
	remotes = remotes,
	broadcaster = broadcaster,
	pods = pods,
	round = access,
})
local gates = GateService.new({ map = map, broadcaster = broadcaster, round = access })
local pings = PingService.new({ map = map, broadcaster = broadcaster, round = access, pods = pods })
local _safety = SafetyService.new({ map = map, tide = tide }) -- runs its own water loop for the server's lifetime

-- attach() also enters the Dock: first layout, pods, crane, posts, gates and tide.
round:attach({
	crane = crane,
	pods = pods,
	pings = pings,
	tide = tide,
	gates = gates,
	playerData = playerData,
	rewards = rewards,
})
-- The funnel only listens to signals; it lives as long as the server.
local _funnel = Funnel.new({ round = round, crane = crane, pods = pods, playerData = playerData })
broadcaster:setBuilder(function()
	return round:buildSnapshot()
end)
broadcaster:markDirty()

print(string.format("[Tidelift] Server ready (map layout v%d, phase Dock)", MapSpec.LayoutVersion))
