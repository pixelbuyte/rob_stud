--!strict
-- [Bellvine] Monastery greenhouse encounter: TRAP AND RESCUE (docs/blackline/ENCOUNTERS.md).
--
-- Anchors (map builder, active arena): <Arena>.Encounters.Bellvine
--   BellvineRoot    plant base on the greenhouse floor (LookVector = facing)
--   GreenhouseZone  invisible box over the greenhouse interior
--   RescueWaypoint  greenhouse door, where the teammate ping points
-- No Encounters.Bellvine in the active arena: the encounter stays dormant.
--
-- Behaviour (server-authoritative; every timer, hit, hold, rescue and invite decision is here):
--   * Spawns a placeholder Bellvine (one Model, attribute VisualKit = "bellvine", tag "BellvinePlant")
--     in Workspace.CrosswireRuntime when a round starts on an arena with the anchors; removed on
--     PostMatch / Waiting / arena change.
--   * While combat is live and a living combatant is inside GreenhouseZone it alternates:
--       CHIME + SWEEP  bell rings (ChimeSeconds), then a low 360 degree arc (SweepRadius) that deals
--                      SweepDamage through WeaponSystem.hazardDamage; jumping or dashing out clears it;
--                      then the plant droops (Recover).
--       GRAB           lean back + two rings (GrabWindupSeconds), a root-shaped warning painted under
--                      the target (GrabWarnSeconds, about 1 s to move), then the roots close: the player
--                      nearest the footprint centre inside it is held. One held player at a time.
--   * Hold (HoldSeconds): character attribute BellvineHeld (WeaponSystem refuses fire / melee / reload),
--     HumanoidRootPart anchored on the server (no movement, no jump; the camera still turns), zero trap
--     damage, a root cage with two glowing knots (ProximityPrompt "Cut Roots", CutHoldSeconds; living
--     teammates only, re-checked here). First completed cut wins. Released on timeout, rescue, death,
--     downed, disconnect, leaving the match, round end and arena change. After any release the player
--     is immune to a new grab for ImmunitySeconds and the plant shows its stem (Exposed) for
--     ReleaseRecoverSeconds.
--   * Call for Help (remote BellvineHelp, held player only, HelpCooldown): every current teammate gets a
--     "Rescue at Greenhouse" waypoint (BellvineRescuePing) and the held player's client opens the Roblox
--     friend-invite prompt (BellvineInvite). A friend who joins while the trap is active is tracked; the
--     normal flow (HQ, FIND MATCH, team picker) assigns their team, and once deployed on the held
--     player's team while the same trap is still running they get the waypoint too. Full server, locked
--     round or a trap that ends first: nothing special, the countdown resolves normally.
--
-- [BellvineV2] aware + fiercer (tuning: src/shared/Encounters/BellvineConfig.luau; the folder attribute
-- Variant picks a variant, e.g. "volcanic" on Ashwater's Ash Greenhouse):
--   * Aware: every FocusTick the plant picks a focus (whoever shot it within ProvokeSeconds, else the
--     nearest living combatant in the zone) and replicates it as ObjectValue "Focus"; clients turn the
--     head and stems toward it. Empty -> occupied zone plays "Alert" (one ring, head snap).
--   * Shot reaction: a CanQuery hitbox round the trunk (Workspace.BellvineTargets, outside the runtime
--     folder) claimed through WeaponSystem.addWorldHandler: flinch (HitSeq), provoke (focus the shooter,
--     cut the idle pause), fury +1 (FuryShotCooldown), and while Exposed a stagger (+StaggerSeconds).
--   * Fury 0..FuryMax: rises while the zone stays occupied and when shot, decays when empty; shortens the
--     idle pause and raises the second-sweep and lunge chances.
--   * Second sweep: after a sweep, sometimes "Chime2" (one red ring) then a reverse arc (SweepDir -1).
--   * Lunge: "LungeWindup" paints a locked lane (LungeFrom, LungeTo, LungeWidth) toward the focus, then
--     "Lunge" whips down it (LungeDamage). Never aimed at, and never hits, anyone near the cage.
--   * Root eruption: someone who stays within StillRadius for StillSeconds gets a filling warning disc
--     (EruptAt, EruptRadius, EruptWarn, EruptSeq) then a burst (EruptDamage). Never under the held
--     player, a ForceField player, or near the cage; paused during grabs, Alert and Exposed.
--   Trap rules are unchanged: two rings + a root warning before any hold, 20 s hold, Call for Help,
--   Cut Roots 1.5 s, auto release, 3 s immunity, one held player at a time, cleanup on reset.
--
-- Replicated for clients (BellvineController):
--   plant Model attributes State, StateSeq, StateEndsAt, StateDuration, GrabAt, SweepRadius, GrabRadius,
--     HeldUserId, ReleaseSeq, ReleaseReason, ReleaseAt; [BellvineV2] Variant, SweepDir, LungeFrom, LungeTo,
--     LungeWidth, EruptAt, EruptRadius, EruptWarn, EruptSeq, HitSeq, Fury, FuryMax; ObjectValue Focus
--   Player attributes BellvineHeldUntil (server time, 0 / nil when free), BellvineImmuneUntil
--   Character attribute BellvineHeld
--   tags "BellvinePlant", "BellvineCage", "BellvineKnot" (knot attributes HeldTeam, HeldUserId)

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
local MatchSystem = require(script.Parent.MatchSystem)
local ReviveSystem = require(script.Parent.ReviveSystem)
local SessionSystem = require(script.Parent.SessionSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)

local BellvineConfig = require(Shared.Encounters.BellvineConfig)
local CreatureCommon = require(script.Parent.CreatureCommon)

-- Tuning of the current encounter (base until one spawns; replaced by spawnEncounter for its variant).
local B: BellvineConfig.Tuning = BellvineConfig.resolve(nil)

local BellvineSystem = {}

type Anchors = { root: BasePart, zone: BasePart, waypoint: BasePart?, variant: string? }

type Hold = {
	id: number,
	player: Player,
	character: Model,
	team: string,
	root: BasePart,
	wasAnchored: boolean,
	centre: Vector3,
	endsAt: number,
	cage: Model,
	knots: { BasePart },
	conns: { RBXScriptConnection },
	inviteOpen: boolean,
}

type Encounter = {
	token: number,
	arenaModel: Model?,
	anchors: Anchors,
	folder: Folder,
	plant: Model,
	hold: Hold?,
	recoverUntil: number,
	stateSeq: number,
	releaseSeq: number,
	dev: boolean,
	-- [BellvineV2]
	variant: string?,
	hitbox: BasePart?,
	focus: ObjectValue,
	fury: number,
	provoker: Model?,
	provokedUntil: number,
	provokeKick: boolean,
	lastFuryShot: number,
	staggerAdded: number,
	eruptReadyAt: number,
	eruptSeq: number,
	hitSeq: number,
	lastFlinch: number,
}

type Arrival = { holdId: number, name: string, joinedAt: number }

local enc: Encounter? = nil
local tokenSeq = 0
local holdSeq = 0
local immuneUntil: { [Player]: number } = {}
local helpAt: { [Player]: number } = {}
local arrivals: { [Player]: Arrival } = {}
local logLines: { string } = {}

local LIVE_PHASES = { PreMatch = true, Active = true, SuddenDeath = true }
local UP = Vector3.new(0, 1, 0)

local function now(): number
	return workspace:GetServerTimeNow()
end

local function logLine(text: string)
	local line = string.format("[%.1f] %s", now(), text)
	print("[Bellvine] " .. text)
	table.insert(logLines, line)
	while #logLines > 14 do
		table.remove(logLines, 1)
	end
end

local function notice(player: Player, kind: string, text: string)
	Net.event("FlowNotice"):FireClient(player, kind, text)
end

local function isLive(token: number): boolean
	local e = enc
	return e ~= nil and e.token == token
end

-- Waits up to `seconds` in short steps; false as soon as the encounter is gone or replaced.
local function waitFor(token: number, seconds: number): boolean
	local t = 0
	while t < seconds do
		if not isLive(token) then
			return false
		end
		t += task.wait(math.min(0.1, seconds - t + 0.01))
	end
	return isLive(token)
end

local function exposed(): boolean
	local e = enc
	return e ~= nil and e.recoverUntil > now()
end

local function rootOf(character: Model?): BasePart?
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function aliveHumanoid(character: Model?): Humanoid?
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid and humanoid.Health > 0 then
		return humanoid
	end
	return nil
end

local function insideBox(box: BasePart, point: Vector3): boolean
	local rel = box.CFrame:PointToObjectSpace(point)
	local half = box.Size / 2
	return math.abs(rel.X) <= half.X and math.abs(rel.Y) <= half.Y and math.abs(rel.Z) <= half.Z
end

local function floorUnder(point: Vector3): Vector3
	local hit = workspace:Raycast(point + Vector3.new(0, 1, 0), Vector3.new(0, -14, 0), MapSystem.geometryParams())
	return if hit then hit.Position else point - Vector3.new(0, 3, 0)
end

local function deployedHumans(): number
	local count = 0
	for _, p in Players:GetPlayers() do
		if TeamUtil.teamOf(p) ~= nil then
			count += 1
		end
	end
	return count
end

-- ===== anchors =====

local function findAnchors(): Anchors?
	local ok, arena = pcall(ArenaSystem.active)
	if not ok or arena == nil then
		return nil
	end
	local encounters = arena.model:FindFirstChild("Encounters")
	local folder = if encounters then encounters:FindFirstChild("Bellvine") else nil
	if folder == nil then
		return nil
	end
	local root = folder:FindFirstChild("BellvineRoot")
	local zone = folder:FindFirstChild("GreenhouseZone")
	local waypoint = folder:FindFirstChild("RescueWaypoint")
	if not (root and root:IsA("BasePart") and zone and zone:IsA("BasePart")) then
		warn("[Bellvine] Encounters.Bellvine is missing BellvineRoot or GreenhouseZone; encounter dormant")
		return nil
	end
	local variant = folder:GetAttribute("Variant") -- [BellvineV2]
	return {
		root = root,
		zone = zone,
		waypoint = if waypoint and waypoint:IsA("BasePart") then waypoint else nil,
		variant = if typeof(variant) == "string" then variant else nil,
	}
end

-- ===== placeholder plant (swappable: one Model, VisualKit = "bellvine") =====

local function part(parent: Instance, name: string, props: { [string]: any }): BasePart
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Parent = parent
	return p
end

-- A thin rod from a to b (local helper for trunk, stem, roots and cage bars).
local function rod(
	parent: Instance,
	name: string,
	a: Vector3,
	b: Vector3,
	thickness: number,
	color: Color3,
	material: Enum.Material
): BasePart
	local length = (b - a).Magnitude
	return part(parent, name, {
		Size = Vector3.new(thickness, thickness, math.max(length, 0.05)),
		CFrame = CFrame.lookAt((a + b) / 2, b),
		Color = color,
		Material = material,
	})
end

local function buildPlant(parent: Instance, base: CFrame): Model
	local model = Instance.new("Model")
	model.Name = "Bellvine"
	model:SetAttribute("VisualKit", B.VisualKit) -- [BellvineV2] "bellvine" / "bellvine_volcanic"

	local function at(x: number, y: number, z: number): Vector3
		return base:PointToWorldSpace(Vector3.new(x, y, z))
	end

	-- Gameplay collider: a plain anchored cylinder around the trunk (never shot-queried: runtime folder).
	local collider = part(model, "Collider", {
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(8, 2.6, 2.6),
		CFrame = base * CFrame.new(0, 4, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Transparency = 1,
		CanCollide = true,
	})
	model.PrimaryPart = collider

	-- Spreading roots at the base.
	for i = 0, 5 do
		local a = math.rad(i * 60 + 15)
		local tip = at(math.cos(a) * 3.6, 0.15, math.sin(a) * 3.6)
		rod(model, "Root", at(0, 0.9, 0), tip, 0.7, B.RootColor, B.RootMaterial)
	end
	-- Twisted trunk.
	local p0, p1, p2, p3 = at(0, 0.4, 0), at(0.5, 3.2, 0.3), at(-0.4, 6, -0.2), at(0.2, 8.6, 0.4)
	rod(model, "Trunk", p0, p1, 1.5, B.TrunkColor, Enum.Material.Wood)
	rod(model, "Trunk", p1, p2, 1.25, B.TrunkColor, Enum.Material.Wood)
	local top = rod(model, "Trunk", p2, p3, 1.0, B.TrunkColor, Enum.Material.Wood)
	if B.Embers then
		-- [BellvineV2] volcanic: scorched trunk drifting embers, and ember cracks up the trunk.
		local emitter = Instance.new("ParticleEmitter")
		emitter.Name = "Embers"
		emitter.Color = ColorSequence.new(B.ClapperColor, Color3.fromRGB(255, 60, 20))
		emitter.LightEmission = 1
		emitter.Size = NumberSequence.new(0.25, 0)
		emitter.Lifetime = NumberRange.new(1.2, 2.2)
		emitter.Rate = 10
		emitter.Speed = NumberRange.new(1.5, 3)
		emitter.SpreadAngle = Vector2.new(35, 35)
		emitter.Acceleration = Vector3.new(0, 2, 0)
		emitter.Parent = top
		rod(model, "EmberCrack", at(0.72, 0.6, 0.1), at(1.15, 3.2, 0.35), 0.22, B.ClapperColor, Enum.Material.Neon)
		rod(model, "EmberCrack", at(1.1, 3.2, 0.35), at(0.2, 6, -0.1), 0.2, B.ClapperColor, Enum.Material.Neon)
	end
	-- Curved neck toward the bell: the exposed weak point during recovery.
	local s1, s2 = at(0.1, 10, -1.2), at(0, 10.2, -2.8)
	rod(model, "Stem", p3, s1, 0.7, B.TrunkColor, Enum.Material.Wood)
	rod(model, "Stem", s1, s2, 0.6, B.TrunkColor, Enum.Material.Wood)
	-- Pale leaves along the trunk.
	for i = 1, 7 do
		local y = 1.8 + i * 1.05
		local side = if i % 2 == 0 then 1 else -1
		local a = math.rad(i * 77)
		local leafBase = at(math.cos(a) * 0.6, y, math.sin(a) * 0.6)
		part(model, "Leaf", {
			Size = Vector3.new(0.15, 1.1, 2.1),
			CFrame = CFrame.new(leafBase) * CFrame.Angles(0, a, math.rad(35 * side)) * CFrame.new(0, 0.2, -1),
			Color = B.LeafColor,
			Material = Enum.Material.SmoothPlastic,
		})
	end

	-- Bell head (its own Model so the client can lean / droop / ring it around HeadPivot).
	local head = Instance.new("Model")
	head.Name = "Head"
	local pivotCf = CFrame.new(s2) * (base - base.Position)
	local pivot = part(head, "HeadPivot", { Size = Vector3.new(0.2, 0.2, 0.2), CFrame = pivotCf, Transparency = 1 })
	head.PrimaryPart = pivot
	part(head, "BellCap", {
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(1.3, 1.3, 1.3),
		CFrame = pivotCf * CFrame.new(0, -0.5, 0),
		Color = B.BronzeColor,
		Material = Enum.Material.Metal,
	})
	part(head, "Bell", {
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(1.9, 2.2, 2.2),
		CFrame = pivotCf * CFrame.new(0, -1.5, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Color = B.BronzeColor,
		Material = Enum.Material.Metal,
	})
	part(head, "BellRim", {
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.35, 2.9, 2.9),
		CFrame = pivotCf * CFrame.new(0, -2.5, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Color = B.BronzeColor,
		Material = Enum.Material.Metal,
	})
	for i = 0, 2 do
		local a = math.rad(i * 120)
		local x, z = math.cos(a) * 0.6, math.sin(a) * 0.6
		rod(
			head,
			"ClapperCord",
			(pivotCf * CFrame.new(x, -2.2, z)).Position,
			(pivotCf * CFrame.new(x, -3.1, z)).Position,
			0.12,
			B.TrunkColor,
			Enum.Material.Wood
		)
		local clapper = part(head, "Clapper", {
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(0.55, 0.55, 0.55),
			CFrame = pivotCf * CFrame.new(x, -3.3, z),
			Color = B.ClapperColor,
			Material = Enum.Material.Neon,
		})
		if i == 0 then
			local light = Instance.new("PointLight")
			light.Color = B.ClapperColor
			light.Range = 10
			light.Brightness = 1.2
			light.Parent = clapper
		end
	end
	head.Parent = model

	-- Real mesh (ServerStorage.CrosswireCreatures.bellvine / bellvine_volcanic) when the kit exists: the
	-- placeholder trunk, roots, leaves and cracks go invisible; the bell Head stays (the client rings and
	-- droops it, and it is the weak point players aim at). Embers keep emitting from the hidden trunk.
	local imported = CreatureCommon.importVisual(B.VisualKit, base, model, nil)
	if imported then
		imported.Name = "Mesh"
		for _, d in model:GetChildren() do
			if d:IsA("BasePart") and d ~= collider then
				d.Transparency = 1
			end
		end
	end

	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic -- the client animates the whole thing
	model:SetAttribute("BaseCFrame", base) -- plant base on the floor (sweep centre, client blade frame)
	model:SetAttribute("SweepRadius", B.SweepRadius)
	model:SetAttribute("GrabRadius", B.GrabRadius)
	-- [BellvineV2]
	model:SetAttribute("LungeWidth", B.LungeWidth)
	model:SetAttribute("Fury", 0)
	model:SetAttribute("FuryMax", B.FuryMax)
	model:SetAttribute("SweepDir", 1)
	model:SetAttribute("HitSeq", 0)
	model:SetAttribute("EruptSeq", 0)
	local focus = Instance.new("ObjectValue")
	focus.Name = "Focus"
	focus.Parent = model
	model:SetAttribute("State", "Idle")
	model:SetAttribute("StateSeq", 0)
	model:SetAttribute("ReleaseSeq", 0)
	model.Parent = parent
	CollectionService:AddTag(model, "BellvinePlant")
	return model
end

local function setState(name: string, duration: number, extra: { [string]: any }?)
	local e = enc
	if e == nil then
		return
	end
	e.stateSeq += 1
	local plant = e.plant
	if extra then
		for k, v in extra do
			plant:SetAttribute(k, v)
		end
	end
	plant:SetAttribute("State", name)
	plant:SetAttribute("StateDuration", duration)
	plant:SetAttribute("StateEndsAt", now() + duration)
	plant:SetAttribute("StateSeq", e.stateSeq) -- written last: clients react to this one
end

-- ===== targets =====

local function livingCombatants(): { MapSystem.Combatant }
	local list = {}
	for _, c in MapSystem.combatants() do
		if aliveHumanoid(c.model) and rootOf(c.model) and not c.model:GetAttribute("Downed") then
			table.insert(list, c)
		end
	end
	return list
end

local function zoneOccupied(e: Encounter): boolean
	for _, c in livingCombatants() do
		local root = rootOf(c.model)
		if root and insideBox(e.anchors.zone, root.Position) then
			return true
		end
	end
	return false
end

-- A player Bellvine may grab: deployed, alive, standing, not shielded (spawn shield, HQ, dash phase), not
-- already held, not immune. `ignoreShield` is for the dev command only.
local function grabbable(player: Player, ignoreShield: boolean?): (boolean, string)
	local character = player.Character
	if TeamUtil.teamOf(player) == nil then
		return false, "not deployed"
	end
	if not (aliveHumanoid(character) and rootOf(character)) then
		return false, "not alive"
	end
	local c = character :: Model
	if c:GetAttribute("Downed") then
		return false, "downed"
	end
	if c:GetAttribute("BellvineHeld") then
		return false, "already held"
	end
	-- Seated (NIGHTSHIFT bike, the dragon's saddle): pinning the root would fight the vehicle.
	local seatedHumanoid = aliveHumanoid(c)
	if (seatedHumanoid and seatedHumanoid.SeatPart ~= nil) or c:GetAttribute("DragonRider") then
		return false, "seated"
	end
	if not ignoreShield and c:FindFirstChildOfClass("ForceField") then
		return false, "shielded (ForceField)"
	end
	if (immuneUntil[player] or 0) > now() then
		return false, string.format("immune for %.1fs", (immuneUntil[player] or 0) - now())
	end
	return true, "ok"
end

local function pickGrabTarget(e: Encounter): Player?
	local base = e.anchors.root.Position
	local best: Player? = nil
	local bestDist = math.huge
	for _, c in livingCombatants() do
		local player = c.player
		local root = rootOf(c.model)
		if player and root and insideBox(e.anchors.zone, root.Position) and grabbable(player) then
			local flat = Vector3.new(root.Position.X - base.X, 0, root.Position.Z - base.Z).Magnitude
			if flat <= B.GrabRange and flat < bestDist then
				best = player
				bestDist = flat
			end
		end
	end
	return best
end

-- ===== hold and release =====

local function clearPings()
	Net.event("BellvineRescuePing"):FireAllClients(false)
end

local release: (reason: string, byName: string?) -> ()

local function buildCage(
	parent: Instance,
	centre: Vector3,
	facing: Vector3,
	team: string,
	player: Player
): (Model, { BasePart })
	local cage = Instance.new("Model")
	cage.Name = "BellvineCage"
	cage:SetAttribute("VisualKit", B.CageVisualKit) -- [BellvineV2] "bellvine_roots" / "bellvine_roots_volcanic"
	local r = B.CageRadius
	local h = B.CageHeight
	for i = 1, B.CageBars do
		local a = (i / B.CageBars) * math.pi * 2
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		local foot = centre + dir * r
		local knee = centre + dir * (r * 0.95) + UP * (h * 0.55)
		local tip = centre + dir * (r * 0.2) + UP * h
		local lower = rod(cage, "Bar", foot, knee, 0.55, B.RootColor, B.RootMaterial)
		local upper = rod(cage, "Bar", knee, tip, 0.45, B.RootColor, B.RootMaterial)
		lower:SetAttribute("CageGrow", true)
		upper:SetAttribute("CageGrow", true)
	end
	part(cage, "RootRing", {
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.5, r * 2 + 1, r * 2 + 1),
		CFrame = CFrame.new(centre + UP * 0.25) * CFrame.Angles(0, 0, math.rad(90)),
		Color = B.RootColor,
		Material = Enum.Material.Wood,
	})

	local flat = Vector3.new(facing.X, 0, facing.Z)
	local forward = if flat.Magnitude > 0.01 then flat.Unit else Vector3.new(0, 0, -1)
	local right = forward:Cross(UP).Unit
	local knots: { BasePart } = {}
	for _, side in { 1, -1 } do
		local knot = part(cage, "RootKnot", {
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(1.4, 1.4, 1.4),
			CFrame = CFrame.new(centre + right * side * (r + B.KnotOffset) + UP * 2.6),
			Color = B.KnotColor,
			Material = Enum.Material.Neon,
		})
		knot:SetAttribute("HeldTeam", team)
		knot:SetAttribute("HeldUserId", player.UserId)
		local light = Instance.new("PointLight")
		light.Color = B.KnotColor
		light.Range = 8
		light.Brightness = 2
		light.Parent = knot
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "CutRootsPrompt"
		prompt.ActionText = "Cut Roots"
		prompt.ObjectText = player.DisplayName
		prompt.HoldDuration = B.CutHoldSeconds
		prompt.MaxActivationDistance = B.CutPromptDistance
		prompt.RequiresLineOfSight = false
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
		prompt.Parent = knot
		CollectionService:AddTag(knot, "BellvineKnot")
		table.insert(knots, knot)
	end
	cage.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	cage.Parent = parent
	CollectionService:AddTag(cage, "BellvineCage")
	return cage, knots
end

-- Validates and completes a rescue. `rescuerPlayer` is nil only for the dev command's teammate dummy.
local function tryRescue(rescuerPlayer: Player?, rescuerModel: Model?, knot: BasePart): (boolean, string)
	local e = enc
	local h = if e then e.hold else nil
	if e == nil or h == nil or knot.Parent ~= h.cage then
		return false, "no active trap on this knot"
	end
	local model: Model? = rescuerModel
	local team: string? = nil
	local name = "?"
	if rescuerPlayer then
		if rescuerPlayer == h.player then
			return false, "the held player can't cut their own roots"
		end
		model = rescuerPlayer.Character
		team = TeamUtil.teamOf(rescuerPlayer)
		name = rescuerPlayer.DisplayName
	elseif model then
		local attr = model:GetAttribute("CrosswireTeam")
		team = if typeof(attr) == "string" then attr else nil
		name = model.Name
	end
	if team ~= h.team then
		return false, name .. " is not a teammate"
	end
	local root = rootOf(model)
	if not (aliveHumanoid(model) and root) then
		return false, name .. " is not alive"
	end
	local m = model :: Model
	if m:GetAttribute("Downed") or m:GetAttribute("BellvineHeld") then
		return false, name .. " can't cut right now"
	end
	if ((root :: BasePart).Position - knot.Position).Magnitude > B.CutMaxDistance then
		return false, name .. " is too far from the knot"
	end
	if rescuerPlayer then
		notice(rescuerPlayer, "BellvineRescue", "You cut " .. h.player.DisplayName .. " free")
	end
	release("rescued", name)
	return true, name .. " cut the roots"
end

local function startHold(player: Player, floorPos: Vector3): boolean
	local e = enc
	if e == nil or e.hold ~= nil then
		return false
	end
	local character = player.Character
	local humanoid = aliveHumanoid(character)
	local root = rootOf(character)
	local team = TeamUtil.teamOf(player)
	if not (character and humanoid and root and team) then
		return false
	end
	holdSeq += 1
	local id = holdSeq
	local wasAnchored = root.Anchored
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	root.Anchored = true -- movement and jumping stop; the camera still turns (client)
	local centre = Vector3.new(root.Position.X, floorPos.Y, root.Position.Z)
	local facing = centre - e.anchors.root.Position
	local cage, knots = buildCage(e.folder, centre, facing, team, player)
	local endsAt = now() + B.HoldSeconds
	local h: Hold = {
		id = id,
		player = player,
		character = character,
		team = team,
		root = root,
		wasAnchored = wasAnchored,
		centre = centre,
		endsAt = endsAt,
		cage = cage,
		knots = knots,
		conns = {},
		inviteOpen = false,
	}
	e.hold = h
	character:SetAttribute("BellvineHeld", true)
	player:SetAttribute("BellvineHeldUntil", endsAt)
	e.plant:SetAttribute("HeldUserId", player.UserId)

	for _, knot in knots do
		local prompt = knot:FindFirstChildOfClass("ProximityPrompt")
		if prompt then
			-- The client owns the prompt's hold timer (an exploit can set HoldDuration to 0 locally), so
			-- the server times the hold itself from the begin / end events it receives.
			local holdBegan: { [Player]: number } = {}
			local holdEnded: { [Player]: number } = {}
			table.insert(
				h.conns,
				prompt.PromptButtonHoldBegan:Connect(function(rescuer: Player)
					holdBegan[rescuer] = os.clock()
					holdEnded[rescuer] = nil
				end)
			)
			table.insert(
				h.conns,
				prompt.PromptButtonHoldEnded:Connect(function(rescuer: Player)
					if holdBegan[rescuer] then
						holdEnded[rescuer] = os.clock()
					end
				end)
			)
			table.insert(
				h.conns,
				prompt.Triggered:Connect(function(rescuer: Player)
					local began = holdBegan[rescuer]
					local held = if began then (holdEnded[rescuer] or os.clock()) - began else 0
					holdBegan[rescuer] = nil
					holdEnded[rescuer] = nil
					if held < B.CutHoldSeconds - 0.25 then
						logLine(string.format("Cut Roots refused: %s held only %.2fs", rescuer.Name, held))
						return
					end
					local ok, why = tryRescue(rescuer, nil, knot)
					if not ok then
						logLine("Cut Roots refused: " .. why)
					end
				end)
			)
		end
	end
	-- Keep the hold airtight against every other path: a team change (or being sent to HQ) frees the
	-- player, and anything that unanchors or moves the root (grapple fallback, a dash that began before
	-- the grab, a gadget) is undone the same frame.
	local pinPos = root.Position
	table.insert(
		h.conns,
		RunService.Heartbeat:Connect(function()
			if TeamUtil.teamOf(player) ~= team then
				release("team changed")
				return
			end
			if root.Parent == nil then
				return
			end
			if not root.Anchored then
				root.Anchored = true
			end
			if (root.Position - pinPos).Magnitude > 0.5 then
				root.CFrame = CFrame.new(pinPos) * root.CFrame.Rotation
			end
		end)
	)
	table.insert(
		h.conns,
		humanoid.Died:Connect(function()
			release("died")
		end)
	)
	table.insert(
		h.conns,
		player.CharacterRemoving:Connect(function()
			release("died")
		end)
	)

	setState("Holding", B.HoldSeconds)
	notice(player, "BellvineTrapped", "Bellvine caught you! Call for help or wait it out.")
	logLine(string.format("held %s (team %s) for %ds", player.Name, team, B.HoldSeconds))
	task.delay(B.HoldSeconds, function()
		local cur = enc
		if cur and cur.hold and cur.hold.id == id then
			release("timeout")
		end
	end)
	return true
end

release = function(reason: string, byName: string?)
	local e = enc
	local h = if e then e.hold else nil
	if e == nil or h == nil then
		return
	end
	e.hold = nil
	for _, c in h.conns do
		c:Disconnect()
	end
	local player = h.player
	if h.character.Parent and h.root.Parent then
		h.root.Anchored = h.wasAnchored
		if not h.wasAnchored and player.Parent == Players then
			-- Hand physics straight back to the player's client so movement resumes without a stall.
			pcall(function()
				h.root:SetNetworkOwner(player)
			end)
		end
	end
	h.character:SetAttribute("BellvineHeld", nil)
	player:SetAttribute("BellvineHeldUntil", nil)
	e.plant:SetAttribute("HeldUserId", nil)
	e.releaseSeq += 1
	e.plant:SetAttribute("ReleaseReason", reason)
	e.plant:SetAttribute("ReleaseAt", h.centre)
	e.plant:SetAttribute("ReleaseSeq", e.releaseSeq)
	h.cage:Destroy()
	local immune = now() + B.ImmunitySeconds
	immuneUntil[player] = immune
	if player.Parent == Players then
		player:SetAttribute("BellvineImmuneUntil", immune)
	end
	clearPings()
	for p, rec in arrivals do
		if rec.holdId == h.id then
			logLine(
				string.format(
					"trap on %s ended (%s) before invited %s arrived; countdown resolved normally",
					player.Name,
					reason,
					p.Name
				)
			)
		end
	end
	logLine(string.format("released %s: %s%s", player.Name, reason, if byName then " by " .. byName else ""))
	if player.Parent == Players then
		if reason == "rescued" then
			notice(player, "BellvineFreed", (byName or "A teammate") .. " cut you free")
		elseif reason == "timeout" then
			notice(player, "BellvineFreed", "The roots let go")
		end
	end
	if reason ~= "reset" then
		e.recoverUntil = now() + B.ReleaseRecoverSeconds
		e.staggerAdded = 0 -- [BellvineV2] new exposed window
		setState("Exposed", B.ReleaseRecoverSeconds)
	end
end

-- ===== attacks =====

-- [BellvineV2] near the cage: rescuers kneeling at a knot are never lunged at or erupted under.
local function inRescueZone(e: Encounter, pos: Vector3): boolean
	local h = e.hold
	if h == nil then
		return false
	end
	local flat = Vector3.new(pos.X - h.centre.X, 0, pos.Z - h.centre.Z).Magnitude
	return flat <= B.CageRadius + B.KnotOffset + 3
end

-- [BellvineV2] fury scaling.
local function furyOf(e: Encounter): number
	return math.clamp(e.fury, 0, B.FuryMax)
end

local function setFury(e: Encounter, level: number)
	local v = math.clamp(math.floor(level), 0, B.FuryMax)
	if v ~= e.fury then
		e.fury = v
		e.plant:SetAttribute("Fury", v)
	end
end

-- One arc. `dir` 1 = the classic clockwise sweep from the facing, -1 = the reverse second sweep.
-- Returns false when the encounter ended or went exposed mid-arc.
local function sweepArc(token: number, dir: number): boolean
	local e = enc :: Encounter
	local base = e.anchors.root.CFrame
	setState("Sweep", B.SweepSeconds, { SweepDir = dir })
	local hit: { [Model]: boolean } = {}
	local elapsed = 0
	local prevP = 0
	while elapsed < B.SweepSeconds do
		elapsed += task.wait(B.SweepTick)
		if not isLive(token) or exposed() then
			return false
		end
		local p = math.min(360, 360 * elapsed / B.SweepSeconds) -- degrees swept so far
		local held = if e.hold then e.hold.character else nil
		for _, c in livingCombatants() do
			local root = rootOf(c.model)
			if root and not hit[c.model] and c.model ~= held then
				local rel = base:PointToObjectSpace(root.Position)
				local flat = math.sqrt(rel.X * rel.X + rel.Z * rel.Z)
				if flat <= B.SweepRadius and rel.Y <= B.SweepHitHeight and rel.Y > -3 then
					-- Angle from the plant's facing, same convention as the client blade.
					local theta = math.deg(math.atan2(-rel.X, -rel.Z)) % 360
					local swept = if dir >= 0
						then theta >= prevP and theta <= p
						else theta >= 360 - p and theta <= 360 - prevP
					if swept then
						hit[c.model] = true
						WeaponSystem.hazardDamage(c.model, B.SweepDamage, B.DamageSourceId, base.Position + UP * 1.5)
					end
				end
			end
		end
		prevP = p
	end
	return true
end

-- Chime + sweep; sometimes a red single ring and a reverse second sweep right after (DoubleSweepChance).
-- `forceDouble`: dev only.
local function doSweep(token: number, forceDouble: boolean?)
	local e = enc :: Encounter
	setState("Chime", B.ChimeSeconds)
	if not waitFor(token, B.ChimeSeconds) or exposed() then
		return
	end
	if not sweepArc(token, 1) then
		return
	end
	local double = forceDouble or math.random() < B.DoubleSweepChance + B.FuryChanceBonus * furyOf(e)
	if double then
		setState("Chime2", B.ReverseChimeSeconds)
		if not waitFor(token, B.ReverseChimeSeconds) or exposed() then
			return
		end
		if not sweepArc(token, -1) then
			return
		end
	end
	setState("Recover", B.SweepRecoverSeconds)
	waitFor(token, B.SweepRecoverSeconds)
end

-- [BellvineV2] lunge target: the focus when it is a living combatant inside the zone, within LungeRange,
-- not held and not near the cage.
local function lungeTarget(e: Encounter): Model?
	local model = e.focus.Value
	if model == nil or not model:IsA("Model") then
		return nil
	end
	local m = model :: Model
	local root = rootOf(m)
	if root == nil or aliveHumanoid(m) == nil or m:GetAttribute("Downed") or m:GetAttribute("BellvineHeld") then
		return nil
	end
	if not insideBox(e.anchors.zone, root.Position) or inRescueZone(e, root.Position) then
		return nil
	end
	local base = e.anchors.root.Position
	local flat = Vector3.new(root.Position.X - base.X, 0, root.Position.Z - base.Z).Magnitude
	if flat > B.LungeRange or flat < 2 then
		return nil
	end
	return m
end

-- [BellvineV2] lunge: lock a lane toward `target`, paint it (LungeWindup), then whip down it (Lunge).
local function doLunge(token: number, target: Model): string
	local e = enc :: Encounter
	local root = rootOf(target)
	if root == nil then
		return "no target"
	end
	local base = e.anchors.root.Position
	local flat = Vector3.new(root.Position.X - base.X, 0, root.Position.Z - base.Z)
	if flat.Magnitude < 0.5 then
		return "target on the plant"
	end
	local dir = flat.Unit
	local from = Vector3.new(base.X, base.Y, base.Z)
	local to = from + dir * B.LungeRange
	setState("LungeWindup", B.LungeWindupSeconds, { LungeFrom = from, LungeTo = to, LungeWidth = B.LungeWidth })
	if not waitFor(token, B.LungeWindupSeconds) or exposed() then
		return "lunge aborted"
	end
	setState("Lunge", B.LungeStrikeSeconds, { LungeFrom = from, LungeTo = to })
	local hit: { [Model]: boolean } = {}
	local elapsed = 0
	local caught = 0
	while elapsed < B.LungeStrikeSeconds do
		elapsed += task.wait(0.03)
		if not isLive(token) then
			return "lunge aborted"
		end
		local reach = B.LungeRange * math.clamp(elapsed / B.LungeStrikeSeconds, 0, 1)
		local held = if e.hold then e.hold.character else nil
		for _, c in livingCombatants() do
			local r = rootOf(c.model)
			if r and not hit[c.model] and c.model ~= held and not inRescueZone(e, r.Position) then
				local rel = r.Position - from
				local along = rel:Dot(dir)
				local side = math.abs(rel.X * dir.Z - rel.Z * dir.X)
				if
					along >= 0
					and along <= reach
					and side <= B.LungeWidth / 2 + 1
					and rel.Y <= B.LungeHitHeight
					and rel.Y > -3
				then
					hit[c.model] = true
					caught += 1
					WeaponSystem.hazardDamage(c.model, B.LungeDamage, B.DamageSourceId, from + UP * 2)
				end
			end
		end
	end
	setState("Recover", B.LungeRecoverSeconds)
	waitFor(token, B.LungeRecoverSeconds)
	return string.format("lunge hit %d", caught)
end

-- [BellvineV2] root eruption at `floorPos`: warning disc for EruptWarnSeconds, then a burst.
local function erupt(token: number, floorPos: Vector3)
	local e = enc :: Encounter
	e.eruptSeq += 1
	e.eruptReadyAt = now() + B.EruptWarnSeconds + B.EruptCooldown
	e.plant:SetAttribute("EruptAt", floorPos)
	e.plant:SetAttribute("EruptRadius", B.EruptRadius)
	e.plant:SetAttribute("EruptWarn", B.EruptWarnSeconds)
	e.plant:SetAttribute("EruptSeq", e.eruptSeq) -- written last: clients react to this one
	task.spawn(function()
		if not waitFor(token, B.EruptWarnSeconds) or not State.isCombatLive() then
			return
		end
		local cur = enc :: Encounter
		local held = if cur.hold then cur.hold.character else nil
		for _, c in livingCombatants() do
			local r = rootOf(c.model)
			if r and c.model ~= held and not inRescueZone(cur, r.Position) then
				local flat = Vector3.new(r.Position.X - floorPos.X, 0, r.Position.Z - floorPos.Z).Magnitude
				local dy = r.Position.Y - floorPos.Y
				if flat <= B.EruptRadius and dy >= -1 and dy <= B.EruptMaxHeight then
					WeaponSystem.hazardDamage(c.model, B.EruptDamage, B.DamageSourceId, floorPos + UP)
				end
			end
		end
	end)
end

local ERUPT_BLOCKED_STATES = { GrabWindup = true, GrabWarn = true, GrabClose = true, Exposed = true, Alert = true }

-- [BellvineV2] awareness + fury + eruption watcher (one thread per encounter).
local function watchLoop(token: number)
	local still: { [Model]: { pos: Vector3, since: number } } = {}
	local occupiedFor = 0
	local emptyFor = 0
	local last = os.clock()
	while isLive(token) do
		local e = enc :: Encounter
		local t = now()
		local dt = os.clock() - last
		last = os.clock()
		local live = B.Enabled and State.isCombatLive()
		local held = if e.hold then e.hold.character else nil
		-- who is in the zone
		local inside: { { model: Model, pos: Vector3 } } = {}
		for _, c in livingCombatants() do
			local r = rootOf(c.model)
			if r and insideBox(e.anchors.zone, r.Position) then
				table.insert(inside, { model = c.model, pos = r.Position })
			end
		end
		-- focus: the provoker while provoked, else the nearest (not the held player when anyone else is there)
		local focus: Model? = nil
		local provoker = e.provoker
		if provoker and e.provokedUntil > t then
			for _, c in inside do
				if c.model == provoker then
					focus = provoker
				end
			end
		end
		if focus == nil then
			local base = e.anchors.root.Position
			local bestDist = math.huge
			for _, c in inside do
				local d = Vector3.new(c.pos.X - base.X, 0, c.pos.Z - base.Z).Magnitude
					+ (if c.model == held then 1000 else 0)
				if d < bestDist then
					bestDist = d
					focus = c.model
				end
			end
		end
		if e.focus.Value ~= focus then
			e.focus.Value = focus
		end
		-- fury
		if live and #inside > 0 then
			emptyFor = 0
			occupiedFor += dt
			if occupiedFor >= B.FuryPerOccupiedSeconds then
				occupiedFor = 0
				setFury(e, e.fury + 1)
			end
		else
			occupiedFor = 0
			emptyFor += dt
			if emptyFor >= B.FuryDecaySeconds then
				emptyFor = 0
				setFury(e, e.fury - 1)
			end
		end
		-- eruption under whoever stands still
		local state = e.plant:GetAttribute("State")
		local canErupt = live
			and B.EruptEnabled
			and not exposed()
			and not ERUPT_BLOCKED_STATES[state :: string]
			and t >= e.eruptReadyAt
		local seen: { [Model]: boolean } = {}
		for _, c in inside do
			seen[c.model] = true
			local skip = c.model == held or c.model:FindFirstChildOfClass("ForceField") ~= nil or inRescueZone(e, c.pos)
			local rec = still[c.model]
			if skip then
				still[c.model] = nil
			elseif rec == nil or Vector3.new(c.pos.X - rec.pos.X, 0, c.pos.Z - rec.pos.Z).Magnitude > B.StillRadius then
				still[c.model] = { pos = c.pos, since = t }
			elseif canErupt and t - rec.since >= B.StillSeconds then
				still[c.model] = nil
				canErupt = false
				erupt(token, floorUnder(c.pos))
			end
		end
		for model in still do
			if not seen[model] then
				still[model] = nil
			end
		end
		task.wait(B.FocusTick)
	end
end

-- [BellvineV2] a shot on the trunk hitbox. `shooter` nil = a bot (flinch only).
local shotAt: { [Player]: number } = {}
local function onShot(e: Encounter, shooter: Player?)
	local t = now()
	if shooter then
		if t - (shotAt[shooter] or -math.huge) < B.ShotRateLimit then
			return
		end
		shotAt[shooter] = t
	end
	if t - e.lastFlinch >= B.FlinchMinGap then
		e.lastFlinch = t
		e.hitSeq += 1
		e.plant:SetAttribute("HitSeq", e.hitSeq)
	end
	if shooter == nil then
		return
	end
	local character = shooter.Character
	if character and aliveHumanoid(character) and TeamUtil.teamOf(shooter) ~= nil then
		e.provoker = character
		e.provokedUntil = t + B.ProvokeSeconds
		e.provokeKick = true
	end
	if t - e.lastFuryShot >= B.FuryShotCooldown then
		e.lastFuryShot = t
		setFury(e, e.fury + 1)
	end
	if exposed() and e.staggerAdded < B.StaggerMaxPerWindow then
		local add = math.min(B.StaggerSeconds, B.StaggerMaxPerWindow - e.staggerAdded)
		e.staggerAdded += add
		e.recoverUntil += add
		setState("Exposed", e.recoverUntil - t)
	end
end

-- [BellvineV2] idle pause, scaled by fury and cut short (ProvokeIdleCut) when the plant is shot.
local function idlePause(token: number, seconds: number): boolean
	local e = enc :: Encounter
	local total = seconds * (1 - B.FuryIdleScale * furyOf(e))
	local t = 0
	while t < total do
		if not isLive(token) then
			return false
		end
		local cur = enc :: Encounter
		if cur.provokeKick and t >= B.ProvokeIdleCut then
			cur.provokeKick = false
			break
		end
		t += task.wait(0.1)
	end
	return isLive(token)
end

-- `instant`: dev only, skips the windup and warning and holds the target where they stand.
local function doGrab(token: number, target: Player, forced: boolean, instant: boolean?): string
	local e = enc :: Encounter
	if instant then
		local root = rootOf(target.Character)
		if root == nil then
			return "no character"
		end
		if startHold(target, floorUnder(root.Position)) then
			return "held " .. target.Name
		end
		return "hold refused"
	end
	setState("GrabWindup", B.GrabWindupSeconds)
	if not waitFor(token, B.GrabWindupSeconds) or exposed() or e.hold ~= nil then
		return "grab aborted"
	end
	local root = rootOf(target.Character)
	local ok = grabbable(target, forced)
	if root == nil or not ok then
		setState("Idle", 0)
		return "target lost"
	end
	local footprint = floorUnder(root.Position)
	setState("GrabWarn", B.GrabWarnSeconds, { GrabAt = footprint })
	if not waitFor(token, B.GrabWarnSeconds) or exposed() or e.hold ~= nil then
		return "grab aborted"
	end
	setState("GrabClose", 0.35, { GrabAt = footprint })
	-- Anyone still inside the footprint can be caught; the one nearest its centre is held.
	local best: Player? = nil
	local bestDist = math.huge
	for _, p in Players:GetPlayers() do
		local r = rootOf(p.Character)
		if r and grabbable(p, forced and p == target) then
			local flat = Vector3.new(r.Position.X - footprint.X, 0, r.Position.Z - footprint.Z).Magnitude
			if flat <= B.GrabRadius and math.abs(r.Position.Y - footprint.Y) <= B.GrabMaxHeight and flat < bestDist then
				best = p
				bestDist = flat
			end
		end
	end
	if best and startHold(best, footprint) then
		return "caught " .. best.Name
	end
	setState("Recover", B.GrabMissRecoverSeconds)
	waitFor(token, B.GrabMissRecoverSeconds)
	return "roots closed on nothing"
end

local function runLoop(token: number)
	local wasEmpty = true
	while isLive(token) do
		local e = enc :: Encounter
		if not exposed() and e.plant:GetAttribute("State") == "Exposed" then
			setState(if e.hold then "Holding" else "Idle", 0) -- recovery over: the stem hides again
		end
		if not (B.Enabled and State.isCombatLive()) then
			wasEmpty = true
			task.wait(0.5)
		elseif exposed() then
			task.wait(0.1)
		elseif not zoneOccupied(e) then
			if not wasEmpty and e.plant:GetAttribute("State") ~= "Idle" and e.hold == nil then
				setState("Idle", 0)
			end
			wasEmpty = true
			task.wait(0.4)
		elseif wasEmpty then
			wasEmpty = false
			-- [BellvineV2] Alert: one ring and a head snap toward whoever walked in, then the first attack.
			if e.hold == nil then
				setState("Alert", B.AlertSeconds)
			end
			if waitFor(token, math.min(B.AlertSeconds, B.FirstAttackDelay)) and e.hold == nil and not exposed() then
				setState("Idle", 0)
			end
			waitFor(token, math.max(0, B.FirstAttackDelay - B.AlertSeconds))
		else
			local target = if e.hold == nil then pickGrabTarget(e) else nil
			-- [BellvineV2] lunge at the focus: likely when it hangs outside the sweep, sometimes inside it.
			local lunge = lungeTarget(e)
			local lungeChance = 0
			if lunge then
				local lr = rootOf(lunge)
				local base = e.anchors.root.Position
				local flat = if lr then Vector3.new(lr.Position.X - base.X, 0, lr.Position.Z - base.Z).Magnitude else 0
				lungeChance = (if flat > B.SweepRadius then B.LungeOutsideChance else B.LungeChance)
					+ B.FuryChanceBonus * furyOf(e)
			end
			if target and math.random() < B.GrabChance then
				doGrab(token, target, false)
			elseif lunge and math.random() < lungeChance then
				doLunge(token, lunge)
			else
				doSweep(token)
			end
			if isLive(token) and not exposed() then
				setState(if e.hold then "Holding" else "Idle", 0)
			end
			idlePause(token, if e.hold then B.HoldingIdleSeconds else B.IdleSeconds)
		end
	end
end

-- ===== lifecycle =====

local function clear(reason: string)
	local e = enc
	if e == nil then
		return
	end
	release("reset")
	enc = nil
	e.folder:Destroy()
	if e.hitbox then
		e.hitbox:Destroy() -- [BellvineV2]
	end
	table.clear(shotAt)
	clearPings()
	logLine("encounter cleared (" .. reason .. ")")
end

-- [BellvineV2] shootable trunk volume. Lives outside MapSystem.runtime (shots never query the runtime folder).
local function targetsFolder(): Folder
	local f = workspace:FindFirstChild("BellvineTargets")
	if f and f:IsA("Folder") then
		return f
	end
	local created = Instance.new("Folder")
	created.Name = "BellvineTargets"
	created.Parent = workspace
	return created
end

local function buildHitbox(base: CFrame): BasePart
	local p = Instance.new("Part")
	p.Name = "BellvineHitbox"
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = true
	p.CastShadow = false
	p.Transparency = 1
	p.Size = B.HitboxSize
	p.CFrame = base * CFrame.new(0, B.HitboxSize.Y / 2, 0)
	p.Parent = targetsFolder()
	return p
end

local variantOverride: string? = nil -- dev: /cwbellvine variant <name|base>

local function spawnEncounter(anchors: Anchors, arenaModel: Model?, dev: boolean, extra: Instance?)
	tokenSeq += 1
	local variant = variantOverride or anchors.variant
	if variant == "base" then
		variant = nil
	end
	B = BellvineConfig.resolve(variant) -- [BellvineV2] the whole encounter uses its variant's tuning
	local folder = Instance.new("Folder")
	folder.Name = "BellvineEncounter"
	if extra then
		extra.Parent = folder
	end
	local plant = buildPlant(folder, anchors.root.CFrame)
	plant:SetAttribute("Variant", variant or "base")
	local focus = plant:FindFirstChild("Focus") :: ObjectValue
	folder.Parent = MapSystem.runtime
	enc = {
		token = tokenSeq,
		arenaModel = arenaModel,
		anchors = anchors,
		folder = folder,
		plant = plant,
		hold = nil,
		recoverUntil = 0,
		stateSeq = 0,
		releaseSeq = 0,
		dev = dev,
		variant = variant,
		hitbox = buildHitbox(anchors.root.CFrame),
		focus = focus,
		fury = 0,
		provoker = nil,
		provokedUntil = 0,
		provokeKick = false,
		lastFuryShot = -math.huge,
		staggerAdded = 0,
		eruptReadyAt = 0,
		eruptSeq = 0,
		hitSeq = 0,
		lastFlinch = -math.huge,
	}
	local token = tokenSeq
	task.spawn(runLoop, token)
	task.spawn(watchLoop, token)
	logLine(
		"encounter spawned"
			.. (if variant then " [" .. variant .. "]" else "")
			.. (if dev then " (dev, in front of the player)" else "")
	)
end

local function refresh()
	local phase = State.get("Phase")
	if not LIVE_PHASES[phase] then
		clear("round over")
		return
	end
	local ok, arena = pcall(ArenaSystem.active)
	local model = if ok and arena then arena.model else nil
	local e = enc
	if e and e.arenaModel == model then
		return
	end
	clear("arena changed")
	local anchors = findAnchors()
	if anchors then
		spawnEncounter(anchors, model, false, nil)
	end
end

-- ===== Call for Help and invites =====

local function onHelp(player: Player)
	local e = enc
	local h = if e then e.hold else nil
	if e == nil or h == nil or h.player ~= player then
		return
	end
	local t = now()
	if t - (helpAt[player] or -math.huge) < B.HelpCooldown then
		return
	end
	helpAt[player] = t
	local waypoint = if e.anchors.waypoint then e.anchors.waypoint.Position else e.anchors.root.Position
	local count = 0
	for _, p in Players:GetPlayers() do
		if p ~= player and TeamUtil.teamOf(p) == h.team then
			count += 1
			Net.event("BellvineRescuePing"):FireClient(p, true, waypoint, player.DisplayName, h.endsAt)
			notice(p, "BellvineRescue", "Rescue at Greenhouse: " .. player.DisplayName .. " is trapped")
		end
	end
	h.inviteOpen = true
	Net.event("BellvineInvite"):FireClient(player, B.InviteMessage)
	notice(player, "BellvineHelp", string.format("Pinged %d teammate%s", count, if count == 1 then "" else "s"))
	logLine(string.format("%s called for help: pinged %d teammate(s), invite prompt opened", player.Name, count))
end

-- Decides what an invited friend's arrival does. `team` / `alive` are their state when they deploy.
local function evaluateArrival(rec: Arrival, team: string?, alive: boolean): (boolean, string)
	local e = enc
	local h = if e then e.hold else nil
	if h == nil or h.id ~= rec.holdId then
		return false, rec.name .. " arrived too late: the trap already ended (countdown resolved normally)"
	end
	if team ~= h.team then
		return false,
			rec.name .. " was assigned to " .. tostring(team) .. " by the team rules: not eligible to help, no waypoint"
	end
	if not alive then
		return false, rec.name .. " is not alive yet: no waypoint"
	end
	return true, string.format("%s arrived in time on %s: waypoint sent (%.1fs left)", rec.name, team, h.endsAt - now())
end

local function onPlayerAdded(player: Player)
	local e = enc
	local h = if e then e.hold else nil
	if h == nil or not h.inviteOpen then
		return
	end
	local trapped = h.player
	local invited = false
	local okJoin, joinData = pcall(function()
		return (player :: any):GetJoinData()
	end)
	if okJoin and typeof(joinData) == "table" then
		if joinData.ReferredByPlayerId == trapped.UserId or joinData.LaunchData == "bellvine:" .. trapped.UserId then
			invited = true
		end
	end
	if not invited then
		local okFriend, isFriend = pcall(player.IsFriendsWith, player, trapped.UserId)
		invited = okFriend and isFriend == true
	end
	if not invited then
		return
	end
	if not MatchSystem.joinable() or deployedHumans() >= Config.Match.MaxPlayers then
		logLine(
			player.Name
				.. " (invited by "
				.. trapped.Name
				.. ") joined, but the round is locked or full: no waypoint, countdown resolves normally"
		)
		return
	end
	arrivals[player] = { holdId = h.id, name = player.Name, joinedAt = now() }
	logLine(
		string.format(
			"%s (invited by %s) joined with %.1fs left; tracking arrival",
			player.Name,
			trapped.Name,
			h.endsAt - now()
		)
	)
end

-- `final`: decide now even if they have not spawned at the team spawn yet (fallback after deploy).
local function onDeployed(player: Player, final: boolean?)
	local rec = arrivals[player]
	if rec == nil then
		return
	end
	-- FlowChanged(InMatch) fires before MatchSystem.addPlayer respawns them at the team spawn, so the
	-- character may still be the HQ / briefing one. While the same trap runs, keep the record and decide
	-- on TeamSystem.CharacterSpawned instead of consuming it as "not alive".
	local character = player.Character
	local alive = aliveHumanoid(character) ~= nil and (character :: Model):FindFirstChild("HQShield") == nil
	local cur = enc
	local curHold = if cur then cur.hold else nil
	if not alive and not final and curHold and curHold.id == rec.holdId then
		return
	end
	arrivals[player] = nil
	local eligible, why = evaluateArrival(rec, TeamUtil.teamOf(player), alive)
	logLine(why)
	if eligible then
		local e = enc :: Encounter
		local h = e.hold :: Hold
		local waypoint = if e.anchors.waypoint then e.anchors.waypoint.Position else e.anchors.root.Position
		Net.event("BellvineRescuePing"):FireClient(player, true, waypoint, h.player.DisplayName, h.endsAt)
		notice(player, "BellvineRescue", "Rescue at Greenhouse: " .. h.player.DisplayName .. " is trapped")
	end
end

-- ===== dev (Studio only, through DevCommands /cwbellvine) =====

local function describe(): string
	local e = enc
	local parts: { string } = {}
	if e == nil then
		table.insert(parts, "dormant (no Encounters.Bellvine in the active arena, or no live round)")
	else
		local h = e.hold
		table.insert(
			parts,
			string.format(
				"state=%s exposed=%s dev=%s variant=%s fury=%d/%d focus=%s",
				tostring(e.plant:GetAttribute("State")),
				tostring(exposed()),
				tostring(e.dev),
				tostring(e.variant or "base"),
				e.fury,
				B.FuryMax,
				if e.focus.Value then e.focus.Value.Name else "-"
			)
		)
		if h then
			table.insert(
				parts,
				string.format(
					"holding %s (%s) %.1fs left inviteOpen=%s",
					h.player.Name,
					h.team,
					h.endsAt - now(),
					tostring(h.inviteOpen)
				)
			)
		else
			table.insert(parts, "holding nobody")
		end
	end
	for p, t in immuneUntil do
		if t > now() then
			table.insert(parts, string.format("%s immune %.1fs", p.Name, t - now()))
		end
	end
	table.insert(parts, "log:\n  " .. table.concat(logLines, "\n  "))
	return table.concat(parts, " | ")
end

local function makeTeammateDummy(team: string, name: string, at: Vector3): Model
	local description = Instance.new("HumanoidDescription")
	local dummy = Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	dummy.Name = name
	dummy:SetAttribute("CrosswireTeam", team)
	local humanoid = dummy:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayName = name
	end
	dummy:PivotTo(CFrame.new(at + Vector3.new(0, 3, 0)))
	dummy.Parent = MapSystem.dummies
	local root = rootOf(dummy)
	if root then
		pcall(function()
			root:SetNetworkOwner(nil)
		end)
	end
	return dummy
end

-- A teammate dummy walks to the nearest knot, holds Cut Roots for CutHoldSeconds, then goes through the
-- same server validation as a player's prompt.
local function devRescue(): string
	local e = enc
	local h = if e then e.hold else nil
	if e == nil or h == nil then
		return "Nobody is held (try /cwbellvine grab now)"
	end
	local holdId = h.id
	local startAt = if e.anchors.waypoint then e.anchors.waypoint.Position else h.centre + Vector3.new(14, 0, 0)
	task.spawn(function()
		local dummy = makeTeammateDummy(h.team, "RescueBuddy", startAt)
		local humanoid = dummy:FindFirstChildOfClass("Humanoid")
		local knot = h.knots[1]
		local root = rootOf(dummy)
		if humanoid and root then
			local bestDist = math.huge
			for _, k in h.knots do
				local d = (k.Position - root.Position).Magnitude
				if d < bestDist then
					knot = k
					bestDist = d
				end
			end
			humanoid.WalkSpeed = 18
			local t = 0
			while t < 10 and (root.Position - knot.Position).Magnitude > 4 do
				humanoid:MoveTo(knot.Position)
				t += task.wait(0.25)
				local cur = enc
				if not (cur and cur.hold and cur.hold.id == holdId) then
					logLine("dev rescue: trap ended before RescueBuddy reached the knot")
					dummy:Destroy()
					return
				end
			end
			if (root.Position - knot.Position).Magnitude > 4 then
				dummy:PivotTo(CFrame.new(knot.Position + (knot.Position - h.centre).Unit * 1.5))
			end
			logLine("dev rescue: RescueBuddy holding Cut Roots")
			local held = 0
			while held < B.CutHoldSeconds do
				held += task.wait(0.1)
				local cur = enc
				if not (cur and cur.hold and cur.hold.id == holdId) or knot.Parent == nil then
					logLine("dev rescue: trap ended during the cut")
					dummy:Destroy()
					return
				end
			end
			local ok, why = tryRescue(nil, dummy, knot)
			logLine("dev rescue: " .. (if ok then "" else "refused: ") .. why)
		end
		task.delay(4, function()
			dummy:Destroy()
		end)
	end)
	return "RescueBuddy (" .. h.team .. ") is walking to a knot"
end

-- Simulates an invited friend joining `delay` seconds from now and deploying on the trapped player's team.
local function devFriend(caller: Player?, delay: number, flag: string): string
	local e = enc
	local h = if e then e.hold else nil
	if e == nil or h == nil then
		return "Nobody is held (try /cwbellvine grab now first)"
	end
	h.inviteOpen = true
	local rec: Arrival = { holdId = h.id, name = "SimFriend", joinedAt = now() + delay }
	local team = h.team
	local left = h.endsAt - now()
	task.delay(delay, function()
		local why: string
		if flag == "locked" or flag == "full" then
			why = "SimFriend joined, but the round is " .. flag .. ": no waypoint, countdown resolves normally"
		else
			local _, decision =
				evaluateArrival(rec, if flag == "enemy" then TeamUtil.other(team :: any) else team, true)
			why = decision
		end
		logLine("dev friend: " .. why)
		if caller and caller.Parent == Players then
			notice(caller, "BellvineDev", why)
		end
	end)
	return string.format(
		"SimFriend will arrive in %.1fs (trap has %.1fs left)%s",
		delay,
		left,
		if flag ~= "" then " [" .. flag .. "]" else ""
	)
end

-- A test Bellvine 14 studs in front of the caller (any arena), with a 70 x 30 x 70 greenhouse zone.
local function devSpawnHere(caller: Player?, variant: string?): string
	local root = rootOf(if caller then caller.Character else nil)
	if root == nil then
		return "No character"
	end
	clear("dev respawn")
	local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
	local floor = floorUnder(root.Position + look * 14)
	local baseCf = CFrame.lookAt(floor, floor - look)
	local holder = Instance.new("Folder")
	holder.Name = "DevAnchors"
	local anchorPart = part(holder, "BellvineRoot", { Size = Vector3.new(1, 1, 1), CFrame = baseCf, Transparency = 1 })
	local zone = part(
		holder,
		"GreenhouseZone",
		{ Size = Vector3.new(70, 30, 70), CFrame = baseCf * CFrame.new(0, 12, 0), Transparency = 1 }
	)
	local waypoint = part(
		holder,
		"RescueWaypoint",
		{ Size = Vector3.new(1, 1, 1), CFrame = baseCf * CFrame.new(0, 3, -24), Transparency = 1 }
	)
	local ok, arena = pcall(ArenaSystem.active)
	spawnEncounter(
		{ root = anchorPart, zone = zone, waypoint = waypoint, variant = variant },
		if ok and arena then arena.model else nil,
		true,
		holder
	)
	return "Test Bellvine"
		.. (if variant then " [" .. variant .. "]" else "")
		.. " spawned 14 studs ahead (it only attacks while combat is live)"
end

-- [BellvineV2] dev helpers.
local function devAttack(caller: Player?, kind: string): string
	local e = enc
	if e == nil then
		return "No Bellvine (use /cwbellvine here [volcanic], or play the Monastery / Ashwater)"
	end
	local token = e.token
	local character = if caller then caller.Character else nil
	if kind == "lunge" then
		if character == nil or rootOf(character) == nil then
			return "No character"
		end
		task.spawn(function()
			logLine("dev lunge: " .. doLunge(token, character :: Model))
		end)
		return "Lunge windup toward " .. (character :: Model).Name .. " (step out of the painted lane)"
	elseif kind == "reverse" then
		task.spawn(doSweep, token, true)
		return "Chime + sweep + red ring + reverse sweep"
	elseif kind == "erupt" then
		local root = rootOf(character)
		if root == nil then
			return "No character"
		end
		erupt(token, floorUnder(root.Position))
		return string.format("Eruption under you in %.1fs (move off the disc)", B.EruptWarnSeconds)
	elseif kind == "provoke" then
		if character == nil then
			return "No character"
		end
		e.provoker = character
		e.provokedUntil = now() + B.ProvokeSeconds
		e.provokeKick = true
		return "Provoked: focus on " .. character.Name .. " for " .. B.ProvokeSeconds .. "s"
	end
	return "unknown"
end

local function devTeleport(caller: Player?): string
	local e = enc
	local character = if caller then caller.Character else nil
	if e == nil or character == nil then
		return "No Bellvine or no character"
	end
	local spot = if e.anchors.waypoint
		then e.anchors.waypoint.Position
		else (e.anchors.root.CFrame * CFrame.new(0, 3, -20)).Position
	character:SetAttribute("CrosswireDevMove", os.clock())
	character:PivotTo(CFrame.lookAt(spot, Vector3.new(e.anchors.root.Position.X, spot.Y, e.anchors.root.Position.Z)))
	return "Teleported to the Bellvine rescue waypoint"
end

function BellvineSystem.dev(caller: Player?, args: { string }): string
	local sub = string.lower(args[2] or "state")
	if sub == "state" then
		return describe()
	elseif sub == "here" then
		local v = string.lower(args[3] or "")
		return devSpawnHere(caller, if BellvineConfig.Variants[v] then v else nil)
	elseif sub == "variant" then
		-- [BellvineV2] respawn the arena's Bellvine with another variant (sticks until "variant arena")
		local v = string.lower(args[3] or "")
		if v == "arena" or v == "" then
			variantOverride = nil
		elseif v == "base" or BellvineConfig.Variants[v] then
			variantOverride = v
		else
			return "Usage: /cwbellvine variant <volcanic|base|arena>"
		end
		clear("dev variant")
		refresh()
		return "Variant override: "
			.. tostring(variantOverride or "arena default")
			.. (if enc then "" else " (no Bellvine spawned)")
	elseif sub == "lunge" or sub == "reverse" or sub == "erupt" or sub == "provoke" then
		return devAttack(caller, sub)
	elseif sub == "fury" then
		local e = enc
		if e == nil then
			return "No Bellvine"
		end
		setFury(e, tonumber(args[3] or "") or B.FuryMax)
		return string.format("Fury %d/%d", e.fury, B.FuryMax)
	elseif sub == "tp" then
		return devTeleport(caller)
	elseif sub == "clear" then
		clear("dev")
		return "Cleared"
	elseif sub == "release" then
		release("timeout")
		return "Released"
	elseif sub == "grab" then
		local e = enc
		if e == nil then
			return "No Bellvine (use /cwbellvine here, or play the Monastery)"
		end
		local target = caller or Players:GetPlayers()[1]
		if target == nil then
			return "No player"
		end
		if e.hold then
			return "Already holding " .. e.hold.player.Name
		end
		local instant = string.lower(args[3] or "") == "now"
		local ok, why = grabbable(target, true)
		if not ok then
			return "Can't grab " .. target.Name .. ": " .. why
		end
		local token = e.token
		if instant then
			return doGrab(token, target, true, true)
		end
		task.spawn(function()
			logLine("dev grab: " .. doGrab(token, target, true, false))
		end)
		return "Grab started on " .. target.Name .. " (stay in the warning to be caught; move to dodge)"
	elseif sub == "rescue" then
		return devRescue()
	elseif sub == "friend" then
		local delay = tonumber(args[3] or "") or 25
		return devFriend(caller, delay, string.lower(args[4] or ""))
	end
	return "Usage: /cwbellvine [state | here [volcanic] | variant <volcanic|base|arena> | grab [now] | lunge | reverse"
		.. " | erupt | provoke | fury <n> | tp | rescue | friend <seconds> [locked|full|enemy] | release | clear]"
end

-- ===== public =====

function BellvineSystem.isHeld(player: Player): boolean
	local e = enc
	return e ~= nil and e.hold ~= nil and e.hold.player == player
end

function BellvineSystem.reset()
	clear("reset")
end

function BellvineSystem.init()
	Net.event("BellvineHelp").OnServerEvent:Connect(function(player: Player)
		onHelp(player)
	end)
	-- [BellvineV2] shots on the trunk hitbox: flinch, provoke, fury, stagger. Only our hitbox is claimed.
	WeaponSystem.addWorldHandler(function(instance: Instance, _amount: number, shooter: Player?): boolean
		local e = enc
		if e == nil or e.hitbox == nil or instance ~= e.hitbox then
			return false
		end
		onShot(e, shooter)
		return true
	end)
	State.changed("Phase", function()
		refresh()
	end)
	State.changed("ArenaId", function()
		clear("arena changed")
		refresh()
	end)
	ReviveSystem.Downed:Connect(function(player: Player)
		if BellvineSystem.isHeld(player) then
			release("downed")
		end
	end)
	SessionSystem.FlowChanged:Connect(function(player: Player, newState: string)
		if newState == "InMatch" then
			onDeployed(player)
			if arrivals[player] then
				task.delay(6, function()
					onDeployed(player, true) -- never spawned: decide anyway (no-op once consumed)
				end)
			end
		elseif BellvineSystem.isHeld(player) then
			release("left match")
		end
	end)
	TeamSystem.CharacterSpawned:Connect(function(player: Player)
		if arrivals[player] and SessionSystem.flowState(player) == "InMatch" then
			onDeployed(player)
		end
	end)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player: Player)
		if BellvineSystem.isHeld(player) then
			release("left")
		end
		immuneUntil[player] = nil
		helpAt[player] = nil
		arrivals[player] = nil
		shotAt[player] = nil -- [BellvineV2] shot rate-limit entry
	end)
end

function BellvineSystem.start()
	refresh()
end

return BellvineSystem
