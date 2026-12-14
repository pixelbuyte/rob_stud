--!strict
-- [DragonV2] Riding the claimed dragon: mount, flight control, the mounted HP pool, the six rider skills
-- and every way a ride ends. Spec: docs/blackline/DRAGON_V2.md. Tuning: DragonConfig.Mounted.
--
-- Mounted HP: the dragon has its own pool (Mounted.MaxHealth, attributes Health / MaxHealth with
-- Mounted = true). Its hitboxes stay shootable while ridden. Enemy hits on the hitboxes AND on the rider
-- (WeaponSystem shield hook, character attribute DragonRider) come off the pool; the rider never takes
-- damage while mounted. Friendly fire is already refused by WeaponSystem; hazards are absorbed for free.
-- Pool 0: crash landing (autopilot to the LandingPad when it is close, else the nearest safe floor below)
-- within CrashLandSeconds, the rider still shielded, then they are set down safely.
--
-- Skills: DragonAction("Skill", id, aim?) -> requestSkill. Every check is server side: the rider, the
-- phase, the ride clock, busy (one skill at a time), the per-skill Ready_<id> time, the shared recovery
-- after offensive skills (RecoveryUntil), Sight once per ride, and SkillsBlocked (no opposing team).
-- Each skill validates its own target BEFORE any cooldown is spent. Offensive skills only hurt living,
-- non-downed, non-shielded combatants of the other team with no cover in between, through
-- WeaponSystem.damage (kill credit to the rider, the weapon team / spawn-shield / live-play rules).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Validate = require(Shared.Util.Validate)
local Core = require(script.Parent.DragonCore)
local Systems = script.Parent.Parent
local WeaponSystem = require(Systems.WeaponSystem)

type Dragon = Core.Dragon
type Rider = Core.Rider
type Target = Core.Target

local DC = Core.Config
local MOUNTED = DC.Mounted
local SKILLS = MOUNTED.Skills
local FLIGHT = DC.Flight
local RG = Core.RG
local BUDGET_SECONDS = 0.4
local BUDGET_SLACK = 1.15

local Ride = {}

local function skillDef(id: string): any
	return (SKILLS :: any)[id]
end

-- Attributes --------------------------------------------------------------------------------------------

local RIDE_KEYS = {
	"RiderId",
	"RiderName",
	"RiderTeam",
	"RideEndsAt",
	"Autopilot",
	"RecoveryUntil",
	"SightUsed",
	"SkillsBlocked",
	"FlameReadyAt",
	"FlameWindupUntil",
	"FlameBlocked",
	"Correct",
	"CorrectSeq",
	"MoveId",
	"MovePhase",
	"Mounted",
}

local function setHealth(d: Dragon)
	d.model:SetAttribute("Health", math.max(0, math.floor(d.mountedHealth + 0.5)))
end

-- Why offensive skills (and Sight) are off right now, or nil.
function Ride.blockReason(d: Dragon): string?
	local rider = d.rider
	if rider == nil then
		return "No rider"
	end
	if rider.player == nil then
		return "Bot rider"
	end
	if not Core.hasOpposingTeam(rider.team) then
		return "No opposing team"
	end
	return nil
end

local function correct(d: Dragon)
	d.correctSeq += 1
	d.model:SetAttribute("Correct", d.position)
	d.model:SetAttribute("CorrectSeq", d.correctSeq)
	d.updatedAt = Core.now()
	d.budget = 0
	d.verticalBudget = 0
end

-- Enemies -----------------------------------------------------------------------------------------------

-- Every target, classified for an offensive skill: `inside(p)` says whether the root is in the area.
-- Returns the hittable enemies; d.lastReport gets one line per candidate (dev /cwdragon skill).
local function enemies(d: Dragon, rider: Rider, origin: Vector3, inside: (Vector3) -> (boolean, string?)): { Target }
	local out: { Target } = {}
	local report: { string } = {}
	for _, t in Core.targets() do
		local m = t.model
		local skip: string? = nil
		if m == rider.character then
			skip = "rider"
		elseif t.team == nil then
			skip = "neutral"
		elseif t.team == rider.team then
			skip = "teammate"
		elseif t.player ~= nil and not Core.inMatch(t.player) then
			skip = "not in the match"
		elseif m:GetAttribute("Downed") then
			skip = "downed"
		elseif m:FindFirstChildOfClass("ForceField") then
			skip = "spawn-protected"
		elseif m:GetAttribute("DragonBench") then
			skip = "bench body"
		else
			local ok, why = inside(t.root.Position)
			if not ok then
				skip = why or "outside the area"
			elseif not Core.clearLine(origin, t.root.Position, { m, rider.character }) then
				skip = "behind cover"
			end
		end
		if skip then
			table.insert(report, m.Name .. ": " .. skip)
		else
			table.insert(report, m.Name .. ": HIT")
			table.insert(out, t)
		end
	end
	d.lastReport = report
	return out
end

local function hurt(rider: Rider, t: Target, amount: number, sourceId: string, origin: Vector3): boolean
	local player = rider.player
	if player == nil or amount <= 0 then
		return false
	end
	return WeaponSystem.damage(player, t.model, amount, sourceId, origin)
end

-- Aim ----------------------------------------------------------------------------------------------------

-- aim: nil, a world point, or a unit-ish direction (magnitude 0.5 .. 1.5). Returns ("point" | "dir", v).
function Ride.parseAim(d: Dragon, aim: any): (string?, Vector3?)
	if aim == nil or not Validate.finiteVector3(aim) then
		return nil, nil
	end
	local v = aim :: Vector3
	local m = v.Magnitude
	if m >= 0.5 and m <= 1.5 then
		return "dir", v.Unit
	end
	if (v - d.position).Magnitude <= 400 then
		return "point", v
	end
	return nil, nil
end

-- A point on the world in the aim (a direction is cast from the mouth), or nil.
local function aimPoint(d: Dragon, kind: string?, v: Vector3?, range: number): Vector3?
	local mouth = Core.mouth(d)
	if kind == "point" and v then
		return v
	end
	local dir: Vector3
	if kind == "dir" and v then
		dir = v
	else
		dir = (CFrame.Angles(0, d.yaw, 0) * CFrame.Angles(-math.rad(35), 0, 0)).LookVector
	end
	local hit = workspace:Raycast(mouth, dir * (range + 60), Core.floorParams({ d.model }))
	return if hit then hit.Position else mouth + dir * range
end

-- Ride lifecycle -----------------------------------------------------------------------------------------

local function stopZones(d: Dragon)
	for id in d.burns do
		Core.fx(d, "TelegraphClear", id)
	end
	table.clear(d.burns)
	if d.breathing then
		d.breathing = false
		Core.fx(d, "Breath", "stop", nil)
	end
	Core.clearTelegraphs(d)
	for model in d.scanned do
		if model.Parent then
			model:SetAttribute("ScannedUntil", nil)
		end
	end
	table.clear(d.scanned)
end

-- A safe spot for a rider who gets off: the floor under the dragon when it is inside the fight area and
-- solid (not water, lava or a ledge), otherwise beside the landing pad.
local function dropSpot(d: Dragon, rider: Rider, onPad: boolean): Vector3
	local side = CFrame.Angles(0, d.yaw, 0).RightVector
	local padSide = d.padPoint + side * 5
	local ignore = { d.model, rider.character }
	if not onPad then
		local floor = Core.safeFloor(d, d.position, 200, ignore)
		if floor and Core.inZone(d.anchors.courtyard, floor, 8, 30) and Core.clearSpace(floor, ignore) then
			return floor + Vector3.new(0, 3, 0)
		end
		local beside = Core.safeFloor(d, d.position + side * 5, 200, ignore)
		if beside and Core.inZone(d.anchors.courtyard, beside, 8, 30) and Core.clearSpace(beside, ignore) then
			return beside + Vector3.new(0, 3, 0)
		end
	else
		local floor = Core.safeFloor(d, d.position + side * 5 + Vector3.new(0, 3, 0), 12, ignore)
		if floor and Core.clearSpace(floor, ignore) then
			return floor + Vector3.new(0, 3, 0)
		end
	end
	local padFloor = Core.safeFloor(d, padSide + Vector3.new(0, 3, 0), 12, ignore)
	return (padFloor or padSide) + Vector3.new(0, 3, 0)
end

-- Ends the ride (every path: dismount, expired, crashed, died, downed, left, unseated, reset). The rider
-- is put down safely, the dragon lands on the pad and leaves.
function Ride.endRide(d: Dragon, reason: string)
	local rider = d.rider
	if rider == nil then
		return
	end
	d.rider = nil
	d.token += 1
	d.autopilot = false
	d.crashing = false
	d.benchHold = false
	for _, connection in rider.connections do
		connection:Disconnect()
	end
	stopZones(d)
	for _, key in RIDE_KEYS do
		d.model:SetAttribute(key, nil)
	end
	for _, id in DC.SkillIds do
		d.model:SetAttribute("Ready_" .. id, nil)
	end
	local weldInstance = d.seat:FindFirstChild("SeatWeld")
	if weldInstance then
		weldInstance:Destroy()
	end
	rider.humanoid.Sit = false
	local onPad = reason == "expired" or reason == "crashed"
	if reason ~= "died" and reason ~= "left" and rider.character.Parent ~= nil and rider.humanoid.Health > 0 then
		local spot = dropSpot(d, rider, onPad)
		rider.character:PivotTo(Core.pivotAt(spot, d.yaw))
	end
	-- The shield goes last, once the rider is on the ground.
	if rider.character.Parent then
		rider.character:SetAttribute("DragonRider", nil)
	end
	local player = rider.player
	if reason == "expired" then
		Core.notify(player, "DragonLanded", "The dragon landed. Ride over.")
	elseif reason == "crashed" then
		Core.notify(player, "DragonLanded", "Your dragon is too hurt to fly. Ride over.")
	elseif reason == "dismount" then
		Core.notify(player, "DragonLanded", "You dismounted. The dragon is landing.")
	end
	d.model:SetAttribute("Health", nil)
	d.model:SetAttribute("MaxHealth", nil)
	Core.setHitboxes(d, false) -- a landing dragon has no pool: don't let it soak bullets
	Core.setPhase(d, "Landing")
	Core.landAndDepart(d)
end

function Ride.mount(d: Dragon, player: Player?, character: Model, humanoid: Humanoid, team: string)
	d.token += 1 -- ends the claim window wait
	d.claimed = true
	local t = Core.now()
	local rider: Rider = { player = player, character = character, humanoid = humanoid, team = team, connections = {} }
	d.rider = rider
	character:SetAttribute("DragonRider", true) -- weapons off; every hit on the rider goes to the dragon
	d.rideEndsAt = t + (Core.state.devRideSeconds or MOUNTED.RideSeconds)
	d.autopilot = false
	d.crashing = false
	d.mountedHealth = MOUNTED.MaxHealth
	d.recoveryUntil = 0
	d.busyUntil = 0
	d.motionUntil = 0
	d.sightUsed = false
	table.clear(d.ready)
	d.updatedAt = t
	d.budget = 0
	d.verticalBudget = 0
	d.position = d.model:GetPivot().Position
	d.yaw = Core.yawOf(d.model:GetPivot().LookVector)
	d.blockClock = 0
	d.exposedUntil = 0
	Core.clearCircle(d)
	Core.clearTelegraphs(d)
	for _, key in { "ClaimTeam", "ClaimEndsAt", "ClaimHolderId", "ClaimHoldEndsAt", "ExposedUntil" } do
		d.model:SetAttribute(key, nil)
	end
	Core.setHitboxes(d, true) -- shots keep hitting the dragon (its mounted pool)
	d.model:SetAttribute("WingsFolded", false)
	d.model:SetAttribute("Mounted", true)
	d.model:SetAttribute("MaxHealth", MOUNTED.MaxHealth)
	setHealth(d)
	d.model:SetAttribute("RiderId", if player then player.UserId else -1)
	d.model:SetAttribute("RiderName", if player then player.DisplayName else character.Name)
	d.model:SetAttribute("RiderTeam", team)
	d.model:SetAttribute("RideEndsAt", d.rideEndsAt)
	d.model:SetAttribute("Autopilot", false)
	d.model:SetAttribute("RecoveryUntil", 0)
	d.model:SetAttribute("SightUsed", false)
	for _, id in DC.SkillIds do
		d.ready[id] = t
		d.model:SetAttribute("Ready_" .. id, t)
	end
	d.model:SetAttribute("FlameReadyAt", t) -- older clients
	d.model:SetAttribute("FlameWindupUntil", 0)
	local blocked = Ride.blockReason(d)
	d.model:SetAttribute("SkillsBlocked", blocked)
	d.model:SetAttribute("FlameBlocked", blocked)
	Core.setPhase(d, "Riding")
	d.seat:Sit(humanoid)
	table.insert(
		rider.connections,
		d.seat:GetPropertyChangedSignal("Occupant"):Connect(function()
			if d.rider == rider and d.seat.Occupant ~= humanoid then
				Ride.endRide(d, "unseated")
			end
		end)
	)
	table.insert(
		rider.connections,
		humanoid.Died:Connect(function()
			if d.rider == rider then
				Ride.endRide(d, "died")
			end
		end)
	)
	task.delay(1, function()
		if d.rider == rider and d.seat.Occupant ~= humanoid then
			Ride.endRide(d, "unseated")
		end
	end)
	local name = if player then player.DisplayName else character.Name
	Core.notify(
		player,
		"DragonClaimed",
		string.format(
			"Dragon claimed! %d s ride. Its HP shields you. Skills: Breath, Fire Bomb, Dive, Wing Burst, Dash, Sight.",
			math.floor(d.rideEndsAt - t + 0.5)
		)
	)
	Core.notifyMatch(
		"DragonClaimed",
		string.format(
			"%s (%s) is riding the %s! Shoot the dragon to bring it down.",
			name,
			Core.teamLabel(team),
			d.look.displayName
		),
		player
	)
end

-- Mounted damage ------------------------------------------------------------------------------------------

local function crash(d: Dragon)
	local rider = d.rider
	if rider == nil or d.crashing then
		return
	end
	d.crashing = true
	d.token += 1 -- cancels skills in flight
	local token = d.token
	stopZones(d)
	d.autopilot = true
	d.model:SetAttribute("Autopilot", true)
	d.model:SetAttribute("MoveId", nil)
	Core.fx(d, "Roar")
	Core.notify(rider.player, "DragonLanding", "Your dragon is going down! Hold on.")
	Core.notifyMatch("DragonDown", string.format("The %s is crashing!", d.look.displayName), rider.player)
	local from = d.model:GetPivot()
	local target: Vector3 = d.padPoint
	if Core.flatDistance(d.position, d.padPoint) > 70 then
		local below = Core.safeFloor(d, d.position, 300, { rider.character })
		if below and Core.inZone(d.anchors.courtyard, below, 8, 40) then
			target = below
		end
	end
	d.crashTarget = target
	d.crashEndsAt = Core.now() + MOUNTED.CrashLandSeconds
	task.spawn(function()
		local look = Core.flat(target - from.Position)
		local yaw = if look then Core.yawOf(look) else d.yaw
		if Core.glide(d, token, from, Core.pivotAt(target, yaw), MOUNTED.CrashLandSeconds, 0) then
			d.position = target
			if d.rider == rider then
				Ride.endRide(d, "crashed")
			end
		end
	end)
end

-- A hit while ridden. `attackerTeam` nil / the rider's team = no damage (friendly, hazards). Always
-- absorbs (true) while there is a rider.
function Ride.mountedHit(
	d: Dragon,
	amount: number,
	attackerTeam: string?,
	attacker: Instance?,
	instance: Instance?
): boolean
	local rider = d.rider
	if rider == nil then
		return false
	end
	if typeof(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return true
	end
	if attackerTeam == nil or attackerTeam == rider.team then
		return true
	end
	if d.benchTally then
		d.benchTally(amount, attacker, instance)
		return true -- the bench measures without spending the pool
	end
	if d.crashing or d.mountedHealth <= 0 then
		return true
	end
	d.mountedHealth = math.max(0, d.mountedHealth - amount)
	setHealth(d)
	if d.mountedHealth <= 0 then
		crash(d)
	end
	return true
end

-- WeaponSystem shield hook: a hit on a character with DragonRider.
function Ride.shieldHit(
	character: Model,
	amount: number,
	attacker: (Player | Model)?,
	attackerTeam: string,
	_origin: Vector3,
	ignoreTeam: boolean
): boolean
	local d = Core.state.dragon
	if d == nil or d.rider == nil or d.rider.character ~= character then
		-- A stale DragonRider attribute: clear it and let the hit through.
		if d == nil or d.rider == nil then
			character:SetAttribute("DragonRider", nil)
		end
		return false
	end
	if ignoreTeam then
		return true -- hazards don't reach a rider
	end
	return Ride.mountedHit(d, amount, attackerTeam, attacker, character)
end

-- Skills -------------------------------------------------------------------------------------------------

type Plan = { [string]: any }

local function floorBelow(d: Dragon): Vector3
	return Core.floorUnder(d.position + Vector3.new(0, 1, 0), 200, { d.model }) or d.position
end

-- Validates a skill's target and returns its plan, or an error.
local function prepare(d: Dragon, id: string, aim: any): (Plan?, string?)
	local kind, v = Ride.parseAim(d, aim)
	if id == "breath" then
		local def = SKILLS.breath
		local pitch = -def.pitch
		if kind ~= nil and v ~= nil then
			local dir = if kind == "dir" then v else (v - Core.mouth(d))
			if dir.Magnitude > 0.01 then
				pitch = math.deg(math.asin(math.clamp(dir.Unit.Y, -1, 1)))
			end
		end
		return { pitch = math.clamp(pitch, -def.maxPitchDown, def.maxPitchUp) }, nil
	elseif id == "bomb" then
		local def = SKILLS.bomb
		local p = aimPoint(d, kind, v, def.range)
		if p == nil then
			return nil, "no target"
		end
		local flatOff = Vector3.new(p.X - d.position.X, 0, p.Z - d.position.Z)
		if flatOff.Magnitude > def.range then
			p = Vector3.new(d.position.X, p.Y, d.position.Z) + flatOff.Unit * def.range
		end
		local floor = Core.floorUnder(p + Vector3.new(0, 6, 0), 80, { d.model })
		if floor == nil then
			return nil, "no floor there"
		end
		return { center = floor }, nil
	elseif id == "dive" then
		local def = SKILLS.dive
		local p = aimPoint(d, kind, v, def.range)
		if p == nil then
			return nil, "no target"
		end
		local off = p - d.position
		if off.Magnitude > def.range then
			p = d.position + off.Unit * def.range
		end
		local floor = Core.floorUnder(p + Vector3.new(0, 6, 0), 80, { d.model })
		if floor == nil then
			return nil, "no floor there"
		end
		if Core.overLava(d, floor) then
			return nil, "can't dive into lava"
		end
		local landing = Core.clampAir(d, floor)
		landing = Vector3.new(landing.X, math.max(landing.Y, floor.Y), landing.Z)
		local lift = Vector3.new(0, Core.bodyHeight(d), 0)
		local swept =
			Core.sweep(d.position + lift, landing - d.position, Core.geometryParams({ d.model }), Core.bodyRadius(d))
		if swept == nil or (swept - lift - landing).Magnitude > 3 then
			return nil, "dive path blocked"
		end
		return { center = floor, landing = landing }, nil
	elseif id == "burst" then
		return { center = floorBelow(d) }, nil
	elseif id == "dash" then
		local def = SKILLS.dash
		local dir = Core.lookOf(d.yaw)
		if kind == "dir" and v then
			dir = Core.flat(v) or dir
		elseif kind == "point" and v then
			dir = Core.flat(v - d.position) or dir
		end
		-- Clamp the end to the airspace first, then sweep toward it: the glide follows exactly the swept
		-- segment, so it can never leave the flight area or cross geometry.
		local lift = Vector3.new(0, Core.bodyHeight(d), 0)
		local goal = Core.clampAir(d, d.position + dir * def.distance)
		local swept =
			Core.sweep(d.position + lift, goal - d.position, Core.geometryParams({ d.model }), Core.bodyRadius(d))
		if swept == nil then
			return nil, "no room to dash"
		end
		local to = swept - lift
		if (to - d.position).Magnitude < 2 then
			return nil, "no room to dash"
		end
		return { to = to }, nil
	elseif id == "sight" then
		return {}, nil
	end
	return nil, "unknown skill"
end

-- Runners: return when the skill is over (or cancelled). `ok()` = still the same ride, still flying.

local function runBreath(d: Dragon, rider: Rider, plan: Plan, ok: () -> boolean, t0: number)
	local def = SKILLS.breath
	local function dir(): Vector3
		return (CFrame.Angles(0, d.yaw, 0) * CFrame.Angles(math.rad(plan.pitch), 0, 0)).LookVector
	end
	-- Warning cone on the floor during the windup (enemies see where the breath starts; it then follows
	-- the rider's turns, which the Breath fx shows).
	local coneId = Core.telegraph(d, {
		shape = "cone",
		center = Core.mouth(d),
		dir = dir(),
		radius = def.range,
		angle = def.angle,
		endsAt = t0 + def.windup,
		color = "rider",
		moveId = "breath",
	})
	if not Core.sleep(d, d.token, def.windup) or not ok() then
		Core.clearTelegraph(d, coneId)
		return
	end
	Core.clearTelegraph(d, coneId)
	local cosHalf = math.cos(math.rad(def.angle / 2))
	d.breathing = true
	Core.moveFx(d, "breath", "active", t0 + def.windup + def.active)
	Core.fx(d, "Breath", "start", { origin = Core.mouth(d), dir = dir(), range = def.range, angle = def.angle })
	local ticks = math.max(1, math.floor(def.active / def.tick + 0.5))
	for _ = 1, ticks do
		if not ok() or not d.breathing then
			break -- stopZones (landing / crash / ride end) turned the breath off
		end
		local mouth = Core.mouth(d)
		local look = dir()
		Core.fx(d, "Breath", "start", { origin = mouth, dir = look, range = def.range, angle = def.angle })
		for _, target in
			enemies(d, rider, mouth, function(p: Vector3): (boolean, string?)
				local off = p - mouth
				local dist = off.Magnitude
				if dist > def.range + 2 then
					return false, string.format("out of range (%.0f)", dist)
				end
				if dist > 3 and off.Unit:Dot(look) < cosHalf then
					return false, "outside the cone"
				end
				return true, nil
			end)
		do
			hurt(rider, target, def.damage, def.sourceId, mouth)
		end
		if not Core.sleep(d, d.token, def.tick) then
			break
		end
	end
	-- Always send the stop (a duplicate is harmless): a tick may have re-sent "start" after a cancel.
	d.breathing = false
	Core.fx(d, "Breath", "stop", nil)
end

local function runBomb(d: Dragon, rider: Rider, plan: Plan, ok: () -> boolean, t0: number)
	local def = SKILLS.bomb
	local center: Vector3 = plan.center
	local landAt = t0 + def.windup + def.flight
	local id = Core.telegraph(d, {
		shape = "circle",
		center = center,
		radius = def.radius,
		endsAt = landAt,
		color = "rider",
		moveId = "bomb",
	})
	if not Core.sleep(d, d.token, def.windup) or not ok() then
		return
	end
	Core.moveFx(d, "bomb", "active", landAt)
	Core.fx(d, "Projectile", {
		id = Core.newId(d, "p"),
		from = Core.mouth(d),
		to = center,
		flightSeconds = def.flight,
		kind = "bomb",
	})
	if not Core.sleep(d, d.token, def.flight) or not ok() then
		return
	end
	Core.clearTelegraph(d, id)
	Core.fx(d, "Impact", center, def.radius)
	local origin = center + Vector3.new(0, 2, 0)
	for _, target in
		enemies(d, rider, origin, function(p: Vector3): (boolean, string?)
			return Core.inCircle(p, center, def.radius, 8), "outside the blast"
		end)
	do
		local share = math.clamp(Core.flatDistance(target.root.Position, center) / def.radius, 0, 1)
		hurt(rider, target, def.damage - (def.damage - def.damageEdge) * share, def.sourceId, origin)
	end
	-- The burning patch: hurts enemies who stand in it (cleared when the ride ends).
	local burnId = Core.newId(d, "b")
	local endsAt = Core.now() + def.burnSeconds
	d.burns[burnId] = { id = burnId, center = center, radius = def.burnRadius, endsAt = endsAt }
	Core.fx(d, "Burn", { id = burnId, center = center, radius = def.burnRadius, endsAt = endsAt })
	local token = d.token
	task.spawn(function()
		while Core.alive(d, token) and d.burns[burnId] and Core.now() < endsAt do
			task.wait(def.burnTick)
			if not (Core.alive(d, token) and d.burns[burnId] and d.rider == rider) then
				return
			end
			for _, target in
				enemies(d, rider, origin, function(p: Vector3): (boolean, string?)
					return Core.inCircle(p, center, def.burnRadius, 5), "outside the fire"
				end)
			do
				hurt(rider, target, def.burnDamage, def.burnSourceId, origin)
			end
		end
		if d.burns[burnId] then
			d.burns[burnId] = nil
			Core.fx(d, "TelegraphClear", burnId)
		end
	end)
end

local function runDive(d: Dragon, rider: Rider, plan: Plan, ok: () -> boolean, t0: number)
	local def = SKILLS.dive
	local center: Vector3 = plan.center
	local landing: Vector3 = plan.landing
	local strikeAt = t0 + def.windup + def.active
	local pathId = Core.telegraph(d, {
		shape = "path",
		center = floorBelow(d),
		to = center,
		radius = 0, -- contract field; the landing circle is its own telegraph
		width = def.pathWidth,
		endsAt = strikeAt,
		color = "rider",
		moveId = "dive",
	})
	local circleId = Core.telegraph(d, {
		shape = "circle",
		center = center,
		radius = def.radius,
		endsAt = strikeAt,
		color = "rider",
		moveId = "dive",
	})
	if not Core.sleep(d, d.token, def.windup) or not ok() then
		return
	end
	Core.moveFx(d, "dive", "active", strikeAt)
	local look = Core.flat(landing - d.position)
	local yaw = if look then Core.yawOf(look) else d.yaw
	-- Straight line (no arc): the path is exactly the segment prepare() swept for geometry.
	if not Core.glide(d, d.token, d.model:GetPivot(), Core.pivotAt(landing, yaw), def.active, 0) then
		return
	end
	d.position = landing
	correct(d)
	Core.clearTelegraph(d, pathId)
	Core.clearTelegraph(d, circleId)
	if not ok() then
		return
	end
	Core.fx(d, "Impact", center, def.radius)
	local origin = center + Vector3.new(0, 2, 0)
	for _, target in
		enemies(d, rider, origin, function(p: Vector3): (boolean, string?)
			return Core.inCircle(p, center, def.radius, 8), "outside the impact"
		end)
	do
		hurt(rider, target, def.damage, def.sourceId, origin)
	end
end

local function runBurst(d: Dragon, rider: Rider, plan: Plan, ok: () -> boolean, t0: number)
	local def = SKILLS.burst
	local look = Core.lookOf(d.yaw)
	local id = Core.telegraph(d, {
		shape = "fan",
		center = plan.center,
		radius = def.radius,
		angle = def.angle,
		dir = look,
		endsAt = t0 + def.windup + def.active,
		color = "rider",
		moveId = "burst",
	})
	if not Core.sleep(d, d.token, def.windup) or not ok() then
		return
	end
	Core.moveFx(d, "burst", "active", Core.now() + def.active)
	local from = d.position
	local origin = from + Vector3.new(0, Core.bodyHeight(d), 0)
	local cosHalf = math.cos(math.rad(def.angle / 2))
	for _, target in
		enemies(d, rider, origin, function(p: Vector3): (boolean, string?)
			local dy = p.Y - from.Y
			if dy < -def.reachBelow or dy > def.reachAbove then
				return false, "out of reach (height)"
			end
			local off = Vector3.new(p.X - from.X, 0, p.Z - from.Z)
			if off.Magnitude > def.radius then
				return false, "out of range"
			end
			if off.Magnitude > 3 and off.Unit:Dot(look) < cosHalf then
				return false, "outside the fan"
			end
			return true, nil
		end)
	do
		if hurt(rider, target, def.damage, def.sourceId, origin) and target.humanoid.Health > 0 then
			local dir = Core.flat(target.root.Position - from) or look
			local to = Core.safePush(d, target, dir, def.push)
			if to then
				Core.shift(target, to, def.pushSeconds)
			end
		end
	end
	Core.sleep(d, d.token, def.active)
	Core.clearTelegraph(d, id)
end

local function runDash(d: Dragon, _rider: Rider, plan: Plan, ok: () -> boolean, _t0: number)
	local def = SKILLS.dash
	local from = d.position
	local to: Vector3 = plan.to
	Core.fx(d, "Dash", { from = from, to = to })
	Core.moveFx(d, "dash", "active", Core.now() + def.active)
	if not Core.glide(d, d.token, d.model:GetPivot(), Core.pivotAt(to, d.yaw), def.active, 0) then
		return
	end
	if ok() then
		d.position = to
		correct(d)
	end
end

-- Tells a scanned opponent they are revealed (DragonFx "Scanned" to them only).
local function scannedNotice(d: Dragon, victim: Player, untilT: number)
	Core.fxTo(victim, d, "Scanned", untilT)
	Core.notify(victim, "DragonWarning", "The dragon rider can see you!")
end

local function runSight(d: Dragon, rider: Rider, _plan: Plan, ok: () -> boolean, t0: number)
	local def = SKILLS.sight
	if not Core.sleep(d, d.token, def.windup) or not ok() then
		return
	end
	local endsAt = t0 + def.windup + def.active
	local scannedUntil = endsAt + def.scannedLinger
	local pings: { [Model]: { position: Vector3, at: number } } = {}
	Core.moveFx(d, "sight", "active", endsAt)
	Core.notify(rider.player, "DragonSight", "Dragon Sight: enemies revealed for " .. def.active .. " s.")
	while ok() and Core.now() < endsAt do
		local t = Core.now()
		local mouth = Core.mouth(d)
		local visible: { Model } = {}
		for _, target in Core.targets() do
			local m = target.model
			if
				target.team ~= nil
				and target.team ~= rider.team
				and m ~= rider.character
				and not m:GetAttribute("DragonBench")
				and (target.player == nil or Core.inMatch(target.player))
				and (target.root.Position - mouth).Magnitude <= def.range
			then
				if Core.clearLine(mouth, target.root.Position, { m, rider.character }) then
					table.insert(visible, m)
					pings[m] = nil
				else
					-- Behind cover: a last-known ping where they are now.
					pings[m] = { position = target.root.Position, at = t }
				end
				if not d.scanned[m] then
					d.scanned[m] = true
					m:SetAttribute("ScannedUntil", scannedUntil)
					local victim = target.player
					if victim and victim.Parent == Players then
						scannedNotice(d, victim, scannedUntil)
					end
				end
			end
		end
		local list: { { position: Vector3, at: number } } = {}
		for m, ping in pings do
			if t - ping.at <= def.pingSeconds and m.Parent then
				table.insert(list, ping)
			end
		end
		Core.fxTo(rider.player, d, "SightScan", { endsAt = endsAt, visible = visible, pings = list })
		if not Core.sleep(d, d.token, def.tick) then
			return
		end
	end
end

local RUNNERS: { [string]: (Dragon, Rider, Plan, () -> boolean, number) -> () } = {
	breath = runBreath,
	bomb = runBomb,
	dive = runDive,
	burst = runBurst,
	dash = runDash,
	sight = runSight,
}

local function totalOf(id: string): number
	local def = skillDef(id)
	return (def.windup or 0) + (def.active or 0) + (def.flight or 0)
end

-- Validated skill request. Returns "ok" or why it was refused (also used by /cwdragon skill).
function Ride.requestSkill(d: Dragon, player: Player?, id: string, aim: any): string
	local rider = d.rider
	if rider == nil or (player ~= nil and rider.player ~= player) or d.phase ~= "Riding" then
		return "not the rider"
	end
	if rider.player == nil then
		return "bot rider: skills off"
	end
	local def = skillDef(id)
	local run = RUNNERS[id]
	if def == nil or run == nil then
		return "unknown skill"
	end
	local t = Core.now()
	if t >= d.rideEndsAt then
		return "ride over"
	end
	if d.crashing then
		return "crashing"
	end
	if d.autopilot then
		return "landing: skills off"
	end
	if d.benchHold then
		return "bench running"
	end
	if t < d.busyUntil then
		return string.format("busy (%.1f s)", d.busyUntil - t)
	end
	if t < (d.ready[id] or 0) then
		return string.format("cooling down (%.1f s)", (d.ready[id] or 0) - t)
	end
	if def.offensive and t < d.recoveryUntil then
		return string.format("recovering (%.1f s)", d.recoveryUntil - t)
	end
	if def.oncePerRide and d.sightUsed then
		return "Dragon Sight already used this ride"
	end
	if def.offensive or id == "sight" then
		local blocked = Ride.blockReason(d)
		if blocked then
			Core.notify(rider.player, "DragonFlameError", "Dragon skills disabled: " .. blocked)
			return "blocked: " .. blocked
		end
	end
	local plan, err = prepare(d, id, aim)
	if plan == nil then
		return "refused: " .. (err or "?")
	end
	-- Commit: cooldowns are spent only now.
	local total = totalOf(id)
	local endAt = t + total
	if id ~= "sight" then
		d.busyUntil = endAt
	end
	d.ready[id] = endAt + def.cooldown
	d.model:SetAttribute("Ready_" .. id, d.ready[id])
	if id == "breath" then
		d.model:SetAttribute("FlameReadyAt", d.ready[id])
		d.model:SetAttribute("FlameWindupUntil", t + def.windup)
	end
	if def.offensive then
		d.recoveryUntil = endAt + MOUNTED.SharedRecovery
		d.model:SetAttribute("RecoveryUntil", d.recoveryUntil)
	end
	if def.oncePerRide then
		d.sightUsed = true
		d.model:SetAttribute("SightUsed", true)
	end
	if id == "dive" or id == "dash" then
		d.motionUntil = endAt + 0.1
	end
	Core.moveFx(d, id, "windup", t + (def.windup or 0))
	if id == "breath" then
		Core.fx(d, "FlameWindup", def.windup) -- older clients
	end
	local token = d.token
	local function ok(): boolean
		return Core.state.dragon == d
			and d.token == token
			and d.rider == rider
			and d.phase == "Riding"
			and not d.crashing
			and not d.autopilot -- landing: stopZones already cleared the fx; stop dealing damage too
			and Core.now() < d.rideEndsAt
	end
	task.spawn(function()
		run(d, rider, plan, ok, t)
		if d.token == token and d.rider == rider then
			Core.moveFx(d, id, "recover", d.busyUntil)
			d.model:SetAttribute("MoveId", nil)
			d.model:SetAttribute("MovePhase", nil)
		end
	end)
	return "ok"
end

-- Flight control ---------------------------------------------------------------------------------------

-- The rider's predicted pose (DragonControl, unreliable). Budgeted, swept, clamped to the airspace.
function Ride.onControl(player: Player, position: any, yaw: any)
	local d = Core.state.dragon
	local rider = if d then d.rider else nil
	if d == nil or rider == nil or rider.player ~= player or d.phase ~= "Riding" then
		return
	end
	if d.autopilot or d.crashing or d.benchHold or Core.now() < d.motionUntil then
		return
	end
	local clock = os.clock()
	if clock - d.controlWindow > 1 then
		d.controlWindow = clock
		d.controlCount = 0
	end
	d.controlCount += 1
	if d.controlCount > FLIGHT.ControlRate then
		return
	end
	if not (Validate.finiteVector3(position) and Validate.finiteNumber(yaw)) then
		return
	end
	local reported = position :: Vector3
	local t = Core.now()
	local dt = math.clamp(t - d.updatedAt, 1 / 120, 1)
	d.updatedAt = t
	d.budget = math.min(RG.Speed * BUDGET_SECONDS, d.budget + RG.Speed * BUDGET_SLACK * dt)
	d.verticalBudget =
		math.min(RG.VerticalSpeed * BUDGET_SECONDS, d.verticalBudget + RG.VerticalSpeed * BUDGET_SLACK * dt)
	local corrected = false
	local flat = Vector3.new(reported.X - d.position.X, 0, reported.Z - d.position.Z)
	if flat.Magnitude > d.budget then
		flat = if flat.Magnitude > 1e-4 then flat.Unit * d.budget else Vector3.zero
		corrected = true
	end
	local dy = reported.Y - d.position.Y
	if math.abs(dy) > d.verticalBudget then
		dy = math.sign(dy) * d.verticalBudget
		corrected = true
	end
	local lift = Vector3.new(0, Core.bodyHeight(d), 0)
	local path = flat + Vector3.new(0, dy, 0)
	local swept = Core.sweep(d.position + lift, path, Core.geometryParams({ d.model }), Core.bodyRadius(d))
	local target: Vector3
	if swept == nil then
		target = d.position
		corrected = true
	else
		target = swept - lift
		if (target - (d.position + path)).Magnitude > 1e-3 then
			corrected = true
		end
	end
	local boxed = Core.clampAir(d, target)
	if (boxed - target).Magnitude > 1e-3 then
		target = boxed
		corrected = true
	end
	d.budget = math.max(0, d.budget - Vector3.new(target.X - d.position.X, 0, target.Z - d.position.Z).Magnitude)
	d.verticalBudget = math.max(0, d.verticalBudget - math.abs(target.Y - d.position.Y))
	d.position = target
	d.yaw = yaw :: number
	d.model:PivotTo(Core.pivotAt(target, d.yaw))
	if corrected and (target - reported).Magnitude > 2 then
		d.correctSeq += 1
		d.model:SetAttribute("Correct", target)
		d.model:SetAttribute("CorrectSeq", d.correctSeq)
	end
end

-- Last seconds: fly to the pad on our own (rider input is ignored), arriving by RideEndsAt.
local function autopilotStep(d: Dragon, dt: number, t: number)
	local remaining = math.max(d.rideEndsAt - t, 0.05)
	local target = d.padPoint
	local position = d.position
	local flat = Vector3.new(target.X - position.X, 0, target.Z - position.Z)
	local distance = flat.Magnitude
	local horizontalSpeed = math.min(math.max(RG.Speed, distance / math.max(remaining - 0.8, 0.25)), RG.Speed * 3)
	local cruiseY = target.Y + RG.AutopilotHover
	local far = distance > 6
	if far and position.Y < cruiseY - 2 then
		horizontalSpeed *= 0.25
	end
	local step = if distance > 1e-3 then flat.Unit * math.min(distance, horizontalSpeed * dt) else Vector3.zero
	local wantY = if far then cruiseY else target.Y
	local dy = wantY - position.Y
	local verticalSpeed =
		math.max(RG.VerticalSpeed, math.abs(dy) / math.max(remaining - (if far then 1.5 else 0.2), 0.3))
	local rise = math.sign(dy) * math.min(math.abs(dy), verticalSpeed * dt)
	local nextPosition = position + step + Vector3.new(0, rise, 0)
	if distance > 1 then
		local wantYaw = Core.yawOf(flat.Unit)
		local delta = (wantYaw - d.yaw + math.pi) % (2 * math.pi) - math.pi
		d.yaw += delta * math.clamp(dt * 4, 0, 1)
	end
	d.position = nextPosition
	d.model:PivotTo(Core.pivotAt(nextPosition, d.yaw))
end

-- Heartbeat while ridden: ride clock, landing warning, autopilot, SkillsBlocked refresh.
function Ride.step(dt: number)
	local d = Core.state.dragon
	local rider = if d then d.rider else nil
	if d == nil or rider == nil or d.phase ~= "Riding" then
		return
	end
	if d.crashing or d.benchHold then
		return -- the crash glide / the bench own the motion
	end
	local t = Core.now()
	if t >= d.rideEndsAt then
		d.model:PivotTo(Core.padPivot(d))
		d.position = d.padPoint
		Ride.endRide(d, "expired")
		return
	end
	if not d.autopilot and t >= d.rideEndsAt - MOUNTED.LandingWarnSeconds then
		d.autopilot = true
		stopZones(d)
		d.model:SetAttribute("Autopilot", true)
		Core.notify(rider.player, "DragonLanding", "Landing soon! The dragon is flying to the pad.")
	end
	if d.autopilot and t >= d.motionUntil then
		autopilotStep(d, dt, t)
	end
	d.blockClock -= dt
	if d.blockClock <= 0 then
		d.blockClock = 0.5
		local blocked = Ride.blockReason(d)
		d.model:SetAttribute("SkillsBlocked", blocked)
		d.model:SetAttribute("FlameBlocked", blocked)
	end
end

return Ride
