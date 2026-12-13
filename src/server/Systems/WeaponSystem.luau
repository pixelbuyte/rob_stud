--!strict
-- BLACKLINE server weapons (replaces the CROSSWIRE single pulse blaster).
-- The server owns loadouts, the equipped slot, ammo, reload, accepted fire timing, hits,
-- damage, kills and the third-person weapon. Every number comes from Weapons/Registry.
--
-- Fire validation (per weapon): raw event cap, payload types, finite vectors, unit-ish
-- direction, shooter alive and on a team, origin within MaxOriginOffset of the server head
-- with a clear head -> origin segment, the client's slot (optional last argument of WeaponFire
-- and WeaponReload) matching the slot in hand, equip finished, not reloading, ammo left, a token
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
-- Quickbar (docs/blackline/EQUIPMENT_SPEC.md section 2): WeaponEquip(slot) with slot Primary,
-- Secondary, Melee or "Gadget". "Gadget" prepares Equipped_Gadget1: it is held in hand (no
-- weapon fire, melee or reload while it is), the client uses it with GadgetUse, and GadgetSystem
-- calls WeaponSystem.gadgetUsed after a successful use, which brings the previous weapon back.
-- Equipping never fires. Every weapon keeps its magazine and reserve while it is put away; a
-- reload moves rounds from reserve to magazine, a respawn refills both.
-- Switching is allowed at any moment (no reload or busy lock): it cancels the old weapon's reload
-- (the magazine stays as it was) and the new item can fire after Config.CombatCore.EquipDelay
-- (per category). WeaponEquip(slot, seq?): seq (finite, optional) is echoed back as equipAck, so
-- the client knows which of its requests a WeaponState answers. A switch away from the melee while
-- its power winds up (PowerWindupUntil, MeleeAbilitySystem) is accepted at once but applied just
-- after the windup, so the power still resolves and its cooldown is not lost; WeaponState already
-- reports the slot being switched to, and the new item's equip delay counts from the request.
-- WeaponState({ equipped, ack, equipAck, equipIn, armed, gadget = id?, weapons = { [slot] = { id,
-- ammo, reserve, reload } } }).
--
-- Crouch (section 8): CrouchState(on) sets the character attribute "Crouching" while the player is
-- deployed and alive; it clears on death, a new character and leaving the match. Every client poses
-- crouched characters (CharacterRigController).
--
-- Other systems: WeaponSystem.damage(attacker, victim, amount, sourceId) applies damage through the
-- same path as shots (melee powers).
-- [Creator] (docs/blackline/CREATOR_MODE.md 5.1) setDamageModifier(fn) lets Creator/Targeting scale or
-- cancel every hit after the ForceField check (Shielded, dodge i-frames, OneShot, creator powers;
-- bypass skips rider armor and the revive down). A frozen player (FrozenUntil) can't shoot, reload or
-- swing and a frozen bot holds fire; a Betrayed bot's shots can hit its own team. heldAmmo /
-- setHeldAmmo read and write one slot's magazine and reserve (Creator/Equip live swaps).
--
-- Signals
--   Eliminated(shooterTeam, shooterName, victimTeam, attacker: Player | Model | nil,
--              victimCharacter: Model, victimPlayer: Player?, weaponId: string?)   on every
--              elimination; weaponId = the gun / melee def id, or the WeaponSystem.damage sourceId
--              (melee power, drone, vehicle ...); nil for hazards
--   Damaged(attacker: Player | Model | nil, victimCharacter: Model, victimPlayer: Player?,
--           amount: number)                                        health actually removed
--   CombatContact(attacker, victimCharacter, victimPlayer?, absorbed)   a hit rider armor soaked
--           completely (no Damaged); still combat for LoadoutSystem's out-of-combat clock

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
local Gadgets = require(Shared.Weapons.Gadgets)
local Registry = require(Shared.Weapons.Registry)
local Spread = require(Shared.Weapons.Spread)
local MapSystem = require(script.Parent.MapSystem)
local SwitchSystem = require(script.Parent.SwitchSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local WorldWeapon = require(script.Parent.Parent.Weapons.WorldWeapon)

type Slot = Registry.Slot
type HandSlot = Registry.HandSlot
type Def = Registry.Def

type Held = {
	def: Def,
	ammo: number,
	reserve: number,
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
	equipped: HandSlot,
	lastWeapon: Slot, -- the weapon a used (or put away) gadget hands back to
	equipReadyAt: number,
	equipAck: number, -- latest WeaponEquip seq handled (echoed in WeaponState)
	deferredSlot: HandSlot?, -- a switch accepted during a melee power windup, applied after it
	deferredAt: number, -- os.clock() of that request (its equip delay counts from here)
	deferToken: number,
	events: number,
	eventsAt: number,
	ackSeq: number,
	pitchCount: number,
	pitchWindow: number,
	crouchCount: number,
	crouchWindow: number,
}

local WeaponSystem = {}
-- (shooterTeam: TeamName, shooterName: string, victimTeam: string, attacker: Player | Model | nil,
--  victimCharacter: Model, victimPlayer: Player?) on every elimination
WeaponSystem.Eliminated = Signal.new()
-- (attacker: Player | Model | nil, victimCharacter: Model, victimPlayer: Player?, amount: number)
WeaponSystem.Damaged = Signal.new()
-- [Creator] (attacker: Player | Model | nil, victimCharacter: Model, victimPlayer: Player?, absorbed: number)
-- a hit rider armor soaked completely: no health removed (so no Damaged, no stats), but it is still
-- combat (LoadoutSystem's D17 out-of-combat clock).
WeaponSystem.CombatContact = Signal.new()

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

-- Revival hook (ReviveSystem): (character, victimPlayer) -> true when a lethal hit downed them instead.
local downHook: ((Model, Player?) -> boolean)? = nil
function WeaponSystem.setDownHook(hook: ((Model, Player?) -> boolean)?)
	downHook = hook
end

-- [Creator] Damage modifier (registered by Creator/Targeting, docs/blackline/CREATOR_MODE.md 5.1):
-- (attacker Player or nil, victim character, damage, weaponId, attackerModel = the shooting bot's
-- model when there is no shooting Player) -> (damage, bypass). 0 cancels the hit (Shielded, dodge
-- i-frames); bypass = true skips rider armor and the revive down (creator powers, OneShot).
export type DamageModifier = (attacker: Player?, victim: Model, damage: number, weaponId: string?, attackerModel: Model?) -> (number, boolean)
local damageModifier: DamageModifier? = nil
function WeaponSystem.setDamageModifier(fn: DamageModifier?)
	damageModifier = fn
end

function WeaponSystem.environmentHook(): EnvironmentHook?
	return environmentHook
end

-- Other systems (gadgets) can claim world hits first: return true to consume the hit.
-- [RoofGnawer] The third argument is the validated shooter (nil for bot bullets); handlers that
-- don't need it can take two parameters.
type WorldHandler = (Instance, number, Player?) -> boolean
local worldHandlers: { WorldHandler } = {}

function WeaponSystem.addWorldHandler(handler: WorldHandler)
	table.insert(worldHandlers, handler)
end

local BURST: { [string]: number } = { Auto = 3, Semi = 2, Pump = 1.5, Melee = 1 }
local EQUIP_TOLERANCE = 0.12 -- seconds of network slack on equip timing
-- Most a deferred switch waits (a power windup is under a second; a bad attribute can't hold it).
local DEFER_MAX = 2

-- Seconds before a newly drawn weapon can fire (Config.CombatCore.EquipDelay by category).
local function equipDelayOf(def: Def): number
	return Config.CombatCore.EquipDelay[def.category] or Config.CombatCore.EquipDelayDefault
end

local states: { [Player]: PlayerState } = {}

-- Shots the bucket lets through back to back. A bolt action (slow Semi) never gets a double.
local function burstOf(def: Def): number
	if def.fireMode == "Semi" and def.rpm <= 60 then
		return 1
	end
	return BURST[def.fireMode] or 1
end

local function newHeld(def: Def): Held
	return {
		def = def,
		ammo = def.magazine,
		reserve = Registry.reserveOf(def),
		reloadEndsAt = 0,
		reloadToken = 0,
		tokens = burstOf(def),
		tokenTime = os.clock(),
		recent = {},
		lastSwing = 0,
	}
end

-- The weapon in hand, or nil while the gadget (slot 4) is prepared.
local function heldNow(state: PlayerState): Held?
	local equipped = state.equipped
	if equipped == "Gadget" then
		return nil
	end
	return state.held[equipped :: Slot]
end

-- The gadget slot 4 holds for this player (Equipped_Gadget1), or nil when it's empty.
local function preparedGadget(player: Player): string?
	return Gadgets.equippedId(player, "Gadget1")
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
			lastWeapon = "Primary",
			equipReadyAt = 0,
			equipAck = 0,
			deferredSlot = nil,
			deferredAt = 0,
			deferToken = 0,
			events = 0,
			eventsAt = os.clock(),
			ackSeq = 0,
			pitchCount = 0,
			pitchWindow = os.clock(),
			crouchCount = 0,
			crouchWindow = os.clock(),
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
			reserve = held.reserve,
			reload = math.max(0, held.reloadEndsAt - now),
		}
	end
	Net.event("WeaponState"):FireClient(player, {
		equipped = state.deferredSlot or state.equipped, -- a deferred switch is already accepted
		ack = state.ackSeq,
		equipAck = state.equipAck,
		equipIn = math.max(0, state.equipReadyAt - now),
		weapons = weapons,
		armed = state.armed,
		gadget = if state.armed then preparedGadget(player) else nil,
	})
end

local function cancelReload(held: Held)
	if held.reloadEndsAt > 0 then
		held.reloadToken += 1
		held.reloadEndsAt = 0
	end
end

-- A reload moves rounds from the reserve into the magazine; nothing to move, no reload.
local function startReload(player: Player, state: PlayerState, held: Held)
	local def = held.def
	if def.fireMode == "Melee" or held.reloadEndsAt > os.clock() or held.ammo >= def.magazine or held.reserve <= 0 then
		return
	end
	held.reloadToken += 1
	local token = held.reloadToken
	held.reloadEndsAt = os.clock() + def.reloadSeconds
	sendState(player, state)
	task.delay(def.reloadSeconds, function()
		if states[player] == state and held.reloadToken == token then
			local moved = math.clamp(def.magazine - held.ammo, 0, held.reserve)
			held.ammo += moved
			if not Registry.unlimitedReserve() then
				held.reserve -= moved
			end
			held.reloadEndsAt = 0
			sendState(player, state)
		end
	end)
end

-- [Creator] StatusSystem "Frozen" (FrozenUntil, server time) on a character or bot model.
local function isFrozen(model: Model): boolean
	local t = model:GetAttribute("FrozenUntil")
	return typeof(t) == "number" and t > workspace:GetServerTimeNow()
end

local function aliveCharacter(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if character == nil then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local head = character:FindFirstChild("Head")
	-- A downed player (ReviveSystem) can't shoot, reload or swing.
	-- [Bellvine] Neither can a player held in Bellvine's root cage (BellvineSystem sets BellvineHeld).
	-- [Creator] Nor a frozen player (StatusSystem "Frozen").
	if humanoid and humanoid.Health > 0 and head and head:IsA("BasePart") and not character:GetAttribute("Downed") and not character:GetAttribute("BellvineHeld") and not isFrozen(character) then
		return character, humanoid, head
	end
	return nil, nil, nil
end

-- Exclude teammates (no friendly blocking), cosmetics, runtime objects and the shooter.
-- [Creator] A Betrayed bot (Creator/Targeting) fights its own team, so its teammates stay hittable.
local function shotParams(shooterTeam: Types.TeamName, shooterCharacter: Model, betrayed: boolean?): RaycastParams
	local exclude: { Instance } = { MapSystem.refs.cosmetic, MapSystem.runtime, shooterCharacter }
	if not Config.Blaster.FriendlyFire and not betrayed then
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

-- Applies damage to one character; sends hit confirms and kill events. Returns true when health
-- was actually removed. `attackerModel` is the shooting bot's model when there is no shooting Player.
local function damageCharacter(shooter: Player?, shooterName: string, shooterTeam: Types.TeamName, origin: Vector3, character: Model, victim: Player?, victimTeam: Types.TeamName?, amount: number, attackerModel: Model?, ignoreTeam: boolean?, weaponId: string?): boolean
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return false
	end
	if not ignoreTeam and victimTeam == shooterTeam and not Config.Blaster.FriendlyFire then
		return false
	end
	-- Players and bots only take damage during live play; Studio dummies always do (practice).
	if (victim or character:GetAttribute("CrosswireBot")) and not State.isCombatLive() then
		return false
	end
	-- Nobody outside the match (HQ, results) can be hurt, wherever they stand.
	if victim and not deployed(victim) then
		return false
	end
	if character:FindFirstChildOfClass("ForceField") then
		confirm(shooter, "Shielded")
		return false
	end
	-- [Creator] Damage modifier (Targeting): Shielded and dodge i-frames cancel the hit; creator powers
	-- and OneShot set bypass, which skips rider armor and the revive down below.
	local bypass = false
	local modifier = damageModifier
	if modifier then
		local ok, n, b = pcall(modifier, shooter, character, amount, weaponId, attackerModel)
		if ok and typeof(n) == "number" and Validate.finiteNumber(n) then
			amount = math.max(0, n)
			bypass = b == true
		end
		if amount <= 0 then
			confirm(shooter, "Shielded")
			return false
		end
	end
	-- A downed player (ReviveSystem) is finished by any hit; their elimination was credited at the down.
	if character:GetAttribute("Downed") then
		character:SetAttribute("Downed", nil)
		humanoid.Health = 0
		confirm(shooter, "Eliminated")
		return true
	end
	-- NIGHTSHIFT rider armor (VehicleSystem sets "Armor" while riding) soaks damage before health.
	-- [Creator] Not for a bypass hit (creator power / OneShot).
	if not bypass then
		local armor = character:GetAttribute("Armor")
		if typeof(armor) == "number" and armor > 0 then
			local absorbed = math.min(armor, amount)
			character:SetAttribute("Armor", armor - absorbed)
			amount -= absorbed
			if amount <= 0 then
				if absorbed > 0 then
					WeaponSystem.CombatContact:Fire(if shooter then shooter else attackerModel, character, victim, absorbed)
				end
				if victim then
					Net.event("Damaged"):FireClient(victim, origin)
				end
				confirm(shooter, "Hit")
				return true
			end
		end
	end
	local before = humanoid.Health
	-- Lethal on a player with a teammate up: down them instead (the elimination still counts now).
	-- [Creator] A bypass hit is lethal through the revive down.
	local downed = not bypass and before - amount <= 0 and downHook ~= nil and downHook(character, victim)
	if not downed then
		humanoid:TakeDamage(amount)
	end
	local dealt = before - math.max(humanoid.Health, 0)
	local attacker: (Player | Model)? = if shooter then shooter else attackerModel
	if dealt > 0 then
		WeaponSystem.Damaged:Fire(attacker, character, victim, dealt)
	end
	if victim then
		Net.event("Damaged"):FireClient(victim, origin)
	end
	if humanoid.Health <= 0 or downed then
		confirm(shooter, "Eliminated")
		local victimName = if victim then victim.DisplayName else character.Name
		Net.event("KillFeed"):FireAllClients(shooterName, shooterTeam, victimName, victimTeam or "")
		WeaponSystem.Eliminated:Fire(shooterTeam, shooterName, victimTeam or "", attacker, character, victim, weaponId)
	else
		confirm(shooter, "Hit")
	end
	return dealt > 0
end

-- World hits: switches, then the environment (destructibles, glass, props).
local function hitWorld(shooter: Player?, hit: Resolution, amount: number, switched: { boolean })
	local instance = hit.instance
	if instance == nil then
		return
	end
	for _, handler in worldHandlers do
		if handler(instance, amount, shooter) then -- [RoofGnawer] shooter passed for damage credit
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
		damageCharacter(shooter, shooterName, shooterTeam, origin, target, info.victim, info.team, math.floor(amount + 0.5), nil, nil, def.id)
	end
	return positions
end

-- Bots fire through the same resolution and damage rules as players. The caller (BotSystem)
-- owns the bot's cadence, magazine and reload.
function WeaponSystem.npcFire(shooterModel: Model, shooterTeam: Types.TeamName, origin: Vector3, direction: Vector3): Instance?
	if not State.isCombatLive() or direction.Magnitude < 0.01 then
		return nil
	end
	-- [Creator] A frozen bot holds fire; a Betrayed bot (Creator/Targeting) can hit its own team.
	if isFrozen(shooterModel) then
		return nil
	end
	local betrayed = shooterModel:GetAttribute("Betrayed") == true
	local def = Registry.require(Registry.BotWeapon)
	local dir = direction.Unit
	-- Firing ends the spawn shield, not the Phase Dash's short invulnerability ("BlacklinePhase").
	for _, child in shooterModel:GetChildren() do
		if child:IsA("ForceField") and child.Name ~= "BlacklinePhase" then
			child:Destroy()
		end
	end
	local params = shotParams(shooterTeam, shooterModel, betrayed)
	local hit = resolve(nil, shooterTeam, params, origin, dir, def.range, nil, nil)
	local amount = Registry.damageAt(def, (hit.position - origin).Magnitude)
	if hit.character then
		local head = hit.instance and hit.instance.Name == "Head"
		damageCharacter(nil, shooterModel.Name, shooterTeam, origin, hit.character, hit.victim, hit.victimTeam, math.floor(amount * (if head then def.headMultiplier else 1) + 0.5), shooterModel, if betrayed then true else nil, def.id)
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

-- The spawn shield. The Phase Dash's short invulnerability ("BlacklinePhase", Powers.PhaseShieldName)
-- is not a spawn shield: attacking doesn't end it.
local function removeShield(character: Model)
	for _, child in character:GetChildren() do
		if child:IsA("ForceField") and child.Name ~= "BlacklinePhase" then
			child:Destroy()
		end
	end
end

local function processFire(player: Player, state: PlayerState, origin: any, direction: any, seed: any, aiming: any, claimedPart: any, claimedPos: any, slot: any)
	local dir = unitDirection(direction)
	local character, _, head = aliveCharacter(player)
	local shooterTeam = TeamUtil.teamOf(player)
	if not (dir and character and head and shooterTeam and validOrigin(origin, head)) then
		return
	end
	-- [RoofGnawer] The dragon's rider attacks only with Flame Burst (RoofGnawerSystem sets DragonRider).
	if character:GetAttribute("DragonRider") then
		return
	end
	-- The slot the client fired from (optional): a shot meant for another weapon than the one the
	-- server has in hand (a switch still deferred, or dropped as a flood) is refused, never spent
	-- from the wrong magazine.
	if slot ~= nil and slot ~= state.equipped then
		return
	end
	local held = heldNow(state)
	if held == nil then
		return -- empty hands, or the gadget is prepared (it fires through GadgetUse)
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
	local burst = burstOf(def)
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

local function onFire(player: Player, seq: any, origin: any, direction: any, seed: any, aiming: any, claimedPart: any, claimedPos: any, slot: any)
	local state = stateOf(player)
	if not countEvent(state) or not Validate.finiteNumber(seq) then
		return -- flood or junk: no work, no reply
	end
	state.ackSeq = math.max(state.ackSeq, math.floor(seq))
	processFire(player, state, origin, direction, seed, aiming, claimedPart, claimedPos, slot)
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
	local held = heldNow(state)
	if not (dir and character and head and shooterTeam and held and held.def.melee) then
		return
	end
	if character:GetAttribute("DragonRider") then
		return -- [RoofGnawer] no melee swings from the dragon's saddle either
	end
	local stats = held.def.melee :: Registry.MeleeStats
	local now = os.clock()
	if now < state.equipReadyAt - EQUIP_TOLERANCE or now - held.lastSwing < stats.swingSeconds * 0.85 then
		return
	end
	held.lastSwing = now
	-- Every client plays the third-person swing from this (CharacterRigController).
	character:SetAttribute("MeleeSwingAt", workspace:GetServerTimeNow())
	removeShield(character)
	local params = shotParams(shooterTeam, character)
	local result = workspace:Spherecast(head.Position, stats.radius, dir * stats.range, params)
	if result == nil then
		return
	end
	local model, victim, victimTeam = TeamUtil.resolveCharacter(result.Instance)
	if model then
		damageCharacter(player, player.DisplayName, shooterTeam, head.Position, model, victim, victimTeam, held.def.damage, nil, nil, held.def.id)
	else
		hitWorld(player, { position = result.Position, normal = result.Normal, instance = result.Instance }, held.def.damage, { false })
	end
end

-- WeaponReload(slot?): the optional slot is the weapon the client means; another slot than the
-- server's (a switch it never saw) is refused and answered, so the client's prediction settles.
local function onReload(player: Player, slot: any)
	local state = stateOf(player)
	if not countEvent(state) then
		return
	end
	if slot ~= nil and slot ~= state.equipped then
		sendState(player, state)
		return
	end
	local character = aliveCharacter(player)
	local held = heldNow(state)
	if character and held then
		startReload(player, state, held)
	end
end

-- Puts the weapon in `slot` in hand. Returns false (nothing changes) when that slot is empty.
-- `requestedAt` (os.clock()) starts the equip delay earlier for a deferred switch.
local function equip(player: Player, state: PlayerState, slot: Slot, requestedAt: number?): boolean
	local held = state.held[slot]
	if held == nil then
		return false
	end
	local current = heldNow(state)
	if current then
		cancelReload(current) -- the magazine stays as it was
	end
	local now = os.clock()
	state.equipped = slot
	state.lastWeapon = slot
	state.equipReadyAt = math.max(now, (requestedAt or now) + equipDelayOf(held.def))
	local character = aliveCharacter(player)
	if character then
		WorldWeapon.attach(character, held.def)
	end
	return true
end

-- Slot 4: prepares Equipped_Gadget1 (in hand, first and third person). Only for an armed player
-- with a gadget in that slot. Returns false when nothing changes.
local function equipGadget(player: Player, state: PlayerState, requestedAt: number?): boolean
	local gadgetId = preparedGadget(player)
	local character = aliveCharacter(player)
	if not (state.armed and gadgetId and character) then
		return false
	end
	local current = heldNow(state)
	if current then
		cancelReload(current)
		state.lastWeapon = state.equipped :: Slot
	end
	local now = os.clock()
	state.equipped = "Gadget"
	state.equipReadyAt = math.max(now, (requestedAt or now) + Gadgets.HeldEquipSeconds)
	WorldWeapon.attachGadget(character, gadgetId)
	return true
end

-- Back from the gadget to the weapon it replaced (or the first weapon there is).
local function returnFromGadget(player: Player, state: PlayerState): boolean
	if state.equipped ~= "Gadget" then
		return false
	end
	if equip(player, state, state.lastWeapon) then
		return true
	end
	for _, slot in Registry.SLOTS do
		if equip(player, state, slot) then
			return true
		end
	end
	-- No weapon at all: empty hands.
	state.equipped = state.lastWeapon
	local character = player.Character
	if character then
		WorldWeapon.remove(character)
	end
	return true
end

-- Puts `slot` in hand (a weapon slot or the prepared gadget). False when nothing changes.
local function applySwitch(player: Player, state: PlayerState, slot: HandSlot, requestedAt: number?): boolean
	if slot == "Gadget" then
		return equipGadget(player, state, requestedAt)
	end
	return equip(player, state, slot :: Slot, requestedAt)
end

-- Whether a switch to `slot` could be applied (the item exists for this armed player).
local function switchable(player: Player, state: PlayerState, slot: HandSlot): boolean
	if slot == "Gadget" then
		return state.armed and preparedGadget(player) ~= nil
	end
	return state.held[slot :: Slot] ~= nil
end

local function clearDeferred(state: PlayerState)
	state.deferredSlot = nil
	state.deferToken += 1
end

-- Seconds left of a melee power windup while that melee is the server's slot (0 otherwise).
local function powerWindupLeft(player: Player, state: PlayerState): number
	if state.equipped ~= "Melee" then
		return 0
	end
	local untilAt = player:GetAttribute("PowerWindupUntil")
	if typeof(untilAt) ~= "number" or untilAt ~= untilAt then
		return 0
	end
	return math.clamp(untilAt - workspace:GetServerTimeNow(), 0, DEFER_MAX)
end

-- Applies the deferred switch once the windup (and the power's resolve right at its end) is over.
local function scheduleDeferred(player: Player, state: PlayerState)
	state.deferToken += 1
	local token = state.deferToken
	-- Config.CombatCore.PowerSwitchSlack after the windup, so the power's own resolve (scheduled for
	-- the windup end) runs first with the melee still in hand.
	task.delay(powerWindupLeft(player, state) + Config.CombatCore.PowerSwitchSlack, function()
		if states[player] ~= state or state.deferToken ~= token then
			return
		end
		local target = state.deferredSlot
		state.deferredSlot = nil
		if target and target ~= state.equipped and aliveCharacter(player) and state.armed then
			applySwitch(player, state, target, state.deferredAt)
		end
		sendState(player, state) -- refused after all (slot emptied, died): the client follows
	end)
end

local function onEquip(player: Player, slot: any, seq: any)
	local state = stateOf(player)
	if not countEvent(state) or not Registry.isHandSlot(slot) then
		return
	end
	if Validate.finiteNumber(seq) then
		state.equipAck = math.max(state.equipAck, math.floor(seq :: number))
	end
	local wanted = slot :: HandSlot
	if aliveCharacter(player) == nil then
		sendState(player, state)
		return
	end
	-- A melee power is winding up: the melee stays in hand on the server until the power resolves
	-- (so it lands and its cooldown counts); the switch is accepted now and applied right after.
	if state.deferredSlot ~= nil or powerWindupLeft(player, state) > 0 then
		if wanted == state.equipped then
			clearDeferred(state) -- back to the melee before the windup ended: nothing to apply
		elseif switchable(player, state, wanted) then
			local scheduled = state.deferredSlot ~= nil
			state.deferredAt = os.clock() -- the equip delay counts from the latest request, like the client
			state.deferredSlot = wanted
			if not scheduled then
				scheduleDeferred(player, state) -- otherwise the scheduled apply takes the latest choice
			end
		end
		sendState(player, state)
		return
	end
	if state.equipped ~= wanted then
		applySwitch(player, state, wanted, nil)
	end
	sendState(player, state) -- a refused equip still answers, so the client's request settles
end

-- Crouching ------------------------------------------------------------------------------------

local function setCrouching(character: Model?, on: boolean)
	if character and (character:GetAttribute("Crouching") == true) ~= on then
		character:SetAttribute("Crouching", if on then true else nil)
	end
end

local function onCrouch(player: Player, on: any)
	local state = stateOf(player)
	local now = os.clock()
	if now - state.crouchWindow >= 1 then
		state.crouchWindow = now
		state.crouchCount = 0
	end
	state.crouchCount += 1
	if state.crouchCount > Config.CombatCore.CrouchMaxPerSecond or typeof(on) ~= "boolean" then
		return
	end
	local character = aliveCharacter(player)
	if character == nil then
		return
	end
	-- Match only: in HQ, briefing or results nobody crouches.
	setCrouching(character, on and state.armed and deployed(player))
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
	local old = state.held[def.slot]
	if old then
		cancelReload(old)
	end
	state.held[def.slot] = newHeld(def)
	local character = aliveCharacter(player)
	if character then
		local current = heldNow(state)
		if current then
			cancelReload(current)
		end
		clearDeferred(state)
		state.equipped = def.slot
		state.lastWeapon = def.slot
		state.equipReadyAt = os.clock() + equipDelayOf(def)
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

-- The weapon in the player's hand (nil with empty hands or while the gadget is prepared).
function WeaponSystem.equippedDef(player: Player): Def?
	local state = states[player]
	local held = if state then heldNow(state) else nil
	return if held then held.def else nil
end

-- The quickbar slot in hand: "Primary" | "Secondary" | "Melee" | "Gadget".
function WeaponSystem.equippedSlot(player: Player): HandSlot
	local state = states[player]
	return if state then state.equipped else "Primary"
end

-- GadgetSystem calls this after a successful GadgetUse. When that gadget was the prepared slot 4
-- gadget, the previous weapon comes back (EQUIPMENT_SPEC.md section 2).
function WeaponSystem.gadgetUsed(player: Player, gadgetId: string)
	local state = states[player]
	if state == nil or state.equipped ~= "Gadget" or preparedGadget(player) ~= gadgetId then
		return
	end
	if returnFromGadget(player, state) then
		sendState(player, state)
	end
end

-- [Creator/equip] Per-life ammo memory (LoadoutSystem live swaps). (nil, 0, 0) when that slot is
-- empty or the player is unarmed.
function WeaponSystem.heldAmmo(player: Player, slot: Registry.Slot): (string?, number, number)
	local state = states[player]
	if state == nil or not state.armed then
		return nil, 0, 0
	end
	local held = state.held[slot]
	if held == nil then
		return nil, 0, 0
	end
	return held.def.id, held.ammo, held.reserve
end

-- [Creator/equip] Writes a remembered magazine and reserve back, only when the weapon in `slot` is
-- still `id`. Ammo is clamped to 0..magazine and reserve to 0..Registry.reserveOf(def); a reload in
-- progress is cancelled. Returns false (nothing changes) otherwise.
function WeaponSystem.setHeldAmmo(player: Player, slot: Registry.Slot, id: string, ammo: number, reserve: number): boolean
	local state = states[player]
	if state == nil or not state.armed or typeof(id) ~= "string" then
		return false
	end
	if not (Validate.finiteNumber(ammo) and Validate.finiteNumber(reserve)) then
		return false
	end
	local held = state.held[slot]
	if held == nil or held.def.id ~= id then
		return false
	end
	cancelReload(held)
	held.ammo = math.clamp(math.floor(ammo), 0, held.def.magazine)
	held.reserve = math.clamp(math.floor(reserve), 0, Registry.reserveOf(held.def))
	sendState(player, state)
	return true
end

-- Damage from another system (melee powers) through the weapon damage path: team check, spawn
-- shield, live play, kill credit, Eliminated, Damaged and HitConfirm. `sourceId` names the source
-- (a power id); the kill feed and stats don't show it yet. Returns true when health was removed.
-- `from` (optional) marks indirect damage from that point, such as a barrel the attacker set off: the
-- victim's damage indicator points there instead of at the attacker, and the attacker's own spawn
-- shield is left alone (they may have died and respawned since).
function WeaponSystem.damage(attacker: Player, victim: Model, amount: number, sourceId: string, from: Vector3?): boolean
	if typeof(attacker) ~= "Instance" or not attacker:IsA("Player") or attacker.Parent ~= Players then
		return false
	end
	if typeof(victim) ~= "Instance" or not victim:IsA("Model") then
		return false
	end
	if typeof(amount) ~= "number" or not Validate.finiteNumber(amount) or amount <= 0 then
		return false
	end
	if from ~= nil and not Validate.finiteVector3(from) then
		return false
	end
	-- Only a deployed, armed attacker deals weapon damage (never from HQ, results or a spectator).
	local attackerState = states[attacker]
	if not deployed(attacker) or attackerState == nil or not attackerState.armed then
		return false
	end
	local shooterTeam = TeamUtil.teamOf(attacker)
	if shooterTeam == nil then
		return false
	end
	-- resolveCharacter walks up from a part, so start from one inside the model.
	local probe: Instance? = victim:FindFirstChild("HumanoidRootPart") or victim:FindFirstChildOfClass("Humanoid")
	local model, victimPlayer, victimTeam = TeamUtil.resolveCharacter(probe)
	if model ~= victim or victimPlayer == attacker then
		return false
	end
	local attackerCharacter = attacker.Character
	local origin: Vector3
	if from ~= nil then
		origin = from
	else
		if attackerCharacter then
			removeShield(attackerCharacter) -- attacking ends your own spawn shield, like firing does
		end
		local head = if attackerCharacter then attackerCharacter:FindFirstChild("Head") else nil
		origin = if head and head:IsA("BasePart") then head.Position else victim:GetPivot().Position
	end
	return damageCharacter(attacker, attacker.DisplayName, shooterTeam, origin, victim, victimPlayer, victimTeam, math.floor(amount + 0.5), nil, nil, if typeof(sourceId) == "string" then sourceId else nil)
end

-- [MeleeAbilitySystem] Damage from a bot's melee power: the same rules as a bot's shot (team rules,
-- shields, live play, kill credit to the bot). `shooterModel` must be a living bot of `shooterTeam`.
function WeaponSystem.npcDamage(shooterModel: Model, shooterTeam: Types.TeamName, victim: Model, amount: number, sourceId: string, from: Vector3?): boolean
	if typeof(shooterModel) ~= "Instance" or not shooterModel:IsA("Model") or shooterModel:GetAttribute("CrosswireBot") == nil then
		return false
	end
	if typeof(victim) ~= "Instance" or not victim:IsA("Model") or victim == shooterModel then
		return false
	end
	if typeof(amount) ~= "number" or not Validate.finiteNumber(amount) or amount <= 0 then
		return false
	end
	if from ~= nil and not Validate.finiteVector3(from) then
		return false
	end
	local shooterHumanoid = shooterModel:FindFirstChildOfClass("Humanoid")
	if shooterHumanoid == nil or shooterHumanoid.Health <= 0 then
		return false
	end
	local probe: Instance? = victim:FindFirstChild("HumanoidRootPart") or victim:FindFirstChildOfClass("Humanoid")
	local model, victimPlayer, victimTeam = TeamUtil.resolveCharacter(probe)
	if model ~= victim then
		return false
	end
	local head = shooterModel:FindFirstChild("Head")
	local origin: Vector3 = from or (if head and head:IsA("BasePart") then head.Position else shooterModel:GetPivot().Position)
	return damageCharacter(nil, shooterModel.Name, shooterTeam, origin, victim, victimPlayer, victimTeam, math.floor(amount + 0.5), shooterModel, nil, if typeof(sourceId) == "string" then sourceId else nil)
end

-- [HazardDamageSystem] Environment damage nobody gets kill credit for: a hazard with no attacker
-- (`selfOf` nil; the kill feed shows Config.Hazards.KillerNames[sourceId]), or a player's own
-- explosion (`selfOf` = that player, who must be the victim; the kill feed shows their name). Same
-- live-play, deployed and spawn-shield rules as weapon damage; it never scores and never counts a
-- kill. `origin` is the blast centre (the victim's damage indicator). Returns true when health was removed.
function WeaponSystem.hazardDamage(victim: Model, amount: number, sourceId: string, origin: Vector3, selfOf: Player?): boolean
	if typeof(victim) ~= "Instance" or not victim:IsA("Model") then
		return false
	end
	if typeof(amount) ~= "number" or not Validate.finiteNumber(amount) or amount <= 0 then
		return false
	end
	if not Validate.finiteVector3(origin) then
		return false
	end
	local probe: Instance? = victim:FindFirstChild("HumanoidRootPart") or victim:FindFirstChildOfClass("Humanoid")
	local model, victimPlayer, victimTeam = TeamUtil.resolveCharacter(probe)
	if model ~= victim or (selfOf ~= nil and victimPlayer ~= selfOf) then
		return false
	end
	local name = if selfOf then selfOf.DisplayName else (Config.Hazards.KillerNames[sourceId] or Config.Hazards.DefaultKillerName)
	-- The "shooter" is on the victim's own team, so team deathmatch never scores it (ignoreTeam lets the damage through).
	local team: Types.TeamName = victimTeam or "Teal"
	return damageCharacter(nil, name, team, origin, victim, victimPlayer, victimTeam, math.floor(amount + 0.5), nil, true)
end

-- Arms (fresh magazines and reserves from the preferred loadout, Primary in hand) or disarms a
-- player. Spawning does this on its own from FlowState; SessionSystem calls it for living characters.
function WeaponSystem.setArmed(player: Player, armed: boolean)
	local state = stateOf(player)
	state.armed = armed
	for _, held in state.held do
		cancelReload(held)
	end
	state.held = if armed then freshHeld(state.loadout) else {}
	clearDeferred(state)
	state.equipped = "Primary"
	state.lastWeapon = "Primary"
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
		if not armed then
			setCrouching(character, false) -- leaving the match stands you up
		end
	end
	sendState(player, state)
end

function WeaponSystem.isArmed(player: Player): boolean
	local state = states[player]
	return state ~= nil and state.armed
end

-- The loadout changed slot 4 while it was prepared: hold the new gadget, or go back to the
-- weapon when the slot is now empty.
local function onGadgetSlotChanged(player: Player)
	local state = states[player]
	if state == nil or state.equipped ~= "Gadget" then
		if state then
			sendState(player, state) -- the quickbar shows the new gadget
		end
		return
	end
	local character = aliveCharacter(player)
	local gadgetId = preparedGadget(player)
	if gadgetId and character and state.armed then
		WorldWeapon.attachGadget(character, gadgetId)
	else
		returnFromGadget(player, state)
	end
	sendState(player, state)
end

function WeaponSystem.init()
	Net.event("WeaponFire").OnServerEvent:Connect(onFire)
	Net.event("WeaponMelee").OnServerEvent:Connect(onMelee)
	Net.event("WeaponReload").OnServerEvent:Connect(onReload)
	Net.event("WeaponEquip").OnServerEvent:Connect(onEquip)
	Net.event("CrouchState").OnServerEvent:Connect(onCrouch)
	Net.unreliable("AimPitch").OnServerEvent:Connect(onAimPitch)
	TeamSystem.CharacterSpawned:Connect(function(player: Player, _character: Model)
		-- Every new life starts from the flow state: weapons on the arena, empty hands in HQ.
		WeaponSystem.setArmed(player, deployed(player))
	end)
	TeamSystem.CharacterDied:Connect(function(_player: Player, character: Model)
		CollectionService:RemoveTag(character, WorldWeapon.TAG)
		setCrouching(character, false)
	end)
	local function watch(player: Player)
		player:GetAttributeChangedSignal("Equipped_Gadget1"):Connect(function()
			onGadgetSlotChanged(player)
		end)
		-- Leaving the match stands you up even if nothing disarms this character (setArmed does too).
		player:GetAttributeChangedSignal("FlowState"):Connect(function()
			if not deployed(player) then
				setCrouching(player.Character, false)
			end
		end)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)
end

return WeaponSystem
