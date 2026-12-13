--!strict
-- CROSSWIRE server entry point: the only server Script.
-- Two-phase startup: every system's init() (wiring, no long loops) runs before any start().

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.CrosswireShared.Net)
Net.init()

-- Touch controls: a fixed thumbstick bottom-left (the BLACKLINE layout puts Sprint above it).
local Players = game:GetService("Players")
local StarterPlayer = game:GetService("StarterPlayer")
StarterPlayer.DevTouchMovementMode = Enum.DevTouchMovementMode.Thumbstick
local function touchMovement(player: Player)
	player.DevTouchMovementMode = Enum.DevTouchMovementMode.Thumbstick
end
Players.PlayerAdded:Connect(touchMovement)
for _, player in Players:GetPlayers() do
	touchMovement(player)
end

-- BLACKLINE reactive environment (destruction, interaction, props); see src/server/Environment.
local Environment = require(script.Environment.Environment)
Environment.init()

local Systems = script.Systems
local ORDER = { "MapSystem", "ArenaSystem", "DataService", "LeaderboardService", "TeamSystem", "SwitchSystem", "CoreSystem", "WeaponSystem", "ReviveSystem", "HealthSystem", "HazardDamageSystem", "OxygenSystem", "StatusSystem", "MeleeAbilitySystem", "GadgetSystem", "VehicleSystem", "LoadoutSystem", "StatsSystem", "BotSystem", "VoteSystem", "PropSystem", "MatchSystem", "RewardSystem", "ShopSystem", "UpgradeSystem", "OwnerPerks", "OutfitSystem", "PurchaseSystem", "ReviveTokenSystem", "ContractSystem", "MasterySystem", "AchievementSystem", "SeasonSystem", "SessionSystem", "DevCommands" }
-- [Bellvine] Monastery greenhouse encounter: after SessionSystem, before DevCommands (which requires it).
table.insert(ORDER, table.find(ORDER, "DevCommands") or #ORDER + 1, "BellvineSystem")
-- [RoofGnawer] Monastery rooftop dragon: after the arena / match / weapon / vehicle systems, before DevCommands.
table.insert(ORDER, table.find(ORDER, "DevCommands") or #ORDER + 1, "RoofGnawerSystem")
-- [Creator] Permissions is dependency-free: before OwnerPerks (and so before SessionSystem / DevCommands).
table.insert(ORDER, table.find(ORDER, "OwnerPerks") or #ORDER + 1, "Permissions")
-- [Creator] CreatorSystem: after Weapon/Status/Bot/Loadout/Reward/Match systems, before DevCommands.
table.insert(ORDER, table.find(ORDER, "DevCommands") or #ORDER + 1, "CreatorSystem")

table.insert(ORDER, "PortWildlifeSystem")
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

Environment.start()
-- Every bullet, pellet, melee or breaching-charge hit that isn't a character lands here.
loaded.WeaponSystem.setEnvironmentHook(function(part: BasePart, damage: number, hitPos: Vector3, normal: Vector3, attacker: Player?)
	Environment.applyDamage(part, damage, hitPos, normal, attacker)
end)

print("[Crosswire] server ready")
