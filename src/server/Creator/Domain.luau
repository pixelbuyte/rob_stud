--!strict
-- [Creator] Severance Field domain and Overload Burst (docs/blackline/CREATOR_MODE.md 3.6.3; owner
-- decision D8). Loaded by CreatorSystem as a handler; it gets the CreatorContext in init() and never
-- requires CreatorSystem. It may require BuildingCut (same package) for the domain's building cuts.
--
-- Toggles (attribute already set by CreatorSystem):
--   Domain          unlocks DomainCast. Turning it off ends this creator's active field.
--   OverloadBurst   unlocks Burst. Nothing persists.
-- Actions (authorization, the toggle, the schema and Cooldowns.<id> already passed):
--   DomainCast()  SEVERANCE FIELD: fixed at the caster's root when cast, Domain.Radius studs, for
--                 Domain.DurationSeconds, ticking every Domain.TickSeconds. Each tick:
--                   * every combatant within the radius that ctx.canAffect allows takes
--                     Domain.DamagePerTick through ctx.damage ("creator_domain": kill credit to the
--                     caster, bypasses downs and armor); teammates and the caster are never hit;
--                   * every Domain.CutEveryTicks ticks BuildingCut.cutInSphere slices up to
--                     Domain.CutsPerPulse plain block parts (Domain.CutsPerCast per cast at most);
--                   * every player inside gets a camera shake (CreatorFx "Shake"); Public: only the
--                     caster and their teammates.
--                 One field per caster. It ends at its time, on the caster's death or respawn, when
--                 the Domain toggle goes off, on DisableAll / Leaving / ClearEffects and on every world
--                 reset. CreatorFx draws the obelisk, rings, arcs and the cyan ally dome from
--                 "DomainOpen" and shatters it on "DomainClose".
--   Burst()       an energy burst around the caster's root: every combatant within Burst.Radius that
--                 canAffect allows and that the blast can see takes Burst.Damage ("creator_burst") and
--                 is knocked away and up; props and pre-fractured walls take Burst.PropDamage through
--                 Environment.applyExplosion (skipped in Public sessions); loose cut debris is shoved.
--                 It cuts nothing.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local TeamUtil = require(Shared.Util.TeamUtil)
local BuildingCut = require(script.Parent.BuildingCut)

-- The CreatorContext built by CreatorSystem (section 3.3). Kept as `any` so this handler never needs
-- CreatorSystem's types.
type Ctx = any

local Domain = {}

local DOMAIN = CreatorConfig.Domain
local BURST = CreatorConfig.Burst
local NOTICES = CreatorConfig.Notices

local SOURCE_DOMAIN = "creator_domain"
local SOURCE_BURST = "creator_burst"
local SHAKE_OVERLAP = 1.5 -- each shake lasts this many ticks so consecutive ticks blend (contract 3.6.3)

type Field = {
	player: Player,
	userId: number,
	centre: Vector3,
	endsAt: number,
	ticks: number,
	cuts: number,
	open: boolean,
}

local ctx: Ctx = nil
local fields: { [Player]: Field } = {}

local function closeField(field: Field)
	if not field.open then
		return
	end
	field.open = false
	if fields[field.player] == field then
		fields[field.player] = nil
	end
	if ctx then
		ctx.fx("DomainClose", field.userId)
	end
end

local function tick(field: Field)
	local player = field.player
	local centre = field.centre
	local radius = DOMAIN.Radius
	for _, t in ctx.combatants() do
		if (t.root.Position - centre).Magnitude <= radius and ctx.canAffect(player, t.model) then
			ctx.damage(player, t.model, DOMAIN.DamagePerTick, SOURCE_DOMAIN, centre)
		end
	end
	if field.ticks % DOMAIN.CutEveryTicks == 0 and field.cuts < DOMAIN.CutsPerCast then
		local allowed = math.min(DOMAIN.CutsPerPulse, DOMAIN.CutsPerCast - field.cuts)
		field.cuts += BuildingCut.cutInSphere(player, centre, radius, allowed)
	end
	-- Public servers shake only the caster and their teammates, never other humans.
	local public = ctx.sessionKind() == "Public"
	local casterTeam = TeamUtil.teamOf(player)
	for _, other in Players:GetPlayers() do
		if public and other ~= player and (casterTeam == nil or TeamUtil.teamOf(other) ~= casterTeam) then
			continue
		end
		local character = other.Character
		local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
		if root and root:IsA("BasePart") and (root.Position - centre).Magnitude <= radius then
			ctx.fxTo(other, "Shake", DOMAIN.ShakeIntensity, DOMAIN.TickSeconds * SHAKE_OVERLAP)
		end
	end
end

local function runField(field: Field)
	while field.open and fields[field.player] == field do
		local _, root = ctx.creatorBody(field.player)
		if root == nil or ctx.now() >= field.endsAt then
			break
		end
		field.ticks += 1
		local ok, err = pcall(tick, field)
		if not ok then
			warn("[Creator] Severance Field tick failed: " .. tostring(err))
		end
		task.wait(DOMAIN.TickSeconds)
	end
	closeField(field)
end

local function castDomain(player: Player): (boolean, string?)
	local _, root = ctx.creatorBody(player)
	if root == nil then
		return false, NOTICES.NotAlive
	end
	local existing = fields[player]
	if existing and existing.open then
		return false, DOMAIN.Name .. " is already open"
	end
	local field: Field = {
		player = player,
		userId = player.UserId,
		centre = (root :: BasePart).Position,
		endsAt = ctx.now() + DOMAIN.DurationSeconds,
		ticks = 0,
		cuts = 0,
		open = true,
	}
	fields[player] = field
	ctx.fx("DomainOpen", field.userId, field.centre, DOMAIN.Radius, field.endsAt, TeamUtil.teamOf(player) or "")
	ctx.audit(player, "domain", "open")
	task.spawn(runField, field)
	return true, nil
end

local function castBurst(player: Player): (boolean, string?)
	local character, root = ctx.creatorBody(player)
	if root == nil then
		return false, NOTICES.NotAlive
	end
	local rootPart = root :: BasePart
	local centre = rootPart.Position
	local radius = BURST.Radius
	local ignore: { Instance } = if character then { character } else {}
	local hits = 0
	for _, t in ctx.combatants() do
		local offset = t.root.Position - centre
		if t.model ~= character and offset.Magnitude <= radius and ctx.canAffect(player, t.model)
			and ctx.losClear(centre, t.root.Position, ignore) then
			ctx.damage(player, t.model, BURST.Damage, SOURCE_BURST, centre)
			local flat = Vector3.new(offset.X, 0, offset.Z)
			local away: Vector3
			if flat.Magnitude > 0.05 then
				away = flat.Unit
			else
				local look = rootPart.CFrame.LookVector
				local level = Vector3.new(look.X, 0, look.Z)
				away = if level.Magnitude > 0.05 then level.Unit else Vector3.xAxis
			end
			ctx.knock(t.model, away * BURST.Knockback + Vector3.yAxis * BURST.KnockUp)
			hits += 1
		end
	end
	-- Public servers skip the environment blast: a woken barrel's blast and fire reach humans through
	-- HazardDamageSystem (uncredited once the creator is unarmed or gone).
	local env = if ctx.sessionKind() == "Public" then nil else ctx.Environment
	if env and typeof(env.applyExplosion) == "function" then
		local ok, err = pcall(env.applyExplosion, centre, radius, BURST.PropDamage, player)
		if not ok then
			warn("[Creator] Overload Burst environment damage failed: " .. tostring(err))
		end
	end
	BuildingCut.pushLoose(centre, radius, BURST.Knockback)
	ctx.fx("Burst", centre, radius)
	ctx.audit(player, "burst", tostring(hits))
	return true, nil
end

----------------------------------------------------------------------------------------------------
-- Handler API (section 3.5)

function Domain.init(context: Ctx)
	ctx = context
end

function Domain.start(_context: Ctx) end

function Domain.onToggle(player: Player, toggleId: string, on: boolean)
	if toggleId == "Domain" and not on then
		local field = fields[player]
		if field then
			closeField(field)
		end
	end
end

function Domain.onAction(player: Player, actionId: string, _a: any, _b: any, _c: any): (boolean, string?)
	if ctx == nil then
		return false, nil
	end
	if actionId == "DomainCast" then
		return castDomain(player)
	elseif actionId == "Burst" then
		return castBurst(player)
	end
	return false, nil
end

-- Every reason (DisableAll, Respawn, Leaving, ClearEffects) ends this creator's field.
function Domain.clearPlayer(player: Player, _reason: string)
	local field = fields[player]
	if field then
		closeField(field)
	end
	fields[player] = nil
end

function Domain.resetWorld(_reason: string)
	for _, field in table.clone(fields) do
		closeField(field)
	end
	table.clear(fields)
end

return Domain
