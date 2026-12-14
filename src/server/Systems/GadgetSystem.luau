--!strict
-- BLACKLINE gadgets, server side. Owns cooldowns, placement, flight, scanning and breaching.
--   Recon Drone: launched just in front of the player and flown by them. The pilot's client sends
--     its predicted pose on DroneControl (~20 Hz); the server checks speed (a movement budget that
--     refills with time), range, ceiling, map bounds and that the path is clear, applies it, and
--     writes Correct + CorrectSeq when it had to clamp. The battery (duration) runs out, the pilot
--     can recall it (GadgetUse again), shots destroy it, it dies with the pilot, and geometry that
--     closes on it (a door, deck or shutter) destroys it. Every scanInterval it marks enemies in a
--     cone around where its camera looks, within scanRadius and in line of sight: a marked
--     character gets SpottedUntil (server time) and SpottedTeam, and clients outline it for that
--     team. Shots damage the drone through WeaponSystem's world-hit handlers.
--     The pilot can also fight from it (DroneFire): a hitscan gun (gunRate, gunAmmo per flight) and
--     grenades (grenades per flight) that fly on a ballistic arc and burst on impact or after
--     grenadeFuse. Both start at the server's drone position; damage goes through
--     WeaponSystem.damage (kill credit, friendly fire and confirms follow the gun rules), and the
--     pilot takes half of their own grenade. Ammo / Grenades are published on the drone model.
--   Breaching Charge: raycast from the head to a wall within placeRange, mounted by its Mount
--     socket with its back to the wall. It arms for armSeconds, then breaches through the
--     Environment hook (destructible walls, glass, doors). It does no player damage.
--   Decoy Projector ([GadgetsV2] v2, GADGETS_V2.md "Owner feedback pass"): a real-looking copy of
--     the user (their own materials, clothing, accessories and gun; a "Body" Model the server never
--     moves) forms on the ground where they aim, within range (or a few studs ahead). It then runs
--     forward and strafes side to side along a path planned once (shared/Weapons/DecoyMotion,
--     attributes PathStart / P1..Pn / PathModes ...) that stops short of walls and drops; the server
--     moves only the invisible HumanoidRootPart (bots aim at it) and Hitbox (shots hit it), and
--     every client animates the body from the same plan (DecoyFx). It fakes fire at the nearest
--     visible enemy (AimAt): harmless ShotFx bursts that pass beside their head. It has health
--     (def.health); a teammate's shot stops on it without damage. Shot down (Popped), the players
--     who shot it get a short flash (DecoyFlashAt / DecoyFlashUntil) and they and every enemy in
--     sight within popRadius are marked for the owner's team. From twinLevel a second copy forms
--     beside the first. It lasts duration seconds. Tag BlacklineDecoy, attributes OwnerId, Team,
--     BornAt, EndsAt, Hits, Health, MaxHealth, HitAt, Origin, WeaponId, DissipatedAt. Bots treat it
--     as an enemy (BotSystem reads the tag).
--   Ghost Module: a cloak, [GadgetsV2] lasting UpgradeSystem.cloakSeconds (8 s below level 10,
--     8.4 -> 24.6 s across levels 10..20, plus bought tiers, max 24.6 s). The character gets
--     GhostStart / GhostUntil (server time; GhostBroken on
--     an early end); clients draw it (CloakFx: near-invisible to enemies, a faint shimmer up close or
--     at speed; see-through blue to teammates) and bots only notice it up close, with poor aim.
--     Firing (WeaponFire / WeaponMelee / DroneFire / BikeFire) ends it after fireGrace; taking
--     damage, an accepted melee power (PowerWindupUntil) or using another gadget ends it at once.
--   Field Medkit: charges, not a cooldown. HealthSystem.useMedkit spends a charge and heals (it
--     refuses at full health and keeps the charge); the pouch is worn open at the chest while the
--     heal runs (HealthSystem.HealEnded takes it away).
--   Recon Pulse: a sonar wave from the head along the look, through walls, coneDegrees either side
--     and range long. Each enemy (players and bots) in the cone is marked SpottedUntil / SpottedTeam
--     (revealSeconds) when the wave front reaches it (distance / waveSpeed), like a drone mark.
--     ReconPulseAt / ReconPulseDir on the user's character let every client draw the wave.
--   Kinetic Barrier: an anchored wall (Model tag BlacklineBarrier, part "Shield") stands on the
--     ground placeDistance ahead (stepping back to minRange), facing the look. It is CanQuery and in
--     the BlacklineBarrier collision group, so every shot query (WeaponSystem resolve, bots, the
--     drone gun) stops on it; the world hit takes Health (attribute) off it. Not CanCollide: people
--     walk through it. At 0 HP it shatters (Shattered = true); otherwise it ends after duration.
--   EMP Overcharge: a thrown charge (tag BlacklineEmp) flies a ballistic arc and lands where it hits
--     (or after fuseSeconds), crackles for windupSeconds, then bursts a radius dome: enemies inside
--     get EmpStart / EmpUntil (gadgets refused here, powers refused by MeleeAbilitySystem), their
--     cloak breaks, their drones go down, they take `damage`, and enemy barriers take barrierDamage.
--   Warp Grapple: a ray from the head along the look must hit map geometry within range (that is
--     the line of sight). The landing is the floor it hit, the ledge just above a wall hit
--     (ledgeReach), or the floor below a wall hit (dropMax); it must be inside the arena box with
--     room to stand, and the zip path (start -> Via -> To) must be clear for a body-sized sphere,
--     otherwise the use is refused (no cooldown). GrappleFrom / Via / To / Anchor / Until / Start
--     on the character: the owning client zips its own body (it owns the physics); if the body
--     never left the start, the server moves it after snapGrace. Refused while carrying the Core.
-- Drone and charge rigs come from RigBuilder (imported mesh or nothing): until the asset is
-- imported they can't be used. The decoy projector and ghost module are worn devices welded to the
-- character while they run: the RigBuilder rig when it exists, otherwise a small proxy box.
--
-- Every use is checked: rate, types, a gadget the player has equipped (Equipped_Gadget1/2, or the
-- default Gadgets.Loadout), alive, FlowState InMatch (Studio tests without a FlowState pass), live
-- play (Studio may test outside it) and the per-gadget cooldown. The same check serves G / Q quick
-- use and FIRE with quickbar slot 4 prepared; after a successful use WeaponSystem.gadgetUsed hands
-- the previous weapon back.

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
local Gadgets = require(Shared.Weapons.Gadgets)
local RigBuilder = require(Shared.Weapons.RigBuilder)
local Layout = require(script.Parent.Parent.Map.Layout)
local ArenaSystem = require(script.Parent.ArenaSystem)
local HealthSystem = require(script.Parent.HealthSystem)
local MapSystem = require(script.Parent.MapSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local VehicleSystem = require(script.Parent.VehicleSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)
-- [GadgetsV2] cloak duration by level + upgrade tier; decoy v2 motion plan and fake fire.
local UpgradeSystem = require(script.Parent.UpgradeSystem)
local DecoyMotion = require(Shared.Weapons.DecoyMotion)
local Registry = require(Shared.Weapons.Registry)

local GadgetSystem = {}

GadgetSystem.DRONE_TAG = "BlacklineDrone"
GadgetSystem.CHARGE_TAG = "BlacklineCharge"
GadgetSystem.DECOY_TAG = Gadgets.DECOY_TAG

local folder: Folder
local active: { [Player]: { [string]: Model } } = {}
local eventCounts: { [Player]: { count: number, window: number } } = {}
local devices: { [Player]: { [string]: Model } } = {} -- worn decoy projector / ghost module

type DecoyState = {
	model: Model,
	owner: Player,
	def: Gadgets.Def,
	key: string, -- its slot in active[owner]: def.id, or def.id .. "#2" for the twin
	team: string,
	hits: number,
	lastHit: number, -- os.clock() of the last counted hit
	ending: boolean,
	-- [GadgetsV2] decoy v2
	health: number,
	shooters: { [Player]: boolean }, -- enemy players whose shots landed (flashed + marked on pop)
	plan: DecoyMotion.Plan,
	anchor: BasePart,
	hitbox: BasePart,
	hitboxLift: number, -- hitbox centre above the root centre
	lastPos: Vector3,
	weaponId: string,
	shotGap: number, -- seconds between fake shots in a burst
	nextScan: number,
	target: Model?,
	nextShot: number,
	burstLeft: number,
}
local decoys: { [Model]: DecoyState } = {}

type GhostState = {
	character: Model,
	damage: RBXScriptConnection?,
	breaking: boolean, -- a shot / swing started the fireGrace countdown
}
local ghosts: { [Player]: GhostState } = {}

type BarrierState = {
	model: Model,
	shield: BasePart,
	owner: Player,
	def: Gadgets.Def,
	health: number,
	ending: boolean,
}
local barriers: { [Model]: BarrierState } = {}

local resetEpoch = 0 -- bumped by GadgetSystem.reset; delayed Recon Pulse marks from before it are dropped
local BARRIER_STEP = 0.75 -- studs between barrier placement candidates
local BARRIER_ORANGE = Color3.fromRGB(255, 140, 40)
local EMP_BLUE = Color3.fromRGB(90, 170, 255)
local EMP_LINGER = 0.9 -- seconds the burst charge stays for the dome effect
local GRAPPLE_RADIUS = 0.9 -- body sphere swept along the zip path
local WALL_OFFSET = 1.4 -- studs out from a wall the zip approaches
-- Character attributes the compendium gadgets write, cleared on a match reset.
local RESET_ATTRIBUTES: { string } = {
	Gadgets.EMP_START,
	Gadgets.EMP_UNTIL,
	Gadgets.RECON_AT,
	Gadgets.RECON_DIR,
	Gadgets.GRAPPLE_START,
	Gadgets.GRAPPLE_UNTIL,
	Gadgets.GRAPPLE_FROM,
	Gadgets.GRAPPLE_VIA,
	Gadgets.GRAPPLE_TO,
	Gadgets.GRAPPLE_ANCHOR,
}

local HOLOGRAM_PART_LIMIT = 80 -- body parts, accessories and the held weapon
local DECOY_STEP = 1.5 -- studs between placement candidates, from the aim point back to minRange
local DEVICE_LINGER = 0.6 -- seconds a worn device stays after its effect ends
local DEFAULT_HOLOGRAM = Color3.fromRGB(63, 208, 224)
local TWIN_SUFFIX = "#2" -- [GadgetsV2] active[player] key of the second decoy (def.id .. TWIN_SUFFIX)

type DroneState = {
	model: Model,
	def: Gadgets.Def,
	position: Vector3,
	yaw: number,
	pitch: number,
	launchY: number,
	updatedAt: number, -- server time of the last accepted control packet (budget refill clock)
	budgetH: number, -- horizontal studs the drone may still move before the budget refills
	budgetV: number, -- vertical studs, likewise
	params: RaycastParams,
	paramsEpoch: number, -- characterEpoch when params was built
	correctSeq: number,
	boundsMin: Vector3, -- the drone's centre stays inside this box
	boundsMax: Vector3,
	controlCount: number,
	controlWindow: number,
	ammo: number, -- drone gun bullets left this flight
	grenades: number, -- drone grenades left this flight
	lastGun: number, -- os.clock() of the last accepted bullet
	lastGrenade: number,
	fireCount: number,
	fireWindow: number,
}
local drones: { [Player]: DroneState } = {}

-- Collision radius. It is published on the drone as the "Radius" attribute so the pilot's client
-- sweeps with exactly the same sphere (a bigger client sphere starts inside walls the server
-- stopped it short of, and shapecasts ignore parts they start in).
local DRONE_RADIUS = 0.6
local SURFACE_GAP = 0.05 -- a blocked move stops this far short of the surface
local BUDGET_SECONDS = 0.4 -- the movement a drone may bank, in seconds of full speed
local BUDGET_SLACK = 1.1 -- the budget refills slightly faster than the design speed (network jitter)
local LAUNCH_PULLBACK = 0.5 -- launch sweeps start this far behind the head, inside the pilot's body
local EMBED_PROBE = 4 -- length of the probes that tell whether the drone sits inside geometry
local PROBE_AXES = { Vector3.yAxis, Vector3.xAxis, Vector3.zAxis }
local SCAN_COS_HALF_ANGLE = math.cos(math.rad(60)) -- the scan sees a 60 degree half-angle cone

-- Bumped whenever any player gets a new character. Drone collision filters list the characters
-- that existed when they were built, so a filter older than the current epoch is rebuilt;
-- otherwise a player who respawns mid-flight would be solid to the server drone only.
local characterEpoch = 0
local boundsCache: { [Model]: { Vector3 } } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

local function droneParams(): RaycastParams
	local params = MapSystem.geometryParams() -- excludes every current player character
	params:AddToFilter(folder)
	params.RespectCanCollide = true
	return params
end

local function currentParams(state: DroneState): RaycastParams
	if state.paramsEpoch ~= characterEpoch then
		state.params = droneParams()
		state.paramsEpoch = characterEpoch
	end
	return state.params
end

-- Where the drone's centre may get to moving `path` from `from`, or nil when `from` is inside
-- geometry. A spherecast ignores parts the sphere already overlaps at its start, and a ray ignores
-- a part it starts inside, so one sweep alone can carry the drone through a wall:
--   * the spherecast stops the sphere short of the first surface it would touch;
--   * a ray from the centre catches a wall the sphere already touches (the spherecast skips it);
--   * a ray back from the end point sees a surface the start was inside of: refuse that move.
local function sweep(from: Vector3, path: Vector3, params: RaycastParams): Vector3?
	local length = path.Magnitude
	if length < 0.001 then
		return from
	end
	local unit = path.Unit
	local allowed = length
	local sphere = workspace:Spherecast(from, DRONE_RADIUS, path, params)
	if sphere then
		allowed = math.max(0, sphere.Distance - SURFACE_GAP)
	end
	local ray = workspace:Raycast(from, unit * (allowed + DRONE_RADIUS + SURFACE_GAP), params)
	if ray then
		allowed = math.min(allowed, math.max(0, ray.Distance - DRONE_RADIUS - SURFACE_GAP))
	end
	local to = from + unit * allowed
	if allowed > 0.001 and workspace:Raycast(to, from - to, params) then
		return nil
	end
	return to
end

-- True when `pos` is inside a part: a probe from `pos` sees nothing, but the same probe cast back
-- towards `pos` hits a surface (rays don't report the part they start inside).
local function embedded(pos: Vector3, params: RaycastParams): boolean
	for _, axis in PROBE_AXES do
		local probe = axis * EMBED_PROBE
		if workspace:Raycast(pos, probe, params) == nil and workspace:Raycast(pos + probe, -probe, params) ~= nil then
			return true
		end
	end
	return false
end

-- The playable box of the live map: Floodline's Layout bounds, or the bounding box of a rotation
-- arena (they have no authored bounds; cached, the arena models don't move).
local function arenaBounds(): (Vector3, Vector3)
	local arena = ArenaSystem.active()
	if arena == nil or arena.model == MapSystem.refs.model then
		return Layout.BoundsMin, Layout.BoundsMax
	end
	local cached = boundsCache[arena.model]
	if cached == nil then
		local cf, size = arena.model:GetBoundingBox()
		local lo = Vector3.one * math.huge
		local hi = -Vector3.one * math.huge
		for _, sx in { -0.5, 0.5 } do
			for _, sy in { -0.5, 0.5 } do
				for _, sz in { -0.5, 0.5 } do
					local corner = cf:PointToWorldSpace(size * Vector3.new(sx, sy, sz))
					lo = lo:Min(corner)
					hi = hi:Max(corner)
				end
			end
		end
		cached = { lo, hi }
		boundsCache[arena.model] = cached
	end
	return cached[1], cached[2]
end

-- math.clamp errors when min > max; this one doesn't.
local function clampBox(p: Vector3, lo: Vector3, hi: Vector3): Vector3
	return Vector3.new(
		math.max(lo.X, math.min(hi.X, p.X)),
		math.max(lo.Y, math.min(hi.Y, p.Y)),
		math.max(lo.Z, math.min(hi.Z, p.Z))
	)
end

local function aliveCharacter(player: Player): (Model?, BasePart?)
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local head = if character then character:FindFirstChild("Head") else nil
	if character and character:GetAttribute("BellvineHeld") then
		return nil, nil -- [TrapPlants] held by roots / a trap plant: no gadgets, and a flying drone ends
	end
	-- Downed players (ReviveSystem) can't use gadgets, and a flying drone ends.
	if character and humanoid and humanoid.Health > 0 and head and head:IsA("BasePart") and not character:GetAttribute("Downed") then
		return character, head
	end
	return nil, nil
end

local function ready(player: Player, def: Gadgets.Def): boolean
	local at = player:GetAttribute(Gadgets.readyAttribute(def.id))
	return typeof(at) ~= "number" or now() >= at
end

local function startCooldown(player: Player, def: Gadgets.Def)
	player:SetAttribute(Gadgets.readyAttribute(def.id), now() + def.cooldown)
end

local function clearActive(player: Player, id: string)
	local list = active[player]
	local model = if list then list[id] else nil
	if list and model then
		decoys[model] = nil
		barriers[model] = nil
		model:Destroy()
		list[id] = nil
	end
	if id == "recon_drone" then
		drones[player] = nil
	end
end

local function buildRig(def: Gadgets.Def): RigBuilder.Built?
	local _, template = RigBuilder.rigFor(def.asset)
	if template == nil then
		return nil -- the mesh hasn't been imported yet
	end
	local ok, built = pcall(RigBuilder.build, def.asset)
	if not ok then
		warn("[Blackline] gadget rig failed: " .. tostring(built))
		return nil
	end
	built.handle.Anchored = true
	return built
end

-- Everything an enemy of `team` is made of (players and bots), for scanning.
local function enemyCharacters(team: string): { Model }
	local out: { Model } = {}
	for _, other in Players:GetPlayers() do
		local character = other.Character
		if character and TeamUtil.teamOf(other) ~= team and TeamUtil.teamOf(other) ~= nil then
			table.insert(out, character)
		end
	end
	for _, npc in MapSystem.bots:GetChildren() do
		if npc:IsA("Model") and npc:GetAttribute("CrosswireTeam") ~= team then
			table.insert(out, npc)
		end
	end
	return out
end

-- Marks enemies the drone's camera can see: within scanRadius, inside the cone around `look`
-- (where the pilot points the camera), and in line of sight.
local function scan(drone: Model, eye: Vector3, look: Vector3, def: Gadgets.Def, team: string)
	local radius = def.scanRadius or 60
	local params = MapSystem.geometryParams()
	params:AddToFilter(folder)
	local markUntil = now() + (def.markSeconds or 2)
	for _, character in enemyCharacters(team) do
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local head = character:FindFirstChild("Head")
		if humanoid and humanoid.Health > 0 and head and head:IsA("BasePart") then
			local offset = head.Position - eye
			local distance = offset.Magnitude
			local inCone = distance < 0.01 or offset.Unit:Dot(look) >= SCAN_COS_HALF_ANGLE
			if distance <= radius and inCone and workspace:Raycast(eye, offset, params) == nil then
				character:SetAttribute("SpottedUntil", markUntil)
				character:SetAttribute("SpottedTeam", team)
			end
		end
	end
	drone:SetAttribute("LastScan", now())
end

local function deployDrone(player: Player, character: Model, head: BasePart, def: Gadgets.Def, look: Vector3): boolean
	local team = TeamUtil.teamOf(player)
	if team == nil then
		return false
	end
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = if flat.Magnitude > 0.05 then flat.Unit else Vector3.new(0, 0, -1)
	local params = droneParams()
	-- Launch a little in front of and above the head, short of any wall in the way. The sweep
	-- starts a little behind the head, inside the pilot's own body (characters are excluded), so a
	-- wall the head is pressed against lies ahead of the sweep instead of around its start.
	local origin = head.Position - flat * LAUNCH_PULLBACK
	local goal = head.Position + Vector3.new(0, 1.2, 0) + flat * 2.5
	local swept = sweep(origin, goal - origin, params)
	if swept == nil then
		return false -- the pilot's head is inside geometry
	end
	local launch: Vector3 = swept
	local built = buildRig(def)
	if built == nil then
		return false
	end
	local model = built.model
	model.Name = "ReconDrone"
	-- Shots should hit the drone: let its visible parts be queried.
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part ~= built.handle then
			part.CanQuery = true
		end
	end
	-- The map box, shrunk by the radius, but never so far that it excludes the launch point (that
	-- would teleport the drone on its first packet).
	local lo, hi = arenaBounds()
	local inset = Vector3.one * DRONE_RADIUS
	local boundsMin = (lo + inset):Min(launch)
	local boundsMax = (hi - inset):Max(launch)
	model:SetAttribute("OwnerId", player.UserId)
	model:SetAttribute("Team", team)
	model:SetAttribute("Health", def.health or 40)
	-- The pilot's client predicts with the same radius and bounds the server enforces.
	model:SetAttribute("Radius", DRONE_RADIUS)
	model:SetAttribute("BoundsMin", boundsMin)
	model:SetAttribute("BoundsMax", boundsMax)
	local yaw = math.atan2(-flat.X, -flat.Z)
	model:PivotTo(CFrame.new(launch) * CFrame.Angles(0, yaw, 0))
	local duration = def.duration or 20
	local endsAt = now() + duration
	model:SetAttribute("EndsAt", endsAt)
	model:SetAttribute("Duration", duration)
	model.Parent = folder
	CollectionService:AddTag(model, GadgetSystem.DRONE_TAG)
	active[player] = active[player] or {}
	clearActive(player, def.id)
	active[player][def.id] = model
	local state: DroneState = {
		model = model,
		def = def,
		position = launch,
		yaw = yaw,
		pitch = -0.25,
		launchY = launch.Y,
		updatedAt = now(),
		budgetH = (def.speed or 18) * BUDGET_SECONDS,
		budgetV = (def.climb or 10) * BUDGET_SECONDS,
		params = params,
		paramsEpoch = characterEpoch,
		correctSeq = 0,
		boundsMin = boundsMin,
		boundsMax = boundsMax,
		controlCount = 0,
		controlWindow = os.clock(),
		ammo = def.gunAmmo or 0,
		grenades = def.grenades or 0,
		lastGun = 0,
		lastGrenade = 0,
		fireCount = 0,
		fireWindow = os.clock(),
	}
	drones[player] = state
	model:SetAttribute("Ammo", state.ammo)
	model:SetAttribute("Grenades", state.grenades)

	-- Battery, health and scanning; the pose itself comes from the pilot (onDroneControl).
	task.spawn(function()
		local nextScan = now() + 0.6
		while model.Parent and now() < endsAt do
			local health = model:GetAttribute("Health")
			if typeof(health) == "number" and health <= 0 then
				break
			end
			if aliveCharacter(player) == nil then
				break -- the pilot died or left
			end
			if now() >= nextScan then
				nextScan = now() + (def.scanInterval or 1.5)
				if embedded(state.position, currentParams(state)) then
					-- Something closed on a parked drone (door, deck, shutter). A ray from inside
					-- a wall doesn't see that wall, so scanning from here would see through it.
					break
				end
				local eye = built.sockets.CameraEye and built.sockets.CameraEye.WorldPosition or model:GetPivot().Position
				local look = (CFrame.Angles(0, state.yaw, 0) * CFrame.Angles(state.pitch, 0, 0)).LookVector
				scan(model, eye, look, def, team)
			end
			task.wait(0.1)
		end
		if drones[player] == state then
			drones[player] = nil
		end
		if model.Parent then
			model:SetAttribute("Destroyed", now())
			task.wait(0.4)
			model:Destroy()
		end
	end)
	return true
end

-- The pilot's predicted pose. Anything implausible is clamped, and the clamped pose is sent back
-- through the Correct attribute so the pilot's client snaps to it.
local function onDroneControl(player: Player, position: any, yaw: any, pitch: any)
	local state = drones[player]
	if state == nil or state.model.Parent == nil then
		return
	end
	local t = os.clock()
	if t - state.controlWindow > 1 then
		state.controlWindow = t
		state.controlCount = 0
	end
	state.controlCount += 1
	if state.controlCount > 45 then
		return
	end
	if not (Validate.finiteVector3(position) and Validate.finiteNumber(yaw) and Validate.finiteNumber(pitch)) then
		return
	end
	local def = state.def
	local reported = position :: Vector3
	local target = reported
	local nowT = now()
	local corrected = false
	-- Speed: a movement budget per drone that refills with server time (capped at a short burst)
	-- and is spent by the movement actually applied. Extra packets add no allowance, so flooding
	-- DroneControl gains nothing. Horizontal and vertical are limited separately.
	local speed = def.speed or 18
	local climb = def.climb or 10
	local dt = math.max(0, nowT - state.updatedAt)
	state.updatedAt = nowT
	state.budgetH = math.min(speed * BUDGET_SECONDS, state.budgetH + speed * BUDGET_SLACK * dt)
	state.budgetV = math.min(climb * BUDGET_SECONDS, state.budgetV + climb * BUDGET_SLACK * dt)
	local delta = target - state.position
	local flat = Vector3.new(delta.X, 0, delta.Z)
	local dy = delta.Y
	if flat.Magnitude > state.budgetH then
		flat = if flat.Magnitude > 1e-4 then flat.Unit * state.budgetH else Vector3.zero
		corrected = true
	end
	if math.abs(dy) > state.budgetV then
		dy = math.sign(dy) * state.budgetV
		corrected = true
	end
	target = state.position + flat + Vector3.new(0, dy, 0)
	-- Ceiling above the launch point, and a leash to the pilot.
	local ceiling = state.launchY + (def.ceiling or 40)
	if target.Y > ceiling then
		target = Vector3.new(target.X, ceiling, target.Z)
		corrected = true
	end
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		local leash = target - root.Position
		local range = def.range or 160
		if leash.Magnitude > range then
			target = root.Position + leash.Unit * range
			corrected = true
		end
	end
	-- Inside the map's playable box (no hovering over the boundary walls).
	local boxed = clampBox(target, state.boundsMin, state.boundsMax)
	if boxed ~= target then
		target = boxed
		corrected = true
	end
	-- The path must be clear of map geometry, and must never cross a surface.
	local swept = sweep(state.position, target - state.position, currentParams(state))
	if swept == nil then
		-- The drone is inside geometry (a door, deck or shutter closed on it). It can't be moved
		-- out safely, and it would scan through the wall it sits in: the battery loop destroys it.
		state.model:SetAttribute("Health", 0)
		return
	end
	if (swept - target).Magnitude > 1e-3 then
		target = swept
		corrected = true
	end
	-- Spend the budget on the movement actually applied.
	local moved = target - state.position
	state.budgetH = math.max(0, state.budgetH - Vector3.new(moved.X, 0, moved.Z).Magnitude)
	state.budgetV = math.max(0, state.budgetV - math.abs(moved.Y))
	state.position = target
	state.yaw = yaw :: number
	state.pitch = math.clamp(pitch :: number, -1.4, 1.1)
	state.model:PivotTo(CFrame.new(target) * CFrame.Angles(0, state.yaw, 0))
	local shownPitch = state.model:GetAttribute("LookPitch")
	if typeof(shownPitch) ~= "number" or math.abs(shownPitch - state.pitch) > 0.04 then
		state.model:SetAttribute("LookPitch", state.pitch)
	end
	if corrected and (target - reported).Magnitude > 1.5 then
		-- Setting an attribute to the value it already holds sends nothing, so a drone pinned at
		-- the same point would stop correcting the pilot. CorrectSeq always changes, and the client
		-- snaps on it (Correct is written first, so it is current when CorrectSeq arrives).
		state.correctSeq += 1
		state.model:SetAttribute("Correct", target)
		state.model:SetAttribute("CorrectSeq", state.correctSeq)
	end
end

local function recallDrone(player: Player): boolean
	local state = drones[player]
	if state == nil or state.model.Parent == nil then
		return false
	end
	clearActive(player, "recon_drone")
	return true
end

local function placeCharge(player: Player, character: Model, head: BasePart, def: Gadgets.Def, look: Vector3): boolean
	local params = MapSystem.geometryParams()
	params:AddToFilter(folder)
	local result = workspace:Raycast(head.Position, look * (def.placeRange or 8), params)
	if result == nil or math.abs(result.Normal.Y) > 0.55 then
		return false -- charges only mount on walls
	end
	local built = buildRig(def)
	if built == nil then
		return false
	end
	local model = built.model
	model.Name = "BreachingCharge"
	model:SetAttribute("OwnerId", player.UserId)
	model:SetAttribute("Team", TeamUtil.teamOf(player) or "")
	local mount = built.sockets.Mount
	local mountLocal = if mount then mount.Position else Vector3.zero
	-- The charge's back (+Z after import) faces into the wall, so its LookVector is the wall normal.
	local face = CFrame.lookAt(result.Position, result.Position + result.Normal, Vector3.yAxis)
	model:PivotTo(face * CFrame.new(-mountLocal))
	model.Parent = folder
	CollectionService:AddTag(model, GadgetSystem.CHARGE_TAG)
	local armedAt = now() + (def.armSeconds or 2.5)
	model:SetAttribute("ArmedAt", armedAt)
	active[player] = active[player] or {}
	clearActive(player, def.id)
	active[player][def.id] = model
	local target = result.Instance
	local hitPos = result.Position
	local normal = result.Normal
	task.delay(def.armSeconds or 2.5, function()
		if model.Parent == nil then
			return
		end
		model:SetAttribute("DetonatedAt", now())
		-- Breach everything destructible around the mount point.
		local hook = WeaponSystem.environmentHook()
		if hook then
			local overlap = OverlapParams.new()
			overlap.FilterType = Enum.RaycastFilterType.Exclude
			overlap.FilterDescendantsInstances = { folder }
			local hits = workspace:GetPartBoundsInRadius(hitPos, def.breachRadius or 5, overlap)
			local seen: { [BasePart]: boolean } = {}
			if target:IsA("BasePart") then
				seen[target] = true
				hook(target, def.breachDamage or 1000, hitPos, normal, player)
			end
			for _, part in hits do
				if not seen[part] then
					seen[part] = true
					hook(part, (def.breachDamage or 1000) * 0.5, hitPos, normal, player)
				end
			end
		end
		task.wait(0.6)
		model:Destroy()
	end)
	return true
end

-- Worn devices --------------------------------------------------------------------------------

local function prepareDevicePart(part: BasePart)
	part.Anchored = false
	part.CanCollide = false
	part.CanQuery = false -- never blocks or receives shots
	part.CanTouch = false
	part.Massless = true
	part.CastShadow = false
end

local function removeDevice(player: Player, id: string)
	local list = devices[player]
	local model = if list then list[id] else nil
	if list and model then
		list[id] = nil
		model:Destroy()
	end
end

local function removeAllDevices(player: Player)
	local list = devices[player]
	if list then
		for _, model in list do
			model:Destroy()
		end
	end
	devices[player] = nil
end

-- A small box with a glow strip on its front (-Z), until the Gear lane's mesh is imported. The
-- Handle sits on the Grip (the back face), like a RigBuilder rig.
local function proxyDevice(def: Gadgets.Def): (Model, BasePart)
	local model = Instance.new("Model")
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.2, 0.2, 0.2)
	handle.Transparency = 1
	prepareDevicePart(handle)
	handle.Parent = model
	model.PrimaryPart = handle
	local size = def.proxySize or Vector3.new(0.6, 0.5, 0.3)
	local function piece(name: string, pieceSize: Vector3, offset: CFrame, color: Color3, material: Enum.Material)
		local part = Instance.new("Part")
		part.Name = name
		part.Size = pieceSize
		part.Color = color
		part.Material = material
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		prepareDevicePart(part)
		part.CFrame = offset
		local weld = Instance.new("Weld")
		weld.Part0 = handle
		weld.Part1 = part
		weld.C0 = offset
		weld.Parent = part
		part.Parent = model
	end
	piece("Body", size, CFrame.new(0, 0, -size.Z / 2), Color3.fromRGB(43, 45, 49), Enum.Material.SmoothPlastic)
	piece("Glow", Vector3.new(size.X * 0.55, size.Y * 0.35, 0.04), CFrame.new(0, 0, -size.Z - 0.02), def.glowColor or DEFAULT_HOLOGRAM, Enum.Material.Neon)
	local emitter = Instance.new("Attachment")
	emitter.Name = "Emitter"
	emitter.Position = Vector3.new(0, 0, -size.Z - 0.05)
	emitter.Parent = handle
	return model, handle
end

-- The imported mesh (ReplicatedStorage.BlacklineAssets...<asset> + Weapons.RigData.<asset>) when it
-- exists, otherwise the proxy box.
local function deviceModel(def: Gadgets.Def): (Model, BasePart)
	local rig = RigBuilder.rigFor(def.asset)
	if rig then
		local ok, result = pcall(RigBuilder.build, def.asset)
		if ok then
			return result.model, result.handle
		end
		warn("[Blackline] gadget device rig failed: " .. tostring(result))
	end
	return proxyDevice(def)
end

-- Welds the gadget's device to the character for as long as the ability runs. Named
-- BlacklineGadget_<id> so the decoy copy and clients can tell it from the body.
local function attachDevice(player: Player, character: Model, def: Gadgets.Def): Model?
	removeDevice(player, def.id)
	local mount = character:FindFirstChild(def.mountPart or "UpperTorso")
		or character:FindFirstChild("Torso")
		or character:FindFirstChild("HumanoidRootPart")
	if not (mount and mount:IsA("BasePart")) then
		return nil
	end
	local model, handle = deviceModel(def)
	model.Name = Gadgets.DEVICE_PREFIX .. def.id
	local offset = def.mountOffset or CFrame.identity
	handle.CFrame = mount.CFrame * offset
	local weld = Instance.new("Weld")
	weld.Name = "BlacklineGadgetMount"
	weld.Part0 = mount
	weld.Part1 = handle
	weld.C0 = offset
	weld.Parent = handle
	model.Parent = character
	local list = devices[player] or {}
	devices[player] = list
	list[def.id] = model
	return model
end

-- Ghost Module --------------------------------------------------------------------------------

-- Ends the cloak. `broken` marks an early end (fire, damage, equipment) for the clients' effect.
local function endGhost(player: Player, broken: boolean)
	local state = ghosts[player]
	if state == nil then
		return
	end
	ghosts[player] = nil
	local damage = state.damage
	if damage then
		damage:Disconnect()
	end
	local character = state.character
	if character.Parent then
		local untilAt = character:GetAttribute(Gadgets.GHOST_UNTIL)
		if typeof(untilAt) == "number" and untilAt > now() then
			character:SetAttribute(Gadgets.GHOST_UNTIL, now())
		end
		if broken then
			character:SetAttribute(Gadgets.GHOST_BROKEN, now())
		end
	end
	task.delay(DEVICE_LINGER, function()
		if ghosts[player] == nil then
			removeDevice(player, "ghost_module")
		end
	end)
end

local function breakGhost(player: Player)
	if ghosts[player] then
		endGhost(player, true)
	end
end

-- Attacking (a shot, a swing, the drone or bike guns) breaks the cloak after fireGrace seconds, so
-- the first shot leaves a moment and the decloak ripple plays. One countdown per cloak.
local function breakGhostSoon(player: Player)
	local state = ghosts[player]
	if state == nil or state.breaking then
		return
	end
	state.breaking = true
	local def = Gadgets.get("ghost_module")
	local grace = if def and def.fireGrace then def.fireGrace else 0.2
	task.delay(grace, function()
		if ghosts[player] == state then
			endGhost(player, true)
		end
	end)
end

local function startGhost(player: Player, character: Model, def: Gadgets.Def): boolean
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return false
	end
	endGhost(player, false)
	local startAt = now()
	-- [GadgetsV2] Level 10..20 scales 8.4 -> 24.6 s, plus bought tiers, capped (UpgradeSystem).
	local total = (def.activateSeconds or 0.5) + UpgradeSystem.cloakSeconds(player)
	character:SetAttribute(Gadgets.GHOST_BROKEN, nil)
	character:SetAttribute(Gadgets.GHOST_START, startAt)
	character:SetAttribute(Gadgets.GHOST_UNTIL, startAt + total)
	local state: GhostState = { character = character, damage = nil, breaking = false }
	ghosts[player] = state
	-- Taking damage ends the cloak (healing doesn't).
	local lastHealth = humanoid.Health
	state.damage = humanoid.HealthChanged:Connect(function(health: number)
		local hurt = health < lastHealth - 0.01
		lastHealth = health
		if hurt and ghosts[player] == state then
			endGhost(player, true)
		end
	end)
	attachDevice(player, character, def)
	task.delay(total, function()
		if ghosts[player] == state then
			endGhost(player, false)
		end
	end)
	return true
end

-- Field Medkit --------------------------------------------------------------------------------

-- HealthSystem owns the charge and the heal; the open pouch is worn while it runs.
local function startMedkit(player: Player, character: Model, def: Gadgets.Def): boolean
	if not HealthSystem.useMedkit(player, character) then
		return false
	end
	attachDevice(player, character, def)
	return true
end

-- Decoy Projector -----------------------------------------------------------------------------

-- Map geometry for overlap tests: like MapSystem.geometryParams (characters, bots, cosmetics and
-- runtime objects left out), plus live gadgets, and only parts that collide.
local function geometryOverlap(): OverlapParams
	local list: { Instance } = { MapSystem.refs.cosmetic, MapSystem.runtime, MapSystem.dummies, MapSystem.bots, folder }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(list, other.Character)
		end
	end
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	overlap.FilterDescendantsInstances = list
	overlap.RespectCanCollide = true
	return overlap
end

-- Where the hologram stands: on the ground along the flat look direction, at the aim point within
-- range (or defaultRange when the aim ray hits nothing), stepping back toward the player until a
-- spot has ground, room for a body, and nothing solid between it and the player. Returns the
-- hologram's root CFrame (facing the way the player looks).
local function findDecoySpot(character: Model, root: BasePart, head: BasePart, def: Gadgets.Def, look: Vector3): CFrame?
	local params = MapSystem.geometryParams()
	params:AddToFilter(folder)
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.05 then
		local rootLook = root.CFrame.LookVector
		flat = Vector3.new(rootLook.X, 0, rootLook.Z)
	end
	if flat.Magnitude < 0.05 then
		return nil
	end
	flat = flat.Unit
	local range = def.range or 25
	local minRange = math.min(def.minRange or 4, range)
	-- The root's height above the ground under the player: the copy keeps the same stance.
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootHeight = if humanoid then humanoid.HipHeight + root.Size.Y / 2 else 3
	local below = workspace:Raycast(root.Position, Vector3.new(0, -12, 0), params)
	if below then
		rootHeight = math.clamp(root.Position.Y - below.Position.Y, 1, 6)
	end
	local want = def.defaultRange or 7
	local aim = workspace:Raycast(head.Position, look * range, params)
	if aim then
		local offset = aim.Position - root.Position
		want = Vector3.new(offset.X, 0, offset.Z).Magnitude - DECOY_STEP
	end
	want = math.clamp(want, minRange, range)
	local overlap = geometryOverlap()
	local bodyHeight = rootHeight + 1.9 -- ground to the top of the head
	local d = want
	while d >= minRange - 0.001 do
		local ahead = root.Position + flat * d
		if workspace:Raycast(root.Position, ahead - root.Position, params) == nil then
			local ground = workspace:Raycast(ahead + Vector3.new(0, 2, 0), Vector3.new(0, -(rootHeight + 10), 0), params)
			if ground and ground.Normal.Y > 0.6 then
				local foot = ground.Position
				local box = CFrame.lookAt(foot, foot + flat) + Vector3.new(0, 0.3 + bodyHeight / 2, 0)
				if #workspace:GetPartBoundsInBox(box, Vector3.new(1.8, bodyHeight, 1), overlap) == 0 then
					local center = foot + Vector3.new(0, rootHeight, 0)
					return CFrame.lookAt(center, center + flat)
				end
			end
		end
		d -= DECOY_STEP
	end
	return nil
end

-- True when `part` belongs to a worn gadget device rather than the body.
local function isDevicePart(part: Instance, character: Model): boolean
	local node = part.Parent
	while node and node ~= character do
		if string.sub(node.Name, 1, #Gadgets.DEVICE_PREFIX) == Gadgets.DEVICE_PREFIX then
			return true
		end
		node = node.Parent
	end
	return false
end

-- [GadgetsV2] True when `part` belongs to a held gadget (a WorldWeapon model with GadgetId): the
-- decoy copies the gun, never the projector in hand.
local function isHeldGadgetPart(part: Instance, character: Model): boolean
	local node = part.Parent
	while node and node ~= character do
		if node:GetAttribute("GadgetId") ~= nil then
			return true
		end
		node = node.Parent
	end
	return false
end

-- [GadgetsV2] A real-looking copy of the owner: every visible body part, accessory and held weapon,
-- with their own materials and colours, posed as the character is now and placed at `placed`. The
-- copies sit flat in a "Body" Model with a stateless Humanoid (so classic clothing renders), and are
-- never queried: shots hit the invisible "Hitbox" box instead, which the server moves along the
-- decoy's path. "HumanoidRootPart" is the invisible anchor bots aim at (BotSystem.aimPointOf). The
-- server never moves the body parts; clients pose them from the "Origin" attribute (DecoyFx).
local function buildHologram(character: Model, root: BasePart, placed: CFrame, bodyHeight: number, rootHeight: number): (Model?, BasePart?, BasePart?)
	local model = Instance.new("Model")
	model.Name = "Decoy"
	local body = Instance.new("Model")
	body.Name = "Body"
	local rootFrame = root.CFrame
	local count = 0
	for _, source in character:GetDescendants() do
		if count >= HOLOGRAM_PART_LIMIT then
			break
		end
		if source:IsA("BasePart") and source ~= root and source.Transparency < 0.95 and not isDevicePart(source, character) and not isHeldGadgetPart(source, character) then
			-- Clone returns nil for a non-Archivable part; it never throws.
			local copy: Instance? = source:Clone()
			if copy and copy:IsA("BasePart") then
				for _, child in copy:GetChildren() do
					if not (child:IsA("DataModelMesh") or child:IsA("SurfaceAppearance") or child:IsA("Decal")) then
						child:Destroy()
					end
				end
				copy.Anchored = true
				copy.CanCollide = false
				copy.CanTouch = false
				copy.CanQuery = false -- the Hitbox takes the shots
				copy.Massless = true
				copy.CFrame = placed * rootFrame:ToObjectSpace(source.CFrame)
				copy.Parent = body
				count += 1
			end
		end
	end
	if count == 0 then
		model:Destroy()
		body:Destroy()
		return nil, nil, nil
	end
	for _, child in character:GetChildren() do
		if child:IsA("Clothing") or child:IsA("ShirtGraphic") or child:IsA("BodyColors") then
			local copy: Instance? = child:Clone()
			if copy then
				copy.Parent = body
			end
		end
	end
	local humanoid = Instance.new("Humanoid")
	humanoid.RequiresNeck = false
	humanoid.BreakJointsOnDeath = false
	humanoid.EvaluateStateMachine = false
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.Parent = body
	body.Parent = model

	local anchor = Instance.new("Part")
	anchor.Name = "HumanoidRootPart"
	anchor.Size = root.Size
	anchor.Transparency = 1
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.CFrame = placed
	anchor.Parent = model
	model.PrimaryPart = anchor

	local hitbox = Instance.new("Part")
	hitbox.Name = "Hitbox"
	hitbox.Size = Vector3.new(2.2, bodyHeight, 1.4)
	hitbox.Transparency = 1
	hitbox.Anchored = true
	hitbox.CanCollide = false
	hitbox.CanTouch = false
	hitbox.CanQuery = true -- shots hit it
	hitbox.CastShadow = false
	hitbox.CFrame = placed + Vector3.new(0, bodyHeight / 2 - rootHeight, 0)
	hitbox.Parent = model
	model:SetAttribute("Origin", placed)
	pcall(function()
		model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	end)
	return model, anchor, hitbox
end

-- Starts the dissipate: shots pass through at once, clients play the effect, then it is removed.
local function dissipateDecoy(model: Model)
	local state = decoys[model]
	if state == nil or state.ending then
		return
	end
	state.ending = true
	model:SetAttribute("DissipatedAt", now())
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanQuery = false
		end
	end
	local owner = state.owner
	local id = state.def.id
	local key = state.key
	task.delay(state.def.fadeSeconds or 0.6, function()
		decoys[model] = nil
		local list = active[owner]
		if list and list[key] == model then
			list[key] = nil
		end
		model:Destroy()
		if list == nil or (list[id] == nil and list[id .. TWIN_SUFFIX] == nil) then
			removeDevice(owner, id) -- unless a newer decoy is running
		end
	end)
end

-- [GadgetsV2] Decoy v2 ---------------------------------------------------------------------------

local function flatUnitOf(v: Vector3, fallback: Vector3): Vector3
	local flat = Vector3.new(v.X, 0, v.Z)
	return if flat.Magnitude > 0.05 then flat.Unit else fallback
end

local function decoyParams(): RaycastParams
	local params = MapSystem.geometryParams()
	params:AddToFilter(folder)
	return params
end

-- Walks a body-sized box from `from` (a root-centre position) along the flat `dir` for up to
-- `distance` studs, in DECOY_STEP steps, and returns where it had to stop: before a wall (chest and
-- knee rays), a drop or a steep slope (ground ray), or a gap too small for the body.
local function decoyLeg(from: Vector3, dir: Vector3, distance: number, rootHeight: number, bodyHeight: number, params: RaycastParams, overlap: OverlapParams): Vector3
	local pos = from
	local left = distance
	while left > 0.05 do
		local step = math.min(DECOY_STEP, left)
		local probe = dir * (step + 0.9)
		if workspace:Raycast(pos + Vector3.new(0, 0.6, 0), probe, params) or workspace:Raycast(pos - Vector3.new(0, rootHeight - 1.2, 0), probe, params) then
			break
		end
		local ahead = pos + dir * step
		local ground = workspace:Raycast(ahead + Vector3.new(0, 2, 0), Vector3.new(0, -(rootHeight + 5), 0), params)
		if ground == nil or ground.Normal.Y < 0.6 then
			break
		end
		local foot = ground.Position
		local boxHeight = math.max(1, bodyHeight - 0.5)
		if #workspace:GetPartBoundsInBox(CFrame.new(foot + Vector3.new(0, 0.5 + boxHeight / 2, 0)), Vector3.new(1.6, boxHeight, 1.6), overlap) > 0 then
			break
		end
		pos = foot + Vector3.new(0, rootHeight, 0)
		left -= step
	end
	return pos
end

local function decoyStance(placed: CFrame, params: RaycastParams): (number, number)
	local below = workspace:Raycast(placed.Position, Vector3.new(0, -10, 0), params)
	local rootHeight = if below then math.clamp(placed.Position.Y - below.Position.Y, 1, 6) else 3
	return rootHeight, rootHeight + 1.9 -- root height above the ground, ground to the top of the head
end

-- Run forward (a little off the aim), then strafe side to side; legs stop short of walls and drops.
local function planDecoyPath(placed: CFrame, def: Gadgets.Def, side: number, startAt: number, rootHeight: number, bodyHeight: number): DecoyMotion.Plan
	local params = decoyParams()
	local overlap = geometryOverlap()
	local face = flatUnitOf(placed.LookVector, Vector3.new(0, 0, -1))
	local spread = math.rad(def.runSpreadDegrees or 20)
	local runDir = CFrame.Angles(0, (math.random() * 2 - 1) * spread, 0):VectorToWorldSpace(face)
	local right = face:Cross(Vector3.yAxis)
	local points = { placed.Position }
	local modes = "R"
	local at = decoyLeg(placed.Position, runDir, def.runDistance or 10, rootHeight, bodyHeight, params, overlap)
	table.insert(points, at)
	for _, distance in def.strafeLegs or {} do
		if #points >= 8 then
			break
		end
		local dir = right * side * (if distance >= 0 then 1 else -1)
		at = decoyLeg(at, dir, math.abs(distance), rootHeight, bodyHeight, params, overlap)
		table.insert(points, at)
		modes ..= "S"
	end
	return {
		start = startAt,
		points = points,
		modes = modes,
		face = face,
		run = def.runSpeed or 13,
		strafe = def.strafeSpeed or 7.5,
		pause = def.pathPause or 0.22,
	}
end

-- The gun the copy "fires": the owner's equipped primary (else the bot rifle), for the tracer
-- sound and the burst cadence.
local function decoyWeapon(player: Player): (string, number)
	local id = player:GetAttribute("Equipped_Primary")
	local def = if typeof(id) == "string" then Registry.get(id) else nil
	if def == nil or def.slot == "Melee" or def.rpm == nil or def.rpm <= 0 then
		def = Registry.get(Registry.BotWeapon)
	end
	if def == nil then
		return Registry.BotWeapon, 0.12
	end
	return def.id, math.clamp(60 / def.rpm, 0.06, 0.5)
end

local function spawnDecoy(player: Player, character: Model, root: BasePart, placed: CFrame, def: Gadgets.Def, team: string, key: string, side: number, bornAt: number): Model?
	local params = decoyParams()
	local rootHeight, bodyHeight = decoyStance(placed, params)
	local model, anchor, hitbox = buildHologram(character, root, placed, bodyHeight, rootHeight)
	if model == nil or anchor == nil or hitbox == nil then
		return nil
	end
	local duration = def.duration or 8
	local health = def.health or 100
	local plan = planDecoyPath(placed, def, side, bornAt + (def.formSeconds or 0.5), rootHeight, bodyHeight)
	model:SetAttribute("OwnerId", player.UserId)
	model:SetAttribute("Team", team)
	model:SetAttribute("BornAt", bornAt)
	model:SetAttribute("EndsAt", bornAt + duration)
	model:SetAttribute("Hits", 0)
	model:SetAttribute("Health", health)
	model:SetAttribute("MaxHealth", health)
	model:SetAttribute("RootHeight", rootHeight)
	DecoyMotion.write(model, plan)
	local weaponId, shotGap = decoyWeapon(player)
	model:SetAttribute("WeaponId", weaponId)
	model.Parent = folder
	CollectionService:AddTag(model, Gadgets.DECOY_TAG)
	local list = active[player] or {}
	active[player] = list
	list[key] = model
	decoys[model] = {
		model = model,
		owner = player,
		def = def,
		key = key,
		team = team,
		hits = 0,
		lastHit = -math.huge,
		ending = false,
		health = health,
		shooters = {},
		plan = plan,
		anchor = anchor,
		hitbox = hitbox,
		hitboxLift = bodyHeight / 2 - rootHeight,
		lastPos = placed.Position,
		weaponId = weaponId,
		shotGap = shotGap,
		nextScan = 0,
		target = nil,
		nextShot = bornAt + (def.formSeconds or 0.5) + 0.3,
		burstLeft = 0,
	}
	task.delay(duration, function()
		dissipateDecoy(model) -- no-op when it already dissipated or was cleared
	end)
	return model
end

local function deployDecoy(player: Player, character: Model, head: BasePart, def: Gadgets.Def, look: Vector3): boolean
	local team = TeamUtil.teamOf(player)
	if team == nil then
		return false
	end
	local rootInstance = character:FindFirstChild("HumanoidRootPart")
	if not (rootInstance and rootInstance:IsA("BasePart")) then
		return false
	end
	local root = rootInstance :: BasePart
	local placed = findDecoySpot(character, root, head, def, look)
	if placed == nil then
		return false -- no ground or no room within range
	end
	clearActive(player, def.id)
	clearActive(player, def.id .. TWIN_SUFFIX)
	local bornAt = now()
	local side = if math.random() < 0.5 then 1 else -1
	if spawnDecoy(player, character, root, placed, def, team, def.id, side, bornAt) == nil then
		return false
	end
	-- From twinLevel a second copy forms beside the first and strafes the other way.
	if UpgradeSystem.level(player) >= (def.twinLevel or math.huge) then
		local params = decoyParams()
		local rootHeight, bodyHeight = decoyStance(placed, params)
		local face = flatUnitOf(placed.LookVector, Vector3.new(0, 0, -1))
		local right = face:Cross(Vector3.yAxis)
		local spot = decoyLeg(placed.Position, right * -side, def.twinOffset or 3, rootHeight, bodyHeight, params, geometryOverlap())
		if (spot - placed.Position).Magnitude >= 1.5 then
			spawnDecoy(player, character, root, CFrame.lookAt(spot, spot + face), def, team, def.id .. TWIN_SUFFIX, -side, bornAt)
		end
	end
	attachDevice(player, character, def)
	return true
end

-- Marks a character for `team` until `untilAt`, never shortening a longer mark.
local function markFor(character: Model, team: string, untilAt: number)
	local current = character:GetAttribute("SpottedUntil")
	if typeof(current) == "number" and current >= untilAt and character:GetAttribute("SpottedTeam") == team then
		return
	end
	character:SetAttribute("SpottedUntil", untilAt)
	character:SetAttribute("SpottedTeam", team)
end

-- Shot down: the players who shot it get a short flash (DecoyFlashAt / DecoyFlashUntil on their
-- character) and are marked for the owner's team, and so is every enemy in sight within popRadius
-- (bots' bullets carry no shooter).
local function popDecoy(state: DecoyState)
	local def = state.def
	local t = now()
	local model = state.model
	model:SetAttribute("Popped", t)
	local markUntil = t + (def.popMarkSeconds or 3)
	local blind = def.popBlindSeconds or 0.8
	for shooter in state.shooters do
		local character = shooter.Character
		if shooter.Parent == Players and character then
			character:SetAttribute("DecoyFlashAt", t)
			character:SetAttribute("DecoyFlashUntil", t + blind)
			markFor(character, state.team, markUntil)
		end
	end
	local centre = state.lastPos + Vector3.new(0, 1, 0)
	local radius = def.popRadius or 30
	local params = decoyParams()
	for _, character in enemyCharacters(state.team) do
		local head = character:FindFirstChild("Head")
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if head and head:IsA("BasePart") and humanoid and humanoid.Health > 0 then
			local offset = head.Position - centre
			if offset.Magnitude <= radius and workspace:Raycast(centre, offset, params) == nil then
				markFor(character, state.team, markUntil)
			end
		end
	end
	dissipateDecoy(model)
end

-- Shots that hit a decoy take its health instead of reaching the environment. A teammate's shot
-- stops on it without damage (the owner's team sees it tinted).
local function decoyHit(instance: Instance, amount: number?, shooter: Player?, shooterModel: Model?): boolean
	local node: Instance? = instance.Parent
	local state: DecoyState? = nil
	while node and node ~= workspace do
		if node:IsA("Model") and decoys[node :: Model] then
			state = decoys[node :: Model]
			break
		end
		node = node.Parent
	end
	if state == nil then
		return false
	end
	if state.ending then
		return true
	end
	if shooter and TeamUtil.teamOf(shooter) == state.team then
		return true
	end
	-- [Review] A friendly bot's bullet (WeaponSystem passes the bot model) also stops without damage.
	if shooter == nil and shooterModel and shooterModel:GetAttribute("CrosswireTeam") == state.team then
		return true
	end
	local damage = if typeof(amount) == "number" and amount == amount then math.clamp(amount, 0, 1000) else 0
	state.health -= damage
	if shooter then
		state.shooters[shooter] = true
	end
	local t = os.clock()
	if t - state.lastHit >= (state.def.hitDebounce or 0.06) then
		state.hits += 1 -- pellets of one blast count as one hit (the client's flinch)
		state.model:SetAttribute("Hits", state.hits)
	end
	state.lastHit = t
	state.model:SetAttribute("Health", math.max(0, math.floor(state.health + 0.5)))
	state.model:SetAttribute("HitAt", now())
	if state.health <= 0 then
		popDecoy(state)
	end
	return true
end

-- The nearest enemy in sight within fireRange (cloaked ones are ignored); AimAt tells clients
-- where the copy points its gun.
local function decoyPickTarget(state: DecoyState, at: Vector3)
	local eye = at + Vector3.new(0, 1.5, 0)
	local params = decoyParams()
	local best: Model? = nil
	local bestDistance = state.def.fireRange or 90
	local t = now()
	for _, character in enemyCharacters(state.team) do
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local head = character:FindFirstChild("Head")
		local ghost = character:GetAttribute(Gadgets.GHOST_UNTIL)
		local cloaked = typeof(ghost) == "number" and ghost > t
		if humanoid and humanoid.Health > 0 and head and head:IsA("BasePart") and not cloaked then
			local offset = head.Position - eye
			local distance = offset.Magnitude
			if distance < bestDistance and workspace:Raycast(eye, offset, params) == nil then
				best = character
				bestDistance = distance
			end
		end
	end
	if state.target ~= best then
		state.target = best
		state.burstLeft = 0
	end
	local head = if best then best:FindFirstChild("Head") else nil
	state.model:SetAttribute("AimAt", if head and head:IsA("BasePart") then head.Position else nil)
end

-- One harmless shot: a tracer, muzzle flash and the gun's sound for everyone (ShotFx), passing
-- missMin..missMax studs beside the target's head. It never damages anything.
local function decoyFakeShot(state: DecoyState, at: Vector3, t: number)
	local def = state.def
	local target = state.target
	local head = if target then target:FindFirstChild("Head") else nil
	if not (head and head:IsA("BasePart")) then
		return
	end
	if state.burstLeft <= 0 then
		state.burstLeft = math.random(def.fireBurstMin or 3, def.fireBurstMax or 5)
	end
	local facing = flatUnitOf(head.Position - at, state.plan.face)
	local right = facing:Cross(Vector3.yAxis)
	local origin = at + Vector3.new(0, 0.55, 0) + facing * 1.6 + right * 0.35
	local toHead = head.Position - origin
	if toHead.Magnitude < 1 then
		return
	end
	local unit = toHead.Unit
	local side = unit:Cross(Vector3.yAxis)
	side = if side.Magnitude > 0.1 then side.Unit else Vector3.xAxis
	local up = side:Cross(unit).Unit
	local angle = math.random() * 2 * math.pi
	local missMin = def.missMin or 1.8
	local miss = missMin + math.random() * math.max(0, (def.missMax or 3.2) - missMin)
	local aimPoint = head.Position + (side * math.cos(angle) + up * math.sin(angle) * 0.6) * miss
	local shot = aimPoint - origin
	local length = math.min(shot.Magnitude + 40, 400)
	local result = workspace:Raycast(origin, shot.Unit * length, decoyParams())
	local hit = if result then result.Position else origin + shot.Unit * length
	Net.unreliable("ShotFx"):FireAllClients(state.model, origin, hit, state.team, state.weaponId)
	state.burstLeft -= 1
	if state.burstLeft > 0 then
		state.nextShot = t + state.shotGap
	else
		local gapMin = def.fireGapMin or 0.45
		state.nextShot = t + gapMin + math.random() * math.max(0, (def.fireGapMax or 1.1) - gapMin)
	end
end

-- Every frame: move each decoy's anchor and hitbox along its plan; a few times a second pick a
-- target; fire the fake bursts.
local function stepDecoys()
	if next(decoys) == nil then
		return
	end
	local t = now()
	for _, state in decoys do
		if state.ending or state.model.Parent == nil then
			continue
		end
		local sample = DecoyMotion.sample(state.plan, t)
		if (sample.position - state.lastPos).Magnitude > 0.01 then
			state.lastPos = sample.position
			local frame = CFrame.lookAt(sample.position, sample.position + sample.facing)
			state.anchor.CFrame = frame
			state.hitbox.CFrame = frame + Vector3.new(0, state.hitboxLift, 0)
		end
		if t >= state.nextScan then
			state.nextScan = t + 0.25
			decoyPickTarget(state, sample.position)
		end
		if sample.mode ~= "F" and state.target and t >= state.nextShot then
			decoyFakeShot(state, sample.position, t)
		end
	end
end

-- Shared helpers for the compendium gadgets ---------------------------------------------------

-- Removes a worn device after `seconds`, unless a newer one has replaced it by then.
local function removeDeviceLater(player: Player, id: string, model: Model?, seconds: number)
	if model == nil then
		return
	end
	task.delay(seconds, function()
		local list = devices[player]
		if list and list[id] == model then
			removeDevice(player, id)
		end
	end)
end

-- The point of a part's box nearest to `point`.
local function closestOnPart(part: BasePart, point: Vector3): Vector3
	local rel = part.CFrame:PointToObjectSpace(point)
	local half = part.Size / 2
	return part.CFrame:PointToWorldSpace(Vector3.new(math.clamp(rel.X, -half.X, half.X), math.clamp(rel.Y, -half.Y, half.Y), math.clamp(rel.Z, -half.Z, half.Z)))
end

local function horizontalUnit(v: Vector3, fallback: Vector3): Vector3
	local flat = Vector3.new(v.X, 0, v.Z)
	if flat.Magnitude > 0.05 then
		return flat.Unit
	end
	local back = Vector3.new(fallback.X, 0, fallback.Z)
	return if back.Magnitude > 0.05 then back.Unit else Vector3.new(0, 0, -1)
end

-- Recon Pulse ---------------------------------------------------------------------------------

local function reconPulse(player: Player, character: Model, head: BasePart, def: Gadgets.Def, look: Vector3): boolean
	local team = TeamUtil.teamOf(player)
	if team == nil then
		return false
	end
	local origin = head.Position
	local range = def.range or 40
	local cosHalf = math.cos(math.rad(def.coneDegrees or 50))
	local speed = math.max(def.waveSpeed or 55, 1)
	local reveal = def.revealSeconds or 4
	local epoch = resetEpoch
	character:SetAttribute(Gadgets.RECON_DIR, look)
	character:SetAttribute(Gadgets.RECON_AT, now()) -- last: clients draw the wave on this one
	for _, enemy in enemyCharacters(team) do
		local humanoid = enemy:FindFirstChildOfClass("Humanoid")
		local body = enemy:FindFirstChild("HumanoidRootPart") or enemy:FindFirstChild("Head")
		if humanoid and humanoid.Health > 0 and body and body:IsA("BasePart") then
			local offset = body.Position - origin
			local distance = offset.Magnitude
			-- Sonar goes through walls: only the cone and the range count, no line of sight.
			if distance <= range and (distance < 0.01 or offset.Unit:Dot(look) >= cosHalf) then
				task.delay(distance / speed, function()
					if enemy.Parent == nil or humanoid.Health <= 0 or resetEpoch ~= epoch then
						return -- gone, or the match reset while the wave travelled
					end
					local untilAt = now() + reveal
					local current = enemy:GetAttribute("SpottedUntil")
					if enemy:GetAttribute("SpottedTeam") == team and typeof(current) == "number" and current >= untilAt then
						return -- already marked for longer (a drone scan)
					end
					enemy:SetAttribute("SpottedUntil", untilAt)
					enemy:SetAttribute("SpottedTeam", team)
				end)
			end
		end
	end
	removeDeviceLater(player, def.id, attachDevice(player, character, def), def.deviceSeconds or 1.2)
	return true
end

-- Kinetic Barrier -----------------------------------------------------------------------------

-- Ends a barrier: shots pass at once, clients play the shatter (or fade), then it is removed.
local function endBarrier(model: Model, shattered: boolean)
	local state = barriers[model]
	if state == nil or state.ending then
		return
	end
	state.ending = true
	state.shield.CanQuery = false
	model:SetAttribute("Shattered", shattered)
	model:SetAttribute("EndedAt", now())
	local owner = state.owner
	local id = state.def.id
	task.delay(state.def.fadeSeconds or 0.5, function()
		barriers[model] = nil
		local list = active[owner]
		if list and list[id] == model then
			list[id] = nil
		end
		model:Destroy()
	end)
end

local function damageBarrier(state: BarrierState, amount: number)
	if state.ending or not (amount > 0) then
		return
	end
	state.health = math.max(0, state.health - amount)
	state.model:SetAttribute("Health", state.health)
	if state.health <= 0 then
		endBarrier(state.model, true)
	end
end

-- Shots that hit a barrier's shield take its health instead of reaching the environment. A
-- teammate's bullet (`shooter` known: players and drone guns) stops on it without wearing it down,
-- unless friendly fire is on.
local function barrierHit(instance: Instance, amount: number, shooter: Player?): boolean
	local model = instance.Parent
	local state = if model and model:IsA("Model") then barriers[model] else nil
	if state == nil then
		return false
	end
	if shooter and not Config.Blaster.FriendlyFire and TeamUtil.teamOf(shooter) == state.model:GetAttribute("Team") then
		return true
	end
	damageBarrier(state, amount)
	return true
end

-- Where the wall stands: on the ground along the flat look, placeDistance ahead, stepping back to
-- minRange until a spot has ground, nothing solid between it and the player, and room in the
-- middle (the sides may sink into walls, so it still fits a narrow corridor). Faces the look.
local function findBarrierSpot(root: BasePart, def: Gadgets.Def, look: Vector3): CFrame?
	local params = MapSystem.geometryParams()
	params:AddToFilter(folder)
	local flat = horizontalUnit(look, root.CFrame.LookVector)
	local size = def.barrierSize or Vector3.new(8, 7, 0.6)
	local far = def.placeDistance or 4
	local near = math.min(def.minRange or 2, far)
	local overlap = geometryOverlap()
	local column = Vector3.new(math.min(2, size.X), math.max(1, size.Y - 1), size.Z)
	local d = far
	while d >= near - 0.001 do
		local ahead = root.Position + flat * d
		if workspace:Raycast(root.Position, ahead - root.Position, params) == nil then
			local ground = workspace:Raycast(ahead + Vector3.new(0, 2, 0), Vector3.new(0, -12, 0), params)
			if ground and ground.Normal.Y > 0.6 then
				local base = ground.Position
				local frame = CFrame.lookAt(base, base + flat) + Vector3.new(0, size.Y / 2, 0)
				if #workspace:GetPartBoundsInBox(frame + Vector3.new(0, 0.5, 0), column, overlap) == 0 then
					return frame
				end
			end
		end
		d -= BARRIER_STEP
	end
	return nil
end

local function deployBarrier(player: Player, character: Model, def: Gadgets.Def, look: Vector3): boolean
	local team = TeamUtil.teamOf(player)
	local rootInstance = character:FindFirstChild("HumanoidRootPart")
	if team == nil or not (rootInstance and rootInstance:IsA("BasePart")) then
		return false
	end
	local frame = findBarrierSpot(rootInstance :: BasePart, def, look)
	if frame == nil then
		return false -- no ground or no room ahead
	end
	local size = def.barrierSize or Vector3.new(8, 7, 0.6)
	local model = Instance.new("Model")
	model.Name = "KineticBarrier"
	local shield = Instance.new("Part")
	shield.Name = "Shield"
	shield.Size = size
	shield.CFrame = frame
	shield.Anchored = true
	shield.CanCollide = false -- people walk through it; bullets don't
	shield.CanTouch = false
	shield.CanQuery = true -- every shot query stops on it (barrierHit)
	shield.CastShadow = false
	shield.Material = Enum.Material.ForceField
	shield.Color = def.glowColor or BARRIER_ORANGE
	if workspace:IsCollisionGroupRegistered(Gadgets.BARRIER_GROUP) then
		shield.CollisionGroup = Gadgets.BARRIER_GROUP
	end
	shield.Parent = model
	model.PrimaryPart = shield
	-- The projector it stands on (never queried).
	local base = Instance.new("Part")
	base.Name = "Emitter"
	base.Size = Vector3.new(1.4, 0.35, 0.9)
	base.CFrame = frame * CFrame.new(0, -size.Y / 2 + 0.17, 0)
	base.Anchored = true
	base.CanCollide = false
	base.CanTouch = false
	base.CanQuery = false
	base.CastShadow = false
	base.Material = Enum.Material.Metal
	base.Color = Color3.fromRGB(43, 45, 49)
	base.Parent = model
	local health = def.health or 400
	local bornAt = now()
	local duration = def.duration or 10
	model:SetAttribute("OwnerId", player.UserId)
	model:SetAttribute("Team", team)
	model:SetAttribute("Health", health)
	model:SetAttribute("MaxHealth", health)
	model:SetAttribute("BornAt", bornAt)
	model:SetAttribute("EndsAt", bornAt + duration)
	local list = active[player] or {}
	active[player] = list
	clearActive(player, def.id)
	model.Parent = folder
	CollectionService:AddTag(model, Gadgets.BARRIER_TAG)
	list[def.id] = model
	barriers[model] = { model = model, shield = shield, owner = player, def = def, health = health, ending = false }
	task.delay(duration, function()
		endBarrier(model, false) -- no-op when it already shattered or was cleared
	end)
	return true
end

-- EMP Overcharge ------------------------------------------------------------------------------

local function empBurst(player: Player, model: Model, centre: Vector3, team: string, def: Gadgets.Def)
	if model.Parent == nil then
		return -- cleared (reset, the thrower left)
	end
	local radius = def.radius or 14
	local startAt = now()
	local untilAt = startAt + (def.disableSeconds or 5)
	model:SetAttribute("BurstedAt", startAt)
	for _, c in MapSystem.combatants() do
		local humanoid = c.model:FindFirstChildOfClass("Humanoid")
		local root = c.model:FindFirstChild("HumanoidRootPart")
		if c.team ~= team and humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") and (root.Position - centre).Magnitude <= radius then
			c.model:SetAttribute(Gadgets.EMP_START, startAt)
			c.model:SetAttribute(Gadgets.EMP_UNTIL, untilAt)
			local victim = c.player
			if victim then
				breakGhost(victim) -- the cloak drops
				local drone = drones[victim]
				if drone and drone.model.Parent then
					drone.model:SetAttribute("Health", 0) -- the pilot's drone goes down
				end
			end
			local damage = def.damage or 0
			if damage > 0 then
				WeaponSystem.damage(player, c.model, damage, "emp_overcharge", centre)
			end
		end
	end
	-- Enemy drones inside the dome go down too.
	for _, drone in CollectionService:GetTagged(GadgetSystem.DRONE_TAG) do
		if drone:IsA("Model") and drone:GetAttribute("Team") ~= team and (drone:GetPivot().Position - centre).Magnitude <= radius then
			drone:SetAttribute("Health", 0)
		end
	end
	-- Enemy barriers take a chunk of damage.
	for barrierModel, state in barriers do
		if barrierModel:GetAttribute("Team") ~= team and (closestOnPart(state.shield, centre) - centre).Magnitude <= radius then
			damageBarrier(state, def.barrierDamage or 0)
		end
	end
	task.delay(EMP_LINGER, function()
		local list = active[player]
		if list and list[def.id] == model then
			list[def.id] = nil
		end
		model:Destroy()
	end)
end

local function throwEmp(player: Player, head: BasePart, def: Gadgets.Def, look: Vector3): boolean
	local team = TeamUtil.teamOf(player)
	if team == nil then
		return false
	end
	local params = MapSystem.geometryParams()
	params:AddToFilter(folder)
	-- Leaves just in front of the head, never past a wall the head is pressed against.
	local start = head.Position
	local lead = workspace:Raycast(start, look * 1.5, params)
	local position = if lead then start + look * math.max(0, lead.Distance - 0.45) else start + look * 1.5
	local model = Instance.new("Model")
	model.Name = "EmpCharge"
	local core = Instance.new("Part")
	core.Name = "Core"
	core.Shape = Enum.PartType.Ball
	core.Size = Vector3.one * 0.8
	core.Material = Enum.Material.Neon
	core.Color = def.glowColor or EMP_BLUE
	core.Anchored = true
	core.CanCollide = false
	core.CanQuery = false
	core.CanTouch = false
	core.CastShadow = false
	core.CFrame = CFrame.new(position)
	core.Parent = model
	model.PrimaryPart = core
	model:SetAttribute("OwnerId", player.UserId)
	model:SetAttribute("Team", team)
	model:SetAttribute("Radius", def.radius or 14)
	model:SetAttribute("ThrownAt", now())
	local list = active[player] or {}
	active[player] = list
	clearActive(player, def.id)
	model.Parent = folder
	CollectionService:AddTag(model, Gadgets.EMP_TAG)
	list[def.id] = model
	local velocity = look * (def.throwSpeed or 55) + Vector3.new(0, def.throwLift or 8, 0)
	local gravity = Vector3.new(0, -workspace.Gravity, 0)
	local landBy = os.clock() + (def.fuseSeconds or 1.6)
	local connection: RBXScriptConnection? = nil
	local function land(at: Vector3)
		if connection then
			connection:Disconnect()
			connection = nil
		end
		core.CFrame = CFrame.new(at)
		local windup = def.windupSeconds or 0.8
		model:SetAttribute("LandedAt", now())
		model:SetAttribute("BurstAt", now() + windup)
		task.delay(windup, function()
			empBurst(player, model, at, team, def)
		end)
	end
	connection = RunService.Heartbeat:Connect(function(dt: number)
		if model.Parent == nil then
			if connection then
				connection:Disconnect()
				connection = nil
			end
			return
		end
		local step = velocity * dt + gravity * (0.5 * dt * dt)
		local result = workspace:Raycast(position, step, params)
		if result then
			land(result.Position + result.Normal * 0.45)
			return
		end
		position += step
		velocity += gravity * dt
		core.CFrame = CFrame.new(position)
		if os.clock() >= landBy or position.Y < -200 then
			land(position) -- bursts where it is
		end
	end)
	return true
end

-- Warp Grapple --------------------------------------------------------------------------------

-- The feet position a tether hit leads to, or nil: the floor it hit; for a wall, the ledge just
-- above (pull-up) or the floor below it; nothing for a ceiling.
local function grappleFeet(hit: RaycastResult, params: RaycastParams, def: Gadgets.Def): Vector3?
	local normal = hit.Normal
	if normal.Y >= 0.6 then
		return hit.Position
	end
	if normal.Y < -0.3 then
		return nil -- a ceiling or an overhang
	end
	local wall = horizontalUnit(normal, normal)
	local reach = def.ledgeReach or 4
	-- A ray started inside a taller wall doesn't see that wall and finds nothing up here.
	local over = hit.Position - wall * 1.2 + Vector3.new(0, reach + 0.5, 0)
	local top = workspace:Raycast(over, Vector3.new(0, -(reach + 1), 0), params)
	if top and top.Normal.Y >= 0.6 and top.Position.Y >= hit.Position.Y - 0.5 then
		return top.Position
	end
	local floor = workspace:Raycast(hit.Position + wall * WALL_OFFSET, Vector3.new(0, -(def.dropMax or 16), 0), params)
	if floor and floor.Normal.Y >= 0.6 then
		return floor.Position
	end
	return nil
end

local function warpGrapple(player: Player, character: Model, head: BasePart, def: Gadgets.Def, look: Vector3): boolean
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootInstance = character:FindFirstChild("HumanoidRootPart")
	if not (humanoid and rootInstance and rootInstance:IsA("BasePart")) then
		return false
	end
	local root = rootInstance :: BasePart
	if State.get("CoreCarrier") == player.UserId then
		return false -- the Core's speed check would send it home
	end
	if VehicleSystem.isRiding(player) then
		return false -- the rider is held to the bike; the snap below would drag the bike along
	end
	local params = MapSystem.geometryParams()
	params:AddToFilter(folder)
	-- The tether: the first map surface along the look (that is the line of sight).
	local hit = workspace:Raycast(head.Position, look * (def.range or 45), params)
	if hit == nil or hit.Distance < (def.minRange or 5) then
		return false
	end
	local feet = grappleFeet(hit, params, def)
	if feet == nil then
		return false
	end
	local rootHeight = humanoid.HipHeight + root.Size.Y / 2
	local dest = feet + Vector3.new(0, rootHeight + 0.1, 0)
	local lo, hi = arenaBounds()
	if clampBox(dest, lo, hi) ~= dest then
		return false -- outside the playable box
	end
	-- Room to stand at the landing.
	local bodyHeight = rootHeight + 1.9
	local stand = CFrame.new(feet + Vector3.new(0, 0.3 + bodyHeight / 2, 0))
	if #workspace:GetPartBoundsInBox(stand, Vector3.new(1.8, bodyHeight, 1.8), geometryOverlap()) > 0 then
		return false
	end
	-- The zip path: straight to a floor; for a wall, to a point just out from it at landing height,
	-- then in (over the ledge, or down onto the floor below).
	local via = dest
	if hit.Normal.Y < 0.6 then
		local approach = hit.Position + horizontalUnit(hit.Normal, look) * WALL_OFFSET
		via = Vector3.new(approach.X, dest.Y + 0.3, approach.Z)
	end
	local pathParams = MapSystem.geometryParams()
	pathParams:AddToFilter(folder)
	pathParams.RespectCanCollide = true
	local function clear(a: Vector3, b: Vector3): boolean
		local path = b - a
		return path.Magnitude < 0.05 or workspace:Spherecast(a, GRAPPLE_RADIUS, path, pathParams) == nil
	end
	local from = root.Position
	if not (clear(from, via) and clear(via, dest)) then
		return false -- something solid along the way
	end
	local length = (via - from).Magnitude + (dest - via).Magnitude
	local seconds = math.clamp(length / math.max(def.zipSpeed or 80, 1), def.zipMinSeconds or 0.25, def.zipMaxSeconds or 0.55)
	local startAt = now()
	character:SetAttribute(Gadgets.GRAPPLE_FROM, from)
	character:SetAttribute(Gadgets.GRAPPLE_VIA, via)
	character:SetAttribute(Gadgets.GRAPPLE_TO, dest)
	character:SetAttribute(Gadgets.GRAPPLE_ANCHOR, hit.Position)
	character:SetAttribute(Gadgets.GRAPPLE_UNTIL, startAt + seconds)
	character:SetAttribute(Gadgets.GRAPPLE_START, startAt) -- last: the owner's client zips on this one
	removeDeviceLater(player, def.id, attachDevice(player, character, def), seconds + (def.deviceSeconds or 0.4))
	task.delay(seconds + (def.snapGrace or 0.5), function()
		if character:GetAttribute(Gadgets.GRAPPLE_START) ~= startAt or root.Parent == nil or humanoid.Health <= 0 then
			return
		end
		-- The owner's client normally moves the body. If it never left the start (the client missed
		-- the attributes), move it here so the use isn't lost.
		if (root.Position - from).Magnitude < 2 and (root.Position - dest).Magnitude > 2 then
			root.CFrame = CFrame.new(dest) * root.CFrame.Rotation
			root.AssemblyLinearVelocity = Vector3.zero
		end
	end)
	return true
end

-- Use requests ----------------------------------------------------------------------------------

-- Gadgets work only on deployed players. A Studio test that never set a FlowState still may.
local function inMatch(player: Player): boolean
	local flow = player:GetAttribute("FlowState")
	if flow == "InMatch" then
		return true
	end
	return flow == nil and RunService:IsStudio()
end

local function onUse(player: Player, id: any, look: any)
	local counter = eventCounts[player]
	local t = os.clock()
	if counter == nil or t - counter.window > 1 then
		counter = { count = 0, window = t }
		eventCounts[player] = counter
	end
	counter.count += 1
	if counter.count > 6 or typeof(id) ~= "string" or #id > 64 or not Validate.finiteVector3(look) then
		return
	end
	local def = Gadgets.get(id)
	if def == nil or Gadgets.slotOf(player, id) == nil then
		return -- not one of this player's two equipped gadgets
	end
	local direction = look :: Vector3
	if direction.Magnitude < 0.5 or direction.Magnitude > 1.5 then
		return
	end
	direction = direction.Unit
	local character, head = aliveCharacter(player)
	if not (character and head) then
		return
	end
	if not inMatch(player) then
		return
	end
	if not State.isCombatLive() and not RunService:IsStudio() then
		return -- outside live play only Studio tests may use gadgets
	end
	if Gadgets.empActive(character, now()) then
		Net.event("GadgetResult"):FireClient(player, id, false)
		return -- an EMP has shut this player's gadgets off
	end
	if id == "recon_drone" and recallDrone(player) then
		return -- using the drone again while it flies calls it back
	end
	if not ready(player, def) then
		return
	end
	local ok = false
	if id == "recon_drone" then
		ok = deployDrone(player, character, head, def, direction)
	elseif id == "breach_charge" then
		ok = placeCharge(player, character, head, def, direction)
	elseif id == "decoy_projector" then
		ok = deployDecoy(player, character, head, def, direction)
	elseif id == "ghost_module" then
		ok = startGhost(player, character, def)
	elseif id == Gadgets.MEDKIT_ID then
		ok = startMedkit(player, character, def)
	elseif id == "recon_pulse" then
		ok = reconPulse(player, character, head, def, direction)
	elseif id == "kinetic_barrier" then
		ok = deployBarrier(player, character, def, direction)
	elseif id == "emp_overcharge" then
		ok = throwEmp(player, head, def, direction)
	elseif id == "warp_grapple" then
		ok = warpGrapple(player, character, head, def, direction)
	end
	if ok then
		startCooldown(player, def)
		if id ~= "ghost_module" then
			breakGhost(player) -- using equipment ends the cloak
		end
		-- Used from the prepared slot 4: the previous weapon comes back.
		WeaponSystem.gadgetUsed(player, id)
	end
	Net.event("GadgetResult"):FireClient(player, id, ok)
end

-- Shots that hit a drone damage it instead of the environment.
local function droneHit(instance: Instance, amount: number): boolean
	local model = instance:FindFirstAncestorWhichIsA("Model")
	while model and not CollectionService:HasTag(model, GadgetSystem.DRONE_TAG) do
		model = model:FindFirstAncestorWhichIsA("Model")
	end
	if model == nil then
		return false
	end
	local health = model:GetAttribute("Health")
	if typeof(health) == "number" then
		model:SetAttribute("Health", health - amount)
	end
	return true
end

-- Drone weapons ---------------------------------------------------------------------------------

local GRENADE_SELF_SCALE = 0.5

-- What a drone bullet or grenade can hit: everything except cosmetics, runtime objects, the pilot,
-- the drone itself, teammates (unless friendly fire is on) and friendly drones.
local function droneShotParams(player: Player, model: Model, team: string): RaycastParams
	local exclude: { Instance } = { MapSystem.refs.cosmetic, MapSystem.runtime, model }
	if player.Character then
		table.insert(exclude, player.Character)
	end
	if not Config.Blaster.FriendlyFire then
		for _, other in Players:GetPlayers() do
			if other.Character and TeamUtil.teamOf(other) == team then
				table.insert(exclude, other.Character)
			end
		end
		for _, npcFolder in { MapSystem.dummies, MapSystem.bots } do
			for _, npc in npcFolder:GetChildren() do
				if npc:GetAttribute("CrosswireTeam") == team then
					table.insert(exclude, npc)
				end
			end
		end
	end
	for _, other in CollectionService:GetTagged(GadgetSystem.DRONE_TAG) do
		if other:GetAttribute("Team") == team then
			table.insert(exclude, other)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.IgnoreWater = true
	return params
end

-- First hit along a ray, skipping the bodies of eliminated combatants.
local function castLiving(origin: Vector3, path: Vector3, params: RaycastParams): RaycastResult?
	for _ = 1, 4 do
		local result = workspace:Raycast(origin, path, params)
		if result == nil then
			return nil
		end
		local model = TeamUtil.resolveCharacter(result.Instance)
		local humanoid = if model then model:FindFirstChildOfClass("Humanoid") else nil
		if model and humanoid and humanoid.Health <= 0 then
			params:AddToFilter(model)
		else
			return result
		end
	end
	return nil
end

local function droneGun(player: Player, state: DroneState, direction: Vector3, team: string)
	local def = state.def
	local t = os.clock()
	if state.ammo <= 0 or t - state.lastGun < (1 / (def.gunRate or 7)) * 0.8 then
		return
	end
	state.lastGun = t
	state.ammo -= 1
	state.model:SetAttribute("Ammo", state.ammo)
	local origin = state.position
	local range = def.gunRange or 220
	local params = droneShotParams(player, state.model, team)
	local result = castLiving(origin, direction * range, params)
	local hitPos = if result then result.Position else origin + direction * range
	if result then
		local damage = def.gunDamage or 12
		local character = TeamUtil.resolveCharacter(result.Instance)
		if character then
			if result.Instance.Name == "Head" then
				damage *= def.gunHeadMultiplier or 1.5
			end
			WeaponSystem.damage(player, character, damage, "drone_gun", origin)
		elseif droneHit(result.Instance, damage) or decoyHit(result.Instance, damage, player) or barrierHit(result.Instance, damage, player) then
			Net.event("HitConfirm"):FireClient(player, "Hit")
		else
			local hook = WeaponSystem.environmentHook()
			if hook and result.Instance:IsA("BasePart") then
				hook(result.Instance, damage, result.Position, result.Normal, player)
			end
		end
	end
	-- Everyone else sees the tracer; the pilot drew their own already.
	local fx = Net.unreliable("ShotFx")
	for _, other in Players:GetPlayers() do
		if other ~= player then
			fx:FireClient(other, state.model, origin, hitPos, team, "drone_gun")
		end
	end
end

local function grenadeBurst(player: Player, state: DroneState, centre: Vector3, team: string)
	local def = state.def
	local radius = def.grenadeRadius or 11
	local damage = def.grenadeDamage or 85
	local minFalloff = def.grenadeMinFalloff or 0.25
	local los = MapSystem.geometryParams()
	los:AddToFilter(folder)
	local function amountAt(point: Vector3): number?
		local offset = point - centre
		local distance = offset.Magnitude
		if distance > radius then
			return nil
		end
		if distance > 0.05 and workspace:Raycast(centre, offset, los) then
			return nil -- behind cover
		end
		return damage * math.max(minFalloff, 1 - distance / radius)
	end
	local victims: { Model } = {}
	for _, c in MapSystem.combatants() do
		table.insert(victims, c.model)
	end
	for _, dummy in MapSystem.dummies:GetChildren() do
		if dummy:IsA("Model") then
			table.insert(victims, dummy)
		end
	end
	for _, victim in victims do
		local humanoid = victim:FindFirstChildOfClass("Humanoid")
		local torso = victim:FindFirstChild("UpperTorso") or victim:FindFirstChild("Torso") or victim:FindFirstChild("HumanoidRootPart")
		if humanoid and humanoid.Health > 0 and torso and torso:IsA("BasePart") then
			local amount = amountAt(torso.Position)
			if amount then
				if victim == player.Character then
					WeaponSystem.hazardDamage(victim, amount * GRENADE_SELF_SCALE, "drone_grenade", centre, player)
				else
					WeaponSystem.damage(player, victim, amount, "drone_grenade", centre)
				end
			end
		end
	end
	-- Enemy drones in the blast.
	for _, other in CollectionService:GetTagged(GadgetSystem.DRONE_TAG) do
		if other:IsA("Model") and other ~= state.model and other:GetAttribute("Team") ~= team then
			local amount = amountAt(other:GetPivot().Position)
			local health = other:GetAttribute("Health")
			if amount and typeof(health) == "number" then
				other:SetAttribute("Health", health - amount)
			end
		end
	end
	-- Enemy barriers in the blast.
	for barrierModel, barrier in barriers do
		if barrierModel:GetAttribute("Team") ~= team then
			local amount = amountAt(closestOnPart(barrier.shield, centre))
			if amount then
				damageBarrier(barrier, amount)
			end
		end
	end
	-- Destructible walls, glass and doors.
	local hook = WeaponSystem.environmentHook()
	if hook then
		local overlap = OverlapParams.new()
		overlap.FilterType = Enum.RaycastFilterType.Exclude
		overlap.FilterDescendantsInstances = { folder, MapSystem.refs.cosmetic, MapSystem.runtime }
		for _, part in workspace:GetPartBoundsInRadius(centre, radius * 0.6, overlap) do
			if TeamUtil.resolveCharacter(part) == nil then
				local toPart = part.Position - centre
				hook(part, def.grenadeBreach or 200, centre, if toPart.Magnitude > 0.05 then -toPart.Unit else Vector3.yAxis, player)
			end
		end
	end
	-- Visual and sound only: no pressure, no joints broken.
	local blast = Instance.new("Explosion")
	blast.BlastPressure = 0
	blast.BlastRadius = radius
	blast.DestroyJointRadiusPercent = 0
	blast.ExplosionType = Enum.ExplosionType.NoCraters
	blast.Position = centre
	blast.Parent = folder
end

local function droneGrenade(player: Player, state: DroneState, direction: Vector3, team: string)
	local def = state.def
	local t = os.clock()
	if state.grenades <= 0 or t - state.lastGrenade < (def.grenadeInterval or 1) * 0.9 then
		return
	end
	state.lastGrenade = t
	state.grenades -= 1
	state.model:SetAttribute("Grenades", state.grenades)
	local params = droneShotParams(player, state.model, team)
	params:AddToFilter(folder)
	local ball = Instance.new("Part")
	ball.Name = "DroneGrenade"
	ball.Shape = Enum.PartType.Ball
	ball.Size = Vector3.one * 0.7
	ball.Material = Enum.Material.Neon
	ball.Color = Color3.fromRGB(255, 122, 26)
	ball.Anchored = true
	ball.CanCollide = false
	ball.CanQuery = false
	ball.CanTouch = false
	ball.CastShadow = false
	local position = state.position + direction * 1.2
	local velocity = direction * (def.grenadeSpeed or 60)
	ball.CFrame = CFrame.new(position)
	ball.Parent = folder
	local fuseAt = os.clock() + (def.grenadeFuse or 2.5)
	local gravity = Vector3.new(0, -workspace.Gravity, 0)
	local connection: RBXScriptConnection? = nil
	connection = RunService.Heartbeat:Connect(function(dt: number)
		if ball.Parent == nil then
			if connection then
				connection:Disconnect()
			end
			return
		end
		local burstAt: Vector3? = nil
		local step = velocity * dt + gravity * (0.5 * dt * dt)
		local result = castLiving(position, step, params)
		if result then
			burstAt = result.Position + result.Normal * 0.3
		else
			position += step
			velocity += gravity * dt
			ball.CFrame = CFrame.new(position)
			if os.clock() >= fuseAt or position.Y < -200 then
				burstAt = position
			end
		end
		if burstAt then
			if connection then
				connection:Disconnect()
			end
			ball:Destroy()
			grenadeBurst(player, state, burstAt, team)
		end
	end)
end

local function onDroneFire(player: Player, kind: any, direction: any)
	local state = drones[player]
	if state == nil or state.model.Parent == nil then
		return
	end
	local t = os.clock()
	if t - state.fireWindow > 1 then
		state.fireWindow = t
		state.fireCount = 0
	end
	state.fireCount += 1
	if state.fireCount > 20 then
		return
	end
	if (kind ~= "gun" and kind ~= "grenade") or not Validate.finiteVector3(direction) then
		return
	end
	local dir = direction :: Vector3
	if dir.Magnitude < 0.5 or dir.Magnitude > 1.5 then
		return
	end
	dir = dir.Unit
	local health = state.model:GetAttribute("Health")
	if (typeof(health) == "number" and health <= 0) or state.model:GetAttribute("Destroyed") then
		return
	end
	if aliveCharacter(player) == nil or not inMatch(player) then
		return
	end
	if not State.isCombatLive() and not RunService:IsStudio() then
		return
	end
	local team = TeamUtil.teamOf(player)
	if team == nil then
		return
	end
	breakGhostSoon(player)
	if kind == "gun" then
		droneGun(player, state, dir, team)
	else
		droneGrenade(player, state, dir, team)
	end
end

function GadgetSystem.init()
	folder = Instance.new("Folder")
	folder.Name = "BlacklineGadgets"
	folder.Parent = workspace
	Net.event("GadgetUse").OnServerEvent:Connect(onUse)
	Net.unreliable("DroneControl").OnServerEvent:Connect(onDroneControl)
	Net.event("DroneFire").OnServerEvent:Connect(onDroneFire)
	WeaponSystem.addWorldHandler(function(instance: Instance, amount: number): boolean
		return droneHit(instance, amount)
	end)
	-- [GadgetsV2] decoys take the shot's damage and remember who shot them (pop flash + mark).
	WeaponSystem.addWorldHandler(function(instance: Instance, amount: number, shooter: Player?, shooterModel: Model?): boolean
		return decoyHit(instance, amount, shooter, shooterModel)
	end)
	RunService.Heartbeat:Connect(stepDecoys)
	-- Kinetic Barrier shields: their own collision group (Default still collides with it, so every
	-- shot query, which casts as Default, stops on them), and shots take their health.
	local grouped, groupError = pcall(function()
		if not workspace:IsCollisionGroupRegistered(Gadgets.BARRIER_GROUP) then
			workspace:RegisterCollisionGroup(Gadgets.BARRIER_GROUP)
		end
	end)
	if not grouped then
		warn("[Blackline] barrier collision group: " .. tostring(groupError))
	end
	WeaponSystem.addWorldHandler(function(instance: Instance, amount: number, shooter: Player?): boolean
		return barrierHit(instance, amount, shooter)
	end)
	-- Firing or swinging ends the cloak (after fireGrace). These run beside WeaponSystem's /
	-- VehicleSystem's own handlers; a rejected shot still ends it, which only ever costs the sender.
	local attacks: { Net.EventName } = { "WeaponFire", "WeaponMelee", "BikeFire" }
	for _, name in attacks do
		Net.event(name).OnServerEvent:Connect(function(player: Player)
			breakGhostSoon(player)
		end)
	end
	-- The medkit pouch closes and goes away shortly after its heal ends (done, full or interrupted).
	HealthSystem.HealEnded:Connect(function(player: Player, character: Model)
		task.delay(DEVICE_LINGER, function()
			if not HealthSystem.isHealing(character) then
				removeDevice(player, Gadgets.MEDKIT_ID)
			end
		end)
	end)
	TeamSystem.CharacterDied:Connect(function(player: Player)
		clearActive(player, "breach_charge")
		clearActive(player, "recon_drone")
		endGhost(player, false)
		removeAllDevices(player) -- a decoy already standing keeps running
	end)
	-- A new character makes every drone collision filter stale (see characterEpoch).
	local function watchCharacters(player: Player)
		player.CharacterAdded:Connect(function()
			characterEpoch += 1
		end)
		-- An accepted melee power (MeleeAbilitySystem publishes PowerWindupUntil) ends the cloak.
		player:GetAttributeChangedSignal("PowerWindupUntil"):Connect(function()
			local windup = player:GetAttribute("PowerWindupUntil")
			if typeof(windup) == "number" and windup > now() - 0.25 then -- 0.25: a power with no windup
				breakGhost(player)
			end
		end)
		-- Leaving the arena (walked out to HQ, results, a session that ended) takes the player's
		-- drone, charge, cloak and worn devices with them; a decoy already standing keeps running.
		player:GetAttributeChangedSignal("FlowState"):Connect(function()
			if player:GetAttribute("FlowState") ~= "InMatch" then
				clearActive(player, "breach_charge")
				clearActive(player, "recon_drone")
				endGhost(player, false)
				removeAllDevices(player)
			end
		end)
	end
	Players.PlayerAdded:Connect(watchCharacters)
	for _, player in Players:GetPlayers() do
		watchCharacters(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		local list = active[player]
		if list then
			for _, model in list do
				decoys[model] = nil
				barriers[model] = nil
				model:Destroy()
			end
		end
		active[player] = nil
		drones[player] = nil
		eventCounts[player] = nil
		endGhost(player, false)
		removeAllDevices(player)
	end)
end

-- Match reset: remove every live gadget and clear cooldowns, cloaks and marks.
function GadgetSystem.reset()
	resetEpoch += 1
	for player, list in active do
		for _, model in list do
			model:Destroy()
		end
		active[player] = nil
	end
	table.clear(drones)
	table.clear(decoys)
	table.clear(barriers)
	local cloaked: { Player } = {}
	for player in ghosts do
		table.insert(cloaked, player)
	end
	for _, player in cloaked do
		endGhost(player, false)
	end
	for player in devices do
		local list = devices[player]
		for _, model in list do
			model:Destroy()
		end
	end
	table.clear(devices)
	for _, player in Players:GetPlayers() do
		for id in Gadgets.all() do
			player:SetAttribute(Gadgets.readyAttribute(id), nil)
		end
		local character = player.Character
		if character then
			character:SetAttribute(Gadgets.GHOST_START, nil)
			character:SetAttribute(Gadgets.GHOST_UNTIL, nil)
			character:SetAttribute(Gadgets.GHOST_BROKEN, nil)
		end
	end
	-- EMP lockouts, grapple zips and sonar waves (players and bots).
	local bodies: { Instance } = MapSystem.bots:GetChildren()
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(bodies, player.Character)
		end
	end
	for _, body in bodies do
		for _, name in RESET_ATTRIBUTES do
			body:SetAttribute(name, nil)
		end
	end
end

-- True while a character's ghost cloak runs (server time). For other systems that care.
function GadgetSystem.isCloaked(character: Model): boolean
	local untilAt = character:GetAttribute(Gadgets.GHOST_UNTIL)
	return typeof(untilAt) == "number" and untilAt > now()
end

return GadgetSystem
