--!strict
-- [Creator] The Ember Isle volcano eruption (docs/blackline/TRUE_SLASH.md 4). A helper of BuildingCut:
-- BuildingCut.onSlash calls Volcano.onSlash after the terrain cut, BuildingCut.restoreAll calls
-- Volcano.reset. It never requires BuildingCut or CreatorSystem.
--
--   Volcano.init(ctx)
--   Volcano.onSlash(player, origin, direction, terrainHit?, laneLen, arenaRoot) -> boolean   erupted
--   Volcano.reset()        ends any eruption at once; removes every bomb pool and lava flow
--   Volcano.stats() -> { [string]: number }
--
-- When: the active arena has a "Volcano" folder (EmberIsleBuilder: LavaPool + its Vent attachment),
-- the slash blade bit terrain within ConeRadiusStuds of the crater and no deeper than ConeDepthStuds
-- under the lava pool (the cone), or the blade line passes over the crater, and no eruption is running
-- or cooling down (CooldownSeconds after the last one ended).
--
-- What (all server-authoritative; clients only draw):
--   * "Erupt" fx: clients play the lava fountain, the thick ash plume, the glow and a ground shake that
--     fades with distance (ShakeRadius). "EruptEnd" when it is over.
--   * Every WaveSeconds, BombsPerWave lava bombs (at most MaxBombs per eruption). The server picks one
--     seed; LavaBallistics builds the same arcs here and on every client from it. The server marches
--     each arc with short segment raycasts against map geometry and sends the flight times in the same
--     "LavaBombs" event, so clients draw the bombs landing where the server says they land. On impact:
--     SplashDamage (falling off to half at SplashRadius) to combatants the slasher may affect, and a
--     glowing pool (PoolDps for PoolSeconds, at most MaxPools).
--   * FlowCount lava streams run down the cone from the crater rim (toward the slasher's side first)
--     at FlowSpeed; standing in one burns FlowDps. They cool to dark rock a few seconds after the
--     eruption and stay until the world resets.
--   * Hazard damage runs on one loop every HazardTickSeconds (each combatant takes the highest DPS it
--     stands in), with ctx.damage source "creator_volcano" and the slasher as the source player.
--   * Nothing here is a realistic explosive: stylised lava, glow and ash only.
--   * Public servers: ctx.canAffect never lets bombs or lava touch a human (bots and dummies only), and
--     the eruption's ground shake reaches only the slasher and their teammates (as Domain's does).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local LavaBallistics = require(Shared.Util.LavaBallistics)
local Validate = require(Shared.Util.Validate)
local TeamUtil = require(Shared.Util.TeamUtil)

type Ctx = any

local Volcano = {}

local CFG = CreatorConfig.Volcano
local SOURCE = "creator_volcano"

-- Geometry bounds (not gameplay tuning).
local ARC_STEP = 0.1 -- seconds per raycast segment along a bomb arc
local FLOW_STEP = 6 -- studs between lava-flow points
local FLOW_FAN_DEGREES = 50 -- angle between neighbouring lava streams
local FLOW_START = 0.9 -- streams start at this share of the crater radius
local GROUND_PROBE = 400 -- studs a flow probe looks down for the cone
local POOL_HEIGHT = 0.6
local HAZARD_ABOVE = 7 -- a combatant this far above lava (or 2 below) stands in it
local HAZARD_BELOW = 2
local COOL_AFTER = 4 -- seconds after the eruption before the streams cool
local HOT = Color3.fromRGB(255, 112, 32)
local POOL_HOT = Color3.fromRGB(255, 150, 50)
local COOLED = Color3.fromRGB(48, 40, 38)

type Pool = { part: BasePart, centre: Vector3, radius: number }
type Segment = { a: Vector3, b: Vector3, width: number, part: BasePart, hot: boolean }
type Eruption = { by: Player, vent: Vector3, craterRadius: number, bias: Vector3, endsAt: number, bombs: number }

local ctx: Ctx = nil
local token = 0 -- bumped by reset(): every delayed impact, wave and stream of an older eruption stops
local active: Eruption? = nil
local coolUntil = 0
local pools: { Pool } = {}
local segments: { Segment } = {}
local hazardToken = -1
local lastBy: Player? = nil -- the last eruption's slasher: pools and hot streams still burn for them after it ends
local seeds = Random.new()
local counters = { eruptions = 0, bombs = 0, impacts = 0 }

local function runtime(): Folder?
	if ctx == nil then
		return nil
	end
	local ok, folder = pcall(ctx.runFolder, CFG.FolderNameRuntime)
	if ok and typeof(folder) == "Instance" and folder:IsA("Folder") then
		return folder
	end
	return nil
end

-- The lava pool and the vent point of the arena's volcano, or nil (no volcano in this arena).
local function findVolcano(root: Instance): (BasePart?, Vector3?)
	local folder = root:FindFirstChild(CFG.FolderName)
	if folder == nil then
		return nil, nil
	end
	local pool = folder:FindFirstChild("LavaPool")
	if pool == nil or not pool:IsA("BasePart") then
		return nil, nil
	end
	local vent = pool:FindFirstChild("Vent")
	local ventPos = if vent and vent:IsA("Attachment") then vent.WorldPosition else pool.Position + Vector3.new(0, 4, 0)
	return pool, ventPos
end

local function spec(bias: Vector3): LavaBallistics.Spec
	return {
		speedMin = CFG.BombSpeedMin,
		speedMax = CFG.BombSpeedMax,
		elevationMin = CFG.BombElevationMin,
		elevationMax = CFG.BombElevationMax,
		spreadDegrees = CFG.BombSpread,
		bias = bias,
		radiusMin = CFG.BombRadiusMin,
		radiusMax = CFG.BombRadiusMax,
		stagger = CFG.BombStagger,
	}
end

local function newLava(name: string, cf: CFrame, size: Vector3, color: Color3, shape: Enum.PartType?): Part?
	local folder = runtime()
	if folder == nil then
		return nil
	end
	local p = Instance.new("Part")
	p.Name = name
	if shape then
		p.Shape = shape
	end
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Color = color
	p.Size = size
	p.CFrame = cf
	p.Parent = folder
	return p
end

----------------------------------------------------------------------------------------------------
-- Hazards

local function addPool(at: Vector3, my: number)
	if #pools >= CFG.MaxPools then
		local oldest = table.remove(pools, 1)
		if oldest and oldest.part.Parent ~= nil then
			oldest.part:Destroy()
		end
	end
	local d = CFG.PoolRadius * 2
	local part = newLava("LavaSplashPool", CFrame.new(at + Vector3.new(0, POOL_HEIGHT / 2 - 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Vector3.new(POOL_HEIGHT, d, d), POOL_HOT, Enum.PartType.Cylinder)
	if part == nil then
		return
	end
	local pool: Pool = { part = part, centre = at, radius = CFG.PoolRadius }
	table.insert(pools, pool)
	task.delay(CFG.PoolSeconds, function()
		local index = table.find(pools, pool)
		if index then
			table.remove(pools, index)
		end
		if part.Parent ~= nil and token == my then
			part:Destroy()
		end
	end)
end

local function segmentDistance(p: Vector3, a: Vector3, b: Vector3): (number, Vector3)
	local ab = b - a
	local len2 = ab:Dot(ab)
	local t = if len2 > 1e-9 then math.clamp((p - a):Dot(ab) / len2, 0, 1) else 0
	local closest = a + ab * t
	local flat = Vector3.new(p.X - closest.X, 0, p.Z - closest.Z)
	return flat.Magnitude, closest
end

local function hazardStep(dt: number)
	local e = active
	local by: Player? = if e then e.by else nil
	if by == nil then
		-- A finished eruption keeps its pools and hot streams for a moment; they belong to the last slasher.
		by = lastBy
	end
	if by == nil or by.Parent == nil then
		return
	end
	local creator = by :: Player
	for _, t in ctx.combatants() do
		local pos = t.root.Position
		local dps, from = 0, pos
		for _, pool in pools do
			local flat = Vector3.new(pos.X - pool.centre.X, 0, pos.Z - pool.centre.Z).Magnitude
			local dy = pos.Y - pool.centre.Y
			if flat <= pool.radius and dy <= HAZARD_ABOVE and dy >= -HAZARD_BELOW and CFG.PoolDps > dps then
				dps, from = CFG.PoolDps, pool.centre
			end
		end
		if dps < CFG.FlowDps then
			for _, s in segments do
				if s.hot then
					local flat, closest = segmentDistance(pos, s.a, s.b)
					local dy = pos.Y - closest.Y
					if flat <= s.width / 2 and dy <= HAZARD_ABOVE and dy >= -HAZARD_BELOW then
						dps, from = CFG.FlowDps, closest
						break
					end
				end
			end
		end
		if dps > 0 and ctx.canAffect(creator, t.model) then
			ctx.damage(creator, t.model, dps * dt, SOURCE, from)
		end
	end
end

local function anyHazard(): boolean
	if #pools > 0 then
		return true
	end
	for _, s in segments do
		if s.hot then
			return true
		end
	end
	return false
end

local function ensureHazardLoop()
	if hazardToken == token then
		return
	end
	hazardToken = token
	local my = token
	task.spawn(function()
		while token == my and (active ~= nil or anyHazard()) do
			local dt = task.wait(CFG.HazardTickSeconds)
			if token ~= my then
				break
			end
			local ok, err = pcall(hazardStep, math.min(dt, CFG.HazardTickSeconds * 2))
			if not ok then
				warn("[Creator] volcano hazard failed: " .. tostring(err))
			end
		end
		if hazardToken == my then
			hazardToken = -1
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Bombs

-- Seconds until the bomb hits map geometry and where (march + segment raycasts), or nil (flew out).
local function bombImpact(bomb: LavaBallistics.Bomb, params: RaycastParams): (number?, Vector3?)
	local g = CFG.Gravity
	local t = 0
	local prev = bomb.launch
	-- Ignore the climb out of the crater: only the descending half of the arc can land.
	local apex = math.max(bomb.velocity.Y / g, 0)
	while t < CFG.BombMaxFlightSeconds do
		local nextT = t + ARC_STEP
		local p = LavaBallistics.position(bomb, nextT, g)
		if nextT > apex then
			local hit = workspace:Raycast(prev, p - prev, params)
			if hit then
				local fraction = (hit.Position - prev).Magnitude / math.max((p - prev).Magnitude, 1e-6)
				return t + ARC_STEP * math.clamp(fraction, 0, 1), hit.Position
			end
		end
		prev = p
		t = nextT
	end
	return nil, nil
end

local function splash(e: Eruption, at: Vector3)
	counters.impacts += 1
	local by = e.by
	if by.Parent ~= nil then
		for _, t in ctx.combatants() do
			local distance = (t.root.Position - at).Magnitude
			if distance <= CFG.SplashRadius and ctx.canAffect(by, t.model) then
				local amount = CFG.SplashDamage * (1 - 0.5 * distance / CFG.SplashRadius)
				ctx.damage(by, t.model, amount, SOURCE, at)
			end
		end
	end
	addPool(at, token)
	ensureHazardLoop()
end

local function wave(e: Eruption, params: RaycastParams)
	local count = math.min(CFG.BombsPerWave, CFG.MaxBombs - e.bombs)
	if count <= 0 then
		return
	end
	local seed = seeds:NextInteger(1, 2147483646)
	local bombs = LavaBallistics.bombs(seed, count, e.vent, spec(e.bias))
	local times: { number } = table.create(#bombs, 0)
	local my = token
	for i, bomb in bombs do
		local t, at = bombImpact(bomb, params)
		if t and at then
			times[i] = t
			local landing = at :: Vector3
			task.delay(bomb.delay + t, function()
				if token == my then
					splash(e, landing)
				end
			end)
		end
	end
	e.bombs += count
	counters.bombs += count
	ctx.fx("LavaBombs", seed, count, e.vent, e.bias, times)
end

----------------------------------------------------------------------------------------------------
-- Lava streams

local function groundBelow(x: number, z: number, fromY: number, params: RaycastParams): Vector3?
	local hit = workspace:Raycast(Vector3.new(x, fromY, z), Vector3.new(0, -GROUND_PROBE, 0), params)
	return if hit then hit.Position else nil
end

local function streamPaths(e: Eruption, params: RaycastParams): { { Vector3 } }
	local paths = {}
	local baseYaw = math.atan2(e.bias.Z, e.bias.X)
	local n = math.max(0, math.floor(CFG.FlowCount))
	for k = 1, n do
		local yaw = baseYaw + math.rad(FLOW_FAN_DEGREES) * (k - (n + 1) / 2)
		local dir = Vector3.new(math.cos(yaw), 0, math.sin(yaw))
		local path: { Vector3 } = {}
		local r = e.craterRadius * FLOW_START
		while r <= e.craterRadius * FLOW_START + CFG.FlowLengthStuds do
			-- A slight meander so the streams do not look ruled.
			local wobble = math.sin(r / 23 + k * 1.7) * 0.18
			local d = CFrame.Angles(0, wobble, 0):VectorToWorldSpace(dir)
			local at = e.vent + d * r
			local ground = groundBelow(at.X, at.Z, e.vent.Y + GROUND_PROBE / 2, params)
			if ground == nil then
				break
			end
			table.insert(path, ground + Vector3.new(0, 0.2, 0))
			r += FLOW_STEP
		end
		if #path >= 2 then
			table.insert(paths, path)
		end
	end
	return paths
end

local function growStreams(e: Eruption, params: RaycastParams)
	local my = token
	local paths = streamPaths(e, params)
	local interval = FLOW_STEP / math.max(CFG.FlowSpeed, 1)
	local longest = 0
	for _, path in paths do
		longest = math.max(longest, #path)
	end
	for i = 2, longest do
		if token ~= my then
			return
		end
		for _, path in paths do
			local a, b = path[i - 1], path[i]
			if a and b then
				local seg = b - a
				local taper = 1 - 0.45 * (i / longest)
				local width = CFG.FlowWidthStuds * taper
				local mid = (a + b) / 2
				local up = if math.abs(seg.Unit.Y) > 0.95 then Vector3.xAxis else Vector3.yAxis
				local part = newLava("LavaStream", CFrame.lookAt(mid, mid + seg, up), Vector3.new(width, 0.5, seg.Magnitude + 1), HOT)
				if part then
					table.insert(segments, { a = a, b = b, width = width, part = part, hot = true })
				end
			end
		end
		ensureHazardLoop()
		task.wait(interval)
	end
end

local function coolStreams(my: number)
	if token ~= my then
		return
	end
	for _, s in segments do
		if s.hot then
			s.hot = false
			if s.part.Parent ~= nil then
				s.part.Material = Enum.Material.Basalt
				s.part.Color = COOLED
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Eruption

local function run(e: Eruption)
	local my = token
	local params: RaycastParams = ctx.Map.geometryParams()
	task.spawn(growStreams, e, params)
	while token == my and os.clock() < e.endsAt do
		local ok, err = pcall(wave, e, params)
		if not ok then
			warn("[Creator] lava wave failed: " .. tostring(err))
		end
		task.wait(CFG.WaveSeconds)
	end
	if token ~= my then
		return
	end
	active = nil
	coolUntil = os.clock() + CFG.CooldownSeconds
	ctx.fx("EruptEnd", e.vent)
	task.delay(COOL_AFTER, coolStreams, my)
end

local function struck(pool: BasePart, vent: Vector3, origin: Vector3, direction: Vector3, terrainHit: Vector3?): boolean
	if terrainHit then
		local flat = Vector3.new(terrainHit.X - pool.Position.X, 0, terrainHit.Z - pool.Position.Z).Magnitude
		if flat <= CFG.ConeRadiusStuds and terrainHit.Y >= pool.Position.Y - CFG.ConeDepthStuds then
			return true
		end
	end
	local craterRadius = math.max(pool.Size.Y, pool.Size.Z) / 2
	local lateral, along = Validate.distanceToRay(origin, direction, vent)
	return along >= 0 and along <= CreatorConfig.TerrainCut.ReachStuds and lateral <= craterRadius + CreatorConfig.Slash.WidthStuds
end


function Volcano.onSlash(player: Player, origin: Vector3, direction: Vector3, terrainHit: Vector3?, _laneLen: number, root: Instance): boolean
	if ctx == nil or not CFG.Enabled or active ~= nil or os.clock() < coolUntil then
		return false
	end
	if typeof(root) ~= "Instance" or not Validate.finiteVector3(origin) or not Validate.finiteVector3(direction) then
		return false
	end
	local pool, vent = findVolcano(root)
	if pool == nil or vent == nil then
		return false
	end
	if not struck(pool, vent, origin, direction.Unit, terrainHit) then
		return false
	end
	local toSlasher = Vector3.new(origin.X - vent.X, 0, origin.Z - vent.Z)
	local bias = if toSlasher.Magnitude > 1e-3 then toSlasher.Unit else Vector3.xAxis
	local e: Eruption = {
		by = player,
		vent = vent,
		craterRadius = math.max(pool.Size.Y, pool.Size.Z) / 2,
		bias = bias,
		endsAt = os.clock() + CFG.DurationSeconds,
		bombs = 0,
	}
	active = e
	lastBy = player
	counters.eruptions += 1
	-- Public servers: only the slasher and their teammates feel the shake (0 / "" = everyone in range).
	local shakeUserId, shakeTeam = 0, ""
	if ctx.sessionKind() == "Public" then
		shakeUserId, shakeTeam = player.UserId, TeamUtil.teamOf(player) or ""
	end
	ctx.fx("Erupt", vent, CFG.DurationSeconds, CFG.ShakeRadius, e.craterRadius, shakeUserId, shakeTeam)
	ctx.audit(player, "volcano", "erupted")
	ensureHazardLoop()
	task.spawn(run, e)
	return true
end

function Volcano.reset()
	token += 1
	local e = active
	active = nil
	coolUntil = 0
	table.clear(pools)
	table.clear(segments)
	lastBy = nil
	local folder = runtime()
	if folder then
		folder:ClearAllChildren()
	end
	if e and ctx then
		ctx.fx("EruptEnd", e.vent)
	end
end

function Volcano.stats(): { [string]: number }
	return {
		eruptions = counters.eruptions,
		bombs = counters.bombs,
		impacts = counters.impacts,
		pools = #pools,
		streams = #segments,
		active = if active then 1 else 0,
	}
end

function Volcano.init(context: Ctx)
	ctx = context
end

return Volcano
