--!strict
-- [DragonV2] The wild dragon's brain: who it goes after, where it flies, and its five moves.
-- Spec: docs/blackline/DRAGON_V2.md. Tuning: DragonConfig.Wild (times the variant's aggression scales).
--
-- Where it is: "perch" (start, on the Perch), "ground" (courtyard floor after a pounce) or "air" (a point
-- of the flight lane: the authored FlightPoints FP1..n in Ashwater, generated inside AirspaceZone on maps
-- without them, such as the Monastery).
--   perch / air -> Perch Pounce, Ember Spit, Claw Snatch (basalt), or reposition along the lane
--   ground      -> Tail Sweep (someone behind it), Wing Shove (someone close in front), Ember Spit, a
--                  pounce onto a far target; after MaxGroundMoves ground moves it takes off again
-- Targets: living combatants with a team inside CourtyardZone (never neutral, downed, spawn-shielded,
-- held, snatched or riding). It goes after the top damage dealer of the last few seconds
-- (RecentDamageBias) or the nearest one, and turns to track it between moves.
-- Every move: telegraph first (Telegraph fx + Move "windup"; shown areas never move once shown), then
-- the hit (Move "active"), then a recovery (Move "recover"). Major moves (pounce, tail, spit, snatch)
-- open the glowing throat: ExposedUntil (+ Expose fx), when every hit does extra damage.
-- Damage: WeaponSystem.hazardDamage with the variant's source id (the weapon rules for live play,
-- deployment and spawn shields; no kill credit). Knockback never crosses walls, ledges, water, lava or
-- the edge of the fight zone (DragonCore.safePush). The Claw Snatch drops its victim beside a living
-- teammate on safe floor (else at that team's spawn side), never into lava, the void or out of bounds.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Core = require(script.Parent.DragonCore)
local Systems = script.Parent.Parent
local ArenaSystem = require(Systems.ArenaSystem)
local WeaponSystem = require(Systems.WeaponSystem)

type Dragon = Core.Dragon
type Target = Core.Target
type Snatch = Core.Snatch

local DC = Core.Config
local W = DC.Wild
local M = W.Moves
local FLIGHT = DC.Flight

local Wild = {}

-- Helpers ------------------------------------------------------------------------------------------------

local function restPhase(d: Dragon): string
	return if d.where == "perch" then "Perched" elseif d.where == "ground" then "Grounded" else "Flying"
end

local function moveDef(id: string): any
	return (M :: any)[id]
end

-- A combatant the dragon may attack or snatch right now.
local function selectable(t: Target): boolean
	local m = t.model
	return t.team ~= nil
		and t.humanoid.Health > 0
		and not m:GetAttribute("Downed")
		and not m:GetAttribute("BellvineHeld")
		and not m:GetAttribute("DragonSnatched")
		and not m:GetAttribute("DragonRider")
		and m:FindFirstChildOfClass("ForceField") == nil
		and (t.player == nil or Core.inMatch(t.player))
end

function Wild.snatchable(t: Target): boolean
	if not selectable(t) or t.root.Parent == nil or t.root.Anchored then
		return false
	end
	if t.model:GetAttribute("DragonShifted") or t.humanoid.Sit or t.humanoid.SeatPart ~= nil then
		return false
	end
	return true
end

local function fightTargets(d: Dragon): { Target }
	local pool: { Target } = {}
	for _, t in Core.targets() do
		if selectable(t) and Core.inZone(d.anchors.courtyard, t.root.Position, W.FightBelow, W.FightAbove) then
			table.insert(pool, t)
		end
	end
	return pool
end

local function forcedTarget(d: Dragon, pool: { Target }): Target?
	local model = d.forcedTarget
	if model == nil then
		return nil
	end
	for _, t in Core.targets() do
		if t.model == model then
			return t
		end
	end
	d.forcedTarget = nil
	return pool[1]
end

-- The top damage dealer of the last TargetRecentSeconds (RecentDamageBias of the time), else the nearest.
local function pickTarget(d: Dragon, pool: { Target }): Target?
	if #pool == 0 then
		return nil
	end
	if math.random() < W.RecentDamageBias then
		local since = Core.now() - W.TargetRecentSeconds
		local best: Target? = nil
		local bestAmount = 0
		for _, t in pool do
			local r = d.recent[t.model]
			if r and r.at >= since and r.amount > bestAmount then
				best, bestAmount = t, r.amount
			end
		end
		if best then
			return best
		end
	end
	local from = d.position
	local nearest: Target? = nil
	local nearestDistance = math.huge
	for _, t in pool do
		local distance = (t.root.Position - from).Magnitude
		if distance < nearestDistance then
			nearest, nearestDistance = t, distance
		end
	end
	return nearest
end

-- Turns toward a (moving) point at TurnRate for `seconds`. False = cancelled.
local function turnToward(d: Dragon, token: number, point: () -> Vector3?, seconds: number): boolean
	local start = os.clock()
	while os.clock() - start < seconds do
		if not Core.alive(d, token) then
			return false
		end
		local dt = RunService.Heartbeat:Wait()
		local p = point()
		local f = if p then Core.flat(p - d.position) else nil
		if f then
			local want = Core.yawOf(f)
			local delta = (want - d.yaw + math.pi) % (2 * math.pi) - math.pi
			local maxStep = math.rad(W.TurnRate) * dt
			d.yaw += math.clamp(delta, -maxStep, maxStep)
			d.model:PivotTo(Core.pivotAt(d.position, d.yaw))
		end
	end
	return Core.alive(d, token)
end

local function track(d: Dragon, token: number, target: Target, seconds: number): boolean
	return turnToward(d, token, function(): Vector3?
		return if target.root.Parent then target.root.Position else nil
	end, seconds)
end

local function expose(d: Dragon)
	local untilT = Core.now() + W.ExposedSeconds
	d.exposedUntil = untilT
	d.model:SetAttribute("ExposedUntil", untilT)
	Core.fx(d, "Expose", untilT)
end

-- Recovery after a move: a major move opens the throat. On the floor the phase is Recovery.
local function recover(d: Dragon, token: number, moveId: string, seconds: number, major: boolean): boolean
	local t = Core.now()
	if major then
		expose(d)
	end
	Core.setPhase(d, if d.where == "ground" then "Recovery" else restPhase(d))
	d.model:SetAttribute("RecoveryEndsAt", t + seconds)
	Core.moveFx(d, moveId, "recover", t + seconds)
	local ok = Core.sleep(d, token, seconds)
	d.model:SetAttribute("RecoveryEndsAt", nil)
	return ok
end

-- Everyone with a team whose root `inside` accepts (and that the origin can see) takes the move's damage
-- once; with `push`, the ones actually hurt are knocked away from push.from (safely capped).
local function strike(
	d: Dragon,
	origin: Vector3,
	damage: number,
	inside: (Vector3) -> boolean,
	push: { distance: number, seconds: number, from: Vector3 }?
)
	local amount = damage * d.look.damageScale
	local source = d.look.damageSourceId
	for _, t in Core.targets() do
		local m = t.model
		if t.team ~= nil and not m:GetAttribute("DragonSnatched") and not m:GetAttribute("DragonRider") then
			local p = t.root.Position
			if inside(p) and Core.clearLine(origin, p, { m }) then
				local hurt = WeaponSystem.hazardDamage(m, amount, source, origin)
				if push and hurt and t.humanoid.Health > 0 then
					local dir = Core.flat(p - push.from) or Core.lookOf(d.yaw)
					local to = Core.safePush(d, t, dir, push.distance)
					if to then
						Core.shift(t, to, push.seconds)
					end
				end
			end
		end
	end
end

-- Lane ---------------------------------------------------------------------------------------------------

local function lanePoint(d: Dragon, near: Vector3, avoid: Vector3?): Vector3
	local best: Vector3? = nil
	local bestScore = math.huge
	for _, p in d.anchors.flightPoints do
		local score = Core.flatDistance(p, near)
		if avoid and Core.flatDistance(p, avoid) < 6 then
			score += 1000
		end
		if score < bestScore then
			best, bestScore = p, score
		end
	end
	return best or d.anchors.airspace.Position
end

local function flyTo(d: Dragon, token: number, point: Vector3, phase: string, faceToward: Vector3?): boolean
	local from = d.model:GetPivot()
	local distance = (point - from.Position).Magnitude
	if distance < 0.5 then
		return true
	end
	local look = Core.flat((faceToward or point) - from.Position)
	local yaw = if look then Core.yawOf(look) else d.yaw
	Core.setPhase(d, phase)
	return Core.glide(
		d,
		token,
		from,
		Core.pivotAt(point, yaw),
		math.max(0.6, distance / W.FlySpeed),
		math.min(8, distance * 0.15)
	)
end

local function takeOff(d: Dragon, token: number, target: Target): boolean
	local point = lanePoint(d, target.root.Position, d.position)
	if not flyTo(d, token, point, "Flying", target.root.Position) then
		return false
	end
	d.where = "air"
	d.groundMoves = 0
	return true
end

local function returnToPerch(d: Dragon, token: number): boolean
	-- From below the perch: climb straight up first, so the head does not cut through roofs between the
	-- courtyard and the perch (Monastery arcade roof, Y 27..28.5) on a shallow arc.
	local perch = d.perchPivot.Position
	local from = d.model:GetPivot()
	local riseY = perch.Y + 2
	if from.Position.Y < riseY - 1 and Core.flatDistance(from.Position, perch) > 4 then
		local up = Vector3.new(from.Position.X, riseY, from.Position.Z)
		local lift = Vector3.new(0, Core.bodyHeight(d), 0)
		if Core.clearLine(from.Position + lift, up + lift, { d.model }) then
			Core.setPhase(d, "Return")
			local seconds = math.max(0.5, (riseY - from.Position.Y) / W.FlySpeed * 1.5)
			if not Core.glide(d, token, from, Core.pivotAt(up, d.yaw), seconds, 0) then
				return false
			end
		end
	end
	if not flyTo(d, token, perch, "Return") then
		return false
	end
	d.model:PivotTo(d.perchPivot)
	d.position = d.perchPivot.Position
	d.yaw = Core.yawOf(d.perchPivot.LookVector)
	d.where = "perch"
	d.groundMoves = 0
	Core.setPhase(d, "Perched")
	return true
end

-- Moves --------------------------------------------------------------------------------------------------

-- 1. Perch Pounce: crouch, mark a landing circle (locked), leap, land, skid, recover (exposed).
local function pounce(d: Dragon, token: number, target: Target, _pool: { Target }): boolean
	local mv = M.pounce
	local radius = Core.reach(d, mv.radius) -- the landing body covers more floor on a long kit
	local found = Core.floorUnder(target.root.Position, 20, { target.model })
	if found == nil then
		return true
	end
	local center: Vector3 = found
	-- Arenas that opt in (CourtBodyShare: CourtyardZone BodyInset, else the home variant; the Monastery):
	-- land with the nose and tail inside the fight zone, so the body does not go through the arcade or the
	-- back wall. Only the facing axis is pulled in, so the circle still covers a player at a side edge.
	local zone = d.anchors.courtyard
	local share = DC.insetShare(d.model, "CourtBodyShare")
	local half = math.min(Core.halfLength(d) * share, math.min(zone.Size.X, zone.Size.Z) / 2 - 4)
	local approach = Core.flat(center - d.position)
	if half > 0 and approach then
		local inside = center
		for _ = 1, 3 do -- a diagonal approach can need a second pull
			for _, s in { 1, -1 } do
				local tip = inside + approach * (half * s)
				local overshoot = Core.flatDistance(Core.clampZoneFlat(zone, tip, 0), tip)
				if overshoot > 0.01 then
					inside -= approach * (overshoot * s)
				end
			end
		end
		if Core.flatDistance(inside, center) > 0.5 then
			local floor = Core.floorUnder(inside + Vector3.new(0, 4, 0), 24, { target.model })
			if floor and math.abs(floor.Y - center.Y) < 6 then
				center = floor
			end
		end
	end
	local t = Core.now()
	local landAt = t + mv.windup + mv.flight
	local id = Core.telegraph(d, {
		shape = "circle",
		center = center,
		radius = radius,
		endsAt = landAt,
		color = "wild",
		moveId = "pounce",
	})
	d.model:SetAttribute("CircleCenter", center) -- older clients draw the pounce circle from these
	d.model:SetAttribute("CircleRadius", radius)
	d.model:SetAttribute("CircleEndsAt", landAt)
	Core.setPhase(d, if d.where == "perch" then "Crouch" else restPhase(d))
	Core.moveFx(d, "pounce", "windup", t + mv.windup)
	Core.fx(d, "Screech")
	if not turnToward(d, token, function(): Vector3?
		return center
	end, mv.windup) then
		return false
	end
	Core.setPhase(d, "Pounce")
	Core.moveFx(d, "pounce", "active", Core.now() + mv.flight)
	local from = d.model:GetPivot()
	local look = Core.flat(center - from.Position)
	local yaw = if look then Core.yawOf(look) else d.yaw
	if not Core.glide(d, token, from, Core.pivotAt(center, yaw), mv.flight, mv.arcHeight) then
		return false
	end
	d.position = center
	d.where = "ground"
	Core.fx(d, "Impact", center, radius)
	strike(d, center + Vector3.new(0, 2, 0), mv.damage, function(p: Vector3): boolean
		return Core.inCircle(p, center, radius)
	end)
	Core.clearTelegraph(d, id)
	Core.clearCircle(d)
	-- Skid forward a little if the floor ahead is safe and open. Where the landing was pulled in (half > 0),
	-- the skid is shortened so the nose stays inside the fight zone too: the clamp above puts the nose at
	-- the edge, and a full skid would push it back through the arcade or the back wall.
	local lookDir = Core.lookOf(d.yaw)
	local skid = mv.skidDistance
	if half > 0 then
		for _ = 1, 3 do
			local tip = center + lookDir * (skid + half)
			skid -= Core.flatDistance(Core.clampZoneFlat(zone, tip, 0), tip)
		end
	end
	local ahead = center + lookDir * skid
	local skidFloor = if skid >= 0.5 then Core.safeFloor(d, ahead + Vector3.new(0, 1, 0), 3) else nil
	if
		skidFloor
		and math.abs(skidFloor.Y - center.Y) < 1.5
		and Core.clearLine(center + Vector3.new(0, 2, 0), skidFloor + Vector3.new(0, 2, 0))
	then
		if not Core.glide(d, token, d.model:GetPivot(), Core.pivotAt(skidFloor, d.yaw), mv.skidSeconds, 0) then
			return false
		end
		d.position = skidFloor
	end
	return recover(d, token, "pounce", mv.recover, mv.major)
end

-- 2. Tail Sweep: twist, mark the arc behind it, sweep it (push), brief pause (exposed).
local function tail(d: Dragon, token: number, _target: Target, _pool: { Target }): boolean
	local mv = M.tail
	local radius = Core.reach(d, mv.radius) -- same margin past the tail tip on a long kit
	local t = Core.now()
	local back = -Core.lookOf(d.yaw)
	local center = d.position
	local id = Core.telegraph(d, {
		shape = "arc",
		center = center,
		radius = radius,
		angle = mv.angle,
		dir = back,
		endsAt = t + mv.windup + mv.active,
		color = "wild",
		moveId = "tail",
	})
	Core.setPhase(d, "Grounded")
	Core.moveFx(d, "tail", "windup", t + mv.windup)
	if not Core.sleep(d, token, mv.windup) then
		return false
	end
	Core.moveFx(d, "tail", "active", Core.now() + mv.active)
	strike(d, center + Vector3.new(0, 2.5, 0), mv.damage, function(p: Vector3): boolean
		return Core.inSector(p, center, back, radius, mv.angle)
	end, { distance = mv.push, seconds = 0.3, from = center })
	if not Core.sleep(d, token, mv.active) then
		return false
	end
	Core.clearTelegraph(d, id)
	return recover(d, token, "tail", mv.recover, mv.major)
end

-- 4. Wing Shove: lift wings, mark a short fan in front, push back with low damage (not major).
local function shove(d: Dragon, token: number, target: Target, _pool: { Target }): boolean
	local mv = M.shove
	local radius = Core.reach(d, mv.radius) -- same margin past the snout on a long kit
	if not track(d, token, target, W.FacingSeconds) then
		return false
	end
	local t = Core.now()
	local look = Core.lookOf(d.yaw)
	local center = d.position
	local id = Core.telegraph(d, {
		shape = "fan",
		center = center,
		radius = radius,
		angle = mv.angle,
		dir = look,
		endsAt = t + mv.windup + mv.active,
		color = "wild",
		moveId = "shove",
	})
	Core.setPhase(d, "Grounded")
	Core.moveFx(d, "shove", "windup", t + mv.windup)
	if not Core.sleep(d, token, mv.windup) then
		return false
	end
	Core.moveFx(d, "shove", "active", Core.now() + mv.active)
	strike(d, center + Vector3.new(0, 2.5, 0), mv.damage, function(p: Vector3): boolean
		return Core.inSector(p, center, look, radius, mv.angle)
	end, { distance = mv.push, seconds = mv.pushSeconds, from = center })
	if not Core.sleep(d, token, mv.active) then
		return false
	end
	Core.clearTelegraph(d, id)
	return recover(d, token, "shove", mv.recover, mv.major)
end

-- Up to three landing circles for the embers: the target, other targets, then spots beside the first,
-- each at least 2 x radius + gap apart and inside the fight zone.
local function spitCenters(d: Dragon, target: Target, pool: { Target }): { Vector3 }
	local mv = M.spit
	local minGap = mv.radius * 2 + mv.gap
	local out: { Vector3 } = {}
	local function ok(c: Vector3): boolean
		if not Core.inZone(d.anchors.courtyard, c, W.FightBelow, W.FightAbove) then
			return false
		end
		if Core.flatDistance(c, d.position) > mv.range then
			return false
		end
		for _, other in out do
			if Core.flatDistance(other, c) < minGap then
				return false
			end
		end
		return true
	end
	local primary = Core.floorUnder(target.root.Position, 20, { target.model })
	if primary and ok(primary) then
		table.insert(out, primary)
	end
	for _, t in pool do
		if #out >= mv.count then
			break
		end
		if t ~= target then
			local c = Core.floorUnder(t.root.Position, 20, { t.model })
			if c and ok(c) then
				table.insert(out, c)
			end
		end
	end
	local base = out[1]
	if base then
		local dir = Core.flat(base - d.position) or Core.lookOf(d.yaw)
		local side = Vector3.new(-dir.Z, 0, dir.X)
		for _, k in { 1, -1, 1.6, -1.6, 2.2, -2.2 } do
			if #out >= mv.count then
				break
			end
			local guess = base + side * (minGap * k) + dir * (math.random() * 4 - 2)
			local c = Core.floorUnder(guess + Vector3.new(0, 6, 0), 26)
			if c and ok(c) then
				table.insert(out, c)
			end
		end
	end
	return out
end

-- 3. Ember Spit: puff cheeks, then three slow embers into three separate marked circles (exposed).
local function spit(d: Dragon, token: number, target: Target, pool: { Target }): boolean
	local mv = M.spit
	if not track(d, token, target, W.FacingSeconds) then
		return false
	end
	local centers = spitCenters(d, target, pool)
	if #centers == 0 then
		return true
	end
	local t = Core.now()
	local fireAt = t + mv.windup
	local ids: { string } = {}
	for i, c in centers do
		ids[i] = Core.telegraph(d, {
			shape = "circle",
			center = c,
			radius = mv.radius,
			endsAt = fireAt + (i - 1) * mv.stagger + mv.flight,
			color = "wild",
			moveId = "spit",
		})
	end
	Core.moveFx(d, "spit", "windup", fireAt)
	if not Core.sleep(d, token, mv.windup) then
		return false
	end
	Core.moveFx(d, "spit", "active", Core.now() + (#centers - 1) * mv.stagger + mv.flight)
	for i, c in centers do
		if not Core.alive(d, token) then
			return false
		end
		local id = ids[i]
		Core.fx(d, "Projectile", {
			id = Core.newId(d, "p"),
			from = Core.mouth(d),
			to = c,
			flightSeconds = mv.flight,
			kind = "ember",
		})
		task.delay(mv.flight, function()
			if not Core.alive(d, token) then
				return -- defeated or cleared while it flew: the cancel already cleared its circle
			end
			Core.fx(d, "Impact", c, mv.radius)
			strike(d, c + Vector3.new(0, 2, 0), mv.damage, function(p: Vector3): boolean
				return Core.inCircle(p, c, mv.radius)
			end)
			Core.clearTelegraph(d, id)
		end)
		if i < #centers and not Core.sleep(d, token, mv.stagger) then
			return false
		end
	end
	if not Core.sleep(d, token, mv.flight) then
		return false
	end
	return recover(d, token, "spit", mv.recover, mv.major)
end

-- Claw Snatch -------------------------------------------------------------------------------------------

-- Where to drop a snatched victim: beside the nearest living teammate on safe floor that teammate can see
-- (toward the middle of the fight area first), else the teammate's own spot, else the team's spawn side,
-- else where they were grabbed.
local function besideMate(d: Dragon, mate: Target, s: Snatch): Vector3?
	local ignore = { s.victim, mate.model }
	local base = Core.safeFloor(d, mate.root.Position, 8, ignore)
	if base == nil then
		return nil
	end
	local towards = Core.flat(d.anchors.courtyard.Position - base) or Vector3.new(0, 0, -1)
	local ring = M.snatch.dropRing
	local mateEye = base + Vector3.new(0, 3, 0)
	for i = 0, 7 do
		local angle = (if i % 2 == 0 then 1 else -1) * math.ceil(i / 2) * math.rad(45)
		local dir = CFrame.Angles(0, angle, 0):VectorToWorldSpace(towards)
		local floor = Core.safeFloor(d, base + dir * ring + Vector3.new(0, 2, 0), 8, ignore)
		if
			floor
			and math.abs(floor.Y - base.Y) <= 4
			and Core.clearLine(floor + Vector3.new(0, 3, 0), mateEye, ignore)
			and Core.clearSpace(floor, ignore)
		then
			return floor
		end
	end
	return nil -- no open spot around this mate: try the next one (dropPoint falls back to a mate's floor)
end

-- A living teammate's own floor (safe, not water / lava): the last resort before the spawn side.
local function mateFloor(d: Dragon, mate: Target, s: Snatch): Vector3?
	return Core.safeFloor(d, mate.root.Position, 8, { s.victim, mate.model })
end

function Wild.dropPoint(d: Dragon, s: Snatch): Vector3
	local mates: { Target } = {}
	for _, t in Core.targets() do
		local m = t.model
		if
			t.team == s.team
			and m ~= s.victim
			and not m:GetAttribute("Downed")
			and not m:GetAttribute("DragonSnatched")
			and not m:GetAttribute("DragonRider")
			and (t.player == nil or Core.inMatch(t.player))
		then
			table.insert(mates, t)
		end
	end
	local from = s.fallback
	table.sort(mates, function(a: Target, b: Target): boolean
		return (a.root.Position - from).Magnitude < (b.root.Position - from).Magnitude
	end)
	for _, mate in mates do
		local spot = besideMate(d, mate, s)
		if spot then
			return spot
		end
	end
	for _, mate in mates do
		local spot = mateFloor(d, mate, s)
		if spot then
			return spot
		end
	end
	local spawns = ArenaSystem.spawnPoints(s.team :: any)
	table.sort(spawns, function(a: CFrame, b: CFrame): boolean
		return (a.Position - from).Magnitude < (b.Position - from).Magnitude
	end)
	for _, cf in spawns do
		local floor = Core.safeFloor(d, cf.Position, 12, { s.victim })
		if floor then
			return floor
		end
	end
	return s.fallback
end

local function grab(d: Dragon, target: Target, grabFloor: Vector3): Snatch
	local root = target.root
	local s: Snatch = {
		victim = target.model,
		player = target.player,
		root = root,
		humanoid = target.humanoid,
		wasAnchored = root.Anchored,
		team = target.team :: string,
		drop = nil,
		fallback = grabFloor,
		connections = {},
		released = false,
	}
	d.snatch = s
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	root.Anchored = true -- held in the claws: the server moves the root with the dragon (Bellvine pattern)
	target.model:SetAttribute("DragonSnatched", true)
	table.insert(
		s.connections,
		target.humanoid.Died:Connect(function()
			if d.snatch == s then
				Wild.releaseSnatch(d, "died")
			end
		end)
	)
	Core.fx(d, "Snatch", "grab", target.model)
	Core.notify(target.player, "DragonSnatch", "Snatched! The dragon is carrying you off.")
	return s
end

-- Lets the victim go: at the drop point (or where they were grabbed), physics handed back to its owner.
-- "drop" adds the light drop damage; "died" leaves the body where it is.
function Wild.releaseSnatch(d: Dragon, reason: string)
	local s = d.snatch
	if s == nil or s.released then
		return
	end
	s.released = true
	d.snatch = nil
	for _, c in s.connections do
		c:Disconnect()
	end
	local model, root = s.victim, s.root
	if model.Parent then
		model:SetAttribute("DragonSnatched", nil)
	end
	if root.Parent then
		if reason ~= "died" then
			local spot = (s.drop or s.fallback) + Vector3.new(0, 3, 0)
			local look = Core.flat(root.CFrame.LookVector) or Vector3.new(0, 0, -1)
			root.CFrame = CFrame.lookAt(spot, spot + look)
		end
		root.AssemblyLinearVelocity = Vector3.zero
		root.Anchored = s.wasAnchored
		if not s.wasAnchored then
			local player = s.player
			pcall(function()
				if player and player.Parent == Players then
					root:SetNetworkOwner(player)
				else
					root:SetNetworkOwner(nil)
				end
			end)
		end
	end
	Core.fx(d, "Snatch", "drop", model)
	if reason == "drop" and s.humanoid.Health > 0 and root.Parent then
		WeaponSystem.hazardDamage(
			model,
			M.snatch.dropDamage * d.look.damageScale,
			d.look.damageSourceId,
			root.Position + Vector3.new(0, 3, 0)
		)
	end
end

-- 5. Claw Snatch (basalt / ClawSnatch anchors): mark the swoop path and grab circle (locked), swoop, grab
-- ONE target, carry it 2-3 s and drop it beside its own living teammates (exposed afterwards).
local function snatch(d: Dragon, token: number, target: Target, _pool: { Target }): boolean
	local mv = M.snatch
	if not Wild.snatchable(target) then
		return true
	end
	local grabFloor = Core.floorUnder(target.root.Position, 12, { target.model })
	if grabFloor == nil then
		return true
	end
	local t = Core.now()
	local strikeAt = t + mv.windup + mv.swoop
	local pathId = Core.telegraph(d, {
		shape = "path",
		center = d.position,
		to = grabFloor,
		radius = 0, -- contract field; the grab circle is its own telegraph
		width = mv.grabRadius * 2,
		endsAt = strikeAt,
		color = "danger",
		moveId = "snatch",
	})
	local circleId = Core.telegraph(d, {
		shape = "circle",
		center = grabFloor,
		radius = mv.grabRadius,
		endsAt = strikeAt,
		color = "danger",
		moveId = "snatch",
	})
	Core.moveFx(d, "snatch", "windup", t + mv.windup)
	Core.fx(d, "Roar")
	Core.notify(target.player, "DragonWarning", "The dragon is diving at you. Move!")
	if not turnToward(d, token, function(): Vector3?
		return grabFloor
	end, mv.windup) then
		return false
	end
	Core.setPhase(d, "Snatching")
	Core.moveFx(d, "snatch", "active", strikeAt + mv.carry)
	local look = Core.flat(grabFloor - d.position)
	local yaw = if look then Core.yawOf(look) else d.yaw
	local clawAt = grabFloor + Vector3.new(0, 3, 0)
	local grabPivot = clawAt - CFrame.Angles(0, yaw, 0):VectorToWorldSpace(FLIGHT.ClawOffset)
	if not Core.glide(d, token, d.model:GetPivot(), Core.pivotAt(grabPivot, yaw), mv.swoop, 3) then
		return false
	end
	d.where = "air"
	Core.clearTelegraph(d, pathId)
	Core.clearTelegraph(d, circleId)
	local p = target.root.Position
	local caught = Wild.snatchable(target)
		and Core.flatDistance(p, grabFloor) <= mv.grabRadius + 0.5
		and math.abs(p.Y - clawAt.Y) <= 5
	if not caught then
		return recover(d, token, "snatch", mv.recover, mv.major) -- missed: still exposed
	end
	local s = grab(d, target, grabFloor)
	local drop = Wild.dropPoint(d, s)
	s.drop = drop
	Core.fx(d, "Snatch", "carry", target.model)
	local carry = math.clamp(Core.flatDistance(drop, grabFloor) / 45, 2, 3)
	local function pin(cf: CFrame)
		if not s.released and s.root.Parent then
			s.root.CFrame = CFrame.new(cf:PointToWorldSpace(FLIGHT.ClawOffset)) * cf.Rotation
		end
	end
	local dropLook = Core.flat(drop - grabFloor) or Core.lookOf(d.yaw)
	local dropYaw = Core.yawOf(dropLook)
	local dropPivot = drop + Vector3.new(0, 3.5, 0) - CFrame.Angles(0, dropYaw, 0):VectorToWorldSpace(FLIGHT.ClawOffset)
	local cruise = math.max(grabFloor.Y, drop.Y) + mv.carryHeight
	local middle = (grabPivot + dropPivot) / 2
	if
		not Core.glide(
			d,
			token,
			d.model:GetPivot(),
			Core.pivotAt(Vector3.new(middle.X, cruise, middle.Z), dropYaw),
			carry / 2,
			0,
			pin
		)
	then
		return false
	end
	if not Core.glide(d, token, d.model:GetPivot(), Core.pivotAt(dropPivot, dropYaw), carry / 2, 0, pin) then
		return false
	end
	Wild.releaseSnatch(d, "drop")
	return recover(d, token, "snatch", mv.recover, mv.major)
end

local RUN: { [string]: (Dragon, number, Target, { Target }) -> boolean } = {
	pounce = pounce,
	tail = tail,
	spit = spit,
	shove = shove,
	snatch = snatch,
}

-- Choice ------------------------------------------------------------------------------------------------

local function anyBehind(d: Dragon, pool: { Target }): boolean
	local back = -Core.lookOf(d.yaw)
	for _, t in pool do
		if Core.inSector(t.root.Position, d.position, back, Core.reach(d, M.tail.radius * 0.9), M.tail.angle) then
			return true
		end
	end
	return false
end

local function chooseMove(d: Dragon, target: Target, pool: { Target }): string?
	local forced = d.forcedMove
	if forced then
		if (forced == "tail" or forced == "shove") and d.where ~= "ground" then
			return "pounce" -- get down first; the forced move stays queued for the next turn
		end
		d.forcedMove = nil
		return forced
	end
	local t = Core.now()
	local options: { { id: string, w: number } } = {}
	local function add(id: string, weight: number)
		if (d.moveReadyAt[id] or 0) <= t and weight > 0 then
			table.insert(options, { id = id, w = weight })
		end
	end
	local distance = Core.flatDistance(target.root.Position, d.position)
	-- Body reach: the pick ranges grow by the extra body length (Core.reach), like the move radii.
	if d.where == "ground" then
		if d.groundMoves >= W.MaxGroundMoves then
			return nil -- take off first
		end
		local behind = anyBehind(d, pool)
		if behind then
			add("tail", M.tail.weight * 2)
		end
		if distance <= Core.reach(d, M.shove.radius * 0.9) then
			add("shove", M.shove.weight * (if behind then 0.5 else 1.5))
		end
		if distance > Core.reach(d, 10) and distance <= M.spit.range then
			add("spit", M.spit.weight)
		end
		if distance > Core.reach(d, 12) then
			add("pounce", M.pounce.weight)
		end
	else
		add("pounce", M.pounce.weight)
		if distance <= M.spit.range then
			add("spit", M.spit.weight)
		end
		if d.anchors.clawSnatch and distance <= M.snatch.range and Wild.snatchable(target) then
			add("snatch", M.snatch.weight)
		end
	end
	local total = 0
	for _, o in options do
		total += o.w
	end
	if total <= 0 then
		return nil
	end
	local roll = math.random() * total
	for _, o in options do
		roll -= o.w
		if roll <= 0 then
			return o.id
		end
	end
	return options[#options].id
end

-- Loop ---------------------------------------------------------------------------------------------------

-- Back to the perch when the fight pauses (combat not live / nobody in the courtyard).
local function settle(d: Dragon, token: number): boolean
	if d.where ~= "perch" then
		return returnToPerch(d, token)
	end
	Core.setPhase(d, "Perched")
	return true
end

-- The fight loop for one dragon life (ends when `token` changes: defeat, clear, bench, respawn).
-- `arrive`: fly in from the Entrance anchor first (round start).
function Wild.run(d: Dragon, token: number, arrive: boolean)
	if arrive and d.anchors.entrance then
		Core.setPhase(d, "Arriving")
		d.where = "air"
		if not Core.glide(d, token, d.model:GetPivot(), d.perchPivot, W.ArriveSeconds, 10) then
			return
		end
		d.model:PivotTo(d.perchPivot)
	end
	if d.where ~= "perch" and not arrive then
		if not returnToPerch(d, token) then
			return
		end
	end
	d.where = "perch"
	d.position = d.perchPivot.Position
	d.yaw = Core.yawOf(d.perchPivot.LookVector)
	Core.setPhase(d, "Perched")
	if not Core.sleep(d, token, W.FirstMoveDelay) then
		return
	end
	while Core.alive(d, token) do
		if d.passive then
			if not Core.sleep(d, token, 0.4) then
				return
			end
			continue
		end
		if not Core.fightLive() then
			if not settle(d, token) or not Core.sleep(d, token, 0.4) then
				return
			end
			continue
		end
		local pool = fightTargets(d)
		local target = forcedTarget(d, pool) or pickTarget(d, pool)
		if target == nil then
			if not settle(d, token) or not Core.sleep(d, token, 0.5) then
				return
			end
			continue
		end
		local moveId = chooseMove(d, target, pool)
		if moveId == nil then
			if d.where == "ground" then
				if not takeOff(d, token, target) then
					return
				end
			elseif d.where == "air" and math.random() < 0.3 then
				if not returnToPerch(d, token) then
					return
				end
			else
				Core.setPhase(d, restPhase(d))
				if not track(d, token, target, 0.6) then
					return
				end
			end
			continue
		end
		local run = RUN[moveId]
		if run == nil then
			continue
		end
		if moveId == "snatch" then
			d.forcedTarget = nil
		end
		if not run(d, token, target, pool) then
			return
		end
		d.moveReadyAt[moveId] = Core.now() + moveDef(moveId).cooldown * d.look.cooldownScale
		d.model:SetAttribute("MoveId", nil)
		d.model:SetAttribute("MovePhase", nil)
		if d.where == "ground" then
			d.groundMoves += 1
		end
		Core.setPhase(d, restPhase(d))
		if not track(d, token, target, W.IdleSeconds * d.look.idleScale) then
			return
		end
		if d.where == "air" and math.random() < 0.25 then
			if not returnToPerch(d, token) then
				return
			end
		end
	end
end

return Wild
