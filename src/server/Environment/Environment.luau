--!strict
-- BLACKLINE environment: the one server entry point for interaction + destruction (M2).
--
--   Environment.init()   remotes, collision groups (call once, with the other systems' init)
--   Environment.start()  registers every tagged object already in the place and every one added later
--   Environment.applyDamage(part, amount, hitPos, normal, attacker?)   -> boolean
--        The WeaponSystem hook: every validated bullet / pellet / melee hit on a non-character part, and the
--        Breaching Charge (1000 at the mount, 500 within 5 studs). Routes to the destructible (walls, glass, doors,
--        furniture, lamps) and / or the physics prop that owns `part`. Returns true when an environment object took it.
--   Environment.reset()  full restore at match end (EnvironmentResetService); also removes every arena placement
--   Environment.placeForArena(arenaId: string, arenaModel: Model) -> Folder?
--        CONTRACT: call once per match, AFTER the arena model is parented to Workspace (and after Environment.start).
--        Builds the arena's map-specific objects from src/shared/Environment/Maps/<arenaId>.luau (Blacksite:
--        6 destructible warehouse partitions, 2 roll-up loading doors, a glazed security office with 2 breakable
--        windows; District09: brick partitions and brick doorways with wooden doors; Frostline: plaster partitions and
--        lab glass) into <arenaModel>.EnvMap. Positions are layout space; set a CFrame attribute "LayoutOrigin" on the
--        arena model if it is not assembled at the world origin. Arenas without a Maps module return nil (no-op).
--        Calling it again replaces the previous placements. Environment.reset() destroys them, so the next match
--        (any arena) starts clean: call placeForArena again when the next arena goes live.
--   Environment.validateArena(arenaId, arenaModel?) -> (ok, results)   data checks (EnvDev.mapTest prints them)
--   Environment.build(kitId, cframe, options?) -> Model?   build a kit module in place (EnvDev, map integration)
--   Environment.setInteractionGate(fn?)  optional "is a match running" check for doors / switches
--   Environment.stats()  counts for profiling and the dev harness
--   Environment.Exploded  Signal (position, radius, damage, falloff, source, attacker?): one per explosive barrel going
--        off (HazardService). The environment damage is done; the combat code applies player damage from it
--        (damage * (1 - distance / radius), never below 25% inside the radius, line of sight is its call).
--   Environment.applyExplosion(centre, radius, damage, attacker?)   radial environment damage (gadgets, barrels)
-- Server only. Clients never call into this; they only watch attributes and EnvFx (src/client/Environment).

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Env = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared"):WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvNet = require(Env.EnvNet)
local KitBuilder = require(script.Parent.KitBuilder)
local DestructionService = require(script.Parent.DestructionService)
local ElectricalService = require(script.Parent.ElectricalService)
local InteractionService = require(script.Parent.InteractionService)
local PhysicsPropService = require(script.Parent.PhysicsPropService)
local EnvironmentResetService = require(script.Parent.EnvironmentResetService)
local RollingDoorService = require(script.Parent.RollingDoorService)
local MapPlacer = require(script.Parent.MapPlacer)
local HazardService = require(script.Parent.HazardService)
local CameraService = require(script.Parent.CameraService)

local Environment = {}
Environment.StateChanged = DestructionService.StateChanged -- (model, state, previous, entry)
Environment.Interacted = InteractionService.Interacted -- (player, model, action)
Environment.Reset = EnvironmentResetService.Reset
-- (position, radius, damage, falloff, source: Model, attacker: Player?) once per barrel explosion. The combat code
-- should damage players in the radius from this (linear falloff); the environment side is already handled.
Environment.Exploded = HazardService.Exploded

local started = false

local function finite(v: Vector3): boolean
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z and math.abs(v.X) < 1e7 and math.abs(v.Y) < 1e7 and math.abs(v.Z) < 1e7
end

local function propModel(part: Instance): Model?
	local m = part:FindFirstAncestorWhichIsA("Model")
	while m do
		if CollectionService:HasTag(m, EnvConfig.Tags.Prop) then
			return m
		end
		m = m:FindFirstAncestorWhichIsA("Model")
	end
	return nil
end

function Environment.applyDamage(part: BasePart, amount: number, hitPos: Vector3, normal: Vector3, attacker: Player?): boolean
	assert(RunService:IsServer(), "[Env] applyDamage is server-only")
	if not started or typeof(part) ~= "Instance" or not part:IsA("BasePart") or type(amount) ~= "number"
		or amount ~= amount or amount <= 0 or typeof(hitPos) ~= "Vector3" or not finite(hitPos) then
		return false
	end
	if typeof(normal) ~= "Vector3" or not finite(normal) then
		normal = Vector3.yAxis
	end
	amount = math.min(amount, 10000)
	local handled = false
	local e = DestructionService.entryForPart(part)
	if e then
		-- valve boxes and shelf boxes are handled by the hazard itself
		if HazardService.intercept(e.model, part, amount, hitPos, normal, attacker) then
			return true
		end
		HazardService.noteAttacker(e.model, attacker)
		handled = DestructionService.damage(e, amount, hitPos, normal)
	end
	local prop = propModel(part)
	if prop then
		PhysicsPropService.hit(prop, amount, hitPos, -normal)
		handled = true
	end
	return handled
end

-- Explosion helper for gadgets: full damage at the centre part plus falloff damage to environment parts in radius.
function Environment.applyExplosion(centre: Vector3, radius: number, damage: number, attacker: Player?)
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	local list = {}
	for _, tag in { EnvConfig.Tags.Destructible, EnvConfig.Tags.Prop } do
		for _, m in CollectionService:GetTagged(tag) do
			table.insert(list, m)
		end
	end
	params.FilterDescendantsInstances = list
	local seen: { [any]: boolean } = {}
	for _, p in workspace:GetPartBoundsInRadius(centre, radius, params) do
		local key = DestructionService.entryForPart(p) or propModel(p)
		if key and not seen[key] and p.CanQuery then
			seen[key] = true
			local d = (p.Position - centre).Magnitude
			local fall = math.clamp(1 - d / radius, 0.25, 1)
			Environment.applyDamage(p, damage * fall, p.Position, (p.Position - centre).Unit, attacker)
		end
	end
end

function Environment.reset()
	EnvironmentResetService.resetAll()
	HazardService.resetAll() -- after destruction reset: re-attaches valves, removes loose shelf boxes
	CameraService.resetAll() -- broken cameras resume their sweep
	RollingDoorService.resetAll()
	MapPlacer.clear()
end

function Environment.placeForArena(arenaId: string, arenaModel: Model): Folder?
	assert(started, "[Env] call Environment.start() before placeForArena")
	if typeof(arenaModel) ~= "Instance" or not arenaModel:IsA("Model") then
		return nil
	end
	if not arenaModel:IsDescendantOf(workspace) then
		warn("[Env] placeForArena: the arena must be in Workspace first (" .. arenaId .. ")")
	end
	return MapPlacer.place(arenaId, arenaModel, Environment.build)
end

function Environment.validateArena(arenaId: string, arenaModel: Model?): (boolean, { { name: string, ok: boolean, detail: string } })
	local results = MapPlacer.validate(arenaId, arenaModel)
	local ok = true
	for _, r in results do
		ok = ok and r.ok
	end
	return ok, results
end

function Environment.build(kitId: string, cf: CFrame, options: KitBuilder.BuildOptions?): Model?
	local model = KitBuilder.build(kitId, cf, options)
	-- register now instead of waiting for the (deferred) tag signal, so the module takes damage the same frame it is
	-- built; register() is idempotent, so the later signal is a no-op
	if model and started and model:IsDescendantOf(workspace) then
		if CollectionService:HasTag(model, EnvConfig.Tags.Destructible) then
			DestructionService.register(model)
		end
		if CollectionService:HasTag(model, EnvConfig.Tags.Prop) then
			PhysicsPropService.register(model)
		end
		if CollectionService:HasTag(model, EnvConfig.Tags.Hazard) then
			HazardService.register(model)
		end
		if CollectionService:HasTag(model, EnvConfig.Tags.Camera) then
			CameraService.register(model)
		end
	end
	return model
end

function Environment.setInteractionGate(fn: (() -> boolean)?)
	InteractionService.setGate(fn)
	RollingDoorService.setGate(fn)
end

function Environment.stats(): { [string]: number }
	local n, broken = 0, 0
	for _, e in DestructionService.entries() do
		n += 1
		if e.state ~= e.kit.resetState then
			broken += 1
		end
	end
	return {
		destructibles = n,
		damaged = broken,
		awakeProps = PhysicsPropService.awakeCount(),
		resets = EnvironmentResetService.count(),
		rollingDoors = RollingDoorService.count(),
		hazards = HazardService.count(),
		looseProps = HazardService.looseCount(),
		cameras = CameraService.count(),
	}
end

function Environment.init()
	EnvNet.init()
	PhysicsPropService.init()
end

function Environment.start()
	if started then
		return
	end
	started = true
	DestructionService.start()
	ElectricalService.start()
	InteractionService.start()
	PhysicsPropService.start()
	RollingDoorService.start()
	HazardService.setExplodeHandler(Environment.applyExplosion)
	HazardService.start()
	CameraService.start()
end

return Environment
