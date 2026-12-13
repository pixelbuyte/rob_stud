--!strict
-- [Creator] Building cuts (docs/blackline/CREATOR_MODE.md 3.6.4; owner decision D9). Loaded by
-- CreatorSystem as a handler (Slash, Restore, the BuildingSlash toggle) and required by Domain for
-- the cut API. It never requires CreatorSystem; it gets the CreatorContext in init().
--
-- Module API (server only):
--   BuildingCut.eligible(part) -> boolean        a plain map Block Part that may be cut
--   BuildingCut.cutPart(part, planePoint, planeNormal, by?) -> boolean
--   BuildingCut.cutAlong(by, origin, direction, length, maxCuts) -> number    the Building Slash blade
--   BuildingCut.cutInSphere(by, centre, radius, maxCuts) -> number            the domain's random cuts
--   BuildingCut.restoreAll() -> number            every original back; every piece and debris gone
--   BuildingCut.tryRestore(force?) -> (number, deferred)   Public: waits (nothing changes) while a
--                                                 non-creator human stands inside a cut volume;
--                                                 Restore retries it, resetWorld restores anyway
--   BuildingCut.pushLoose(centre, radius, speed) -> number   shove loose cut debris (Burst; cuts nothing)
--
-- What a cut does (PlaneSplit does the geometry):
--   * Only eligible parts: ClassName "Part" with Shape Block, inside the active arena, anchored,
--     collidable, visible, untagged (no ancestor tags either), none of Cut.ExcludeAttributes or
--     Cut.ExcludeNamePatterns on it or an ancestor, outside every EnvProtected volume, no joints or
--     welds, no part children, not a Model's PrimaryPart, within the Cut size limits, and not under
--     the runtime / cosmetic / dynamic / switches / objective folders, bots, dummies or a character.
--   * The cut plane is snapped to the part's closest local axis, so the split is exact: two boxes that
--     keep the CFrame rotation, colour and material and fill exactly the original volume.
--   * When the snapped axis is the part's vertical one, the piece above the cut is unanchored and
--     server-owned; if the true blade plane was tilted more than Cut.SlideTiltDegrees, it also gets a
--     push down the slope ("a side cut slides off, a straight cut drops"). A cut across a horizontal
--     axis has no piece above, so both pieces stay and the support check decides.
--   * Support: bounded BFS (Cut.SupportSearchParts) over anchored cuttable parts and cut pieces that
--     touch; a set is held up when it reaches a non-cuttable anchored collidable part (map structure),
--     a part resting on the arena floor, or the search cap. A set with no support falls too.
--   * Every original is cloned into ServerStorage.<Cut.SnapshotFolder> before it changes, and
--     restoreAll() puts every clone back (Restore action and every MatchSystem.WorldReset).
--   * Loose pieces live in ctx.runFolder(Cut.DebrisFolder) (never shot-queried, never cut again),
--     at most Cut.MaxDebris (oldest destroyed first), each for Cut.DebrisLifetimeSeconds.
--   * At most Cut.MaxCutsPerSecond cuts server-wide and Cut.MaxSnapshots originals.
--
-- The Building Slash blade: the plane contains the look direction and the horizontal axis across it
-- (a horizontal sweep turned with the look pitch). Looking level cuts level; looking up or down tilts
-- the cut, so the top piece slides back down the slope. The lane is Slash.WidthStuds wide and stops
-- at the first piece of structure that cannot be cut.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local PlaneSplit = require(Shared.Util.PlaneSplit)
local Validate = require(Shared.Util.Validate)
local EnvConfig = require(Shared.Environment.EnvConfig)
local ArenaSystem = require(script.Parent.Parent.Systems.ArenaSystem)

-- The CreatorContext built by CreatorSystem (section 3.3). Kept as `any` so this handler never needs
-- CreatorSystem's types.
type Ctx = any

local BuildingCut = {}

local CUT = CreatorConfig.Cut
local SLASH = CreatorConfig.Slash
local REMOTE = CreatorConfig.Remote

local PIECE_ATTRIBUTE = "CreatorCutPiece"
local SOURCE_SLASH = "creator_slash"

-- Geometry and search bounds (not gameplay tuning; the tuning is CreatorConfig.Cut / Slash).
local MAX_TRANSPARENCY = 0.95 -- contract: only parts with Transparency below this are cut
local VERTICAL_AXIS_MIN = math.sqrt(0.5) -- a snapped axis this close to world Y has a piece "above"
local SCAN_MAX_PARTS = 256 -- parts one lane / sphere query may return
local LANE_PROBES = 12 -- raycasts that walk the blade lane through cuttable parts
local SUPPORT_QUERY_FACTOR = 3 -- one support check runs at most this many full searches of neighbours
local DOMAIN_TILT_MAX = math.rad(35) -- domain cuts: random tilt of the cut plane from level
local DOMAIN_CUT_BAND = 0.3 -- domain cuts land within this share of the part's height around its centre
local EVICT_CLEARANCE = 1.6 -- studs a restored part pushes a character clear of its face
local RESTORE_RETRY_SECONDS = 2 -- Public: a deferred Restore tries again this often
local RESTORE_RETRIES = 15 -- ... this many times; then the next world reset restores it
-- Arena folders that are never cut, whatever the arena (MapSystem.refs only describes Floodline).
local ARENA_SKIP_FOLDERS = { "Cosmetic", "Dynamic", "Switches", "Objective", "Spawns" }

local ZERO = Vector3.new(0, 0, 0)

type Snapshot = { clone: BasePart, parent: Instance }
type Loose = { part: BasePart, at: number }
type Scan = {
	root: Model,
	excluded: { Instance },
	protected: { { lo: Vector3, hi: Vector3 } },
	ancestorOk: { [Instance]: boolean },
	eligible: { [Instance]: boolean },
}

local ctx: Ctx = nil
local snapshots: { Snapshot } = {}
local pieces: { [BasePart]: boolean } = {} -- anchored cut pieces still standing in the map
local loose: { Loose } = {} -- unanchored pieces and fallen originals, oldest first
local cutTimes: { number } = {} -- os.clock() of recent cuts (server-wide rate cap)
local snapshotFolder: Folder? = nil
local floorRoot: Model? = nil
local floorY = -math.huge

----------------------------------------------------------------------------------------------------
-- Helpers

local function aabb(cf: CFrame, size: Vector3): (Vector3, Vector3)
	local h = size / 2
	local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
	local ext = Vector3.new(
		math.abs(r.X) * h.X + math.abs(u.X) * h.Y + math.abs(l.X) * h.Z,
		math.abs(r.Y) * h.X + math.abs(u.Y) * h.Y + math.abs(l.Y) * h.Z,
		math.abs(r.Z) * h.X + math.abs(u.Z) * h.Y + math.abs(l.Z) * h.Z
	)
	return cf.Position - ext, cf.Position + ext
end

local function getSnapshotFolder(): Folder
	local existing = snapshotFolder
	if existing and existing.Parent == ServerStorage then
		return existing
	end
	local found = ServerStorage:FindFirstChild(CUT.SnapshotFolder)
	local folder: Folder
	if found and found:IsA("Folder") then
		folder = found
	else
		folder = Instance.new("Folder")
		folder.Name = CUT.SnapshotFolder
		folder.Parent = ServerStorage
	end
	snapshotFolder = folder
	return folder
end

local function debrisFolder(): Folder?
	if ctx == nil then
		return nil
	end
	local ok, folder = pcall(ctx.runFolder, CUT.DebrisFolder)
	if ok and typeof(folder) == "Instance" and folder:IsA("Folder") then
		return folder
	end
	return nil
end

local function activeRoot(): Model?
	local arena = ArenaSystem.active() :: ArenaSystem.Arena?
	local model = if arena then arena.model else nil
	if model and model:IsDescendantOf(workspace) then
		return model
	end
	return nil
end

local function arenaFloor(root: Model): number
	if floorRoot ~= root then
		local cf, size = root:GetBoundingBox()
		local lo = aabb(cf, size)
		floorRoot = root
		floorY = lo.Y
	end
	return floorY
end

-- Everything one cut operation needs to judge parts, with memo tables so a lane or sphere query
-- walks each ancestor once.
local function newScan(): Scan?
	if ctx == nil then
		return nil
	end
	local root = activeRoot()
	if root == nil then
		return nil
	end
	local map = ctx.Map
	local excluded: { Instance } = {}
	for _, inst in { map.runtime, map.bots, map.dummies } do
		if typeof(inst) == "Instance" then
			table.insert(excluded, inst)
		end
	end
	local refs = map.refs
	if refs then
		for _, inst in { refs.cosmetic, refs.dynamic, refs.switches, refs.objective } do
			if typeof(inst) == "Instance" then
				table.insert(excluded, inst)
			end
		end
	end
	for _, name in ARENA_SKIP_FOLDERS do
		local child = root:FindFirstChild(name)
		if child then
			table.insert(excluded, child)
		end
	end
	local protected = {}
	for _, v in CollectionService:GetTagged(EnvConfig.Tags.Protected) do
		if v:IsA("BasePart") and v:IsDescendantOf(workspace) then
			local lo, hi = aabb(v.CFrame, v.Size)
			table.insert(protected, { lo = lo, hi = hi })
		end
	end
	return { root = root, excluded = excluded, protected = protected, ancestorOk = {}, eligible = {} }
end

local function underExcluded(inst: Instance, scan: Scan): boolean
	for _, ex in scan.excluded do
		if inst:IsDescendantOf(ex) then
			return true
		end
	end
	return false
end

-- Tags, excluded attributes, excluded name words and characters, for the part or one ancestor.
local function instancePasses(inst: Instance): boolean
	if #inst:GetTags() > 0 then
		return false
	end
	for _, name in CUT.ExcludeAttributes do
		if inst:GetAttribute(name) ~= nil then
			return false
		end
	end
	local lower = string.lower(inst.Name)
	for _, word in CUT.ExcludeNamePatterns do
		if string.find(lower, word, 1, true) then
			return false
		end
	end
	if inst:IsA("Model") and inst:FindFirstChildOfClass("Humanoid") then
		return false
	end
	return true
end

local function sizeFits(size: Vector3): boolean
	local lo, hi = CUT.MinPartAxis, CUT.MaxPartAxis
	return size.X >= lo and size.Y >= lo and size.Z >= lo
		and size.X <= hi and size.Y <= hi and size.Z <= hi
		and PlaneSplit.volume(size) <= CUT.MaxPartVolume
end

local function computeEligible(inst: Instance, scan: Scan): boolean
	if inst.ClassName ~= "Part" then
		return false
	end
	local part = inst :: Part
	if part.Shape ~= Enum.PartType.Block then
		return false
	end
	if not part.Anchored or not part.CanCollide or part.Transparency >= MAX_TRANSPARENCY then
		return false
	end
	if not sizeFits(part.Size) then
		return false
	end
	if not part:IsDescendantOf(scan.root) or underExcluded(part, scan) then
		return false
	end
	if not instancePasses(part) then
		return false
	end
	local ancestor = part.Parent
	while ancestor and ancestor ~= scan.root do
		local passes = scan.ancestorOk[ancestor]
		if passes == nil then
			passes = instancePasses(ancestor)
			scan.ancestorOk[ancestor] = passes
		end
		if not passes then
			return false
		end
		ancestor = ancestor.Parent
	end
	if ancestor ~= scan.root then
		return false
	end
	local parent = part.Parent
	if parent == nil or parent:IsA("BasePart") then
		return false
	end
	if parent:IsA("Model") and (parent :: Model).PrimaryPart == part then
		return false
	end
	if part:FindFirstChildWhichIsA("BasePart") or part:FindFirstChildWhichIsA("JointInstance")
		or part:FindFirstChildWhichIsA("WeldConstraint") or #part:GetJoints() > 0 then
		return false
	end
	local lo, hi = aabb(part.CFrame, part.Size)
	for _, box in scan.protected do
		if lo.X < box.hi.X and hi.X > box.lo.X and lo.Y < box.hi.Y and hi.Y > box.lo.Y and lo.Z < box.hi.Z and hi.Z > box.lo.Z then
			return false
		end
	end
	return true
end

local function eligibleWith(inst: Instance, scan: Scan): boolean
	local cached = scan.eligible[inst]
	if cached ~= nil then
		return cached
	end
	local result = computeEligible(inst, scan)
	scan.eligible[inst] = result
	return result
end

local function includeParams(scan: Scan, withTerrain: boolean): OverlapParams
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	local list: { Instance } = { scan.root }
	if withTerrain then
		table.insert(list, workspace.Terrain)
	end
	params.FilterDescendantsInstances = list
	params.MaxParts = SCAN_MAX_PARTS
	return params
end

-- Server-wide cut rate: true while fewer than Cut.MaxCutsPerSecond cuts happened in the last second.
local function cutBudgetLeft(): boolean
	local now = os.clock()
	while #cutTimes > 0 and now - cutTimes[1] > 1 do
		table.remove(cutTimes, 1)
	end
	return #cutTimes < CUT.MaxCutsPerSecond
end

local function snapshot(part: BasePart): boolean
	if #snapshots >= CUT.MaxSnapshots then
		return false
	end
	local parent = part.Parent
	if parent == nil then
		return false
	end
	local archivable = part.Archivable
	part.Archivable = true
	local ok, copy = pcall(function(): Instance?
		return part:Clone()
	end)
	part.Archivable = archivable
	if not ok or copy == nil or not copy:IsA("BasePart") then
		return false
	end
	local clone = copy :: BasePart
	clone.Archivable = archivable
	clone.Parent = getSnapshotFolder()
	table.insert(snapshots, { clone = clone, parent = parent })
	return true
end

local function destroyLooseEntry(entry: Loose)
	local index = table.find(loose, entry)
	if index then
		table.remove(loose, index)
	end
	if entry.part.Parent ~= nil then
		entry.part:Destroy()
	end
end

-- An unanchored piece or fallen original: out of the map geometry, server-owned, capped, timed.
local function loosen(part: BasePart, velocity: Vector3?)
	local folder = debrisFolder()
	pieces[part] = nil
	if folder == nil then
		part:Destroy()
		return
	end
	part:SetAttribute(PIECE_ATTRIBUTE, true)
	part.CanTouch = false
	part.Parent = folder
	part.Anchored = false
	pcall(function()
		part:SetNetworkOwner(nil)
	end)
	if velocity and velocity.Magnitude > 0 then
		part.AssemblyLinearVelocity += velocity
	end
	local entry: Loose = { part = part, at = os.clock() }
	table.insert(loose, entry)
	while #loose > CUT.MaxDebris do
		destroyLooseEntry(loose[1])
	end
	task.delay(CUT.DebrisLifetimeSeconds, function()
		if table.find(loose, entry) then
			destroyLooseEntry(entry)
		end
	end)
end

local function makePiece(original: Part, box: PlaneSplit.Box, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = original.Name
	p.Anchored = true
	p.Shape = Enum.PartType.Block
	p.Size = box.size
	p.CFrame = box.cframe
	p.Color = original.Color
	p.Material = original.Material
	p.MaterialVariant = original.MaterialVariant
	p.Reflectance = original.Reflectance
	p.Transparency = original.Transparency
	p.CastShadow = original.CastShadow
	p.CollisionGroup = original.CollisionGroup
	p.CanCollide = original.CanCollide
	p.CanQuery = original.CanQuery
	p.CanTouch = original.CanTouch
	p.TopSurface = original.TopSurface
	p.BottomSurface = original.BottomSurface
	p.LeftSurface = original.LeftSurface
	p.RightSurface = original.RightSurface
	p.FrontSurface = original.FrontSurface
	p.BackSurface = original.BackSurface
	for name, value in original:GetAttributes() do
		p:SetAttribute(name, value)
	end
	-- Tiling textures still read right on a smaller box (decals would stretch, so they stay behind).
	for _, child in original:GetChildren() do
		if child:IsA("Texture") then
			local copy = child:Clone() -- nil when the texture is not Archivable
			if copy then
				copy.Parent = p
			end
		end
	end
	p:SetAttribute(PIECE_ATTRIBUTE, true)
	p.Parent = parent
	return p
end

----------------------------------------------------------------------------------------------------
-- Support

local function grounded(part: BasePart, scan: Scan): boolean
	local lo = aabb(part.CFrame, part.Size)
	return lo.Y <= arenaFloor(scan.root) + CUT.SupportPadding
end

-- Parts a support search walks through: anchored cut pieces and anchored cuttable parts.
local function traversable(part: BasePart, scan: Scan): boolean
	if not part.Anchored then
		return false
	end
	if pieces[part] then
		return true
	end
	return eligibleWith(part, scan)
end

-- Map structure that holds things up: anchored, collidable, not cosmetic, not cuttable.
local function structural(part: BasePart, scan: Scan): boolean
	return part.Anchored and part.CanCollide and not underExcluded(part, scan)
end

type SupportBudget = { queries: number, limit: number }

-- One connected set from `start`. Marks it supported (true) or drops it (false) in `resolved`.
local function evaluate(start: BasePart, scan: Scan, params: OverlapParams, resolved: { [BasePart]: boolean }, budget: SupportBudget)
	local padding = Vector3.one * (CUT.SupportPadding * 2)
	local visited: { BasePart } = { start }
	local seen: { [BasePart]: boolean } = { [start] = true }
	local head = 1
	local supported, capped = false, false
	while head <= #visited do
		local p = visited[head]
		head += 1
		if grounded(p, scan) then
			supported = true
			break
		end
		if budget.queries >= budget.limit then
			capped = true
			break
		end
		budget.queries += 1
		for _, n in workspace:GetPartBoundsInBox(p.CFrame, p.Size + padding, params) do
			if n == p or seen[n] then
				continue
			end
			if n:IsA("Terrain") then
				supported = true
				break
			end
			if not n.Anchored then
				continue
			end
			local known = resolved[n]
			if known == true then
				supported = true
				break
			elseif known == false then
				continue
			end
			if traversable(n, scan) then
				if #visited >= CUT.SupportSearchParts then
					capped = true
					break
				end
				seen[n] = true
				table.insert(visited, n)
			elseif structural(n, scan) then
				supported = true
				break
			end
		end
		if supported or capped then
			break
		end
	end
	if supported or capped then
		for _, v in visited do
			resolved[v] = true
		end
		return
	end
	-- No path to support: the whole set falls. Originals need a snapshot first (restore).
	local originals = 0
	for _, v in visited do
		if not pieces[v] then
			originals += 1
		end
	end
	if #snapshots + originals > CUT.MaxSnapshots then
		for _, v in visited do
			resolved[v] = true -- out of snapshot room: leave it standing rather than lose it
		end
		return
	end
	for _, v in visited do
		resolved[v] = false
		if pieces[v] or snapshot(v) then
			loosen(v, nil)
		end
	end
end

-- After a cut: re-check the standing pieces and every anchored cuttable neighbour of the old part.
local function supportCheck(scan: Scan, starts: { BasePart }, regionCF: CFrame, regionSize: Vector3)
	local params = includeParams(scan, true)
	local padding = Vector3.one * (CUT.SupportPadding * 2)
	local list = table.clone(starts)
	for _, n in workspace:GetPartBoundsInBox(regionCF, regionSize + padding, params) do
		if n.Anchored and not table.find(list, n) and traversable(n, scan) then
			table.insert(list, n)
		end
	end
	local resolved: { [BasePart]: boolean } = {}
	local budget: SupportBudget = { queries = 0, limit = CUT.SupportSearchParts * SUPPORT_QUERY_FACTOR }
	for _, s in list do
		if s.Parent ~= nil and s.Anchored and resolved[s] == nil then
			evaluate(s, scan, params, resolved, budget)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Cutting

-- Splits an eligible part. Returns true when it was cut.
local function cutEligible(part: Part, planePoint: Vector3, planeNormal: Vector3, scan: Scan): boolean
	-- A part a support check dropped earlier in this operation is still memoised as eligible.
	if not part.Anchored or pieces[part] or not part:IsDescendantOf(scan.root) then
		return false
	end
	if not cutBudgetLeft() or #snapshots >= CUT.MaxSnapshots then
		return false
	end
	local split = PlaneSplit.split(part.CFrame, part.Size, planePoint, planeNormal, CUT.MinPieceThickness)
	if split == nil then
		return false
	end
	local parent = part.Parent
	if parent == nil or not snapshot(part) then
		return false
	end
	table.insert(cutTimes, os.clock())
	local cf, size, color = part.CFrame, part.Size, part.Color
	local pieceA = makePiece(part, split.a, parent)
	local pieceB = makePiece(part, split.b, parent)
	scan.eligible[part] = false
	part:Destroy()
	pieces[pieceA] = true
	pieces[pieceB] = true

	local standing: { BasePart } = { pieceA, pieceB }
	if math.abs(split.worldNormal.Y) >= VERTICAL_AXIS_MIN then
		local upperIsA = PlaneSplit.upperIndex(split) == "a"
		local upper = if upperIsA then pieceA else pieceB
		standing = { if upperIsA then pieceB else pieceA }
		local push = ZERO
		if PlaneSplit.tilt(planeNormal, split.worldNormal) > math.rad(CUT.SlideTiltDegrees) then
			push = PlaneSplit.slideDirection(planeNormal, split.worldNormal) * CUT.SlideImpulse
		end
		loosen(upper, push)
	end

	local faceCF, faceSize = PlaneSplit.faceCFrame(split)
	ctx.fx("Cut", faceCF, faceSize, color)
	supportCheck(scan, standing, cf, size)
	return true
end

-- The Building Slash plane: contains `direction` and the horizontal axis across it.
local function bladeNormal(direction: Vector3): Vector3
	local right = direction:Cross(Vector3.yAxis)
	if right.Magnitude < 1e-3 then
		right = Vector3.xAxis -- looking straight up or down
	end
	local normal = right.Unit:Cross(direction)
	if normal.Magnitude < 1e-6 then
		return Vector3.yAxis
	end
	return normal.Unit
end

-- How far the blade travels: it passes through cuttable parts and stops at structure.
local function laneLength(origin: Vector3, direction: Vector3, range: number, scan: Scan): number
	local params: RaycastParams = ctx.Map.geometryParams()
	local ignore = params.FilterDescendantsInstances
	for _ = 1, LANE_PROBES do
		local hit = workspace:Raycast(origin, direction * range, params)
		if hit == nil then
			return range
		end
		local inst = hit.Instance
		local passThrough = eligibleWith(inst, scan)
			or (inst:IsA("BasePart") and pieces[inst :: BasePart] == true)
			or (inst:IsA("BasePart") and (not inst.CanCollide or inst.Transparency >= MAX_TRANSPARENCY))
		if not passThrough then
			return math.clamp((hit.Position - origin):Dot(direction), 0, range)
		end
		table.insert(ignore, inst)
		params.FilterDescendantsInstances = ignore
	end
	return range
end

local function laneFrame(origin: Vector3, direction: Vector3, length: number): CFrame
	local centre = origin + direction * (length / 2)
	local up = if math.abs(direction.Y) > 0.99 then Vector3.zAxis else Vector3.yAxis
	return CFrame.lookAt(centre, centre + direction, up)
end

local function validDirection(direction: any): Vector3?
	if not Validate.finiteVector3(direction) then
		return nil
	end
	local d = direction :: Vector3
	if d.Magnitude < 1e-3 then
		return nil
	end
	return d.Unit
end

-- Cuts up to `maxCuts` parts along the lane. Returns (cuts, lane length used, blade normal).
local function cutLane(origin: Vector3, direction: Vector3, length: number, maxCuts: number, scan: Scan): (number, number, Vector3)
	local normal = bladeNormal(direction)
	local laneLen = laneLength(origin, direction, length, scan)
	if laneLen <= 0 or maxCuts <= 0 then
		return 0, laneLen, normal
	end
	local width = SLASH.WidthStuds
	local candidates: { { part: Part, along: number } } = {}
	for _, p in workspace:GetPartBoundsInBox(laneFrame(origin, direction, laneLen), Vector3.new(width, width, laneLen), includeParams(scan, false)) do
		if eligibleWith(p, scan) then
			table.insert(candidates, { part = p :: Part, along = (p.Position - origin):Dot(direction) })
		end
	end
	table.sort(candidates, function(x, y)
		return x.along < y.along
	end)
	local cuts = 0
	for _, c in candidates do
		if cuts >= maxCuts then
			break
		end
		if c.part.Parent ~= nil and cutEligible(c.part, origin, normal, scan) then
			cuts += 1
		end
	end
	return cuts, laneLen, normal
end

----------------------------------------------------------------------------------------------------
-- Public cut API

function BuildingCut.eligible(part: Instance): boolean
	if typeof(part) ~= "Instance" then
		return false
	end
	local scan = newScan()
	return scan ~= nil and eligibleWith(part, scan)
end

function BuildingCut.cutPart(part: BasePart, planePoint: Vector3, planeNormal: Vector3, _by: Player?): boolean
	if typeof(part) ~= "Instance" or not Validate.finiteVector3(planePoint) or not Validate.finiteVector3(planeNormal) then
		return false
	end
	local scan = newScan()
	if scan == nil or not eligibleWith(part, scan) then
		return false
	end
	return cutEligible(part :: Part, planePoint, planeNormal, scan)
end

function BuildingCut.cutAlong(_by: Player, origin: Vector3, direction: Vector3, length: number, maxCuts: number): number
	local dir = validDirection(direction)
	if dir == nil or not Validate.finiteVector3(origin) or not Validate.finiteNumber(length) or not Validate.finiteNumber(maxCuts) then
		return 0
	end
	local scan = newScan()
	if scan == nil then
		return 0
	end
	local cuts = cutLane(origin, dir, math.clamp(length, 0, SLASH.RangeStuds), math.floor(maxCuts), scan)
	return cuts
end

function BuildingCut.cutInSphere(_by: Player, centre: Vector3, radius: number, maxCuts: number): number
	if not Validate.finiteVector3(centre) or not Validate.finiteNumber(radius) or radius <= 0
		or not Validate.finiteNumber(maxCuts) or maxCuts < 1 then
		return 0
	end
	local scan = newScan()
	if scan == nil then
		return 0
	end
	local candidates: { Part } = {}
	for _, p in workspace:GetPartBoundsInRadius(centre, radius, includeParams(scan, false)) do
		if eligibleWith(p, scan) then
			table.insert(candidates, p :: Part)
		end
	end
	-- Shuffle so each pulse slices different parts of the facade.
	for i = #candidates, 2, -1 do
		local j = math.random(1, i)
		candidates[i], candidates[j] = candidates[j], candidates[i]
	end
	local cuts = 0
	for _, part in candidates do
		if cuts >= maxCuts then
			break
		end
		if part.Parent == nil then
			continue
		end
		local axis, _, worldAxis = PlaneSplit.snapAxis(part.CFrame, Vector3.yAxis)
		local height = if axis == "X" then part.Size.X elseif axis == "Y" then part.Size.Y else part.Size.Z
		if height < 2 * CUT.MinPartAxis then
			continue -- floor slabs and thin ledges: nothing worth slicing off
		end
		local tilt = math.random() * DOMAIN_TILT_MAX
		local yaw = math.random() * 2 * math.pi
		local normal = (CFrame.Angles(0, yaw, 0) * CFrame.Angles(tilt, 0, 0)).UpVector
		local along = (math.random() * 2 - 1) * DOMAIN_CUT_BAND * height / 2
		local point = part.Position + worldAxis * along
		if cutEligible(part, point, normal, scan) then
			cuts += 1
		end
	end
	return cuts
end

function BuildingCut.pushLoose(centre: Vector3, radius: number, speed: number): number
	if not Validate.finiteVector3(centre) or not Validate.finiteNumber(radius) or radius <= 0 or not Validate.finiteNumber(speed) then
		return 0
	end
	local pushed = 0
	for _, entry in loose do
		local part = entry.part
		if part.Parent ~= nil and not part.Anchored then
			local offset = part.Position - centre
			local distance = offset.Magnitude
			if distance <= radius then
				local away = if distance > 0.05 then offset / distance else Vector3.yAxis
				part.AssemblyLinearVelocity += away * speed * (1 - distance / radius)
				pushed += 1
			end
		end
	end
	return pushed
end

-- Push characters out of a box that is about to become solid again (never trap anyone in a wall).
local function evictFrom(cf: CFrame, size: Vector3)
	local list: { Instance } = {}
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(list, p.Character)
		end
	end
	if ctx then
		for _, folder in { ctx.Map.bots, ctx.Map.dummies } do
			if typeof(folder) == "Instance" then
				table.insert(list, folder)
			end
		end
	end
	if #list == 0 then
		return
	end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = list
	local seen: { [Model]: boolean } = {}
	for _, hit in workspace:GetPartBoundsInBox(cf, size, params) do
		local model = hit:FindFirstAncestorOfClass("Model")
		while model and not model:FindFirstChildOfClass("Humanoid") do
			model = model:FindFirstAncestorOfClass("Model")
		end
		if model == nil or seen[model] then
			continue
		end
		seen[model] = true
		local root = model:FindFirstChild("HumanoidRootPart")
		if root == nil or not root:IsA("BasePart") then
			continue
		end
		-- Leave along the box's thinnest axis, toward the side the character is already on.
		local rel = cf:PointToObjectSpace(root.Position)
		local axis: Vector3, half: number, sign: number
		if size.X <= size.Y and size.X <= size.Z then
			axis, half, sign = cf.RightVector, size.X / 2, if rel.X >= 0 then 1 else -1
		elseif size.Z <= size.Y then
			axis, half, sign = -cf.LookVector, size.Z / 2, if rel.Z >= 0 then 1 else -1
		else
			axis, half, sign = cf.UpVector, size.Y / 2, 1
		end
		local along = (root.Position - cf.Position):Dot(axis)
		local target = root.Position + axis * ((half + EVICT_CLEARANCE) * sign - along)
		model:PivotTo(CFrame.new(target) * root.CFrame.Rotation)
	end
end

-- True when a human who is not in creator mode stands inside the box (Public servers never move them).
local function protectedHumanIn(cf: CFrame, size: Vector3): boolean
	local list: { Instance } = {}
	for _, p in Players:GetPlayers() do
		if p.Character and p:GetAttribute("CreatorMode") ~= true then
			table.insert(list, p.Character)
		end
	end
	if #list == 0 then
		return false
	end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = list
	return #workspace:GetPartBoundsInBox(cf, size, params) > 0
end

-- Public servers: a restore that would push a non-creator human out of a wall waits instead.
local function restoreBlocked(): boolean
	if ctx == nil or ctx.sessionKind() ~= "Public" then
		return false
	end
	for _, record in snapshots do
		local parent = record.parent
		if parent:IsDescendantOf(workspace) and protectedHumanIn(record.clone.CFrame, record.clone.Size) then
			return true
		end
	end
	return false
end

-- Bumped by every finished restore, so a stale deferred retry stops.
local restoreGeneration = 0

-- Puts every original back. On Public servers, when a non-creator human stands inside a cut volume,
-- nothing changes (returns 0, true: deferred) unless `force` (the match / world reset) is set.
function BuildingCut.tryRestore(force: boolean?): (number, boolean)
	if not force and restoreBlocked() then
		return 0, true
	end
	return BuildingCut.restoreAll(), false
end

-- Retries a deferred restore every RESTORE_RETRY_SECONDS, up to RESTORE_RETRIES times; after that the
-- next world reset (resetWorld, forced) restores it.
local function scheduleRestoreRetry()
	local generation = restoreGeneration
	task.spawn(function()
		for _ = 1, RESTORE_RETRIES do
			task.wait(RESTORE_RETRY_SECONDS)
			if restoreGeneration ~= generation or #snapshots == 0 then
				return
			end
			local _, deferred = BuildingCut.tryRestore(false)
			if not deferred then
				return
			end
		end
	end)
end

function BuildingCut.restoreAll(): number
	restoreGeneration += 1
	for i = #loose, 1, -1 do
		local part = loose[i].part
		if part.Parent ~= nil then
			part:Destroy()
		end
	end
	table.clear(loose)
	local folder = debrisFolder()
	if folder then
		folder:ClearAllChildren()
	end
	for piece in pieces do
		if piece.Parent ~= nil then
			piece:Destroy()
		end
	end
	table.clear(pieces)
	local restored = 0
	for i = #snapshots, 1, -1 do
		local record = snapshots[i]
		local clone, parent = record.clone, record.parent
		if parent:IsDescendantOf(game) then
			if parent:IsDescendantOf(workspace) then
				evictFrom(clone.CFrame, clone.Size)
			end
			local ok = pcall(function()
				clone.Parent = parent
			end)
			if ok then
				restored += 1
			else
				clone:Destroy()
			end
		else
			clone:Destroy() -- its map piece is gone for good (an arena rebuilt from code)
		end
	end
	table.clear(snapshots)
	table.clear(cutTimes)
	return restored
end

----------------------------------------------------------------------------------------------------
-- Handler API (section 3.5)

local function onSlash(player: Player, a: any, b: any): (boolean, string?)
	local _, _, _, head = ctx.creatorBody(player)
	if head == nil then
		return false, CreatorConfig.Notices.NotAlive
	end
	local direction = validDirection(b)
	if direction == nil or not Validate.finiteVector3(a) then
		return false, nil
	end
	local headPart = head :: BasePart
	if ((a :: Vector3) - headPart.Position).Magnitude > REMOTE.OriginToleranceStuds then
		ctx.audit(player, "slash origin", "too far from the head")
		return false, nil
	end
	local origin = headPart.Position -- the server's head, never the client's claim
	local scan = newScan()
	local cuts, laneLen, normal = 0, SLASH.RangeStuds, bladeNormal(direction)
	if scan then
		cuts, laneLen, normal = cutLane(origin, direction, SLASH.RangeStuds, SLASH.MaxCuts, scan)
	end
	-- Enemies in the lane (policy-filtered by canAffect and ctx.damage).
	local halfWidth = SLASH.WidthStuds / 2
	for _, t in ctx.combatants() do
		local offset = t.root.Position - origin
		local along = offset:Dot(direction)
		if along >= 0 and along <= laneLen then
			local lateral = (offset - direction * along).Magnitude
			local body = math.max(t.root.Size.X, t.root.Size.Z)
			if lateral <= halfWidth + body and ctx.canAffect(player, t.model) then
				ctx.damage(player, t.model, SLASH.Damage, SOURCE_SLASH, origin)
			end
		end
	end
	ctx.fx("Slash", origin, direction, laneLen, normal)
	if cuts > 0 then
		ctx.audit(player, "slash", string.format("%d cut(s)", cuts))
	end
	return true, nil
end

function BuildingCut.init(context: Ctx)
	ctx = context
	getSnapshotFolder()
end

function BuildingCut.start(_context: Ctx) end

function BuildingCut.onToggle(_player: Player, _toggleId: string, _on: boolean)
	-- BuildingSlash only unlocks the Slash action; buildings stay cut until Restore or a reset.
end

function BuildingCut.onAction(player: Player, actionId: string, a: any, b: any, _c: any): (boolean, string?)
	if ctx == nil then
		return false, nil
	end
	if actionId == "Slash" then
		return onSlash(player, a, b)
	elseif actionId == "Restore" then
		local restored, deferred = BuildingCut.tryRestore(false)
		if deferred then
			-- Public: a player stands inside a cut; retry shortly, and the match reset restores it anyway.
			ctx.notice(player, "Restore waits: a player is inside a cut")
			ctx.audit(player, "restore", "deferred")
			scheduleRestoreRetry()
			return true, nil
		end
		ctx.notice(player, string.format("Restored %d building part%s", restored, if restored == 1 then "" else "s"))
		ctx.audit(player, "restore", tostring(restored))
		return true, nil
	end
	return false, nil
end

function BuildingCut.clearPlayer(_player: Player, _reason: string)
	-- Nothing per player: cuts are world state (Restore or a world reset puts them back).
end

function BuildingCut.resetWorld(_reason: string)
	BuildingCut.restoreAll()
end

return BuildingCut
