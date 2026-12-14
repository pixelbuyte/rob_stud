--!strict
-- Studio-only test commands. Never active in live servers (RunService:IsStudio() gate).
--
-- Chat:   /cwsolo  /cwduo  /cwend  /cwtime <s>  /cwscore <teal|amber>  /cwbridge  /cwshutter
--         /cwdummy  /cwkill  /cwtp <core|deck|tunnel|tealpad|amberpad|catwalk>  /cwstate  /cwflow
--         /cwmap <floodline|blacksite|frostline|district09|canalward> (next session skips the vote)  /cwmaps
--         /cwbots [n|off]  /cwbotskill <easy|normal|hard>
--         /cwgun <ar47_vandal|r90_striker|sg12_breaker|dmr14_hunter|titan12|shadow_tanto|phantom_karambit>
--         /cwenv <room|test|breach|reset|charge>  (destruction test room at (0, 0, 400); test = headless self-test)
--         /cwboom [studs]  explosive barrel in front of you, set off by you (HazardDamageSystem)
-- Player flow (SessionSystem):
--   /cwsolo   queue size 1, queues you and starts a session with bots right away
--   /cwduo    queue size 2 (two Studio clients)
--   /cwend    ends the current session phase (vote closes, match ends, briefing/results countdown stops)
--   /cwtime   seconds left in the current phase (match, briefing or results)
--   /cwflow   prints the session phase, the queue and every player's FlowState
--   /cwreward runs the last session's reward again; it must not change anyone's Credits or XP
--   /cwteam <red|blue>  picks that team in the team picker (balance ignored), or switches a deployed
--                       player's team (respawns at the new team spawn)
--   /cwjoin   joins the running session now (team picker over the live match), like FIND MATCH
--   /cwlb     prints the leaderboard store state (week, memory mode, entries)
-- Equipment flow (docs/blackline/EQUIPMENT_TESTPLAN.md):
--   /cwkit [melee id]  owns + equips the test loadout sg12_breaker / p9_sidekick / shadow_tanto /
--                      ghost_module (or another melee, e.g. frost_axe, tactical_baton)
--   /cwgadget <id> [1|2]  owns + equips one gadget in Gadget1 (or Gadget2) for free (GADGETS_V2.md)
--   /cwcr [n]          adds n Credits (default 5000) to your profile
--   /cwxp [n]          adds n XP (default 650); /cwxp level <L> [into] sets Level L with `into` XP
--                      (e.g. /cwxp level 4 420 then /cwxp: Level 5 at 70 / 1,250, pouch skin unlocked)
--   /cwring [glacial_slam|kinetic_pulse]  enemy dummies just inside, on and just outside the power's
--                      ring from your current impact point, plus one inside the ring behind a wall
--   /cwrecharge        clears every melee power cooldown and windup, and every gadget cooldown
--   /cwbike            ride your team's NIGHTSHIFT bike (spawns one in front if none is free); again to get off
--   /cwswingbar [h|clear]  a test swing bar 12 studs ahead, h (default 10) studs up; clear removes them
--   /cwhurt [n]        hazard damage to yourself (default 20): armor, regen and damage HUD tests
--   /cwcap <n|off>     team picker capacity per team (1 lets two clients race for the last spot)
--   /cwrevive [tokens <n> | receipt <sku> [id] | now [sku] [delay] | uses | buys <n> | specials |
--             down | die]  revives (REVIVE_SHOP.md): status, set stock, fake Robux receipt for any
--                      product (test stub, no Robux), panel REVIVE NOW simulation, reset this match's
--                      allowance, set the loyalty count, reset one-time specials, down / kill yourself
-- [Bellvine] Monastery greenhouse trap (docs/blackline/ENCOUNTERS.md):
--   /cwbellvine            state, hold, immunity and the decision log
--   /cwbellvine here       test Bellvine 14 studs ahead on any arena (attacks only while combat is live)
--   /cwbellvine grab [now] grab yourself (full windup + warning; `now` holds you at once)
--   /cwbellvine rescue     a teammate dummy walks to a knot and cuts the roots (server-validated)
--   /cwbellvine friend <s> [locked|full|enemy]  simulated invited friend arriving after s seconds
--   /cwbellvine release | clear
--   [BellvineV2] /cwbellvine here volcanic | variant <volcanic|base|arena> | lunge | reverse | erupt | provoke |
--                fury <n> | tp   (docs/blackline/maps/ashwater/ENCOUNTERS.md)
-- [AshwaterEncounters] /cwashenc [list | tp <dragon|bellvine|orchid|moss|husk> | rebuild]  Ashwater chambers
-- [RoofGnawer] [DragonV2] Encounter dragon, Monastery + Ashwater (docs/blackline/DRAGON_V2.md):
--   /cwdragon              state (variant, phase, wild / mounted hp, damage per team, claim, rider, skills)
--   /cwdragon spawn [here] [basalt|default]   respawn on the arena perch (`here`: temporary anchors, any map)
--   /cwdragon live on|off  let it fight / take damage while combat is not live
--   /cwdragon hp <n> | defeat [tie] <me|blue|red>   set hp / defeat crediting a team (tie: final hit wins)
--   /cwdragon claim | race [me|bot]   hold-claim it yourself / you + a friendly bot start a claim in one frame
--   /cwdragon ride <s|default>   shorter ride (also shortens the ride in progress) for expiry tests
--   /cwdragon targets [bots]     enemy + friendly targets under the nose (dummies, or moves live bots)
--   /cwdragon bench [mounted]    2 rifle bots fire 10 s at a passive dragon: damage, DPS, damage/0.85
--   /cwdragon bench live         same 2 rifles, but the dragon keeps fighting and the hits are real: HP left
--   /cwdragon skill <id> at      rider skill aimed at the EnemyTarget dummy from /cwdragon targets
--   /cwdragon wild <pounce|tail|spit|shove|snatch> | snatch | expose   force the next wild move / open the throat
--   /cwdragon skill <breath|bomb|dive|burst|dash|sight> | flame | end | clear   rider skill + hit report / dismount / remove
-- [GadgetsV2] /cwcloak [info | level <n|off> | tier <0-10>]   Ghost Module cloak duration tests
-- [TrapPlants] /cwtrap [state]   plants, holds and your trap inventory
--   /cwtrap give <claw_cage|claw_cage_mk2|cinder_pod|bell_snare|claw|claw2|cinder|bell|all> [n]   set a stack (free)
--   /cwtrap spawn <claw|claw2|cinder|bell> [enemy]   dev plant ahead (enemy: the other team's, walk into it)
--   /cwtrap free | clear | live on|off | hp <n>
-- [Creatures] Ashwater creatures (docs/blackline/CREATURES.md):
--   /cwcreature <orchid|moss|husk> [state | spawn [here] | fire | clear]   (moss also: break)
--   /cwhusk [slam | hp <n> | state]
-- Tests:  game.ServerStorage.CrosswireDev:Invoke("/cwbridge")  (from the Server datamodel)
--
-- Useful combos for the playtest gates:
--   end during a warning:      /cwbridge then /cwend within 1 second
--   bridge restore with a body: stand on the deck, /cwbridge, jump in the gap as it returns
--   timeout return:            pick up the Core, /cwkill, wait 10 s

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Types = require(Shared.Types)
local ArenaSystem = require(script.Parent.ArenaSystem)
local BotSystem = require(script.Parent.BotSystem)
local MapSystem = require(script.Parent.MapSystem)
local MatchSystem = require(script.Parent.MatchSystem)
local SessionSystem = require(script.Parent.SessionSystem)
local SwitchSystem = require(script.Parent.SwitchSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)
local DataService = require(script.Parent.DataService)
local LoadoutSystem = require(script.Parent.LoadoutSystem)
local MeleeAbilitySystem = require(script.Parent.MeleeAbilitySystem)
local TeamSystem = require(script.Parent.TeamSystem)
local VehicleSystem = require(script.Parent.VehicleSystem)
local MasterySystem = require(script.Parent.MasterySystem)
local SeasonSystem = require(script.Parent.SeasonSystem)
local Registry = require(Shared.Weapons.Registry)
local Powers = require(Shared.Weapons.Powers)
local Gadgets = require(Shared.Weapons.Gadgets)
local Progression = require(Shared.Progression)

local DevCommands = {}

type Handler = (player: Player?, args: { string }) -> string

local TELEPORTS: { [string]: Vector3 } = {
	core = Vector3.new(0, 15.5, 10.5),
	deck = Vector3.new(-6, 15.5, 0),
	landing = Vector3.new(0, 3.5, 0),
	tealpad = Vector3.new(-50, 15.5, 0),
	amberpad = Vector3.new(50, 15.5, 0),
	platform = Vector3.new(-30, 25.5, 34),
	amberexit = Vector3.new(68, 19.5, 11),
}

local LeaderboardService = require(script.Parent.LeaderboardService)
local PurchaseSystem = require(script.Parent.PurchaseSystem)
local ReviveTokenSystem = require(script.Parent.ReviveTokenSystem)

local function rootOf(player: Player?): BasePart?
	local character = if player then player.Character else nil
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

-- An enemy test dummy (R15, full health) standing at `position` (root height), in MapSystem.dummies.
local function makeDummy(enemy: string, name: string, position: Vector3): Model
	local description = Instance.new("HumanoidDescription")
	local dummy = Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	dummy.Name = name
	dummy:SetAttribute("CrosswireTeam", enemy)
	local humanoid = dummy:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.MaxHealth = Config.Blaster.MaxHealth
		humanoid.Health = Config.Blaster.MaxHealth
		humanoid.DisplayName = name
		humanoid.Died:Connect(function()
			task.delay(4, function()
				dummy:Destroy()
			end)
		end)
	end
	dummy:PivotTo(CFrame.new(position))
	dummy.Parent = MapSystem.dummies
	return dummy
end

-- The floor under a point (map geometry only), or nil.
local function floorBelow(point: Vector3): Vector3?
	local hit = workspace:Raycast(point + Vector3.new(0, 4, 0), Vector3.new(0, -24, 0), MapSystem.geometryParams())
	return if hit then hit.Position else nil
end

-- /cwring [powerId]: test targets for a circle power (EQUIPMENT_SPEC.md section 9, step 3), placed
-- from the floor impact point the power would use with no aim assist (Powers.impactAhead in front of
-- you, MeleeAbilitySystem.previewCentre): look level (not at the floor) when you use the power. The
-- dummies carry PowerAssistIgnore so the lock-on cone never moves the circle onto one of them.
-- A target counts when the ring reaches its body (Powers.BodyRadiusStuds), so "on" stands with its
-- body edge exactly on the ring the player sees. "Walled" stands well inside the ring behind a
-- solid wall (it must not be hit).
local function spawnRing(player: Player?, args: { string }): string
	local power = Powers.get(args[2] or "glacial_slam")
	if power == nil or power.shape ~= "Circle" then
		return "Usage: /cwring glacial_slam|kinetic_pulse"
	end
	local root = rootOf(player)
	if root == nil then
		return "No character"
	end
	local team = TeamUtil.teamOf(player)
	local enemy = if team then TeamUtil.other(team) else "Amber"
	local look = root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = if flat.Magnitude > 0.05 then flat.Unit else Vector3.new(0, 0, -1)
	local impact = MeleeAbilitySystem.previewCentre(player :: Player, power.id) or floorBelow(root.Position + flat * Powers.studs(power.impactAhead))
	if impact == nil then
		return "No floor in front of you"
	end
	for _, child in MapSystem.dummies:GetChildren() do
		if string.sub(child.Name, 1, 4) == "Ring" then
			child:Destroy()
		end
	end
	local oldWall = workspace:FindFirstChild("CrosswireDevWall")
	if oldWall then
		oldWall:Destroy()
	end
	local radius = Powers.studs(power.radius or 0)
	local edge = radius + Powers.BodyRadiusStuds -- root distance at which the body touches the ring
	local margin = Powers.studs(0.5)
	local function at(angleDegrees: number, distance: number): Vector3
		local dir = CFrame.Angles(0, math.rad(angleDegrees), 0):VectorToWorldSpace(flat)
		local spot = impact + dir * distance
		local floor = floorBelow(spot) or spot
		return floor + Vector3.new(0, 3, 0) -- R15 dummy root height above its feet
	end
	local inside = makeDummy(enemy, "RingInside", at(-45, edge - margin))
	-- "On": the body overlaps the ring line by a quarter stud, so physics settling can't move it out.
	local onDistance = edge - 0.25
	local on = makeDummy(enemy, "RingOn", at(0, onDistance))
	local outside = makeDummy(enemy, "RingOutside", at(45, edge + margin))
	-- Behind cover: a solid wall between the impact point and a target well inside the ring.
	local wallDir = CFrame.Angles(0, math.rad(100), 0):VectorToWorldSpace(flat)
	local wall = Instance.new("Part")
	wall.Name = "CrosswireDevWall"
	wall.Anchored = true
	wall.CanCollide = true
	wall.Size = Vector3.new(6, 10, 1)
	wall.Color = Color3.fromRGB(90, 90, 96)
	wall.CFrame = CFrame.lookAt(impact + wallDir * (radius * 0.45) + Vector3.new(0, 5, 0), impact + Vector3.new(0, 5, 0))
	wall.Parent = workspace
	game:GetService("Debris"):AddItem(wall, 180)
	local walled = makeDummy(enemy, "RingWalled", at(100, radius * 0.7))
	for _, dummy in { inside, on, outside, walled } do
		dummy:SetAttribute("PowerAssistIgnore", true) -- the aim-assist lock-on skips test dummies
	end
	return string.format(
		"%s ring %.1f studs (%.1f m) at %s: RingInside/RingOn/RingOutside at %.1f/%.1f/%.1f studs, RingWalled behind CrosswireDevWall. Expect about %d / %d / no damage / none (falloff %d -> %d). Stand still, look level and use the power.",
		power.id,
		radius,
		power.radius or 0,
		tostring(impact),
		edge - margin,
		onDistance,
		edge + margin,
		math.floor(Powers.circleDamage(power, math.max(0, edge - margin - Powers.BodyRadiusStuds)) + 0.5),
		math.floor(Powers.circleDamage(power, math.max(0, onDistance - Powers.BodyRadiusStuds)) + 0.5),
		power.damage,
		power.damageEdge or power.damage
	)
end

-- Studio test kit: owns these items and equips them through the normal loadout rules.
local TEST_KIT: { { slot: string, id: string } } = {
	{ slot = "Primary", id = "sg12_breaker" },
	{ slot = "Secondary", id = "p9_sidekick" },
	{ slot = "Melee", id = "shadow_tanto" },
	{ slot = "Gadget1", id = "ghost_module" },
}

-- /cwkit [melee id]: owns and equips the EQUIPMENT_SPEC test loadout (optionally another melee,
-- e.g. frost_axe or tactical_baton for their powers). In live combat weapons apply from the next
-- spawn (/cwkill).
local function giveKit(player: Player?, args: { string }): string
	if player == nil or not DataService.isLoaded(player) then
		return "Profile not loaded"
	end
	local kit = table.clone(TEST_KIT)
	local melee = args[2]
	if melee and melee ~= "" then
		local def = Registry.get(string.lower(melee))
		if def == nil or def.slot ~= "Melee" then
			return "Unknown melee " .. melee
		end
		kit[3] = { slot = "Melee", id = def.id }
	end
	DataService.update(player, function(profile)
		for _, entry in kit do
			profile.owned[entry.id] = true
		end
	end)
	local out: { string } = {}
	for _, entry in kit do
		local ok, note = LoadoutSystem.select(player, entry.slot, entry.id)
		table.insert(out, string.format("%s=%s%s", entry.slot, entry.id, if ok then (if note then " " .. note else "") else " FAILED " .. tostring(note)))
	end
	return table.concat(out, ", ")
end

local function spawnDummy(player: Player?): string
	local team = TeamUtil.teamOf(player)
	local enemy = if team then TeamUtil.other(team) else "Amber"
	local root = rootOf(player)
	local origin = if root then root.CFrame * CFrame.new(0, 0, -16) else CFrame.new(0, 15, 0)
	local description = Instance.new("HumanoidDescription")
	local dummy = Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	dummy.Name = enemy .. "Dummy"
	dummy:SetAttribute("CrosswireTeam", enemy)
	local humanoid = dummy:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.MaxHealth = Config.Blaster.MaxHealth
		humanoid.Health = Config.Blaster.MaxHealth
		humanoid.DisplayName = enemy .. " dummy"
		humanoid.Died:Connect(function()
			task.delay(4, function()
				dummy:Destroy()
			end)
		end)
	end
	dummy:PivotTo(CFrame.new(origin.Position + Vector3.new(0, 1, 0)))
	dummy.Parent = MapSystem.dummies
	return "Spawned " .. dummy.Name
end

local handlers: { [string]: Handler } = {
	solo = function(player)
		MatchSystem.devSetMinPlayers(1)
		if MatchSystem.botFill() <= 0 then
			MatchSystem.devSetBotFill(Config.Bots.FillToTeamSize)
		end
		local target = player or Players:GetPlayers()[1]
		if target == nil then
			return "QueueNeeded = 1 (no player to queue)"
		end
		return "QueueNeeded = 1, bots on; " .. target.Name .. " " .. SessionSystem.devQueue(target)
	end,
	duo = function()
		MatchSystem.devSetMinPlayers(2)
		return "QueueNeeded = 2"
	end,
	["end"] = function()
		if not SessionSystem.isRunning() then
			MatchSystem.devEndMatch()
			return "No session running"
		end
		return SessionSystem.devSkip()
	end,
	time = function(_, args)
		local seconds = tonumber(args[2] or "") or 10
		return SessionSystem.devSetTimeLeft(seconds)
	end,
	flow = function()
		return SessionSystem.describe()
	end,
	reward = function()
		return SessionSystem.devReaward()
	end,
	team = function(player, args)
		local target = player or Players:GetPlayers()[1]
		if target == nil then
			return "No player"
		end
		return SessionSystem.devTeam(target, args[2] or "")
	end,
	join = function(player)
		local target = player or Players:GetPlayers()[1]
		if target == nil then
			return "No player"
		end
		return SessionSystem.devJoin(target)
	end,
	lb = function()
		return LeaderboardService.describe()
	end,
	score = function(player, args)
		local which = string.lower(args[2] or "")
		local team: Types.TeamName = if which == "amber" then "Amber" else "Teal"
		MatchSystem.devScore(team, if player then player.DisplayName else "dev")
		return "Scored for " .. team
	end,
	bots = function(_, args)
		local arg = string.lower(args[2] or "")
		if arg == "" then
			return BotSystem.describe()
		end
		local size = if arg == "off" then 0 else (tonumber(arg) or Config.Bots.FillToTeamSize)
		MatchSystem.devSetBotFill(size)
		return "Bot fill per team during sessions = " .. MatchSystem.botFill()
	end,
	botskill = function(_, args)
		local name = args[2] or ""
		name = string.upper(string.sub(name, 1, 1)) .. string.lower(string.sub(name, 2))
		return if BotSystem.setSkill(name) then "Bot skill = " .. name else "Usage: /cwbotskill easy|normal|hard"
	end,
	bridge = function(player)
		return if SwitchSystem.forceActivate("Bridge", player) then "Bridge switch activated" else "Bridge switch busy (cooldown)"
	end,
	shutter = function(player)
		return if SwitchSystem.forceActivate("Shutter", player) then "Shutter switch activated" else "Shutter switch busy (cooldown)"
	end,
	dummy = function(player)
		return spawnDummy(player)
	end,
	ring = function(player, args)
		return spawnRing(player, args)
	end,
	kit = function(player, args)
		return giveKit(player or Players:GetPlayers()[1], args)
	end,
	-- /cwgadget <id> [1|2]: owns and equips a gadget in Gadget1 (default) or Gadget2, no Credits.
	gadget = function(player, args)
		local target = player or Players:GetPlayers()[1]
		local id = string.lower(args[2] or "")
		if target == nil or Gadgets.get(id) == nil then
			return "Usage: /cwgadget <" .. table.concat(Gadgets.ids(), "|") .. "> [1|2]"
		end
		if not DataService.isLoaded(target) then
			return "Profile not loaded"
		end
		local slot = if args[3] == "2" then "Gadget2" else "Gadget1"
		DataService.update(target, function(profile)
			profile.owned[id] = true
		end)
		local ok, note = LoadoutSystem.select(target, slot, id)
		return string.format("%s=%s%s", slot, id, if ok then (if note then " " .. note else "") else " FAILED " .. tostring(note))
	end,
	cr = function(player, args)
		local target = player or Players:GetPlayers()[1]
		local amount = math.floor(tonumber(args[2] or "") or 5000)
		if target == nil or amount <= 0 or amount > 100000 then
			return "Usage: /cwcr <1..100000>"
		end
		if not DataService.update(target, function(profile)
			profile.credits += amount
		end) then
			return "Profile not loaded"
		end
		return string.format("+%d CR (Studio; saved to this account if Studio has DataStore API access)", amount)
	end,
	revive = function(player, args)
		-- Revive tokens (docs/blackline/REVIVE_SHOP.md). No Robux is ever involved.
		local target = player or Players:GetPlayers()[1]
		if target == nil then
			return "No player"
		end
		-- [ReviveRobux] subcommands live in ReviveTokenSystem.devCommand (status, tokens, receipt,
		-- now, uses, buys, specials, down, die).
		return ReviveTokenSystem.devCommand(target, args)
	end,
	xp = function(player, args)
		-- /cwxp [n]                 adds n XP (default 650, the spec's worked example)
		-- /cwxp level <L> [into]    sets the profile to Level L with `into` XP inside it (e.g. 4 420)
		local target = player or Players:GetPlayers()[1]
		if target == nil then
			return "No player"
		end
		local profile = DataService.get(target)
		if profile == nil then
			return "Profile not loaded"
		end
		local levelBefore = profile.level
		local newXp: number
		if string.lower(args[2] or "") == "level" then
			local level = math.floor(tonumber(args[3] or "") or 0)
			local into = math.floor(tonumber(args[4] or "") or 0)
			if level < 1 or level > Progression.Curve.MaxLevel or into < 0 or into >= math.max(1, Progression.xpToNext(level)) then
				return "Usage: /cwxp level <1..100> [xp inside the level]"
			end
			newXp = Progression.xpForLevel(level) + into
		else
			local amount = math.floor(tonumber(args[2] or "") or 650)
			if amount <= 0 or amount > 1000000 then
				return "Usage: /cwxp [1..1000000] | /cwxp level <L> [into]"
			end
			newXp = profile.xp + amount
		end
		DataService.update(target, function(data)
			data.xp = newXp
		end)
		local level, into, need = Progression.levelProgress(profile.xp)
		return string.format("XP %d: Level %d -> %d at %d / %d (unlocks: %s)", profile.xp, levelBefore, level, into, need, tostring(target:GetAttribute("Unlocks")))
	end,
	bike = function(player, args)
		return if player then VehicleSystem.devRide(player, string.lower(args[2] or "") == "here") else "no player"
	end,
	swingbar = function(player, args)
		-- A test swing bar (Config.Swing.Tag) across your view, 12 studs ahead, `height` (default 10)
		-- studs over your feet. /cwswingbar clear removes the test bars.
		local folder = workspace:FindFirstChild("CrosswireDevSwingBars")
		if string.lower(args[2] or "") == "clear" then
			if folder then
				folder:Destroy()
			end
			return "test swing bars removed"
		end
		local character = if player then player.Character else nil
		local rootPart = if character then character:FindFirstChild("HumanoidRootPart") else nil
		if rootPart == nil or not rootPart:IsA("BasePart") then
			return "No character"
		end
		if folder == nil then
			folder = Instance.new("Folder")
			folder.Name = "CrosswireDevSwingBars"
			folder.Parent = workspace
		end
		-- Below about 8 studs the hanging body (Swing.Radius under the bar) would touch the floor.
		local height = math.clamp(tonumber(args[2] or "") or 10, 8, 30)
		local look = rootPart.CFrame.LookVector * Vector3.new(1, 0, 1)
		look = if look.Magnitude > 0.01 then look.Unit else Vector3.zAxis
		local feet = rootPart.Position - Vector3.new(0, 3, 0)
		local centre = feet + look * 12 + Vector3.new(0, height, 0)
		local bar = Instance.new("Part")
		bar.Name = "TestSwingBar"
		bar.Shape = Enum.PartType.Cylinder
		bar.Size = Vector3.new(14, 0.8, 0.8) -- a cylinder's long axis is X
		bar.CFrame = CFrame.lookAt(centre, centre + look) -- X = the player's right: the bar runs across the view
		bar.Anchored = true
		bar.Material = Enum.Material.Metal
		bar.Color = Color3.fromRGB(150, 150, 155)
		bar.Parent = folder
		game:GetService("CollectionService"):AddTag(bar, Config.Swing.Tag)
		return string.format("swing bar at %.0f, %.0f, %.0f (%d over your feet): jump into it, jump to let go", centre.X, centre.Y, centre.Z, height)
	end,
	hurt = function(player, args)
		-- Hazard damage to yourself (no kill credit): tests armor, regen and the damage HUD.
		local character = if player then player.Character else nil
		local amount = math.clamp(tonumber(args[2] or "") or 20, 1, 500)
		if character == nil then
			return "No character"
		end
		local before = character:FindFirstChildOfClass("Humanoid")
		local hp0 = if before then before.Health else 0
		local armor0 = character:GetAttribute("Armor")
		local pivot = character:GetPivot()
		WeaponSystem.hazardDamage(character, amount, "dev_hurt", pivot.Position + pivot.LookVector * 4)
		return string.format("hurt %d: health %d -> %d, armor %s -> %s", amount, hp0, if before then before.Health else 0, tostring(armor0), tostring(character:GetAttribute("Armor")))
	end,
	recharge = function()
		MeleeAbilitySystem.reset()
		-- Gadget cooldowns too (GadgetSystem keeps them as Player attributes); a running gadget keeps running.
		for _, other in Players:GetPlayers() do
			for id in Gadgets.all() do
				other:SetAttribute(Gadgets.readyAttribute(id), nil)
			end
		end
		return "Melee power and gadget cooldowns cleared"
	end,
	cap = function(_, args)
		local arg = string.lower(args[2] or "")
		local size = tonumber(arg)
		TeamSystem.devSetCapacity(if arg == "off" or arg == "" then nil else size)
		return "Team capacity = " .. TeamSystem.capacity()
	end,
	-- /cwfrag <weaponId|powerId> [n]: eliminates n live enemy bots credited to that weapon (mastery,
	-- achievements and rewards run as for a real kill). Needs an active match (/cwsolo).
	frag = function(player, args)
		local source = args[2]
		if player == nil or source == nil then
			return "Usage: /cwfrag <weaponId> [n]"
		end
		local want = math.clamp(math.floor(tonumber(args[3]) or 1), 1, 20)
		local myTeam = TeamUtil.teamOf(player)
		local done = 0
		for _, c in MapSystem.combatants() do
			if done >= want then
				break
			end
			local humanoid = c.model:FindFirstChildOfClass("Humanoid")
			if c.player == nil and c.team ~= myTeam and humanoid and humanoid.Health > 0 then
				for _ = 1, 3 do -- a lethal hit may down first; the next one finishes
					WeaponSystem.damage(player, c.model, 10000, source)
					if humanoid.Health <= 0 then
						break
					end
				end
				if humanoid.Health <= 0 then
					done += 1
				end
			end
		end
		return string.format("Fragged %d / %d with %s", done, want, source)
	end,
	-- /cwmxp <weaponId> <xp>: adds mastery XP directly (pays any reward levels crossed).
	mxp = function(player, args)
		local id, amount = args[2], tonumber(args[3])
		if player == nil or id == nil or amount == nil then
			return "Usage: /cwmxp <weaponId> <xp>"
		end
		local lines = MasterySystem.addXp(player, id, amount)
		return "Mastery " .. id .. ": " .. (if #lines > 0 then table.concat(lines, "; ") else "no new level")
	end,
	-- /cwsxp <n>: adds n season XP (pays any tiers reached).
	sxp = function(player, args)
		local amount = tonumber(args[2])
		if player == nil or amount == nil then
			return "Usage: /cwsxp <xp>"
		end
		local lines = SeasonSystem.addXp(player, amount)
		return "Season: " .. (if #lines > 0 then table.concat(lines, "; ") else "no new tier")
	end,
	-- /cwsweek <n>: pretend the last season XP was earned n weeks ago (n >= 2 starts catch-up).
	sweek = function(player, args)
		local weeks = tonumber(args[2])
		if player == nil or weeks == nil then
			return "Usage: /cwsweek <weeks ago>"
		end
		if not SeasonSystem.setLastActive(player, weeks) then
			return "No season running"
		end
		return string.format("Season: last active %d week(s) ago", weeks)
	end,
	kill = function(player)
		local character = if player then player.Character else nil
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		if humanoid then
			humanoid.Health = 0
		end
		return "Eliminated self"
	end,
	tp = function(player, args)
		local spot = TELEPORTS[string.lower(args[2] or "")]
		local character = if player then player.Character else nil
		if spot and character then
			character:SetAttribute("CrosswireDevMove", os.clock()) -- exempts this move from carrier speed checks
			character:PivotTo(CFrame.new(spot))
			return "Teleported to " .. (args[2] :: string)
		end
		return "Usage: /cwtp core|deck|landing|tealpad|amberpad|platform|amberexit"
	end,
	env = function(player, args)
		local Dev = require(script.Parent.Parent.Environment.EnvDev) :: any
		local what = string.lower(args[2] or "room")
		if what == "room" then
			Dev.buildTestRoom()
			local root = rootOf(player)
			if root then
				root.CFrame = CFrame.new(0, 5, 385)
			end
			return "Built EnvTestRoom at (0, 0, 400)"
		elseif what == "test" then
			return tostring(Dev.selfTest())
		elseif what == "breach" then
			Dev.breachAll()
			return "Breached every wall"
		elseif what == "reset" then
			Dev.reset()
			return "Environment reset"
		elseif what == "charge" then
			-- Same path as a Breaching Charge: WeaponSystem's environment hook with 1000 damage.
			local room = workspace:FindFirstChild("EnvTestRoom")
			local hook = WeaponSystem.environmentHook()
			if not (room and hook) then
				return "Build the room first (/cwenv room)"
			end
			for _, m in room:GetDescendants() do
				if m:IsA("Model") and m:GetAttribute("KitId") == "wall_concrete" then
					local before = m:GetAttribute("State")
					for _, box in m:GetDescendants() do
						if box:IsA("BasePart") and box.CanQuery and box.Parent and box.Parent.Name == "Collision" then
							hook(box, 1000, box.Position, Vector3.zAxis, nil)
							return string.format("%s state %s -> %s", m.Name, tostring(before), tostring(m:GetAttribute("State")))
						end
					end
				end
			end
			return "No wall_concrete in the room"
		end
		return "Usage: /cwenv room|test|breach|reset"
	end,
	-- [HazardDamageSystem] /cwboom [studs]: builds a barrel_explosive kit in front of you through the
	-- Environment API and ruptures it with you as the attacker (enemies and /cwdummy dummies in the
	-- blast take falloff damage; you take Config.Hazards.SelfDamageScale during live play).
	boom = function(player, args)
		local Environment = require(script.Parent.Parent.Environment.Environment)
		local root = rootOf(player)
		if root == nil then
			return "No character"
		end
		local distance = math.clamp(tonumber(args[2] or "") or Config.Hazards.DevBoomDistance, 2, 40)
		local ahead = (root.CFrame * CFrame.new(0, 0, -distance)).Position
		local floor = floorBelow(ahead) or (ahead - Vector3.new(0, 3, 0))
		local built = Environment.build("barrel_explosive", CFrame.new(floor), { parent = workspace, name = "DevBoomBarrel" })
		local hitPart = if built then built.PrimaryPart else nil
		if built == nil or hitPart == nil then
			return "barrel_explosive kit missing (run rig_to_luau.mjs)"
		end
		local barrel: Model = built
		local accepted = Environment.applyDamage(hitPart, Config.Hazards.DevBoomDamage, hitPart.Position, Vector3.yAxis, player)
		task.delay(Config.Hazards.DevBoomCleanup, function()
			barrel:Destroy()
		end)
		return string.format("Barrel %.0f studs ahead, hit %s, state %s", distance, tostring(accepted), tostring(barrel:GetAttribute("State")))
	end,
	gun = function(player, args)
		local id = string.lower(args[2] or "")
		local target = player or Players:GetPlayers()[1]
		if target and WeaponSystem.setLoadout(target, id) then
			return "Equipped " .. id
		end
		return "Unknown weapon " .. id
	end,
	map = function(_, args)
		local id = args[2] or ""
		if SessionSystem.devForceArena(id) then
			return "Next session plays " .. id .. " and skips the vote"
		end
		return "Unknown map. Arenas: " .. ArenaSystem.describe()
	end,
	maps = function()
		return ArenaSystem.describe()
	end,
	-- /cwenv selftest | map <ArenaId> | reset: the Environment lane's EnvDev harness, run inside the game so it
	-- shares the started Environment (the command bar gets its own, unstarted module copy). Results print to Output.
	env = function(_, args)
		local EnvDev = require(script.Parent.Parent.Environment.EnvDev) :: any
		local sub = string.lower(args[2] or "selftest")
		if sub == "map" then
			local arenaId = args[3] or "Blacksite"
			local arena = workspace:FindFirstChild(arenaId) or workspace:FindFirstChild("CrosswireArena")
			return "mapTest " .. arenaId .. " -> " .. tostring(EnvDev.mapTest(arenaId, if arena and arena:IsA("Model") then arena else nil))
		elseif sub == "reset" then
			EnvDev.reset()
			return "Environment reset"
		end
		return "selfTest -> " .. tostring(EnvDev.selfTest())
	end,
	state = function()
		local keys = {
			"SessionPhase", "SessionId", "SessionArena", "SessionEndsAt", "QueueCount", "QueueNeeded",
			"ArenaId", "Mode", "ScoreToWin",
			"Phase", "PhaseEndsAt", "ScoreTeal", "ScoreAmber", "Winner", "PlayerCount", "MinPlayers", "MatchIndex",
			"CoreState", "CoreCarrier", "CoreTeam", "CoreReturnAt",
			"BridgePhase", "BridgeReadyAt", "ShutterPhase", "ShutterReadyAt", "ShutterClosed", "ShutterWarnSide",
		}
		local parts: { string } = { string.format("now=%.2f", State.now()) }
		for _, key in keys do
			table.insert(parts, key .. "=" .. tostring(State.get(key :: any)))
		end
		return table.concat(parts, " ")
	end,
}

-- [Bellvine] /cwbellvine [state | here | grab [now] | rescue | friend <s> [locked|full|enemy] | release | clear]
-- (docs/blackline/ENCOUNTERS.md, Bellvine test steps)
local BellvineSystem = require(script.Parent.BellvineSystem)
handlers.bellvine = function(player, args)
	return BellvineSystem.dev(player, args)
end

-- [AshwaterEncounters] /cwashenc [list | tp <dragon|bellvine|orchid|moss|husk> | rebuild]
-- (docs/blackline/maps/ashwater/ENCOUNTERS.md)
handlers.ashenc = function(player, args)
	return require(script.Parent.Parent.Map.AshwaterEncounters).dev(player, args)
end
-- [/AshwaterEncounters]

-- [RoofGnawer] /cwdragon [state | spawn [here] | live on|off | hp <n> | defeat [tie] <team> | claim |
-- race [me|bot] | ride <s|default> | targets [bots] | flame | end | clear] (docs/blackline/ENCOUNTERS.md)
local RoofGnawerSystem = require(script.Parent.RoofGnawerSystem)
handlers.dragon = function(player, args)
	return RoofGnawerSystem.dev(player, args)
end

-- [GadgetsV2] /cwcloak [info | level <n|off> | tier <0-10>]: Ghost Module cloak duration (level
-- override and upgrade tier; docs/blackline/GADGETS_V2.md "Owner feedback pass")
local UpgradeSystem = require(script.Parent.UpgradeSystem)
handlers.cloak = function(player, args)
	if player == nil then
		return "Run /cwcloak from a player's chat."
	end
	return UpgradeSystem.dev(player, args)
end

-- [TrapPlants] /cwtrap [state | give <item|claw|claw2|cinder|bell|all> [n] | spawn <claw|claw2|cinder|bell> [enemy] |
-- free | clear | live on|off | hp <n>] (docs/blackline/TRAP_PLANTS.md)
local TrapPlantSystem = require(script.Parent.TrapPlantSystem)
handlers.trap = function(player, args)
	return TrapPlantSystem.dev(player, args)
end

-- [Creatures] /cwcreature <orchid|moss|husk> [state | spawn [here] | fire | clear] and /cwhusk [slam | hp <n> | state]
-- (docs/blackline/CREATURES.md). Each system's dev() takes the args after the creature name.
local CreatureSystems = {
	orchid = require(script.Parent.CinderOrchidSystem),
	moss = require(script.Parent.ChoirMossSystem),
	husk = require(script.Parent.CloisterHuskSystem),
}
handlers.creature = function(player, args)
	local system = CreatureSystems[string.lower(args[2] or "")]
	if system == nil then
		return "Usage: /cwcreature <orchid|moss|husk> [state | spawn [here] | fire | clear]"
	end
	return system.dev(player, { table.unpack(args, 3) })
end
handlers.husk = function(player, args)
	return CreatureSystems.husk.dev(player, { table.unpack(args, 2) })
end

function DevCommands.run(player: Player?, text: string): string
	local args = string.split(text, " ")
	local name = string.lower(args[1] or "")
	name = string.gsub(name, "^/cw", "")
	local handler = handlers[name]
	if handler == nil then
		return "Unknown command " .. name
	end
	local ok, result = pcall(handler, player, args)
	return if ok then tostring(result) else "Error: " .. tostring(result)
end

function DevCommands.init()
	if not (RunService:IsStudio() and Config.Dev.EnableStudioCommands) then
		return
	end

	if TextChatService.ChatVersion == Enum.ChatVersion.TextChatService then
		local parent = TextChatService:FindFirstChild("TextChatCommands") or TextChatService
		for name in handlers do
			local command = Instance.new("TextChatCommand")
			command.Name = "Crosswire_" .. name
			command.PrimaryAlias = "/cw" .. name
			command.Triggered:Connect(function(source: TextSource, text: string)
				local player = Players:GetPlayerByUserId(source.UserId)
				print("[Crosswire dev]", text, "->", DevCommands.run(player, text))
			end)
			command.Parent = parent
		end
	else
		Players.PlayerAdded:Connect(function(player)
			player.Chatted:Connect(function(message)
				if string.sub(message, 1, 3) == "/cw" then
					print("[Crosswire dev]", message, "->", DevCommands.run(player, message))
				end
			end)
		end)
	end

	-- Server-side hook for automated checks (execute code in the Server datamodel).
	local existing = ServerStorage:FindFirstChild("CrosswireDev")
	if existing then
		existing:Destroy()
	end
	local hook = Instance.new("BindableFunction")
	hook.Name = "CrosswireDev"
	hook.OnInvoke = function(text: string, userId: number?): string
		local player = if userId then Players:GetPlayerByUserId(userId) else Players:GetPlayers()[1]
		return DevCommands.run(player, text)
	end
	hook.Parent = ServerStorage
end

return DevCommands
