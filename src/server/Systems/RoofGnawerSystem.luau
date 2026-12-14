--!strict
-- [RoofGnawer] [DragonV2] The dragon encounter: defeat it, claim it, ride it. One system, two maps:
--   Monastery  Encounters.RoofGnawer (no Variant attribute) -> "default" stone Roof Gnawer. No FlightPoints:
--              the flight lane is generated inside AirspaceZone.
--   Ashwater   Encounters.RoofGnawer (Variant = "basalt", ClawSnatch = true) -> the Ash Dragon, with the
--              authored FlightPoints FP1..n, Entrance and Exit. Shorter cooldowns, harder hits, Claw Snatch.
-- Spec, numbers, contract and Studio tests: docs/blackline/DRAGON_V2.md. Tuning:
-- src/shared/Encounters/DragonConfig.luau. Code: this file (spawn, damage, defeat, claim, remotes, dev) and
-- Systems/Dragon/DragonCore (shared state + helpers), DragonWild (AI + 5 moves), DragonRide (ride + mounted HP
-- + 6 skills), DragonBench (/cwdragon bench).
--
-- Anchors (map contract): <active arena>.Encounters.RoofGnawer with Parts Perch, CourtyardZone,
-- AirspaceZone, LandingPad, RestSpot; optional Folder FlightPoints (Parts FP1..FPn), Parts Entrance / Exit;
-- folder attributes Variant ("default" | "basalt") and ClawSnatch (bool). No folder = dormant on that map.
-- Round: spawns once per MatchIndex when the match reaches PreMatch / Active (flies in from Entrance when
-- there is one); PostMatch, Waiting or an arena change clear everything (rider set down, victim released).
--
-- Damage to the dragon only comes through WeaponSystem's validated hit resolution (world handler on the
-- hitboxes): players' shots and melee with the shooter, bots' shots with their model (4th argument). Every
-- validated hit counts for that team. Wild scale: perched x0.5, flying x0.75, exposed (glowing throat after a
-- major attack) x2 on every hitbox and x3 on HitboxThroat.
-- Defeat: glides to RestSpot. The team with the most validated damage (tie: the final hit's team) gets
-- Claim.WindowSeconds. A claim is a Claim.HoldSeconds hold at the saddle (DragonAction "Claim" starts it,
-- "ClaimCancel" stops it); any damage to the holder, leaving the saddle, dying or being downed breaks it.
-- The first hold to finish mounts; at most one claim per round. Unclaimed: it flies off for the round.
--
-- Remotes: DragonAction(action, skillId?, aim?) [Claim | ClaimCancel | Dismount | Skill | Flame (= Skill
-- breath)], DragonControl(pos, yaw) unreliable, DragonFx(kind, model, a, b) server -> client.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local ArenaSystem = require(script.Parent.ArenaSystem)
local MapSystem = require(script.Parent.MapSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)
local ReviveSystem = require(script.Parent.ReviveSystem)
local VehicleSystem = require(script.Parent.VehicleSystem)
local RoofGnawerModel = require(script.Parent.Parent.Map.RoofGnawerModel)
local Core = require(script.Parent.Dragon.DragonCore)
local Wild = require(script.Parent.Dragon.DragonWild)
local Ride = require(script.Parent.Dragon.DragonRide)
local Bench = require(script.Parent.Dragon.DragonBench)

local RoofGnawerSystem = {}

type Anchors = Core.Anchors
type Dragon = Core.Dragon
type Hold = Core.Hold

local DC = Core.Config
local WILD = DC.Wild
local CLAIM = DC.Claim
local LANE = DC.Lane
local CFG = Config.RoofGnawer
local state = Core.state

local spawnedMatch: number? = nil
local actionWindows: { [Player]: { at: number, count: number } } = {}
local AIR_PHASES = { Arriving = true, Flying = true, Snatching = true, Return = true, Pounce = true }
local PERCH_PHASES = { Perched = true, Crouch = true }

-- Anchors -----------------------------------------------------------------------------------------------

local function pointNumber(name: string): number
	return tonumber(string.match(name, "%d+") or "") or 1e6
end

-- The authored lane (FlightPoints/FP1..n) or, without one, points on an ellipse inside AirspaceZone with
-- room for the body.
local function lanePoints(folder: Instance, airspace: BasePart, perch: BasePart): ({ Vector3 }, boolean)
	local authored: { BasePart } = {}
	local fp = folder:FindFirstChild("FlightPoints")
	if fp then
		for _, child in fp:GetChildren() do
			if child:IsA("BasePart") then
				table.insert(authored, child)
			end
		end
	end
	if #authored > 0 then
		table.sort(authored, function(a: BasePart, b: BasePart): boolean
			return pointNumber(a.Name) < pointNumber(b.Name)
		end)
		local list: { Vector3 } = {}
		for _, p in authored do
			table.insert(list, p.Position)
		end
		return list, true
	end
	local list: { Vector3 } = {}
	local half = airspace.Size / 2
	local height = -half.Y + airspace.Size.Y * LANE.HeightShare
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	overlap.FilterDescendantsInstances = Core.geometryParams({ folder }).FilterDescendantsInstances
	overlap.RespectCanCollide = true
	for i = 1, LANE.GeneratedPoints do
		local a = (i - 1) / LANE.GeneratedPoints * 2 * math.pi
		local local3 =
			Vector3.new(math.cos(a) * half.X * LANE.RadiusShare, height, math.sin(a) * half.Z * LANE.RadiusShare)
		local p = airspace.CFrame:PointToWorldSpace(local3)
		if #workspace:GetPartBoundsInRadius(p, LANE.Clearance, overlap) == 0 then
			table.insert(list, p)
		end
	end
	if #list == 0 then
		table.insert(list, perch.Position + Vector3.new(0, 8, 0))
	end
	return list, false
end

local function anchorsIn(folder: Instance): Anchors?
	local function part(name: string): BasePart?
		local p = folder:FindFirstChild(name)
		return if p and p:IsA("BasePart") then p else nil
	end
	local perch, courtyard, airspace, pad, rest =
		part("Perch"), part("CourtyardZone"), part("AirspaceZone"), part("LandingPad"), part("RestSpot")
	if not (perch and courtyard and airspace and pad and rest) then
		return nil
	end
	local variantAttr = folder:GetAttribute("Variant")
	local variant = if variantAttr == "basalt" then "basalt" else "default"
	local snatchAttr = folder:GetAttribute("ClawSnatch")
	local clawSnatch = if typeof(snatchAttr) == "boolean" then snatchAttr else DC.variant(variant).clawSnatch
	local points, authored = lanePoints(folder, airspace, perch)
	return {
		folder = folder,
		perch = perch,
		courtyard = courtyard,
		airspace = airspace,
		pad = pad,
		rest = rest,
		entrance = part("Entrance"),
		exit = part("Exit"),
		flightPoints = points,
		authoredLane = authored,
		variant = variant,
		clawSnatch = clawSnatch,
		temporary = nil,
	}
end

local function activeFolder(): Instance?
	local arena = ArenaSystem.active()
	if arena == nil then
		return nil
	end
	local encounters = arena.model:FindFirstChild("Encounters")
	return if encounters then encounters:FindFirstChild("RoofGnawer") else nil
end

local warned: { [Instance]: boolean } = {}
local function activeAnchors(): Anchors?
	local folder = activeFolder()
	if folder == nil then
		return nil
	end
	local anchors = anchorsIn(folder)
	if anchors == nil and not warned[folder] then
		warned[folder] = true
		warn(
			"[RoofGnawer] Encounters.RoofGnawer is missing Perch / CourtyardZone / AirspaceZone / LandingPad / RestSpot; dormant"
		)
	end
	return anchors
end

-- Wild damage -------------------------------------------------------------------------------------------

local function claimTeamOf(d: Dragon): string?
	local teal, amber = d.damage.Teal or 0, d.damage.Amber or 0
	if teal > amber then
		return "Teal"
	elseif amber > teal then
		return "Amber"
	end
	return if teal > 0 then d.lastHitTeam else nil
end

local function breakHold(d: Dragon, why: string)
	local hold = d.hold
	if hold == nil then
		return
	end
	d.hold = nil
	d.model:SetAttribute("ClaimHolderId", nil)
	d.model:SetAttribute("ClaimHoldEndsAt", nil)
	Core.notify(hold.player, "DragonClaimError", "Claim interrupted: " .. why)
end

local function defeat(d: Dragon)
	if not DC.FightPhases[d.phase] then
		return
	end
	d.token += 1
	local token = d.token
	Wild.releaseSnatch(d, "cancel")
	Core.clearTelegraphs(d)
	Core.clearCircle(d)
	for _, key in { "RecoveryEndsAt", "ExposedUntil", "MoveId", "MovePhase" } do
		d.model:SetAttribute(key, nil)
	end
	d.exposedUntil = 0
	d.health = 0
	d.model:SetAttribute("Health", 0)
	Core.setHitboxes(d, false)
	local team = claimTeamOf(d)
	d.claimTeam = team
	Core.setPhase(d, "Defeated")
	Core.fx(d, "Roar")
	Core.fx(d, "Screech") -- older clients
	task.spawn(function()
		local rest = d.anchors.rest
		local point = Core.standPoint(rest, d.model)
		local look = Core.flat(rest.CFrame.LookVector)
		local restYaw = if look then Core.yawOf(look) else d.yaw
		if not Core.glide(d, token, d.model:GetPivot(), Core.pivotAt(point, restYaw), WILD.DefeatFlightSeconds, 5) then
			return
		end
		d.position = point
		d.model:SetAttribute("WingsFolded", true)
		local name = d.look.displayName
		if team == nil then
			Core.notifyMatch("DragonDown", string.format("The %s is down, but no team earned it.", name))
			if Core.sleep(d, token, 2) then
				Core.depart(d, "unclaimed")
			end
			return
		end
		local t = Core.now()
		d.claimOpenedAt = t
		d.claimEndsAt = t + CLAIM.WindowSeconds
		d.model:SetAttribute("ClaimTeam", team)
		d.model:SetAttribute("ClaimEndsAt", d.claimEndsAt)
		Core.setPhase(d, "Claimable")
		Core.notifyMatch(
			"DragonDown",
			string.format(
				"%s down! %s has %d s to claim it: hold Claim at the saddle for %d s.",
				name,
				Core.teamLabel(team),
				CLAIM.WindowSeconds,
				CLAIM.HoldSeconds
			)
		)
		-- Open until the window ends; a hold that started in time may still finish after it.
		while Core.alive(d, token) and d.phase == "Claimable" and not d.claimed do
			if Core.now() >= d.claimEndsAt and d.hold == nil then
				Core.depart(d, "unclaimed")
				return
			end
			task.wait(0.1)
		end
	end)
end

-- A validated hit on the hitboxes. `team` = the attacker's team (nil: no credit).
local function wildHit(d: Dragon, instance: Instance, amount: number, team: string?, attacker: Instance?)
	if not DC.FightPhases[d.phase] or not Core.fightLive() or d.health <= 0 then
		return
	end
	if d.benchTally then
		d.benchTally(amount, attacker, instance)
		return
	end
	local scale: number
	if Core.now() < d.exposedUntil then
		scale = WILD.ExposedDamageMultiplier * (if instance.Name == "HitboxThroat" then WILD.ThroatMultiplier else 1)
	elseif PERCH_PHASES[d.phase] then
		scale = WILD.PerchDamageScale
	elseif AIR_PHASES[d.phase] then
		scale = WILD.AirDamageScale
	else
		scale = 1
	end
	local dealt = math.min(d.health, amount * scale)
	d.health -= dealt
	d.model:SetAttribute("Health", math.max(0, math.floor(d.health + 0.5)))
	if team then
		d.damage[team] = (d.damage[team] or 0) + dealt
		d.lastHitTeam = team
		d.model:SetAttribute("Damage" .. team, math.floor(d.damage[team] + 0.5))
	end
	if attacker and attacker:IsA("Model") then
		local t = Core.now()
		local r = d.recent[attacker]
		if r == nil or t - r.at > WILD.TargetRecentSeconds then
			d.recent[attacker] = { amount = dealt, at = t }
		else
			r.amount += dealt
			r.at = t
		end
	end
	if d.health <= 0 then
		defeat(d)
	end
end

-- WeaponSystem world handler: hits on the hitboxes (players' shots / melee and bots' shots).
local function onWorldHit(instance: Instance, amount: number, shooter: Player?, shooterModel: Model?): boolean
	local d = state.dragon
	if d == nil or not instance:IsDescendantOf(d.model) then
		return false
	end
	if typeof(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return true
	end
	local team: string? = nil
	local attacker: Instance? = nil
	if shooter then
		team = TeamUtil.teamOf(shooter)
		attacker = shooter.Character
	elseif shooterModel then
		local attr = shooterModel:GetAttribute("CrosswireTeam")
		team = if typeof(attr) == "string" then attr else nil
		attacker = shooterModel
	end
	if d.rider then
		Ride.mountedHit(d, amount, team, attacker, instance)
		return true
	end
	wildHit(d, instance, amount, team, attacker)
	return true -- the body stops the shot whatever phase it is in
end

-- Claim ----------------------------------------------------------------------------------------------------

type Claimant = { player: Player?, character: Model, humanoid: Humanoid, root: BasePart, team: string }

-- Everything a claim needs, re-checked at the start and the end of the hold.
local function claimCheck(d: Dragon, claimant: Player | Model): (Claimant?, string)
	if d.claimed or d.rider ~= nil then
		return nil, "Another rider claimed the dragon first."
	end
	if d.phase ~= "Claimable" then
		return nil, "The dragon can't be claimed right now."
	end
	local player: Player? = nil
	local character: Model? = nil
	local team: string? = nil
	if claimant:IsA("Player") then
		local asPlayer = claimant :: Player
		player = asPlayer
		character = asPlayer.Character
		team = TeamUtil.teamOf(asPlayer)
		if not Core.inMatch(asPlayer) then
			return nil, "Only players in the match can claim the dragon."
		end
		if VehicleSystem.isRiding(asPlayer) then
			return nil, "Get off the bike first."
		end
	elseif claimant:IsA("Model") then
		character = claimant :: Model
		local attr = character:GetAttribute("CrosswireTeam")
		team = if typeof(attr) == "string" then attr else nil
	end
	if team == nil or team ~= d.claimTeam then
		return nil, string.format("Only %s can claim the dragon.", Core.teamLabel(d.claimTeam))
	end
	if character == nil then
		return nil, "You must be alive to claim the dragon."
	end
	local body = character :: Model
	local humanoid = body:FindFirstChildOfClass("Humanoid")
	local root = body:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or humanoid.Health <= 0 or root == nil or not root:IsA("BasePart") then
		return nil, "You must be alive to claim the dragon."
	end
	if body:GetAttribute("Downed") or body:GetAttribute("BellvineHeld") or body:GetAttribute("DragonSnatched") then
		return nil, "You can't claim the dragon right now."
	end
	if humanoid.Sit or humanoid.SeatPart ~= nil then
		return nil, "You're already riding something."
	end
	return { player = player, character = body, humanoid = humanoid, root = root :: BasePart, team = team :: string },
		"ok"
end

-- Starts the hold. Returns (true, "hold") or (false, why).
local function startClaim(d: Dragon, claimant: Player | Model): (boolean, string)
	local c, why = claimCheck(d, claimant)
	if c == nil then
		return false, why
	end
	local t = Core.now()
	if t >= d.claimEndsAt then
		return false, "The claim window is over."
	end
	local holding = d.hold
	if holding then
		if holding.character == c.character then
			return true, "hold" -- already holding
		end
		return false, string.format("%s is already claiming the dragon.", holding.character.Name)
	end
	-- From the ClaimPoint (standing height under the saddle), scaled with the body: the saddle itself can sit
	-- high on a big kit.
	if (c.root.Position - Core.claimPoint(d)).Magnitude > CLAIM.Distance * Core.sizeFactor(d) then
		return false, "Get closer to the saddle."
	end
	local armor = c.character:GetAttribute("Armor")
	local hold: Hold = {
		player = c.player,
		character = c.character,
		humanoid = c.humanoid,
		root = c.root,
		team = c.team,
		endsAt = t + CLAIM.HoldSeconds,
		lastHealth = c.humanoid.Health,
		lastArmor = if typeof(armor) == "number" then armor else 0,
	}
	d.hold = hold
	d.model:SetAttribute("ClaimHolderId", if c.player then c.player.UserId else -1)
	d.model:SetAttribute("ClaimHoldEndsAt", hold.endsAt)
	Core.notify(c.player, "DragonClaim", string.format("Claiming... stay at the saddle for %d s.", CLAIM.HoldSeconds))
	return true, "hold"
end

-- Heartbeat: break the hold on damage / distance / death; mount when it completes.
local function holdStep()
	local d = state.dragon
	local hold = if d then d.hold else nil
	if d == nil or hold == nil then
		return
	end
	if d.phase ~= "Claimable" or d.claimed then
		breakHold(d, "the dragon moved")
		return
	end
	local humanoid = hold.humanoid
	local character = hold.character
	if character.Parent == nil or humanoid.Health <= 0 or hold.root.Parent == nil then
		breakHold(d, "you died")
		return
	end
	if hold.player and hold.player.Parent ~= Players then
		breakHold(d, "left")
		return
	end
	if character:GetAttribute("Downed") or character:GetAttribute("DragonSnatched") then
		breakHold(d, "you were downed")
		return
	end
	if humanoid.Health < hold.lastHealth - 0.01 then
		breakHold(d, "you took damage")
		return
	end
	hold.lastHealth = math.max(hold.lastHealth, humanoid.Health)
	local armor = character:GetAttribute("Armor")
	local armorNow = if typeof(armor) == "number" then armor else 0
	if armorNow < hold.lastArmor - 0.01 then
		breakHold(d, "you took damage")
		return
	end
	hold.lastArmor = math.max(hold.lastArmor, armorNow)
	if (hold.root.Position - Core.claimPoint(d)).Magnitude > CLAIM.BreakDistance * Core.sizeFactor(d) then
		breakHold(d, "you left the saddle")
		return
	end
	if Core.now() >= hold.endsAt then
		local claimant: Player | Model = if hold.player then hold.player else character
		d.hold = nil
		d.model:SetAttribute("ClaimHolderId", nil)
		d.model:SetAttribute("ClaimHoldEndsAt", nil)
		local c, why = claimCheck(d, claimant)
		if c == nil then
			Core.notify(hold.player, "DragonClaimError", why)
			return
		end
		Ride.mount(d, c.player, c.character, c.humanoid, c.team)
	end
end

-- Spawn / clear ------------------------------------------------------------------------------------------

local function clear(reason: string)
	local d = state.dragon
	if d == nil then
		return
	end
	if d.rider then
		Ride.endRide(d, if reason == "left" then "left" else "reset")
	end
	Wild.releaseSnatch(d, "cancel")
	breakHold(d, "round over")
	Core.clearTelegraphs(d)
	Core.destroy(d)
end

local function dragonParent(anchors: Anchors): Instance
	if anchors.temporary then
		return anchors.temporary
	end
	-- Shots hit the hitboxes; every "is this a wall?" query skips this folder (see DragonCore header).
	local gadgets = workspace:FindFirstChild("BlacklineGadgets")
	if gadgets then
		return gadgets
	end
	return anchors.folder.Parent or anchors.folder
end

local function spawnDragon(anchors: Anchors, variantOverride: string?): Dragon
	clear("respawn")
	local variant = variantOverride or anchors.variant
	-- Body inset is opt-in per arena (zone BodyInset attribute, else the arena's own variant: Monastery 1,
	-- Ashwater 0), read before a dev override swaps the variant. Core.clampAir, DragonWild.pounce and the
	-- client read the model attributes.
	local airShare = DC.zoneInset(anchors.airspace, anchors.variant)
	local courtShare = DC.zoneInset(anchors.courtyard, anchors.variant)
	if variant ~= anchors.variant then
		-- A dev override (/cwdragon spawn <variant> on another arena): take Claw Snatch from the chosen
		-- variant, not the arena folder (Ashwater's ClawSnatch=true must not reach a Roof Gnawer test).
		anchors = table.clone(anchors)
		anchors.variant = variant
		anchors.clawSnatch = DC.variant(variant).clawSnatch
	end
	local look = DC.variant(variant)
	local perch = anchors.perch
	local point = Core.standPoint(perch)
	local perchLook = Core.flat(perch.CFrame.LookVector)
	local yaw = if perchLook then Core.yawOf(perchLook) else 0
	local perchPivot = Core.pivotAt(point, yaw)
	local startPivot = perchPivot
	local entrance = anchors.entrance
	if entrance then
		local toPerch = Core.flat(point - entrance.Position)
		startPivot = Core.pivotAt(entrance.Position, if toPerch then Core.yawOf(toPerch) else yaw)
	end
	local model = RoofGnawerModel.build(startPivot, variant)
	local seat = model:FindFirstChild("Seat") :: Seat
	model:SetAttribute("Variant", variant)
	model:SetAttribute("ClawSnatch", anchors.clawSnatch)
	model:SetAttribute("MaxHealth", WILD.MaxHealth)
	model:SetAttribute("Health", WILD.MaxHealth)
	model:SetAttribute("WingsFolded", false)
	model:SetAttribute("AirCFrame", anchors.airspace.CFrame)
	model:SetAttribute("AirSize", anchors.airspace.Size)
	model:SetAttribute("AirMargin", CFG.AirspaceMargin)
	model:SetAttribute("AirBodyShare", airShare)
	model:SetAttribute("CourtBodyShare", courtShare)
	state.serial += 1
	local arena = ArenaSystem.active()
	local d: Dragon = {
		serial = state.serial,
		model = model,
		seat = seat,
		anchors = anchors,
		variant = variant,
		look = look,
		lava = Core.collectLava(if arena then arena.model else nil),
		phase = "",
		where = if entrance then "air" else "perch",
		health = WILD.MaxHealth,
		token = 0,
		damage = { Teal = 0, Amber = 0 },
		lastHitTeam = nil,
		recent = {},
		exposedUntil = 0,
		passive = false,
		frozen = false,
		benchTally = nil,
		forcedMove = nil,
		forcedTarget = nil,
		groundMoves = 0,
		moveReadyAt = {},
		snatch = nil,
		claimTeam = nil,
		claimOpenedAt = 0,
		claimEndsAt = 0,
		claimed = false,
		hold = nil,
		rider = nil,
		rideEndsAt = 0,
		autopilot = false,
		crashing = false,
		crashTarget = Vector3.zero,
		crashEndsAt = 0,
		mountedHealth = 0,
		recoveryUntil = 0,
		ready = {},
		sightUsed = false,
		busyUntil = 0,
		motionUntil = 0,
		benchHold = false,
		burns = {},
		breathing = false,
		scanned = {},
		perchPivot = perchPivot,
		padPoint = Vector3.zero,
		position = startPivot.Position,
		yaw = Core.yawOf(startPivot.LookVector),
		updatedAt = Core.now(),
		budget = 0,
		verticalBudget = 0,
		correctSeq = 0,
		controlCount = 0,
		controlWindow = os.clock(),
		blockClock = 0,
		idSeq = 0,
		telegraphs = {},
		lastReport = {},
	}
	d.padPoint = Core.standPoint(anchors.pad, model)
	model:SetAttribute("PadPoint", d.padPoint)
	model.Parent = dragonParent(anchors)
	CollectionService:AddTag(model, Core.TAG)
	state.dragon = d
	Core.setPhase(d, if entrance then "Arriving" else "Perched")
	task.spawn(Wild.run, d, d.token, entrance ~= nil)
	return d
end

local function ensureSpawned()
	if not CFG.Enabled then
		return
	end
	local index = State.get("MatchIndex")
	local key = if typeof(index) == "number" then index else -1
	if spawnedMatch ~= nil and spawnedMatch == key then
		return -- once per round (MatchIndex), however the phases move
	end
	local anchors = activeAnchors()
	if anchors == nil then
		return
	end
	spawnedMatch = key
	spawnDragon(anchors)
end

local function onPhase(phase: any)
	if phase == "PostMatch" or phase == "Waiting" then
		clear("round")
	elseif phase == "PreMatch" or phase == "Active" or phase == "SuddenDeath" then
		ensureSpawned()
	end
end

-- Remotes -------------------------------------------------------------------------------------------------

local function rateOk(player: Player): boolean
	local clock = os.clock()
	local window = actionWindows[player]
	if window == nil or clock - window.at > 1 then
		window = { at = clock, count = 0 }
		actionWindows[player] = window
	end
	local w = window :: { at: number, count: number }
	w.count += 1
	return w.count <= DC.Flight.ActionRate
end

local function onAction(player: Player, action: any, skillId: any, aim: any)
	if typeof(action) ~= "string" or #action > 16 or not rateOk(player) then
		return
	end
	local d = state.dragon
	if d == nil then
		return
	end
	if action == "Claim" then
		local ok, message = startClaim(d, player)
		if not ok then
			Core.notify(player, "DragonClaimError", message)
		end
	elseif action == "ClaimCancel" then
		if d.hold and d.hold.player == player then
			breakHold(d, "released")
		end
	elseif action == "Dismount" then
		if d.rider and d.rider.player == player and not d.crashing then
			Ride.endRide(d, "dismount")
		end
	elseif action == "Skill" or action == "Flame" then
		local id = if action == "Flame" then "breath" else skillId
		if typeof(id) ~= "string" or table.find(DC.SkillIds, id) == nil then
			return
		end
		if aim ~= nil and typeof(aim) ~= "Vector3" then
			aim = nil
		end
		Ride.requestSkill(d, player, id, aim)
	end
end

local function riderIs(player: Player): Dragon?
	local d = state.dragon
	if d and d.rider and d.rider.player == player then
		return d
	end
	return nil
end

local function onPlayerGone(player: Player, reason: string)
	local d = state.dragon
	if d == nil then
		return
	end
	if d.rider and d.rider.player == player then
		Ride.endRide(d, reason)
	end
	if d.hold and d.hold.player == player then
		breakHold(d, reason)
	end
	if d.snatch and d.snatch.player == player then
		Wild.releaseSnatch(d, if reason == "died" then "died" else "cancel")
	end
end

-- Heartbeat: ride step, claim hold, snatch safety net.
local function step(dt: number)
	Ride.step(dt)
	holdStep()
	local d = state.dragon
	if d and d.snatch and d.phase ~= "Snatching" then
		Wild.releaseSnatch(d, "cancel")
	end
end

-- Public -------------------------------------------------------------------------------------------------

function RoofGnawerSystem.isRiding(player: Player): boolean
	return riderIs(player) ~= nil
end

function RoofGnawerSystem.reset()
	clear("reset")
end

function RoofGnawerSystem.init()
	Net.event("DragonAction").OnServerEvent:Connect(onAction)
	Net.unreliable("DragonControl").OnServerEvent:Connect(Ride.onControl)
	WeaponSystem.addWorldHandler(onWorldHit)
	WeaponSystem.setShieldHook(Ride.shieldHit)
	TeamSystem.CharacterDied:Connect(function(player: Player)
		onPlayerGone(player, "died")
	end)
	ReviveSystem.Downed:Connect(function(player: Player)
		onPlayerGone(player, "downed")
	end)
	local function watch(player: Player)
		player:GetAttributeChangedSignal("FlowState"):Connect(function()
			if player:GetAttribute("FlowState") ~= "InMatch" then
				onPlayerGone(player, "left")
			end
		end)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		onPlayerGone(player, "left")
		actionWindows[player] = nil
	end)
	RunService.Heartbeat:Connect(step)
end

function RoofGnawerSystem.start()
	State.changed("Phase", onPhase)
	State.changed("ArenaId", function()
		clear("arena")
		spawnedMatch = nil
		onPhase(State.get("Phase"))
	end)
	onPhase(State.get("Phase"))
	-- Arenas can stream their Encounters folder in after the phase change: look again for a while.
	task.spawn(function()
		while true do
			task.wait(2)
			if state.dragon == nil then
				local phase = State.get("Phase")
				if phase == "PreMatch" or phase == "Active" or phase == "SuddenDeath" then
					ensureSpawned()
				end
			end
		end
	end)
end

-- Dev (Studio only, through DevCommands /cwdragon) -----------------------------------------------------

local function rootOf(player: Player?): BasePart?
	local character = if player then player.Character else nil
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root else nil
end

local function parseTeam(word: string?, player: Player?): string?
	local w = string.lower(word or "")
	if w == "teal" or w == "blue" then
		return "Teal"
	elseif w == "amber" or w == "red" then
		return "Amber"
	elseif w == "me" or w == "" then
		return TeamUtil.teamOf(player)
	end
	return nil
end

local function devDummy(team: string, name: string, position: Vector3): Model
	-- One of each: an old dummy (possibly on the other team from an earlier round) would confuse tests.
	local old = MapSystem.dummies:FindFirstChild(name)
	while old do
		old:Destroy()
		old = MapSystem.dummies:FindFirstChild(name)
	end
	local dummy =
		Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15)
	dummy.Name = name
	dummy:SetAttribute("CrosswireTeam", team)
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

-- Temporary anchors around the player (any map), for testing without the Monastery / Ashwater.
local function devAnchors(player: Player?, variant: string): Anchors?
	local root = rootOf(player)
	if root == nil then
		return nil
	end
	local hit = workspace:Raycast(root.Position, Vector3.new(0, -20, 0), Core.geometryParams())
	local ground = if hit then hit.Position else root.Position - Vector3.new(0, 3, 0)
	local flatLook = Core.flat(root.CFrame.LookVector) or Vector3.new(0, 0, -1)
	local basis = CFrame.lookAt(ground, ground + flatLook)
	local holder = Instance.new("Folder")
	holder.Name = "RoofGnawerDevAnchors"
	local folder = Instance.new("Folder")
	folder.Name = "RoofGnawer"
	folder:SetAttribute("Variant", variant)
	folder.Parent = holder
	local function part(name: string, size: Vector3, cf: CFrame, visible: boolean, collide: boolean): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = cf
		p.Anchored = true
		p.CanCollide = collide
		p.CanQuery = collide
		p.CanTouch = false
		p.Transparency = if visible then 0 else 1
		p.Parent = folder
		return p
	end
	local pillar = part("DevPerchPillar", Vector3.new(6, 12, 6), basis * CFrame.new(0, 6, -30), true, true)
	pillar.Color = Color3.fromRGB(90, 88, 96)
	part("Perch", Vector3.new(1, 1, 1), basis * CFrame.new(0, 12.5, -30) * CFrame.Angles(0, math.pi, 0), false, false)
	part("CourtyardZone", Vector3.new(90, 4, 90), basis * CFrame.new(0, 2, -10), false, false)
	part("AirspaceZone", Vector3.new(110, 60, 110), basis * CFrame.new(0, 30, -10), false, false)
	local pad = part(
		"LandingPad",
		Vector3.new(0.4, 14, 14),
		basis * CFrame.new(0, 0.2, 14) * CFrame.Angles(0, 0, math.rad(90)),
		true,
		true
	)
	pad.Shape = Enum.PartType.Cylinder
	pad.Color = CFG.CircleColor
	part("RestSpot", Vector3.new(1, 1, 1), basis * CFrame.new(0, 0.5, -12), false, false)
	holder.Parent = workspace
	local anchors = anchorsIn(folder)
	if anchors then
		anchors.temporary = holder
	end
	return anchors
end

local function describe(d: Dragon?): string
	if d == nil then
		local anchors = activeAnchors()
		return string.format(
			"no dragon (arena anchors: %s%s, spawnedMatch=%s, devLive=%s)",
			if anchors then "yes" else "no",
			if anchors
				then string.format(
					" variant=%s lane=%d %s",
					anchors.variant,
					#anchors.flightPoints,
					if anchors.authoredLane then "authored" else "generated"
				)
				else "",
			tostring(spawnedMatch),
			tostring(state.devLive)
		)
	end
	local rider = d.rider
	local t = Core.now()
	local parts = {
		string.format(
			"%s (%s) phase=%s where=%s body=%.1f size=%.2f claw=%s",
			d.look.displayName,
			d.variant,
			d.phase,
			d.where,
			Core.halfLength(d) * 2,
			Core.sizeFactor(d),
			tostring(d.anchors.clawSnatch)
		),
		string.format("wild hp=%.0f/%d exposed=%.1fs", d.health, WILD.MaxHealth, math.max(0, d.exposedUntil - t)),
		string.format(
			"dmg Teal=%.0f Amber=%.0f lastHit=%s claimTeam=%s claimed=%s",
			d.damage.Teal or 0,
			d.damage.Amber or 0,
			tostring(d.lastHitTeam),
			tostring(d.claimTeam),
			tostring(d.claimed)
		),
		string.format(
			"hold=%s snatch=%s lane=%d",
			if d.hold then d.hold.character.Name else "none",
			if d.snatch then d.snatch.victim.Name else "none",
			#d.anchors.flightPoints
		),
	}
	if rider then
		local ready: { string } = {}
		for _, id in DC.SkillIds do
			table.insert(ready, string.format("%s=%.1f", id, math.max(0, (d.ready[id] or 0) - t)))
		end
		table.insert(
			parts,
			string.format(
				"rider=%s team=%s mountedHp=%.0f/%d rideLeft=%.1f autopilot=%s crashing=%s recovery=%.1f sightUsed=%s blocked=%s ready[%s]",
				if rider.player then rider.player.Name else rider.character.Name,
				rider.team,
				d.mountedHealth,
				DC.Mounted.MaxHealth,
				d.rideEndsAt - t,
				tostring(d.autopilot),
				tostring(d.crashing),
				math.max(0, d.recoveryUntil - t),
				tostring(d.sightUsed),
				tostring(Ride.blockReason(d)),
				table.concat(ready, " ")
			)
		)
	end
	table.insert(parts, string.format("live=%s devLive=%s", tostring(State.isCombatLive()), tostring(state.devLive)))
	return table.concat(parts, " | ")
end

local function waitForPhase(d: Dragon, phase: string, seconds: number): boolean
	local untilT = os.clock() + seconds
	while os.clock() < untilT do
		if state.dragon ~= d then
			return false
		end
		if d.phase == phase then
			return true
		end
		task.wait(0.1)
	end
	return d.phase == phase
end

local function devDefeat(d: Dragon, team: string, tie: boolean): string
	if not DC.FightPhases[d.phase] then
		return "dragon is not fighting (phase " .. d.phase .. "); /cwdragon spawn first"
	end
	local other = TeamUtil.other(team :: any)
	d.damage[team] = 300
	d.damage[other] = if tie then 300 else 100
	d.lastHitTeam = team
	d.model:SetAttribute("DamageTeal", d.damage.Teal)
	d.model:SetAttribute("DamageAmber", d.damage.Amber)
	defeat(d)
	return string.format(
		"defeated: Teal=%d Amber=%d lastHit=%s -> claim team %s",
		d.damage.Teal,
		d.damage.Amber,
		team,
		tostring(d.claimTeam)
	)
end

local function ensureClaimable(player: Player?, team: string): (Dragon?, string?)
	local d = state.dragon
	if d == nil then
		return nil, "no dragon; /cwdragon spawn first"
	end
	if d.phase ~= "Claimable" then
		if DC.FightPhases[d.phase] then
			devDefeat(d, team, false)
		end
		if not waitForPhase(d, "Claimable", WILD.DefeatFlightSeconds + 3) then
			return nil, "dragon did not become claimable (phase " .. d.phase .. ")"
		end
	end
	local root = rootOf(player)
	if root then
		-- Beside the body at standing height (the saddle can sit well above the floor on an imported kit).
		local point = Core.claimPoint(d)
		root.CFrame = CFrame.new(point + d.seat.CFrame.RightVector * (4 * Core.sizeFactor(d)) + Vector3.new(0, 0.5, 0))
	end
	return d, nil
end

-- Waits for a hold to finish (or break). Returns a report.
local function waitHold(d: Dragon): string
	local untilT = os.clock() + CLAIM.HoldSeconds + 1
	while os.clock() < untilT and d.hold ~= nil do
		task.wait(0.1)
	end
	if d.rider then
		return "MOUNTED: rider=" .. d.rider.character.Name
	end
	return "hold did not finish (phase " .. d.phase .. ")"
end

function RoofGnawerSystem.dev(player: Player?, args: { string }): string
	local sub = string.lower(args[2] or "state")
	local d = state.dragon
	if sub == "state" then
		return describe(d)
	elseif sub == "spawn" then
		local w3, w4 = string.lower(args[3] or ""), string.lower(args[4] or "")
		local here = w3 == "here" or w4 == "here"
		local variant: string? = if w3 == "basalt" or w4 == "basalt"
			then "basalt"
			elseif w3 == "default" or w4 == "default" then "default"
			else nil
		local anchors = if here then devAnchors(player, variant or "default") else activeAnchors()
		if anchors == nil then
			return "no anchors: the active arena has no Encounters.RoofGnawer (use /cwdragon spawn here [basalt])"
		end
		local spawned = spawnDragon(anchors, variant)
		return string.format(
			"spawned %s (%s), lane %d points (%s). %s",
			spawned.look.displayName,
			spawned.variant,
			#anchors.flightPoints,
			if anchors.authoredLane then "authored" else "generated",
			if Core.fightLive() then "Fight is live." else "Combat is not live: /cwdragon live on to let it fight."
		)
	elseif sub == "live" then
		state.devLive = string.lower(args[3] or "on") ~= "off"
		return "devLive=" .. tostring(state.devLive)
	elseif sub == "clear" then
		clear("dev")
		return "cleared"
	elseif sub == "ride" then
		local word = string.lower(args[3] or "")
		if word == "default" or word == "" then
			state.devRideSeconds = nil
			return "ride length back to " .. DC.Mounted.RideSeconds .. " s"
		end
		local seconds = tonumber(word)
		if seconds == nil or seconds <= 0 or seconds > 600 then
			return "usage: /cwdragon ride <seconds|default>"
		end
		state.devRideSeconds = seconds
		if d and d.rider then
			d.rideEndsAt = Core.now() + seconds
			d.model:SetAttribute("RideEndsAt", d.rideEndsAt)
			return string.format("next rides last %.1f s; current ride now ends in %.1f s", seconds, seconds)
		end
		return string.format("next rides last %.1f s", seconds)
	elseif d == nil then
		return "no dragon; /cwdragon spawn [here] [basalt] first"
	elseif sub == "hp" then
		local value = tonumber(args[3] or "")
		if value == nil then
			return "usage: /cwdragon hp <n>"
		end
		if d.rider then
			d.mountedHealth = math.clamp(value, 1, DC.Mounted.MaxHealth)
			d.model:SetAttribute("Health", math.floor(d.mountedHealth))
			return "mounted hp=" .. d.mountedHealth
		end
		d.health = math.clamp(value, 1, WILD.MaxHealth)
		d.model:SetAttribute("Health", math.floor(d.health))
		return "wild hp=" .. d.health
	elseif sub == "defeat" then
		local tie = string.lower(args[3] or "") == "tie"
		local team = parseTeam(if tie then args[4] else args[3], player)
		if team == nil then
			return "usage: /cwdragon defeat [tie] <me|blue|red|teal|amber>"
		end
		return devDefeat(d, team, tie)
	elseif sub == "claim" then
		if player == nil then
			return "needs a player"
		end
		local team = TeamUtil.teamOf(player)
		if team == nil then
			return "you have no team (/cwsolo or /cwteam first)"
		end
		local ready, err = ensureClaimable(player, team)
		if ready == nil then
			return err or "?"
		end
		task.wait(0.2)
		local ok, message = startClaim(ready, player)
		if not ok then
			return "refused: " .. message
		end
		return "hold started (" .. CLAIM.HoldSeconds .. " s): " .. waitHold(ready)
	elseif sub == "race" then
		-- Two teammates start a claim in the same server frame: you and a friendly bot (or dummy stand-in).
		if player == nil then
			return "needs a player"
		end
		local team = TeamUtil.teamOf(player)
		if team == nil then
			return "you have no team (/cwsolo or /cwteam first)"
		end
		local ready, err = ensureClaimable(player, team)
		if ready == nil then
			return err or "?"
		end
		local mate: Model? = nil
		for _, bot in MapSystem.bots:GetChildren() do
			local humanoid = bot:FindFirstChildOfClass("Humanoid")
			if bot:IsA("Model") and bot:GetAttribute("CrosswireTeam") == team and humanoid and humanoid.Health > 0 then
				mate = bot
				break
			end
		end
		local mateKind = "bot"
		if mate == nil then
			mate = devDummy(team, "FriendlyClaimer", Core.claimPoint(ready))
			mateKind = "dummy stand-in (no friendly bot alive)"
		end
		local teammate = mate :: Model
		teammate:PivotTo(
			CFrame.new(
				Core.claimPoint(ready)
					+ ready.seat.CFrame.RightVector * (-4 * Core.sizeFactor(ready))
					+ Vector3.new(0, 0.5, 0)
			)
		)
		task.wait(0.2)
		local order = string.lower(args[3] or "")
		local meFirst = if order == "me" then true elseif order == "bot" then false else math.random() < 0.5
		local first: Player | Model = if meFirst then player else teammate
		local second: Player | Model = if meFirst then teammate else player
		local ok1, m1 = startClaim(ready, first)
		local ok2, m2 = startClaim(ready, second)
		if not ok2 and second == player then
			Core.notify(player, "DragonClaimError", m2)
		end
		local result = waitHold(ready)
		return string.format(
			"claim race (%s): first=%s -> %s (%s); second=%s -> %s (%s); %s",
			mateKind,
			first.Name,
			if ok1 then "HOLDING" else "refused",
			m1,
			second.Name,
			if ok2 then "HOLDING" else "refused",
			m2,
			result
		)
	elseif sub == "targets" then
		local team = TeamUtil.teamOf(player) or "Teal"
		if d.rider then
			team = d.rider.team :: any
		end
		local pivot = Core.pivotAt(d.position, d.yaw)
		local params = Core.geometryParams({ d.model })
		local function ground(offset: Vector3): Vector3
			local p = pivot:PointToWorldSpace(offset)
			local hit = workspace:Raycast(p + Vector3.new(0, 30, 0), Vector3.new(0, -120, 0), params)
			return (if hit then hit.Position else p) + Vector3.new(0, 3, 0)
		end
		if string.lower(args[3] or "") == "bots" then
			local moved: { string } = {}
			local wantEnemy, wantFriend = true, true
			for _, bot in MapSystem.bots:GetChildren() do
				local botTeam = bot:GetAttribute("CrosswireTeam")
				if bot:IsA("Model") and botTeam ~= team and wantEnemy then
					bot:PivotTo(CFrame.new(ground(Vector3.new(-2.5, 0, -16))))
					wantEnemy = false
					table.insert(moved, bot.Name .. " (enemy)")
				elseif bot:IsA("Model") and botTeam == team and wantFriend then
					bot:PivotTo(CFrame.new(ground(Vector3.new(2.5, 0, -16))))
					wantFriend = false
					table.insert(moved, bot.Name .. " (friendly)")
				end
			end
			return "moved bots under the nose: "
				.. (if #moved > 0 then table.concat(moved, ", ") else "none alive (/cwbots 4)")
		end
		devDummy(TeamUtil.other(team :: any), "EnemyTarget", ground(Vector3.new(-2.5, 0, -16)))
		devDummy(team, "FriendlyTarget", ground(Vector3.new(2.5, 0, -16)))
		return string.format(
			"EnemyTarget (%s) and FriendlyTarget (%s) placed 16 studs ahead; use /cwdragon skill <id>",
			TeamUtil.other(team :: any),
			team
		)
	elseif sub == "bench" then
		local mode = string.lower(args[3] or "")
		return Bench.run(player, mode == "mounted", mode == "live")
	elseif sub == "wild" then
		local id = string.lower(args[3] or "")
		if table.find(DC.MoveIds, id) == nil then
			return "usage: /cwdragon wild <" .. table.concat(DC.MoveIds, "|") .. ">"
		end
		if not DC.FightPhases[d.phase] then
			return "the dragon is not fighting (phase " .. d.phase .. ")"
		end
		d.forcedMove = id
		return "next move: " .. id .. (if Core.fightLive() then "" else " (combat not live: /cwdragon live on)")
	elseif sub == "snatch" then
		if not DC.FightPhases[d.phase] then
			return "the dragon is not fighting (phase " .. d.phase .. ")"
		end
		local character = if player then player.Character else nil
		if character == nil or TeamUtil.teamOf(player) == nil then
			return "be alive and on a team (/cwsolo): the next move snatches you"
		end
		d.forcedMove = "snatch"
		d.forcedTarget = character
		return "next move: Claw Snatch on you. Stand in the courtyard; it drops you beside a living teammate (or your spawn side)."
			.. (if Core.fightLive() then "" else " (combat not live: /cwdragon live on)")
	elseif sub == "expose" then
		d.exposedUntil = Core.now() + WILD.ExposedSeconds
		d.model:SetAttribute("ExposedUntil", d.exposedUntil)
		Core.fx(d, "Expose", d.exposedUntil)
		return string.format("throat exposed for %.1f s", WILD.ExposedSeconds)
	elseif sub == "skill" or sub == "flame" then
		local id = if sub == "flame" then "breath" else string.lower(args[3] or "")
		if table.find(DC.SkillIds, id) == nil then
			return "usage: /cwdragon skill <" .. table.concat(DC.SkillIds, "|") .. ">"
		end
		if player == nil or d.rider == nil or d.rider.player ~= player then
			return "you are not riding the dragon (/cwdragon claim)"
		end
		d.lastReport = {}
		-- `/cwdragon skill <id> at`: aim at the EnemyTarget dummy (as a rider's camera would), so breath,
		-- bomb and dive can be tested from a perch without driving the client camera.
		local aim: Vector3? = nil
		if string.lower(args[4] or "") == "at" then
			local best = math.huge
			for _, m in MapSystem.dummies:GetChildren() do
				if m:IsA("Model") and m.Name == "EnemyTarget" and m:GetAttribute("CrosswireTeam") ~= d.rider.team then
					local distance = (m:GetPivot().Position - d.position).Magnitude
					if distance < best then
						best = distance
						aim = m:GetPivot().Position
					end
				end
			end
			if aim == nil then
				return "no EnemyTarget: /cwdragon targets first"
			end
		end
		local result = Ride.requestSkill(d, player, id, aim)
		if result ~= "ok" then
			return id .. " refused: " .. result
		end
		local def = (DC.Mounted.Skills :: any)[id]
		task.wait((def.windup or 0) + (def.active or 0) + (def.flight or 0) + 0.15)
		return id
			.. ": "
			.. (if #d.lastReport > 0 then table.concat(d.lastReport, "; ") else "no targets checked (no combatants?)")
	elseif sub == "end" then
		if d.rider then
			Ride.endRide(d, "dismount")
			return "ride ended"
		end
		return "nobody riding"
	end
	return "usage: /cwdragon [state|spawn [here] [basalt|default]|live on|off|hp <n>|defeat [tie] <team>|claim|race [me|bot]|ride <s|default>|targets [bots]|bench [mounted|live]|wild <move>|snatch|expose|skill <id>|flame|end|clear]"
end

return RoofGnawerSystem
