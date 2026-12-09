--!strict
-- [RoofGnawer] Monastery encounter 2: the Roof Gnawer, a winged stone dragon. Defeat it, claim it, ride it.
-- Spec: docs/blackline/ENCOUNTERS.md (Roof Gnawer section). Tuning: Config.RoofGnawer.
--
-- Anchors (map contract): <active arena>.Encounters.RoofGnawer with Parts Perch, CourtyardZone,
-- AirspaceZone, LandingPad, RestSpot. No folder = the encounter stays dormant on that map.
--
-- Round: spawns neutral on the Perch when a match on that arena reaches PreMatch / Active (once per
-- MatchIndex); PostMatch, Waiting or an arena change clear it (ride ended, rider restored, model gone).
--
-- Fight (only while combat is live): Perched -> Crouch (warning: crouched on the wall, purple circle
-- under a random living combatant in the CourtyardZone) -> Pounce (leaps onto the circle; everyone in
-- it takes hazard damage "roof_gnawer") -> Recovery (on the ground, takes bonus damage) -> Return.
-- Damage only comes through WeaponSystem's validated hit resolution: the hitboxes are plain world
-- parts (no Humanoid), so player shots / melee land in a WeaponSystem world handler with the shooter.
-- Damage per team and the team of the last validated hit are tracked (bot bullets count for no team).
--
-- Defeat: glides to RestSpot and folds its wings. The team with the most validated damage (tie: the
-- team of the final validated hit) gets ClaimWindowSeconds to claim. Clients show a local "Claim
-- Dragon" prompt at the saddle only to eligible players; the server re-checks everything and accepts
-- exactly one claim (remote events run one at a time, the first accepted claim wins, the rest get a
-- notice). Unclaimed: it flies off for the round. Claimable at most once per round.
--
-- Ride: RideSeconds from the mount. The rider's client predicts and sends DragonControl(pos, yaw)
-- ~20 Hz; the server spends a speed budget, sweeps the body sphere against walls, clamps the pivot
-- into AirspaceZone and writes Correct + CorrectSeq when it had to clamp (the bike / drone pattern).
-- Flame Burst: DragonAction("Flame") -> windup (server timed) -> a cone ahead and below the nose; only
-- living, non-downed, non-shielded combatants of the OTHER team take damage (WeaponSystem.damage,
-- kill credit to the rider). No opposing team = Flame Burst disabled (FlameBlocked attribute). The
-- last LandingWarnSeconds: "Landing soon", the server ignores rider input and flies to the
-- LandingPad. At RideEndsAt the attack is refused (requests and in-flight windups both check the
-- server time), the dragon is on the pad and the rider is set down beside it. Early dismount, death,
-- downed, leaving, disconnect or a reset end the ride: the rider is put on the ground (courtyard) or
-- the pad, the dragon lands on the pad and then leaves.
--
-- Model attributes (read by RoofGnawerController): Phase, PhaseAt, Health, MaxHealth, WingsFolded,
-- CircleCenter, CircleRadius, CircleEndsAt, RecoveryEndsAt, ClaimTeam, ClaimEndsAt, RiderId,
-- RiderName, RiderTeam, RideEndsAt, Autopilot, FlameReadyAt, FlameWindupUntil, FlameBlocked,
-- AirCFrame, AirSize, AirMargin, PadPoint, Correct, CorrectSeq, DamageTeal, DamageAmber.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Validate = require(Shared.Util.Validate)
local ArenaSystem = require(script.Parent.ArenaSystem)
local MapSystem = require(script.Parent.MapSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)
local ReviveSystem = require(script.Parent.ReviveSystem)
local VehicleSystem = require(script.Parent.VehicleSystem)
local RoofGnawerModel = require(script.Parent.Parent.Map.RoofGnawerModel)

local RoofGnawerSystem = {}

local CFG = Config.RoofGnawer
local TAG = "BlacklineRoofGnawer"
local BUDGET_SECONDS = 0.4
local BUDGET_SLACK = 1.15
local SURFACE_GAP = 0.05
local FIGHT_PHASES = { Perched = true, Crouch = true, Pounce = true, Recovery = true, Return = true }

type Anchors = {
	folder: Instance,
	perch: BasePart,
	courtyard: BasePart,
	airspace: BasePart,
	pad: BasePart,
	rest: BasePart,
	temporary: Instance?, -- dev "spawn here" anchors (destroyed with the dragon)
}

type Rider = {
	player: Player?, -- nil only for the dev claim race when the bot wins
	character: Model,
	humanoid: Humanoid,
	team: string,
	connections: { RBXScriptConnection },
}

type Dragon = {
	model: Model,
	seat: Seat,
	anchors: Anchors,
	phase: string,
	health: number,
	token: number, -- bumped to cancel whatever sequence (fight loop, glide, claim window) is running
	damage: { [string]: number },
	lastHitTeam: string?,
	claimTeam: string?,
	claimOpenedAt: number, -- server time the claim window opened (the prompt hold is enforced from here)
	claimed: boolean,
	rider: Rider?,
	rideEndsAt: number,
	autopilot: boolean,
	flameReadyAt: number,
	flameWindupUntil: number,
	lastFlameReport: { string },
	perchPivot: CFrame,
	padPoint: Vector3,
	position: Vector3,
	yaw: number,
	updatedAt: number,
	budget: number,
	verticalBudget: number,
	correctSeq: number,
	controlCount: number,
	controlWindow: number,
	blockClock: number,
}

local dragon: Dragon? = nil
local spawnedMatch: number? = nil
local devLive = false
local devRideSeconds: number? = nil
local actionWindows: { [Player]: { at: number, count: number } } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

local function yawOf(look: Vector3): number
	return math.atan2(-look.X, -look.Z)
end

local function pivotAt(position: Vector3, yaw: number): CFrame
	return CFrame.new(position) * CFrame.Angles(0, yaw, 0)
end

local function fightLive(): boolean
	return State.isCombatLive() or devLive
end

local function inMatch(player: Player): boolean
	local flow = player:GetAttribute("FlowState")
	return flow == "InMatch" or (flow == nil and RunService:IsStudio())
end

local function teamLabel(team: string?): string
	if team == "Teal" or team == "Amber" then
		return Config.Teams[team].DisplayName
	end
	return "NOBODY"
end

local function notify(player: Player?, kind: string, text: string)
	if player and player.Parent == Players then
		Net.event("FlowNotice"):FireClient(player, kind, text)
	end
end

-- Everyone in the match (and Studio testers without a flow state).
local function notifyMatch(kind: string, text: string, except: Player?)
	for _, player in Players:GetPlayers() do
		if player ~= except and inMatch(player) then
			notify(player, kind, text)
		end
	end
end

local function fx(kind: string, model: Model, a: any?, b: any?)
	Net.event("DragonFx"):FireAllClients(kind, model, a, b)
end

-- Geometry helpers ------------------------------------------------------------------------------------

local function halfHeight(part: BasePart): number
	local cf, size = part.CFrame, part.Size
	return 0.5 * (math.abs(cf.XVector.Y) * size.X + math.abs(cf.YVector.Y) * size.Y + math.abs(cf.ZVector.Y) * size.Z)
end

local function geometryParams(extra: { Instance }?): RaycastParams
	local params = MapSystem.geometryParams()
	params.RespectCanCollide = true
	for _, player in Players:GetPlayers() do
		if player.Character then
			params:AddToFilter(player.Character)
		end
	end
	for _, name in { "BlacklineGadgets", "BlacklineVehicles" } do
		local found = workspace:FindFirstChild(name)
		if found then
			params:AddToFilter(found)
		end
	end
	if extra then
		for _, instance in extra do
			params:AddToFilter(instance)
		end
	end
	return params
end

-- Where something stands at an anchor: the collidable surface under it, else the part's top.
local function standPoint(part: BasePart, ignore: Instance?): Vector3
	local top = part.Position + Vector3.new(0, halfHeight(part), 0)
	local hit = workspace:Raycast(
		top + Vector3.new(0, 0.5, 0),
		Vector3.new(0, -40, 0),
		geometryParams(if ignore then { ignore } else nil)
	)
	if hit and hit.Position.Y >= top.Y - 30 then
		return hit.Position
	end
	return top
end

local function inZone(zone: BasePart, point: Vector3, below: number, above: number): boolean
	local o = zone.CFrame:PointToObjectSpace(point)
	local h = zone.Size / 2
	return math.abs(o.X) <= h.X and math.abs(o.Z) <= h.Z and o.Y >= -h.Y - below and o.Y <= h.Y + above
end

local function clampZone(zone: BasePart, point: Vector3, margin: number): Vector3
	local o = zone.CFrame:PointToObjectSpace(point)
	local h = (zone.Size / 2 - Vector3.one * margin):Max(Vector3.zero)
	return zone.CFrame:PointToWorldSpace(
		Vector3.new(math.clamp(o.X, -h.X, h.X), math.clamp(o.Y, -h.Y, h.Y), math.clamp(o.Z, -h.Z, h.Z))
	)
end

-- The drone / bike sweep: stop short of the first surface, never cross one (nil = started inside).
local function sweep(from: Vector3, path: Vector3, params: RaycastParams): Vector3?
	local length = path.Magnitude
	if length < 0.001 then
		return from
	end
	local unit = path.Unit
	local allowed = length
	local sphere = workspace:Spherecast(from, CFG.BodyRadius, path, params)
	if sphere then
		allowed = math.max(0, sphere.Distance - SURFACE_GAP)
	end
	local ray = workspace:Raycast(from, unit * (allowed + CFG.BodyRadius + SURFACE_GAP), params)
	if ray then
		allowed = math.min(allowed, math.max(0, ray.Distance - CFG.BodyRadius - SURFACE_GAP))
	end
	local to = from + unit * allowed
	if allowed > 0.001 and workspace:Raycast(to, from - to, params) then
		return nil
	end
	return to
end

-- Anchors -----------------------------------------------------------------------------------------------

local function anchorsIn(folder: Instance): Anchors?
	local function part(name: string): BasePart?
		local p = folder:FindFirstChild(name)
		return if p and p:IsA("BasePart") then p else nil
	end
	local perch, courtyard, airspace, pad, rest =
		part("Perch"), part("CourtyardZone"), part("AirspaceZone"), part("LandingPad"), part("RestSpot")
	if perch and courtyard and airspace and pad and rest then
		return {
			folder = folder,
			perch = perch,
			courtyard = courtyard,
			airspace = airspace,
			pad = pad,
			rest = rest,
			temporary = nil,
		}
	end
	return nil
end

local function activeAnchors(): Anchors?
	local arena = ArenaSystem.active()
	if arena == nil then
		return nil
	end
	local encounters = arena.model:FindFirstChild("Encounters")
	local folder = if encounters then encounters:FindFirstChild("RoofGnawer") else nil
	if folder == nil then
		return nil
	end
	local anchors = anchorsIn(folder)
	if anchors == nil then
		warn(
			"[RoofGnawer] Encounters.RoofGnawer is missing Perch / CourtyardZone / AirspaceZone / LandingPad / RestSpot; dormant"
		)
	end
	return anchors
end

-- Combatants --------------------------------------------------------------------------------------------

type Target = { model: Model, player: Player?, team: string?, root: BasePart, humanoid: Humanoid }

-- Living combatants (players on a team with a character, bots) plus, in Studio, test dummies.
local function targets(): { Target }
	local list: { Target } = {}
	local function add(model: Model, player: Player?, team: string?)
		local root = model:FindFirstChild("HumanoidRootPart")
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		if root and root:IsA("BasePart") and humanoid and humanoid.Health > 0 then
			table.insert(list, { model = model, player = player, team = team, root = root, humanoid = humanoid })
		end
	end
	for _, c in MapSystem.combatants() do
		add(c.model, c.player, c.team)
	end
	if RunService:IsStudio() then
		for _, dummy in MapSystem.dummies:GetChildren() do
			if dummy:IsA("Model") then
				local team = dummy:GetAttribute("CrosswireTeam")
				add(dummy, nil, if typeof(team) == "string" then team else nil)
			end
		end
	end
	return list
end

local function hasOpposingTeam(team: string): boolean
	for _, c in MapSystem.combatants() do
		if c.team ~= team then
			return true
		end
	end
	-- Studio: an enemy test dummy counts, so one human can test Flame Burst without bots.
	if RunService:IsStudio() then
		for _, dummy in MapSystem.dummies:GetChildren() do
			local dummyTeam = dummy:GetAttribute("CrosswireTeam")
			local humanoid = dummy:FindFirstChildOfClass("Humanoid")
			if typeof(dummyTeam) == "string" and dummyTeam ~= team and humanoid and humanoid.Health > 0 then
				return true
			end
		end
	end
	return false
end

-- Phase / attributes ------------------------------------------------------------------------------------

local function setPhase(d: Dragon, phase: string)
	d.phase = phase
	d.model:SetAttribute("Phase", phase)
	d.model:SetAttribute("PhaseAt", now())
end

-- Hitboxes only take shots while it fights; afterwards shots pass through to the rider / players.
local function setHitboxes(d: Dragon, on: boolean)
	for _, name in { "Hitbox", "HitboxHead" } do
		local part = d.model:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			part.CanQuery = on
		end
	end
end

local function clearCircle(d: Dragon)
	d.model:SetAttribute("CircleCenter", nil)
	d.model:SetAttribute("CircleRadius", nil)
	d.model:SetAttribute("CircleEndsAt", nil)
end

local function alive(d: Dragon, token: number): boolean
	return dragon == d and d.token == token and d.model.Parent ~= nil
end

local function sleep(d: Dragon, token: number, seconds: number): boolean
	local untilT = os.clock() + seconds
	while os.clock() < untilT do
		task.wait(math.min(0.1, math.max(0, untilT - os.clock())))
		if not alive(d, token) then
			return false
		end
	end
	return alive(d, token)
end

-- Server-moved glide from one pivot to another with an arc (false = cancelled).
local function glide(d: Dragon, token: number, from: CFrame, to: CFrame, seconds: number, arc: number): boolean
	local start = os.clock()
	while true do
		if not alive(d, token) then
			return false
		end
		local a = math.clamp((os.clock() - start) / math.max(seconds, 0.05), 0, 1)
		local position = from.Position:Lerp(to.Position, a) + Vector3.new(0, arc * 4 * a * (1 - a), 0)
		d.model:PivotTo(CFrame.new(position) * from.Rotation:Lerp(to.Rotation, a))
		d.position = position
		if a >= 1 then
			break
		end
		RunService.Heartbeat:Wait()
	end
	d.yaw = yawOf(to.LookVector)
	return true
end

-- Departure: rises and leaves for the rest of the round.
local function depart(d: Dragon, reason: string)
	if dragon ~= d then
		return
	end
	d.token += 1
	local token = d.token
	clearCircle(d)
	d.model:SetAttribute("WingsFolded", false)
	d.model:SetAttribute("ClaimTeam", nil)
	d.model:SetAttribute("ClaimEndsAt", nil)
	setPhase(d, "Departing")
	if reason == "unclaimed" then
		notifyMatch("DragonGone", "The Roof Gnawer flew off.")
	end
	task.spawn(function()
		local from = d.model:GetPivot()
		local away = from * CFrame.new(0, 70, 50)
		glide(d, token, from, away, CFG.DepartSeconds, 0)
		if alive(d, token) then
			d.model:Destroy()
			if d.anchors.temporary then
				d.anchors.temporary:Destroy()
			end
			dragon = nil
		end
	end)
end

-- Ride ---------------------------------------------------------------------------------------------------

local function flameBlockReason(d: Dragon): string?
	local rider = d.rider
	if rider == nil then
		return "No rider"
	end
	if rider.player == nil then
		return "Bot rider"
	end
	if not hasOpposingTeam(rider.team) then
		return "No opposing team"
	end
	return nil
end

local function padPivot(d: Dragon): CFrame
	return pivotAt(d.padPoint, d.yaw)
end

-- A safe spot for a rider who gets off: the ground under the dragon when it is in the courtyard,
-- otherwise beside the landing pad.
local function dropSpot(d: Dragon, rider: Rider, expired: boolean): Vector3
	local padSide = d.padPoint + CFrame.Angles(0, d.yaw, 0).RightVector * 5 + Vector3.new(0, 3, 0)
	if expired then
		return padSide
	end
	local hit = workspace:Raycast(
		d.position + Vector3.new(0, 2, 0),
		Vector3.new(0, -200, 0),
		geometryParams({ d.model, rider.character })
	)
	if hit and inZone(d.anchors.courtyard, hit.Position, 6, 12) then
		return hit.Position + Vector3.new(0, 3, 0)
	end
	return padSide
end

local function landAndDepart(d: Dragon)
	local token = d.token
	task.spawn(function()
		local from = d.model:GetPivot()
		local to = padPivot(d)
		local distance = (to.Position - from.Position).Magnitude
		if distance > 0.5 then
			local seconds = math.max(CFG.LandSeconds, distance / CFG.Speed)
			if not glide(d, token, from, to, seconds, 0) then
				return
			end
		end
		d.model:SetAttribute("WingsFolded", true)
		if sleep(d, token, 2) then
			depart(d, "rode")
		end
	end)
end

local function endRide(d: Dragon, reason: string)
	local rider = d.rider
	if rider == nil then
		return
	end
	d.rider = nil
	d.token += 1
	d.autopilot = false
	for _, connection in rider.connections do
		connection:Disconnect()
	end
	rider.character:SetAttribute("DragonRider", nil)
	for _, key in
		{
			"RiderId",
			"RiderName",
			"RiderTeam",
			"RideEndsAt",
			"Autopilot",
			"FlameReadyAt",
			"FlameWindupUntil",
			"FlameBlocked",
			"Correct",
			"CorrectSeq",
		}
	do
		d.model:SetAttribute(key, nil)
	end
	local weldInstance = d.seat:FindFirstChild("SeatWeld")
	if weldInstance then
		weldInstance:Destroy()
	end
	rider.humanoid.Sit = false
	if reason ~= "died" and reason ~= "left" and rider.character.Parent ~= nil and rider.humanoid.Health > 0 then
		local spot = dropSpot(d, rider, reason == "expired")
		rider.character:PivotTo(pivotAt(spot, d.yaw))
	end
	local player = rider.player
	if player then
		if reason == "expired" then
			notify(player, "DragonLanded", "The dragon landed. Ride over.")
		elseif reason == "dismount" then
			notify(player, "DragonLanded", "You dismounted. The dragon is landing.")
		end
	end
	setPhase(d, "Landing")
	if reason == "expired" then
		d.model:PivotTo(padPivot(d))
		d.position = d.padPoint
	end
	landAndDepart(d)
end

local function mount(d: Dragon, player: Player?, character: Model, humanoid: Humanoid, team: string)
	d.token += 1 -- ends the claim window wait
	d.claimed = true
	local t = now()
	local rider: Rider = { player = player, character = character, humanoid = humanoid, team = team, connections = {} }
	d.rider = rider
	-- WeaponSystem refuses guns and melee from a character with DragonRider: Flame Burst is the
	-- rider's only attack (the client hides weapons in Bike mode; this stops a modified client).
	character:SetAttribute("DragonRider", true)
	d.rideEndsAt = t + (devRideSeconds or CFG.RideSeconds)
	d.autopilot = false
	d.flameReadyAt = t
	d.flameWindupUntil = 0
	d.updatedAt = t
	d.budget = 0
	d.verticalBudget = 0
	d.position = d.model:GetPivot().Position
	d.yaw = yawOf(d.model:GetPivot().LookVector)
	d.blockClock = 0
	clearCircle(d)
	d.model:SetAttribute("ClaimTeam", nil)
	d.model:SetAttribute("ClaimEndsAt", nil)
	d.model:SetAttribute("WingsFolded", false)
	d.model:SetAttribute("RiderId", if player then player.UserId else -1)
	d.model:SetAttribute("RiderName", if player then player.DisplayName else character.Name)
	d.model:SetAttribute("RiderTeam", team)
	d.model:SetAttribute("RideEndsAt", d.rideEndsAt)
	d.model:SetAttribute("Autopilot", false)
	d.model:SetAttribute("FlameReadyAt", t)
	d.model:SetAttribute("FlameWindupUntil", 0)
	d.model:SetAttribute("FlameBlocked", flameBlockReason(d))
	setPhase(d, "Riding")
	d.seat:Sit(humanoid)
	table.insert(
		rider.connections,
		d.seat:GetPropertyChangedSignal("Occupant"):Connect(function()
			if d.rider == rider and d.seat.Occupant ~= humanoid then
				endRide(d, "unseated")
			end
		end)
	)
	table.insert(
		rider.connections,
		humanoid.Died:Connect(function()
			if d.rider == rider then
				endRide(d, "died")
			end
		end)
	)
	-- If the seat never took the rider (Sit refused), end the ride instead of flying an empty saddle.
	task.delay(1, function()
		if d.rider == rider and d.seat.Occupant ~= humanoid then
			endRide(d, "unseated")
		end
	end)
	local name = if player then player.DisplayName else character.Name
	notify(
		player,
		"DragonClaimed",
		string.format("Dragon claimed! %d s ride. Flame Burst hits the other team.", math.floor(d.rideEndsAt - t + 0.5))
	)
	notifyMatch("DragonClaimed", string.format("%s (%s) claimed the Roof Gnawer.", name, teamLabel(team)), player)
end

-- Validated claim. `claimant` is a Player, or (dev claim race only) a bot / dummy Model.
local function tryClaim(d: Dragon, claimant: Player | Model): (boolean, string)
	if d.claimed or d.rider ~= nil then
		return false, "Another rider claimed the dragon first."
	end
	if d.phase ~= "Claimable" then
		return false, "The dragon can't be claimed right now."
	end
	local player: Player? = nil
	local character: Model? = nil
	local team: string? = nil
	if claimant:IsA("Player") then
		local asPlayer = claimant :: Player
		player = asPlayer
		character = asPlayer.Character
		team = TeamUtil.teamOf(asPlayer)
		if not inMatch(asPlayer) then
			return false, "Only players in the match can claim the dragon."
		end
		if VehicleSystem.isRiding(asPlayer) then
			return false, "Get off the bike first."
		end
	elseif claimant:IsA("Model") then
		local asModel = claimant :: Model
		character = asModel
		local attr = asModel:GetAttribute("CrosswireTeam")
		team = if typeof(attr) == "string" then attr else nil
	end
	if team == nil or team ~= d.claimTeam then
		return false, string.format("Only %s can claim the dragon.", teamLabel(d.claimTeam))
	end
	local claimTeam = team :: string
	if character == nil then
		return false, "You must be alive to claim the dragon."
	end
	local body = character :: Model
	local humanoid = body:FindFirstChildOfClass("Humanoid")
	local root = body:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or humanoid.Health <= 0 or root == nil or not root:IsA("BasePart") then
		return false, "You must be alive to claim the dragon."
	end
	local alivePart = root :: BasePart
	local aliveHumanoid = humanoid :: Humanoid
	if body:GetAttribute("Downed") or body:GetAttribute("BellvineHeld") then
		return false, "You can't claim the dragon right now."
	end
	if aliveHumanoid.Sit or aliveHumanoid.SeatPart ~= nil then
		return false, "You're already riding something."
	end
	if (alivePart.Position - d.seat.Position).Magnitude > CFG.ClaimDistance then
		return false, "Get closer to the saddle."
	end
	mount(d, player, body, aliveHumanoid, claimTeam)
	return true, "claimed"
end

-- Flame Burst: the cone ahead of and below the nose. Returns one line per candidate (dev report).
local function burst(d: Dragon, rider: Rider): { string }
	local report: { string } = {}
	local player = rider.player
	if player == nil then
		return { "no player rider" }
	end
	local pivot = pivotAt(d.position, d.yaw)
	local mouth = pivot:PointToWorldSpace(Vector3.new(0, 6.2, -8.6))
	local direction = (CFrame.Angles(0, d.yaw, 0) * CFrame.Angles(-math.rad(CFG.FlamePitchDegrees), 0, 0)).LookVector
	local cosCone = math.cos(math.rad(CFG.FlameConeDegrees))
	local params = geometryParams({ d.model })
	fx("FlameBurst", d.model, mouth, direction)
	for _, target in targets() do
		local label = target.model.Name
		local skip: string? = nil
		if target.model == rider.character then
			skip = "rider"
		elseif target.team == nil then
			skip = "neutral"
		elseif target.team == rider.team then
			skip = "teammate"
		elseif target.model:GetAttribute("Downed") then
			skip = "downed"
		elseif target.model:FindFirstChildOfClass("ForceField") then
			skip = "spawn-protected"
		end
		if skip == nil then
			local offset = target.root.Position - mouth
			local distance = offset.Magnitude
			if distance > CFG.FlameRange + 2 then
				skip = string.format("out of range (%.0f)", distance)
			elseif distance > 3 and offset.Unit:Dot(direction) < cosCone then
				skip = "outside the cone"
			else
				local blocker = workspace:Raycast(mouth, offset, params)
				if blocker and not blocker.Instance:IsDescendantOf(target.model) then
					skip = "behind cover"
				end
			end
		end
		if skip then
			table.insert(report, label .. ": immune / missed (" .. skip .. ")")
		else
			local before = target.humanoid.Health
			local ok = WeaponSystem.damage(player, target.model, CFG.FlameDamage, CFG.FlameSourceId, mouth)
			table.insert(
				report,
				string.format(
					"%s: %s (%.0f -> %.0f)",
					label,
					if ok then "HIT" else "refused by WeaponSystem",
					before,
					target.humanoid.Health
				)
			)
		end
	end
	d.lastFlameReport = report
	return report
end

local function requestFlame(d: Dragon, player: Player): string
	local rider = d.rider
	if rider == nil or rider.player ~= player or d.phase ~= "Riding" then
		return "not the rider"
	end
	local t = now()
	if t >= d.rideEndsAt then
		return "ride over: attack disabled"
	end
	if t < d.flameWindupUntil or t < d.flameReadyAt then
		return string.format("cooling down (%.1f s)", math.max(d.flameWindupUntil, d.flameReadyAt) - t)
	end
	local reason = flameBlockReason(d)
	if reason then
		notify(player, "DragonFlameError", "Flame Burst disabled: " .. reason)
		return "blocked: " .. reason
	end
	d.flameWindupUntil = t + CFG.FlameWindup
	d.flameReadyAt = t + CFG.FlameWindup + CFG.FlameCooldown
	d.model:SetAttribute("FlameWindupUntil", d.flameWindupUntil)
	d.model:SetAttribute("FlameReadyAt", d.flameReadyAt)
	fx("FlameWindup", d.model, CFG.FlameWindup)
	local token = d.token
	task.delay(CFG.FlameWindup, function()
		-- The windup in flight is re-checked: same ride, same rider, still before RideEndsAt.
		if dragon ~= d or d.token ~= token or d.rider ~= rider or d.phase ~= "Riding" then
			return
		end
		if now() >= d.rideEndsAt then
			return
		end
		burst(d, rider)
	end)
	return "windup"
end

local function onControl(player: Player, position: any, yaw: any)
	local d = dragon
	local rider = if d then d.rider else nil
	if d == nil or rider == nil or rider.player ~= player or d.phase ~= "Riding" or d.autopilot then
		return
	end
	local clock = os.clock()
	if clock - d.controlWindow > 1 then
		d.controlWindow = clock
		d.controlCount = 0
	end
	d.controlCount += 1
	if d.controlCount > CFG.ControlRate then
		return
	end
	if not (Validate.finiteVector3(position) and Validate.finiteNumber(yaw)) then
		return
	end
	local reported = position :: Vector3
	local t = now()
	local dt = math.clamp(t - d.updatedAt, 1 / 120, 1)
	d.updatedAt = t
	d.budget = math.min(CFG.Speed * BUDGET_SECONDS, d.budget + CFG.Speed * BUDGET_SLACK * dt)
	d.verticalBudget =
		math.min(CFG.VerticalSpeed * BUDGET_SECONDS, d.verticalBudget + CFG.VerticalSpeed * BUDGET_SLACK * dt)
	local corrected = false
	local flat = Vector3.new(reported.X - d.position.X, 0, reported.Z - d.position.Z)
	if flat.Magnitude > d.budget then
		flat = if flat.Magnitude > 1e-4 then flat.Unit * d.budget else Vector3.zero
		corrected = true
	end
	local dy = reported.Y - d.position.Y
	if math.abs(dy) > d.verticalBudget then
		dy = math.sign(dy) * d.verticalBudget
		corrected = true
	end
	local lift = Vector3.new(0, CFG.BodyHeight, 0)
	local path = flat + Vector3.new(0, dy, 0)
	local swept = sweep(d.position + lift, path, geometryParams({ d.model, d.anchors.folder }))
	local target: Vector3
	if swept == nil then
		target = d.position
		corrected = true
	else
		target = swept - lift
		if (target - (d.position + path)).Magnitude > 1e-3 then
			corrected = true
		end
	end
	local boxed = clampZone(d.anchors.airspace, target, CFG.AirspaceMargin)
	if (boxed - target).Magnitude > 1e-3 then
		target = boxed
		corrected = true
	end
	d.budget = math.max(0, d.budget - Vector3.new(target.X - d.position.X, 0, target.Z - d.position.Z).Magnitude)
	d.verticalBudget = math.max(0, d.verticalBudget - math.abs(target.Y - d.position.Y))
	d.position = target
	d.yaw = yaw :: number
	d.model:PivotTo(pivotAt(target, d.yaw))
	if corrected and (target - reported).Magnitude > 2 then
		d.correctSeq += 1
		d.model:SetAttribute("Correct", target)
		d.model:SetAttribute("CorrectSeq", d.correctSeq)
	end
end

-- Last seconds: fly to the pad on our own (rider input is ignored), arriving by RideEndsAt.
local function autopilotStep(d: Dragon, dt: number, t: number)
	local remaining = math.max(d.rideEndsAt - t, 0.05)
	local target = d.padPoint
	local position = d.position
	local flat = Vector3.new(target.X - position.X, 0, target.Z - position.Z)
	local distance = flat.Magnitude
	local horizontalSpeed = math.min(math.max(CFG.Speed, distance / math.max(remaining - 0.8, 0.25)), CFG.Speed * 3)
	-- Approach at cruise height (AutopilotHover above the pad): glide down to it gradually from high up,
	-- and climb to it before crossing the courtyard from low down (so the path clears the parapets and
	-- cover), then settle onto the pad. No last-instant plunge from altitude.
	local cruiseY = target.Y + CFG.AutopilotHover
	local far = distance > 6
	if far and position.Y < cruiseY - 2 then
		horizontalSpeed *= 0.25
	end
	local step = if distance > 1e-3 then flat.Unit * math.min(distance, horizontalSpeed * dt) else Vector3.zero
	local wantY = if far then cruiseY else target.Y
	local dy = wantY - position.Y
	local verticalSpeed =
		math.max(CFG.VerticalSpeed, math.abs(dy) / math.max(remaining - (if far then 1.5 else 0.2), 0.3))
	local rise = math.sign(dy) * math.min(math.abs(dy), verticalSpeed * dt)
	local nextPosition = position + step + Vector3.new(0, rise, 0)
	if distance > 1 then
		local wantYaw = yawOf(flat.Unit)
		local delta = (wantYaw - d.yaw + math.pi) % (2 * math.pi) - math.pi
		d.yaw += delta * math.clamp(dt * 4, 0, 1)
	end
	d.position = nextPosition
	d.model:PivotTo(pivotAt(nextPosition, d.yaw))
end

local function rideStep(dt: number)
	local d = dragon
	local rider = if d then d.rider else nil
	if d == nil or rider == nil or d.phase ~= "Riding" then
		return
	end
	local t = now()
	if t >= d.rideEndsAt then
		endRide(d, "expired")
		return
	end
	if not d.autopilot and t >= d.rideEndsAt - CFG.LandingWarnSeconds then
		d.autopilot = true
		d.model:SetAttribute("Autopilot", true)
		notify(rider.player, "DragonLanding", "Landing soon!")
	end
	if d.autopilot then
		autopilotStep(d, dt, t)
	end
	d.blockClock -= dt
	if d.blockClock <= 0 then
		d.blockClock = 0.5
		d.model:SetAttribute("FlameBlocked", flameBlockReason(d))
	end
end

-- Fight -------------------------------------------------------------------------------------------------

local function floorUnder(point: Vector3, d: Dragon): Vector3
	local hit = workspace:Raycast(
		point + Vector3.new(0, 2, 0),
		Vector3.new(0, -40, 0),
		geometryParams({ d.model, d.anchors.folder })
	)
	return if hit then hit.Position else point - Vector3.new(0, 3, 0)
end

local function pickTarget(d: Dragon): Target?
	local pool: { Target } = {}
	for _, target in targets() do
		if not target.model:GetAttribute("Downed") and inZone(d.anchors.courtyard, target.root.Position, 4, 14) then
			table.insert(pool, target)
		end
	end
	if #pool == 0 then
		return nil
	end
	return pool[math.random(1, #pool)]
end

local function impact(d: Dragon, center: Vector3)
	fx("Impact", d.model, center, CFG.CircleRadius)
	for _, target in targets() do
		local p = target.root.Position
		local flat = Vector3.new(p.X - center.X, 0, p.Z - center.Z).Magnitude
		if flat <= CFG.CircleRadius and math.abs(p.Y - (center.Y + 3)) <= 6 then
			WeaponSystem.hazardDamage(target.model, CFG.PounceDamage, CFG.DamageSourceId, center)
		end
	end
end

local function fightLoop(d: Dragon, token: number)
	while alive(d, token) do
		if not fightLive() then
			if d.phase ~= "Perched" then
				setPhase(d, "Perched")
			end
			if not sleep(d, token, 0.5) then
				return
			end
			continue
		end
		local target = pickTarget(d)
		if target == nil then
			if d.phase ~= "Perched" then
				setPhase(d, "Perched")
			end
			if not sleep(d, token, 0.5) then
				return
			end
			continue
		end
		-- Warning: crouch on the wall, mark the circle under the target.
		local center = floorUnder(target.root.Position, d)
		d.model:SetAttribute("CircleCenter", center)
		d.model:SetAttribute("CircleRadius", CFG.CircleRadius)
		d.model:SetAttribute("CircleEndsAt", now() + CFG.CrouchSeconds + CFG.PounceSeconds)
		setPhase(d, "Crouch")
		fx("Screech", d.model)
		if not sleep(d, token, CFG.CrouchSeconds) then
			return
		end
		-- Attack: pounce onto the circle.
		setPhase(d, "Pounce")
		local from = d.model:GetPivot()
		local flat = Vector3.new(center.X - from.Position.X, 0, center.Z - from.Position.Z)
		local yaw = if flat.Magnitude > 0.1 then yawOf(flat.Unit) else d.yaw
		if not glide(d, token, from, pivotAt(center, yaw), CFG.PounceSeconds, CFG.PounceArcHeight) then
			return
		end
		impact(d, center)
		clearCircle(d)
		-- Recovery: on the ground, open to bonus damage.
		d.model:SetAttribute("RecoveryEndsAt", now() + CFG.RecoverySeconds)
		setPhase(d, "Recovery")
		if not sleep(d, token, CFG.RecoverySeconds) then
			return
		end
		d.model:SetAttribute("RecoveryEndsAt", nil)
		setPhase(d, "Return")
		if not glide(d, token, d.model:GetPivot(), d.perchPivot, CFG.ReturnSeconds, 8) then
			return
		end
		setPhase(d, "Perched")
		if not sleep(d, token, CFG.IdleSeconds) then
			return
		end
	end
end

-- Defeat -> claim window -------------------------------------------------------------------------------

local function claimTeamOf(d: Dragon): string?
	local teal, amber = d.damage.Teal or 0, d.damage.Amber or 0
	if teal > amber then
		return "Teal"
	elseif amber > teal then
		return "Amber"
	end
	return if teal > 0 then d.lastHitTeam else nil
end

local function defeat(d: Dragon)
	if not FIGHT_PHASES[d.phase] then
		return
	end
	d.token += 1
	local token = d.token
	clearCircle(d)
	d.model:SetAttribute("RecoveryEndsAt", nil)
	d.health = 0
	d.model:SetAttribute("Health", 0)
	setHitboxes(d, false)
	local team = claimTeamOf(d)
	d.claimTeam = team
	setPhase(d, "Defeated")
	fx("Screech", d.model)
	task.spawn(function()
		local rest = d.anchors.rest
		local point = standPoint(rest, d.model)
		local look = Vector3.new(rest.CFrame.LookVector.X, 0, rest.CFrame.LookVector.Z)
		local restYaw = if look.Magnitude > 0.01 then yawOf(look.Unit) else d.yaw
		if not glide(d, token, d.model:GetPivot(), pivotAt(point, restYaw), CFG.DefeatFlightSeconds, 5) then
			return
		end
		d.position = point
		d.model:SetAttribute("WingsFolded", true)
		if team == nil then
			notifyMatch("DragonDown", "The Roof Gnawer is down, but no team earned it.")
			if sleep(d, token, 2) then
				depart(d, "unclaimed")
			end
			return
		end
		d.claimOpenedAt = now()
		d.model:SetAttribute("ClaimTeam", team)
		d.model:SetAttribute("ClaimEndsAt", d.claimOpenedAt + CFG.ClaimWindowSeconds)
		setPhase(d, "Claimable")
		notifyMatch(
			"DragonDown",
			string.format(
				"Roof Gnawer down! %s has %d s to claim it at the saddle.",
				teamLabel(team),
				CFG.ClaimWindowSeconds
			)
		)
		if sleep(d, token, CFG.ClaimWindowSeconds) and d.phase == "Claimable" and not d.claimed then
			depart(d, "unclaimed")
		end
	end)
end

-- Validated weapon / melee damage on the hitboxes (WeaponSystem world handler).
local function onWorldHit(instance: Instance, amount: number, shooter: Player?): boolean
	local d = dragon
	if d == nil or not instance:IsDescendantOf(d.model) then
		return false
	end
	if not FIGHT_PHASES[d.phase] or not fightLive() or d.health <= 0 then
		return true -- the body still stops the shot
	end
	if typeof(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return true
	end
	local scale = if d.phase == "Recovery"
		then CFG.RecoveryDamageScale
		elseif d.phase == "Perched" or d.phase == "Crouch" then CFG.PerchDamageScale
		else 1
	local dealt = math.min(d.health, amount * scale)
	d.health -= dealt
	d.model:SetAttribute("Health", math.max(0, math.floor(d.health + 0.5)))
	local team = if shooter then TeamUtil.teamOf(shooter) else nil
	if team then
		d.damage[team] = (d.damage[team] or 0) + dealt
		d.lastHitTeam = team
		d.model:SetAttribute("Damage" .. team, math.floor(d.damage[team] + 0.5))
	end
	if d.health <= 0 then
		defeat(d)
	end
	return true
end

-- Spawn / clear ------------------------------------------------------------------------------------------

local function clear(reason: string)
	local d = dragon
	if d == nil then
		return
	end
	if d.rider then
		endRide(d, if reason == "left" then "left" else "reset")
	end
	d.token += 1
	dragon = nil
	d.model:Destroy()
	if d.anchors.temporary then
		d.anchors.temporary:Destroy()
	end
end

local function spawnDragon(anchors: Anchors): Dragon
	clear("respawn")
	local perch = anchors.perch
	local point = standPoint(perch)
	local look = Vector3.new(perch.CFrame.LookVector.X, 0, perch.CFrame.LookVector.Z)
	local yaw = if look.Magnitude > 0.01 then yawOf(look.Unit) else 0
	local pivot = pivotAt(point, yaw)
	local model = RoofGnawerModel.build(pivot)
	local seat = model:FindFirstChild("Seat") :: Seat
	model:SetAttribute("MaxHealth", CFG.MaxHealth)
	model:SetAttribute("Health", CFG.MaxHealth)
	model:SetAttribute("WingsFolded", false)
	model:SetAttribute("AirCFrame", anchors.airspace.CFrame)
	model:SetAttribute("AirSize", anchors.airspace.Size)
	model:SetAttribute("AirMargin", CFG.AirspaceMargin)
	local d: Dragon = {
		model = model,
		seat = seat,
		anchors = anchors,
		phase = "Perched",
		health = CFG.MaxHealth,
		token = 0,
		damage = { Teal = 0, Amber = 0 },
		lastHitTeam = nil,
		claimTeam = nil,
		claimOpenedAt = 0,
		claimed = false,
		rider = nil,
		rideEndsAt = 0,
		autopilot = false,
		flameReadyAt = 0,
		flameWindupUntil = 0,
		lastFlameReport = {},
		perchPivot = pivot,
		padPoint = Vector3.zero,
		position = point,
		yaw = yaw,
		updatedAt = now(),
		budget = 0,
		verticalBudget = 0,
		correctSeq = 0,
		controlCount = 0,
		controlWindow = os.clock(),
		blockClock = 0,
	}
	d.padPoint = standPoint(anchors.pad, model)
	model:SetAttribute("PadPoint", d.padPoint) -- the rider HUD marks the landing pad during "Landing soon"
	model.Parent = if anchors.temporary then anchors.temporary else anchors.folder.Parent or anchors.folder
	CollectionService:AddTag(model, TAG)
	dragon = d
	setPhase(d, "Perched")
	task.spawn(fightLoop, d, d.token)
	return d
end

local function ensureSpawned()
	if not CFG.Enabled then
		return
	end
	local index = State.get("MatchIndex")
	if spawnedMatch ~= nil and spawnedMatch == index then
		return -- once per round (MatchIndex), however the phases move
	end
	local anchors = activeAnchors()
	if anchors == nil then
		return
	end
	spawnedMatch = if typeof(index) == "number" then index else -1
	spawnDragon(anchors)
end

local function onPhase(phase: any)
	if phase == "PostMatch" or phase == "Waiting" then
		clear("round")
	elseif phase == "PreMatch" or phase == "Active" or phase == "SuddenDeath" then
		ensureSpawned()
	end
end

local function rateOk(player: Player): boolean
	local clock = os.clock()
	local window = actionWindows[player]
	if window == nil or clock - window.at > 1 then
		window = { at = clock, count = 0 }
		actionWindows[player] = window
	end
	local w = window :: { at: number, count: number }
	w.count += 1
	return w.count <= CFG.ActionRate
end

local function onAction(player: Player, action: any)
	if typeof(action) ~= "string" or not rateOk(player) then
		return
	end
	local d = dragon
	if d == nil then
		return
	end
	if action == "Claim" then
		-- "Claim Dragon" is a hold prompt (ClaimHoldSeconds) that only appears once the window is open
		-- here, so a claim arriving sooner than most of the hold came from a modified client racing it.
		if d.phase == "Claimable" and now() < d.claimOpenedAt + CFG.ClaimHoldSeconds * 0.75 then
			notify(player, "DragonClaimError", "Hold the prompt to claim the dragon.")
			return
		end
		local ok, message = tryClaim(d, player)
		if not ok then
			notify(player, "DragonClaimError", message)
		end
	elseif action == "Flame" then
		requestFlame(d, player)
	elseif action == "Dismount" then
		if d.rider and d.rider.player == player then
			endRide(d, "dismount")
		end
	end
end

local function riderIs(player: Player): Dragon?
	local d = dragon
	if d and d.rider and d.rider.player == player then
		return d
	end
	return nil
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
	Net.unreliable("DragonControl").OnServerEvent:Connect(onControl)
	WeaponSystem.addWorldHandler(onWorldHit)
	TeamSystem.CharacterDied:Connect(function(player: Player)
		local d = riderIs(player)
		if d then
			endRide(d, "died")
		end
	end)
	ReviveSystem.Downed:Connect(function(player: Player)
		local d = riderIs(player)
		if d then
			endRide(d, "downed")
		end
	end)
	local function watch(player: Player)
		player:GetAttributeChangedSignal("FlowState"):Connect(function()
			if player:GetAttribute("FlowState") ~= "InMatch" then
				local d = riderIs(player)
				if d then
					endRide(d, "left")
				end
			end
		end)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		local d = riderIs(player)
		if d then
			endRide(d, "left")
		end
		actionWindows[player] = nil
	end)
	RunService.Heartbeat:Connect(rideStep)
end

function RoofGnawerSystem.start()
	State.changed("Phase", onPhase)
	State.changed("ArenaId", function()
		clear("arena")
		spawnedMatch = nil
		onPhase(State.get("Phase"))
	end)
	onPhase(State.get("Phase"))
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

-- Temporary anchors around the player (any map), for testing without the Monastery.
local function devAnchors(player: Player?): Anchors?
	local root = rootOf(player)
	if root == nil then
		return nil
	end
	local hit = workspace:Raycast(root.Position, Vector3.new(0, -20, 0), geometryParams())
	local ground = if hit then hit.Position else root.Position - Vector3.new(0, 3, 0)
	local flatLook = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	flatLook = if flatLook.Magnitude > 0.01 then flatLook.Unit else Vector3.new(0, 0, -1)
	local basis = CFrame.lookAt(ground, ground + flatLook)
	local holder = Instance.new("Folder")
	holder.Name = "RoofGnawerDevAnchors"
	local folder = Instance.new("Folder")
	folder.Name = "RoofGnawer"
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
	-- A pillar 30 studs ahead with the perch on top, facing back toward the player.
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
	pad.Color = Config.RoofGnawer.CircleColor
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
			"no dragon (arena anchors: %s, spawnedMatch=%s, devLive=%s)",
			if anchors then "yes" else "no",
			tostring(spawnedMatch),
			tostring(devLive)
		)
	end
	local rider = d.rider
	local t = now()
	return string.format(
		"phase=%s hp=%.0f/%d dmg Teal=%.0f Amber=%.0f lastHit=%s claimTeam=%s claimed=%s rider=%s riderTeam=%s rideLeft=%s autopilot=%s flameReadyIn=%.1f flameBlocked=%s live=%s devLive=%s",
		d.phase,
		d.health,
		CFG.MaxHealth,
		d.damage.Teal or 0,
		d.damage.Amber or 0,
		tostring(d.lastHitTeam),
		tostring(d.claimTeam),
		tostring(d.claimed),
		if rider then (if rider.player then rider.player.Name else rider.character.Name) else "none",
		if rider then rider.team else "-",
		if rider then string.format("%.1f", d.rideEndsAt - t) else "-",
		tostring(d.autopilot),
		math.max(0, d.flameReadyAt - t),
		tostring(flameBlockReason(d)),
		tostring(State.isCombatLive()),
		tostring(devLive)
	)
end

local function waitForPhase(d: Dragon, phase: string, seconds: number): boolean
	local untilT = os.clock() + seconds
	while os.clock() < untilT do
		if dragon ~= d then
			return false
		end
		if d.phase == phase then
			return true
		end
		task.wait(0.1)
	end
	return d.phase == phase
end

-- Defeat crediting `team` (tie: both teams equal, the final hit by `team`).
local function devDefeat(d: Dragon, team: string, tie: boolean): string
	if not FIGHT_PHASES[d.phase] then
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
	local d = dragon
	if d == nil then
		return nil, "no dragon; /cwdragon spawn first"
	end
	if d.phase ~= "Claimable" then
		if FIGHT_PHASES[d.phase] then
			devDefeat(d, team, false)
		end
		if not waitForPhase(d, "Claimable", CFG.DefeatFlightSeconds + 2) then
			return nil, "dragon did not become claimable (phase " .. d.phase .. ")"
		end
	end
	local root = rootOf(player)
	if root then
		root.CFrame = CFrame.new(d.seat.Position + d.seat.CFrame.RightVector * 4 + Vector3.new(0, -2, 0))
	end
	return d, nil
end

function RoofGnawerSystem.dev(player: Player?, args: { string }): string
	local sub = string.lower(args[2] or "state")
	local d = dragon
	if sub == "state" then
		return describe(d)
	elseif sub == "spawn" then
		local anchors = if string.lower(args[3] or "") == "here" then devAnchors(player) else activeAnchors()
		if anchors == nil then
			return "no anchors: the active arena has no Encounters.RoofGnawer (use /cwdragon spawn here)"
		end
		spawnDragon(anchors)
		return "spawned on the perch. "
			.. (if fightLive() then "Fight is live." else "Combat is not live: /cwdragon live on to let it fight.")
	elseif sub == "live" then
		devLive = string.lower(args[3] or "on") ~= "off"
		return "devLive=" .. tostring(devLive)
	elseif sub == "clear" then
		clear("dev")
		return "cleared"
	elseif d == nil then
		return "no dragon; /cwdragon spawn [here] first"
	elseif sub == "hp" then
		local value = tonumber(args[3] or "")
		if value == nil then
			return "usage: /cwdragon hp <n>"
		end
		d.health = math.clamp(value, 1, CFG.MaxHealth)
		d.model:SetAttribute("Health", math.floor(d.health))
		return "hp=" .. d.health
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
		local ok, message = tryClaim(ready, player)
		return (if ok then "claimed: " else "refused: ") .. message
	elseif sub == "race" then
		-- Two teammates claim in the same server frame: you and a friendly bot (or dummy stand-in).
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
			mate = devDummy(team, "FriendlyClaimer", ready.seat.Position)
			mateKind = "dummy stand-in (no friendly bot alive)"
		end
		local teammate = mate :: Model
		teammate:PivotTo(CFrame.new(ready.seat.Position + ready.seat.CFrame.RightVector * -4 + Vector3.new(0, -2, 0)))
		task.wait(0.2)
		local order = string.lower(args[3] or "")
		local meFirst = if order == "me" then true elseif order == "bot" then false else math.random() < 0.5
		local first: Player | Model = if meFirst then player else teammate
		local second: Player | Model = if meFirst then teammate else player
		-- Same frame, no yield between the two claims (like two remote events in one server step).
		local ok1, m1 = tryClaim(ready, first)
		local ok2, m2 = tryClaim(ready, second)
		if not ok2 and second == player then
			notify(player, "DragonClaimError", m2)
		end
		return string.format(
			"claim race (%s): first=%s -> %s (%s); second=%s -> %s (%s); rider=%s",
			mateKind,
			first.Name,
			if ok1 then "ACCEPTED" else "refused",
			m1,
			second.Name,
			if ok2 then "ACCEPTED" else "refused",
			m2,
			if ready.rider then ready.rider.character.Name else "none"
		)
	elseif sub == "ride" then
		local word = string.lower(args[3] or "")
		if word == "default" or word == "" then
			devRideSeconds = nil
			return "ride length back to " .. CFG.RideSeconds .. " s"
		end
		local seconds = tonumber(word)
		if seconds == nil or seconds <= 0 then
			return "usage: /cwdragon ride <seconds|default>"
		end
		devRideSeconds = seconds
		if d.rider then
			d.rideEndsAt = now() + seconds
			d.model:SetAttribute("RideEndsAt", d.rideEndsAt)
			return string.format("next rides last %.1f s; current ride now ends in %.1f s", seconds, seconds)
		end
		return string.format("next rides last %.1f s", seconds)
	elseif sub == "targets" then
		-- An enemy and a friendly target under the flight path (16 studs ahead of the dragon, 5 apart).
		local team = TeamUtil.teamOf(player) or "Teal"
		if d.rider then
			team = d.rider.team
		end
		local pivot = pivotAt(d.position, d.yaw)
		local params = geometryParams({ d.model })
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
			"EnemyTarget (%s) and FriendlyTarget (%s) placed 16 studs ahead; fly over them and Flame Burst, or /cwdragon flame",
			TeamUtil.other(team :: any),
			team
		)
	elseif sub == "flame" then
		if player == nil or d.rider == nil or d.rider.player ~= player then
			return "you are not riding the dragon"
		end
		local result = requestFlame(d, player)
		if result ~= "windup" then
			return "flame refused: " .. result
		end
		d.lastFlameReport = {}
		task.wait(CFG.FlameWindup + 0.1)
		return "flame burst: "
			.. (
				if #d.lastFlameReport > 0
					then table.concat(d.lastFlameReport, "; ")
					else "no burst (ride ended during the windup?)"
			)
	elseif sub == "end" then
		if d.rider then
			endRide(d, "dismount")
			return "ride ended"
		end
		return "nobody riding"
	end
	return "usage: /cwdragon [state|spawn [here]|live on|off|hp <n>|defeat [tie] <team>|claim|race [me|bot]|ride <s|default>|targets [bots]|flame|end|clear]"
end

return RoofGnawerSystem
