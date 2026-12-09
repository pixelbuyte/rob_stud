--!strict
-- BLACKLINE props on the real maps. Every match, the live arena gets a seeded set of destructible / physics props
-- from the Environment kit: wooden crate clusters (2-3 crates, some stacked) as extra cover, plus office desks and
-- chairs backed against buildings. The same match index on the same arena always gives the same layout.
--
--   PropSystem.populate(arena)   clears, then places props on `arena` (MatchSystem.runMatch, after Environment.reset)
--   PropSystem.clear()           destroys every prop this system placed (Workspace.BlacklineProps)
--
-- Spots are found procedurally instead of hand-placed, so the gem arenas and Floodline need no authoring:
--   * downward raycasts (MapSystem.geometryParams) find flat walkable floors (normal.Y high, every footprint corner
--     within FLAT_TOL), layer by layer, inside the height band around the spawns (keeps props off rooftops)
--   * GetPartBoundsInBox (refined with GetPartsInPart for meshes and wedges) proves the footprint is empty
--   * horizontal probes reject spots that would pinch a passage, sit beside a doorway or wall end, or stand in a
--     corridor; props either sit flush against a wall (snapped) or leave a full lane free on that side
--   * props keep SPAWN_CLEARANCE from every SpawnLocation, stay out of EnvProtected volumes, Floodline's deck, shutter
--     gates, switches and Core / deposit pads, keep GROUP_GAP from each other and are spread over a grid of cells
-- Props are rebuilt each match, so Environment.reset() (which puts them home) never has to know about map changes.
-- A crate stacked on another is woken when the one below it breaks or moves, so it never hangs in the air.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.CrosswireShared
local State = require(Shared.State)
local EnvConfig = require(Shared.Environment.EnvConfig)
local EnvKit = require(Shared.Environment.EnvKit)
local Environment = require(script.Parent.Parent.Environment.Environment)
local ArenaSystem = require(script.Parent.ArenaSystem)
local MapSystem = require(script.Parent.MapSystem)
local Layout = require(script.Parent.Parent.Map.Layout)

-- ------------------------------------------------------------------------------------------------ tuning
local FOLDER_NAME = "BlacklineProps"
local CRATE_KIT = "crate_wood"
local DESK_KIT = "desk_office"
local CHAIR_KIT = "office_chair"

-- How much goes on a map (inclusive ranges, rolled from the match seed)
local CRATES_MIN, CRATES_MAX = 10, 16
local FURNITURE_MIN, FURNITURE_MAX = 4, 6
local DESK_CHAIR_CHANCE = 0.6 -- a desk gets a chair tucked in front of it
local LONE_DESK_CHANCE = 0.5 -- otherwise: a desk on its own vs a chair on its own
local CRATE_WALL_CHANCE = 0.55 -- share of crate clusters that line up against a nearby wall; the rest stand free

-- Keep-out and spacing (studs)
local SPAWN_CLEARANCE = 14 -- from a SpawnLocation pad edge to the nearest prop footprint
local GROUP_GAP = 8 -- edge to edge between two prop groups, so clusters read as cover and never form a maze
local SAME_LEVEL_DY = 8 -- groups further apart vertically are on different floors and don't crowd each other
local EDGE_MARGIN = 6 -- from the edge of the map footprint
local KEEP_OUT_MARGIN = 6 -- around Floodline's deck / landing, shutters, switches, Core and deposit pads
local ARENA_SPAWN_PAD = 80 -- gem arenas: search no further than this beyond the spawns' box (skips backdrop meshes)

-- Ground
local MIN_NORMAL_Y = 0.95 -- flat floor only (ramps and stair noses fail this or FLAT_TOL)
local FLAT_TOL = 0.25 -- every support sample within this of the others: never floating, never sunk
local SUPPORT_INSET = 0.25
local SUPPORT_UP = 2 -- support / floor rays start this far above the floor
local BAND_BELOW = 20 -- floors accepted from (lowest spawn top - BAND_BELOW) ...
local BAND_ABOVE = 7 -- ... to (highest spawn top + BAND_ABOVE): keeps props off roofs and awnings
local FLOODLINE_MIN_GROUND_Y = Layout.LowerY - 0.25 -- the wadeable canal bed is water, not floor
local MAX_LAYERS = 5 -- floors examined per column (roof, upper floor, ground ...)
local LAYER_STEP = 0.05 -- continue a column just below the last surface

-- Clearance box
local GROUND_SKIN = 0.15 -- box starts this far above the floor so the floor itself never counts
local HEADROOM = 1 -- free space required above the tallest piece
local CLEAR_PAD = 0.05
local FP_PAD = 0.1 -- footprint padding around the pieces' visual bounds

-- Lanes, doorways and walls
local PROBE_HEIGHTS = { 1.5, 4 } -- knee and chest: windows above a wall don't read as openings
local FACE_SKIN = 0.05
local FACE_PROBE = 10 -- horizontal probe length from each face
local DOOR_SPAN = 5 -- probes also run this far past each face end, to find doorways and wall ends
local FLUSH_GAP = 0.6 -- a gap this small is "against the wall": nobody walks through it
local FLUSH_TARGET = 0.2 -- snapped props end up this far from the wall
local PASS_WIDTH = 5 -- any gap between FLUSH_GAP and this is a pinch point (rejected or snapped shut)
local OPEN_NEAR = 7 -- a wall closer than this with a much deeper probe beside it = opening (door, wall end)
local OPEN_JUMP = 3
local LANE_HEIGHT = 2.5
local LANE_PROBE = 24
local MIN_LANE_WIDTH = 16 -- wall-to-wall width (through the prop) below which the spot is a corridor
local WALK_NEAR = 1.5 -- floor must continue beside every open face, at these distances ...
local WALK_STEP_TOL = 0.5 -- ... and at this height difference, so props never block a ledge walk
local WALK_MIN_NORMAL_Y = 0.7
local WALL_SEARCH = 10
local WALL_DIRECTIONS = 12
local WALL_PROBE_HEIGHT = 2.5
local WALL_MAX_NORMAL_Y = 0.35
local INVISIBLE = 0.98 -- invisible boundary walls are obstacles but never something to back furniture onto
local SOLID_SKIPS = 4 -- non-colliding hits skipped per ray
local SKIP_STEP = 0.05

-- Cluster shapes
local CRATE_GAP = 0.3 -- between neighbouring crates (covers their yaw jitter)
local STACK_LIFT = 0.02
local CRATE_YAW_JITTER = 4 -- degrees
local STACK_YAW_JITTER = 12
local STACK_SHIFT = 0.2
local CHAIR_AT_DESK = Vector3.new(-0.8, 0, -2.75) -- desk space: in front of the knee hole, facing the desk
local CHAIR_YAW_JITTER = 10

-- Search budget
local CELL_SIZE = 36 -- grid cell edge used to spread groups over the map
local MAX_CELLS_AXIS = 8
local CELL_FAIL_LIMIT = 6 -- a cell that failed this often in a phase is skipped
local ATTEMPTS_PER_GROUP = 30
local FURNITURE_ATTEMPTS = 180
local CRATE_ATTEMPTS = 300
local MAX_GROUP_FAILURES = 3 -- consecutive groups that found no spot end the phase
-- Server time spent searching before yielding a frame. Time-based (not a fixed attempt count) because one full
-- evaluation can cost ~150 raycasts on mesh-heavy arenas; this keeps every frame light and the total delay short.
local SLICE_SECONDS = 0.004

-- Stacked crates
local STACK_CHECK_SECONDS = 0.5
local STACK_MOVE_TOL = 0.4
local NUDGE_DAMAGE = 1 -- wakes the crate on top (PhysicsPropService) at no real cost to its durability

-- ------------------------------------------------------------------------------------------------ types
type Footprint = { x0: number, x1: number, z0: number, z1: number, h: number }
type Piece = { kitId: string, offset: CFrame, dynamic: boolean }
type GroupStack = { top: number, bottoms: { number } }
type Group = { pieces: { Piece }, stacks: { GroupStack }, fp: Footprint, needsWall: boolean }
type Rect = { x0: number, x1: number, z0: number, z1: number }
type Cell = { x0: number, x1: number, z0: number, z1: number, uses: number, fails: number }
type SpawnInfo = { pos: Vector3, half: number }
type Placed = { center: Vector3, radius: number }
type Wall = { position: Vector3, normal: Vector3, distance: number }
type FaceDef = { name: string, n: Vector3, t: Vector3, axis: Vector3 }
type FaceResult = { direct: number, opening: boolean }
type Stack = { top: Model, bottoms: { Model }, homes: { Vector3 }, states: { any }, nudged: boolean }

type Ctx = {
	arena: ArenaSystem.Arena,
	rng: Random,
	folder: Folder,
	probe: Part,
	rayParams: RaycastParams,
	groundParams: RaycastParams,
	overlap: OverlapParams,
	refineParams: OverlapParams,
	groundRoot: Instance,
	groundExclude: { Instance },
	allowTerrain: boolean,
	minGroundY: number,
	maxGroundY: number,
	rayTopY: number,
	rayBottomY: number,
	bounds: Rect,
	spawns: { SpawnInfo },
	protected: { BasePart },
	keepOut: { Rect },
	placed: { Placed },
	cells: { Cell },
	attempts: number,
	serial: number,
	sliceStart: number,
}

local FACES: { FaceDef } = {
	{ name = "+Z", n = Vector3.new(0, 0, 1), t = Vector3.new(1, 0, 0), axis = Vector3.new(0, 0, 1) },
	{ name = "-Z", n = Vector3.new(0, 0, -1), t = Vector3.new(1, 0, 0), axis = Vector3.new(0, 0, 1) },
	{ name = "+X", n = Vector3.new(1, 0, 0), t = Vector3.new(0, 0, 1), axis = Vector3.new(1, 0, 0) },
	{ name = "-X", n = Vector3.new(-1, 0, 0), t = Vector3.new(0, 0, 1), axis = Vector3.new(1, 0, 0) },
}

-- local axes through the footprint centre for the corridor test (diagonals catch corridors at an angle to the prop)
local LANE_AXES: { Vector3 } = {
	Vector3.new(1, 0, 0),
	Vector3.new(0, 0, 1),
	Vector3.new(1, 0, 1).Unit,
	Vector3.new(1, 0, -1).Unit,
}

local PropSystem = {}

local generation = 0 -- bumped by clear(); a populate that yielded stops when it changes
local currentFolder: Folder? = nil
local stacks: { Stack } = {}
local kitBoxes: { [string]: Footprint | false } = {}

-- ------------------------------------------------------------------------------------------------ geometry helpers
local function aabb(cf: CFrame, size: Vector3): (Vector3, Vector3)
	local lo = Vector3.one * math.huge
	local hi = Vector3.one * -math.huge
	for _, sx in { -0.5, 0.5 } do
		for _, sy in { -0.5, 0.5 } do
			for _, sz in { -0.5, 0.5 } do
				local corner = cf:PointToWorldSpace(size * Vector3.new(sx, sy, sz))
				lo = lo:Min(corner)
				hi = hi:Max(corner)
			end
		end
	end
	return lo, hi
end

local function partsBox(root: Instance): (Vector3?, Vector3?)
	local lo: Vector3? = nil
	local hi: Vector3? = nil
	local list = root:GetDescendants()
	table.insert(list, root)
	for _, d in list do
		if d:IsA("BasePart") then
			local a, b = aabb(d.CFrame, d.Size)
			lo = if lo then lo:Min(a) else a
			hi = if hi then hi:Max(b) else b
		end
	end
	return lo, hi
end

local function rectAround(lo: Vector3, hi: Vector3, margin: number): Rect
	return { x0 = lo.X - margin, x1 = hi.X + margin, z0 = lo.Z - margin, z1 = hi.Z + margin }
end

-- Raycast that passes through anything players can walk through (CanCollide off), like the shot query's idea of
-- "solid" minus characters. The params already respect CanCollide; the skip loop is a second line of defence.
local function castSolid(origin: Vector3, dir: Vector3, params: RaycastParams): RaycastResult?
	local length = dir.Magnitude
	if length < 1e-3 then
		return nil
	end
	local unit = dir / length
	local o = origin
	local remaining = length
	for _ = 1, SOLID_SKIPS do
		local r = Workspace:Raycast(o, unit * remaining, params)
		if r == nil then
			return nil
		end
		local inst = r.Instance
		if inst:IsA("BasePart") and inst.CanCollide then
			return r
		end
		remaining -= (r.Position - o).Magnitude + SKIP_STEP
		if remaining <= 0 then
			return nil
		end
		o = r.Position + unit * SKIP_STEP
	end
	return nil
end

local function isWater(r: RaycastResult): boolean
	return r.Instance == Workspace.Terrain and r.Material == Enum.Material.Water
end

local function excluded(ctx: Ctx, inst: Instance): boolean
	for _, root in ctx.groundExclude do
		if inst:IsDescendantOf(root) then
			return true
		end
	end
	return false
end

-- A surface props may stand on: flat, inside the floor band, part of the live map's walkable geometry.
local function acceptGround(ctx: Ctx, r: RaycastResult): boolean
	if r.Normal.Y < MIN_NORMAL_Y then
		return false
	end
	local y = r.Position.Y
	if y < ctx.minGroundY or y > ctx.maxGroundY then
		return false
	end
	local inst = r.Instance
	if inst == Workspace.Terrain then
		return ctx.allowTerrain and r.Material ~= Enum.Material.Water
	end
	if not inst:IsDescendantOf(ctx.groundRoot) or inst:IsA("SpawnLocation") then
		return false
	end
	return not excluded(ctx, inst)
end

-- Every acceptable floor height in the column at (x, z), top down (a roof hit continues to the floor under it).
local function groundLayers(ctx: Ctx, x: number, z: number): { number }
	local out: { number } = {}
	local y = ctx.rayTopY
	for _ = 1, MAX_LAYERS do
		local length = y - ctx.rayBottomY
		if length <= 0 then
			break
		end
		local o = Vector3.new(x, y, z)
		local r = castSolid(o, Vector3.new(0, -length, 0), ctx.groundParams)
		if r == nil or isWater(r) then
			break
		end
		if acceptGround(ctx, r) then
			table.insert(out, r.Position.Y)
		end
		y = r.Position.Y - LAYER_STEP
	end
	return out
end

-- The closest real wall around a spot (props back onto it), or nil.
local function nearestWall(ctx: Ctx, spot: Vector3): Wall?
	local o = spot + Vector3.new(0, WALL_PROBE_HEIGHT, 0)
	local best: Wall? = nil
	for i = 0, WALL_DIRECTIONS - 1 do
		local a = i * 2 * math.pi / WALL_DIRECTIONS
		local r = castSolid(o, Vector3.new(math.cos(a), 0, math.sin(a)) * WALL_SEARCH, ctx.rayParams)
		if r and math.abs(r.Normal.Y) < WALL_MAX_NORMAL_Y then
			local inst = r.Instance
			local visible = inst == Workspace.Terrain or (inst:IsA("BasePart") and inst.Transparency < INVISIBLE)
			local flat = Vector3.new(r.Normal.X, 0, r.Normal.Z)
			local d = (r.Position - o).Magnitude
			-- props placed earlier this match still block lanes (probeFace / laneOk), but never count as a wall to
			-- back onto: a desk lined up against a crate would just be pulled into the crate's GROUP_GAP and rejected
			local isProp = inst:IsDescendantOf(ctx.folder)
			if visible and not isProp and not excluded(ctx, inst) and flat.Magnitude > 1e-3
				and (best == nil or d < (best :: Wall).distance) then
				best = { position = r.Position, normal = flat.Unit, distance = d }
			end
		end
	end
	return best
end

-- ------------------------------------------------------------------------------------------------ footprints
local function footprintCenter(fp: Footprint): Vector3
	return Vector3.new((fp.x0 + fp.x1) / 2, 0, (fp.z0 + fp.z1) / 2)
end

local function footprintRadius(fp: Footprint): number
	return 0.5 * math.sqrt((fp.x1 - fp.x0) ^ 2 + (fp.z1 - fp.z0) ^ 2)
end

-- The kit's intact visual bounds in module space (origin bottom-centre), from the generated kit data.
local function kitBox(kitId: string): Footprint?
	local cached = kitBoxes[kitId]
	if cached ~= nil then
		return if cached then cached else nil
	end
	local kit = EnvKit.get(kitId)
	if kit == nil then
		kitBoxes[kitId] = false
		return nil
	end
	local lo = Vector3.one * math.huge
	local hi = Vector3.one * -math.huge
	for _, kp in kit.parts do
		local shown = (kp.role == "static" and #kp.showIn == 0) or table.find(kp.showIn, kit.resetState) ~= nil
		if kp.role ~= "debris" and shown then
			lo = lo:Min(kp.centre - kp.size / 2)
			hi = hi:Max(kp.centre + kp.size / 2)
		end
	end
	if lo.X == math.huge then
		kitBoxes[kitId] = false
		return nil
	end
	local box: Footprint = { x0 = lo.X, x1 = hi.X, z0 = lo.Z, z1 = hi.Z, h = hi.Y }
	kitBoxes[kitId] = box
	return box
end

local function footprintOf(pieces: { Piece }): Footprint?
	local x0, x1, z0, z1, h = math.huge, -math.huge, math.huge, -math.huge, 0
	for _, piece in pieces do
		local box = kitBox(piece.kitId)
		if box == nil then
			return nil
		end
		for _, cx in { box.x0, box.x1 } do
			for _, cz in { box.z0, box.z1 } do
				local q = piece.offset:PointToWorldSpace(Vector3.new(cx, 0, cz))
				x0, x1 = math.min(x0, q.X), math.max(x1, q.X)
				z0, z1 = math.min(z0, q.Z), math.max(z1, q.Z)
			end
		end
		h = math.max(h, piece.offset.Y + box.h)
	end
	return { x0 = x0 - FP_PAD, x1 = x1 + FP_PAD, z0 = z0 - FP_PAD, z1 = z1 + FP_PAD, h = h + FP_PAD }
end

-- ------------------------------------------------------------------------------------------------ groups
-- Crate slots in crate units: (column x, level, column z). Level 1 rests on the level-0 crates under it.
local CRATE_LAYOUTS: { [number]: { { Vector3 } } } = {
	[1] = { { Vector3.new(0, 0, 0) } },
	[2] = {
		{ Vector3.new(-0.5, 0, 0), Vector3.new(0.5, 0, 0) }, -- pair
		{ Vector3.new(0, 0, 0), Vector3.new(0, 1, 0) }, -- tower
	},
	[3] = {
		{ Vector3.new(-0.5, 0, 0), Vector3.new(0.5, 0, 0), Vector3.new(0, 1, 0) }, -- pyramid
		{ Vector3.new(-1, 0, 0), Vector3.new(0, 0, 0), Vector3.new(1, 0, 0) }, -- row
		{ Vector3.new(-0.5, 0, -0.5), Vector3.new(0.5, 0, -0.5), Vector3.new(-0.5, 0, 0.5) }, -- ell
		{ Vector3.new(-0.5, 0, 0), Vector3.new(-0.5, 1, 0), Vector3.new(0.5, 0, 0) }, -- tower and one
	},
}

local function crateGroup(rng: Random, remaining: number): Group?
	local box = kitBox(CRATE_KIT)
	if box == nil or remaining < 1 then
		return nil
	end
	local count = if remaining >= 3 then rng:NextInteger(2, 3) elseif remaining == 2 then 2 else 1
	local pool = CRATE_LAYOUTS[count]
	local slots = pool[rng:NextInteger(1, #pool)]
	local sx, sz = box.x1 - box.x0 + CRATE_GAP, box.z1 - box.z0 + CRATE_GAP
	local centreOff = CFrame.new(-(box.x0 + box.x1) / 2, 0, -(box.z0 + box.z1) / 2)
	local pieces: { Piece } = {}
	for _, slot in slots do
		local stacked = slot.Y > 0
		local jitter = if stacked then STACK_YAW_JITTER else CRATE_YAW_JITTER
		local yaw = math.rad(rng:NextNumber(-jitter, jitter))
		local shift = if stacked
			then Vector3.new(rng:NextNumber(-STACK_SHIFT, STACK_SHIFT), 0, rng:NextNumber(-STACK_SHIFT, STACK_SHIFT))
			else Vector3.zero
		local pos = Vector3.new(slot.X * sx, slot.Y * (box.h + STACK_LIFT), slot.Z * sz) + shift
		table.insert(pieces, { kitId = CRATE_KIT, offset = CFrame.new(pos) * CFrame.Angles(0, yaw, 0) * centreOff, dynamic = true })
	end
	local groupStacks: { GroupStack } = {}
	for i, slot in slots do
		if slot.Y > 0 then
			local bottoms: { number } = {}
			for j, other in slots do
				if other.Y == slot.Y - 1 and math.abs(other.X - slot.X) < 1 and math.abs(other.Z - slot.Z) < 1 then
					table.insert(bottoms, j)
				end
			end
			table.insert(groupStacks, { top = i, bottoms = bottoms })
		end
	end
	local fp = footprintOf(pieces)
	if fp == nil then
		return nil
	end
	return { pieces = pieces, stacks = groupStacks, fp = fp, needsWall = false }
end

-- Furniture always backs onto a wall (desk back / chair backrest = local +Z), like it would in a real room.
local function furnitureGroup(rng: Random, remaining: number): Group?
	local hasDesk = kitBox(DESK_KIT) ~= nil
	local hasChair = kitBox(CHAIR_KIT) ~= nil
	if remaining < 1 or not (hasDesk or hasChair) then
		return nil
	end
	local pieces: { Piece } = {}
	local roll = rng:NextNumber()
	if hasDesk and (not hasChair or roll < DESK_CHAIR_CHANCE or rng:NextNumber() < LONE_DESK_CHANCE) then
		table.insert(pieces, { kitId = DESK_KIT, offset = CFrame.new(), dynamic = false })
		if hasChair and remaining >= 2 and roll < DESK_CHAIR_CHANCE then
			local yaw = math.pi + math.rad(rng:NextNumber(-CHAIR_YAW_JITTER, CHAIR_YAW_JITTER))
			table.insert(pieces, { kitId = CHAIR_KIT, offset = CFrame.new(CHAIR_AT_DESK) * CFrame.Angles(0, yaw, 0), dynamic = true })
		end
	else
		table.insert(pieces, { kitId = CHAIR_KIT, offset = CFrame.new(), dynamic = true })
	end
	local fp = footprintOf(pieces)
	if fp == nil then
		return nil
	end
	return { pieces = pieces, stacks = {}, fp = fp, needsWall = true }
end

-- ------------------------------------------------------------------------------------------------ spot tests
local function zonesOk(ctx: Ctx, origin: CFrame, fp: Footprint): boolean
	local c = origin:PointToWorldSpace(footprintCenter(fp))
	local r = footprintRadius(fp)
	local b = ctx.bounds
	if c.X - r < b.x0 + EDGE_MARGIN or c.X + r > b.x1 - EDGE_MARGIN or c.Z - r < b.z0 + EDGE_MARGIN
		or c.Z + r > b.z1 - EDGE_MARGIN then
		return false
	end
	for _, s in ctx.spawns do
		if (s.pos - c).Magnitude - r - s.half < SPAWN_CLEARANCE then
			return false
		end
	end
	for _, zone in ctx.keepOut do
		local qx = math.clamp(c.X, zone.x0, zone.x1)
		local qz = math.clamp(c.Z, zone.z0, zone.z1)
		if (qx - c.X) ^ 2 + (qz - c.Z) ^ 2 < r * r then
			return false
		end
	end
	local mid = c + Vector3.new(0, fp.h / 2, 0)
	for _, v in ctx.protected do
		local lp = v.CFrame:PointToObjectSpace(mid)
		local half = v.Size / 2
		if math.abs(lp.X) < half.X + r and math.abs(lp.Y) < half.Y + fp.h / 2 and math.abs(lp.Z) < half.Z + r then
			return false
		end
	end
	for _, p in ctx.placed do
		if math.abs(p.center.Y - c.Y) < SAME_LEVEL_DY then
			local dx, dz = p.center.X - c.X, p.center.Z - c.Z
			if math.sqrt(dx * dx + dz * dz) - p.radius - r < GROUP_GAP then
				return false
			end
		end
	end
	return true
end

-- Floor under the whole footprint: returns the height to stand the group on, or nil when it would float or tilt.
local function support(ctx: Ctx, origin: CFrame, fp: Footprint): number?
	local baseY = origin.Y
	local best = -math.huge
	for _, lx in { fp.x0 + SUPPORT_INSET, (fp.x0 + fp.x1) / 2, fp.x1 - SUPPORT_INSET } do
		for _, lz in { fp.z0 + SUPPORT_INSET, (fp.z0 + fp.z1) / 2, fp.z1 - SUPPORT_INSET } do
			local p = origin:PointToWorldSpace(Vector3.new(lx, 0, lz))
			local r = castSolid(Vector3.new(p.X, baseY + SUPPORT_UP, p.Z), Vector3.new(0, -(SUPPORT_UP + FLAT_TOL + 0.5), 0),
				ctx.groundParams)
			if r == nil or not acceptGround(ctx, r) or math.abs(r.Position.Y - baseY) > FLAT_TOL then
				return nil
			end
			best = math.max(best, r.Position.Y)
		end
	end
	return best
end

-- Nothing solid inside the footprint volume. GetPartBoundsInBox is exact for block Parts; anything else it returns
-- (MeshParts, unions, wedges, whose bounds are larger than their shape) is confirmed with GetPartsInPart.
local function clearOf(ctx: Ctx, origin: CFrame, fp: Footprint): boolean
	local height = fp.h + HEADROOM - GROUND_SKIN
	local size = Vector3.new(fp.x1 - fp.x0 + 2 * CLEAR_PAD, height, fp.z1 - fp.z0 + 2 * CLEAR_PAD)
	local cf = origin * CFrame.new((fp.x0 + fp.x1) / 2, GROUND_SKIN + height / 2, (fp.z0 + fp.z1) / 2)
	local hits = Workspace:GetPartBoundsInBox(cf, size, ctx.overlap)
	if #hits == 0 then
		return true
	end
	local refine: { Instance } = {}
	for _, p in hits do
		if p:IsA("Part") and p.Shape == Enum.PartType.Block then
			return false
		end
		table.insert(refine, p)
	end
	ctx.probe.Size = size
	ctx.probe.CFrame = cf
	ctx.refineParams.FilterDescendantsInstances = refine
	-- The probe is queryable only for this call (no yield in between, so no shot or other query can ever hit it);
	-- that avoids depending on whether GetPartsInPart honours CanQuery on the query part itself.
	ctx.probe.CanQuery = true
	local inside = Workspace:GetPartsInPart(ctx.probe, ctx.refineParams)
	ctx.probe.CanQuery = false
	return #inside == 0
end

-- Not standing in a corridor: wall-to-wall width through the prop along four axes.
local function laneOk(ctx: Ctx, origin: CFrame, fp: Footprint): boolean
	local c = origin:PointToWorldSpace(footprintCenter(fp) + Vector3.new(0, LANE_HEIGHT, 0))
	for _, axis in LANE_AXES do
		local a = origin:VectorToWorldSpace(axis) * LANE_PROBE
		local r1 = castSolid(c, a, ctx.rayParams)
		local r2 = if r1 then castSolid(c, -a, ctx.rayParams) else nil
		if r1 and r2 and (r1.Position - c).Magnitude + (r2.Position - c).Magnitude < MIN_LANE_WIDTH then
			return false
		end
	end
	return true
end

local function faceSpan(fp: Footprint, f: FaceDef): (number, number, number)
	if f.name == "+Z" then
		return fp.z1, fp.x0, fp.x1
	elseif f.name == "-Z" then
		return fp.z0, fp.x0, fp.x1
	elseif f.name == "+X" then
		return fp.x1, fp.z0, fp.z1
	end
	return fp.x0, fp.z0, fp.z1
end

local function faceLocal(f: FaceDef, plane: number, s: number, out: number, height: number): Vector3
	return f.t * s + f.axis * plane + f.n * out + Vector3.new(0, height, 0)
end

-- What is in front of one face: the smallest gap straight ahead, and whether a doorway / wall end is beside it
-- (a close wall with a much deeper probe next to it). Probes past the face ends only count when the face end can
-- see them, so a perpendicular wall in a corner doesn't read as an opening.
local function probeFace(ctx: Ctx, origin: CFrame, fp: Footprint, f: FaceDef): FaceResult
	local plane, s0, s1 = faceSpan(fp, f)
	local dir = origin:VectorToWorldSpace(f.n) * FACE_PROBE
	local samples = { s0 + 0.2, (s0 + s1) / 2, s1 - 0.2, s0 - DOOR_SPAN / 2, s0 - DOOR_SPAN, s1 + DOOR_SPAN / 2, s1 + DOOR_SPAN }
	local direct = FACE_PROBE
	local nearMin = math.huge
	local farMax = -math.huge
	for i, s in samples do
		local extended = i > 3
		local best: number? = nil
		for _, height in PROBE_HEIGHTS do
			local o = origin:PointToWorldSpace(faceLocal(f, plane, s, FACE_SKIN, height))
			local visible = true
			if extended then
				local edge = origin:PointToWorldSpace(faceLocal(f, plane, if s < s0 then s0 else s1, FACE_SKIN, height))
				visible = castSolid(edge, o - edge, ctx.rayParams) == nil
			end
			if visible then
				local r = castSolid(o, dir, ctx.rayParams)
				local d = if r then (r.Position - o).Magnitude else FACE_PROBE
				best = if best then math.min(best, d) else d
			end
		end
		if best then
			if not extended then
				direct = math.min(direct, best)
			end
			nearMin = math.min(nearMin, best)
			farMax = math.max(farMax, best)
		end
	end
	return { direct = direct, opening = nearMin < OPEN_NEAR and farMax >= nearMin + OPEN_JUMP }
end

-- Floor continues beside an open face (so a prop never plugs a narrow walk or stands at a drop players use).
local function walkOk(ctx: Ctx, origin: CFrame, fp: Footprint, f: FaceDef): boolean
	local plane, s0, s1 = faceSpan(fp, f)
	local points = {
		faceLocal(f, plane, (s0 + s1) / 2, WALK_NEAR, 0),
		faceLocal(f, plane, s0 + 0.2, PASS_WIDTH - 0.5, 0),
		faceLocal(f, plane, (s0 + s1) / 2, PASS_WIDTH - 0.5, 0),
		faceLocal(f, plane, s1 - 0.2, PASS_WIDTH - 0.5, 0),
	}
	for _, lp in points do
		local p = origin:PointToWorldSpace(lp)
		local r = castSolid(p + Vector3.new(0, SUPPORT_UP, 0), Vector3.new(0, -(SUPPORT_UP + WALK_STEP_TOL + 0.5), 0),
			ctx.groundParams)
		if r == nil or isWater(r) or r.Normal.Y < WALK_MIN_NORMAL_Y or math.abs(r.Position.Y - origin.Y) > WALK_STEP_TOL then
			return false
		end
	end
	return true
end

-- Full test of one candidate placement. Returns the final origin (floor height applied, possibly slid flush
-- against the nearest wall) or nil.
local function evaluate(ctx: Ctx, origin: CFrame, fp: Footprint, requireBack: boolean, allowSnap: boolean): CFrame?
	if not zonesOk(ctx, origin, fp) then
		return nil
	end
	local groundY = support(ctx, origin, fp)
	if groundY == nil then
		return nil
	end
	local placed = origin + Vector3.new(0, groundY - origin.Y, 0)
	if not clearOf(ctx, placed, fp) or not laneOk(ctx, placed, fp) then
		return nil
	end

	local faces: { [string]: FaceResult } = {}
	for _, f in FACES do
		faces[f.name] = probeFace(ctx, placed, fp, f)
	end

	if allowSnap then
		-- a pinch gap can be closed by sliding the group against that wall (then everything is checked again)
		local snapFace: FaceDef? = nil
		local snapGap = math.huge
		for _, f in FACES do
			local fr = faces[f.name]
			if not fr.opening and fr.direct > FLUSH_GAP and fr.direct < PASS_WIDTH and fr.direct < snapGap then
				snapFace, snapGap = f, fr.direct
			end
		end
		if snapFace then
			local shift = placed:VectorToWorldSpace(snapFace.n) * (snapGap - FLUSH_TARGET)
			return evaluate(ctx, placed + shift, fp, requireBack, false)
		end
	end

	for _, f in FACES do
		local fr = faces[f.name]
		if fr.opening or (fr.direct > FLUSH_GAP and fr.direct < PASS_WIDTH) then
			return nil
		end
	end
	if requireBack and faces["+Z"].direct > FLUSH_GAP then
		return nil
	end
	for _, f in FACES do
		if faces[f.name].direct > FLUSH_GAP and not walkOk(ctx, placed, fp, f) then
			return nil
		end
	end
	if not zonesOk(ctx, placed, fp) then
		return nil
	end
	return placed
end

-- ------------------------------------------------------------------------------------------------ search
local function pickCell(ctx: Ctx): Cell?
	-- fewest groups first, then fewest failures: round-robins over the (shuffled) cells so groups spread out
	local best: Cell? = nil
	local bestScore = math.huge
	for _, cell in ctx.cells do
		if cell.fails < CELL_FAIL_LIMIT then
			local score = cell.uses * 1000 + cell.fails
			if score < bestScore then
				best, bestScore = cell, score
			end
		end
	end
	return best
end

local function candidateOrigin(ctx: Ctx, group: Group, x: number, z: number, wallChance: number): CFrame?
	local layers = groundLayers(ctx, x, z)
	if #layers == 0 then
		return nil
	end
	local y = layers[ctx.rng:NextInteger(1, #layers)]
	local spot = Vector3.new(x, y, z)
	if group.needsWall or ctx.rng:NextNumber() < wallChance then
		local wall = nearestWall(ctx, spot)
		if wall then
			-- local +Z faces the wall and the back face sits FLUSH_TARGET off it
			local base = Vector3.new(wall.position.X, y, wall.position.Z) + wall.normal * (group.fp.z1 + FLUSH_TARGET)
			return CFrame.lookAt(base, base + wall.normal)
		elseif group.needsWall then
			return nil
		end
	end
	return CFrame.new(spot) * CFrame.Angles(0, ctx.rng:NextNumber(0, 2 * math.pi), 0)
end

local function tryPlace(ctx: Ctx, group: Group, wallChance: number): CFrame?
	local cell = pickCell(ctx)
	if cell == nil then
		return nil
	end
	local x = ctx.rng:NextNumber(cell.x0, cell.x1)
	local z = ctx.rng:NextNumber(cell.z0, cell.z1)
	local origin = candidateOrigin(ctx, group, x, z, wallChance)
	local result = if origin then evaluate(ctx, origin, group.fp, group.needsWall, true) else nil
	if result then
		cell.uses += 1
	else
		cell.fails += 1
	end
	return result
end

local function buildGroup(ctx: Ctx, group: Group, origin: CFrame)
	local models: { [number]: Model } = {}
	for i, piece in group.pieces do
		ctx.serial += 1
		local m = Environment.build(piece.kitId, origin * piece.offset, {
			parent = ctx.folder,
			name = ("%s_%02d"):format(piece.kitId, ctx.serial),
			dynamic = piece.dynamic,
		})
		if m then
			models[i] = m
		end
	end
	for _, s in group.stacks do
		local top = models[s.top]
		if top then
			local record: Stack = { top = top, bottoms = {}, homes = {}, states = {}, nudged = false }
			for _, index in s.bottoms do
				local bottom = models[index]
				if bottom then
					table.insert(record.bottoms, bottom)
					local n = #record.bottoms
					-- indexed writes keep homes / states aligned with bottoms (table.insert of a nil would not)
					record.homes[n] = bottom:GetPivot().Position
					record.states[n] = bottom:GetAttribute("State")
				end
			end
			if #record.bottoms > 0 then
				table.insert(stacks, record)
			end
		end
	end
	table.insert(ctx.placed, { center = origin:PointToWorldSpace(footprintCenter(group.fp)), radius = footprintRadius(group.fp) })
end

-- Places groups until `target` pieces stand or the phase runs out of spots. Returns (pieces placed, aborted).
local function placeGroups(ctx: Ctx, gen: number, target: number, budget: number, wallChance: number,
	makeGroup: (remaining: number) -> Group?): (number, boolean)
	for _, cell in ctx.cells do
		cell.fails = 0
	end
	local spent = 0
	local count = 0
	local failures = 0
	while count < target and spent < budget and failures < MAX_GROUP_FAILURES do
		local group = makeGroup(target - count)
		if group == nil then
			break
		end
		local origin: CFrame? = nil
		for _ = 1, ATTEMPTS_PER_GROUP do
			if spent >= budget then
				break
			end
			spent += 1
			ctx.attempts += 1
			if os.clock() - ctx.sliceStart > SLICE_SECONDS then
				task.wait()
				ctx.sliceStart = os.clock()
			end
			-- checked every attempt (not only after a yield): a clear() that ran while we were suspended must
			-- stop this search before it builds into the destroyed folder or adds stale stacks
			if gen ~= generation then
				return count, true
			end
			origin = tryPlace(ctx, group, wallChance)
			if origin or pickCell(ctx) == nil then
				break
			end
		end
		if origin then
			buildGroup(ctx, group, origin)
			count += #group.pieces
			failures = 0
		else
			failures += 1
			if pickCell(ctx) == nil then
				break
			end
		end
	end
	return count, false
end

-- ------------------------------------------------------------------------------------------------ context
local function seedFor(index: number, id: string): number
	local h = 0
	for i = 1, #id do
		h = (h * 31 + string.byte(id, i)) % 2147483647
	end
	return (h + index * 7919) % 2147483647
end

local function copyParams(base: RaycastParams, extra: { Instance }, ignoreWater: boolean): RaycastParams
	local p = RaycastParams.new()
	p.FilterType = Enum.RaycastFilterType.Exclude
	local list = table.clone(base.FilterDescendantsInstances)
	for _, e in extra do
		table.insert(list, e)
	end
	p.FilterDescendantsInstances = list
	p.IgnoreWater = ignoreWater
	p.RespectCanCollide = true -- props stand on / against what players collide with, not decals or trigger volumes
	return p
end

local function buildContext(arena: ArenaSystem.Arena, rng: Random, folder: Folder): Ctx?
	local isFloodline = arena.model == MapSystem.refs.model

	-- spawns (and the floor band they define)
	local spawns: { SpawnInfo } = {}
	local spawnRoot = arena.model:FindFirstChild("Spawns", true) or arena.model
	local spawnLo: Vector3? = nil
	local spawnHi: Vector3? = nil
	for _, d in spawnRoot:GetDescendants() do
		if d:IsA("SpawnLocation") then
			local top = d.Position + Vector3.new(0, d.Size.Y / 2, 0)
			table.insert(spawns, { pos = top, half = math.max(d.Size.X, d.Size.Z) / 2 })
			spawnLo = if spawnLo then spawnLo:Min(top) else top
			spawnHi = if spawnHi then spawnHi:Max(top) else top
		end
	end

	-- map footprint
	local lo: Vector3
	local hi: Vector3
	local keepOut: { Rect } = {}
	local groundExclude: { Instance } = {}
	local groundRoot: Instance
	if isFloodline then
		local refs = MapSystem.refs
		lo = Layout.BoundsMin
		hi = Vector3.new(Layout.BoundsMax.X, Layout.BoundsMax.Y, Layout.PlatformMaxZ) -- the track bed is out of bounds
		groundRoot = refs.gameplay
		-- the retracting deck and the landing players drop onto under it
		table.insert(keepOut, rectAround(Vector3.new(-Layout.CanalHalfWidth, 0, -Layout.LandingHalfZ),
			Vector3.new(Layout.CanalHalfWidth, 0, Layout.LandingHalfZ), KEEP_OUT_MARGIN))
		for _, root in { refs.dynamic, refs.switches, refs.objective } do
			for _, child in root:GetChildren() do
				local a, b = partsBox(child)
				if a and b then
					table.insert(keepOut, rectAround(a, b, KEEP_OUT_MARGIN))
				end
			end
		end
	else
		local cf, size = arena.model:GetBoundingBox()
		lo, hi = aabb(cf, size)
		groundRoot = arena.model
		local boundsFolder = arena.model:FindFirstChild("Bounds", true)
		if boundsFolder then
			table.insert(groundExclude, boundsFolder)
			local a, b = partsBox(boundsFolder)
			if a and b then
				lo = Vector3.new(math.max(lo.X, a.X), lo.Y, math.max(lo.Z, a.Z))
				hi = Vector3.new(math.min(hi.X, b.X), hi.Y, math.min(hi.Z, b.Z))
			end
		end
		-- [Encounters] Keep props out of encounter arenas (Monastery greenhouse / rooftop courtyard), so
		-- nothing spawns on Bellvine's sweep circle, its root cage or the dragon's landing pad.
		local encounters = arena.model:FindFirstChild("Encounters")
		if encounters then
			local keepNames: { [string]: boolean } = { GreenhouseZone = true, CourtyardZone = true, LandingPad = true }
			for _, d in encounters:GetDescendants() do
				if d:IsA("BasePart") and keepNames[d.Name] then
					local a, b = aabb(d.CFrame, d.Size)
					table.insert(keepOut, rectAround(a, b, 3))
				end
			end
		end
		if spawnLo and spawnHi then
			lo = Vector3.new(math.max(lo.X, spawnLo.X - ARENA_SPAWN_PAD), lo.Y, math.max(lo.Z, spawnLo.Z - ARENA_SPAWN_PAD))
			hi = Vector3.new(math.min(hi.X, spawnHi.X + ARENA_SPAWN_PAD), hi.Y, math.min(hi.Z, spawnHi.Z + ARENA_SPAWN_PAD))
		end
	end
	if spawnRoot ~= arena.model then
		table.insert(groundExclude, spawnRoot)
	end
	if hi.X - lo.X <= 2 * EDGE_MARGIN or hi.Z - lo.Z <= 2 * EDGE_MARGIN then
		warn("[Blackline] props: arena " .. arena.id .. " has no usable footprint")
		return nil
	end

	local minGroundY, maxGroundY = lo.Y, hi.Y
	if spawnLo and spawnHi then
		minGroundY, maxGroundY = spawnLo.Y - BAND_BELOW, spawnHi.Y + BAND_ABOVE
	end
	if isFloodline then
		minGroundY = math.max(minGroundY, FLOODLINE_MIN_GROUND_Y)
	end

	local protected: { BasePart } = {}
	for _, v in CollectionService:GetTagged(EnvConfig.Tags.Protected) do
		if v:IsA("BasePart") and v:IsDescendantOf(Workspace) then
			table.insert(protected, v)
		end
	end

	-- query params: the shared geometry filter (no characters, bots, cosmetics, runtime objects), minus live gadgets
	local extra: { Instance } = {}
	local gadgets = Workspace:FindFirstChild("BlacklineGadgets")
	if gadgets then
		table.insert(extra, gadgets)
	end
	local base = MapSystem.geometryParams()
	local rayParams = copyParams(base, extra, true)
	local groundParams = copyParams(base, extra, false) -- water stops a floor column
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	local overlapList = table.clone(rayParams.FilterDescendantsInstances)
	table.insert(overlapList, Workspace.Terrain) -- terrain floors are judged by the support rays, not the box
	overlap.FilterDescendantsInstances = overlapList
	overlap.RespectCanCollide = true
	local refineParams = OverlapParams.new()
	refineParams.FilterType = Enum.RaycastFilterType.Include
	refineParams.RespectCanCollide = true

	local probe = Instance.new("Part")
	probe.Name = "PlacementProbe"
	probe.Anchored = true
	probe.CanCollide = false
	probe.CanQuery = false
	probe.CanTouch = false
	probe.Transparency = 1
	probe.CastShadow = false
	probe.Parent = folder

	-- grid cells over the inner footprint, shuffled by the match seed
	local cells: { Cell } = {}
	local ix0, ix1 = lo.X + EDGE_MARGIN, hi.X - EDGE_MARGIN
	local iz0, iz1 = lo.Z + EDGE_MARGIN, hi.Z - EDGE_MARGIN
	local nx = math.clamp(math.floor((ix1 - ix0) / CELL_SIZE + 0.5), 1, MAX_CELLS_AXIS)
	local nz = math.clamp(math.floor((iz1 - iz0) / CELL_SIZE + 0.5), 1, MAX_CELLS_AXIS)
	for i = 0, nx - 1 do
		for j = 0, nz - 1 do
			table.insert(cells, {
				x0 = ix0 + (ix1 - ix0) * i / nx,
				x1 = ix0 + (ix1 - ix0) * (i + 1) / nx,
				z0 = iz0 + (iz1 - iz0) * j / nz,
				z1 = iz0 + (iz1 - iz0) * (j + 1) / nz,
				uses = 0,
				fails = 0,
			})
		end
	end
	for i = #cells, 2, -1 do
		local j = rng:NextInteger(1, i)
		cells[i], cells[j] = cells[j], cells[i]
	end

	return {
		arena = arena,
		rng = rng,
		folder = folder,
		probe = probe,
		rayParams = rayParams,
		groundParams = groundParams,
		overlap = overlap,
		refineParams = refineParams,
		groundRoot = groundRoot,
		groundExclude = groundExclude,
		allowTerrain = not isFloodline,
		minGroundY = minGroundY,
		maxGroundY = maxGroundY,
		rayTopY = math.min(hi.Y, maxGroundY) + 1,
		rayBottomY = minGroundY - 1,
		bounds = { x0 = lo.X, x1 = hi.X, z0 = lo.Z, z1 = hi.Z },
		spawns = spawns,
		protected = protected,
		keepOut = keepOut,
		placed = {},
		cells = cells,
		attempts = 0,
		serial = 0,
		sliceStart = os.clock(),
	}
end

-- ------------------------------------------------------------------------------------------------ public
function PropSystem.clear()
	generation += 1
	table.clear(stacks)
	local folder = currentFolder
	currentFolder = nil
	if folder then
		folder:Destroy()
	end
	-- a folder left by an earlier server script run (Studio) or a populate that was cut short
	local stray = Workspace:FindFirstChild(FOLDER_NAME)
	while stray do
		stray:Destroy()
		stray = Workspace:FindFirstChild(FOLDER_NAME)
	end
end

function PropSystem.populate(arena: ArenaSystem.Arena)
	PropSystem.clear()
	local gen = generation
	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	folder.Parent = Workspace
	currentFolder = folder

	local rawIndex = State.get("MatchIndex")
	local matchIndex = if type(rawIndex) == "number" then rawIndex else 0
	local seed = seedFor(matchIndex, arena.id)
	local rng = Random.new(seed)
	-- roll both counts first so the furniture search can't shift the crate count
	local furnitureTarget = rng:NextInteger(FURNITURE_MIN, FURNITURE_MAX)
	local crateTarget = rng:NextInteger(CRATES_MIN, CRATES_MAX)

	local ctx = buildContext(arena, rng, folder)
	if ctx == nil then
		return
	end
	local c: Ctx = ctx
	local furniture, aborted = placeGroups(c, gen, furnitureTarget, FURNITURE_ATTEMPTS, 1, function(remaining)
		return furnitureGroup(rng, remaining)
	end)
	if aborted then
		return
	end
	local crates, abortedCrates = placeGroups(c, gen, crateTarget, CRATE_ATTEMPTS, CRATE_WALL_CHANCE, function(remaining)
		return crateGroup(rng, remaining)
	end)
	if abortedCrates then
		return
	end
	c.probe:Destroy()
	print(("[Blackline] props on %s: %d/%d crates, %d/%d furniture (match %d, seed %d, %d tries)"):format(
		arena.id, crates, crateTarget, furniture, furnitureTarget, matchIndex, seed, c.attempts))
end

function PropSystem.init()
	-- nothing to prepare: kit data loads lazily and every match builds its own folder
end

function PropSystem.start()
	-- after a reset every prop is home again, so stacks can fall again
	Environment.Reset:Connect(function()
		for _, s in stacks do
			s.nudged = false
		end
	end)
	-- A stacked crate rests anchored, so it would hang in the air when the crate under it breaks, is pushed or is
	-- removed. Wake it then (a 1-damage hit through the normal environment path) and let physics drop it.
	task.spawn(function()
		while true do
			task.wait(STACK_CHECK_SECONDS)
			for _, s in stacks do
				if not s.nudged and s.top.Parent ~= nil then
					local fell = false
					for i, bottom in s.bottoms do
						if bottom.Parent == nil or bottom:GetAttribute("State") ~= s.states[i]
							or (bottom:GetPivot().Position - s.homes[i]).Magnitude > STACK_MOVE_TOL then
							fell = true
							break
						end
					end
					local root = s.top.PrimaryPart
					if fell and root then
						s.nudged = true
						Environment.applyDamage(root, NUDGE_DAMAGE, root.Position, Vector3.yAxis, nil)
					end
				end
			end
		end
	end)
end

return PropSystem
