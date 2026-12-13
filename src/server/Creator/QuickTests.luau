--!strict
-- CREATOR MODE quick tests (docs/blackline/CREATOR_MODE.md section 3.6.8): the console's TESTS tab.
-- A handler module loaded by CreatorSystem (never by the server ORDER); it gets `ctx` and never
-- requires CreatorSystem. Every action here is already authorized, rate limited, schema checked and
-- cooldown gated by CreatorSystem before it arrives.
--   QuickReset    respawns the creator (TeamSystem.respawn)
--   QuickHeal     full health and no statuses (Armor is left alone)
--   SpawnDummy    an enemy test dummy in front of the creator (DevCommands.makeDummy), at most
--                 QuickTests.MaxDummies creator dummies alive; marked CreatorSpawned / CreatorOwner so
--                 the reward Gate never counts them and every reset removes them
--   ClearEffects  every handler's clearPlayer(player, "ClearEffects") through ctx.clearEffects
--   Recharge      this creator's melee power and gadget cooldowns, and the creator action cooldowns
-- QuickReset, QuickHeal and Recharge are refused on Public servers (Notices.PublicTestOnly).
-- clearPlayer("ClearEffects") also clears the creator's own statuses; "DisableAll" / "Leaving" remove
-- the creator's dummies; resetWorld removes every creator dummy.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local Gadgets = require(Shared.Weapons.Gadgets)
local TeamUtil = require(Shared.Util.TeamUtil)
local Systems = script.Parent.Parent.Systems
local DevCommands = require(Systems.DevCommands)
local MeleeAbilitySystem = require(Systems.MeleeAbilitySystem)

local QuickTests = {}

local CFG = CreatorConfig.QuickTests
local NOTICES = CreatorConfig.Notices
local DUMMY_NAME = "CreatorDummy"
local DUMMY_LIFT = 1 -- studs above the creator's root height, like /cwdummy
local WALL_CLEARANCE = 3 -- studs kept between a dummy and a wall right in front of the creator
local EPSILON = 1e-3

local ctx: any = nil

-- Creator dummies (alive or not) in MapSystem.dummies, optionally only those `owner` spawned.
local function creatorDummies(owner: Player?): { Model }
	local list: { Model } = {}
	local folder = ctx and ctx.Map.dummies
	if folder == nil then
		return list
	end
	for _, child in folder:GetChildren() do
		if child:IsA("Model") and child:GetAttribute("CreatorSpawned") == true then
			if owner == nil or child:GetAttribute("CreatorOwner") == owner.UserId then
				table.insert(list, child)
			end
		end
	end
	return list
end

local function aliveCount(models: { Model }): number
	local n = 0
	for _, model in models do
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.Health > 0 then
			n += 1
		end
	end
	return n
end

local function destroyAll(models: { Model })
	for _, model in models do
		model:Destroy()
	end
end

-- Where a dummy goes: DummyDistanceStuds ahead of the root, pulled back from a wall in the way.
local function dummyPosition(root: BasePart): Vector3
	local forward = root.CFrame.LookVector
	local flat = Vector3.new(forward.X, 0, forward.Z)
	local direction = if flat.Magnitude > EPSILON then flat.Unit else Vector3.new(0, 0, -1)
	local distance = CFG.DummyDistanceStuds
	local hit = workspace:Raycast(root.Position, direction * distance, ctx.Map.geometryParams())
	if hit then
		distance = math.max(0, (hit.Position - root.Position).Magnitude - WALL_CLEARANCE)
	end
	return root.Position + direction * distance + Vector3.new(0, DUMMY_LIFT, 0)
end

local function quickReset(player: Player): (boolean, string?)
	ctx.Teams.respawn(player)
	return true, nil
end

local function quickHeal(player: Player): (boolean, string?)
	local character, _, humanoid = ctx.creatorBody(player)
	if character == nil or humanoid == nil then
		return false, NOTICES.NotAlive
	end
	humanoid.Health = humanoid.MaxHealth
	ctx.Status.clear(character)
	return true, nil
end

local function spawnDummy(player: Player): (boolean, string?)
	local _, root = ctx.creatorBody(player)
	if root == nil then
		return false, NOTICES.NotAlive
	end
	if aliveCount(creatorDummies(nil)) >= CFG.MaxDummies then
		return false, NOTICES.DummyLimit
	end
	local team = TeamUtil.teamOf(player)
	local enemy = if team then TeamUtil.other(team) else "Amber"
	local dummy: Model = DevCommands.makeDummy(enemy, DUMMY_NAME, dummyPosition(root))
	dummy:SetAttribute("CreatorSpawned", true)
	dummy:SetAttribute("CreatorOwner", player.UserId)
	ctx.audit(player, "SpawnDummy", enemy)
	return true, nil
end

local function recharge(player: Player): (boolean, string?)
	local melee: any = MeleeAbilitySystem
	if typeof(melee.clearCooldowns) == "function" then
		melee.clearCooldowns(player)
	else
		-- MeleeAbilitySystem.clearCooldowns is the movement package's hook (contract 5.7). Never fall
		-- back to MeleeAbilitySystem.reset(): that clears every player's cooldowns.
		ctx.audit(player, "Recharge", "melee cooldowns skipped: MeleeAbilitySystem.clearCooldowns missing")
	end
	for id in Gadgets.all() do
		player:SetAttribute(Gadgets.readyAttribute(id), nil)
	end
	ctx.resetCooldowns(player)
	return true, nil
end

function QuickTests.init(context: any)
	ctx = context
end

function QuickTests.onToggle(_player: Player, _toggleId: string, _on: boolean) end

-- Public servers: no free heals, respawns or cooldown refills in a match with other humans.
local PUBLIC_REFUSED: { [string]: boolean } = { QuickReset = true, QuickHeal = true, Recharge = true, ClearEffects = true }

function QuickTests.onAction(player: Player, actionId: string, _a: any, _b: any, _c: any): (boolean, string?)
	if PUBLIC_REFUSED[actionId] and ctx.sessionKind() == "Public" then
		return false, NOTICES.PublicTestOnly
	end
	if actionId == "QuickReset" then
		return quickReset(player)
	elseif actionId == "QuickHeal" then
		return quickHeal(player)
	elseif actionId == "SpawnDummy" then
		return spawnDummy(player)
	elseif actionId == "ClearEffects" then
		ctx.clearEffects(player)
		return true, nil
	elseif actionId == "Recharge" then
		return recharge(player)
	end
	return false, nil
end

function QuickTests.clearPlayer(player: Player, reason: string)
	if reason == "ClearEffects" then
		local character = player.Character
		if character and character.Parent ~= nil then
			ctx.Status.clear(character) -- the creator's own statuses (slows, freezes)
		end
	elseif reason == "DisableAll" or reason == "Leaving" then
		destroyAll(creatorDummies(player))
	end
end

function QuickTests.resetWorld(_reason: string)
	destroyAll(creatorDummies(nil))
end

return QuickTests
