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
	"LoadoutController",
	"VoteController",
	"ScoreboardController",
	"FlowController",
	"OperatorController",
	"CompanionController",
	"DesignShopPromptHelper",
}
-- [Bellvine] Monastery greenhouse trap effects, trapped HUD and rescue ping.
table.insert(ORDER, "BellvineController")
-- [RoofGnawer] Monastery rooftop dragon: wingbeats, landing circle, flame, claim prompt, rider HUD and controls.
table.insert(ORDER, "RoofGnawerController")
-- [Creator] creator mode: fly/HUD/console, goggles, hand combat, creator FX, shop overlay.
table.insert(ORDER, "CreatorController")
table.insert(ORDER, "GogglesController")
table.insert(ORDER, "HandCombatController")
table.insert(ORDER, "CreatorFx")
table.insert(ORDER, "ShopExtras")
-- [Cinematic] companion skill visuals (CompanionSkillFx remote) and the unlock cinematics / HQ vignettes.
table.insert(ORDER, "CompanionSkillFx")
table.insert(ORDER, "CinematicController")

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
