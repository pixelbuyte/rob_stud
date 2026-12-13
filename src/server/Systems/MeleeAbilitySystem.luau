--!strict
-- BLACKLINE melee powers, server side (docs/blackline/EQUIPMENT_SPEC.md section 3,
-- docs/blackline/SKILLS_V2.md). Numbers live in src/shared/Weapons/Powers.luau (metres, converted
-- with Powers.studs). The server owns every hit; clients only draw.
--
-- Request: MeleeAbility(aim: Vector3?) — `aim` is the camera look direction (optional; a unit
-- vector, anything else is ignored and the body's facing is used). Accepted only when the player is
-- InMatch (a Studio test that never set a FlowState also passes), combat is live (Studio may test
-- outside it), the player is alive on a team (not Downed, not BellvineHeld), holds a melee that carries a power
-- (WeaponSystem.equippedDef), no power of theirs is winding up or active, that power is off
-- cooldown, the rate limit allows it, and the map gives the power somewhere to land (a floor for a
-- slam or an eruption). Phase Dash is refused while carrying the Core (the Core's speed check would
-- send it home) and while seated (the teleport would carry the bike through the wall).
--
-- Bots: BotSystem calls MeleeAbilitySystem.botTryCast(model, team, target) a few times a second
-- while it fights; the bot's power is the model attribute "BotPower" (picked at random per life).
-- Bots follow the same windups, cooldowns (x Powers.Bot.CooldownScale), hit rules and damage path
-- (WeaponSystem.npcDamage); a bot draws the melee that carries its power for the windup and gets its
-- gun back afterwards.
--
-- On accept the cooldown starts (per power id, server time), the spawn shield ends, and the plan is
-- LOCKED, so the telegraph every client draws during the windup is exactly what will hit:
--   Circle (kinetic_pulse, glacial_slam): the centre = the nearest enemy within Powers.LockConeDegrees
--     of the aim ray (clamped to aimRange), else the floor under the crosshair within aimRange, else
--     impactAhead in front. Never through a wall: the centre is pulled back to the caster's side.
--   Line (magma_eruption): the start (floor impactAhead in front) and the flat aim direction.
--   Dash (shadow_dash): the flat aim direction (the dash starts from wherever the caster is then).
-- After the windup the hit resolves once:
--   Circle: every exposed enemy (line of sight from LosLiftStuds above the centre to its root OR head)
--     whose body is within the radius and whose feet are on the same floor (FloorToleranceMeters).
--     Damage falls off from `damage` at the centre to `damageEdge` at the edge. Slow / knockback.
--   Line: `pulses` eruptions of radius pulseRadius at Powers.pulseAlong, `pulseGap` apart, stopped
--     short of a wall; each eruption hits a target at most once (a target can take several).
--   Dash (PHASE DASH): the body box sweeps ahead in DashStepStuds steps. Cover up to PhaseWallStuds
--     thick is passed through; thicker cover ends the dash before it. The landing must be open floor
--     (a floor ray, standing clearance, inside the active arena's bounds, no drop deeper than
--     DashMaxDropStuds) and, after passing a wall, walkable back to the start within
--     PhasePathMaxStuds (PathfindingService), so a dash never ends in the void or in a sealed room;
--     otherwise it stops at the last valid point. Enemies are passed THROUGH: every enemy along the
--     lane takes the damage once (no line of sight needed). The root CFrame is set at the landing and
--     an invisible ForceField (Powers.PhaseShieldName) makes the caster invulnerable for dashSeconds.
-- Every hit needs an enemy (other team; players, bots and Studio dummies with CrosswireTeam) that is
-- alive. Damage goes through WeaponSystem.damage (players) / WeaponSystem.npcDamage (bots), so team
-- rules (Config.Blaster.FriendlyFire), shields, kills, credits and stats all apply. Breakable props
-- take Environment.applyExplosion(centre, radius, damage, attacker) (pcall). Knockback: bots and
-- dummies (server-owned) get the impulse here; a player's own client applies it from the PowerFx
-- hit list (it owns its character's physics).
--
-- Player attributes (replicated): PowerId (the power of the melee in slot 3), PowerReadyAt (server
-- time that power is ready), PowerWindupUntil, PowerActiveUntil (impact + activeSeconds).
-- Broadcast to every client: PowerFx(powerId, stage, userId, origin, direction, hitModels, caster, impactAt)
--   stage "windup"  origin = the floor point the effect starts from, hitModels = {}
--   stage "impact"  hitModels = the models that took the hit
--   stage "hit"     a later eruption hit someone (reactions only; origin = that eruption)
--   userId = the caster's UserId (0 for a bot); caster = the caster's character Model;
--   impactAt = windup: the server time the impact resolves (animations land their Impact cue there),
--   otherwise 0
--   Circle: origin = the locked centre on the floor, direction = flat unit facing
--   Dash:   origin = floor under the dash start, direction = flat facing * travelled studs
--           (windup: * the full length)
--   Line:   origin = line start on the floor, direction = flat facing * line length in studs
-- Windups and cooldowns clear on death and when the player leaves the match; windups also stop
-- when live play ends. Cooldowns keep running while another slot is in hand.

local Players = game:GetService("Players")
local PathfindingService = game:GetService("PathfindingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Registry = require(Shared.Weapons.Registry)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Powers = require(Shared.Weapons.Powers)
local Gadgets = require(Shared.Weapons.Gadgets) -- EMP Overcharge lockout (Gadgets.empActive)
local ArenaSystem = require(script.Parent.ArenaSystem)
local CoreSystem = require(script.Parent.CoreSystem)
local MapSystem = require(script.Parent.MapSystem)
local StatusSystem = require(script.Parent.StatusSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)
local WorldWeapon = require(script.Parent.Parent.Weapons.WorldWeapon)

type PowerDef = Powers.PowerDef

type Session = {
	readyAt: { [string]: number }, -- per power id, server time
	lifePower: string?, -- the power of the melee seen in hand this life (slot 3 this life)
	token: number, -- bumped to cancel a pending windup or the remaining pulses
	windupUntil: number,
	activeUntil: number,
	lastRequest: number, -- os.clock()
	events: number,
	eventsAt: number,
	botThinkAt: number, -- bots: os.clock() of the next power think
	created: number, -- os.clock()
}

-- Who casts: a player's character or a bot model.
type Caster = {
	key: any, -- Player or bot Model (the session key)
	player: Player?,
	model: Model,
	humanoid: Humanoid,
	root: BasePart,
	team: string,
}

type Plan = {
	flat: Vector3, -- locked flat direction
	centre: Vector3?, -- Circle: locked centre on the floor
	start: Vector3?, -- Line: locked start on the floor
}

type Target = { model: Model, root: BasePart, humanoid: Humanoid }

local MeleeAbilitySystem = {}

local sessions: { [any]: Session } = setmetatable({}, { __mode = "k" }) :: any

-- [Creator] Per-player cooldown scale (0..1) for player casts; Creator/Movement sets it (NoCooldowns
-- returns 0). Bots keep Powers.Bot.CooldownScale. nil = every player pays the full cooldown.
local cooldownHook: ((Player) -> number)? = nil

function MeleeAbilitySystem.setCooldownScaleHook(fn: ((Player) -> number)?)
	cooldownHook = fn
end

local function now(): number
	return workspace:GetServerTimeNow()
end

local function sessionOf(key: any): Session
	local s = sessions[key]
	if s == nil then
		s = {
			readyAt = {},
			lifePower = nil,
			token = 0,
			windupUntil = 0,
			activeUntil = 0,
			lastRequest = 0,
			events = 0,
			eventsAt = 0,
			botThinkAt = 0,
			created = os.clock(),
		}
		sessions[key] = s
	end
	return s :: Session
end

-- Deployed players only; a Studio test that never set a FlowState also counts.
local function inMatch(player: Player): boolean
	local flow = player:GetAttribute("FlowState")
	return flow == "InMatch" or (flow == nil and RunService:IsStudio())
end

local function combatAllowed(): boolean
	return State.isCombatLive() or RunService:IsStudio()
end

local function aliveParts(model: Model?): (Humanoid?, BasePart?)
	if model == nil or model.Parent == nil then
		return nil, nil
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return humanoid, root
	end
	return nil, nil
end

-- [Creator] A creator-frozen body (StatusSystem "Frozen", FrozenUntil in server time) can't cast.
local function frozenNow(model: Model?): boolean
	local untilAt = if model then model:GetAttribute("FrozenUntil") else nil
	return typeof(untilAt) == "number" and untilAt > workspace:GetServerTimeNow()
end

local function playerCaster(player: Player): Caster?
	local character = player.Character
	local humanoid, root = aliveParts(character)
	local team = TeamUtil.teamOf(player)
	-- Like WeaponSystem's aliveCharacter: a downed player (ReviveSystem) or one held in Bellvine's
	-- root cage can't use a power (nor finish one that was winding up). Neither can the Roof Gnawer's
	-- rider: WeaponSystem allows only Flame Burst from the saddle (RoofGnawerSystem sets DragonRider).
	if character and (character:GetAttribute("Downed") or character:GetAttribute("BellvineHeld") or character:GetAttribute("DragonRider")) then
		return nil
	end
	if frozenNow(character) then -- [Creator]
		return nil
	end
	if character and humanoid and root and team then
		return { key = player, player = player, model = character, humanoid = humanoid, root = root, team = team }
	end
	return nil
end

local function botCaster(model: Model, team: string): Caster?
	local humanoid, root = aliveParts(model)
	if humanoid and root and (team == "Teal" or team == "Amber") and not frozenNow(model) then -- [Creator] frozen bots can't cast
		return { key = model, player = nil, model = model, humanoid = humanoid, root = root, team = team }
	end
	return nil
end

-- Height of the feet under a root part (R15: HipHeight + half the root).
local function feetOffset(humanoid: Humanoid?, root: BasePart): number
	local hip = if humanoid then humanoid.HipHeight else 2
	return root.Size.Y / 2 + hip
end

local function flatOf(v: Vector3): Vector3?
	local flat = Vector3.new(v.X, 0, v.Z)
	if flat.Magnitude < 0.05 then
		return nil
	end
	return flat.Unit
end

local function flatLook(root: BasePart): Vector3
	return flatOf(root.CFrame.LookVector) or Vector3.new(0, 0, -1)
end

local function horizontal(v: Vector3): number
	return Vector2.new(v.X, v.Z).Magnitude
end

local function finite(v: Vector3): boolean
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z and math.abs(v.X) < 1e6 and math.abs(v.Y) < 1e6 and math.abs(v.Z) < 1e6
end

-- A client aim direction: a finite, roughly unit Vector3, else nil.
local function aimOf(value: any): Vector3?
	if typeof(value) ~= "Vector3" or not finite(value) then
		return nil
	end
	local m = value.Magnitude
	if m < 0.5 or m > 1.5 then
		return nil
	end
	return value / m
end

-- Map geometry that blocks powers: everything that collides, minus characters, bots, dummies,
-- cosmetics, runtime objects and live gadgets (drones, decoys).
local function geometry(): RaycastParams
	local params = MapSystem.geometryParams()
	local gadgets = workspace:FindFirstChild("BlacklineGadgets")
	if gadgets then
		params:AddToFilter(gadgets)
	end
	params.RespectCanCollide = true
	return params
end

-- The same filter for box queries (the phase sweep).
local function overlapFrom(params: RaycastParams): OverlapParams
	local op = OverlapParams.new()
	op.FilterType = Enum.RaycastFilterType.Exclude
	op.FilterDescendantsInstances = params.FilterDescendantsInstances
	op.RespectCanCollide = true
	op.MaxParts = 1
	return op
end

-- The floor point: a ray from in front of the player (never through a wall) down to the map.
local function floorAhead(root: BasePart, flat: Vector3, aheadStuds: number, params: RaycastParams): Vector3?
	local ahead = aheadStuds
	local wall = workspace:Raycast(root.Position, flat * aheadStuds, params)
	if wall then
		ahead = math.max(0, wall.Distance - 0.5)
	end
	local probe = root.Position + flat * ahead
	local hit = workspace:Raycast(probe, Vector3.new(0, -Powers.FloorProbeStuds, 0), params)
	if hit and hit.Normal.Y > 0.5 then
		return hit.Position
	end
	return nil
end

-- The floor under a point (a short ray from above it).
local function floorAt(point: Vector3, params: RaycastParams): Vector3?
	local hit = workspace:Raycast(point + Vector3.new(0, 3, 0), Vector3.new(0, -Powers.FloorProbeStuds, 0), params)
	if hit and hit.Normal.Y > 0.5 then
		return hit.Position
	end
	return nil
end

local function publish(player: Player, powerId: string?, s: Session?)
	player:SetAttribute("PowerId", powerId)
	if powerId == nil or s == nil then
		player:SetAttribute("PowerReadyAt", nil)
		player:SetAttribute("PowerWindupUntil", nil)
		player:SetAttribute("PowerActiveUntil", nil)
		return
	end
	player:SetAttribute("PowerReadyAt", s.readyAt[powerId] or 0)
	-- ActiveUntil before WindupUntil: the client's PowerWindupUntil handler reads ActiveUntil to
	-- tell a called-off windup, so it must already be current when that signal fires.
	player:SetAttribute("PowerActiveUntil", s.activeUntil)
	player:SetAttribute("PowerWindupUntil", s.windupUntil)
end

local function publishCaster(caster: Caster, powerId: string, s: Session)
	if caster.player then
		publish(caster.player, powerId, s)
	end
end

-- The power of the melee in the player's hand right now (nil with another slot out).
local function heldPower(player: Player): PowerDef?
	local def = WeaponSystem.equippedDef(player)
	if def == nil or def.slot ~= "Melee" then
		return nil
	end
	return Powers.forWeapon(def.id)
end

-- The power of the melee in the player's slot 3: the melee in hand this life when it is out (a
-- loadout change mid-life only applies at the next spawn), else the one seen in hand earlier this
-- life (so PowerId keeps naming the power whose cooldown is running even after Equipped_Melee
-- changes mid-life), else the mirrored loadout, else the starter melee.
local function slotPowerId(player: Player): string?
	local s = sessions[player]
	local held = heldPower(player)
	if held then
		if s then
			s.lifePower = held.id
		end
		return held.id
	end
	if s and s.lifePower then
		return s.lifePower
	end
	local melee = player:GetAttribute("Equipped_Melee")
	if typeof(melee) ~= "string" then
		melee = Registry.StarterLoadout.Melee
	end
	local def = Powers.forWeapon(melee)
	return if def then def.id else nil
end

local function carryingCore(character: Model): boolean
	local info = CoreSystem.info()
	return info.carrierModel ~= nil and info.carrierModel == character
end

-- Every living enemy of `team` that a power can hit (players, bots, Studio dummies).
local function enemiesOf(team: string, self: Model): { Target }
	local out: { Target } = {}
	local seen: { [Instance]: boolean } = {}
	local function consider(instance: Instance, modelTeam: any)
		if instance == self or seen[instance] or not instance:IsA("Model") then
			return
		end
		if (modelTeam ~= "Teal" and modelTeam ~= "Amber") or modelTeam == team then
			return
		end
		local model = instance :: Model
		local humanoid, root = aliveParts(model)
		if humanoid and root then
			seen[model] = true
			table.insert(out, { model = model, root = root, humanoid = humanoid })
		end
	end
	for _, combatant in MapSystem.combatants() do
		consider(combatant.model, combatant.team)
	end
	if MapSystem.dummies then
		for _, dummy in MapSystem.dummies:GetChildren() do
			consider(dummy, dummy:GetAttribute("CrosswireTeam"))
		end
	end
	return out
end

local function feetOf(target: Target): number
	return target.root.Position.Y - feetOffset(target.humanoid, target.root)
end

local function sameFloor(target: Target, floorY: number): boolean
	return math.abs(feetOf(target) - floorY) <= Powers.studs(Powers.FloorToleranceMeters)
end

-- Line of sight from `from` to the target's root or head (either one clear is enough).
local function exposed(from: Vector3, target: Target, params: RaycastParams): boolean
	local offset = target.root.Position - from
	if offset.Magnitude < 0.05 or workspace:Raycast(from, offset, params) == nil then
		return true
	end
	local head = target.model:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return workspace:Raycast(from, head.Position - from, params) == nil
	end
	return false
end

local warnedNoDamage = false

-- WeaponSystem.damage (players) / WeaponSystem.npcDamage (bots): the shared damage path.
local function dealDamage(caster: Caster, victim: Model, amount: number, sourceId: string): boolean
	local ws = WeaponSystem :: any
	local fn = if caster.player then ws.damage else ws.npcDamage
	if typeof(fn) ~= "function" then
		if not warnedNoDamage then
			warnedNoDamage = true
			warn("[Blackline] WeaponSystem.damage / npcDamage is missing; melee powers resolve without damage")
		end
		return false
	end
	local ok, result
	if caster.player then
		ok, result = pcall(fn, caster.player, victim, amount, sourceId)
	else
		ok, result = pcall(fn, caster.model, caster.team, victim, amount, sourceId)
	end
	if not ok then
		warn("[Blackline] melee power damage failed:", result)
		return false
	end
	return result == true
end

-- Breakable props (Environment.applyExplosion); required lazily, never fatal. Players only (the
-- environment credits a Player).
local environment: any = nil
local function breakProps(caster: Caster, centre: Vector3, radius: number, damage: number)
	if caster.player == nil then
		return
	end
	if environment == nil then
		environment = false
		local folder = script.Parent.Parent:FindFirstChild("Environment")
		local module = if folder then folder:FindFirstChild("Environment") else nil
		if module and module:IsA("ModuleScript") then
			local ok, loaded = pcall(require, module)
			if ok and typeof(loaded) == "table" then
				environment = loaded
			end
		end
	end
	if environment and typeof(environment.applyExplosion) == "function" then
		local ok, err = pcall(environment.applyExplosion, centre, radius, damage, caster.player)
		if not ok then
			warn("[Blackline] melee power prop damage failed:", err)
		end
	end
end

-- Knockback on a server-owned body (bot, dummy). Players' own clients push themselves.
local function knock(target: Target, power: PowerDef, from: Vector3)
	if Players:GetPlayerFromCharacter(target.model) then
		return
	end
	local push = power.knockback or 0
	local up = power.knockUp or 0
	if push <= 0 and up <= 0 then
		return
	end
	local away = flatOf(target.root.Position - from) or Vector3.zero
	target.root.AssemblyLinearVelocity += away * push + Vector3.new(0, up, 0)
end

-- Damages each target once (amountOf gives the amount); Slowed for powers that slow.
local function strike(caster: Caster, power: PowerDef, targets: { Target }, amountOf: (Target) -> number, from: Vector3): { Model }
	local hits: { Model } = {}
	for _, target in targets do
		if dealDamage(caster, target.model, amountOf(target), power.id) then
			table.insert(hits, target.model)
			if target.humanoid.Health > 0 then
				if power.slowFactor and power.slowSeconds then
					StatusSystem.apply(target.model, "Slowed", power.slowSeconds, power.slowFactor)
				end
				knock(target, power, from)
			end
		end
	end
	return hits
end

local function fx(power: PowerDef, stage: string, caster: Caster, origin: Vector3, direction: Vector3, hits: { Model }, impactAt: number?)
	local userId = if caster.player then caster.player.UserId else 0
	Net.event("PowerFx"):FireAllClients(power.id, stage, userId, origin, direction, hits, caster.model, impactAt or 0)
end

local function refund(caster: Caster, s: Session, power: PowerDef)
	s.readyAt[power.id] = now()
	s.windupUntil = 0
	s.activeUntil = 0
	publishCaster(caster, power.id, s)
end

-- The power is called off during its windup but stays spent (the cooldown keeps running).
local function cancel(caster: Caster, s: Session, power: PowerDef)
	s.windupUntil = 0
	s.activeUntil = 0
	publishCaster(caster, power.id, s)
end

-- Aim assist ----------------------------------------------------------------------------------

local function headOf(caster: Caster): Vector3
	local head = caster.model:FindFirstChild("Head")
	return if head and head:IsA("BasePart") then head.Position else caster.root.Position + Vector3.new(0, 1.5, 0)
end

-- The enemy closest to the aim ray within LockConeDegrees and `reach` studs, in sight.
local function coneTarget(caster: Caster, aim: Vector3, reach: number, params: RaycastParams): Target?
	local eye = headOf(caster)
	local best: Target? = nil
	local bestCos = math.cos(math.rad(Powers.LockConeDegrees))
	for _, target in enemiesOf(caster.team, caster.model) do
		if target.model:GetAttribute("PowerAssistIgnore") ~= true then
			local offset = target.root.Position - eye
			if horizontal(offset) <= reach and offset.Magnitude > 0.5 then
				local c = aim:Dot(offset.Unit)
				if c > bestCos and workspace:Raycast(eye, offset, params) == nil then
					best, bestCos = target, c
				end
			end
		end
	end
	return best
end

-- Pulls a point on the caster's floor back toward the caster until nothing solid is in between
-- (a slam never lands on the far side of a wall). Returns the floor there.
local function reachableFloor(caster: Caster, point: Vector3, params: RaycastParams): Vector3?
	local from = caster.root.Position
	local to = Vector3.new(point.X, from.Y, point.Z)
	local offset = to - from
	if offset.Magnitude > 0.05 then
		local wall = workspace:Raycast(from, offset, params)
		if wall then
			to = from + offset.Unit * math.max(0, wall.Distance - 0.6)
		end
	end
	return floorAt(to, params)
end

-- Circle centre on the floor (see the header): lock-on, crosshair floor point, or the fallback.
local function circleCentre(caster: Caster, power: PowerDef, aim: Vector3?, lock: Model?, params: RaycastParams): Vector3?
	local root = caster.root
	local flat = (if aim then flatOf(aim) else nil) or flatLook(root)
	local fallback = floorAhead(root, flat, Powers.studs(power.impactAhead), params)
	local range = Powers.studs(power.aimRange or power.impactAhead)
	local function clampRange(point: Vector3): Vector3
		local offset = Vector3.new(point.X - root.Position.X, 0, point.Z - root.Position.Z)
		if offset.Magnitude > range then
			offset = offset.Unit * range
		end
		return root.Position + offset
	end
	-- 1) Lock-on: a given target (bots) or the enemy nearest the crosshair.
	local target: Target? = nil
	if lock then
		local humanoid, lroot = aliveParts(lock)
		if humanoid and lroot then
			target = { model = lock, root = lroot, humanoid = humanoid }
		end
	elseif aim then
		target = coneTarget(caster, aim, range + Powers.studs(power.radius or 0), params)
	end
	if target then
		local floor = reachableFloor(caster, clampRange(target.root.Position), params)
		if floor then
			return floor
		end
	end
	-- 2) The floor under the crosshair, within range.
	if aim then
		local eye = headOf(caster)
		local flatPart = math.max(0.25, math.sqrt(aim.X * aim.X + aim.Z * aim.Z))
		local hit = workspace:Raycast(eye, aim * math.min(range / flatPart + 2, range * 3), params)
		if hit and hit.Normal.Y > 0.5 and horizontal(hit.Position - root.Position) <= range + 0.5 then
			local below = root.Position.Y - hit.Position.Y
			if below >= -Powers.studs(Powers.FloorToleranceMeters) and below <= Powers.FloorProbeStuds then
				return hit.Position
			end
		end
	end
	-- 3) In front of the caster.
	return fallback
end

-- Circle ----------------------------------------------------------------------------------------

local function resolveCircle(caster: Caster, power: PowerDef, centre: Vector3, flat: Vector3, params: RaycastParams)
	local radius = Powers.studs(power.radius or 0)
	local from = centre + Vector3.new(0, Powers.LosLiftStuds, 0)
	local targets: { Target } = {}
	local reachOf: { [Model]: number } = {}
	for _, target in enemiesOf(caster.team, caster.model) do
		local distance = horizontal(target.root.Position - centre)
		if distance - Powers.BodyRadiusStuds <= radius and sameFloor(target, centre.Y) and exposed(from, target, params) then
			table.insert(targets, target)
			reachOf[target.model] = distance
		end
	end
	local hits = strike(caster, power, targets, function(target: Target): number
		return Powers.circleDamage(power, math.max(0, (reachOf[target.model] or 0) - Powers.BodyRadiusStuds))
	end, centre)
	breakProps(caster, centre, radius, power.damage)
	fx(power, "impact", caster, centre, flat, hits)
end

-- Dash (phase) ------------------------------------------------------------------------------------

local arenaBoxModel: Model? = nil
local arenaBoxCF: CFrame = CFrame.identity
local arenaBoxSize: Vector3 = Vector3.zero

-- True inside the active arena's bounding box (or when there is no arena to ask).
local function insideArena(point: Vector3): boolean
	local ok, arena = pcall(ArenaSystem.active)
	local model = if ok and typeof(arena) == "table" then (arena :: any).model else nil
	if typeof(model) ~= "Instance" or not model:IsA("Model") or not model:IsDescendantOf(workspace) then
		return true
	end
	if model ~= arenaBoxModel then
		local okBox, cf, size = pcall(function()
			return model:GetBoundingBox()
		end)
		if not okBox then
			return true
		end
		arenaBoxModel = model
		arenaBoxCF, arenaBoxSize = cf, size
	end
	local p = arenaBoxCF:PointToObjectSpace(point)
	local half = arenaBoxSize / 2
	return math.abs(p.X) <= half.X and math.abs(p.Z) <= half.Z and p.Y <= half.Y + 20 and p.Y >= -half.Y - 5
end

-- The floor a dashing body may stand on at `p` (open floor, clearance, inside the arena), or nil.
local function landingFloor(p: Vector3, feetY: number, params: RaycastParams, op: OverlapParams): number?
	local knee = Powers.DashKneeStuds
	local from = Vector3.new(p.X, feetY + knee + 0.1, p.Z)
	local hit = workspace:Raycast(from, Vector3.new(0, -(knee + 0.1 + Powers.DashMaxDropStuds), 0), params)
	if hit == nil or hit.Normal.Y < 0.6 then
		return nil
	end
	local floorY = hit.Position.Y
	local height = Powers.DashBodyHeightStuds
	local width = Powers.DashBodyWidthStuds * 0.9
	local box = CFrame.new(p.X, floorY + 0.15 + (height - 0.15) / 2, p.Z)
	if #workspace:GetPartBoundsInBox(box, Vector3.new(width, height - 0.3, width), op) > 0 then
		return nil
	end
	if not insideArena(Vector3.new(p.X, floorY, p.Z)) then
		return nil
	end
	return floorY
end

-- Can a body walk from `a` back to `b` (feet positions) within PhasePathMaxStuds?
local function walkable(a: Vector3, b: Vector3): boolean
	local path = PathfindingService:CreatePath({ AgentRadius = 1, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 8 })
	local ok = pcall(function()
		path:ComputeAsync(a, b)
	end)
	if not ok or path.Status ~= Enum.PathStatus.Success then
		return false
	end
	local total = 0
	local previous: Vector3? = nil
	for _, waypoint in path:GetWaypoints() do
		if previous then
			total += (waypoint.Position - previous).Magnitude
		end
		previous = waypoint.Position
	end
	return total <= Powers.PhasePathMaxStuds
end

export type PhaseResult = { travel: number, floorY: number?, crossed: boolean }

-- The phase sweep (see the header). Returns how far the body goes and the floor it lands on.
local function phaseSweep(start: Vector3, feetY: number, flat: Vector3, maxLen: number, params: RaycastParams): PhaseResult
	local op = overlapFrom(params)
	local step = Powers.DashStepStuds
	local width = Powers.DashBodyWidthStuds
	local knee = Powers.DashKneeStuds
	local boxH = Powers.DashBodyHeightStuds - knee
	local boxSize = Vector3.new(width, boxH, width)
	local boxY = feetY + knee + boxH / 2
	local rotation = CFrame.lookAt(Vector3.zero, flat)
	-- Terrain is not phased through (box queries don't see it): a terrain wall ends the dash.
	local terrainParams = RaycastParams.new()
	terrainParams.FilterType = Enum.RaycastFilterType.Include
	terrainParams.FilterDescendantsInstances = { workspace.Terrain }
	terrainParams.IgnoreWater = true
	local chest = Vector3.new(start.X, boxY, start.Z)
	local terrainHit = workspace:Raycast(chest, flat * (maxLen + width), terrainParams)
	if terrainHit then
		maxLen = math.max(0, math.min(maxLen, terrainHit.Distance - width))
	end
	-- A blocked stretch longer than the wall plus the body's own depth (plus one step of slack) is
	-- thicker than PhaseWallStuds.
	local maxSolid = Powers.PhaseWallStuds + width + step
	local best: PhaseResult = { travel = 0, floorY = nil, crossed = false }
	local beforeWall: PhaseResult = { travel = 0, floorY = nil, crossed = false }
	local solid = 0
	local crossed = false
	local d = step
	while d <= maxLen + 1e-3 do
		local p = start + flat * d
		local blocked = #workspace:GetPartBoundsInBox(CFrame.new(p.X, boxY, p.Z) * rotation, boxSize, op) > 0
		if blocked then
			solid += step
			if solid > maxSolid then
				break
			end
		else
			if solid > 0 then
				crossed = true
			end
			solid = 0
			local floorY = landingFloor(p, feetY, params, op)
			if floorY then
				best = { travel = d, floorY = floorY, crossed = crossed }
				if not crossed then
					beforeWall = best
				end
			end
		end
		d += step
	end
	if best.crossed and best.travel > beforeWall.travel and best.floorY then
		local landing = start + flat * best.travel
		local landFeet = Vector3.new(landing.X, best.floorY, landing.Z)
		if not walkable(landFeet, Vector3.new(start.X, feetY, start.Z)) then
			return beforeWall -- sealed room or the far side of the map: stop before the wall
		end
	end
	return best
end

-- [Creator] The Phase Dash's invulnerability on its own: an invisible ForceField named
-- Powers.PhaseShieldName (attacking never removes it, see WeaponSystem.removeShield) for `seconds`,
-- plus the PhaseUntil attribute. resolveDash uses it; so does the creator dodge (Creator/Movement).
function MeleeAbilitySystem.grantPhase(model: Model, seconds: number)
	if not (seconds > 0) then
		return -- also refuses NaN
	end
	local phase = Instance.new("ForceField")
	phase.Name = Powers.PhaseShieldName
	phase.Visible = false
	phase.Parent = model
	Debris:AddItem(phase, seconds)
	model:SetAttribute("PhaseUntil", now() + seconds)
end

local function resolveDash(caster: Caster, s: Session, token: number, power: PowerDef, flat: Vector3, params: RaycastParams)
	local root, humanoid = caster.root, caster.humanoid
	local maxLen = Powers.studs(power.length or 0)
	local start = root.Position
	local offset = feetOffset(humanoid, root)
	local feet = start.Y - offset
	local result = phaseSweep(start, feet, flat, maxLen, params)
	-- The path check may have yielded: still the same, living caster?
	if s.token ~= token or root.Parent == nil or humanoid.Health <= 0 then
		return
	end
	local travel = result.travel
	if travel > 0.05 and result.floorY then
		local landing = start + flat * travel
		root.CFrame = CFrame.new(landing.X, result.floorY + offset, landing.Z) * root.CFrame.Rotation
		root.AssemblyLinearVelocity = Vector3.zero
		caster.model:SetAttribute("DashedAt", now())
	end
	-- Through the enemies: everyone along the lane takes the hit once.
	local halfWidth = Powers.studs(power.width or 1) / 2
	local targets: { Target } = {}
	for _, target in enemiesOf(caster.team, caster.model) do
		local rel = target.root.Position - start
		local along = rel:Dot(flat)
		local closest = start + flat * math.clamp(along, 0, travel)
		local lateral = horizontal(target.root.Position - closest)
		local onFloor = sameFloor(target, feet) or (result.floorY ~= nil and sameFloor(target, result.floorY :: number))
		if along >= -Powers.BodyRadiusStuds and along <= travel + Powers.BodyRadiusStuds and lateral <= halfWidth + Powers.BodyRadiusStuds and onFloor then
			table.insert(targets, target)
		end
	end
	local hits = strike(caster, power, targets, function(): number
		return power.damage
	end, start)
	-- Invulnerable while dashing (after dealing damage: hitting someone ends a spawn shield).
	MeleeAbilitySystem.grantPhase(caster.model, power.dashSeconds or 0) -- [Creator] extracted, same behaviour
	breakProps(caster, start + flat * travel, halfWidth + Powers.BodyRadiusStuds, power.damage)
	fx(power, "impact", caster, Vector3.new(start.X, feet, start.Z), flat * math.max(travel, 0.01), hits)
end

-- Line ----------------------------------------------------------------------------------------

local function resolveLine(caster: Caster, s: Session, token: number, power: PowerDef, start: Vector3, flat: Vector3, params: RaycastParams)
	local fullLength = Powers.studs(power.length or 0)
	local radius = Powers.studs(power.pulseRadius or 1)
	local pulses = math.max(1, power.pulses or 1)
	local gapSeconds = power.pulseGap or 0
	-- The line stops short of a wall at knee height.
	local lift = Vector3.new(0, Powers.LosLiftStuds, 0)
	local wall = workspace:Raycast(start + lift, flat * fullLength, params)
	local length = if wall then math.max(0, wall.Distance - 0.2) else fullLength
	for pulse = 1, pulses do
		if pulse > 1 then
			task.wait(gapSeconds)
			if s.token ~= token or sessions[caster.key] ~= s or not combatAllowed() or caster.model.Parent == nil then
				return
			end
		end
		local along = Powers.pulseAlong(power, pulse)
		if along - radius * 0.5 > length then
			break
		end
		local centre = start + flat * math.min(along, length)
		local pulseFloor = floorAt(centre, params) or centre
		local from = pulseFloor + lift
		local targets: { Target } = {}
		for _, target in enemiesOf(caster.team, caster.model) do
			if horizontal(target.root.Position - pulseFloor) - Powers.BodyRadiusStuds <= radius and sameFloor(target, pulseFloor.Y) and exposed(from, target, params) then
				table.insert(targets, target)
			end
		end
		local hits = strike(caster, power, targets, function(): number
			return power.damage
		end, pulseFloor)
		breakProps(caster, pulseFloor, radius, power.damage)
		if pulse == 1 then
			fx(power, "impact", caster, start, flat * math.max(length, 0.01), hits)
		elseif #hits > 0 then
			fx(power, "hit", caster, pulseFloor, flat, hits)
		end
	end
end

-- Flow ----------------------------------------------------------------------------------------

-- The world weapon a bot holds during its power, and back to the gun afterwards.
local function botDraw(model: Model, power: PowerDef, seconds: number)
	local meleeId = Powers.Bot.MeleeByPower[power.id]
	local def = if meleeId then Registry.get(meleeId) else nil
	if def == nil then
		return
	end
	local ok = pcall(WorldWeapon.attach, model, def)
	if not ok then
		return
	end
	task.delay(seconds, function()
		local humanoid = aliveParts(model)
		if humanoid and model:GetAttribute("BlacklineWeapon") == def.id then
			pcall(WorldWeapon.attach, model, Registry.require(Registry.BotWeapon))
		end
	end)
end

local function currentCaster(key: any, team: string): Caster?
	if typeof(key) == "Instance" and key:IsA("Player") then
		return playerCaster(key)
	elseif typeof(key) == "Instance" and key:IsA("Model") then
		return botCaster(key, team)
	end
	return nil
end

local function resolve(key: any, team: string, s: Session, token: number, power: PowerDef, plan: Plan)
	if s.token ~= token or sessions[key] ~= s then
		return
	end
	local caster = currentCaster(key, team)
	if caster == nil or not combatAllowed() then
		-- Downed / held during the windup (a death or a round end already cleared it): called off,
		-- still spent, and the client drops its telegraph, clip and camera move.
		if typeof(key) == "Instance" and key:IsA("Player") and key.Parent == Players then
			s.windupUntil = 0
			s.activeUntil = 0
			publish(key, power.id, s)
		end
		return
	end
	if caster.player then
		local player = caster.player :: Player
		if not inMatch(player) then
			return
		end
		-- The power works only while its melee is in hand: put away during the windup, it is called
		-- off (still spent, so a windup can't be used as a free feint).
		local held = heldPower(player)
		if held == nil or held.id ~= power.id then
			cancel(caster, s, power)
			return
		end
	end
	local params = geometry()
	if power.shape == "Dash" then
		if carryingCore(caster.model) or caster.humanoid.SeatPart ~= nil then
			-- Picked the Core up (or sat on a bike) during the windup: no dash, no cooldown.
			refund(caster, s, power)
			return
		end
		resolveDash(caster, s, token, power, plan.flat, params)
	elseif power.shape == "Circle" then
		local centre = plan.centre
		if centre == nil then
			refund(caster, s, power)
			return
		end
		resolveCircle(caster, power, centre, plan.flat, params)
	else
		local start = plan.start
		if start == nil then
			refund(caster, s, power)
			return
		end
		resolveLine(caster, s, token, power, start, plan.flat, params)
	end
end

-- Locks the plan, starts the cooldown and the windup. False when the power has nowhere to land.
local function accept(caster: Caster, s: Session, power: PowerDef, aim: Vector3?, lock: Model?, cooldownScale: number): boolean
	-- Seated (NIGHTSHIFT bike): the root teleport would carry the whole vehicle through the wall.
	if power.shape == "Dash" and (carryingCore(caster.model) or caster.humanoid.SeatPart ~= nil) then
		return false
	end
	local params = geometry()
	local root = caster.root
	local flat = (if aim then flatOf(aim) else nil) or flatLook(root)
	local plan: Plan = { flat = flat, centre = nil, start = nil }
	local origin: Vector3
	local direction: Vector3
	if power.shape == "Circle" then
		local centre = circleCentre(caster, power, aim, lock, params)
		if centre == nil then
			return false -- no floor, no power (and no cooldown)
		end
		plan.centre = centre
		origin, direction = centre, flat
	elseif power.shape == "Line" then
		local start = floorAhead(root, flat, Powers.studs(power.impactAhead), params)
		if start == nil then
			return false
		end
		plan.start = start
		origin, direction = start, flat * Powers.studs(power.length or 0)
	else
		local feet = root.Position.Y - feetOffset(caster.humanoid, root)
		if workspace:Raycast(root.Position, Vector3.new(0, -(feetOffset(caster.humanoid, root) + Powers.FloorProbeStuds), 0), params) == nil then
			return false -- mid-air over nothing: no dash
		end
		origin, direction = Vector3.new(root.Position.X, feet, root.Position.Z), flat * Powers.studs(power.length or 0)
	end

	-- Accepted.
	for _, child in caster.model:GetChildren() do
		if child:IsA("ForceField") and child.Name ~= Powers.PhaseShieldName then
			child:Destroy() -- like firing, using a power ends the spawn shield
		end
	end
	local t = now()
	s.token += 1
	local token = s.token
	s.lifePower = power.id
	s.readyAt[power.id] = t + power.cooldown * cooldownScale
	s.windupUntil = t + power.windup
	s.activeUntil = s.windupUntil + power.activeSeconds
	publishCaster(caster, power.id, s)
	if caster.player == nil then
		-- Face the plan, then draw the melee for the windup.
		root.CFrame = CFrame.lookAt(root.Position, root.Position + flat)
		botDraw(caster.model, power, power.windup + power.activeSeconds + 0.35)
	end
	fx(power, "windup", caster, origin, direction, {}, s.windupUntil)

	local key, team = caster.key, caster.team
	task.delay(power.windup, function()
		local ok, err = pcall(resolve, key, team, s, token, power, plan)
		if not ok then
			warn("[Blackline] melee power failed:", err)
		end
	end)
	return true
end

local function onRequest(player: Player, aimArg: any)
	local s = sessionOf(player)
	local clock = os.clock()
	if clock - s.eventsAt >= 1 then
		s.eventsAt = clock
		s.events = 0
	end
	s.events += 1
	if s.events > Powers.MaxRequestsPerSecond or clock - s.lastRequest < Powers.RequestMinInterval then
		return
	end
	s.lastRequest = clock
	if not inMatch(player) or not combatAllowed() then
		return
	end
	local caster = playerCaster(player)
	if caster == nil or Gadgets.empActive(caster.model, now()) then
		return -- an EMP Overcharge shuts powers off for its disableSeconds
	end
	local power = heldPower(player)
	if power == nil then
		return -- a melee that carries a power must be in hand
	end
	local t = now()
	if t < s.windupUntil or t < s.activeUntil or t < (s.readyAt[power.id] or 0) then
		return
	end
	-- [Creator] NoCooldowns: the hook scales this player's cooldown (clamped 0..1; errors count as 1).
	local scale = 1
	local hook = cooldownHook
	if hook then
		local ok, value = pcall(hook, player)
		if ok and typeof(value) == "number" and value == value then
			scale = math.clamp(value, 0, 1)
		end
	end
	accept(caster, s, power, aimOf(aimArg), nil, scale)
end

-- Cancels a pending windup / remaining pulses. `keepCooldowns` false also clears every cooldown.
local function clearPlayer(player: Player, keepCooldowns: boolean)
	local s = sessions[player]
	if s == nil then
		return
	end
	s.token += 1
	s.windupUntil = 0
	s.activeUntil = 0
	if not keepCooldowns then
		table.clear(s.readyAt)
		s.lifePower = nil
	end
	if player.Parent == Players then
		publish(player, if inMatch(player) then slotPowerId(player) else nil, s)
	end
end

-- [Creator] Recharge (Creator/QuickTests): cancels a pending windup and clears every cooldown.
function MeleeAbilitySystem.clearCooldowns(player: Player)
	clearPlayer(player, false)
end

-- The power a player's slot-3 melee carries, published for the HUD.
function MeleeAbilitySystem.refresh(player: Player)
	publish(player, slotPowerId(player), sessionOf(player))
end

-- Match reset: no windups, no cooldowns.
function MeleeAbilitySystem.reset()
	for key, s in sessions do
		if typeof(key) == "Instance" and key:IsA("Player") then
			clearPlayer(key, false)
		else
			s.token += 1
			s.windupUntil = 0
			s.activeUntil = 0
			table.clear(s.readyAt)
		end
	end
end

-- Where a circle power would land for `player` with no aim (the /cwring test layout).
function MeleeAbilitySystem.previewCentre(player: Player, powerId: string): Vector3?
	local power = Powers.get(powerId)
	local caster = playerCaster(player)
	if power == nil or caster == nil then
		return nil
	end
	return floorAhead(caster.root, flatLook(caster.root), Powers.studs(power.impactAhead), geometry())
end

-- Bots ------------------------------------------------------------------------------------------

local function botPower(model: Model): PowerDef?
	local id = model:GetAttribute("BotPower")
	local def = Powers.get(id)
	if def == nil then
		local pick = Powers.ORDER[math.random(1, #Powers.ORDER)]
		model:SetAttribute("BotPower", pick)
		def = Powers.get(pick)
	end
	return def
end

-- Seconds of windup a bot still has (0 when it is free to move and shoot).
function MeleeAbilitySystem.botBusy(model: Model): number
	local s = sessions[model]
	if s == nil then
		return 0
	end
	return math.max(0, s.windupUntil - now())
end

-- Called by BotSystem while a bot fights `target`. Casts the bot's power when the target is in
-- its reach; returns the seconds the bot is busy (0 = no cast).
function MeleeAbilitySystem.botTryCast(model: Model, team: string, target: Model?): number
	if not Powers.Bot.Enabled or target == nil or not State.isCombatLive() then
		return 0
	end
	local s = sessionOf(model)
	local clock = os.clock()
	if clock < s.botThinkAt or clock - s.created < Powers.Bot.FirstUseDelay then
		return 0
	end
	s.botThinkAt = clock + Powers.Bot.ThinkSeconds
	local power = botPower(model)
	local caster = botCaster(model, team)
	local _, targetRoot = aliveParts(target)
	if power == nil or caster == nil or targetRoot == nil or Gadgets.empActive(model, now()) then
		return 0
	end
	local t = now()
	if t < s.windupUntil or t < s.activeUntil or t < (s.readyAt[power.id] or 0) then
		return 0
	end
	local offset = targetRoot.Position - caster.root.Position
	local distance = horizontal(offset)
	local inReach: boolean
	if power.shape == "Circle" then
		inReach = distance <= Powers.studs(power.aimRange or 0) + Powers.studs(power.radius or 0) * 0.7 and math.abs(offset.Y) < 8
	elseif power.shape == "Line" then
		inReach = distance >= 3 and distance <= Powers.studs(power.length or 0) and math.abs(offset.Y) < 8
	else
		inReach = distance >= 4 and distance <= Powers.studs(power.length or 0) * 0.95 and math.abs(offset.Y) < 6 and not carryingCore(model)
	end
	if not inReach or math.random() > Powers.Bot.TryChance then
		return 0
	end
	local eye = headOf(caster)
	if workspace:Raycast(eye, targetRoot.Position - eye, geometry()) then
		return 0 -- not in sight
	end
	local aim = (targetRoot.Position - eye).Unit
	if accept(caster, s, power, aim, if power.shape == "Circle" then target else nil, Powers.Bot.CooldownScale) then
		return power.windup + 0.2
	end
	return 0
end

function MeleeAbilitySystem.init()
	Net.event("MeleeAbility").OnServerEvent:Connect(function(player: Player, aim: any)
		local ok, err = pcall(onRequest, player, aim)
		if not ok then
			warn("[Blackline] MeleeAbility request failed:", err)
		end
	end)
	TeamSystem.CharacterDied:Connect(function(player: Player)
		clearPlayer(player, false)
	end)
	TeamSystem.CharacterSpawned:Connect(function(player: Player)
		-- A new life starts clean (a round reset respawns living players without a death), and
		-- forgets the previous life's melee so PowerId follows this life's slot 3.
		clearPlayer(player, false)
		if inMatch(player) then
			MeleeAbilitySystem.refresh(player)
		end
	end)
	local function watch(player: Player)
		player:GetAttributeChangedSignal("FlowState"):Connect(function()
			if inMatch(player) then
				MeleeAbilitySystem.refresh(player)
			else
				-- Session over (HQ, results, left the arena): nothing carries over.
				clearPlayer(player, false)
				publish(player, nil, nil)
			end
		end)
		player:GetAttributeChangedSignal("Equipped_Melee"):Connect(function()
			if inMatch(player) then
				local s = sessionOf(player)
				publish(player, slotPowerId(player), s)
			end
		end)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		local s = sessions[player]
		if s then
			s.token += 1
		end
		sessions[player] = nil
	end)
	-- Round over: pending windups and pulses stop (cooldowns stay until the session ends).
	State.changed("Phase", function()
		if not State.isCombatLive() then
			for key, s in sessions do
				if typeof(key) == "Instance" and key:IsA("Player") then
					clearPlayer(key, true)
				else
					s.token += 1
					s.windupUntil = 0
					s.activeUntil = 0
				end
			end
		end
	end)
end

return MeleeAbilitySystem
