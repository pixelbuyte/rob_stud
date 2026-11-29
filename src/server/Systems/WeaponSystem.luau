--!strict
-- BLACKLINE server weapons (replaces the CROSSWIRE single pulse blaster).
-- The server owns loadouts, the equipped slot, ammo, reload, accepted fire timing, hits,
-- damage, kills and the third-person weapon. Every number comes from Weapons/Registry.
--
-- Fire validation (per weapon): raw event cap, payload types, finite vectors, unit-ish
-- direction, shooter alive and on a team, origin within MaxOriginOffset of the server head
-- with a clear head -> origin segment, equip finished, not reloading, ammo left, a token
-- bucket at the weapon's rpm plus a long-run window cap.
--
-- Hit resolution: one server raycast per bullet or pellet against current match geometry
-- (teammates, cosmetics, runtime objects and dead bodies excluded). The first thing hit wins,
-- so walls, shutters and switches block shots. A client claim of a moving enemy is accepted only
-- if the claimed point lies on that ray, with nothing solid in front of it and nothing solid
-- between it and the target, and the target is within speed * ping + LagHitBase of it.
-- Shotgun pellets come from Spread.pellets with the client's seed, so both sides trace the same rays.
-- Melee: a server spherecast from the server head, rate-limited by the weapon's swing time.
--
-- Player flow (docs/blackline/FLOW_SPEC.md): a player is armed only while deployed
-- (FlowState "InMatch"; a Studio test that never set a FlowState also counts). Everyone else
-- spawns with empty hands (WeaponState weapons = {}, armed = false), keeps their preferred
-- loadout for the next deployment, and takes no weapon damage. SessionSystem can also flip a
-- living player with WeaponSystem.setArmed(player, armed).
--
-- Signals
--   Eliminated(shooterTeam, shooterName, victimTeam, attacker: Player | Model | nil,
--              victimCharacter: Model, victimPlayer: Player?)     on every elimination
--   Damaged(attacker: Player | Model | nil, victimCharacter: Model, victimPlayer: Player?,
--           amount: number)                                        health actually removed

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Types = require(Shared.Types)
local Validate = require(Shared.Util.Validate)
local Registry = require(Shared.Weapons.Registry)
local Spread = require(Shared.Weapons.Spread)
local MapSystem = require(script.Parent.MapSystem)
local SwitchSystem = require(script.Parent.SwitchSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local WorldWeapon = require(script.Parent.Parent.Weapons.WorldWeapon)

type Slot = Registry.Slot
type Def = Registry.Def

type Held = {
	def: Def,
	ammo: number,
	reloadEndsAt: number, -- os.clock(); 0 when not reloading
	reloadToken: number,
	tokens: number,
	tokenTime: number,
	recent: { number },
	lastSwing: number,
}

type PlayerState = {
	loadout: { [Slot]: string },
	held: { [Slot]: Held },
	armed: boolean,
	equipped: Slot,
	equipReadyAt: number,
	events: number,
	eventsAt: number,
	ackSeq: number,
	pitchCount: number,
	pitchWindow: number,
}

local WeaponSystem = {}
-- (shooterTeam: TeamName, shooterName: string, victimTeam: string, attacker: Player | Model | nil,
--  victimCharacter: Model, victimPlayer: Player?) on every elimination
WeaponSystem.Eliminated = Signal.new()
-- (attacker: Player | Model | nil, victimCharacter: Model, victimPlayer: Player?, amount: number)
WeaponSystem.Damaged = Signal.new()

-- Deployed players fight; everyone in HQ (or on the results screen) is unarmed and untouchable.
local function deployed(player: Player): boolean
	local flow = player:GetAttribute("FlowState")
	return flow == "InMatch" or (flow == nil and RunService:IsStudio())
end

-- Destruction / interaction hook, wired by the Environment services when they exist:
-- (part, damage, hitPosition, normal, attacker?)
type EnvironmentHook = (BasePart, number, Vector3, Vector3, Player?) -> ()
local environmentHook: EnvironmentHook? = nil

function WeaponSystem.setEnvironmentHook(hook: EnvironmentHook?)
	environmentHook = hook
end

function WeaponSystem.environmentHook(): EnvironmentHook?
	return environmentHook
end

-- Other systems (gadgets) can claim world hits first: return true to consume the hit.
type WorldHandler = (Instance, number) -> boolean
local worldHandlers: { WorldHandler } = {}

function WeaponSystem.addWorldHandler(handler: WorldHandler)
	table.insert(worldHandlers, handler)
end

local BURST: { [string]: number } = { Auto = 3, Semi = 2, Pump = 1.5, Melee = 1 }
local EQUIP_TOLERANCE = 0.12 -- seconds of network slack on equip timing

local states: { [Player]: PlayerState } = {}

local function newHeld(def: Def): Held
	return {
		def = def,
		ammo = def.magazine,
		reloadEndsAt = 0,
		reloadToken = 0,
		tokens = BURST[def.fireMode] or 1,
		tokenTime = os.clock(),
		recent = {},
		lastSwing = 0,
	}
end

local function freshHeld(loadout: { [Slot]: string }): { [Slot]: Held }
	local held: { [Slot]: Held } = {}
	for _, slot in Registry.SLOTS do
		local id = loadout[slot]
		local def = if id then Registry.get(id) else nil
		if def then
			held[slot] = newHeld(def)
		end
	end
	return held
end

local function stateOf(player: Player): PlayerState
	local state = states[player]
	if state == nil then
		local loadout = table.clone(Registry.StarterLoadout)
		local armed = deployed(player)
		state = {
			loadout = loadout,
			held = if armed then freshHeld(loadout) else {},
			armed = armed,
			equipped = "Primary",
			equipReadyAt = 0,
			events = 0,
			eventsAt = os.clock(),
			ackSeq = 0,
			pitchCount = 0,
			pitchWindow = os.clock(),
		}
		states[player] = state
	end
	return state
end

local function sendState(player: Player, state: PlayerState)
	local now = os.clock()
	local weapons = {}
	for slot, held in state.held do
		weapons[slot] = {
			id = held.def.id,
			ammo = held.ammo,
			reload = math.max(0, held.reloadEndsAt - now),
		}
	end
	Net.event("WeaponState"):FireClient(player, {
		equipped = state.equipped,
		ack = state.ackSeq,
		equipIn = math.max(0, state.equipReadyAt - now),
		weapons = weapons,
		armed = state.armed,
	})
end

local function cancelReload(held: Held)
	if held.reloadEndsAt > 0 then
		held.reloadToken += 1
		held.reloadEndsAt = 0
	end
end

local function startReload(player: Player, state: PlayerState, held: Held)
	local def = held.def
	if def.fireMode == "Melee" or held.reloadEndsAt > os.clock() or held.ammo >= def.magazine then
		return
	end
	held.reloadToken += 1
	local token = held.reloadToken
	held.reloadEndsAt = os.clock() + def.reloadSeconds
	sendState(player, state)
	task.delay(def.reloadSeconds, function()
		if states[player] == state and held.reloadToken == token then
			held.ammo = def.magazine
			held.reloadEndsAt = 0
			sendState(player, state)
		end
	end)
end

local function aliveCharacter(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if character == nil then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local head = character:FindFirstChild("Head")
	if humanoid and humanoid.Health > 0 and head and head:IsA("BasePart") then
		return character, humanoid, head
	end
	return nil, nil, nil
end

-- Exclude teammates (no friendly blocking), cosmetics, runtime objects and the shooter.
local function shotParams(shooterTeam: Types.TeamName, shooterCharacter: Model): RaycastParams
	local exclude: { Instance } = { MapSystem.refs.cosmetic, MapSystem.runtime, shooterCharacter }
	if not Config.Blaster.FriendlyFire then
		for _, other in Players:GetPlayers() do
			if other.Character and TeamUtil.teamOf(other) == shooterTeam then
				table.insert(exclude, other.Character)
			end
		end
		for _, npcFolder in { MapSystem.dummies, MapSystem.bots } do
			for _, npc in npcFolder:GetChildren() do
				if npc:GetAttribute("CrosswireTeam") == shooterTeam then
					table.insert(exclude, npc)
				end
			end
		end
	end
	-- Friendly drones never soak up shots.
	for _, drone in CollectionService:GetTagged("BlacklineDrone") do
		if drone:GetAttribute("Team") == shooterTeam then
			table.insert(exclude, drone)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.IgnoreWater = true
	return params
end

type Resolution = {
	position: Vector3,
	normal: Vector3,
	instance: Instance?,
	character: Model?,
	victim: Player?,
	victimTeam: Types.TeamName?,
}

local function resolve(shooter: Player?, shooterTeam: Types.TeamName, params: RaycastParams, origin: Vector3, direction: Vector3, range: number, claimedPart: any, claimedPos: any): Resolution
	local result: RaycastResult? = nil
	-- Bodies of eliminated players never soak up shots: skip them and cast again.
	for _ = 1, 4 do
		result = workspace:Raycast(origin, direction * range, params)
		if result == nil then
			break
		end
		local model = TeamUtil.resolveCharacter(result.Instance)
		local humanoid = if model then model:FindFirstChildOfClass("Humanoid") else nil
		if model and humanoid and humanoid.Health <= 0 then
			params:AddToFilter(model)
		else
			break
		end
	end
	local resultDistance = if result then (result.Position - origin).Magnitude else range

	-- 1) The authoritative ray hit a character first.
	if result then
		local model, victim, victimTeam = TeamUtil.resolveCharacter(result.Instance)
		if model then
			return { position = result.Position, normal = result.Normal, instance = result.Instance, character = model, victim = victim, victimTeam = victimTeam }
		end
	end

	-- 2) Lag-tolerant check of the client's claimed character hit.
	if typeof(claimedPart) == "Instance" and claimedPart:IsA("BasePart") and Validate.finiteVector3(claimedPos) then
		local model, victim, victimTeam = TeamUtil.resolveCharacter(claimedPart)
		local enemy = victimTeam ~= nil and (victimTeam ~= shooterTeam or Config.Blaster.FriendlyFire)
		if model and enemy then
			local humanoid = model:FindFirstChildOfClass("Humanoid")
			local root = model:FindFirstChild("HumanoidRootPart")
			local claimed = claimedPos :: Vector3
			local offRay, along = Validate.distanceToRay(origin, direction, claimed)
			if
				humanoid
				and humanoid.Health > 0
				and root
				and root:IsA("BasePart")
				and along > 0
				and along <= range
				and offRay <= Config.Blaster.ClaimRayTolerance
				and along <= resultDistance + 0.5 -- nothing solid in front of the claimed point
			then
				local okPing, ping = pcall(function()
					return (shooter :: Player):GetNetworkPing()
				end)
				local latency = (if okPing and typeof(ping) == "number" then ping else 0.15) + 0.1
				local allowance = math.min(Config.Blaster.LagHitMax, root.AssemblyLinearVelocity.Magnitude * latency + Config.Blaster.LagHitBase)
					+ (claimedPart :: BasePart).Size.Magnitude / 2
				local nearPart = ((claimedPart :: BasePart).Position - claimed).Magnitude <= allowance
				local toTarget = root.Position - claimed
				local covered = toTarget.Magnitude > 0.05 and workspace:Raycast(claimed, toTarget, MapSystem.geometryParams()) ~= nil
				if nearPart and not covered then
					return { position = claimed, normal = -direction, instance = claimedPart, character = model, victim = victim, victimTeam = victimTeam }
				end
			end
		end
	end

	-- 3) Geometry, a switch, or nothing.
	if result then
		return { position = result.Position, normal = result.Normal, instance = result.Instance }
	end
	return { position = origin + direction * range, normal = -direction }
end

local function confirm(shooter: Player?, kind: Types.HitKind)
	if shooter then
		Net.event("HitConfirm"):FireClient(shooter, kind)
	end
end

-- Applies damage to one character. Returns nothing; sends hit confirms and kill events.
-- `attackerModel` is the shooting bot's model when there is no shooting Player.
local function damageCharacter(shooter: Player?, shooterName: string, shooterTeam: Types.TeamName, origin: Vector3, character: Model, victim: Player?, victimTeam: Types.TeamName?, amount: number, attackerModel: Model?)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return
	end
	if victimTeam == shooterTeam and not Config.Blaster.FriendlyFire then
		return
	end
	-- Players and bots only take damage during live play; Studio dummies always do (practice).
	if (victim or character:GetAttribute("CrosswireBot")) and not State.isCombatLive() then
		return
	end
	-- Nobody outside the match (HQ, results) can be hurt, wherever they stand.
	if victim and not deployed(victim) then
		return
	end
	if character:FindFirstChildOfClass("ForceField") then
		confirm(shooter, "Shielded")
		return
	end
	local before = humanoid.Health
	humanoid:TakeDamage(amount)
	local dealt = before - math.max(humanoid.Health, 0)
	local attacker: (Player | Model)? = if shooter then shooter else attackerModel
	if dealt > 0 then
		WeaponSystem.Damaged:Fire(attacker, character, victim, dealt)
	end
	if victim then
		Net.event("Damaged"):FireClient(victim, origin)
	end
	if humanoid.Health <= 0 then
		confirm(shooter, "Eliminated")
		local victimName = if victim then victim.DisplayName else character.Name
		Net.event("KillFeed"):FireAllClients(shooterName, shooterTeam, victimName, victimTeam or "")
		WeaponSystem.Eliminated:Fire(shooterTeam, shooterName, victimTeam or "", attacker, character, victim)
	else
		confirm(shooter, "Hit")
	end
end

-- World hits: switches, then the environment (destructibles, glass, props).
local function hitWorld(shooter: Player?, hit: Resolution, amount: number, switched: { boolean })
	local instance = hit.instance
	if instance == nil then
		return
	end
	for _, handler in worldHandlers do
		if handler(instance, amount) then
			confirm(shooter, "Hit")
			return
		end
	end
	if not switched[1] then
		local switchId = SwitchSystem.switchIdOf(instance)
		if switchId then
			switched[1] = true
			if SwitchSystem.tryActivate(switchId, shooter) then
				confirm(shooter, "Switch")
			end
			return
		end
	end
	local hook = environmentHook
	if hook and instance:IsA("BasePart") then
		hook(instance, amount, hit.position, hit.normal, shooter)
	end
end

local function broadcastShot(except: Player?, shooterInstance: Instance, origin: Vector3, hits: { Vector3 }, team: Types.TeamName, weaponId: string)
	local fx = Net.unreliable("ShotFx")
	local payload: any = if #hits == 1 then hits[1] else hits
	for _, other in Players:GetPlayers() do
		if other ~= except then
			fx:FireClient(other, shooterInstance, origin, payload, team, weaponId)
		end
	end
end

-- Fires one trigger pull: every pellet traced, damage summed per character, one confirm each.
local function firePull(shooter: Player?, shooterName: string, shooterTeam: Types.TeamName, character: Model, def: Def, origin: Vector3, direction: Vector3, seed: number, aiming: boolean, claimedPart: any, claimedPos: any): { Vector3 }
	local directions = if def.pellets > 1
		then Spread.pellets(direction, def.pellets, if aiming then def.spreadAds else def.spreadHip, seed)
		else { direction }
	local params = shotParams(shooterTeam, character)
	local totals: { [Model]: number } = {}
	local victims: { [Model]: { victim: Player?, team: Types.TeamName? } } = {}
	local positions: { Vector3 } = {}
	local switched = { false }
	for _, dir in directions do
		local hit = resolve(shooter, shooterTeam, params, origin, dir, def.range, claimedPart, claimedPos)
		table.insert(positions, hit.position)
		local distance = (hit.position - origin).Magnitude
		local amount = Registry.damageAt(def, distance)
		local target = hit.character
		if target then
			local head = hit.instance and hit.instance.Name == "Head"
			totals[target] = (totals[target] or 0) + amount * (if head then def.headMultiplier else 1)
			victims[target] = { victim = hit.victim, team = hit.victimTeam }
		else
			hitWorld(shooter, hit, amount, switched)
		end
	end
	for target, amount in totals do
		local info = victims[target]
		damageCharacter(shooter, shooterName, shooterTeam, origin, target, info.victim, info.team, math.floor(amount + 0.5))
	end
	return positions
end

-- Bots fire through the same resolution and damage rules as players. The caller (BotSystem)
-- owns the bot's cadence, magazine and reload.
function WeaponSystem.npcFire(shooterModel: Model, shooterTeam: Types.TeamName, origin: Vector3, direction: Vector3): Instance?
	if not State.isCombatLive() or direction.Magnitude < 0.01 then
		return nil
	end
	local def = Registry.require(Registry.BotWeapon)
	local dir = direction.Unit
	local shield = shooterModel:FindFirstChildOfClass("ForceField")
	if shield then
		shield:Destroy()
	end
	local params = shotParams(shooterTeam, shooterModel)
	local hit = resolve(nil, shooterTeam, params, origin, dir, def.range, nil, nil)
	local amount = Registry.damageAt(def, (hit.position - origin).Magnitude)
	if hit.character then
		local head = hit.instance and hit.instance.Name == "Head"
		damageCharacter(nil, shooterModel.Name, shooterTeam, origin, hit.character, hit.victim, hit.victimTeam, math.floor(amount * (if head then def.headMultiplier else 1) + 0.5), shooterModel)
	else
		hitWorld(nil, hit, amount, { false })
	end
	broadcastShot(nil, shooterModel, origin, { hit.position }, shooterTeam, def.id)
	return hit.instance
end

local function validOrigin(origin: any, head: BasePart): boolean
	if not Validate.finiteVector3(origin) then
		return false
	end
	local offset = (origin :: Vector3) - head.Position
	if offset.Magnitude > Config.Blaster.MaxOriginOffset then
		return false
	end
	-- The origin may not sit on the far side of a wall or shutter from the head.
	if offset.Magnitude > 0.05 then
		local params = MapSystem.geometryParams()
		-- Gadgets (recon drones) are queryable so shots can hit them in the main resolve, but they
		-- are not walls: an enemy drone hovering in front of a face must not void that player's shots.
		local gadgets = workspace:FindFirstChild("BlacklineGadgets")
		if gadgets then
			params:AddToFilter(gadgets)
		end
		if workspace:Raycast(head.Position, offset, params) then
			return false
		end
	end
	return true
end

local function unitDirection(direction: any): Vector3?
	if not Validate.finiteVector3(direction) then
		return nil
	end
	local magnitude = (direction :: Vector3).Magnitude
	if magnitude < 0.5 or magnitude > 1.5 then
		return nil
	end
	return (direction :: Vector3) / magnitude
end

local function removeShield(character: Model)
	local shield = character:FindFirstChildOfClass("ForceField")
	if shield then
		shield:Destroy()
	end
end

local function processFire(player: Player, state: PlayerState, origin: any, direction: any, seed: any, aiming: any, claimedPart: any, claimedPos: any)
	local dir = unitDirection(direction)
	local character, _, head = aliveCharacter(player)
	local shooterTeam = TeamUtil.teamOf(player)
	if not (dir and character and head and shooterTeam and validOrigin(origin, head)) then
		return
	end
	local held = state.held[state.equipped]
	if held == nil then
		return
	end
	local def = held.def
	if def.fireMode == "Melee" then
		return
	end
	local now = os.clock()
	if now < state.equipReadyAt - EQUIP_TOLERANCE or held.reloadEndsAt > now then
		return
	end
	if held.ammo <= 0 then
		startReload(player, state, held)
		return
	end
	local rate = def.rpm / 60
	local burst = BURST[def.fireMode] or 1
	held.tokens = math.min(burst, held.tokens + (now - held.tokenTime) * rate)
	held.tokenTime = now
	if held.tokens < 1 then
		return
	end
	-- Long-run cap: bursts after a network stall are fine, a sustained faster rate is not.
	local window = Config.Blaster.RateWindowSeconds
	local recent = held.recent
	while #recent > 0 and now - recent[1] > window do
		table.remove(recent, 1)
	end
	if #recent >= math.max(1, rate * (window + Config.Blaster.RateWindowSlack)) then
		return
	end
	table.insert(recent, now)
	held.tokens -= 1
	held.ammo -= 1
	removeShield(character)

	local pelletSeed = if Validate.finiteNumber(seed) then math.floor(seed :: number) % 65536 else 0
	local positions = firePull(player, player.DisplayName, shooterTeam, character, def, origin :: Vector3, dir, pelletSeed, aiming == true, claimedPart, claimedPos)
	broadcastShot(player, player, origin :: Vector3, positions, shooterTeam, def.id)
	if held.ammo <= 0 then
		startReload(player, state, held)
	end
end

local function countEvent(state: PlayerState): boolean
	local now = os.clock()
	if now - state.eventsAt >= 1 then
		state.eventsAt = now
		state.events = 0
	end
	state.events += 1
	return state.events <= Config.Blaster.MaxEventsPerSecond
end

local function onFire(player: Player, seq: any, origin: any, direction: any, seed: any, aiming: any, claimedPart: any, claimedPos: any)
	local state = stateOf(player)
	if not countEvent(state) or not Validate.finiteNumber(seq) then
		return -- flood or junk: no work, no reply
	end
	state.ackSeq = math.max(state.ackSeq, math.floor(seq))
	processFire(player, state, origin, direction, seed, aiming, claimedPart, claimedPos)
	sendState(player, state) -- acks rejected shots too, so the client's prediction settles
end

local function onMelee(player: Player, direction: any)
	local state = stateOf(player)
	if not countEvent(state) then
		return
	end
	local dir = unitDirection(direction)
	local character, _, head = aliveCharacter(player)
	local shooterTeam = TeamUtil.teamOf(player)
	local held = state.held[state.equipped]
	if not (dir and character and head and shooterTeam and held and held.def.melee) then
		return
	end
	local stats = held.def.melee :: Registry.MeleeStats
	local now = os.clock()
	if now < state.equipReadyAt - EQUIP_TOLERANCE or now - held.lastSwing < stats.swingSeconds * 0.85 then
		return
	end
	held.lastSwing = now
	removeShield(character)
	local params = shotParams(shooterTeam, character)
	local result = workspace:Spherecast(head.Position, stats.radius, dir * stats.range, params)
	if result == nil then
		return
	end
	local model, victim, victimTeam = TeamUtil.resolveCharacter(result.Instance)
	if model then
		damageCharacter(player, player.DisplayName, shooterTeam, head.Position, model, victim, victimTeam, held.def.damage)
	else
		hitWorld(player, { position = result.Position, normal = result.Normal, instance = result.Instance }, held.def.damage, { false })
	end
end

local function onReload(player: Player)
	local state = stateOf(player)
	if not countEvent(state) then
		return
	end
	local character = aliveCharacter(player)
	local held = state.held[state.equipped]
	if character and held then
		startReload(player, state, held)
	end
end

local function equip(player: Player, state: PlayerState, slot: Slot)
	local held = state.held[slot]
	if held == nil then
		return
	end
	local current = state.held[state.equipped]
	if current then
		cancelReload(current)
	end
	state.equipped = slot
	state.equipReadyAt = os.clock() + held.def.equipSeconds
	local character = aliveCharacter(player)
	if character then
		WorldWeapon.attach(character, held.def)
	end
end

local function onEquip(player: Player, slot: any)
	local state = stateOf(player)
	if not countEvent(state) or not Registry.isSlot(slot) then
		return
	end
	if state.equipped == slot or aliveCharacter(player) == nil then
		sendState(player, state)
		return
	end
	equip(player, state, slot :: Slot)
	sendState(player, state)
end

local function onAimPitch(player: Player, pitch: any)
	local state = stateOf(player)
	local now = os.clock()
	if now - state.pitchWindow >= 1 then
		state.pitchWindow = now
		state.pitchCount = 0
	end
	state.pitchCount += 1
	if state.pitchCount > 25 or not Validate.finiteNumber(pitch) then
		return
	end
	local character = player.Character
	if character then
		local clamped = math.clamp(pitch :: number, -1.4, 1.4)
		local previous = character:GetAttribute("AimPitch")
		if typeof(previous) ~= "number" or math.abs(previous - clamped) > 0.015 then
			character:SetAttribute("AimPitch", math.floor(clamped * 200 + 0.5) / 200)
		end
	end
end

-- Puts a weapon in one of the player's loadout slots (loadout screen, dev tests) and equips it.
-- An unarmed player (HQ, results) only gets the slot preference; the weapon comes on deployment.
function WeaponSystem.setLoadout(player: Player, id: string): boolean
	local def = Registry.get(id)
	if def == nil then
		return false
	end
	local state = stateOf(player)
	state.loadout[def.slot] = id
	if not state.armed then
		sendState(player, state)
		return true
	end
	state.held[def.slot] = newHeld(def)
	local character = aliveCharacter(player)
	if character then
		state.equipped = def.slot
		state.equipReadyAt = os.clock() + def.equipSeconds
		WorldWeapon.attach(character, def)
	end
	sendState(player, state)
	return true
end

-- The loadout screen: this weapon is used from the next spawn on (the current life keeps its
-- weapons, so a mid-fight pick can't refill a magazine). Returns false for an unknown id or a
-- weapon that doesn't belong in that slot.
function WeaponSystem.setPreferred(player: Player, slot: Registry.Slot, id: string): boolean
	local def = Registry.get(id)
	if def == nil or def.slot ~= slot then
		return false
	end
	stateOf(player).loadout[slot] = id
	return true
end

function WeaponSystem.equippedDef(player: Player): Def?
	local state = states[player]
	local held = if state then state.held[state.equipped] else nil
	return if held then held.def else nil
end

-- Arms (fresh magazines from the preferred loadout, Primary in hand) or disarms a player.
-- Spawning does this on its own from FlowState; SessionSystem calls it for living characters.
function WeaponSystem.setArmed(player: Player, armed: boolean)
	local state = stateOf(player)
	state.armed = armed
	for _, held in state.held do
		cancelReload(held)
	end
	state.held = if armed then freshHeld(state.loadout) else {}
	state.equipped = "Primary"
	state.equipReadyAt = os.clock()
	local character = player.Character
	if character then
		local primary = state.held.Primary
		if armed and primary and aliveCharacter(player) then
			WorldWeapon.attach(character, primary.def)
		else
			WorldWeapon.remove(character)
			CollectionService:RemoveTag(character, WorldWeapon.TAG)
		end
	end
	sendState(player, state)
end

function WeaponSystem.isArmed(player: Player): boolean
	local state = states[player]
	return state ~= nil and state.armed
end

function WeaponSystem.init()
	Net.event("WeaponFire").OnServerEvent:Connect(onFire)
	Net.event("WeaponMelee").OnServerEvent:Connect(onMelee)
	Net.event("WeaponReload").OnServerEvent:Connect(onReload)
	Net.event("WeaponEquip").OnServerEvent:Connect(onEquip)
	Net.unreliable("AimPitch").OnServerEvent:Connect(onAimPitch)
	TeamSystem.CharacterSpawned:Connect(function(player: Player, _character: Model)
		-- Every new life starts from the flow state: weapons on the arena, empty hands in HQ.
		WeaponSystem.setArmed(player, deployed(player))
	end)
	TeamSystem.CharacterDied:Connect(function(_player: Player, character: Model)
		CollectionService:RemoveTag(character, WorldWeapon.TAG)
	end)
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)
end

return WeaponSystem
