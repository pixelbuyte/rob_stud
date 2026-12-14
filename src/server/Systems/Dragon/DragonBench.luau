--!strict
-- [DragonV2] /cwdragon bench [mounted]: measures how long the dragon survives real rifle fire. Studio only.
-- Two rifle bot bodies (BotSystem.benchBody, the same rifle as the bots, no brain) stand Bench.Distance
-- studs from a passive dragon and fire through WeaponSystem.npcFire on the real schedule (600 rpm, 64-round
-- magazine, 2.1 s reload) for Bench.Seconds, aimed at the body hitbox centre. Every validated hit is
-- tallied (and NOT taken off the pool, so the dragon is never defeated mid-bench). Prints shots fired,
-- hits, damage, DPS and the HP that would leave 15% (damage / 0.85).
--   wild:    the dragon stands frozen on the floor at its RestSpot (scale 1: not perched, not exposed).
--   mounted: the tester rides it (mounted on the spot if needed; the tester must be on a team), it hovers
--            Bench.HoverHeight above the floor, the bench bots are on the other team.
-- npcFire only fires while combat is live: start a match (or /cwsolo with bots) first.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Registry = require(Shared.Weapons.Registry)
local Core = require(script.Parent.DragonCore)
local Ride = require(script.Parent.DragonRide)
local Wild = require(script.Parent.DragonWild)
local Systems = script.Parent.Parent
local WeaponSystem = require(Systems.WeaponSystem)
local BotSystem = require(Systems.BotSystem)

type Dragon = Core.Dragon

local DC = Core.Config
local BENCH = DC.Bench

local Bench = {}

local function hitboxCenter(d: Dragon): Vector3
	local box = d.model:FindFirstChild("Hitbox")
	return if box and box:IsA("BasePart") then box.Position else d.position + Vector3.new(0, 4.2, 0)
end

-- Up to `count` floor spots BENCH.Distance from the dragon with a clear line to the hitbox centre.
local function spots(d: Dragon, count: number): { Vector3 }
	local out: { Vector3 } = {}
	local aim = hitboxCenter(d)
	local base = Core.lookOf(d.yaw)
	for i = 0, 23 do
		if #out >= count then
			break
		end
		local angle = (if i % 2 == 0 then 1 else -1) * math.ceil(i / 2) * math.rad(15)
		local dir = CFrame.Angles(0, angle, 0):VectorToWorldSpace(base)
		local guess = Vector3.new(d.position.X, aim.Y, d.position.Z) + dir * BENCH.Distance
		local floor = Core.safeFloor(d, guess + Vector3.new(0, 4, 0), 40)
		if floor and Core.clearSpace(floor) and Core.clearLine(floor + Vector3.new(0, 4.5, 0), aim) then
			local apart = true
			for _, other in out do
				if (other - floor).Magnitude < 4 then
					apart = false
				end
			end
			if apart then
				table.insert(out, floor)
			end
		end
	end
	return out
end

-- One bench body firing on the real rifle schedule until `stopAt` (os.clock). Returns shots fired.
local function fire(body: Model, team: string, aim: () -> Vector3, stopAt: number): number
	local def = Registry.require(Registry.BotWeapon)
	local interval = 60 / def.rpm
	local magazine = def.magazine
	local fired = 0
	local inMag = magazine
	local nextAt = os.clock()
	while os.clock() < stopAt and body.Parent do
		local t = os.clock()
		if t >= nextAt then
			local head = body:FindFirstChild("Head")
			local origin = if head and head:IsA("BasePart") then head.Position else body:GetPivot().Position
			WeaponSystem.npcFire(body, team :: any, origin, aim() - origin)
			fired += 1
			inMag -= 1
			if inMag <= 0 then
				inMag = magazine
				nextAt += def.reloadSeconds
			else
				nextAt += interval
			end
		end
		task.wait()
	end
	return fired
end

-- `live` (wild only): the dragon keeps fighting and the hits really land (perch / air / exposed scales
-- apply), so the HP left after 10 s is the real answer to "does it survive two rifles". The bench bodies
-- get a phase shield so the dragon's moves can't kill them mid-run.
function Bench.run(player: Player?, mounted: boolean, live: boolean?): string
	live = live == true and not mounted
	local d = Core.state.dragon
	if d == nil then
		return "no dragon; /cwdragon spawn [here] first"
	end
	if Core.state.benchRunning then
		return "a bench is already running"
	end
	if not State.isCombatLive() then
		return "combat is not live: bots only fire in live play. Start a match (/cwsolo, /cwbots 2) first."
	end
	local enemyTeam: string
	if mounted then
		if d.rider == nil then
			local team = TeamUtil.teamOf(player)
			local character = if player then player.Character else nil
			local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
			if player == nil or team == nil or character == nil or humanoid == nil or humanoid.Health <= 0 then
				return "mounted bench: be alive and on a team (/cwsolo) so you can ride, or claim the dragon first"
			end
			Ride.mount(d, player, character, humanoid, team)
			task.wait(0.5)
		end
		local rider = d.rider
		if rider == nil then
			return "mounted bench: could not seat the rider"
		end
		enemyTeam = TeamUtil.other(rider.team :: any)
	else
		if not DC.FightPhases[d.phase] then
			return "wild bench: the dragon must be fighting (phase " .. d.phase .. "); /cwdragon spawn first"
		end
		enemyTeam = TeamUtil.teamOf(player) or "Teal"
	end
	Core.state.benchRunning = true

	-- Park the dragon (not in live mode: it keeps fighting).
	local savedHealth = d.health
	if live then
		-- nothing to park
	elseif mounted then
		d.benchHold = true
		local floor = Core.floorUnder(d.position + Vector3.new(0, 1, 0), 200) or d.position
		local hover =
			Core.clampZone(d.anchors.airspace, floor + Vector3.new(0, BENCH.HoverHeight, 0), Core.RG.AirspaceMargin)
		d.position = hover
		d.model:PivotTo(Core.pivotAt(hover, d.yaw))
		d.correctSeq += 1
		d.model:SetAttribute("Correct", hover)
		d.model:SetAttribute("CorrectSeq", d.correctSeq)
	else
		d.token += 1 -- stops the fight loop and any move in flight
		Core.clearTelegraphs(d)
		Core.clearCircle(d)
		if d.snatch then
			Wild.releaseSnatch(d, "cancel")
		end
		d.passive = true
		local point = Core.standPoint(d.anchors.rest, d.model)
		d.position = point
		d.where = "ground"
		d.exposedUntil = 0
		d.model:SetAttribute("ExposedUntil", nil)
		d.model:PivotTo(Core.pivotAt(point, d.yaw))
		Core.setPhase(d, "Grounded")
	end

	local places = spots(d, BENCH.Bots)
	local bodies: { Model } = {}
	local tally = { damage = 0, hits = 0 }
	local function cleanup()
		d.benchTally = nil
		for _, body in bodies do
			body:Destroy()
		end
		Core.state.benchRunning = false
		if Core.state.dragon ~= d then
			return
		end
		if live then
			return -- the fight never stopped and the damage was real
		elseif mounted then
			d.benchHold = false
			d.updatedAt = Core.now()
		else
			d.passive = false
			d.health = savedHealth
			d.token += 1
			task.spawn(Wild.run, d, d.token, false)
		end
	end
	if #places < BENCH.Bots then
		cleanup()
		return string.format(
			"bench: found only %d clear firing spots %d studs from the dragon (move it to open ground: /cwdragon spawn here)",
			#places,
			BENCH.Distance
		)
	end
	local aim = hitboxCenter(d)
	for _, floor in places do
		local look = Vector3.new(aim.X, floor.Y + 3, aim.Z)
		local body = BotSystem.benchBody(enemyTeam :: any, CFrame.lookAt(floor + Vector3.new(0, 3, 0), look))
		if body then
			table.insert(bodies, body)
		end
	end
	if #bodies < BENCH.Bots then
		cleanup()
		return "bench: bot templates are not ready yet (wait a few seconds after the server starts)"
	end
	local isBench: { [Instance]: boolean } = {}
	for _, body in bodies do
		isBench[body] = true
		if live then
			local shield = Instance.new("ForceField")
			shield.Name = "BlacklinePhase" -- npcFire keeps this one (it only strips spawn shields)
			shield.Visible = false
			shield.Parent = body
		end
	end
	if not live then
		d.benchTally = function(amount: number, attacker: Instance?, _instance: Instance?)
			if attacker and isBench[attacker] then
				tally.damage += amount
				tally.hits += 1
			end
		end
	end
	local healthBefore = d.health
	task.wait(1) -- rifles attached
	local start = os.clock()
	local stopAt = start + BENCH.Seconds
	local fired = 0
	local done = 0
	for _, body in bodies do
		task.spawn(function()
			-- Call first, then add: `fired += fire(...)` reads `fired` before fire() yields, so the
			-- two bots overwrote each other's count.
			local shots = fire(body, enemyTeam, function(): Vector3
				return hitboxCenter(d)
			end, stopAt)
			fired += shots
			done += 1
		end)
	end
	while done < #bodies and os.clock() < stopAt + 2 do
		task.wait(0.1)
	end
	local seconds = BENCH.Seconds
	local damage = tally.damage
	local keep = 1 - BENCH.LeaveShare
	cleanup()
	local pool = if mounted then DC.Mounted.MaxHealth else DC.Wild.MaxHealth
	if live then
		local left = if Core.state.dragon == d then math.max(d.health, 0) else 0
		local line = string.format(
			"bench LIVE: %d bots, %.0f s, fired %d, hp %.0f -> %.0f of %d (%.0f%% left, phase %s)",
			#bodies,
			seconds,
			fired,
			healthBefore,
			left,
			pool,
			left / pool * 100,
			d.phase
		)
		print("[DragonBench] " .. line)
		if player then
			Core.notify(player, "DragonBench", line)
		end
		return line
	end
	local line = string.format(
		"bench %s: %d bots, %.0f s, fired %d, hit %d, damage %.0f, DPS %.0f, damage/%.2f = %.0f (current MaxHealth %d)",
		if mounted then "MOUNTED" else "WILD",
		#bodies,
		seconds,
		fired,
		tally.hits,
		damage,
		damage / seconds,
		keep,
		damage / keep,
		pool
	)
	if mounted then
		line ..= string.format(
			"; 2.5 shooters = %.0f, 3 shooters = %.0f (x/%.2f = %.0f / %.0f)",
			damage * 1.25,
			damage * 1.5,
			keep,
			damage * 1.25 / keep,
			damage * 1.5 / keep
		)
	end
	print("[DragonBench] " .. line)
	for _, p in Players:GetPlayers() do
		if p == player then
			Core.notify(p, "DragonBench", line)
		end
	end
	return line
end

return Bench
