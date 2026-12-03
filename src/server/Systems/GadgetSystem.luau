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
--   Decoy Projector: a hologram copy of the user's character (anchored, non-collide, queryable so
--     shots hit it) stands on the ground where they aim, within range (or a few studs ahead). It
--     lasts duration seconds; hitsToDissipate shots (pellets of one blast count once) dissipate it.
--     Tag BlacklineDecoy, attributes OwnerId, Team, BornAt, EndsAt, Hits, DissipatedAt. Bots treat
--     it as an enemy (BotSystem reads the tag). Clients animate it (GadgetController).
--   Ghost Module: a partial cloak. The character gets GhostStart / GhostUntil (server time);
--     clients draw it see-through (enemies more than teammates) and bots only notice it up close.
--     Firing (WeaponFire / WeaponMelee), taking damage or using another gadget ends it early.
--   Field Medkit: charges, not a cooldown. HealthSystem.useMedkit spends a charge and heals (it
--     refuses at full health and keeps the charge); the pouch is worn open at the chest while the
--     heal runs (HealthSystem.HealEnded takes it away).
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
local WeaponSystem = require(script.Parent.WeaponSystem)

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
	hits: number,
	lastHit: number, -- os.clock() of the last counted hit
	ending: boolean,
}
local decoys: { [Model]: DecoyState } = {}

type GhostState = {
	character: Model,
	damage: RBXScriptConnection?,
}
local ghosts: { [Player]: GhostState } = {}

local HOLOGRAM_PART_LIMIT = 80 -- body parts, accessories and the held weapon
local DECOY_STEP = 1.5 -- studs between placement candidates, from the aim point back to minRange
local DEVICE_LINGER = 0.6 -- seconds a worn device stays after its effect ends
local DEFAULT_HOLOGRAM = Color3.fromRGB(63, 208, 224)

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
			character:SetAttribute("GhostBroken", now())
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

local function startGhost(player: Player, character: Model, def: Gadgets.Def): boolean
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return false
	end
	endGhost(player, false)
	local startAt = now()
	local total = (def.activateSeconds or 0.5) + (def.duration or 4)
	character:SetAttribute("GhostBroken", nil)
	character:SetAttribute(Gadgets.GHOST_START, startAt)
	character:SetAttribute(Gadgets.GHOST_UNTIL, startAt + total)
	local state: GhostState = { character = character, damage = nil }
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

-- A translucent copy of every visible body part, accessory and held weapon, posed as the character
-- is now and moved to `placed`. Parts are flat children of the model; "HumanoidRootPart" is an
-- invisible anchor that bots aim from (BotSystem.aimPointOf).
local function buildHologram(character: Model, root: BasePart, placed: CFrame, def: Gadgets.Def): Model?
	local model = Instance.new("Model")
	model.Name = "Decoy"
	local color = def.hologramColor or DEFAULT_HOLOGRAM
	local rootFrame = root.CFrame
	local count = 0
	for _, source in character:GetDescendants() do
		if count >= HOLOGRAM_PART_LIMIT then
			break
		end
		if source:IsA("BasePart") and source ~= root and source.Transparency < 0.95 and not isDevicePart(source, character) then
			-- Clone returns nil for a non-Archivable part; it never throws.
			local copy: Instance? = source:Clone()
			if copy and copy:IsA("BasePart") then
				for _, child in copy:GetChildren() do
					if not child:IsA("DataModelMesh") then
						child:Destroy()
					end
				end
				copy.Anchored = true
				copy.CanCollide = false
				copy.CanTouch = false
				copy.CanQuery = true -- shots hit it
				copy.CastShadow = false
				copy.Massless = true
				copy.Material = Enum.Material.ForceField
				copy.Color = color
				copy.Transparency = math.max(source.Transparency, 0.1)
				copy.CFrame = placed * rootFrame:ToObjectSpace(source.CFrame)
				copy.Parent = model
				count += 1
			end
		end
	end
	if count == 0 then
		model:Destroy()
		return nil
	end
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
	-- Glow and outline. Occluded, so the hologram never shows through walls.
	local highlight = Instance.new("Highlight")
	highlight.FillColor = color
	highlight.FillTransparency = 0.8
	highlight.OutlineColor = color
	highlight.OutlineTransparency = 0.25
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Parent = model
	local light = Instance.new("PointLight")
	light.Color = color
	light.Brightness = 1.2
	light.Range = 10
	light.Shadows = false
	light.Parent = anchor
	return model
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
	task.delay(state.def.fadeSeconds or 0.6, function()
		decoys[model] = nil
		local list = active[owner]
		if list and list[id] == model then
			list[id] = nil
		end
		model:Destroy()
		if list == nil or list[id] == nil then
			removeDevice(owner, id) -- unless a newer decoy is running
		end
	end)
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
	local model = buildHologram(character, root, placed, def)
	if model == nil then
		return false
	end
	local bornAt = now()
	local duration = def.duration or 8
	model:SetAttribute("OwnerId", player.UserId)
	model:SetAttribute("Team", team)
	model:SetAttribute("BornAt", bornAt)
	model:SetAttribute("EndsAt", bornAt + duration)
	model:SetAttribute("Hits", 0)
	local list = active[player] or {}
	active[player] = list
	clearActive(player, def.id)
	model.Parent = folder
	CollectionService:AddTag(model, Gadgets.DECOY_TAG)
	list[def.id] = model
	decoys[model] = { model = model, owner = player, def = def, hits = 0, lastHit = -math.huge, ending = false }
	attachDevice(player, character, def)
	task.delay(duration, function()
		dissipateDecoy(model) -- no-op when it already dissipated or was cleared
	end)
	return true
end

-- Shots that hit a decoy count toward dissipating it instead of reaching the environment.
local function decoyHit(instance: Instance): boolean
	local model = instance:FindFirstAncestorWhichIsA("Model")
	local state = if model and model:IsA("Model") then decoys[model] else nil
	if state == nil then
		return false
	end
	if state.ending then
		return true
	end
	local t = os.clock()
	if t - state.lastHit >= (state.def.hitDebounce or 0.06) then
		state.lastHit = t
		state.hits += 1
		state.model:SetAttribute("Hits", state.hits)
		if state.hits >= (state.def.hitsToDissipate or 2) then
			dissipateDecoy(state.model)
		end
	end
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
		elseif droneHit(result.Instance, damage) or decoyHit(result.Instance) then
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
	breakGhost(player)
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
	WeaponSystem.addWorldHandler(function(instance: Instance, _amount: number): boolean
		return decoyHit(instance)
	end)
	-- Firing or swinging ends the cloak. These run beside WeaponSystem's own handlers; a rejected
	-- shot still ends it, which only ever costs the sender.
	Net.event("WeaponFire").OnServerEvent:Connect(function(player: Player)
		breakGhost(player)
	end)
	Net.event("WeaponMelee").OnServerEvent:Connect(function(player: Player)
		breakGhost(player)
	end)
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
	for player, list in active do
		for _, model in list do
			model:Destroy()
		end
		active[player] = nil
	end
	table.clear(drones)
	table.clear(decoys)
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
			character:SetAttribute("GhostBroken", nil)
		end
	end
end

-- True while a character's ghost cloak runs (server time). For other systems that care.
function GadgetSystem.isCloaked(character: Model): boolean
	local untilAt = character:GetAttribute(Gadgets.GHOST_UNTIL)
	return typeof(untilAt) == "number" and untilAt > now()
end

return GadgetSystem
