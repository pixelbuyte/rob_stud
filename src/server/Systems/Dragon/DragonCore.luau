--!strict
-- [DragonV2] Shared state and helpers for the dragon encounter: RoofGnawerSystem (orchestrator: spawn,
-- damage, defeat, claim, remotes, dev) and the modules next to this one: DragonWild (wild AI and its five
-- moves), DragonRide (mount, ride, mounted HP, six skills, landing) and DragonBench (HP benchmark).
-- Server only. Tuning: src/shared/Encounters/DragonConfig.luau. Spec + tests: docs/blackline/DRAGON_V2.md.
--
-- Where the model lives: workspace.BlacklineGadgets (falls back to the arena's Encounters folder). Shots
-- still hit its hitboxes (WeaponSystem's shot filter keeps gadgets), but every "is this a wall?" query in
-- the game skips that folder: bots can see (and shoot) a rider on its back, a muzzle near the body is not
-- refused, blasts and props see through it. Clients find the model by its tag (BlacklineRoofGnawer).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local DragonConfig = require(Shared.Encounters.DragonConfig)
local Systems = script.Parent.Parent
local MapSystem = require(Systems.MapSystem)

local Core = {}

Core.Config = DragonConfig
Core.RG = Config.RoofGnawer
Core.TAG = "BlacklineRoofGnawer"

local FLIGHT = DragonConfig.Flight
local WILD = DragonConfig.Wild
local SURFACE_GAP = 0.05

export type Anchors = {
	folder: Instance,
	perch: BasePart,
	courtyard: BasePart,
	airspace: BasePart,
	pad: BasePart,
	rest: BasePart,
	entrance: BasePart?,
	exit: BasePart?,
	flightPoints: { Vector3 },
	authoredLane: boolean,
	variant: string,
	clawSnatch: boolean,
	temporary: Instance?, -- dev "spawn here" anchors (destroyed with the dragon)
}

export type Rider = {
	player: Player?, -- nil for a dev rider (bot / dummy): skills are refused
	character: Model,
	humanoid: Humanoid,
	team: string,
	connections: { RBXScriptConnection },
}

export type Hold = {
	player: Player?,
	character: Model,
	humanoid: Humanoid,
	root: BasePart,
	team: string,
	endsAt: number,
	lastHealth: number,
	lastArmor: number,
}

export type Burn = { id: string, center: Vector3, radius: number, endsAt: number }

export type Snatch = {
	victim: Model,
	player: Player?,
	root: BasePart,
	humanoid: Humanoid,
	wasAnchored: boolean,
	team: string,
	drop: Vector3?,
	fallback: Vector3,
	connections: { RBXScriptConnection },
	released: boolean,
}

export type Dragon = {
	serial: number,
	model: Model,
	seat: Seat,
	anchors: Anchors,
	variant: string,
	look: DragonConfig.Variant,
	lava: { BasePart },
	phase: string,
	where: string, -- "perch" | "ground" | "air"
	health: number, -- wild pool
	token: number, -- bumped to cancel whatever sequence (fight loop, glide, claim window, skill) is running
	damage: { [string]: number },
	lastHitTeam: string?,
	recent: { [Instance]: { amount: number, at: number } },
	exposedUntil: number,
	passive: boolean,
	frozen: boolean,
	benchTally: ((amount: number, attacker: Instance?, instance: Instance?) -> ())?,
	forcedMove: string?,
	forcedTarget: Model?,
	groundMoves: number,
	moveReadyAt: { [string]: number },
	snatch: Snatch?,
	-- claim
	claimTeam: string?,
	claimOpenedAt: number,
	claimEndsAt: number,
	claimed: boolean,
	hold: Hold?,
	-- ride
	rider: Rider?,
	rideEndsAt: number,
	autopilot: boolean,
	crashing: boolean,
	crashTarget: Vector3,
	crashEndsAt: number,
	mountedHealth: number,
	recoveryUntil: number,
	ready: { [string]: number },
	sightUsed: boolean,
	busyUntil: number,
	motionUntil: number,
	benchHold: boolean,
	burns: { [string]: Burn },
	breathing: boolean,
	scanned: { [Model]: boolean },
	-- movement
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
	-- fx
	idSeq: number,
	telegraphs: { [string]: boolean },
	lastReport: { string },
}

export type Target = { model: Model, player: Player?, team: string?, root: BasePart, humanoid: Humanoid }

Core.state = {
	dragon = nil :: Dragon?,
	devLive = false,
	devRideSeconds = nil :: number?,
	serial = 0,
	benchRunning = false,
}

-- Basics -------------------------------------------------------------------------------------------------

function Core.now(): number
	return workspace:GetServerTimeNow()
end

function Core.yawOf(look: Vector3): number
	return math.atan2(-look.X, -look.Z)
end

function Core.pivotAt(position: Vector3, yaw: number): CFrame
	return CFrame.new(position) * CFrame.Angles(0, yaw, 0)
end

function Core.lookOf(yaw: number): Vector3
	return CFrame.Angles(0, yaw, 0).LookVector
end

-- Horizontal unit vector of `v`, or nil when it is (nearly) vertical or zero.
function Core.flat(v: Vector3): Vector3?
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude < 1e-3 then
		return nil
	end
	return f.Unit
end

function Core.flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

function Core.fightLive(): boolean
	return State.isCombatLive() or Core.state.devLive
end

function Core.inMatch(player: Player): boolean
	local flow = player:GetAttribute("FlowState")
	return flow == "InMatch" or (flow == nil and RunService:IsStudio())
end

function Core.teamLabel(team: string?): string
	if team == "Teal" or team == "Amber" then
		return (Config.Teams :: any)[team].DisplayName
	end
	return "NOBODY"
end

function Core.notify(player: Player?, kind: string, text: string)
	if player and player.Parent == Players then
		Net.event("FlowNotice"):FireClient(player, kind, text)
	end
end

-- Everyone in the match (and Studio testers without a flow state).
function Core.notifyMatch(kind: string, text: string, except: Player?)
	for _, player in Players:GetPlayers() do
		if player ~= except and Core.inMatch(player) then
			Core.notify(player, kind, text)
		end
	end
end

function Core.fx(d: Dragon, kind: string, a: any?, b: any?)
	Net.event("DragonFx"):FireAllClients(kind, d.model, a, b)
end

function Core.fxTo(player: Player?, d: Dragon, kind: string, a: any?, b: any?)
	if player and player.Parent == Players then
		Net.event("DragonFx"):FireClient(player, kind, d.model, a, b)
	end
end

function Core.newId(d: Dragon, prefix: string): string
	d.idSeq += 1
	return string.format("%s%d:%d", prefix, d.serial, d.idSeq)
end

-- Geometry ---------------------------------------------------------------------------------------------

function Core.halfHeight(part: BasePart): number
	local cf, size = part.CFrame, part.Size
	return 0.5 * (math.abs(cf.XVector.Y) * size.X + math.abs(cf.YVector.Y) * size.Y + math.abs(cf.ZVector.Y) * size.Z)
end

-- World-axis half extents of a (possibly rotated) part.
local function extents(part: BasePart): Vector3
	local cf, s = part.CFrame, part.Size
	local x = math.abs(cf.XVector.X) * s.X + math.abs(cf.YVector.X) * s.Y + math.abs(cf.ZVector.X) * s.Z
	local y = math.abs(cf.XVector.Y) * s.X + math.abs(cf.YVector.Y) * s.Y + math.abs(cf.ZVector.Y) * s.Z
	local z = math.abs(cf.XVector.Z) * s.X + math.abs(cf.YVector.Z) * s.Y + math.abs(cf.ZVector.Z) * s.Z
	return Vector3.new(x, y, z) / 2
end

-- Map geometry only: no characters, bots, dummies, gadgets (the dragon lives there), vehicles,
-- cosmetics or runtime objects; non-collidable parts (decor, zones, markers, lava glow) are ignored.
function Core.geometryParams(extra: { Instance }?): RaycastParams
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
	local d = Core.state.dragon
	if d then
		params:AddToFilter(d.model)
	end
	if extra then
		for _, instance in extra do
			params:AddToFilter(instance)
		end
	end
	return params
end

-- Like geometryParams, but Terrain water is a surface (floor checks must see it).
function Core.floorParams(extra: { Instance }?): RaycastParams
	local params = Core.geometryParams(extra)
	params.IgnoreWater = false
	return params
end

-- Where something stands at an anchor: the collidable surface under it, else the part's top.
function Core.standPoint(part: BasePart, ignore: Instance?): Vector3
	local top = part.Position + Vector3.new(0, Core.halfHeight(part), 0)
	local hit = workspace:Raycast(
		top + Vector3.new(0, 0.5, 0),
		Vector3.new(0, -40, 0),
		Core.geometryParams(if ignore then { ignore } else nil)
	)
	if hit and hit.Position.Y >= top.Y - 30 then
		return hit.Position
	end
	return top
end

function Core.inZone(zone: BasePart, point: Vector3, below: number, above: number): boolean
	local o = zone.CFrame:PointToObjectSpace(point)
	local h = zone.Size / 2
	return math.abs(o.X) <= h.X and math.abs(o.Z) <= h.Z and o.Y >= -h.Y - below and o.Y <= h.Y + above
end

function Core.clampZone(zone: BasePart, point: Vector3, margin: number): Vector3
	local o = zone.CFrame:PointToObjectSpace(point)
	local h = (zone.Size / 2 - Vector3.one * margin):Max(Vector3.zero)
	return zone.CFrame:PointToWorldSpace(
		Vector3.new(math.clamp(o.X, -h.X, h.X), math.clamp(o.Y, -h.Y, h.Y), math.clamp(o.Z, -h.Z, h.Z))
	)
end

-- Horizontal clamp only (keeps the height).
function Core.clampZoneFlat(zone: BasePart, point: Vector3, margin: number): Vector3
	local o = zone.CFrame:PointToObjectSpace(point)
	local h = (zone.Size / 2 - Vector3.one * margin):Max(Vector3.zero)
	local inside =
		zone.CFrame:PointToWorldSpace(Vector3.new(math.clamp(o.X, -h.X, h.X), o.Y, math.clamp(o.Z, -h.Z, h.Z)))
	return Vector3.new(inside.X, point.Y, inside.Z)
end

function Core.zoneBottom(zone: BasePart): number
	return zone.Position.Y - Core.halfHeight(zone)
end

function Core.zoneTop(zone: BasePart): number
	return zone.Position.Y + Core.halfHeight(zone)
end

-- The drone / bike sweep: stop short of the first surface, never cross one (nil = started inside).
-- `radius` defaults to Flight.BodyRadius (pass Core.bodyRadius(d) for the dragon's size).
function Core.sweep(from: Vector3, path: Vector3, params: RaycastParams, radius: number?): Vector3?
	local length = path.Magnitude
	if length < 0.001 then
		return from
	end
	local r = radius or FLIGHT.BodyRadius
	local unit = path.Unit
	local allowed = length
	local sphere = workspace:Spherecast(from, r, path, params)
	if sphere then
		allowed = math.max(0, sphere.Distance - SURFACE_GAP)
	end
	local ray = workspace:Raycast(from, unit * (allowed + r + SURFACE_GAP), params)
	if ray then
		allowed = math.min(allowed, math.max(0, ray.Distance - r - SURFACE_GAP))
	end
	local to = from + unit * allowed
	if allowed > 0.001 and workspace:Raycast(to, from - to, params) then
		return nil
	end
	return to
end

-- The first collidable surface under `point` (searching from 2 studs above it), or nil.
function Core.floorUnder(point: Vector3, depth: number?, extra: { Instance }?): Vector3?
	local hit = workspace:Raycast(
		point + Vector3.new(0, 2, 0),
		Vector3.new(0, -((depth or 40) + 2), 0),
		Core.geometryParams(extra)
	)
	return if hit then hit.Position else nil
end

-- Lava parts (EmberIsle's LavaDps convention, a Lava attribute / tag, or a name starting with "Lava").
-- They are usually CanQuery false, so floor rays can't see them: safeFloor checks their footprints.
local function isLava(part: BasePart): boolean
	if part:GetAttribute("LavaDps") ~= nil or part:GetAttribute("Lava") == true then
		return true
	end
	if CollectionService:HasTag(part, "Lava") then
		return true
	end
	return string.sub(string.lower(part.Name), 1, 4) == "lava"
end

function Core.collectLava(root: Instance?): { BasePart }
	local list: { BasePart } = {}
	if root == nil then
		return list
	end
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") and isLava(d) then
			table.insert(list, d)
		end
	end
	return list
end

function Core.overLava(d: Dragon?, p: Vector3): boolean
	if d == nil then
		return false
	end
	for _, part in d.lava do
		if part.Parent then
			local e = extents(part)
			local c = part.Position
			if
				math.abs(p.X - c.X) <= e.X + 2
				and math.abs(p.Z - c.Z) <= e.Z + 2
				and p.Y >= c.Y - e.Y - 4
				and p.Y <= c.Y + e.Y + 10
			then
				return true
			end
		end
	end
	return false
end

-- Solid, standable floor under `point` within `maxDrop`: collidable map geometry, not water, not over
-- lava, not a steep slope. nil = no safe floor there (an edge, the void, water or lava).
function Core.safeFloor(d: Dragon?, point: Vector3, maxDrop: number, extra: { Instance }?): Vector3?
	local hit =
		workspace:Raycast(point + Vector3.new(0, 2, 0), Vector3.new(0, -(maxDrop + 2), 0), Core.floorParams(extra))
	if hit == nil or hit.Material == Enum.Material.Water or hit.Normal.Y < 0.55 then
		return nil
	end
	if hit.Instance:GetAttribute("LavaDps") ~= nil or Core.overLava(d, hit.Position) then
		return nil
	end
	return hit.Position
end

-- Room for a standing character on `floor` (nothing collidable in a 2 x 4.6 x 2 box above it).
function Core.clearSpace(floor: Vector3, extra: { Instance }?): boolean
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = Core.geometryParams(extra).FilterDescendantsInstances
	params.RespectCanCollide = true
	local parts =
		workspace:GetPartBoundsInBox(CFrame.new(floor + Vector3.new(0, 3.1, 0)), Vector3.new(2, 4.6, 2), params)
	return #parts == 0
end

-- Line of sight between two points through map geometry only.
function Core.clearLine(from: Vector3, to: Vector3, extra: { Instance }?): boolean
	local offset = to - from
	if offset.Magnitude < 0.05 then
		return true
	end
	return workspace:Raycast(from, offset, Core.geometryParams(extra)) == nil
end

-- Shapes on the floor. `center` is a floor point; roots stand about 3 studs above the floor.
function Core.inCircle(p: Vector3, center: Vector3, radius: number, height: number?): boolean
	return Core.flatDistance(p, center) <= radius and math.abs(p.Y - (center.Y + 3)) <= (height or WILD.HitHeight)
end

-- Arc / fan / cone on the floor: within `radius` and within angle / 2 (FULL angle in degrees) of `dir`.
function Core.inSector(
	p: Vector3,
	center: Vector3,
	dir: Vector3,
	radius: number,
	angle: number,
	height: number?
): boolean
	if math.abs(p.Y - (center.Y + 3)) > (height or WILD.HitHeight) then
		return false
	end
	local off = Vector3.new(p.X - center.X, 0, p.Z - center.Z)
	local distance = off.Magnitude
	if distance > radius then
		return false
	end
	if distance < 2.5 then
		return true
	end
	local f = Core.flat(dir)
	if f == nil then
		return true
	end
	return off.Unit:Dot(f) >= math.cos(math.rad(angle / 2))
end

-- Combatants ----------------------------------------------------------------------------------------------

-- Living combatants (players on a team with a character, bots) plus, in Studio, test dummies.
function Core.targets(): { Target }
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

function Core.hasOpposingTeam(team: string): boolean
	for _, c in MapSystem.combatants() do
		-- Players count only while in the match (not in HQ, results or spectating); bots always do.
		if c.team ~= team and (c.player == nil or Core.inMatch(c.player)) then
			return true
		end
	end
	-- Studio: an enemy test dummy counts, so one human can test the skills without bots.
	if RunService:IsStudio() then
		for _, dummy in MapSystem.dummies:GetChildren() do
			local dummyTeam = dummy:GetAttribute("CrosswireTeam")
			local humanoid = dummy:FindFirstChildOfClass("Humanoid")
			if
				typeof(dummyTeam) == "string"
				and dummyTeam ~= team
				and humanoid
				and humanoid.Health > 0
				and dummy:GetAttribute("DragonBench") == nil
			then
				return true
			end
		end
	end
	return false
end

-- Phase / sequences ---------------------------------------------------------------------------------------

function Core.setPhase(d: Dragon, phase: string)
	if d.phase == phase then
		return
	end
	d.phase = phase
	d.model:SetAttribute("Phase", phase)
	d.model:SetAttribute("PhaseAt", Core.now())
end

-- Hitboxes take shots while it fights and while it is ridden; off while it rests / is claimable.
function Core.setHitboxes(d: Dragon, on: boolean)
	for _, name in { "Hitbox", "HitboxHead", "HitboxThroat" } do
		local part = d.model:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			part.CanQuery = on
		end
	end
end

function Core.clearCircle(d: Dragon)
	d.model:SetAttribute("CircleCenter", nil)
	d.model:SetAttribute("CircleRadius", nil)
	d.model:SetAttribute("CircleEndsAt", nil)
end

function Core.alive(d: Dragon, token: number): boolean
	return Core.state.dragon == d and d.token == token and d.model.Parent ~= nil
end

function Core.sleep(d: Dragon, token: number, seconds: number): boolean
	local untilT = os.clock() + seconds
	while os.clock() < untilT do
		task.wait(math.min(0.1, math.max(0, untilT - os.clock())))
		if not Core.alive(d, token) then
			return false
		end
	end
	return Core.alive(d, token)
end

-- Server-moved glide from one pivot to another with an arc (false = cancelled). `onStep` runs after each
-- step with the new pivot (the claw snatch pins its victim there).
function Core.glide(
	d: Dragon,
	token: number,
	from: CFrame,
	to: CFrame,
	seconds: number,
	arc: number,
	onStep: ((CFrame) -> ())?
): boolean
	local start = os.clock()
	while true do
		if not Core.alive(d, token) then
			return false
		end
		local a = math.clamp((os.clock() - start) / math.max(seconds, 0.05), 0, 1)
		local position = from.Position:Lerp(to.Position, a) + Vector3.new(0, arc * 4 * a * (1 - a), 0)
		local pivot = CFrame.new(position) * from.Rotation:Lerp(to.Rotation, a)
		d.model:PivotTo(pivot)
		d.position = position
		if onStep then
			onStep(pivot)
		end
		if a >= 1 then
			break
		end
		RunService.Heartbeat:Wait()
	end
	d.yaw = Core.yawOf(to.LookVector)
	return true
end

-- The snout point: the model's MouthOffset attribute (pivot-local, fitted to the imported kit by
-- RoofGnawerModel), else the placeholder's Flight.MouthOffset. The client's DragonVfx uses the same point.
function Core.mouthOffset(d: Dragon): Vector3
	local v = d.model:GetAttribute("MouthOffset")
	return if typeof(v) == "Vector3" then v else FLIGHT.MouthOffset
end

function Core.mouth(d: Dragon): Vector3
	return Core.pivotAt(d.position, d.yaw):PointToWorldSpace(Core.mouthOffset(d))
end

-- Size (DragonConfig.Size): multiplies ranges tied to body reach; never damage.
function Core.sizeFactor(d: Dragon): number
	return DragonConfig.sizeFactor(d.model)
end

function Core.halfLength(d: Dragon): number
	return DragonConfig.halfLength(d.model)
end

-- A reach-based radius grown by the body length past the placeholder's (DragonConfig.reach).
function Core.reach(d: Dragon, base: number): number
	return DragonConfig.reach(d.model, base)
end

-- Flight wall-check sphere (radius, height of its centre above the pivot): fitted to the imported kit's
-- body (BodyRadius / BodyCenterY attributes), else the placeholder's Flight numbers.
function Core.bodyRadius(d: Dragon): number
	local r = DragonConfig.bodySphere(d.model)
	return r
end

function Core.bodyHeight(d: Dragon): number
	local _, y = DragonConfig.bodySphere(d.model)
	return y
end

-- Ridden pivot clamp: AirspaceMargin on every side plus, where the arena opts in (AirspaceZone BodyInset,
-- copied to the model's AirBodyShare), that share of half the body length horizontally
-- (DragonConfig.airHalf), so a big body stays out of the Monastery's roofs and walls.
function Core.clampAir(d: Dragon, point: Vector3): Vector3
	local zone = d.anchors.airspace
	local share = DragonConfig.insetShare(d.model, "AirBodyShare")
	local h = DragonConfig.airHalf(zone.Size, Core.RG.AirspaceMargin, Core.halfLength(d), share)
	local o = zone.CFrame:PointToObjectSpace(point)
	return zone.CFrame:PointToWorldSpace(
		Vector3.new(math.clamp(o.X, -h.X, h.X), math.clamp(o.Y, -h.Y, h.Y), math.clamp(o.Z, -h.Z, h.Z))
	)
end

-- Where claim distances are measured from: the model's ClaimPoint (standing-root height under the saddle),
-- else the seat.
function Core.claimPoint(d: Dragon): Vector3
	local part = d.model:FindFirstChild("ClaimPoint")
	if part and part:IsA("BasePart") then
		return part.Position
	end
	return d.seat.Position
end

-- Telegraphs / fx -----------------------------------------------------------------------------------------

-- Sends a Telegraph (DragonFx) and remembers it so a cancel can clear it. Returns its id.
function Core.telegraph(d: Dragon, spec: { [string]: any }): string
	local id = Core.newId(d, "t")
	spec.id = id
	d.telegraphs[id] = true
	Core.fx(d, "Telegraph", spec)
	return id
end

function Core.clearTelegraph(d: Dragon, id: string?)
	if id and d.telegraphs[id] then
		d.telegraphs[id] = nil
		Core.fx(d, "TelegraphClear", id)
	end
end

function Core.clearTelegraphs(d: Dragon)
	for id in d.telegraphs do
		Core.fx(d, "TelegraphClear", id)
	end
	table.clear(d.telegraphs)
end

function Core.moveFx(d: Dragon, moveId: string, phase: string, endsAt: number)
	d.model:SetAttribute("MoveId", moveId)
	d.model:SetAttribute("MovePhase", phase)
	Core.fx(d, "Move", moveId, { phase = phase, endsAt = endsAt })
end

-- Knockback ----------------------------------------------------------------------------------------------

-- Where a push of up to `distance` studs along `dir` (horizontal) can safely take this target: it stops
-- before walls, ledges (more than 4 studs down), water, lava and the edge of the fight zone. nil = no move.
function Core.safePush(d: Dragon, target: Target, dir: Vector3, distance: number): Vector3?
	local flatDir = Core.flat(dir)
	if flatDir == nil or distance <= 0 then
		return nil
	end
	local root = target.root
	local ignore = { target.model }
	local startFloor = Core.safeFloor(d, root.Position, 8, ignore)
	if startFloor == nil then
		return nil
	end
	local hover = math.clamp(root.Position.Y - startFloor.Y, 1, 6)
	local params = Core.geometryParams(ignore)
	local zone = d.anchors.courtyard
	local current = Vector3.new(root.Position.X, startFloor.Y + hover, root.Position.Z)
	local best: Vector3? = nil
	local travelled = 0
	local step = 2
	while travelled + step <= distance + 1e-3 do
		if workspace:Spherecast(current, 1.3, flatDir * step, params) then
			break -- a wall
		end
		local nextPos = current + flatDir * step
		local floor = Core.safeFloor(d, nextPos, hover + 6, ignore)
		if floor == nil or floor.Y < startFloor.Y - 4 or floor.Y > startFloor.Y + 2.5 then
			break -- an edge, water, lava or a step too tall
		end
		if not Core.inZone(zone, floor, 6, 40) then
			break -- the edge of the fight area
		end
		current = Vector3.new(nextPos.X, floor.Y + hover, nextPos.Z)
		best = current
		travelled += step
	end
	return best
end

-- Moves a character's root to `to` over `seconds` with a small hop, without physics (root anchored and
-- server-moved, like Bellvine's hold), then hands physics back to its owner. Only ever called with a
-- destination safePush (or the snatch drop check) accepted.
function Core.shift(target: Target, to: Vector3, seconds: number)
	local model, root, humanoid = target.model, target.root, target.humanoid
	if
		model:GetAttribute("DragonSnatched")
		or model:GetAttribute("BellvineHeld")
		or model:GetAttribute("DragonShifted")
		or model:GetAttribute("DragonRider")
	then
		return
	end
	if humanoid.Sit or humanoid.SeatPart ~= nil or root.Anchored then
		return
	end
	local from = root.Position
	if (to - from).Magnitude < 0.5 then
		return
	end
	model:SetAttribute("DragonShifted", true)
	root.AssemblyLinearVelocity = Vector3.zero
	root.Anchored = true
	local rotation = root.CFrame.Rotation
	local start = os.clock()
	task.spawn(function()
		while root.Parent ~= nil and humanoid.Health > 0 do
			local a = math.clamp((os.clock() - start) / math.max(seconds, 0.05), 0, 1)
			root.CFrame = CFrame.new(from:Lerp(to, a) + Vector3.new(0, 1.5 * 4 * a * (1 - a), 0)) * rotation
			if a >= 1 then
				break
			end
			RunService.Heartbeat:Wait()
		end
		if root.Parent then
			root.Anchored = false
			local player = target.player
			pcall(function()
				if player and player.Parent == Players then
					root:SetNetworkOwner(player)
				else
					root:SetNetworkOwner(nil)
				end
			end)
		end
		if model.Parent then
			model:SetAttribute("DragonShifted", nil)
		end
	end)
end

-- Leaving -------------------------------------------------------------------------------------------------

function Core.destroy(d: Dragon)
	if Core.state.dragon == d then
		Core.state.dragon = nil
	end
	d.token += 1
	d.model:Destroy()
	if d.anchors.temporary then
		d.anchors.temporary:Destroy()
	end
end

-- Departure: rises (or flies to the Exit anchor) and leaves for the rest of the round.
function Core.depart(d: Dragon, reason: string)
	if Core.state.dragon ~= d then
		return
	end
	d.token += 1
	local token = d.token
	Core.clearTelegraphs(d)
	Core.clearCircle(d)
	for _, key in { "ClaimTeam", "ClaimEndsAt", "ClaimHolderId", "ClaimHoldEndsAt", "ExposedUntil", "MoveId" } do
		d.model:SetAttribute(key, nil)
	end
	d.model:SetAttribute("WingsFolded", false)
	Core.setHitboxes(d, false)
	Core.setPhase(d, "Departing")
	if reason == "unclaimed" then
		Core.notifyMatch("DragonGone", string.format("The %s flew off.", d.look.displayName))
	end
	task.spawn(function()
		local from = d.model:GetPivot()
		-- No Exit anchor (Monastery): fly out forward (the model faces -Z) and up, on a rising arc.
		local away = from * CFrame.new(0, 70, -50)
		local exit = d.anchors.exit
		if exit then
			local look = Core.flat(exit.Position - from.Position) or Core.lookOf(d.yaw)
			away = Core.pivotAt(exit.Position, Core.yawOf(look))
		end
		Core.glide(d, token, from, away, WILD.DepartSeconds, if exit then 6 else 10)
		if Core.alive(d, token) then
			Core.destroy(d)
		end
	end)
end

function Core.padPivot(d: Dragon): CFrame
	return Core.pivotAt(d.padPoint, d.yaw)
end

-- After a ride: glide onto the landing pad, fold the wings, then leave.
function Core.landAndDepart(d: Dragon)
	local token = d.token
	task.spawn(function()
		local from = d.model:GetPivot()
		local to = Core.padPivot(d)
		local distance = (to.Position - from.Position).Magnitude
		if distance > 0.5 then
			local seconds = math.max(Core.RG.LandSeconds, distance / Core.RG.Speed)
			if not Core.glide(d, token, from, to, seconds, 0) then
				return
			end
		end
		d.position = d.padPoint
		d.model:SetAttribute("WingsFolded", true)
		if Core.sleep(d, token, 2) then
			Core.depart(d, "rode")
		end
	end)
end

return Core
