--!strict
-- [Creator] Test creatures (docs/blackline/CREATOR_MODE.md 3.6.7, D22). Loaded by CreatorSystem,
-- which has already checked the argument types (a is a string of at most Remote.MaxIdLength), the
-- rate limit, authorization, the session gate, CreatorMode and the action cooldown.
--
-- PortWildlifeSystem has no spawn API (it only exports init / start and runs its own Breakwater
-- companions), so this uses the showcase path:
--   SpawnCreature(id)  id in CreatorConfig.Creatures.Ids ("aerie" | "buoy" | "brineback" | "cairn" | "frostfang" | "anubis").
--     At most Creatures.Max creatures exist server-wide ("Creature limit reached" past it). The model
--     is PortFauna.create(Names[id], ServerStorage.PortFauna) (the imported kit when present, else the
--     block placeholder), eyes restored (EyeRestore.apply, idempotent), every part anchored with
--     CanCollide / CanQuery / CanTouch off, CreatorSpawned=true and CreatorOwner=<UserId>, parented to
--     MapSystem.runtime.CreatorCreatures (never shot-queried). It appears Creatures.SpawnDistanceStuds
--     in front of the creator, snapped to the floor, and walks a circle of Creatures.WanderRadiusStuds
--     at Creatures.WalkSpeed that starts at that spot and swings away from the creator. The Aerie
--     circles in the air flapping; the others stride (PortMotion.animate moves wings and legs).
--   ClearCreatures     removes this creator's creatures.
-- One Heartbeat loop drives every creature, throttled to Creatures.StepHz, and only runs while
-- creatures exist. DISABLE ALL / creator mode off and leaving remove the creator's creatures; every
-- world reset (match end, arena setup, match start) removes all of them.
-- Creatures are visual test props: they never attack and never take damage (nothing can hit them).

local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local PortFauna = require(Shared.PortFauna)
local PortMotion = require(Shared.PortMotion)
local PortWildlife = require(Shared.PortWildlife)
local EyeRestore = require(Shared.Util.EyeRestore)

-- The part of CreatorContext (CREATOR_MODE.md 3.3) this handler uses.
type Ctx = {
	Map: any, -- MapSystem
	creatorBody: (player: Player) -> (Model?, BasePart?, Humanoid?, BasePart?),
	runFolder: (name: string) -> Folder,
}

type Creature = {
	model: Model,
	owner: number, -- UserId of the creator who spawned it
	name: string, -- PortFauna id ("Aerie", ...)
	centre: Vector3, -- circle centre, on the floor
	radius: number,
	lift: number, -- pivot height above the floor (from the model's bounds)
	phase: number, -- angle on the circle at bornAt (radians)
	spin: number, -- +1 or -1 (direction around the circle)
	omega: number, -- radians per second
	bornAt: number, -- os.clock()
	flier: boolean,
}

local Creatures = {}

local CFG = CreatorConfig.Creatures
local NAMES = (CFG.Names :: any) :: { [string]: string }
local FOLDER = "CreatorCreatures"

-- Presentation only (how the props look; nothing here touches gameplay):
local FLIER_HOVER = 3.5 -- studs the Aerie circles above the floor
local FLIER_BOB = 0.6 -- studs of up-and-down bob while it circles
local FLIER_BOB_RATE = 2.2 -- radians per second of that bob
local FLOOR_PROBE_UP = 6 -- the floor ray starts this far above the creator's feet
local FLOOR_PROBE_DOWN = 40 -- and looks this far below them

local context: Ctx? = nil
local creatures: { Creature } = {}
local stepConnection: RBXScriptConnection? = nil
local accumulated = 0

local function destroyAt(index: number)
	local c = creatures[index]
	table.remove(creatures, index)
	if c.model.Parent ~= nil then
		c.model:Destroy()
	end
end

-- Drops entries whose model went away on its own (a runtime folder cleared by someone else).
local function prune()
	for i = #creatures, 1, -1 do
		if creatures[i].model.Parent == nil then
			table.remove(creatures, i)
		end
	end
end

local function stopLoop()
	local connection = stepConnection
	if connection then
		connection:Disconnect()
		stepConnection = nil
	end
	accumulated = 0
end

-- Pose for time `now`: position on the circle, facing along it, plus the wing / leg angle.
local function poseOf(c: Creature, now: number): (CFrame, number)
	local t = now - c.bornAt
	local theta = c.phase + c.spin * c.omega * t
	local around = Vector3.new(math.cos(theta), 0, math.sin(theta))
	local tangent = Vector3.new(-math.sin(theta), 0, math.cos(theta)) * c.spin
	local position = c.centre + around * c.radius + Vector3.yAxis * c.lift
	local angle: number
	if c.flier then
		position += Vector3.yAxis * (FLIER_HOVER + math.sin(t * FLIER_BOB_RATE) * FLIER_BOB)
		angle = math.sin(t * PortWildlife.FlapRate) * PortWildlife.FlapAngle
	else
		if c.name == "Brineback" then
			-- The Breakwater companion's hop (PortMotion.sample: Hop * |sin(lap angle * Hops)|).
			position += Vector3.yAxis * (PortWildlife.Hop * math.abs(math.sin(theta * PortWildlife.Hops)))
		end
		angle = math.sin(t * PortWildlife.FlapRate) * PortWildlife.Stride
	end
	return CFrame.lookAt(position, position + tangent), angle
end

local function step(dt: number)
	accumulated += dt
	local interval = 1 / math.max(CFG.StepHz, 1)
	if accumulated < interval then
		return
	end
	accumulated = math.min(accumulated - interval, interval) -- no catch-up bursts after a hitch
	local now = os.clock()
	for i = #creatures, 1, -1 do
		local c = creatures[i]
		if c.model.Parent == nil then
			table.remove(creatures, i)
		else
			local ok, err = pcall(function()
				local cf, angle = poseOf(c, now)
				PortMotion.animate(c.model, cf, angle)
			end)
			if not ok then
				warn("[Creator] creature step failed, removing", c.name, err)
				destroyAt(i)
			end
		end
	end
	if #creatures == 0 then
		stopLoop()
	end
end

local function ensureLoop()
	if stepConnection == nil then
		accumulated = 0
		stepConnection = RunService.Heartbeat:Connect(step)
	end
end

-- Floor height under `spot`: a geometry-only ray (characters, bots, dummies, cosmetics and runtime
-- objects are skipped), or `fallback` when nothing is there.
local function floorAt(ctx: Ctx, spot: Vector3, feetY: number, fallback: number): number
	local from = Vector3.new(spot.X, feetY + FLOOR_PROBE_UP, spot.Z)
	local ok, hit = pcall(function()
		return workspace:Raycast(from, Vector3.new(0, -(FLOOR_PROBE_UP + FLOOR_PROBE_DOWN), 0), ctx.Map.geometryParams())
	end)
	if ok and hit then
		return (hit :: RaycastResult).Position.Y
	end
	return fallback
end

-- Height of the model's pivot above the bottom of its bounds (the model is still upright, at rest).
local function liftOf(model: Model): number
	local pivot = model:GetPivot()
	local box, size = model:GetBoundingBox()
	return math.max(0, pivot.Position.Y - (box.Position.Y - size.Y / 2))
end

local function prepare(model: Model, owner: Player)
	for _, d in model:GetDescendants() do
		if d:IsA("LuaSourceContainer") or d:IsA("ProximityPrompt") or d:IsA("Humanoid") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			local part = d :: BasePart
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
		end
	end
	model:SetAttribute("CreatorSpawned", true)
	model:SetAttribute("CreatorOwner", owner.UserId)
end

local function spawnCreature(player: Player, raw: any): (boolean, string?)
	local ctx = context
	if ctx == nil then
		return false, nil
	end
	if typeof(raw) ~= "string" or #raw > CreatorConfig.Remote.MaxIdLength then
		return false, "Unknown creature"
	end
	local key = string.lower(raw)
	local name = if table.find(CFG.Ids, key) then NAMES[key] else nil
	if typeof(name) ~= "string" then
		return false, "Unknown creature"
	end
	prune()
	if #creatures >= CFG.Max then
		return false, "Creature limit reached"
	end
	local _, root, humanoid = ctx.creatorBody(player)
	if root == nil then
		return false, "Spawn creatures while alive"
	end
	local look = root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = if flat.Magnitude > 1e-3 then flat.Unit else Vector3.new(0, 0, -1)
	local hip = if humanoid then humanoid.HipHeight else 0
	local feetY = root.Position.Y - root.Size.Y / 2 - hip
	local spot = Vector3.new(root.Position.X, feetY, root.Position.Z) + flat * CFG.SpawnDistanceStuds
	local floorY = floorAt(ctx, spot, feetY, feetY)

	local model = PortFauna.create(name, ServerStorage:FindFirstChild("PortFauna"))
	EyeRestore.apply(model, nil, name)
	prepare(model, player)

	local radius = math.max(CFG.WanderRadiusStuds, 0.5)
	-- The circle starts at the spawn spot and swings away from the creator, so the creature appears
	-- exactly where expected and never walks through them.
	local centre = Vector3.new(spot.X, floorY, spot.Z) + flat * radius
	local back = -flat
	local creature: Creature = {
		model = model,
		owner = player.UserId,
		name = name,
		centre = centre,
		radius = radius,
		lift = liftOf(model),
		phase = math.atan2(back.Z, back.X),
		spin = 1, -- one direction: creatures spawned at one spot follow each other in a line
		omega = CFG.WalkSpeed / radius,
		bornAt = os.clock(),
		flier = name == "Aerie",
	}
	local posed, err = pcall(function()
		local cf, angle = poseOf(creature, creature.bornAt)
		PortMotion.animate(model, cf, angle)
	end)
	if not posed then
		warn("[Creator] creature pose failed", name, err)
		model:Destroy()
		return false, "That creature could not be placed"
	end
	model.Parent = ctx.runFolder(FOLDER)
	table.insert(creatures, creature)
	ensureLoop()
	return true, nil
end

-- Removes every creature `userId` spawned (all of them when nil). Returns how many went.
local function removeCreatures(userId: number?): number
	local removed = 0
	for i = #creatures, 1, -1 do
		if userId == nil or creatures[i].owner == userId then
			destroyAt(i)
			removed += 1
		end
	end
	if #creatures == 0 then
		stopLoop()
	end
	return removed
end

-- Handler API ---------------------------------------------------------------------------------------

function Creatures.init(ctx: any)
	context = ctx :: Ctx
end

function Creatures.onToggle(_player: Player, _toggleId: string, _on: boolean)
	-- No toggles.
end

function Creatures.onAction(player: Player, actionId: string, a: any, _b: any, _c: any): (boolean, string?)
	if actionId == "SpawnCreature" then
		return spawnCreature(player, a)
	elseif actionId == "ClearCreatures" then
		removeCreatures(player.UserId)
		return true, nil
	end
	return false, nil
end

function Creatures.clearPlayer(player: Player, reason: string)
	-- Creatures outlive a respawn and Clear Effects; they go with DISABLE ALL and leaving.
	if reason == "DisableAll" or reason == "Leaving" then
		removeCreatures(player.UserId)
	end
end

function Creatures.resetWorld(_reason: string)
	removeCreatures(nil)
end

-- Debug / smoke tests: how many creatures are alive.
function Creatures.count(): number
	prune()
	return #creatures
end

return Creatures
