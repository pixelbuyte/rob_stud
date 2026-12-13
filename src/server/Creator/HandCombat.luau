--!strict
-- [Creator] HandCombat handler (docs/blackline/CREATOR_MODE.md 3.6.5, owner decision D16). Loaded by
-- CreatorSystem, never by the server ORDER; it gets the CreatorContext and never requires CreatorSystem.
--
-- Toggle HandCombat: enables the actions below. Turning it off (or Disable All, a respawn, leaving,
-- Clear Effects, a world reset) drops this creator's live rounds and resets the combo.
-- Actions (CreatorSystem already checked authorization, the toggle, the argument schema and the
-- generic Cooldowns.<id> wait; every argument is checked again here):
--   Punch(dir, comboIndex)  jab, jab, cross, uppercut (HandCombat.Combo). Per creator the server keeps
--     { nextIndex, lastIndex, lastAt }: the expected next index is accepted only inside
--     ComboWindowSeconds; any other index is played as a fresh jab (step 1) that restarts the combo;
--     no punch comes sooner than MinStepFraction of the previous punch's seconds, less
--     Remote.CooldownSlackSeconds + 0.08 s of jitter slack (too fast: refused). The server picks the target:
--     the nearest living combatant within ReachStuds + ReachSlackStuds of the SERVER head, inside
--     ConeDegrees of the head's look, within AimToleranceDegrees of `dir`, with clear line of sight
--     and allowed by the policy (ctx.canAffect). Damage Combo[i].damage as "creator_punch"; the
--     finisher also knocks the target back and up. A miss is still ok (the combo advances).
--   HandShot(origin, dir)  a glowing kinetic round. `origin` only has to be within
--     Remote.OriginToleranceStuds of the server head; the round then leaves from the head. Its own
--     rate limiter keeps it at Shot.PerSecond or slower whatever NoCooldowns does; Shot.MaxLivePerPlayer
--     and Shot.MaxLiveTotal cap the live rounds (over a cap the shot is refused silently). Every live
--     round is stepped on one RunService.Heartbeat connection: a raycast per step against map geometry
--     and combatants. The first character the policy allows takes Shot.Damage ("creator_handshot");
--     teammates, humans protected by the session policy and bodies let it through; any other hit ends
--     it (no environment damage); past Shot.MaxRangeStuds it is dropped.
-- CreatorFx (every client) draws: HandShot(origin, dir, speed, id) the tracer, HandHit(id, pos) the
-- spark that ends it (walls too), Punch(pos, comboIndex) the impact ring.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local Validate = require(Shared.Util.Validate)

-- The parts of CreatorSystem's Target and CreatorContext (section 3.3) this handler uses. Declared
-- here so this handler never needs CreatorSystem's types.
type Target = {
	model: Model,
	root: BasePart,
	humanoid: Humanoid,
	player: Player?,
	team: string?,
	isBot: boolean,
	isDummy: boolean,
	name: string,
}
type Ctx = {
	Map: any,
	now: () -> number,
	isOn: (player: Player, toggleId: string) -> boolean,
	creatorBody: (player: Player) -> (Model?, BasePart?, Humanoid?, BasePart?),
	combatants: () -> { Target },
	targetOf: (value: any) -> Target?,
	canAffect: (creator: Player, model: Model) -> boolean,
	losClear: (from: Vector3, to: Vector3, ignore: { Instance }?) -> boolean,
	damage: (creator: Player, model: Model, amount: number, sourceId: string, from: Vector3?) -> boolean,
	knock: (model: Model, velocity: Vector3) -> (),
	fx: (kind: string, ...any) -> (),
}

type Combo = { nextIndex: number, lastIndex: number, lastAt: number }
type PlayerState = { combo: Combo, shotReadyAt: number, live: number }
type Shot = {
	id: number,
	owner: Player,
	character: Model,
	origin: Vector3,
	pos: Vector3,
	dir: Vector3,
	travelled: number,
	params: RaycastParams,
}
type Candidate = { target: Target, point: Vector3, distance: number }

local HandCombat = {}

local HC = CreatorConfig.HandCombat
local COMBO = HC.Combo
local SHOT = HC.Shot
local REMOTE = CreatorConfig.Remote
local PUNCH_JITTER_SECONDS = 0.08 -- extra minimum-gap slack on top of Remote.CooldownSlackSeconds
local SHOT_INTERVAL = 1 / SHOT.PerSecond
local REACH = HC.ReachStuds + HC.ReachSlackStuds
local CONE_COS = math.cos(math.rad(HC.ConeDegrees))
local AIM_COS = math.cos(math.rad(HC.AimToleranceDegrees))
-- Implementation limits (not tuning):
local POINT_BLANK = 1.5 -- studs: a target this close to the head counts as in front whatever the angles
local BODY_SURFACE = 0.8 -- studs from a body's centre toward the attacker where the punch ring shows
local MAX_PASS_THROUGH = 4 -- characters one round may pass through in a single step
local ANCESTOR_DEPTH = 8 -- how far up a hit part looks for a character model

local ctx: Ctx = nil :: any
local states: { [Player]: PlayerState } = {}
local shots: { Shot } = {}
local nextShotId = 0
local heartbeat: RBXScriptConnection? = nil
local warnedStep = false

local function stateOf(player: Player): PlayerState
	local state = states[player]
	if state == nil then
		state = { combo = { nextIndex = 1, lastIndex = 0, lastAt = -math.huge }, shotReadyAt = 0, live = 0 }
		states[player] = state
	end
	return state
end

local function resetCombo(player: Player)
	local state = states[player]
	if state then
		state.combo.nextIndex = 1
		state.combo.lastIndex = 0
		state.combo.lastAt = -math.huge
	end
end

-- A finite direction from a remote argument, as a unit vector (CreatorSystem already unitized it;
-- this re-checks the schema range).
local function unitOf(value: any): Vector3?
	if not Validate.finiteVector3(value) then
		return nil
	end
	local vector: Vector3 = value
	local length = vector.Magnitude
	if length < REMOTE.DirectionMinMagnitude or length > REMOTE.DirectionMaxMagnitude then
		return nil
	end
	return vector / length
end

local function isFrozen(model: Model): boolean
	local untilAt = model:GetAttribute("FrozenUntil")
	return typeof(untilAt) == "number" and untilAt > ctx.now()
end

-- The creator's living, able body: character and head, or nil while dead, downed, held, riding the
-- dragon or frozen (the same states in which WeaponSystem refuses shots and swings).
local function ableBody(player: Player): (Model?, BasePart?)
	local character, _, _, head = ctx.creatorBody(player)
	if character == nil or head == nil then
		return nil, nil
	end
	if
		character:GetAttribute("Downed")
		or character:GetAttribute("BellvineHeld")
		or character:GetAttribute("DragonRider")
		or isFrozen(character)
	then
		return nil, nil
	end
	return character, head
end

local function horizontalUnit(v: Vector3): Vector3?
	local flat = Vector3.new(v.X, 0, v.Z)
	if flat.Magnitude < 1e-3 then
		return nil
	end
	return flat.Unit
end

-- Rounds -------------------------------------------------------------------------------------------

local function removeShotAt(index: number)
	local shot = shots[index]
	if shot == nil then
		return
	end
	local state = states[shot.owner]
	if state then
		state.live = math.max(0, state.live - 1)
	end
	local last = #shots
	shots[index] = shots[last]
	shots[last] = nil
end

local function clearShots(player: Player?)
	for index = #shots, 1, -1 do
		if player == nil or shots[index].owner == player then
			removeShotAt(index)
		end
	end
	if player == nil then
		for _, state in states do
			state.live = 0
		end
	end
end

-- The character model a hit part belongs to (a model with a Humanoid), or nil.
local function characterOf(part: Instance): Model?
	local node: Instance? = part.Parent
	for _ = 1, ANCESTOR_DEPTH do
		if node == nil or node == workspace then
			return nil
		end
		if node:IsA("Model") and node:FindFirstChildOfClass("Humanoid") then
			return node
		end
		node = node.Parent
	end
	return nil
end

-- What a round does at a raycast hit: "End" (damaged someone, or hit the world) or "Pass" (a character
-- it may not hurt: it is added to the round's filter and the round flies on).
local function resolveHit(shot: Shot, result: RaycastResult): "End" | "Pass"
	local hit = result.Instance
	local body = characterOf(hit)
	local target = ctx.targetOf(hit) or (if body then ctx.targetOf(body) else nil)
	if target then
		if target.model ~= shot.character and ctx.canAffect(shot.owner, target.model) then
			ctx.damage(shot.owner, target.model, SHOT.Damage, "creator_handshot", shot.origin)
			ctx.fx("HandHit", shot.id, result.Position)
			return "End"
		end
		shot.params:AddToFilter(target.model)
		return "Pass"
	end
	if body then
		shot.params:AddToFilter(body) -- a body, a downed husk or any other character: no cover
		return "Pass"
	end
	ctx.fx("HandHit", shot.id, result.Position)
	return "End"
end

-- Moves one round along its path for `dt` seconds. True when the round is finished.
local function advance(shot: Shot, dt: number): boolean
	if shot.owner.Parent ~= Players then
		return true
	end
	local travel = math.min(SHOT.SpeedStudsPerSecond * dt, SHOT.MaxRangeStuds - shot.travelled)
	local from = shot.pos
	for _ = 1, MAX_PASS_THROUGH do
		if travel <= 0 then
			break
		end
		local result = workspace:Raycast(from, shot.dir * travel, shot.params)
		if result == nil then
			from += shot.dir * travel
			shot.travelled += travel
			travel = 0
			break
		end
		local used = (result.Position - from).Magnitude
		shot.travelled += used
		travel -= used
		from = result.Position
		if resolveHit(shot, result) == "End" then
			return true
		end
	end
	shot.pos = from
	return shot.travelled >= SHOT.MaxRangeStuds - 1e-3
end

local function stepShots(dt: number)
	for index = #shots, 1, -1 do
		local shot = shots[index]
		if shot == nil then
			continue -- a clear during this pass shortened the list
		end
		local ok, finished = pcall(advance, shot, dt)
		if not ok and not warnedStep then
			warnedStep = true
			warn("[Creator] HandCombat round step failed: " .. tostring(finished))
		end
		if not ok or finished then
			-- Damage handlers may have cleared rounds meanwhile, so find this one again.
			local at = if shots[index] == shot then index else table.find(shots, shot)
			if at then
				removeShotAt(at)
			end
		end
	end
	if #shots == 0 then
		local connection = heartbeat
		heartbeat = nil
		if connection then
			connection:Disconnect()
		end
	end
end

-- Map geometry and every character except the shooter (cosmetics and server runtime objects never
-- stop a round). Characters the round may not hurt are added to the filter as it meets them.
local function roundParams(character: Model): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true
	local exclude: { Instance } = { character }
	local map = ctx.Map
	if map then
		local refs = map.refs
		if refs and typeof(refs.cosmetic) == "Instance" then
			table.insert(exclude, refs.cosmetic)
		end
		if typeof(map.runtime) == "Instance" then
			table.insert(exclude, map.runtime)
		end
	end
	params.FilterDescendantsInstances = exclude
	return params
end

local function handShot(player: Player, originValue: any, dirValue: any): (boolean, string?)
	local dir = unitOf(dirValue)
	if dir == nil or not Validate.finiteVector3(originValue) then
		return false, nil
	end
	local character, head = ableBody(player)
	if character == nil or head == nil then
		return false, nil
	end
	local claimed: Vector3 = originValue
	local origin = head.Position
	if (claimed - origin).Magnitude > REMOTE.OriginToleranceStuds then
		return false, nil
	end
	local state = stateOf(player)
	-- Never faster than Shot.PerSecond on average (NoCooldowns can't scale this): one interval of
	-- slack absorbs network jitter between two rounds that left the client exactly on time.
	local t = os.clock()
	if t < state.shotReadyAt - SHOT_INTERVAL then
		return false, nil
	end
	if state.live >= SHOT.MaxLivePerPlayer or #shots >= SHOT.MaxLiveTotal then
		return false, nil
	end
	state.shotReadyAt = math.max(t, state.shotReadyAt) + SHOT_INTERVAL
	nextShotId += 1
	local shot: Shot = {
		id = nextShotId,
		owner = player,
		character = character,
		origin = origin,
		pos = origin,
		dir = dir,
		travelled = 0,
		params = roundParams(character),
	}
	table.insert(shots, shot)
	state.live += 1
	if heartbeat == nil then
		heartbeat = RunService.Heartbeat:Connect(stepShots)
	end
	ctx.fx("HandShot", origin, dir, SHOT.SpeedStudsPerSecond, shot.id)
	return true, nil
end

-- Punches ------------------------------------------------------------------------------------------

-- Points a punch may land on: the target's root and, when it has one, its head.
local function bodyPoints(target: Target): { Vector3 }
	local points = { target.root.Position }
	local head = target.model:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		table.insert(points, head.Position)
	end
	return points
end

-- The nearest combatant this punch reaches (see the header), and the point it lands on.
local function punchTarget(player: Player, character: Model, head: BasePart, dir: Vector3): (Target?, Vector3?)
	local from = head.Position
	local look = head.CFrame.LookVector
	local candidates: { Candidate } = {}
	for _, target in ctx.combatants() do
		if target.model ~= character then
			local best: Candidate? = nil
			for _, point in bodyPoints(target) do
				local offset = point - from
				local distance = offset.Magnitude
				if distance <= REACH and (best == nil or distance < best.distance) then
					local inFront = distance <= POINT_BLANK
					if not inFront then
						local toward = offset / distance
						inFront = look:Dot(toward) >= CONE_COS and dir:Dot(toward) >= AIM_COS
					end
					if inFront then
						best = { target = target, point = point, distance = distance }
					end
				end
			end
			if best then
				table.insert(candidates, best)
			end
		end
	end
	table.sort(candidates, function(a: Candidate, b: Candidate): boolean
		return a.distance < b.distance
	end)
	for _, candidate in candidates do
		if ctx.canAffect(player, candidate.target.model) and ctx.losClear(from, candidate.point, nil) then
			return candidate.target, candidate.point
		end
	end
	return nil, nil
end

local function punch(player: Player, dirValue: any, indexValue: any): (boolean, string?)
	local dir = unitOf(dirValue)
	if dir == nil or typeof(indexValue) ~= "number" or indexValue ~= math.floor(indexValue) then
		return false, nil
	end
	local index: number = indexValue
	if index < 1 or index > #COMBO then
		return false, nil
	end
	local character, head = ableBody(player)
	if character == nil or head == nil then
		return false, nil
	end
	local combo = stateOf(player).combo
	local t = os.clock()
	local gap = t - combo.lastAt
	local previous = COMBO[combo.lastIndex]
	-- Network jitter can bunch two requests together: allow the remote slack plus a frame margin.
	local minGap = if previous
		then math.max(0, previous.seconds * HC.MinStepFraction - (REMOTE.CooldownSlackSeconds + PUNCH_JITTER_SECONDS))
		else 0
	if gap < minGap then
		return false, nil -- too fast: refused, the combo state stays as it was
	end
	local continues = index > 1 and index == combo.nextIndex and gap <= HC.ComboWindowSeconds
	if index ~= 1 and not continues then
		-- Out of order or out of the window (a dropped request, a late one): not refused, but played as
		-- a fresh jab (step 1 damage, no finisher), and the combo restarts from there.
		index = 1
	end
	combo.lastAt = t
	combo.lastIndex = index
	combo.nextIndex = if index >= #COMBO then 1 else index + 1
	-- Every client plays the third-person swing from this (CharacterRigController).
	character:SetAttribute("MeleeSwingAt", ctx.now())

	local step = COMBO[index]
	local target, point = punchTarget(player, character, head, dir)
	if target == nil or point == nil then
		return true, nil -- a miss still advances the combo
	end
	local from = head.Position
	local damaged = ctx.damage(player, target.model, step.damage, "creator_punch", nil)
	if damaged and index == #COMBO and target.humanoid.Health > 0 then
		local away = horizontalUnit(point - from) or horizontalUnit(dir) or Vector3.zero
		ctx.knock(target.model, away * HC.FinisherKnockback + Vector3.yAxis * HC.FinisherKnockUp)
	end
	local toward = from - point
	local ringAt = if toward.Magnitude > BODY_SURFACE then point + toward.Unit * BODY_SURFACE else point
	ctx.fx("Punch", ringAt, index)
	return true, nil
end

-- Handler API (section 3.5) ------------------------------------------------------------------------

function HandCombat.init(context: any)
	ctx = context :: Ctx
	Players.PlayerRemoving:Connect(function(player: Player)
		clearShots(player)
		states[player] = nil
	end)
end

function HandCombat.onToggle(player: Player, toggleId: string, _on: boolean)
	if toggleId ~= "HandCombat" then
		return
	end
	-- On or off, the combo starts fresh; off also drops the rounds in flight.
	clearShots(player)
	resetCombo(player)
end

function HandCombat.onAction(player: Player, actionId: string, a: any, b: any, _c: any): (boolean, string?)
	if not ctx.isOn(player, "HandCombat") then
		return false, nil
	end
	if actionId == "Punch" then
		return punch(player, a, b)
	elseif actionId == "HandShot" then
		return handShot(player, a, b)
	end
	return false, nil
end

function HandCombat.clearPlayer(player: Player, reason: string)
	clearShots(player)
	if reason == "Leaving" then
		states[player] = nil
	else
		resetCombo(player)
	end
end

function HandCombat.resetWorld(_reason: string)
	clearShots(nil)
	for player in states do
		resetCombo(player)
	end
end

return HandCombat
