--!strict
-- Match reset (brief ENV 13 / REACTIVE 9): every environment object goes back to its pristine state in place.
--   walls / windows / doors / furniture -> reset state, full durability, collision restored (characters pushed clear)
--   doors closed, switches back to their default, alarms silent, lamps repaired and re-powered
--   props back home and anchored, every client clears its cosmetic debris and impact marks (EnvFx "Reset")
-- In-place restore is safe because every object keeps its own home data (kit reset state, Home attribute) and the
-- services hold no per-match connections: nothing accumulates between matches.

local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared")
local EnvNet = require(Shared:WaitForChild("Environment").EnvNet)
local Signal = require(Shared.Util.Signal)
local DestructionService = require(script.Parent.DestructionService)
local InteractionService = require(script.Parent.InteractionService)
local ElectricalService = require(script.Parent.ElectricalService)
local PhysicsPropService = require(script.Parent.PhysicsPropService)

local EnvironmentResetService = {}
EnvironmentResetService.Reset = Signal.new() -- fired after every reset
local resets = 0

function EnvironmentResetService.resetAll()
	PhysicsPropService.resetAll() -- props first: they may be sitting in a breach that is about to close
	DestructionService.resetAll()
	InteractionService.resetAll()
	ElectricalService.resetAll()
	EnvNet.fx():FireAllClients("Reset", { at = Workspace:GetServerTimeNow() })
	resets += 1
	EnvironmentResetService.Reset:Fire(resets)
end

function EnvironmentResetService.count(): number
	return resets
end

return EnvironmentResetService
