--!strict
-- AI players ("bots") that top each team up to Config.Bots.FillToTeamSize, so CROSSWIRE is
-- playable solo or in small servers. Bots step aside as humans join.
--
-- Bots are server-run R15 characters in Workspace.CrosswireBots with attributes
-- CrosswireTeam and CrosswireBot. They follow the human rules: same health, speed, spawn
-- shield, 5 s respawn, and they fire through WeaponSystem.npcFire with the same cadence,
-- magazine and reload. They never run a match on their own (Config.Bots.MinHumans).
--
-- Brain (10 Hz per bot):
--   perceive  nearest enemy in sight (line of sight against map geometry, a forward cone
--             beyond close range, a reaction delay before the first shot, aim error)
--   decide    carrying -> run home; teammate carrying -> escort; enemy carrying -> intercept;
--             Core loose -> Runners go get it, Roamers hold points on the three routes
--   switches  shoot the bridge switch when an enemy carrier (or a crowd) is on the deck, and
--             now and then the shutter switch when enemies hold the platform
--   move      PathfindingService routes, strafe-fighting inside EngageRange, unstick by
--             jumping and re-pathing
--
-- Names (shared/BotNames): each bot gets a generated, player-like name (ShadowFox_482, NovaStrike,
-- kilo_drift77) when it is added. It is unique in the server (never reused while the server runs,
-- never a player's Name or DisplayName) and stays the same for the bot's whole life, respawns
-- included. Model name "Bot <name>" (StatsSystem and the clients read that prefix); the overhead
-- label (Humanoid.DisplayName) is just the name. The scoreboard and kill feed add the small grey
-- "BOT" marker (Config.Session.BotTag).

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Types = require(Shared.Types)
local BotNames = require(Shared.BotNames)
local Gadgets = require(Shared.Weapons.Gadgets)
local WeaponSystem = require(script.Parent.WeaponSystem)
local ArenaSystem = require(script.Parent.ArenaSystem)
local CoreSystem = require(script.Parent.CoreSystem)
local MapSystem = require(script.Parent.MapSystem)
local TeamSystem = require(script.Parent.TeamSystem)

type Bot = {
	name: string,
	team: Types.TeamName,
	role: string, -- "Runner" | "Roamer"
	generation: number,
	alive: boolean,
	model: Model?,
	humanoid: Humanoid?,
	root: BasePart?,
	head: BasePart?,
	-- weapon
	ammo: number,
	reloadUntil: number,
	nextShot: number,
	burstLeft: number,
	-- perception
	target: Model?,
	targetSince: number,
	nextSwitchThink: number,
	-- navigation
	path: Path?,
	waypoints: { PathWaypoint }?,
	waypointIndex: number,
	goal: Vector3?,
	pathTime: number,
	computing: boolean,
	holdPoint: Vector3?,
	holdUntil: number,
	escortOffset: Vector3,
	strafeDir: number,
	strafeUntil: number,
	lastPos: Vector3,
	lastMoveCheck: number,
	stuck: number,
}

local BotSystem = {}

local TICK = 0.1
local ANIMATIONS: { [string]: string } = {
	idle = "rbxassetid://507766666",
	run = "rbxassetid://507767714",
	jump = "rbxassetid://507765000",
	fall = "rbxassetid://507767968",
}
local AGENT = {
	AgentRadius = 2,
	AgentHeight = 5.5,
	AgentCanJump = true,
	AgentCanClimb = false,
	WaypointSpacing = 6,
	Costs = { Slate = 4 }, -- the canal bed: wade only when it is the better route
}
-- Hold points written for Teal (-X); mirrored for Amber. Neutral points sit at X = 0.
local HOLDS: { Vector3 } = {
	Vector3.new(-24, 12, -3), -- own bridge approach
	Vector3.new(-34, 22, 34), -- own platform
	Vector3.new(0, 12, 14), -- Core pier
	Vector3.new(-13.5, 0, -30), -- own canal walk
	Vector3.new(0, 0, -4), -- dry landing
	Vector3.new(22, 22, 34), -- push onto the far platform
	Vector3.new(-40, 12, 16), -- own plaza, north
}

local bots: { Bot } = {}
local templates: { [string]: Model } = {}
-- Every bot name handed out in this server, lower case (a removed bot's name is not reused).
local usedNames: { [string]: boolean } = {}
local fillSize = Config.Bots.FillToTeamSize
local skillName = Config.Bots.DefaultSkill
local ready = false

local function skill(): Config.BotSkill
	return Config.Bots.Skills[skillName] or Config.Bots.Skills.Normal
end

local function mirrorFor(team: Types.TeamName, v: Vector3): Vector3
	return if team == "Teal" then v else Vector3.new(-v.X, v.Y, v.Z)
end

-- True when `name` was already handed out or belongs to a player in the server (case-insensitive).
local function nameTaken(name: string): boolean
	local lowered = string.lower(name)
	if usedNames[lowered] then
		return true
	end
	for _, player in Players:GetPlayers() do
		if string.lower(player.Name) == lowered or string.lower(player.DisplayName) == lowered then
			return true
		end
	end
	return false
end

local function pickName(): string
	local name = BotNames.generate(nameTaken)
	usedNames[string.lower(name)] = true
	return name
end

----------------------------------------------------------------------------------------
-- Bodies
----------------------------------------------------------------------------------------

local function buildTemplate(team: Types.TeamName): Model
	local info = Config.Teams[team]
	local description = Instance.new("HumanoidDescription")
	description.HeadColor = Color3.fromRGB(236, 200, 166)
	description.TorsoColor = info.Color
	description.LeftArmColor = info.Color:Lerp(Color3.new(1, 1, 1), 0.2)
	description.RightArmColor = info.Color:Lerp(Color3.new(1, 1, 1), 0.2)
	description.LeftLegColor = Color3.fromRGB(44, 48, 58)
	description.RightLegColor = Color3.fromRGB(44, 48, 58)
	local model = Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	model.Archivable = true
	return model
end

local function setupAnimations(humanoid: Humanoid)
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator == nil then
		local created = Instance.new("Animator")
		created.Parent = humanoid
		animator = created
	end
	local tracks: { [string]: AnimationTrack } = {}
	for name, id in ANIMATIONS do
		local animation = Instance.new("Animation")
		animation.AnimationId = id
		local ok, track = pcall(function()
			return (animator :: Animator):LoadAnimation(animation)
		end)
		if ok and track then
			track.Priority = Enum.AnimationPriority.Core
			tracks[name] = track
		end
	end
	local current = ""
	local function play(name: string, fade: number)
		if current == name then
			return
		end
		current = name
		for other, track in tracks do
			if other ~= name and track.IsPlaying then
				track:Stop(fade)
			end
		end
		local track = tracks[name]
		if track then
			track:Play(fade)
		end
	end
	humanoid.Running:Connect(function(speed: number)
		local state = humanoid:GetState()
		if state == Enum.HumanoidStateType.Running or state == Enum.HumanoidStateType.RunningNoPhysics then
			play(if speed > 0.75 then "run" else "idle", 0.2)
		end
	end)
	humanoid.StateChanged:Connect(function(_, new)
		if new == Enum.HumanoidStateType.Jumping then
			play("jump", 0.1)
		elseif new == Enum.HumanoidStateType.Freefall then
			play("fall", 0.2)
		elseif new == Enum.HumanoidStateType.Landed then
			play("idle", 0.15)
		end
	end)
	play("idle", 0)
end

local function spawnPoints(team: Types.TeamName): { CFrame }
	if not ArenaSystem.isCoreMode() then
		local arenaPoints = ArenaSystem.spawnPoints(team)
		if #arenaPoints > 0 then
			return arenaPoints
		end
	end
	local list: { CFrame } = {}
	local spawns = MapSystem.refs.model:FindFirstChild("Spawns")
	local color = BrickColor.new(Config.Teams[team].BrickColor)
	if spawns then
		for _, s in spawns:GetChildren() do
			if s:IsA("SpawnLocation") and s.TeamColor == color then
				table.insert(list, s.CFrame + Vector3.new(0, 3.5, 0))
			end
		end
	end
	if #list == 0 then
		table.insert(list, CFrame.new(mirrorFor(team, Vector3.new(-82, 20, 0))))
	end
	return list
end

local brain: (Bot, number) -> ()

local function despawn(bot: Bot)
	bot.generation += 1
	bot.alive = false
	local model = bot.model
	bot.model, bot.humanoid, bot.root, bot.head = nil, nil, nil, nil
	if model then
		model:Destroy()
	end
end

local function spawnBot(bot: Bot)
	despawn(bot)
	local generation = bot.generation
	local template = templates[bot.team]
	if template == nil then
		return
	end
	local model = template:Clone()
	model.Name = BotNames.modelName(bot.name)
	model:SetAttribute("CrosswireTeam", bot.team)
	model:SetAttribute("CrosswireBot", true)
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	local head = model:FindFirstChild("Head") :: BasePart
	humanoid.DisplayName = bot.name -- overhead: just the name (the BOT marker is in the scoreboard and kill feed)
	humanoid.MaxHealth = Config.Blaster.MaxHealth
	humanoid.Health = Config.Blaster.MaxHealth
	humanoid.WalkSpeed = Config.Match.WalkSpeed
	humanoid.UseJumpPower = true
	humanoid.JumpPower = Config.Match.JumpPower
	humanoid.NameDisplayDistance = 90
	humanoid.HealthDisplayDistance = 45
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.DisplayWhenDamaged
	local points = spawnPoints(bot.team)
	local spawnAt = points[math.random(1, #points)]
	model:PivotTo(spawnAt * CFrame.new(math.random(-15, 15) / 10, 0, math.random(-15, 15) / 10))
	model.Parent = MapSystem.bots
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	local shield = Instance.new("ForceField")
	shield.Parent = model
	Debris:AddItem(shield, Config.Match.SpawnShieldSeconds)
	setupAnimations(humanoid)
	task.spawn(TeamSystem.attachBlaster, model, humanoid, Config.Teams[bot.team].Color)

	bot.model, bot.humanoid, bot.root, bot.head = model, humanoid, root, head
	bot.alive = true
	bot.ammo = Config.Blaster.MagazineSize
	bot.reloadUntil = 0
	bot.nextShot = 0
	bot.burstLeft = math.random(4, 8)
	bot.target = nil
	bot.waypoints = nil
	bot.goal = nil
	bot.computing = false
	bot.holdPoint = nil
	bot.stuck = 0
	bot.lastPos = root.Position
	bot.lastMoveCheck = os.clock()
	bot.path = PathfindingService:CreatePath(AGENT)

	humanoid.Died:Connect(function()
		if bot.generation ~= generation then
			return
		end
		bot.alive = false
		task.delay(Config.Match.RespawnSeconds, function()
			if bot.generation == generation and table.find(bots, bot) then
				spawnBot(bot)
			end
		end)
	end)
	task.spawn(brain, bot, generation)
end

----------------------------------------------------------------------------------------
-- Perception helpers
----------------------------------------------------------------------------------------

local geometryCache: RaycastParams? = nil
local geometryCachedAt = 0
local function geometry(): RaycastParams
	local now = os.clock()
	if geometryCache == nil or now - geometryCachedAt > 0.25 then
		local params = MapSystem.geometryParams()
		-- Gadgets (drones, decoys) are not walls: a decoy must not hide itself from the bot.
		local gadgets = workspace:FindFirstChild("BlacklineGadgets")
		if gadgets then
			params:AddToFilter(gadgets)
		end
		geometryCache = params
		geometryCachedAt = now
	end
	return geometryCache :: RaycastParams
end

local function clearLine(from: Vector3, to: Vector3): boolean
	return workspace:Raycast(from, to - from, geometry()) == nil
end

local function enemiesOf(team: Types.TeamName): { Model }
	local list: { Model } = {}
	for _, combatant in MapSystem.combatants() do
		if combatant.team ~= team then
			local humanoid = combatant.model:FindFirstChildOfClass("Humanoid")
			if humanoid and humanoid.Health > 0 then
				table.insert(list, combatant.model)
			end
		end
	end
	-- Enemy decoy holograms (GadgetSystem) draw fire like a real enemy while they last.
	for _, decoy in CollectionService:GetTagged(Gadgets.DECOY_TAG) do
		if decoy:IsA("Model") and decoy.Parent and decoy:GetAttribute("Team") ~= team and decoy:GetAttribute("DissipatedAt") == nil then
			table.insert(list, decoy)
		end
	end
	return list
end

-- A cloaked enemy (Ghost Module) is only noticed up close.
local function hiddenByCloak(enemy: Model, distance: number): boolean
	local untilAt = enemy:GetAttribute(Gadgets.GHOST_UNTIL)
	if typeof(untilAt) ~= "number" or untilAt <= workspace:GetServerTimeNow() then
		return false
	end
	local def = Gadgets.get("ghost_module")
	return distance > (if def and def.revealRange then def.revealRange else 16)
end

local function aimPointOf(model: Model): Vector3?
	local root = model:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position + Vector3.new(0, 1, 0)
	end
	return nil
end

local function acquireTarget(bot: Bot): (Model?, Vector3?)
	local root, head = bot.root :: BasePart, bot.head :: BasePart
	local best: Model? = nil
	local bestPoint: Vector3? = nil
	local bestScore = math.huge
	local cone = math.cos(math.rad(75))
	for _, enemy in enemiesOf(bot.team) do
		local point = aimPointOf(enemy)
		if point then
			local toward = point - head.Position
			local distance = toward.Magnitude
			if distance <= skill().SightRange and distance > 0.1 and not hiddenByCloak(enemy, distance) then
				local inView = distance < 28 or root.CFrame.LookVector:Dot(toward.Unit) > cone
				-- keep the current target unless someone is much closer
				local score = if enemy == bot.target then distance * 0.6 else distance
				if inView and score < bestScore and clearLine(head.Position, point) then
					best, bestPoint, bestScore = enemy, point, score
				end
			end
		end
	end
	return best, bestPoint
end

local function jitter(direction: Vector3, degrees: number): Vector3
	local frame = CFrame.lookAt(Vector3.zero, direction)
	local r = math.rad(degrees) * math.sqrt(math.random())
	local theta = math.random() * 2 * math.pi
	return (frame * CFrame.Angles(r * math.cos(theta), r * math.sin(theta), 0)).LookVector
end

local function shoot(bot: Bot, aimPoint: Vector3, errorDegrees: number, now: number): Instance?
	local head, root = bot.head :: BasePart, bot.root :: BasePart
	if now < bot.reloadUntil or now < bot.nextShot or bot.model == nil then
		return nil
	end
	if bot.ammo <= 0 then
		bot.ammo = Config.Blaster.MagazineSize
		bot.reloadUntil = now + Config.Blaster.ReloadSeconds
		return nil
	end
	bot.ammo -= 1
	bot.burstLeft -= 1
	if bot.burstLeft <= 0 then
		bot.burstLeft = math.random(4, 8)
		bot.nextShot = now + math.random(25, 50) / 100
	else
		bot.nextShot = now + 1 / Config.Blaster.ShotsPerSecond
	end
	local origin = head.Position + root.CFrame.LookVector * 0.5
	local direction = jitter((aimPoint - origin).Unit, errorDegrees)
	return WeaponSystem.npcFire(bot.model :: Model, bot.team, origin, direction)
end

----------------------------------------------------------------------------------------
-- Decisions
----------------------------------------------------------------------------------------

local function onDeck(position: Vector3): boolean
	return math.abs(position.X) <= 16 and math.abs(position.Z) <= 8 and position.Y > 10 and position.Y < 20
end

local function onPlatform(position: Vector3): boolean
	return position.Y > 20 and position.Z > 26 and position.Z < 42
end

-- Returns true when the bot spent this tick shooting a switch.
local function maybeUseSwitch(bot: Bot, now: number): boolean
	if not ArenaSystem.isCoreMode() then
		return false -- the switches only exist on Floodline
	end
	if now < bot.nextSwitchThink then
		return false
	end
	bot.nextSwitchThink = now + 0.5
	local eager = skill().SwitchUse
	local info = CoreSystem.info()
	local head = bot.head :: BasePart

	local function tryTarget(switchModel: Model, chance: number): boolean
		if chance <= 0 or math.random() > chance * eager then
			return false
		end
		local target = switchModel.PrimaryPart
		if target == nil then
			return false
		end
		local hit = workspace:Raycast(head.Position, target.Position - head.Position, geometry())
		if hit and hit.Instance:IsDescendantOf(switchModel) then
			bot.nextShot = 0
			shoot(bot, target.Position, 1, now)
			bot.nextSwitchThink = now + 0.15 -- keep shooting it next tick if it did not take
			return true
		end
		return false
	end

	if State.get("BridgePhase") == "Ready" then
		local crowd, carrierThere = 0, false
		for _, enemy in enemiesOf(bot.team) do
			local point = aimPointOf(enemy)
			if point and onDeck(point) then
				crowd += 1
				if enemy == info.carrierModel then
					carrierThere = true
				end
			end
		end
		local chance = if carrierThere then 0.7 elseif crowd >= 2 then 0.25 else 0
		if tryTarget(MapSystem.refs.bridgeSwitch, chance) then
			return true
		end
	end
	if State.get("ShutterPhase") == "Ready" then
		local held = 0
		for _, enemy in enemiesOf(bot.team) do
			local point = aimPointOf(enemy)
			if point and onPlatform(point) then
				held += 1
			end
		end
		if held > 0 and tryTarget(MapSystem.refs.shutterSwitch, 0.06) then
			return true
		end
	end
	return false
end

-- Team deathmatch: hunt the nearest living enemy; with none alive, push toward their spawn.
local function huntGoal(bot: Bot, now: number): Vector3?
	local root = bot.root :: BasePart
	local best: Vector3? = nil
	local bestDistance = math.huge
	for _, enemy in enemiesOf(bot.team) do
		local point = aimPointOf(enemy)
		if point then
			local distance = (point - root.Position).Magnitude
			if distance < bestDistance then
				best, bestDistance = point, distance
			end
		end
	end
	if best then
		-- Spread the team out a little so they do not all walk the same line.
		return best + bot.escortOffset
	end
	if bot.holdPoint == nil or now > bot.holdUntil then
		local points = ArenaSystem.spawnPoints(if bot.team == "Teal" then "Amber" else "Teal")
		if #points > 0 then
			bot.holdPoint = points[math.random(1, #points)].Position
			bot.holdUntil = now + math.random(10, 18)
		end
	end
	return bot.holdPoint
end

local function chooseGoal(bot: Bot, now: number): Vector3?
	if not ArenaSystem.isCoreMode() then
		return huntGoal(bot, now)
	end
	local info = CoreSystem.info()
	local pad = MapSystem.refs.deposits[bot.team].Position
	if info.carrierModel ~= nil and info.carrierModel == bot.model then
		return pad
	end
	if info.state == "Carried" and info.carrierModel then
		local carrierRoot = info.carrierModel:FindFirstChild("HumanoidRootPart")
		if carrierRoot and carrierRoot:IsA("BasePart") then
			if info.carrierTeam == bot.team then
				return carrierRoot.Position + bot.escortOffset
			end
			return carrierRoot.Position
		end
	end
	if bot.role == "Runner" then
		return info.position
	end
	if bot.holdPoint == nil or now > bot.holdUntil then
		bot.holdPoint = mirrorFor(bot.team, HOLDS[math.random(1, #HOLDS)])
		bot.holdUntil = now + math.random(8, 16)
	end
	return bot.holdPoint
end

----------------------------------------------------------------------------------------
-- Movement
----------------------------------------------------------------------------------------

local function requestPath(bot: Bot, goal: Vector3)
	local root, path = bot.root, bot.path
	if root == nil or path == nil or bot.computing then
		return
	end
	bot.computing = true
	bot.goal = goal
	local generation = bot.generation
	task.spawn(function()
		local ok = pcall(function()
			path:ComputeAsync(root.Position, goal)
		end)
		if bot.generation ~= generation then
			return
		end
		if ok and path.Status == Enum.PathStatus.Success then
			bot.waypoints = path:GetWaypoints()
			bot.waypointIndex = 2
		else
			bot.waypoints = nil
		end
		bot.pathTime = os.clock()
		bot.computing = false
	end)
end

local function follow(bot: Bot, goal: Vector3, now: number)
	local root, humanoid = bot.root :: BasePart, bot.humanoid :: Humanoid
	local lastGoal = bot.goal
	if bot.waypoints == nil or lastGoal == nil or (lastGoal - goal).Magnitude > 6 or now - bot.pathTime > 2.5 then
		requestPath(bot, goal)
	end
	local waypoints = bot.waypoints
	if waypoints and bot.waypointIndex <= #waypoints then
		local waypoint = waypoints[bot.waypointIndex]
		local flat = Vector3.new(waypoint.Position.X - root.Position.X, 0, waypoint.Position.Z - root.Position.Z)
		if flat.Magnitude < 2.5 and math.abs(waypoint.Position.Y - root.Position.Y) < 7 then
			bot.waypointIndex += 1
			waypoint = waypoints[bot.waypointIndex]
		end
		if waypoint then
			if waypoint.Action == Enum.PathWaypointAction.Jump then
				humanoid.Jump = true
			end
			humanoid:MoveTo(waypoint.Position)
			return
		end
	end
	humanoid:MoveTo(goal)
end

local function strafe(bot: Bot, toward: Vector3, now: number)
	local root, humanoid = bot.root :: BasePart, bot.humanoid :: Humanoid
	if now > bot.strafeUntil then
		bot.strafeDir = -bot.strafeDir
		bot.strafeUntil = now + math.random(6, 14) / 10
	end
	local flat = Vector3.new(toward.X - root.Position.X, 0, toward.Z - root.Position.Z)
	if flat.Magnitude > 0.1 then
		root.CFrame = CFrame.lookAt(root.Position, root.Position + flat)
	end
	local right = root.CFrame.RightVector
	local destination = root.Position + right * bot.strafeDir * 6
	-- don't strafe off a ledge
	if workspace:Raycast(destination + Vector3.new(0, 2, 0), Vector3.new(0, -6, 0), geometry()) == nil then
		bot.strafeDir = -bot.strafeDir
		destination = root.Position + right * bot.strafeDir * 6
	end
	humanoid:MoveTo(destination)
end

local function checkStuck(bot: Bot, now: number, wantsToMove: boolean)
	local root, humanoid = bot.root :: BasePart, bot.humanoid :: Humanoid
	if now - bot.lastMoveCheck < 1.5 then
		return
	end
	local moved = (root.Position - bot.lastPos).Magnitude
	bot.lastPos = root.Position
	bot.lastMoveCheck = now
	if wantsToMove and moved < 1.5 then
		bot.stuck += 1
		humanoid.Jump = true
		bot.waypoints = nil -- force a fresh path
		if bot.stuck >= 3 then
			bot.holdPoint = root.Position + Vector3.new(math.random(-12, 12), 0, math.random(-12, 12))
			bot.holdUntil = now + 3
			bot.stuck = 0
		end
	else
		bot.stuck = 0
	end
end

local function step(bot: Bot)
	local root, humanoid = bot.root, bot.humanoid
	if root == nil or humanoid == nil or humanoid.Health <= 0 then
		return
	end
	local now = os.clock()
	local live = State.isCombatLive()

	if not live then
		-- Warmup / pre-match / results: stand easy near the spawn.
		humanoid.AutoRotate = true
		humanoid:MoveTo(root.Position)
		return
	end

	local target, aimPoint = acquireTarget(bot)
	if target ~= bot.target then
		bot.target = target
		bot.targetSince = now
	end
	local info = CoreSystem.info()
	local carrying = info.carrierModel ~= nil and info.carrierModel == bot.model

	-- [MeleeAbilitySystem / StatusSystem] Bots respect the Slowed status like players do:
	-- walk speed x SlowFactor while SlowedUntil (server time) is in the future.
	do
		local factor = 1
		local model = bot.model
		if model then
			local slow = model:GetAttribute("SlowFactor")
			local slowedUntil = model:GetAttribute("SlowedUntil")
			if typeof(slow) == "number" and typeof(slowedUntil) == "number" and slowedUntil > workspace:GetServerTimeNow() then
				factor = math.clamp(slow, 0.1, 1)
			end
		end
		local base = if carrying then Config.Core.CarrierWalkSpeed else Config.Match.WalkSpeed
		local want = base * factor
		if math.abs(humanoid.WalkSpeed - want) > 0.05 then
			humanoid.WalkSpeed = want
		end
	end
	-- [/MeleeAbilitySystem]

	local usedSwitch = (not carrying) and maybeUseSwitch(bot, now)

	local engaging = false
	if not usedSwitch and target and aimPoint then
		local distance = (aimPoint - root.Position).Magnitude
		local reacted = now - bot.targetSince >= skill().ReactionSeconds
		local errorDegrees = skill().AimErrorDegrees * (0.7 + math.min(distance, 120) / 120)
		if carrying then
			local toward = (aimPoint - root.Position).Unit
			if reacted and root.CFrame.LookVector:Dot(toward) > 0.35 then
				shoot(bot, aimPoint, errorDegrees, now)
			end
		else
			engaging = distance <= skill().EngageRange
			if reacted then
				shoot(bot, aimPoint, errorDegrees, now)
			end
		end
	end

	if engaging and aimPoint then
		humanoid.AutoRotate = false
		strafe(bot, aimPoint, now)
		checkStuck(bot, now, false)
	else
		humanoid.AutoRotate = true
		local goal = chooseGoal(bot, now)
		if goal then
			follow(bot, goal, now)
		end
		checkStuck(bot, now, goal ~= nil and (goal - root.Position).Magnitude > 5)
	end
end

brain = function(bot: Bot, generation: number)
	while bot.generation == generation and bot.alive do
		local ok, err = pcall(step, bot)
		if not ok then
			warn("[Crosswire bot]", bot.name, err)
		end
		task.wait(TICK)
	end
end

----------------------------------------------------------------------------------------
-- Roster
----------------------------------------------------------------------------------------

local function botsOn(team: Types.TeamName): { Bot }
	local list: { Bot } = {}
	for _, bot in bots do
		if bot.team == team then
			table.insert(list, bot)
		end
	end
	return list
end

local function humansOn(team: Types.TeamName): number
	local n = 0
	for _, player in Players:GetPlayers() do
		if TeamUtil.teamOf(player) == team then
			n += 1
		end
	end
	return n
end

local function addBot(team: Types.TeamName)
	local teamBots = botsOn(team)
	local bot: Bot = {
		name = pickName(),
		team = team,
		role = if #teamBots % 2 == 0 then "Runner" else "Roamer",
		generation = 0,
		alive = false,
		ammo = Config.Blaster.MagazineSize,
		reloadUntil = 0,
		nextShot = 0,
		burstLeft = 6,
		targetSince = 0,
		nextSwitchThink = 0,
		waypointIndex = 2,
		pathTime = 0,
		computing = false,
		holdUntil = 0,
		escortOffset = Vector3.new(math.random(-8, 8), 0, math.random(-8, 8)),
		strafeDir = if math.random() < 0.5 then -1 else 1,
		strafeUntil = 0,
		lastPos = Vector3.zero,
		lastMoveCheck = 0,
		stuck = 0,
	}
	table.insert(bots, bot)
	spawnBot(bot)
end

local function removeBot(bot: Bot)
	local index = table.find(bots, bot)
	if index then
		table.remove(bots, index)
	end
	despawn(bot) -- the name stays in usedNames: unique for the whole server
end

local function rebalance()
	if not ready then
		return
	end
	local humans = #Players:GetPlayers()
	for _, team in { "Teal", "Amber" } :: { Types.TeamName } do
		local want = 0
		if Config.Bots.Enabled and fillSize > 0 and humans >= Config.Bots.MinHumans then
			want = math.max(0, fillSize - humansOn(team))
		end
		local have = botsOn(team)
		if #have < want then
			for _ = 1, want - #have do
				addBot(team)
			end
		elseif #have > want then
			-- Remove dead or idle bots first; a bot carrying the Core drops it on removal.
			table.sort(have, function(a, b)
				return (if a.alive then 1 else 0) < (if b.alive then 1 else 0)
			end)
			for i = 1, #have - want do
				removeBot(have[i])
			end
		end
	end
end

-- Count of bots per team (for match start rules).
function BotSystem.counts(): (number, number)
	return #botsOn("Teal"), #botsOn("Amber")
end

-- Fresh bodies at the team spawns (match start).
function BotSystem.respawnAll()
	for _, bot in bots do
		spawnBot(bot)
	end
end

function BotSystem.setFill(size: number)
	fillSize = math.clamp(math.floor(size), 0, Config.Match.MaxPlayers // 2)
	rebalance()
end

function BotSystem.setSkill(name: string): boolean
	if Config.Bots.Skills[name] then
		skillName = name
		return true
	end
	return false
end

function BotSystem.describe(): string
	local parts: { string } = { string.format("fill=%d skill=%s", fillSize, skillName) }
	for _, bot in bots do
		local pos = if bot.root then bot.root.Position else Vector3.zero
		table.insert(parts, string.format("%s[%s %s %s hp=%s pos=%d,%d,%d ammo=%d]", bot.name, bot.team, bot.role, if bot.alive then "alive" else "dead", tostring(bot.humanoid and math.floor(bot.humanoid.Health)), pos.X, pos.Y, pos.Z, bot.ammo))
	end
	return table.concat(parts, " ")
end

function BotSystem.start()
	for _, team in { "Teal", "Amber" } :: { Types.TeamName } do
		local ok, model = pcall(buildTemplate, team)
		if ok then
			templates[team] = model
		else
			warn("[Crosswire] could not build bot template:", model)
		end
	end
	ready = templates.Teal ~= nil and templates.Amber ~= nil
	while true do
		local ok, err = pcall(rebalance)
		if not ok then
			warn("[Crosswire] bot rebalance failed:", err)
		end
		task.wait(1)
	end
end

return BotSystem
