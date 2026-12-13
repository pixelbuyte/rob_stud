--!strict
-- [Creator] Building cuts (docs/blackline/CREATOR_MODE.md 3.6.4; owner decision D9; true-geometry
-- upgrade in docs/blackline/TRUE_SLASH.md). Loaded by CreatorSystem as a handler (Slash, Restore, the
-- BuildingSlash toggle) and required by Domain for the cut API. It never requires CreatorSystem; it
-- gets the CreatorContext in init(). TerrainCut (mountains) and Volcano (the eruption) are its helpers.
--
-- Module API (server only):
--   BuildingCut.eligible(part) -> boolean        a map part that may be cut
--   BuildingCut.cutPart(part, planePoint, planeNormal, by?) -> boolean
--   BuildingCut.cutAlong(by, origin, direction, length, maxCuts, roll?) -> number   the Building Slash blade
--   BuildingCut.cutInSphere(by, centre, radius, maxCuts) -> number                  the domain's random cuts
--   BuildingCut.restoreAll() -> number            every original back; every piece, rock and lava gone
--   BuildingCut.tryRestore(force?) -> (number, deferred)   Public: waits (nothing changes) while a
--                                                 non-creator human stands inside a cut volume or in
--                                                 carved terrain that would be refilled; Restore retries
--                                                 it, resetWorld restores anyway
--   BuildingCut.pushLoose(centre, radius, speed) -> number   shove loose cut debris (Burst; cuts nothing)
--   BuildingCut.stats() -> { [string]: number }   counters for the dev console / tests
--
-- True geometry (any angle). A cut plane is never snapped any more unless it is already within
-- Cut.SnapDegrees of a box axis:
--   * "box" path: a Block Part cut (nearly) along one of its own axes is split exactly by PlaneSplit
--     into two Parts (cheap, synchronous). This is also the fallback for Block Parts when
--     GeometryService is off or fails.
--   * "csg" path: every other cut (tilted planes on blocks, and every cut of a wedge, cylinder, ball,
--     MeshPart, UnionOperation or an earlier cut piece) asks GeometryService for the two halves:
--     IntersectAsync(part, {blade}) is the +normal piece and SubtractAsync(part, {blade}) the other,
--     where the blade is a big invisible cube whose bottom face lies on the cut plane
--     (ConvexSlice.halfSpace). The result keeps the part's colour, material and attributes; the new
--     face is the true slanted cut. Jobs queue (Cut.Csg.MaxQueue), run Cut.Csg.MaxConcurrent at a time
--     and are dropped if the world resets while they run.
--   * Before any engine call, ConvexSlice.split judges the cut on the exact shape of the part (Block
--     Parts and every piece cut from one keep their exact convex shape server-side) or on its bounding
--     box (meshes and unions): a plane that misses, or a piece thinner than Cut.MinPieceThickness or
--     smaller than Cut.MinPieceVolume, is refused (no slivers).
--   * Repeated cuts: standing cut pieces stay cuttable until generation Cut.MaxGenerations (1st cut ->
--     generation 1 pieces, a 2nd cut of one -> generation 2, ...). Loose (falling) pieces never are.
--   * Which piece falls: unless the plane is within Cut.StandingCutDegrees of vertical, the piece above
--     the plane is unanchored and server-owned; when the plane is tilted more than Cut.SlideTiltDegrees
--     from level it also gets Cut.SlideImpulse down the slope. The true slanted face makes it slide on
--     its own too ("a diagonal cut slides off, a straight cut drops"). A near-vertical cut leaves both
--     halves; the support check decides.
--   * Support: bounded BFS (Cut.SupportSearchParts) over anchored cuttable parts and standing cut pieces
--     that really touch (ConvexSlice.touching on exact shapes, bounding boxes for meshes); a set is held
--     up when it reaches a non-cuttable anchored collidable part (map structure), terrain, a part
--     resting on the arena floor, or the search cap. A set with no support falls.
--   * Every original is cloned into ServerStorage.<Cut.SnapshotFolder> before it changes, and
--     restoreAll() puts every clone back (Restore action and every MatchSystem.WorldReset; on Public
--     servers the Restore action waits through tryRestore while that would move a non-creator human). Building
--     skins (non-collidable visual meshes in the same building model) are hidden when the building is
--     first cut (Cut.HideSkinsOnCut) and shown again on restore.
--   * Loose pieces live in ctx.runFolder(Cut.DebrisFolder) (never shot-queried, never cut again),
--     at most Cut.MaxDebris (oldest destroyed first), each for Cut.DebrisLifetimeSeconds.
--   * At most Cut.MaxCutsPerSecond cuts server-wide, Cut.MaxSnapshots originals, Cut.MaxPieces
--     standing pieces.
--
-- The Building Slash blade: the plane contains the look direction; its roll (the optional third Slash
-- argument, radians, from the client's blade-angle selector) turns it around the look direction:
-- 0 = a level sweep (turned with the look pitch), pi/2 = a vertical chop, +-pi/4 = diagonals. The lane
-- is Slash.WidthStuds wide and stops at the first piece of structure that cannot be cut. Past the
-- buildings the same blade cuts terrain (TerrainCut) and can wake the volcano (Volcano).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local PlaneSplit = require(Shared.Util.PlaneSplit)
local ConvexSlice = require(Shared.Util.ConvexSlice)
local Validate = require(Shared.Util.Validate)
local EnvConfig = require(Shared.Environment.EnvConfig)
local ArenaSystem = require(script.Parent.Parent.Systems.ArenaSystem)
local TerrainCut = require(script.Parent.TerrainCut)
local Volcano = require(script.Parent.Volcano)

-- The CreatorContext built by CreatorSystem (section 3.3). Kept as `any` so this handler never needs
-- CreatorSystem's types.
type Ctx = any

local BuildingCut = {}

local CUT = CreatorConfig.Cut
local CSG = CreatorConfig.Cut.Csg
local SLASH = CreatorConfig.Slash
local REMOTE = CreatorConfig.Remote

local PIECE_ATTRIBUTE = "CreatorCutPiece"
local GENERATION_ATTRIBUTE = "CreatorCutGeneration"
local SOURCE_SLASH = "creator_slash"

-- Geometry and search bounds (not gameplay tuning; the tuning is CreatorConfig.Cut / Slash).
local MAX_TRANSPARENCY = 0.95 -- contract: only parts with Transparency below this are cut
local SCAN_MAX_PARTS = 256 -- parts one lane / sphere query may return
local LANE_PROBES = 12 -- raycasts that walk the blade lane through cuttable parts
local SUPPORT_QUERY_FACTOR = 3 -- one support check runs at most this many full searches of neighbours
local DOMAIN_TILT_MAX = math.rad(35) -- domain cuts: random tilt of the cut plane from level
local DOMAIN_CUT_BAND = 0.3 -- domain cuts land within this share of the part's height around its centre
local EVICT_CLEARANCE = 1.6 -- studs a restored part pushes a character clear of its face
local RESTORE_RETRY_SECONDS = 2 -- Public: a deferred Restore tries again this often
local RESTORE_RETRIES = 15 -- ... this many times; then the next world reset restores it
local SKIN_SCAN_LIMIT = 4000 -- descendants one building model may have for the skin search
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
type Job = {
	part: BasePart,
	point: Vector3,
	normal: Vector3,
	split: ConvexSlice.Split,
	exact: boolean, -- split was computed on the part's exact shape (not its bounding box)
	world: number, -- `world` when queued; a restore in between drops the job
}
type SkinRecord = { part: BasePart, transparency: number }

local ctx: Ctx = nil
local snapshots: { Snapshot } = {}
local pieces: { [BasePart]: boolean } = {} -- anchored cut pieces still standing in the map
local shapes: { [BasePart]: ConvexSlice.Poly } = {} -- exact convex shape of standing CSG pieces
local pieceCount = 0
local loose: { Loose } = {} -- unanchored pieces and fallen originals, oldest first
local cutTimes: { number } = {} -- os.clock() of recent cuts (server-wide rate cap)
local busy: { [BasePart]: boolean } = {} -- parts with a GeometryService job queued or running
local queue: { Job } = {}
local running = 0
local world = 0 -- bumped by restoreAll(): async work from an older world is thrown away
local skinOf: { [Instance]: { BasePart } } = {} -- building model -> its visual skin parts (memo)
local hiddenSkins: { SkinRecord } = {}
local hiddenModels: { [Instance]: boolean } = {}
local counters = { box = 0, csg = 0, csgFailed = 0, refused = 0, fell = 0 }
local snapshotFolder: Folder? = nil
local floorRoot: Model? = nil
local floorY = -math.huge
local geometryService: any = nil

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

local function isBlock(part: Instance): boolean
	return part.ClassName == "Part" and (part :: Part).Shape == Enum.PartType.Block
end

-- The exact convex shape of a block or a cut piece, else nil (meshes, unions, wedges...).
local function exactShape(part: BasePart): ConvexSlice.Poly?
	local known = shapes[part]
	if known then
		return known
	end
	if isBlock(part) then
		return ConvexSlice.fromBox(part.CFrame, part.Size)
	end
	return nil
end

-- The exact shape, else the part's bounding box (CFrame / Size describe it for every BasePart).
local function shapeOf(part: BasePart): ConvexSlice.Poly
	return exactShape(part) or ConvexSlice.fromBox(part.CFrame, part.Size)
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
-- `piece`: a standing cut piece carries CreatorCutPiece on purpose; that one attribute is allowed.
local function instancePasses(inst: Instance, piece: boolean): boolean
	if #inst:GetTags() > 0 then
		return false
	end
	for _, name in CUT.ExcludeAttributes do
		if inst:GetAttribute(name) ~= nil and not (piece and name == PIECE_ATTRIBUTE) then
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

local function sizeFits(part: BasePart): boolean
	local size = part.Size
	local block = isBlock(part)
	local lo = CUT.MinPartAxis
	local hi = if block then CUT.MaxPartAxis else CSG.MaxMeshAxis
	if not (size.X >= lo and size.Y >= lo and size.Z >= lo and size.X <= hi and size.Y <= hi and size.Z <= hi) then
		return false
	end
	if PlaneSplit.volume(size) > (if block then CUT.MaxPartVolume else CSG.MaxMeshVolume) then
		return false
	end
	if part:IsA("PartOperation") then
		local ok, triangles = pcall(function(): number
			return (part :: any).TriangleCount
		end)
		if ok and typeof(triangles) == "number" and triangles > CSG.MaxTriangles then
			return false
		end
	end
	return true
end

local function classAllowed(inst: Instance): boolean
	return CUT.Classes[inst.ClassName] == true
end

local function computeEligible(inst: Instance, scan: Scan): boolean
	if not inst:IsA("BasePart") or not classAllowed(inst) then
		return false
	end
	local part = inst :: BasePart
	local piece = pieces[part] == true
	if busy[part] then
		return false
	end
	if not part.Anchored or not part.CanCollide or part.Transparency >= MAX_TRANSPARENCY then
		return false
	end
	if piece then
		local generation = part:GetAttribute(GENERATION_ATTRIBUTE)
		if typeof(generation) == "number" and generation >= CUT.MaxGenerations then
			return false
		end
	elseif not isBlock(part) and geometryService == nil then
		return false -- only blocks can be cut without the geometry engine
	end
	if not sizeFits(part) then
		return false
	end
	if not part:IsDescendantOf(scan.root) or underExcluded(part, scan) then
		return false
	end
	if not instancePasses(part, piece) then
		return false
	end
	local ancestor = part.Parent
	while ancestor and ancestor ~= scan.root do
		local passes = scan.ancestorOk[ancestor]
		if passes == nil then
			passes = instancePasses(ancestor, false)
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

local function forgetPiece(part: BasePart)
	if pieces[part] then
		pieces[part] = nil
		pieceCount -= 1
	end
	shapes[part] = nil
end

local function addPiece(part: BasePart, shape: ConvexSlice.Poly?)
	if not pieces[part] then
		pieces[part] = true
		pieceCount += 1
	end
	shapes[part] = shape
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
	forgetPiece(part)
	if folder == nil then
		part:Destroy()
		return
	end
	counters.fell += 1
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

local function copySurface(original: BasePart, p: BasePart)
	p.Name = original.Name
	p.Anchored = true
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
	for name, value in original:GetAttributes() do
		p:SetAttribute(name, value)
	end
	-- Tiling textures still read right on a smaller piece (decals would stretch, so they stay behind).
	for _, child in original:GetChildren() do
		if child:IsA("Texture") then
			local copy = child:Clone() -- nil when the texture is not Archivable
			if copy then
				copy.Parent = p
			end
		end
	end
	local generation = original:GetAttribute(GENERATION_ATTRIBUTE)
	p:SetAttribute(GENERATION_ATTRIBUTE, (if typeof(generation) == "number" then generation else 0) + 1)
	p:SetAttribute(PIECE_ATTRIBUTE, true)
end

local function makePiece(original: Part, box: PlaneSplit.Box, parent: Instance): Part
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Block
	p.Size = box.size
	p.CFrame = box.cframe
	p.TopSurface = original.TopSurface
	p.BottomSurface = original.BottomSurface
	p.LeftSurface = original.LeftSurface
	p.RightSurface = original.RightSurface
	p.FrontSurface = original.FrontSurface
	p.BackSurface = original.BackSurface
	copySurface(original, p)
	p.Parent = parent
	return p
end

-- The non-collidable visual skin of the building `part` belongs to (Ember Isle's Tripo shells): it
-- would hang in the air over a cut shell, so the first cut hides it (restore shows it again).
local function hideSkins(part: BasePart, scan: Scan)
	if not CUT.HideSkinsOnCut then
		return
	end
	local model: Instance? = part.Parent
	while model and model ~= scan.root and not model:IsA("Model") do
		model = model.Parent
	end
	if model == nil or model == scan.root or hiddenModels[model] then
		return
	end
	local skins = skinOf[model]
	if skins == nil then
		local found: { BasePart } = {}
		local descendants = model:GetDescendants()
		if #descendants <= SKIN_SCAN_LIMIT then
			for _, d in descendants do
				if d:IsA("MeshPart") and not d.CanCollide and not d.CanQuery and d.Transparency < 1 then
					table.insert(found, d)
				end
			end
		end
		skinOf[model] = found
		skins = found
	end
	hiddenModels[model] = true
	for _, s in skins :: { BasePart } do
		if s.Parent ~= nil then
			table.insert(hiddenSkins, { part = s, transparency = s.Transparency })
			s.Transparency = 1
		end
	end
	if #(skins :: { BasePart }) > 0 and ctx then
		local cf, size = (model :: Model):GetBoundingBox()
		ctx.fx("SkinFade", cf, size)
	end
end

----------------------------------------------------------------------------------------------------
-- Support

local function lowestY(part: BasePart): number
	local shape = shapes[part]
	if shape then
		local lo = ConvexSlice.bounds(shape)
		return lo.Y
	end
	local lo = aabb(part.CFrame, part.Size)
	return lo.Y
end

local function grounded(part: BasePart, scan: Scan): boolean
	return lowestY(part) <= arenaFloor(scan.root) + CUT.SupportPadding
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
		local pShape = shapeOf(p)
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
			-- Bounding boxes overlap; the true shapes must touch too (a slanted cut's upper corner
			-- hangs over its neighbours' boxes without resting on them).
			if not ConvexSlice.touching(pShape, shapeOf(n), CUT.SupportPadding * 2) then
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
		if not busy[v] and (pieces[v] or snapshot(v)) then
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
-- After a split (both paths): which piece falls, the glowing face, the support check.

-- `above` pieces lie on the +normal side of the plane.
local function settle(scan: Scan, above: { BasePart }, below: { BasePart }, normal: Vector3, cap: { Vector3 }, color: Color3,
	material: Enum.Material, regionCF: CFrame, regionSize: Vector3)
	local standing: { BasePart } = {}
	local falling: { BasePart } = {}
	local tilt = ConvexSlice.tiltFromLevel(normal)
	local vertical = tilt >= math.rad(90 - CUT.StandingCutDegrees)
	if vertical then
		standing = table.move(below, 1, #below, #above + 1, table.clone(above))
	elseif normal.Y > 0 then
		standing, falling = below, above
	else
		standing, falling = above, below
	end
	local push = ZERO
	if not vertical and tilt > math.rad(CUT.SlideTiltDegrees) then
		push = ConvexSlice.slideDirection(normal) * CUT.SlideImpulse
	end
	for _, p in falling do
		loosen(p, push)
	end
	local slide = if #falling > 0 then (if push.Magnitude > 0 then push.Unit else Vector3.new(0, -1, 0)) else ZERO
	ctx.fx("CutFace", ConvexSlice.sample(cap, CUT.MaxCapPoints), normal, color, material.Name, slide)
	supportCheck(scan, standing, regionCF, regionSize)
end

----------------------------------------------------------------------------------------------------
-- The "box" path (exact, synchronous; axis-aligned cuts of Block Parts and the no-CSG fallback)

local function boxCut(part: Part, planePoint: Vector3, planeNormal: Vector3, scan: Scan): boolean
	local split = PlaneSplit.split(part.CFrame, part.Size, planePoint, planeNormal, CUT.MinPieceThickness)
	if split == nil then
		return false
	end
	local parent = part.Parent
	local wasPiece = pieces[part] == true
	if parent == nil or (not wasPiece and not snapshot(part)) then
		return false
	end
	table.insert(cutTimes, os.clock())
	counters.box += 1
	local cf, size, color, material = part.CFrame, part.Size, part.Color, part.Material
	hideSkins(part, scan)
	local pieceA = makePiece(part, split.a, parent)
	local pieceB = makePiece(part, split.b, parent)
	scan.eligible[part] = false
	forgetPiece(part)
	part:Destroy()
	addPiece(pieceA, nil)
	addPiece(pieceB, nil)
	-- The cap: the snapped face as a polygon (four corners).
	local faceCF, faceSize = PlaneSplit.faceCFrame(split)
	local hx, hy = faceSize.X / 2, faceSize.Y / 2
	local cap = {
		faceCF:PointToWorldSpace(Vector3.new(-hx, -hy, 0)),
		faceCF:PointToWorldSpace(Vector3.new(hx, -hy, 0)),
		faceCF:PointToWorldSpace(Vector3.new(hx, hy, 0)),
		faceCF:PointToWorldSpace(Vector3.new(-hx, hy, 0)),
	}
	-- PlaneSplit's piece a is on the +snapped-normal side; judge falling with the true blade plane's
	-- slide but the snapped plane's orientation (the real face is the snapped one).
	local n = split.worldNormal
	local tiltTrue = ConvexSlice.tiltFromLevel(planeNormal)
	local tiltSnapped = ConvexSlice.tiltFromLevel(n)
	local standingVertical = tiltSnapped >= math.rad(90 - CUT.StandingCutDegrees)
	if standingVertical then
		ctx.fx("CutFace", cap, n, color, material.Name, ZERO)
		supportCheck(scan, { pieceA, pieceB }, cf, size)
		return true
	end
	local upperIsA = PlaneSplit.upperIndex(split) == "a"
	local upper = if upperIsA then pieceA else pieceB
	local lower = if upperIsA then pieceB else pieceA
	local push = ZERO
	if tiltTrue > math.rad(CUT.SlideTiltDegrees) then
		push = ConvexSlice.slideDirection(planeNormal) * CUT.SlideImpulse
	end
	loosen(upper, push)
	ctx.fx("CutFace", cap, n, color, material.Name, if push.Magnitude > 0 then push.Unit else Vector3.new(0, -1, 0))
	supportCheck(scan, { lower }, cf, size)
	return true
end

----------------------------------------------------------------------------------------------------
-- The "csg" path (true slanted faces; GeometryService, asynchronous)

local function csgOptions(): { [string]: any }
	local fidelity = (Enum.CollisionFidelity :: any)[CSG.CollisionFidelity] or Enum.CollisionFidelity.Default
	return {
		CollisionFidelity = fidelity,
		RenderFidelity = Enum.RenderFidelity.Automatic,
		SplitApart = CSG.SplitApart,
	}
end

local function resultParts(ok: boolean, result: any): { BasePart }?
	if not ok or typeof(result) ~= "table" or #result == 0 then
		return nil
	end
	local out: { BasePart } = {}
	for _, inst in result do
		if typeof(inst) == "Instance" and inst:IsA("BasePart") then
			table.insert(out, inst)
		end
	end
	return if #out > 0 then out else nil
end

local function destroyAll(list: { BasePart }?)
	if list then
		for _, p in list do
			p:Destroy()
		end
	end
end

local function finishJob(job: Job)
	local part = job.part
	busy[part] = nil
	local service = geometryService
	if service == nil or job.world ~= world or part.Parent == nil or not part:IsDescendantOf(workspace) then
		return
	end
	local blade = Instance.new("Part")
	blade.Name = "CreatorCutBlade"
	blade.Anchored = true
	blade.CanCollide = false
	blade.CanQuery = false
	blade.CanTouch = false
	blade.Transparency = 1
	blade.Color = part.Color
	blade.Material = part.Material
	local bcf, bsize = ConvexSlice.halfSpace(part.Position, part.Size.Magnitude / 2, job.point, job.normal)
	blade.Size = bsize
	blade.CFrame = bcf
	local options = csgOptions()
	local okA, resA = pcall(function()
		return service:IntersectAsync(part, { blade }, options)
	end)
	local okB, resB = pcall(function()
		return service:SubtractAsync(part, { blade }, options)
	end)
	blade:Destroy()
	local above, below = resultParts(okA, resA), resultParts(okB, resB)
	local scan = newScan()
	if above == nil or below == nil or scan == nil or job.world ~= world or part.Parent == nil or not part:IsDescendantOf(scan.root) then
		destroyAll(above)
		destroyAll(below)
		if above == nil or below == nil then
			counters.csgFailed += 1
			warn("[Creator] geometry cut failed: " .. tostring(if okA then resB else resA))
			-- Fall back to the exact axis-snapped split for blocks.
			if scan and isBlock(part) and part.Parent ~= nil and job.world == world then
				boxCut(part :: Part, job.point, job.normal, scan)
			end
		end
		return
	end
	local parent = part.Parent :: Instance
	local wasPiece = pieces[part] == true
	if not wasPiece and not snapshot(part) then
		destroyAll(above)
		destroyAll(below)
		return
	end
	counters.csg += 1
	local cf, size, color, material = part.CFrame, part.Size, part.Color, part.Material
	hideSkins(part, scan)
	for _, list in { above :: { BasePart }, below :: { BasePart } } do
		for _, p in list do
			copySurface(part, p)
			if p:IsA("PartOperation") then
				(p :: PartOperation).UsePartColor = true
			end
		end
	end
	-- Exact shapes for the next cut, only when the split was judged on the exact shape and the engine
	-- gave one piece per side (SplitApart off or nothing to split apart).
	local exact = job.exact and #(above :: { BasePart }) == 1 and #(below :: { BasePart }) == 1
	for _, p in above :: { BasePart } do
		addPiece(p, if exact then job.split.above else nil)
		p.Parent = parent
	end
	for _, p in below :: { BasePart } do
		addPiece(p, if exact then job.split.below else nil)
		p.Parent = parent
	end
	scan.eligible[part] = false
	forgetPiece(part)
	part:Destroy()
	settle(scan, above :: { BasePart }, below :: { BasePart }, job.normal, job.split.cap, color, material, cf, size)
end

local function pump()
	while running < CSG.MaxConcurrent and #queue > 0 do
		local job = table.remove(queue, 1) :: Job
		running += 1
		task.spawn(function()
			local ok, err = pcall(finishJob, job)
			if not ok then
				busy[job.part] = nil
				warn("[Creator] cut job failed: " .. tostring(err))
			end
			running -= 1
			pump()
		end)
	end
end

----------------------------------------------------------------------------------------------------
-- Cutting

-- Judges and starts one cut of an eligible part. Returns true when the cut happened or was queued.
local function cutEligible(part: BasePart, planePoint: Vector3, planeNormal: Vector3, scan: Scan): boolean
	-- A part a support check dropped earlier in this operation is still memoised as eligible.
	if not part.Anchored or busy[part] or not part:IsDescendantOf(scan.root) then
		return false
	end
	if not Validate.finiteVector3(planeNormal) or planeNormal.Magnitude < 1e-6 then
		return false
	end
	local n = planeNormal.Unit
	local wasPiece = pieces[part] == true
	if not cutBudgetLeft() or (not wasPiece and #snapshots >= CUT.MaxSnapshots) or pieceCount >= CUT.MaxPieces then
		return false
	end
	local exact = exactShape(part)
	local split = ConvexSlice.split(exact or ConvexSlice.fromBox(part.CFrame, part.Size), planePoint, n, CUT.MinPieceThickness,
		CUT.MinPieceVolume)
	if split == nil then
		counters.refused += 1
		return false
	end
	local block = isBlock(part) and shapes[part] == nil -- a real box (not a CSG piece)
	if block and (geometryService == nil or not CSG.Enabled or ConvexSlice.axisSnap(part.CFrame, n, math.rad(CUT.SnapDegrees))) then
		return boxCut(part :: Part, planePoint, n, scan)
	end
	if geometryService == nil or not CSG.Enabled then
		return false
	end
	if #queue >= CSG.MaxQueue then
		return false
	end
	table.insert(cutTimes, os.clock())
	busy[part] = true
	scan.eligible[part] = false
	table.insert(queue, { part = part, point = planePoint, normal = n, split = split, exact = exact ~= nil, world = world })
	pump()
	return true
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
			or (inst:IsA("BasePart") and busy[inst :: BasePart] == true)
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

local function validRoll(roll: any): number
	if typeof(roll) == "number" and Validate.finiteNumber(roll) then
		return math.clamp(roll, -math.pi, math.pi)
	end
	return 0
end

-- Cuts up to `maxCuts` parts along the lane. Returns (cuts, lane length used, blade normal).
local function cutLane(origin: Vector3, direction: Vector3, length: number, maxCuts: number, roll: number, scan: Scan): (number, number, Vector3)
	local normal = ConvexSlice.blade(direction, roll)
	local laneLen = laneLength(origin, direction, length, scan)
	if laneLen <= 0 or maxCuts <= 0 then
		return 0, laneLen, normal
	end
	local width = SLASH.WidthStuds
	local candidates: { { part: BasePart, along: number } } = {}
	for _, p in workspace:GetPartBoundsInBox(laneFrame(origin, direction, laneLen), Vector3.new(width, width, laneLen), includeParams(scan, false)) do
		if eligibleWith(p, scan) then
			table.insert(candidates, { part = p, along = (p.Position - origin):Dot(direction) })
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
	return cutEligible(part, planePoint, planeNormal, scan)
end

function BuildingCut.cutAlong(_by: Player, origin: Vector3, direction: Vector3, length: number, maxCuts: number, roll: number?): number
	local dir = validDirection(direction)
	if dir == nil or not Validate.finiteVector3(origin) or not Validate.finiteNumber(length) or not Validate.finiteNumber(maxCuts) then
		return 0
	end
	local scan = newScan()
	if scan == nil then
		return 0
	end
	local cuts = cutLane(origin, dir, math.clamp(length, 0, SLASH.RangeStuds), math.floor(maxCuts), validRoll(roll), scan)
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
	local candidates: { BasePart } = {}
	for _, p in workspace:GetPartBoundsInRadius(centre, radius, includeParams(scan, false)) do
		if eligibleWith(p, scan) then
			table.insert(candidates, p)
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
		local lo, hi = ConvexSlice.extent(shapeOf(part), Vector3.yAxis)
		local height = hi - lo
		if height < 2 * CUT.MinPartAxis then
			continue -- floor slabs and thin ledges: nothing worth slicing off
		end
		local tilt = math.random() * DOMAIN_TILT_MAX
		local yaw = math.random() * 2 * math.pi
		local normal = (CFrame.Angles(0, yaw, 0) * CFrame.Angles(tilt, 0, 0)).UpVector
		local along = (math.random() * 2 - 1) * DOMAIN_CUT_BAND * height / 2
		local point = Vector3.new(part.Position.X, (lo + hi) / 2 + along, part.Position.Z)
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
	pushed += TerrainCut.pushLoose(centre, radius, speed)
	return pushed
end

function BuildingCut.stats(): { [string]: number }
	return {
		box = counters.box,
		csg = counters.csg,
		csgFailed = counters.csgFailed,
		refused = counters.refused,
		fell = counters.fell,
		standing = pieceCount,
		loose = #loose,
		snapshots = #snapshots,
		queued = #queue,
		running = running,
	}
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

-- Characters of humans who are not in creator mode (Public servers never move them).
local function protectedCharacters(): { Model }
	local list: { Model } = {}
	for _, p in Players:GetPlayers() do
		if p.Character and p:GetAttribute("CreatorMode") ~= true then
			table.insert(list, p.Character)
		end
	end
	return list
end

-- True when a human who is not in creator mode stands inside the box (Public servers never move them).
local function protectedHumanIn(cf: CFrame, size: Vector3, characters: { Model }): boolean
	if #characters == 0 then
		return false
	end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = characters
	return #workspace:GetPartBoundsInBox(cf, size, params) > 0
end

-- Public servers: a restore that would push a non-creator human out of a wall, or lift one out of
-- terrain it refills, waits instead.
local function restoreBlocked(): boolean
	if ctx == nil or ctx.sessionKind() ~= "Public" then
		return false
	end
	local characters = protectedCharacters()
	if #characters == 0 then
		return false
	end
	for _, record in snapshots do
		local parent = record.parent
		if parent:IsDescendantOf(workspace) and protectedHumanIn(record.clone.CFrame, record.clone.Size, characters) then
			return true
		end
	end
	local roots: { BasePart } = {}
	for _, character in characters do
		local root = character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			table.insert(roots, root)
		end
	end
	return TerrainCut.wouldTrap(roots)
end

-- Bumped by every finished restore, so a stale deferred retry stops.
local restoreGeneration = 0

-- Puts every original back. On Public servers, when a non-creator human stands inside a cut volume
-- (or carved terrain), nothing changes (returns 0, true: deferred) unless `force` (the match / world
-- reset) is set.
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
			if restoreGeneration ~= generation or (#snapshots == 0 and TerrainCut.stats().remembered == 0) then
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
	world += 1 -- every queued or running geometry job is now stale
	table.clear(queue)
	table.clear(busy)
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
	table.clear(shapes)
	pieceCount = 0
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
	for i = #hiddenSkins, 1, -1 do
		local record = hiddenSkins[i]
		if record.part.Parent ~= nil then
			record.part.Transparency = record.transparency
		end
	end
	table.clear(hiddenSkins)
	table.clear(hiddenModels)
	table.clear(skinOf)
	floorRoot = nil
	restored += TerrainCut.restoreAll()
	Volcano.reset()
	return restored
end

----------------------------------------------------------------------------------------------------
-- Handler API (section 3.5)

local function onSlash(player: Player, a: any, b: any, c: any): (boolean, string?)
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
	local roll = validRoll(c)
	local origin = headPart.Position -- the server's head, never the client's claim
	local scan = newScan()
	local cuts, laneLen, normal = 0, SLASH.RangeStuds, ConvexSlice.blade(direction, roll)
	if scan then
		cuts, laneLen, normal = cutLane(origin, direction, SLASH.RangeStuds, SLASH.MaxCuts, roll, scan)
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
	-- Past the buildings: terrain and the volcano.
	local terrainHit: Vector3? = nil
	if scan then
		local okTerrain, hit = pcall(TerrainCut.slash, player, origin, direction, normal, laneLen)
		if okTerrain then
			terrainHit = hit
		else
			warn("[Creator] terrain cut failed: " .. tostring(hit))
		end
		local okVolcano, err = pcall(Volcano.onSlash, player, origin, direction, terrainHit, laneLen, scan.root)
		if not okVolcano then
			warn("[Creator] volcano failed: " .. tostring(err))
		end
	end
	ctx.fx("Slash", origin, direction, laneLen, normal, player.UserId)
	if cuts > 0 then
		ctx.audit(player, "slash", string.format("%d cut(s)", cuts))
	end
	return true, nil
end

function BuildingCut.init(context: Ctx)
	ctx = context
	getSnapshotFolder()
	local ok, service = pcall(function()
		return game:GetService("GeometryService")
	end)
	geometryService = if ok then service else nil
	if geometryService == nil then
		warn("[Creator] GeometryService unavailable: building cuts snap to the part's axes")
	end
	TerrainCut.init(context)
	Volcano.init(context)
end

function BuildingCut.start(_context: Ctx) end

function BuildingCut.onToggle(_player: Player, _toggleId: string, _on: boolean)
	-- BuildingSlash only unlocks the Slash action; buildings stay cut until Restore or a reset.
end

function BuildingCut.onAction(player: Player, actionId: string, a: any, b: any, c: any): (boolean, string?)
	if ctx == nil then
		return false, nil
	end
	if actionId == "Slash" then
		return onSlash(player, a, b, c)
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
