--!strict
-- BLACKLINE melee powers, server side (docs/blackline/EQUIPMENT_SPEC.md section 3).
-- Numbers live in src/shared/Weapons/Powers.luau (metres, converted with Powers.studs).
--
-- Request: MeleeAbility() (no arguments). Accepted only when the player is InMatch (a Studio test
-- that never set a FlowState also passes), combat is live (Studio may test outside it), the
-- player is alive on a team, holds a melee that carries a power (WeaponSystem.equippedDef), no
-- power of theirs is winding up or active, that power is off cooldown, the rate limit allows it,
-- and a ray from in front of the player down to the map finds a floor. No floor: no power and no
-- cooldown. Shadow Dash is refused while carrying the Core (the Core's speed check would send it
-- home).
--
-- On accept the cooldown starts (per power id, server time) and the windup runs. The hit resolves
-- once, after the windup, from where the player is then (no floor at that moment: the power
-- fizzles and the cooldown is refunded; the melee put away during the windup: called off, still
-- spent; a Dash whose player picked up the Core during the windup: refunded):
--   Circle (kinetic_pulse, glacial_slam): every exposed enemy whose body is within the radius of the
--     floor impact point. glacial_slam also applies StatusSystem "Slowed".
--   Dash (shadow_dash): a server sweep up to `length` straight ahead, stopping DashGapStuds short of
--     solid cover (sphere + head ray, started behind the body so a wall the player leans on still
--     counts); the root CFrame is set there (no tunnelling); enemies in the lane along the path are
--     hit once.
--   Line (magma_eruption): `pulses` equal segments of the line (stopped short of a wall), resolved
--     `pulseGap` apart; a target takes each pulse at most once (so at most once in total).
-- Every hit needs: an enemy (other team; players, bots, and Studio dummies with CrosswireTeam), alive,
-- feet within Powers.FloorToleranceMeters of the impact floor, and a clear line of sight from
-- Powers.LosLiftStuds above the impact point to the target's root (map geometry that collides).
-- Damage goes through WeaponSystem.damage(attacker, victim, amount, powerId) so kills, credits and
-- stats work (warns once and skips damage while that export is missing). Breakable props take
-- Environment.applyExplosion(centre, radius, damage, attacker) (pcall).
--
-- Player attributes (replicated): PowerId (the power of the melee in slot 3), PowerReadyAt (server
-- time that power is ready), PowerWindupUntil, PowerActiveUntil (impact + activeSeconds).
-- Broadcast to every client: PowerFx(powerId, stage, userId, origin, direction, hitModels)
--   stage "windup"  origin = the floor point the effect starts from, hitModels = {}
--   stage "impact"  hitModels = the models that took the hit
--   Circle: origin = floor impact point, direction = flat unit facing
--   Dash:   origin = floor under the dash start, direction = flat facing * travelled studs
--           (windup: * the full length)
--   Line:   origin = line start on the floor, direction = flat facing * line length in studs
-- Windups and cooldowns clear on death and when the player leaves the match; windups also stop
-- when live play ends. Cooldowns keep running while another slot is in hand.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Registry = require(Shared.Weapons.Registry)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Powers = require(Shared.Weapons.Powers)
local CoreSystem = require(script.Parent.CoreSystem)
local MapSystem = require(script.Parent.MapSystem)
local StatusSystem = require(script.Parent.StatusSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)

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
}

type Target = { model: Model, root: BasePart, humanoid: Humanoid }

local MeleeAbilitySystem = {}

local sessions: { [Player]: Session } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

local function sessionOf(player: Player): Session
	local s = sessions[player]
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
		}
		sessions[player] = s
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

local function aliveCharacter(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if character == nil then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return character, humanoid, root
	end
	return nil, nil, nil
end

-- Height of the feet under a root part (R15: HipHeight + half the root).
local function feetOffset(humanoid: Humanoid?, root: BasePart): number
	local hip = if humanoid then humanoid.HipHeight else 2
	return root.Size.Y / 2 + hip
end

local function flatLook(root: BasePart): Vector3
	local look = root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.05 then
		return Vector3.new(0, 0, -1)
	end
	return flat.Unit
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

local function publish(player: Player, powerId: string?, s: Session?)
	player:SetAttribute("PowerId", powerId)
	if powerId == nil or s == nil then
		player:SetAttribute("PowerReadyAt", nil)
		player:SetAttribute("PowerWindupUntil", nil)
		player:SetAttribute("PowerActiveUntil", nil)
		return
	end
	player:SetAttribute("PowerReadyAt", s.readyAt[powerId] or 0)
	player:SetAttribute("PowerWindupUntil", s.windupUntil)
	player:SetAttribute("PowerActiveUntil", s.activeUntil)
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
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		local root = model:FindFirstChild("HumanoidRootPart")
		if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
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

local function sameFloor(target: Target, floorY: number): boolean
	local feet = target.root.Position.Y - feetOffset(target.humanoid, target.root)
	return math.abs(feet - floorY) <= Powers.studs(Powers.FloorToleranceMeters)
end

local function exposed(from: Vector3, target: Target, params: RaycastParams): boolean
	local offset = target.root.Position - from
	if offset.Magnitude < 0.05 then
		return true
	end
	return workspace:Raycast(from, offset, params) == nil
end

local function horizontal(v: Vector3): number
	return Vector2.new(v.X, v.Z).Magnitude
end

local warnedNoDamage = false
local function damageAvailable(): boolean
	return typeof((WeaponSystem :: any).damage) == "function"
end

-- WeaponSystem.damage(attacker, victim, amount, sourceId): boolean (the shared damage path).
local function dealDamage(attacker: Player, victim: Model, amount: number, sourceId: string): boolean
	local fn = (WeaponSystem :: any).damage
	if typeof(fn) ~= "function" then
		if not warnedNoDamage then
			warnedNoDamage = true
			warn("[Blackline] WeaponSystem.damage is missing; melee powers resolve without damage")
		end
		return false
	end
	local ok, result = pcall(fn, attacker, victim, amount, sourceId)
	if not ok then
		warn("[Blackline] melee power damage failed:", result)
		return false
	end
	return result == true
end

-- Breakable props (Environment.applyExplosion); required lazily, never fatal.
local environment: any = nil
local function breakProps(centre: Vector3, radius: number, damage: number, attacker: Player)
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
		local ok, err = pcall(environment.applyExplosion, centre, radius, damage, attacker)
		if not ok then
			warn("[Blackline] melee power prop damage failed:", err)
		end
	end
end

-- Damages each target once; Slowed for powers that slow. Returns the models that took the hit.
local function strike(player: Player, power: PowerDef, targets: { Target }): { Model }
	local hits: { Model } = {}
	local canDamage = damageAvailable()
	for _, target in targets do
		local accepted = dealDamage(player, target.model, power.damage, power.id)
		if accepted or not canDamage then
			table.insert(hits, target.model)
			if power.slowFactor and power.slowSeconds and target.humanoid.Health > 0 then
				StatusSystem.apply(target.model, "Slowed", power.slowSeconds, power.slowFactor)
			end
		end
	end
	return hits
end

local function fx(power: PowerDef, stage: string, player: Player, origin: Vector3, direction: Vector3, hits: { Model })
	Net.event("PowerFx"):FireAllClients(power.id, stage, player.UserId, origin, direction, hits)
end

local function refund(player: Player, s: Session, power: PowerDef)
	s.readyAt[power.id] = now()
	s.windupUntil = 0
	s.activeUntil = 0
	publish(player, power.id, s)
end

-- The power is called off during its windup but stays spent (the cooldown keeps running).
local function cancel(player: Player, s: Session, power: PowerDef)
	s.windupUntil = 0
	s.activeUntil = 0
	publish(player, power.id, s)
end

-- Circle --------------------------------------------------------------------------------------

local function resolveCircle(player: Player, power: PowerDef, character: Model, team: string, floor: Vector3, flat: Vector3, params: RaycastParams)
	local radius = Powers.studs(power.radius or 0)
	local from = floor + Vector3.new(0, Powers.LosLiftStuds, 0)
	local targets: { Target } = {}
	for _, target in enemiesOf(team, character) do
		local reach = horizontal(target.root.Position - floor) - Powers.BodyRadiusStuds
		if reach <= radius and sameFloor(target, floor.Y) and exposed(from, target, params) then
			table.insert(targets, target)
		end
	end
	local hits = strike(player, power, targets)
	breakProps(floor, radius, power.damage, player)
	fx(power, "impact", player, floor, flat, hits)
end

-- Dash ----------------------------------------------------------------------------------------

-- How far the body can travel straight ahead before solid cover (0 when pressed against it).
local function dashTravel(root: BasePart, feetY: number, flat: Vector3, maxLen: number, params: RaycastParams): number
	local radius = Powers.DashSweepRadiusStuds
	local gap = Powers.DashGapStuds
	-- Start behind the body (characters are excluded), so a wall the player leans on lies ahead
	-- of the sweep instead of around its start (shapecasts ignore parts they start inside).
	local pull = radius + 0.1
	local travel = maxLen
	local sphere = workspace:Spherecast(root.Position - flat * pull, radius, flat * (maxLen + pull), params)
	if sphere then
		travel = math.min(travel, sphere.Distance - pull - gap)
	end
	local headRay = workspace:Raycast(root.Position + Vector3.new(0, 1.5, 0) - flat * pull, flat * (maxLen + pull + radius), params)
	if headRay then
		travel = math.min(travel, headRay.Distance - pull - radius - gap)
	end
	-- Low cover under the torso sweep (a knee-high wall): the legs must not pass through it. A
	-- walkable slope (ramp) does not count.
	local knee = Vector3.new(root.Position.X, feetY + Powers.DashKneeStuds, root.Position.Z)
	local kneeRay = workspace:Raycast(knee - flat * pull, flat * (maxLen + pull + radius), params)
	if kneeRay and kneeRay.Normal.Y < 0.7 then
		travel = math.min(travel, kneeRay.Distance - pull - radius - gap)
	end
	travel = math.max(0, travel)
	-- Never end over a deep drop (off the map): step back until there is ground below.
	while travel > 0 do
		local stand = root.Position + flat * travel
		if workspace:Raycast(stand, Vector3.new(0, -Powers.DashMaxDropStuds, 0), params) then
			break
		end
		travel = math.max(0, travel - Powers.studs(0.5))
	end
	return travel
end

local function resolveDash(player: Player, power: PowerDef, character: Model, humanoid: Humanoid, root: BasePart, team: string, flat: Vector3, params: RaycastParams)
	local maxLen = Powers.studs(power.length or 0)
	local start = root.Position
	local feet = start.Y - feetOffset(humanoid, root)
	local travel = dashTravel(root, feet, flat, maxLen, params)
	if travel > 0.05 then
		root.CFrame = root.CFrame + flat * travel
		root.AssemblyLinearVelocity = Vector3.new(0, math.min(root.AssemblyLinearVelocity.Y, 0), 0)
		character:SetAttribute("DashedAt", now())
	end
	local halfWidth = Powers.studs(power.width or 1) / 2
	local targets: { Target } = {}
	for _, target in enemiesOf(team, character) do
		local offset = target.root.Position - start
		local along = offset:Dot(flat)
		local closest = start + flat * math.clamp(along, 0, travel)
		local lateral = horizontal(target.root.Position - closest)
		if
			along >= -Powers.BodyRadiusStuds
			and along <= travel + Powers.BodyRadiusStuds
			and lateral <= halfWidth + Powers.BodyRadiusStuds
			and sameFloor(target, feet)
			and exposed(closest, target, params)
		then
			table.insert(targets, target)
		end
	end
	local hits = strike(player, power, targets)
	local stop = start + flat * travel
	breakProps(stop, halfWidth + Powers.BodyRadiusStuds, power.damage, player)
	fx(power, "impact", player, Vector3.new(start.X, feet, start.Z), flat * math.max(travel, 0.01), hits)
end

-- Line ----------------------------------------------------------------------------------------

local function resolveLine(player: Player, s: Session, token: number, power: PowerDef, character: Model, team: string, floor: Vector3, flat: Vector3, params: RaycastParams)
	local fullLength = Powers.studs(power.length or 0)
	local halfWidth = Powers.studs(power.width or 2) / 2
	local pulses = math.max(1, power.pulses or 1)
	local gapSeconds = power.pulseGap or 0
	local segment = fullLength / pulses
	-- The line stops short of a wall at knee height.
	local lift = Vector3.new(0, Powers.LosLiftStuds, 0)
	local wall = workspace:Raycast(floor + lift, flat * fullLength, params)
	local length = if wall then math.max(0, wall.Distance - 0.2) else fullLength
	local struck: { [Model]: boolean } = {}
	for pulse = 1, pulses do
		if pulse > 1 then
			task.wait(gapSeconds)
			if s.token ~= token or sessions[player] ~= s or not combatAllowed() then
				return
			end
		end
		local a = (pulse - 1) * segment
		local b = math.min(pulse * segment, length)
		if a >= length then
			break
		end
		local centre = floor + flat * ((a + b) / 2)
		-- Each pulse sits on its own floor (the line may run over a step).
		local below = workspace:Raycast(centre + Vector3.new(0, 3, 0), Vector3.new(0, -6, 0), params)
		local pulseFloor = if below then below.Position else centre
		local from = pulseFloor + lift
		local targets: { Target } = {}
		for _, target in enemiesOf(team, character) do
			if not struck[target.model] then
				local offset = target.root.Position - floor
				local along = offset:Dot(flat)
				local lateral = horizontal(offset - flat * along)
				if
					along >= a - Powers.BodyRadiusStuds
					and along <= b + Powers.BodyRadiusStuds
					and lateral <= halfWidth + Powers.BodyRadiusStuds
					and sameFloor(target, pulseFloor.Y)
					and exposed(from, target, params)
				then
					struck[target.model] = true
					table.insert(targets, target)
				end
			end
		end
		local hits = strike(player, power, targets)
		breakProps(pulseFloor, math.max(halfWidth, (b - a) / 2), power.damage, player)
		if pulse == 1 then
			fx(power, "impact", player, floor, flat * math.max(length, 0.01), hits)
		end
	end
end

-- Flow ----------------------------------------------------------------------------------------

local function resolve(player: Player, s: Session, token: number, power: PowerDef)
	if s.token ~= token or sessions[player] ~= s then
		return
	end
	local character, humanoid, root = aliveCharacter(player)
	local team = TeamUtil.teamOf(player)
	if not inMatch(player) or not combatAllowed() then
		return
	end
	if not (character and humanoid and root and team) then
		return
	end
	-- The power works only while its melee is in hand: put away during the windup, it is called
	-- off (still spent, so a windup can't be used as a free feint).
	local held = heldPower(player)
	if held == nil or held.id ~= power.id then
		cancel(player, s, power)
		return
	end
	local params = geometry()
	local flat = flatLook(root)
	if power.shape == "Dash" then
		if carryingCore(character) then
			refund(player, s, power) -- picked the Core up during the windup: no dash, no cooldown
			return
		end
		resolveDash(player, power, character, humanoid, root, team, flat, params)
		return
	end
	local floor = floorAhead(root, flat, Powers.studs(power.impactAhead), params)
	if floor == nil then
		refund(player, s, power) -- mid-air or over a gap at the impact: no power, no cooldown
		return
	end
	if power.shape == "Circle" then
		resolveCircle(player, power, character, team, floor, flat, params)
	else
		resolveLine(player, s, token, power, character, team, floor, flat, params)
	end
end

local function onRequest(player: Player)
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
	local character, humanoid, root = aliveCharacter(player)
	local team = TeamUtil.teamOf(player)
	if not (character and humanoid and root and team) then
		return
	end
	local power = heldPower(player)
	if power == nil then
		return -- a melee that carries a power must be in hand
	end
	local t = now()
	if t < s.windupUntil or t < s.activeUntil or t < (s.readyAt[power.id] or 0) then
		return
	end
	if power.shape == "Dash" and carryingCore(character) then
		return
	end
	local params = geometry()
	local flat = flatLook(root)
	local floor = floorAhead(root, flat, Powers.studs(power.impactAhead), params)
	if floor == nil then
		return -- no floor, no power (and no cooldown)
	end

	-- Accepted.
	local shield = character:FindFirstChildOfClass("ForceField")
	if shield then
		shield:Destroy() -- like firing, using a power ends the spawn shield
	end
	s.token += 1
	local token = s.token
	s.lifePower = power.id
	s.readyAt[power.id] = t + power.cooldown
	s.windupUntil = t + power.windup
	s.activeUntil = s.windupUntil + power.activeSeconds
	publish(player, power.id, s)

	local origin = floor
	local direction = flat
	if power.shape == "Dash" then
		local feet = root.Position.Y - feetOffset(humanoid, root)
		origin = Vector3.new(root.Position.X, feet, root.Position.Z)
		direction = flat * Powers.studs(power.length or 0)
	elseif power.shape == "Line" then
		direction = flat * Powers.studs(power.length or 0)
	end
	fx(power, "windup", player, origin, direction, {})

	task.delay(power.windup, function()
		local ok, err = pcall(resolve, player, s, token, power)
		if not ok then
			warn("[Blackline] melee power failed:", err)
		end
	end)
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

-- The power a player's slot-3 melee carries, published for the HUD.
function MeleeAbilitySystem.refresh(player: Player)
	publish(player, slotPowerId(player), sessionOf(player))
end

-- Match reset: no windups, no cooldowns.
function MeleeAbilitySystem.reset()
	for player in sessions do
		clearPlayer(player, false)
	end
end

function MeleeAbilitySystem.init()
	Net.event("MeleeAbility").OnServerEvent:Connect(function(player: Player)
		local ok, err = pcall(onRequest, player)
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
			for player in sessions do
				clearPlayer(player, true)
			end
		end
	end)
end

return MeleeAbilitySystem
