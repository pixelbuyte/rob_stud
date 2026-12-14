--!strict
-- CROSSWIRE client entry point: the only LocalScript.
-- Waits for the server's shared folders, then runs the two-phase controller startup.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

ReplicatedStorage:WaitForChild("CrosswireShared")
ReplicatedStorage:WaitForChild("CrosswireNet")
ReplicatedStorage:WaitForChild("CrosswireState")

local Controllers = script:WaitForChild("Controllers")
local ORDER = {
	"InputController",
	"CameraController",
	"EffectsController",
	"HudController",
	"ViewmodelController",
	"WeaponController",
	"CharacterRigController",
	"GadgetController",
	"DroneController",
	"BikeController",
	"DownedController",
	"ReviveTokenController",
	"StatusController",
	"PowerAnimPlayer",
	"PowerCinematics",
	"MeleeAbilityController",
	"ControlsController",
	"SwimController",
	"SwingController",
	"LoadoutController",
	"VoteController",
	"ScoreboardController",
	"FlowController",
	"DesignShopPromptHelper",
}
-- [Bellvine] Monastery greenhouse trap effects, trapped HUD and rescue ping.
table.insert(ORDER, "BellvineController")
-- [RoofGnawer] Monastery rooftop dragon: wingbeats, landing circle, flame, claim prompt, rider HUD and controls.
table.insert(ORDER, "RoofGnawerController")
-- [TrapPlants] trap plant warnings, HELD banner, Cut Roots prompts, Z / touch PLANT and the shop card.
table.insert(ORDER, "TrapPlantController")
-- [Creatures] Ashwater creature warnings, embers, spore cloud, stalk glow, husk slam / weak point / health bar.
table.insert(ORDER, "CreatureFxController")

local loaded: { [string]: any } = {}
for _, name in ORDER do
	local module = Controllers:WaitForChild(name)
	assert(module:IsA("ModuleScript"), "[Crosswire] missing controller " .. name)
	loaded[name] = require(module)
end

for _, name in ORDER do
	local controller = loaded[name]
	if typeof(controller.init) == "function" then
		controller.init()
	end
end

for _, name in ORDER do
	local controller = loaded[name]
	if typeof(controller.start) == "function" then
		task.spawn(controller.start)
	end
end

-- BLACKLINE reactive environment: prompts, debris, per-material impacts (src/client/Environment).
local EnvClient = require(script:WaitForChild("Environment"):WaitForChild("EnvClient"))
EnvClient.init()
task.spawn(EnvClient.start)
