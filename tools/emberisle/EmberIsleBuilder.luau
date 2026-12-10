-- EmberIsleBuilder: builds the Ember Isle arena (map id "emberisle") as ServerStorage.CrosswireArenas.EmberIsle.
-- Runs in Studio edit mode through `node tools/emberisle/build_emberisle.mjs` (Studio MCP execute_luau), which
-- prepends SHELLS_JSON (tools/emberisle/shells.json) and LAYOUT_JSON (tools/emberisle/layout.json) and appends a
-- call to build(). Write the terrain first (`node tools/emberisle/write_terrain.mjs --clear`): this builder
-- flattens the ground under buildings, carves the tunnels and samples the ground for props.
--
-- Layers:
--   1. Gameplay shell: anchored Studio parts. Walls 1 stud thick, doorways at least 6 x 8, windows open, floors,
--      solid stairs (a visible wedge with step treads on it), roofs, parapets, the helipads. This is the only
--      collision and raycast geometry of a building. It looks finished on its own, so the map plays before any
--      mesh is imported.
--   2. Visual skin: the Tripo building meshes (fitted and cut in Blender, tools/blender/build_emberisle_kit.py)
--      cloned from ServerStorage.EmberIsleKit with CanCollide = false and CanQuery = false. Each skin is 2 studs
--      outside the shell and has the shell's openings cut through it (same shells.json), so a visible doorway is
--      a real doorway. Missing skins are skipped.
--   3. Props: Tripo props from ServerStorage.EmberIsleKit / ServerStorage.SharedKit. Cover props fall back to
--      Studio boxes of the same size when the kit is missing.
--
-- Template convention (normalize()): each template is a Model whose WorldPivot is the bottom centre of its
-- bounding box with identity rotation and its front facing world -Z (the pivot's LookVector). Placed with
-- CFrame.lookAt(base, base + front).
--
-- Coordinates: layout studs (+X east, +Z south, sea level Y = 0) offset by layout.origin (6000, 0, 0) so the
-- terrain never overlaps the arenas at the world origin. Building frames are axis aligned: a frame is a floor
-- centre c plus unit vectors fx (local +x) and fz (local +z = the front). The BLUE base is the RED base mirrored
-- across x = 0 (fz flipped, fx kept), so both sides play the same.

local ServerStorage = game:GetService("ServerStorage")
local HttpService = game:GetService("HttpService")
local Terrain = workspace.Terrain

local Builder = {}

local SHELLS = HttpService:JSONDecode(SHELLS_JSON)
local LAYOUT = HttpService:JSONDecode(LAYOUT_JSON)
local O = Vector3.new(LAYOUT.origin[1], LAYOUT.origin[2], LAYOUT.origin[3])
local T = 1 -- wall thickness
local Y = Vector3.yAxis

local S = {
	Concrete = { Color3.fromRGB(138, 136, 130), Enum.Material.Concrete },
	DarkConcrete = { Color3.fromRGB(86, 86, 88), Enum.Material.Concrete },
	Plinth = { Color3.fromRGB(96, 92, 88), Enum.Material.Slate },
	Floor = { Color3.fromRGB(112, 110, 106), Enum.Material.Concrete },
	Tile = { Color3.fromRGB(206, 196, 178), Enum.Material.Limestone },
	Asphalt = { Color3.fromRGB(52, 52, 56), Enum.Material.Asphalt },
	Steel = { Color3.fromRGB(104, 112, 118), Enum.Material.CorrodedMetal },
	Grate = { Color3.fromRGB(80, 86, 92), Enum.Material.DiamondPlate },
	Metal = { Color3.fromRGB(58, 62, 68), Enum.Material.Metal },
	Rail = { Color3.fromRGB(40, 42, 46), Enum.Material.Metal },
	Stucco = { Color3.fromRGB(226, 214, 190), Enum.Material.Plaster },
	Sand = { Color3.fromRGB(196, 176, 140), Enum.Material.Plaster },
	Terracotta = { Color3.fromRGB(176, 94, 62), Enum.Material.Brick },
	Wood = { Color3.fromRGB(120, 84, 56), Enum.Material.WoodPlanks },
	Rust = { Color3.fromRGB(112, 74, 54), Enum.Material.CorrodedMetal },
	Hazard = { Color3.fromRGB(242, 172, 30), Enum.Material.SmoothPlastic },
	HeliPad = { Color3.fromRGB(46, 48, 52), Enum.Material.Asphalt },
	White = { Color3.fromRGB(236, 236, 230), Enum.Material.SmoothPlastic },
	Pool = { Color3.fromRGB(60, 168, 196), Enum.Material.Glass },
	Lava = { Color3.fromRGB(255, 96, 18), Enum.Material.Neon },
	Lamp = { Color3.fromRGB(255, 226, 170), Enum.Material.Neon },
	Red = { Color3.fromRGB(214, 52, 44), Enum.Material.SmoothPlastic },
	Blue = { Color3.fromRGB(46, 120, 230), Enum.Material.SmoothPlastic },
	RedNeon = { Color3.fromRGB(255, 70, 52), Enum.Material.Neon },
	BlueNeon = { Color3.fromRGB(70, 150, 255), Enum.Material.Neon },
}

local ctx: any = nil

-- ---------------------------------------------------------------------------------------------------------
-- Basics
-- ---------------------------------------------------------------------------------------------------------
local function P(x: number, y: number, z: number): Vector3
	return O + Vector3.new(x, y, z)
end

local function folder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

local function part(parent: Instance, name: string, cf: CFrame, size: Vector3, style, opts: any?): BasePart
	local o = opts or {}
	local p: any = Instance.new(o.class or "Part")
	p.Name = name
	p.Anchored = true
	p.CanTouch = false
	p.Size = size
	p.CFrame = cf
	p.Color = style[1]
	p.Material = style[2]
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if o.shape then
		p.Shape = o.shape
	end
	if o.transparency then
		p.Transparency = o.transparency
	end
	if o.collide == false then
		p.CanCollide = false
	end
	if o.query == false then
		p.CanQuery = false
	end
	if o.shadow == false then
		p.CastShadow = false
	end
	p.Parent = parent
	ctx.parts += 1
	return p
end

-- Rectangle {a0, a1, b0, b1} minus holes (same form). Returns the remaining rectangles.
local function cut(r, holes)
	local pieces = { r }
	for _, h in holes do
		local nextPieces = {}
		for _, p in pieces do
			if h[1] >= p[2] or h[2] <= p[1] or h[3] >= p[4] or h[4] <= p[3] then
				table.insert(nextPieces, p)
			else
				local u0, u1 = math.max(h[1], p[1]), math.min(h[2], p[2])
				local v0, v1 = math.max(h[3], p[3]), math.min(h[4], p[4])
				if u0 > p[1] then
					table.insert(nextPieces, { p[1], u0, p[3], p[4] })
				end
				if u1 < p[2] then
					table.insert(nextPieces, { u1, p[2], p[3], p[4] })
				end
				if v0 > p[3] then
					table.insert(nextPieces, { u0, u1, p[3], v0 })
				end
				if v1 < p[4] then
					table.insert(nextPieces, { u0, u1, v1, p[4] })
				end
			end
		end
		pieces = nextPieces
	end
	local out = {}
	for _, p in pieces do
		if p[2] - p[1] > 0.05 and p[4] - p[3] > 0.05 then
			table.insert(out, p)
		end
	end
	return out
end

-- Frames ----------------------------------------------------------------------------------------------------
local function frame(x: number, z: number, floorY: number, front: Vector3, mirror: boolean?)
	local fz = front
	local fx = fz:Cross(Y) -- right-hand: local +x = front x up
	if mirror then
		fx = -fx
	end
	return { c = P(x, floorY, z), fx = fx, fz = fz, mirror = mirror == true }
end

local function W(F, x: number, y: number, z: number): Vector3
	return F.c + F.fx * x + Y * y + F.fz * z
end

-- Axis-aligned block between two local corners.
local function blk(parent: Instance, name: string, F, x0, x1, y0, y1, z0, z1, style, opts: any?): BasePart
	local a, b = W(F, x0, y0, z0), W(F, x1, y1, z1)
	local mn, mx = a:Min(b), a:Max(b)
	return part(parent, name, CFrame.new((mn + mx) / 2), mx - mn, style, opts)
end

-- Wall in the local x direction at depth z (u = x), with holes {u0, u1, v0, v1}.
local function wallX(parent, name, F, z, x0, x1, y0, y1, holes, style, opts: any?)
	for _, r in cut({ x0, x1, y0, y1 }, holes or {}) do
		blk(parent, name, F, r[1], r[2], r[3], r[4], z - T / 2, z + T / 2, style, opts)
	end
end

-- Wall in the local z direction at x (u = z).
local function wallZ(parent, name, F, x, z0, z1, y0, y1, holes, style, opts: any?)
	for _, r in cut({ z0, z1, y0, y1 }, holes or {}) do
		blk(parent, name, F, x - T / 2, x + T / 2, r[3], r[4], r[1], r[2], style, opts)
	end
end

-- Floor slab with its top at y, holes {x0, x1, z0, z1}.
local function slab(parent, name, F, y, x0, x1, z0, z1, holes, style, th: number?)
	local t = th or 1
	for _, r in cut({ x0, x1, z0, z1 }, holes or {}) do
		blk(parent, name, F, r[1], r[2], y - t, y, r[3], r[4], style)
	end
end

local function rail(parent, F, x0, x1, z0, z1, y, h: number?)
	blk(parent, "Rail", F, x0, x1, y, y + (h or 3.5), z0, z1, S.Rail)
end

-- Rails round a floor hole {x0, x1, z0, z1} at height y, leaving `open` ("z0" or "z1") free: the end where the
-- stair arrives.
local function holeRails(parent, F, hole, y, open: string)
	local x0, x1, z0, z1 = hole[1], hole[2], hole[3], hole[4]
	rail(parent, F, x0 - 0.5, x0, z0, z1, y)
	rail(parent, F, x1, x1 + 0.5, z0, z1, y)
	if open ~= "z0" then
		rail(parent, F, x0 - 0.5, x1 + 0.5, z0 - 0.5, z0, y)
	end
	if open ~= "z1" then
		rail(parent, F, x0 - 0.5, x1 + 0.5, z1, z1 + 0.5, y)
	end
end

-- Solid straight stair across x0..x1, from (zb, yb) up to (zt, yt): a visible collidable wedge plus step treads
-- (treads are visual and stop shots; the wedge is what you walk on, and it fills the space under the flight).
local function stair(parent: Instance, F, x0, x1, zb, zt, yb, yt, style)
	local f = Instance.new("Model")
	f.Name = "Stair"
	local rise = yt - yb
	local n = math.max(1, math.floor(rise + 0.5))
	local step = rise / n
	local dz = (zt - zb) / n
	for i = 1, n do
		local za, zc = zb + dz * (i - 1), zb + dz * i
		local top = yb + step * (i - 0.4)
		blk(f, "Tread", F, x0, x1, top - 0.6, top, math.min(za, zc), math.max(za, zc), style, { collide = false })
	end
	local bottom, topP = W(F, (x0 + x1) / 2, yb, zb), W(F, (x0 + x1) / 2, yt, zt)
	local flat = Vector3.new(topP.X - bottom.X, 0, topP.Z - bottom.Z)
	local run = flat.Magnitude
	local dir = flat.Unit
	local centre = Vector3.new((bottom.X + topP.X) / 2, (bottom.Y + topP.Y) / 2, (bottom.Z + topP.Z) / 2)
	part(f, "Ramp", CFrame.lookAt(centre, centre - dir), Vector3.new(math.abs(x1 - x0), rise, run), style, { class = "WedgePart" })
	f.Parent = parent
end

local function lamp(parent: Instance, pos: Vector3, range: number?, color: Color3?)
	local p = part(parent, "Lamp", CFrame.new(pos), Vector3.new(3, 0.3, 1.2), S.Lamp, { collide = false, query = false, shadow = false })
	local l = Instance.new("PointLight")
	-- Brightness 1.6 blew interiors out to flat cream in play (overlapping warm lamps on grey concrete).
	l.Range = (range or 22) * 0.85
	l.Brightness = 0.55
	l.Color = color or Color3.fromRGB(255, 220, 170)
	l.Shadows = false
	l.Parent = p
	ctx.lights += 1
	return p
end

-- Ground height (terrain only) at layout x, z.
local function groundAt(x: number, z: number): number?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { Terrain }
	params.IgnoreWater = false
	local hit = workspace:Raycast(P(x, 400, z), Vector3.new(0, -500, 0), params)
	return if hit then hit.Position.Y - O.Y else nil
end

-- Clear the terrain inside a building and give it a terrain foundation.
local function prepGround(F, x0, x1, z0, z1, margin: number, height: number)
	local a, b = W(F, x0 - margin, 0, z0 - margin), W(F, x1 + margin, 0, z1 + margin)
	local mn, mx = a:Min(b), a:Max(b)
	local cx, cz, sx, sz = (mn.X + mx.X) / 2, (mn.Z + mx.Z) / 2, mx.X - mn.X, mx.Z - mn.Z
	Terrain:FillBlock(CFrame.new(cx, F.c.Y + height / 2 + 0.5, cz), Vector3.new(sx, height, sz), Enum.Material.Air)
	Terrain:FillBlock(CFrame.new(cx, F.c.Y - 10, cz), Vector3.new(sx - 2, 20, sz - 2), Enum.Material.Concrete)
end

-- ---------------------------------------------------------------------------------------------------------
-- Kit templates
-- ---------------------------------------------------------------------------------------------------------
local function template(name: string): Instance?
	for _, f in { ctx.kit, ctx.shared } do
		if f then
			local t = f:FindFirstChild(name)
			if t then
				return t
			end
		end
	end
	ctx.missing[name] = true
	return nil
end

-- Invisible blockers for kit models that are placed non-solid. Their meshes keep CanCollide and CanQuery off,
-- because the Tripo meshes get poor collision hulls (a fitted CollisionFidelity came out as a thin slab), so
-- these boxes are what players bump into, stand on and shoot at. Each entry is { cx, cy, cz, sx, sy, sz, opts }
-- in the kit GLB's own space (glTF X, Y up, Z; origin at the bottom centre), read off the GLB with a voxel dump.
-- The imported templates are that space turned 180 degrees about Y, which addColliders applies.
-- opts.tilt pitches the box about X in degrees; opts.see lets shots through (chain link).
-- Doors and portals only get the frame, so tunnels stay open. Out-of-reach decor (cable_car) has none.
local COLLIDERS = {
	freight_lift = { { 0, 6.2, -1.6, 13.4, 16.4, 11.2 } },
	watchtower = { { -0.1, 9.25, -0.2, 14, 22.5, 15.6 }, { 0, 27.25, 0, 14.3, 4.5, 16.4 } },
	lava_channel = { { 0, 2.2, 0, 14.4, 8.4, 15.6 } },
	sulfur_rock = { { 0, 1.3, 0, 5.4, 4.6, 5 } },
	harbor_crane = {
		{ -12.8, 7, 0, 11, 14, 11 },
		{ 12.8, 7, 0, 11, 14, 11 },
		{ -12.8, 7, -28, 11, 14, 11 },
		{ 12.8, 7, -28, 11, 14, 11 },
		{ 2.2, 10, -43, 9, 20, 9 },
	},
	floodlight_tower = { { 0.2, 3, -0.4, 8, 8, 7 }, { 0.6, 15.5, -0.4, 3, 17, 3 }, { 0, 26.5, -0.1, 11.4, 5, 7.6 } },
	chain_fence = { { 0, 4.2, 0, 0.8, 8.4, 12, { see = true } } },
	street_lamp = { { 0, 1.5, -1.5, 3.2, 5, 3.6 }, { 0.1, 10, -1.5, 1.2, 12, 1.2 } },
	palm = { { 4.1, 7.5, -0.3, 2, 17, 2 } },
	patrol_boat = { { 0, 4.25, -1, 13.6, 8.5, 46 }, { -0.2, 13, -2.5, 9, 9, 14 } },
	blast_door = { { 0, 7, -0.75, 15.6, 14, 4 } },
	vault_door = { { 0, 4.9, 0, 13, 9.8, 6.4 } },
	beacon = { { 0, 4, 0, 2.4, 8, 3.6 } },
	planter = { { 0, 1.95, 0, 6, 3.9, 3 } },
	hydrant = { { 0, 1.25, 0, 1.4, 2.5, 1 } },
	traffic_cone = { { 0, 1.1, 0, 1.2, 2.2, 1.2 } },
	-- the opening is the tunnel's (20 wide, 16 high, centred); block the rock and lintel round it only
	tunnel_portal = { { -13.8, 7.5, 0, 7.2, 15, 10 }, { 13.8, 7.5, 0, 7.2, 15, 10 }, { 0, 19.1, 0, 28, 5, 9 } },
	-- station head: a deck sloping from 11 (Z +16) up to 14.5 (Z -8) where it meets the summit deck, one leg under
	-- it, the wheel run along the deck, the A-frame and the pipe on top
	pylon_top = {
		{ 0, 12.15, 4, 21, 1.2, 24.4, { tilt = 8.3 } },
		{ -1.5, 5.5, -4, 5, 11, 5 },
		{ 4.7, 16.6, -2, 4, 3.4, 12.5 },
		{ -1, 17, -3.5, 9, 5, 3 },
		{ -0.25, 20, -3.5, 11, 1.4, 1.4 },
	},
}

local function addColliders(m: Model, name: string)
	local list = COLLIDERS[name]
	if list == nil then
		return
	end
	local piv = m:GetPivot() * CFrame.Angles(0, math.pi, 0)
	for _, c in list do
		local o = c[7] or {}
		local cf = piv * CFrame.new(c[1], c[2], c[3])
		if o.tilt then
			cf *= CFrame.Angles(math.rad(o.tilt), 0, 0)
		end
		part(m, "Collider", cf, Vector3.new(c[4], c[5], c[6]), S.Concrete, { transparency = 1, shadow = false, query = not o.see })
	end
end

local function place(parent: Instance, name: string, cf: CFrame, solid: boolean): Model?
	local tpl = template(name)
	if tpl == nil then
		return nil
	end
	local m = tpl:Clone()
	m:PivotTo(cf)
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanTouch = false
			if not solid then
				d.CanCollide = false
				d.CanQuery = false
				d.CastShadow = d.CastShadow
			end
		end
	end
	if not solid then
		addColliders(m :: Model, name)
	end
	m.Parent = parent
	if solid then
		ctx.props += 1
	else
		ctx.skins += 1
	end
	return m :: Model
end

-- Skin for a building frame: base at the floor centre, front along fz.
local function skin(parent: Instance, name: string, F)
	return place(parent, name, CFrame.lookAt(F.c, F.c + F.fz), false)
end

-- Cover props keep a box stand-in when the kit is missing (sizes are the kit's: width x height x depth).
local FALLBACK = {
	jersey_barrier = { Vector3.new(9, 4.6, 2.5), S.Concrete },
	sandbags_crates = { Vector3.new(9, 4.5, 7), S.Sand },
	container_stack = { Vector3.new(40, 8.5, 9), { Color3.fromRGB(150, 62, 44), Enum.Material.CorrodedMetal } },
	fuel_tank = { Vector3.new(16, 11, 12.4), S.Steel },
	generator = { Vector3.new(10, 7.7, 6.8), { Color3.fromRGB(196, 150, 40), Enum.Material.Metal } },
	armored_truck = { Vector3.new(10, 9.8, 16), { Color3.fromRGB(110, 102, 80), Enum.Material.Metal } },
	cable_winch = { Vector3.new(14, 9.4, 12.2), S.Steel },
	road_barrier = { Vector3.new(8, 3.5, 1), S.Hazard },
	-- volcano interior cover (kit sizes from kit_report.json)
	wellhead = { Vector3.new(10.2, 9, 3.4), S.Steel },
	fan_generator = { Vector3.new(11.7, 11.4, 12), S.Steel },
	pipe_manifold = { Vector3.new(16, 9.4, 3.4), S.Steel },
	console = { Vector3.new(6, 5.1, 3.6), S.Metal },
}

local function prop(parent: Instance, name: string, x: number, z: number, yawDeg: number?, y: number?, solid: boolean?): Instance?
	local gy = y or groundAt(x, z) or 0
	local base = P(x, gy, z)
	local cf = CFrame.new(base) * CFrame.Angles(0, math.rad(yawDeg or 0), 0)
	local isSolid = if solid == nil then FALLBACK[name] ~= nil else solid
	local m = place(parent, name, cf, isSolid)
	if m == nil and FALLBACK[name] then
		local fb = FALLBACK[name]
		local p = part(parent, name, cf * CFrame.new(0, fb[1].Y / 2, 0), fb[1], fb[2])
		p:SetAttribute("Fallback", true)
		return p
	end
	return m
end

-- Swing gantry across a path: an A-frame at each end and a rusty pipe `height` above the ground at the middle,
-- running along yaw `alongDeg` (0 = +X, 90 = +Z). The pipe is only the look; the bar players grab is an
-- invisible, collidable cylinder on the same axis tagged "SwingBar" (src SwingController and the server check
-- read the tag). Players swing across the bar, so keep the ground on either side of it clear for about 5 studs.
local function swingGantry(parent: Instance, name: string, x: number, z: number, alongDeg: number, len: number, height: number)
	local g0 = groundAt(x, z) or 0
	local along = Vector3.new(math.cos(math.rad(alongDeg)), 0, math.sin(math.rad(alongDeg)))
	local side = Vector3.new(-along.Z, 0, along.X)
	local m = Instance.new("Model")
	m.Name = name
	local c = P(x, g0 + height, z)
	local axis = CFrame.lookAt(c, c + along) * CFrame.Angles(0, math.rad(90), 0) -- cylinder axis (local X) along the bar
	part(m, "Pipe", axis, Vector3.new(len + 2, 1.3, 1.3), S.Rust, { shape = Enum.PartType.Cylinder, collide = false, query = false })
	local bar = part(m, "SwingBar", axis, Vector3.new(len, 1, 1), S.Rust, { shape = Enum.PartType.Cylinder, transparency = 1, shadow = false })
	game:GetService("CollectionService"):AddTag(bar, "SwingBar")
	for _, k in { -1, 1 } do
		local apex = c + along * (k * len / 2) - Vector3.new(0, 0.4, 0)
		for _, s in { -1, 1 } do
			local fx, fz = apex.X - O.X + side.X * s * 3.5, apex.Z - O.Z + side.Z * s * 3.5
			local foot = P(fx, (groundAt(fx, fz) or g0) - 1, fz)
			local d = (foot - apex).Magnitude
			part(m, "Leg", CFrame.lookAt((apex + foot) / 2, foot), Vector3.new(0.8, 0.8, d), S.Rust)
		end
		local brace = apex - Vector3.new(0, height * 0.55, 0)
		part(m, "Brace", CFrame.lookAt(brace, brace + side), Vector3.new(0.5, 0.5, 3.5 * 0.55 * 2 + 0.5), S.Rust)
	end
	m.Parent = parent
	return bar
end

-- ---------------------------------------------------------------------------------------------------------
-- Shell from shells.json
-- ---------------------------------------------------------------------------------------------------------
-- Builds plinth, ground slab, the four exterior walls (full height, all floors' openings), the roof slab and
-- the parapet. Interiors are added by each building function. Returns the half sizes.
local function shell(parent: Instance, F, spec, style, opts: any)
	local hw, hd, roof = spec.w / 2, spec.d / 2, spec.roof
	local op = spec.openings
	local ys = 0.2 -- floor top above the terrain pad
	blk(parent, "Plinth", F, -hw - 1, hw + 1, -8, ys - 1, -hd - 1, hd + 1, S.Plinth)
	slab(parent, "Floor", F, ys, -hw, hw, -hd, hd, opts.groundHoles, opts.floorStyle or S.Floor)
	local walls = folder(parent, "Walls")
	local function shift(list)
		local out = {}
		for _, h in list or {} do
			table.insert(out, { h[1], h[2], h[3] + ys, h[4] + ys })
		end
		return out
	end
	wallX(walls, "Front", F, hd - T / 2, -hw, hw, ys, roof, shift(op.front), style)
	wallX(walls, "Back", F, -hd + T / 2, -hw, hw, ys, roof, shift(op.back), style)
	wallZ(walls, "Left", F, -hw + T / 2, -hd + T, hd - T, ys, roof, shift(op.left), style)
	wallZ(walls, "Right", F, hw - T / 2, -hd + T, hd - T, ys, roof, shift(op.right), style)
	slab(parent, "Roof", F, roof, -hw, hw, -hd, hd, opts.roofHoles, opts.roofStyle or S.DarkConcrete)
	local ph = opts.parapet or 3.5
	if ph > 0 then
		local trim = opts.trim or S.DarkConcrete
		wallX(walls, "Parapet", F, hd - T / 2, -hw, hw, roof, roof + ph, {}, trim)
		wallX(walls, "Parapet", F, -hd + T / 2, -hw, hw, roof, roof + ph, {}, trim)
		wallZ(walls, "Parapet", F, -hw + T / 2, -hd + T, hd - T, roof, roof + ph, {}, trim)
		wallZ(walls, "Parapet", F, hw - T / 2, -hd + T, hd - T, roof, roof + ph, {}, trim)
	end
	-- Door frames in the accent colour (thin, inside the wall plane so the skin covers them from outside).
	if opts.accent then
		for face, list in op do
			for _, h in list do
				if h[3] == 0 and h[2] - h[1] >= 6 then
					if face == "front" or face == "back" then
						local z = if face == "front" then hd - T / 2 else -hd + T / 2
						blk(walls, "DoorFrame", F, h[1], h[2], h[4] + ys, h[4] + ys + 0.6, z - 0.6, z + 0.6, opts.accent, { collide = false })
					else
						local x = if face == "right" then hw - T / 2 else -hw + T / 2
						blk(walls, "DoorFrame", F, x - 0.6, x + 0.6, h[4] + ys, h[4] + ys + 0.6, h[1], h[2], opts.accent, { collide = false })
					end
				end
			end
		end
	end
	return hw, hd, ys
end

-- ---------------------------------------------------------------------------------------------------------
-- Team bases (RED west, BLUE east, mirrored)
-- ---------------------------------------------------------------------------------------------------------
local function buildBase(parent: Instance, spawns: Folder, team: string)
	local red = team == "Red"
	local pad = if red then LAYOUT.pads[1] else LAYOUT.pads[2]
	local F = frame(pad.c[1], pad.c[2], pad.h, if red then Vector3.xAxis else -Vector3.xAxis, not red)
	local m = Instance.new("Model")
	m.Name = team .. "Base"
	local spec = SHELLS.red_base
	local accent = if red then S.Red else S.Blue
	local neon = if red then S.RedNeon else S.BlueNeon
	prepGround(F, -spec.w / 2, spec.w / 2, -spec.d / 2 - 44, spec.d / 2, 6, 60)
	local up = 14.2
	local roof = spec.roof
	local sHole1 = { 36.5, 43.5, -21, 0.5 }
	local sHole2 = { -43.5, -36.5, -21, 0.5 }
	local rHole = { -3.5, 3.5, -1.5, 20.5 }
	local hw, hd, ys = shell(m, F, spec, S.Concrete, {
		accent = accent,
		roofHoles = { rHole },
		parapet = 3.5,
	})
	local inner = folder(m, "Interior")
	-- Upper floor.
	slab(inner, "UpperFloor", F, up, -hw + T, hw - T, -hd + T, hd - T, { sHole1, sHole2 }, S.Floor)
	-- Stairs: ground -> upper at both ends, upper -> roof in the middle.
	stair(inner, F, 37, 43, -21, 0, ys, up, S.DarkConcrete)
	stair(inner, F, -43, -37, -21, 0, ys, up, S.DarkConcrete)
	stair(inner, F, -3, 3, 20, -1, up, roof, S.DarkConcrete)
	holeRails(inner, F, sHole1, up, "z1")
	holeRails(inner, F, sHole2, up, "z1")
	-- Partitions (ground and upper) with doorways.
	for _, x in { -16, 16 } do
		wallZ(inner, "Partition", F, x, -hd + T, hd - T, ys, up - 1, { { -4, 4, ys, ys + 9 }, { 12, 18, ys, ys + 8 } }, S.Stucco)
		wallZ(inner, "Partition", F, x, -hd + T, hd - T, up, roof - 1, { { -4, 4, up, up + 9 }, { -18, -12, up, up + 8 } }, S.Stucco)
	end
	-- Roof: rails round the stair hole, the helipad, a flag and the antenna.
	local top = folder(m, "Roof")
	rail(top, F, -3.5, -3, -1.5, 20.5, roof)
	rail(top, F, 3, 3.5, -1.5, 20.5, roof)
	rail(top, F, -3.5, 3.5, 20, 20.5, roof)
	local pc = W(F, 0, roof + 0.1, -12)
	part(top, "Helipad", CFrame.new(pc) * CFrame.Angles(0, 0, math.rad(90)), Vector3.new(0.2, 19, 19), S.HeliPad, { shape = Enum.PartType.Cylinder })
	part(top, "HelipadRing", CFrame.new(pc + Y * 0.02) * CFrame.Angles(0, 0, math.rad(90)), Vector3.new(0.2, 19.6, 19.6), S.Hazard, { shape = Enum.PartType.Cylinder, collide = false })
	part(top, "Helipad", CFrame.new(pc + Y * 0.06) * CFrame.Angles(0, 0, math.rad(90)), Vector3.new(0.2, 18, 18), S.HeliPad, { shape = Enum.PartType.Cylinder, collide = false })
	-- "H"
	blk(top, "H", F, -4, -2.6, roof + 0.18, roof + 0.3, -17, -7, S.White, { collide = false, query = false })
	blk(top, "H", F, 2.6, 4, roof + 0.18, roof + 0.3, -17, -7, S.White, { collide = false, query = false })
	blk(top, "H", F, -2.6, 2.6, roof + 0.18, roof + 0.3, -12.7, -11.3, S.White, { collide = false, query = false })
	blk(top, "FlagPole", F, -42.5, -41.5, roof, roof + 20, 19.5, 20.5, S.Metal, { collide = false })
	blk(top, "Flag", F, -41.5, -33.5, roof + 14, roof + 19, 19.8, 20.2, accent, { collide = false, query = false })
	blk(top, "Antenna", F, 40, 42, roof, roof + 14, -20, -18, S.Metal, { collide = false })
	part(top, "Beacon", CFrame.new(W(F, 41, roof + 14.8, -19)), Vector3.new(1.4, 1.4, 1.4), neon, { collide = false, query = false, shape = Enum.PartType.Ball })
	-- Team accents: neon strip above the main entrance, team floor lines, lamps.
	blk(inner, "Strip", F, -8, 8, ys + 11, ys + 11.6, hd - 1.6, hd - 1.1, neon, { collide = false, query = false })
	for _, z in { -12, 4, 16 } do
		for _, x in { -32, 0, 32 } do
			lamp(inner, W(F, x, up - 1.2, z))
			lamp(inner, W(F, x, roof - 1.2, z))
		end
	end
	blk(inner, "TeamLine", F, -15, 15, ys, ys + 0.05, 9, 10, accent, { collide = false, query = false })
	-- Cover inside: crates / sandbags in the side rooms (fall back to boxes).
	prop(inner, "sandbags_crates", W(F, 28, 0, 14).X - O.X, W(F, 28, 0, 14).Z - O.Z, if red then 90 else -90, F.c.Y + ys)
	prop(inner, "sandbags_crates", W(F, -28, 0, 14).X - O.X, W(F, -28, 0, 14).Z - O.Z, if red then 90 else -90, F.c.Y + ys)
	skin(m, if red then "red_base" else "blue_base", F)
	-- Spawn yard behind the base: low walls on both sides, two exits (round each end of the base) screened from
	-- the front by the building itself, plus the two back doors into it.
	local yard = folder(m, "SpawnYard")
	blk(yard, "Yard", F, -40, 40, -6, ys, -hd - 40, -hd, S.Floor)
	wallZ(yard, "YardWall", F, -40.5, -hd - 40, -hd - 8, ys, ys + 5, {}, S.DarkConcrete)
	wallZ(yard, "YardWall", F, 40.5, -hd - 40, -hd - 8, ys, ys + 5, {}, S.DarkConcrete)
	wallX(yard, "YardWall", F, -hd - 40.5, -40.5, 40.5, ys, ys + 5, {}, S.DarkConcrete)
	for i = 0, 7 do
		local x = -28 + i * 8
		local p = W(F, x, ys, -hd - 22)
		local sp = Instance.new("SpawnLocation")
		sp.Name = team .. "Spawn" .. (i + 1)
		sp.Anchored = true
		sp.Size = Vector3.new(6, 0.4, 6)
		sp.CFrame = CFrame.lookAt(p + Y * 0.2, p + Y * 0.2 + F.fz)
		sp.Neutral = false
		sp.TeamColor = BrickColor.new(if red then "Deep orange" else "Teal")
		sp.Color = accent[1]
		sp.Material = Enum.Material.SmoothPlastic
		sp.Duration = 0
		sp.CanTouch = false
		sp.Transparency = 0.5
		sp.Parent = spawns
		ctx.parts += 1
	end
	lamp(yard, W(F, -20, ys + 6, -hd - 8))
	lamp(yard, W(F, 20, ys + 6, -hd - 8))
	-- Outside the front: barriers, a parked truck and a floodlight (props only, cover falls back to boxes).
	local fx, fz = function(x, z)
		return W(F, x, 0, z).X - O.X
	end, function(x, z)
		return W(F, x, 0, z).Z - O.Z
	end
	for _, s in { { -20, hd + 14, 0 }, { 20, hd + 14, 0 }, { -54, 0, 90 }, { 54, 0, 90 } } do
		local yaw = if red then s[3] + 90 else s[3] - 90
		prop(m, "jersey_barrier", fx(s[1], s[2]), fz(s[1], s[2]), yaw, F.c.Y + ys)
	end
	prop(m, "armored_truck", fx(-56, 24), fz(-56, 24), if red then 0 else 180, F.c.Y + ys)
	prop(m, "floodlight_tower", fx(56, hd + 6), fz(56, hd + 6), if red then 90 else -90, F.c.Y + ys, false)
	prop(m, "generator", fx(48, -hd - 6), fz(48, -hd - 6), 0, F.c.Y + ys)
	m.Parent = parent
end

-- ---------------------------------------------------------------------------------------------------------
-- Relay island station (part built, no skin)
-- ---------------------------------------------------------------------------------------------------------
local function buildRelay(parent: Instance)
	local F = frame(0, 62, 20, Vector3.zAxis)
	local m = Instance.new("Model")
	m.Name = "RelayStation"
	local spec = {
		w = 40, d = 30, roof = 24.2,
		openings = {
			front = { { -3, 3, 0, 8 }, { -16, -10, 4, 7 }, { 10, 16, 4, 7 }, { -16, -10, 16, 19 }, { -3, 3, 16, 19 }, { 10, 16, 16, 19 } },
			back = { { -3, 3, 0, 8 }, { -16, -10, 16, 19 }, { 10, 16, 16, 19 } },
			left = { { -4, 4, 0, 9 }, { -10, -6, 16, 19 }, { 6, 10, 16, 19 } },
			right = { { -4, 4, 0, 9 }, { -10, -6, 16, 19 }, { 6, 10, 16, 19 } },
		},
	}
	prepGround(F, -20, 20, -15, 15, 4, 50)
	local up = 12.2
	local roof = spec.roof
	local h1 = { 10.5, 16.5, -12, 6.5 }
	local h2 = { -16.5, -10.5, -12.5, 6 }
	local hw, hd, ys = shell(m, F, spec, S.Steel, { roofHoles = { h2 }, parapet = 3.5, accent = S.Hazard, trim = S.Hazard })
	local inner = folder(m, "Interior")
	slab(inner, "UpperFloor", F, up, -hw + T, hw - T, -hd + T, hd - T, { h1 }, S.Grate)
	stair(inner, F, 11, 16, -12, 6, ys, up, S.Metal)
	stair(inner, F, -16, -11, 6, -12, up, roof, S.Metal)
	holeRails(inner, F, h1, up, "z1")
	rail(m, F, -16.5, -16, -12.5, 6, roof)
	rail(m, F, -11, -10.5, -12.5, 6, roof)
	rail(m, F, -16.5, -10.5, 5.5, 6, roof)
	-- Consoles on the ground floor (cover), lamps, the relay mast (decorative, not climbable).
	blk(inner, "Console", F, -6, 6, ys, ys + 3.5, -2, 2, S.Metal)
	for _, x in { -10, 0, 10 } do
		lamp(inner, W(F, x, up - 1.2, 0), 20, Color3.fromRGB(255, 170, 120))
		lamp(inner, W(F, x, roof - 1.2, 0), 20, Color3.fromRGB(255, 170, 120))
	end
	for i = 0, 5 do
		local h = roof + i * 6
		local w = 4 - i * 0.5
		blk(m, "Mast", F, 8 - w / 2, 8 + w / 2, h, h + 6, 6 - w / 2, 6 + w / 2, S.Steel, { collide = false, transparency = 0.15 })
	end
	part(m, "MastBeacon", CFrame.new(W(F, 8, roof + 37, 6)), Vector3.new(1.6, 1.6, 1.6), S.RedNeon, { collide = false, query = false, shape = Enum.PartType.Ball })
	-- Island cover outside (props, boxes when missing).
	for _, s in { { -34, -10, 0 }, { 34, -10, 0 }, { -34, 18, 90 }, { 34, 18, 90 }, { 0, -32, 0 }, { 0, 32, 0 } } do
		prop(m, "sandbags_crates", s[1], 62 + s[2], s[3], 20.2)
	end
	prop(m, "generator", -26, 40, 0, 20.2)
	prop(m, "fuel_tank", 26, 40, 0, 20.2)
	prop(m, "floodlight_tower", -40, 88, 45, 20.2, false)
	prop(m, "floodlight_tower", 40, 88, -45, 20.2, false)
	m.Parent = parent
end

-- ---------------------------------------------------------------------------------------------------------
-- Warehouse (port)
-- ---------------------------------------------------------------------------------------------------------
local function buildWarehouse(parent: Instance)
	local F = frame(-395, -115, 6, -Vector3.zAxis)
	local m = Instance.new("Model")
	m.Name = "Warehouse"
	local spec = SHELLS.warehouse
	prepGround(F, -spec.w / 2, spec.w / 2, -spec.d / 2, spec.d / 2, 6, 60)
	local hw, hd, ys = shell(m, F, spec, S.Steel, { parapet = 0, accent = S.Hazard })
	local inner = folder(m, "Interior")
	-- Mezzanine along the back wall, two stairs up to it from the front.
	local mz = 12.2
	slab(inner, "Mezzanine", F, mz, -hw + T, hw - T, -hd + T, -10, {}, S.Grate)
	stair(inner, F, 30, 36, 8, -10, ys, mz, S.Metal)
	stair(inner, F, -36, -30, 8, -10, ys, mz, S.Metal)
	rail(inner, F, -hw + T, -36, -10.5, -10, mz)
	rail(inner, F, -30, 30, -10.5, -10, mz)
	rail(inner, F, 36, hw - T, -10.5, -10, mz)
	for _, x in { -30, -10, 10, 30 } do
		blk(inner, "Column", F, x - 0.6, x + 0.6, ys, mz - 1, -10.6, -9.4, S.Metal)
		lamp(inner, W(F, x, spec.roof - 1.2, 8), 26)
		lamp(inner, W(F, x, mz - 1.2, -16), 18)
	end
	-- Floor cover: crate stacks and a container.
	for _, s in { { -18, 4, 0 }, { 0, 12, 90 }, { 18, 4, 0 }, { -8, -2, 0 }, { 8, -2, 0 } } do
		local p = W(F, s[1], 0, s[2])
		prop(inner, "sandbags_crates", p.X - O.X, p.Z - O.Z, s[3], F.c.Y + ys)
	end
	blk(inner, "Container", F, -34, -22, ys, ys + 8.5, -6, 4, { Color3.fromRGB(46, 92, 140), Enum.Material.CorrodedMetal })
	skin(m, "warehouse", F)
	m.Parent = parent
end

-- ---------------------------------------------------------------------------------------------------------
-- Resort (lobby + upper floor + roof terrace)
-- ---------------------------------------------------------------------------------------------------------
local function buildResort(parent: Instance)
	local F = frame(365, -185, 10, Vector3.zAxis)
	local m = Instance.new("Model")
	m.Name = "Resort"
	local spec = SHELLS.resort_villa
	prepGround(F, -spec.w / 2, spec.w / 2, -spec.d / 2, spec.d / 2 + 18, 4, 60)
	local up = 14.2
	local roof = spec.roof
	local s1 = { -28.5, -21.5, -9, 12.5 }
	local s2 = { 21.5, 28.5, -12.5, 9 }
	local hw, hd, ys = shell(m, F, spec, S.Stucco, { roofHoles = { s2 }, parapet = 3, accent = S.Terracotta, trim = S.Terracotta, floorStyle = S.Tile })
	local inner = folder(m, "Interior")
	slab(inner, "UpperFloor", F, up, -hw + T, hw - T, -hd + T, hd - T, { s1 }, S.Wood)
	stair(inner, F, -28, -22, 12, -9, ys, up, S.Tile)
	stair(inner, F, 22, 28, -12, 9, up, roof, S.Tile)
	holeRails(inner, F, s1, up, "z0")
	rail(m, F, 21, 21.5, -12.5, 9, roof)
	rail(m, F, 28.5, 29, -12.5, 9, roof)
	rail(m, F, 21, 29, -13, -12.5, roof)
	-- Lobby: reception desk, columns, sofas.
	blk(inner, "Reception", F, -8, 8, ys, ys + 3.6, -10, -7, S.Wood)
	for _, x in { -14, 14 } do
		for _, z in { -6, 8 } do
			blk(inner, "Column", F, x - 1, x + 1, ys, up - 1, z - 1, z + 1, S.Stucco)
		end
	end
	blk(inner, "Sofa", F, -6, 6, ys, ys + 2.6, 6, 9, { Color3.fromRGB(150, 60, 50), Enum.Material.Fabric })
	-- Upper floor: guest rooms along the back.
	wallX(inner, "Partition", F, -4, -21, 21, up, roof - 1, { { -18, -12, up, up + 8 }, { 0, 6, up, up + 8 } }, S.Stucco)
	wallZ(inner, "Partition", F, -4, -hd + T, -4, up, roof - 1, {}, S.Stucco)
	for _, x in { -18, 0, 16 } do
		lamp(inner, W(F, x, up - 1.2, 2), 24)
		lamp(inner, W(F, x, roof - 1.2, 4), 20)
	end
	-- Pool terrace in front (the resort's look; the pool is shallow and walkable).
	blk(m, "Terrace", F, -hw - 1, hw + 1, -6, ys, hd, hd + 18, S.Tile)
	blk(m, "Pool", F, -18, 4, ys - 0.1, ys + 0.05, hd + 4, hd + 14, S.Pool, { collide = false })
	for _, x in { -30, 30 } do
		local p = W(F, x, 0, hd + 14)
		prop(m, "palm", p.X - O.X, p.Z - O.Z, x, F.c.Y + ys, false)
	end
	skin(m, "resort_villa", F)
	m.Parent = parent
end

-- ---------------------------------------------------------------------------------------------------------
-- Town houses
-- ---------------------------------------------------------------------------------------------------------
local function buildHouse(parent: Instance, name: string, x: number, z: number, front: Vector3)
	local spec = SHELLS.town_house
	-- The town pad is flat at Y 12 in the heightmap. A live terrain raycast here drifted up on every rebuild,
	-- because prepGround raises the terrain under the house (12 -> 14 -> 18).
	local floorY = 12
	local F = frame(x, z, floorY, front)
	local m = Instance.new("Model")
	m.Name = name
	prepGround(F, -spec.w / 2, spec.w / 2, -spec.d / 2, spec.d / 2, 3, 50)
	local up = 12.2
	local roof = spec.roof
	-- The ground stair is 10 wide, lands 4.5 studs from the back wall and has one rail (the room side; the outer
	-- wall guards the other). Narrower versions (5-8 wide, rails both sides, 2.5-stud landing) only worked in some
	-- houses: the navmesh path hugged the ramp's room-side edge and the climber's shoulders hit the upper floor.
	local s1 = { 4.5, 15.5, -6.5, 10 }
	-- Roof access is a stair along the left wall, arriving at the back of the roof. (It was a ladder through a
	-- roof hatch. Playtests showed neither pathfinding nor a real character could use it, so bots never went up.)
	local s2 = { -15.5, -8.5, -6.5, 10 }
	local hw, hd, ys = shell(m, F, spec, S.Sand, { roofHoles = { s2 }, parapet = 3, accent = S.Terracotta, trim = S.Terracotta })
	local inner = folder(m, "Interior")
	slab(inner, "UpperFloor", F, up, -hw + T, hw - T, -hd + T, hd - T, { s1 }, S.Wood)
	stair(inner, F, 5, 15, 9, -6.5, ys, up, S.Wood)
	rail(inner, F, 4, 4.5, -6.5, 10.5, up)
	rail(inner, F, 4, 15.5, 10, 10.5, up)
	stair(inner, F, -15, -9, 9, -6.5, up, roof, S.Wood)
	-- Roof rails round the stairwell: the front edge and the front half of the +x side. The back end (arrival)
	-- and the back half of the +x side stay open.
	rail(m, F, -15.5, -8, 10, 10.5, roof, 2.5)
	rail(m, F, -8.5, -8, 1, 10.5, roof, 2.5)
	wallZ(inner, "Partition", F, 0, -hd + T, hd - T, ys, up - 1, { { -4, 2, ys, ys + 8 } }, S.Stucco)
	-- Upper partition door at the back, beside the stair landing (the strip beside the stairwell is too narrow).
	wallZ(inner, "Partition", F, 0, -hd + T, hd - T, up, roof - 1, { { -10.5, -4.5, up, up + 8 } }, S.Stucco)
	blk(inner, "Table", F, -9, -3, ys, ys + 3, 2, 6, S.Wood)
	lamp(inner, W(F, -8, up - 1.2, 0))
	lamp(inner, W(F, 8, up - 1.2, 0))
	lamp(inner, W(F, -8, roof - 1.2, 0))
	lamp(inner, W(F, 8, roof - 1.2, 0))
	skin(m, "town_house", F)
	m.Parent = parent
end

-- ---------------------------------------------------------------------------------------------------------
-- Bridges
-- ---------------------------------------------------------------------------------------------------------
local function buildBridge(parent: Instance, b)
	local f = folder(parent, b.id)
	local A, B = P(b.a[1], b.a[3], b.a[2]), P(b.b[1], b.b[3], b.b[2])
	local flat = Vector3.new(B.X - A.X, 0, B.Z - A.Z)
	local L = flat.Magnitude
	local n = math.ceil(L / 8)
	local w = b.w
	local function at(t: number): Vector3
		return A:Lerp(B, t) + Y * (b.arch * 4 * t * (1 - t)) + Y * 0.3
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { Terrain }
	for i = 1, n do
		local p0, p1 = at((i - 1) / n), at(i / n)
		local mid, seg = (p0 + p1) / 2, p1 - p0
		local len = seg.Magnitude
		local cf = CFrame.lookAt(mid, mid + seg)
		Terrain:FillBlock(cf * CFrame.new(0, 7, 0), Vector3.new(w + 4, 14, len + 1), Enum.Material.Air)
		part(f, "Deck", cf * CFrame.new(0, -0.7, 0), Vector3.new(w, 1.4, len + 0.25), S.Asphalt)
		part(f, "Kerb", cf * CFrame.new(-(w / 2 - 0.6), 0.2, 0), Vector3.new(1.2, 0.4, len + 0.25), S.Concrete, { collide = false })
		part(f, "Kerb", cf * CFrame.new(w / 2 - 0.6, 0.2, 0), Vector3.new(1.2, 0.4, len + 0.25), S.Concrete, { collide = false })
		part(f, "Parapet", cf * CFrame.new(-(w / 2 + 0.4), 1.2, 0), Vector3.new(0.8, 3.8, len + 0.25), S.Concrete)
		part(f, "Parapet", cf * CFrame.new(w / 2 + 0.4, 1.2, 0), Vector3.new(0.8, 3.8, len + 0.25), S.Concrete)
		part(f, "Girder", cf * CFrame.new(0, -2.6, 0), Vector3.new(w - 4, 2.4, len + 0.25), S.Steel, { collide = false })
	end
	-- Piers every ~32 studs where the deck is over water or low ground.
	local yawCf = CFrame.lookAt(Vector3.zero, flat.Unit)
	local count = math.max(1, math.floor(L / 32))
	for i = 1, count do
		local t = i / (count + 1)
		local p = at(t)
		local hit = workspace:Raycast(p + Y * -2, Vector3.new(0, -120, 0), params)
		local bottom = if hit then hit.Position.Y - 4 else O.Y - 40
		local top = p.Y - 3.6
		if top - bottom > 4 then
			local c = Vector3.new(p.X, (top + bottom) / 2, p.Z)
			part(f, "Pier", CFrame.new(c) * yawCf.Rotation, Vector3.new(w - 6, top - bottom, 4), S.Concrete)
			lamp(f, Vector3.new(p.X, p.Y + 5.2, p.Z) + yawCf.RightVector * (w / 2 + 0.4), 26)
		end
	end
	-- Cover on the deck: jersey barriers alternating sides at 1/3 and 2/3 (wide bridges only).
	if w >= 20 then
		for k, t in { 0.33, 0.66 } do
			local p = at(t)
			local side = if k == 1 then -1 else 1
			local q = p + yawCf.RightVector * (side * (w / 2 - 4)) - O
			prop(f, "jersey_barrier", q.X, q.Z, math.deg(math.atan2(-flat.Unit.Z, flat.Unit.X)), p.Y)
		end
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- Tunnels
-- ---------------------------------------------------------------------------------------------------------
local function buildTunnel(parent: Instance, t, ya: number, yb: number)
	local f = folder(parent, t.id)
	local A, B = P(t.a[1], ya, t.a[2]), P(t.b[1], yb, t.b[2])
	local flat = Vector3.new(B.X - A.X, 0, B.Z - A.Z)
	local dir = flat.Unit
	-- Extend 6 studs past each mouth so the floor meets the ground.
	A -= dir * 6
	B += dir * 6
	local L = (Vector3.new(B.X, 0, B.Z) - Vector3.new(A.X, 0, A.Z)).Magnitude
	local n = math.ceil(L / 12)
	local w, h = t.w, t.h
	for i = 1, n do
		local p0, p1 = A:Lerp(B, (i - 1) / n), A:Lerp(B, i / n)
		local mid, seg = (p0 + p1) / 2, p1 - p0
		local len = seg.Magnitude
		local cf = CFrame.lookAt(mid, mid + seg)
		Terrain:FillBlock(cf * CFrame.new(0, h / 2, 0), Vector3.new(w + 2, h + 1, len + 0.5), Enum.Material.Air)
		part(f, "Road", cf * CFrame.new(0, -0.6, 0), Vector3.new(w + 2, 1.2, len + 0.3), S.Asphalt)
		part(f, "Wall", cf * CFrame.new(-(w / 2 + 0.6), h / 2, 0), Vector3.new(1.2, h, len + 0.3), S.DarkConcrete)
		part(f, "Wall", cf * CFrame.new(w / 2 + 0.6, h / 2, 0), Vector3.new(1.2, h, len + 0.3), S.DarkConcrete)
		part(f, "Ceiling", cf * CFrame.new(0, h + 0.6, 0), Vector3.new(w + 2.4, 1.2, len + 0.3), S.DarkConcrete)
		part(f, "Kerb", cf * CFrame.new(-(w / 2 - 1), 0.25, 0), Vector3.new(2, 0.5, len + 0.3), S.Concrete, { collide = false })
		part(f, "Kerb", cf * CFrame.new(w / 2 - 1, 0.25, 0), Vector3.new(2, 0.5, len + 0.3), S.Concrete, { collide = false })
		if i % 2 == 0 then
			local l = part(f, "LightStrip", cf * CFrame.new(0, h - 0.1, 0), Vector3.new(1.2, 0.2, 6), S.Lamp, { collide = false, query = false, shadow = false })
			local pl = Instance.new("PointLight")
			pl.Range = 24
			pl.Brightness = 1.8
			pl.Color = Color3.fromRGB(255, 200, 140)
			pl.Parent = l
			ctx.lights += 1
		end
	end
	-- Portals (collidable frame always; the Tripo portal skin round it when imported).
	for _, mouth in { { A, -dir }, { B, dir } } do
		local p, out = mouth[1], mouth[2]
		local cf = CFrame.lookAt(p, p + out)
		part(f, "PortalLintel", cf * CFrame.new(0, h + 2.2, 0), Vector3.new(w + 8, 4.4, 3), S.Concrete)
		part(f, "PortalPillar", cf * CFrame.new(-(w / 2 + 2), h / 2 + 1, 0), Vector3.new(4, h + 2, 3), S.Concrete)
		part(f, "PortalPillar", cf * CFrame.new(w / 2 + 2, h / 2 + 1, 0), Vector3.new(4, h + 2, 3), S.Concrete)
		part(f, "PortalStripe", cf * CFrame.new(0, h + 0.4, -1.55), Vector3.new(w, 0.8, 0.1), S.Hazard, { collide = false, query = false })
		place(f, "tunnel_portal", cf * CFrame.new(0, -0.2, -1), false)
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- Volcano (pool, flows, plume, lava damage) and dressing
-- ---------------------------------------------------------------------------------------------------------
-- Lava flow centreline (layout X, Z) from inside the crater rim outward. Mirrors flow_path() in terrain_gen.py,
-- which carves the channel and paints it CrackedLava, so keep the two in step.
local function flowPath(v, fl): { Vector2 }
	local pts = {}
	local r = v.crater_r - 6
	while r <= fl["end"] do
		local ang = math.rad(fl.a + fl.amp * math.sin(r / fl.period + fl.phase))
		table.insert(pts, Vector2.new(v.c[1] + math.cos(ang) * r, v.c[2] + math.sin(ang) * r))
		r += 6
	end
	return pts
end

local function emitter(parent: Instance, name: string, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = name
	for k, val in props do
		(e :: any)[k] = val
	end
	e.Parent = parent
	return e
end

local function seq(...: number): NumberSequence
	local a = { ... }
	local keys = {}
	for i = 1, #a, 2 do
		table.insert(keys, NumberSequenceKeypoint.new(a[i], a[i + 1]))
	end
	return NumberSequence.new(keys)
end

-- The terrain (terrain_gen.py) makes the cone, the raised rim, the flat crater floor, the lava channels and the
-- basalt-to-green material gradient. This adds what terrain cannot: the glowing pool and flow surfaces (Neon,
-- visual only), two warm lights, a slow ash plume, embers and heat haze, and the LavaDamage script.
--
-- The volcano can be climbed (Humanoid slopes allow it), so the lava hurts instead of being walled off: the pool
-- is deadly (LavaDps 250, under half a second) and the flows burn (LavaDps 60, about 2 seconds). Phone budget:
-- 2 lights, 4 particle emitters (about 15 particles a second in all), about 40 flow parts.
local LAVA_HOT = { Color3.fromRGB(255, 118, 24), Enum.Material.Neon }
local LAVA_POOL_DPS, LAVA_FLOW_DPS = 250, 60

-- ---------------------------------------------------------------------------------------------------------
-- Volcano interior: a cave carved into the cone with three levels (owner request 2026-12-09)
-- ---------------------------------------------------------------------------------------------------------
-- Cave-local coordinates: u = x - volcano.c.x, w = z - volcano.c.z, y = layout height. The cave is an ellipse
-- (semi-axes CAVE_A along x, CAVE_B along z) so it has no thin-roofed corners; its ceiling domes from 72 in the
-- middle to 60 at the ends, which leaves 40+ studs of rock under the slopes and 37 under the crater floor.
--   L1 (y 12): two rock floors split by a lava chasm (LavaDps 250) with a plank bridge; the west mine tunnel
--              (from the north road) and the east blast-door tunnel (toward the resort) arrive here.
--   L2 (y 30): west deck with the control room, east deck with crates, two catwalks across the chasm.
--   L3 (y 48): turbine hall deck in the middle of the dome.
-- Stairs: one flight L1->L2 and one L2->L3 per side (point-symmetric, so RED's west and BLUE's east play the
-- same). A caged lift (VolcanoLift script) runs L1 -> L2 -> L3 -> the summit station on the south flank and
-- back. Every room has at least two ways out; the longest sightline inside is about 60 studs.
-- Bots: everything but the lift is on the navmesh (stair landings 8+ studs from the rock).
local CAVE_A, CAVE_B = 72, 52 -- (owner page: 150 x 110 x 60; the vault reaches 60 in the middle)
local CAVE_FLOOR, L2Y, L3Y, SUMMIT_Y = 12, 30, 48, 122
local CHASM = 9 -- half-width of the chasm across the middle of L1
local LIFT = { u0 = 16, u1 = 24, w0 = 38, w1 = 46 } -- shaft footprint (on the town side, between the two lava flows)

local function caveHalfDepth(u: number): number
	return CAVE_B * math.sqrt(math.max(0, 1 - (u / CAVE_A) ^ 2))
end

local function caveCeiling(u: number): number
	return 72 - 12 * (u / CAVE_A) ^ 2
end

-- A 1-stud rope/rail strip along u (w fixed) or along w (u fixed), with gaps {a, b} in the run coordinate.
local function railRun(parent, F, alongU: boolean, fixed: number, a0: number, a1: number, y: number, gaps)
	local pieces = { { a0, a1 } }
	for _, g in gaps or {} do
		local nextP = {}
		for _, p in pieces do
			if g[1] >= p[2] or g[2] <= p[1] then
				table.insert(nextP, p)
			else
				if g[1] > p[1] then
					table.insert(nextP, { p[1], g[1] })
				end
				if g[2] < p[2] then
					table.insert(nextP, { g[2], p[2] })
				end
			end
		end
		pieces = nextP
	end
	for _, p in pieces do
		if p[2] - p[1] > 0.5 then
			if alongU then
				rail(parent, F, p[1], p[2], fixed - 0.25, fixed + 0.25, y)
			else
				rail(parent, F, fixed - 0.25, fixed + 0.25, p[1], p[2], y)
			end
		end
	end
end

-- Floor across the cave between u0 and u1 at height y, in 8-stud strips that run 4 studs into the rock on both
-- sides (hidden by the terrain), with holes {u0, u1, w0, w1}.
local function caveFloor(parent, F, name, y, u0, u1, holes, style)
	local u = u0
	while u < u1 - 0.01 do
		local ub = math.min(u + 8, u1)
		local hd = math.max(caveHalfDepth(u), caveHalfDepth(ub)) + 4
		slab(parent, name, F, y, u, ub, -hd, hd, holes, style, 1.2)
		u = ub
	end
end

-- A tunnel from the cave out through the cone. `from` is the cave end (layout x, z), `dir` the way out. The floor
-- ramps from the cave floor to the ground where the slope comes down to it; the tunnel has a roof while there is
-- 3+ studs of rock over it, then runs on as an open cutting to that point. The portal stands at the cutting face.
-- `heights` is the ground every 4 studs along the ray from the heightmap (derived.json cave_tunnels), not a
-- raycast, so a rebuild over already-carved terrain lays the same tunnel.
local function caveTunnel(parent: Instance, t, heights: { number })
	local name, w, h, kind = t.id, t.w, t.h, t.kind
	local from = Vector2.new(t.from[1], t.from[2])
	local dir = (Vector2.new(t.toward[1], t.toward[2]) - from).Unit
	local f = folder(parent, name)
	local prof = {}
	local exitS = (#heights - 1) * 4
	for i, g in heights do
		local s = (i - 1) * 4
		prof[s] = g
		if s > 20 and g <= CAVE_FLOOR + 4 then
			exitS = s
			break
		end
	end
	local gExit = prof[exitS] or CAVE_FLOOR
	local function floorAt(s: number): number
		return CAVE_FLOOR + (gExit - CAVE_FLOOR) * math.clamp(s / exitS, 0, 1)
	end
	local function groundS(s: number): number
		return prof[math.clamp(math.floor(s / 4 + 0.5) * 4, 0, exitS)] or CAVE_FLOOR
	end
	local coverS = exitS
	for s = 0, exitS, 4 do
		if groundS(s) <= floorAt(s) + h + 3 then
			coverS = s
			break
		end
	end
	local STEP = 8
	local s = -4
	while s < exitS + 6 do
		local s1 = math.min(s + STEP, exitS + 6)
		local pa, pb = from + dir * s, from + dir * s1
		local A, B = P(pa.X, floorAt(s), pa.Y), P(pb.X, floorAt(s1), pb.Y)
		local mid, seg = (A + B) / 2, B - A
		local cf = CFrame.lookAt(mid, mid + seg)
		local len = seg.Magnitude
		local covered = (s + s1) / 2 < coverS
		local top = if covered then h + 1 else math.max(h + 1, groundS((s + s1) / 2) - floorAt(s) + 8)
		Terrain:FillBlock(cf * CFrame.new(0, top / 2 - 0.5, 0), Vector3.new(w + 2, top + 1, len + 0.6), Enum.Material.Air)
		if kind == "mine" then
			part(f, "Planks", cf * CFrame.new(0, -0.5, 0), Vector3.new(w + 2, 1, len + 0.3), S.Wood)
			part(f, "MineRail", cf * CFrame.new(-1.6, 0.1, 0), Vector3.new(0.3, 0.2, len + 0.3), S.Rail, { collide = false })
			part(f, "MineRail", cf * CFrame.new(1.6, 0.1, 0), Vector3.new(0.3, 0.2, len + 0.3), S.Rail, { collide = false })
			if covered then
				local set = CFrame.lookAt(A, A + seg)
				part(f, "Post", set * CFrame.new(-(w / 2 + 0.4), h / 2, 0), Vector3.new(1.2, h, 1.2), S.Wood)
				part(f, "Post", set * CFrame.new(w / 2 + 0.4, h / 2, 0), Vector3.new(1.2, h, 1.2), S.Wood)
				part(f, "Cap", set * CFrame.new(0, h + 0.6, 0), Vector3.new(w + 2, 1.2, 1.4), S.Wood)
				part(f, "Lining", cf * CFrame.new(0, h + 1.4, 0), Vector3.new(w + 3, 0.6, len + 0.3), S.Wood)
			end
		else
			part(f, "Road", cf * CFrame.new(0, -0.6, 0), Vector3.new(w + 2, 1.2, len + 0.3), S.DarkConcrete)
			if covered then
				part(f, "Wall", cf * CFrame.new(-(w / 2 + 0.6), h / 2, 0), Vector3.new(1.2, h, len + 0.3), S.Concrete)
				part(f, "Wall", cf * CFrame.new(w / 2 + 0.6, h / 2, 0), Vector3.new(1.2, h, len + 0.3), S.Concrete)
				part(f, "Ceiling", cf * CFrame.new(0, h + 0.6, 0), Vector3.new(w + 2.4, 1.2, len + 0.3), S.DarkConcrete)
			end
		end
		if covered and math.floor(s / STEP) % 2 == 0 then
			lamp(f, mid + Vector3.new(0, h - 0.4, 0), 26, Color3.fromRGB(255, 196, 130))
		end
		s = s1
	end
	-- Portal at the cutting face, facing out.
	local pm = from + dir * coverS
	local base = P(pm.X, floorAt(coverS), pm.Y)
	local cf = CFrame.lookAt(base, base + Vector3.new(dir.X, 0, dir.Y))
	if kind == "mine" then
		part(f, "PortalPost", cf * CFrame.new(-(w / 2 + 1.2), h / 2 + 1, 0), Vector3.new(2, h + 2, 2), S.Wood)
		part(f, "PortalPost", cf * CFrame.new(w / 2 + 1.2, h / 2 + 1, 0), Vector3.new(2, h + 2, 2), S.Wood)
		part(f, "PortalBeam", cf * CFrame.new(0, h + 1.5, 0), Vector3.new(w + 6, 2, 2.4), S.Wood)
		part(f, "PortalSign", cf * CFrame.new(0, h + 3.4, -1.3), Vector3.new(8, 1.8, 0.3), S.Hazard, { collide = false, query = false })
	else
		part(f, "PortalLintel", cf * CFrame.new(0, h + 2.2, 0), Vector3.new(w + 8, 4.4, 3), S.Concrete)
		part(f, "PortalPillar", cf * CFrame.new(-(w / 2 + 2), h / 2 + 1, 0), Vector3.new(4, h + 2, 3), S.Concrete)
		part(f, "PortalPillar", cf * CFrame.new(w / 2 + 2, h / 2 + 1, 0), Vector3.new(4, h + 2, 3), S.Concrete)
		-- the blast door, raised (open) above the opening, with hazard stripes
		part(f, "BlastDoor", cf * CFrame.new(0, h + 6.5, 1.2), Vector3.new(w + 2, 8, 1.6), S.Steel)
		for k = -2, 2 do
			part(f, "DoorStripe", cf * CFrame.new(k * (w + 2) / 5, h + 6.5, 0.3), Vector3.new(1.2, 8, 0.1), S.Hazard, { collide = false, query = false })
		end
	end
	f:SetAttribute("CoverS", coverS)
	f:SetAttribute("ExitS", exitS)
	return from + dir * exitS
end

local function buildVolcanoInterior(parent: Instance)
	local v = LAYOUT.volcano
	local f = folder(parent, "Interior")
	local F = { c = P(v.c[1], 0, v.c[2]), fx = Vector3.xAxis, fz = Vector3.zAxis, mirror = false }

	-- 1. Carve the cave (ellipse slices, domed ceiling) and the chasm.
	for u = -CAVE_A, CAVE_A - 4, 4 do
		local um = u + 2
		local hd = caveHalfDepth(um) + 1
		if hd > 2 then
			-- a vault, not a box: full width up to 55% of the height, then bands narrowing to the crown
			local top = caveCeiling(um)
			local hgt = top - CAVE_FLOOR
			for _, band in { { -4 / hgt, 0.55, 1 }, { 0.55, 0.7, 0.95 }, { 0.7, 0.82, 0.82 }, { 0.82, 0.92, 0.62 }, { 0.92, 1, 0.38 } } do
				local y0, y1 = CAVE_FLOOR + hgt * band[1], CAVE_FLOOR + hgt * band[2]
				Terrain:FillBlock(CFrame.new(W(F, um, (y0 + y1) / 2, 0)), Vector3.new(4.5, y1 - y0 + 0.5, hd * 2 * band[3]), Enum.Material.Air)
			end
		end
		if u % 20 == 0 then
			task.wait()
		end
	end
	Terrain:FillBlock(CFrame.new(W(F, 0, (-2 + CAVE_FLOOR) / 2, 0)), Vector3.new(CHASM * 2, CAVE_FLOOR + 2, CAVE_B * 2 + 2), Enum.Material.Air)

	-- 2. L1: rock floors either side of the chasm, the lava, the bridge.
	caveFloor(f, F, "CaveFloor", CAVE_FLOOR, -CAVE_A, -CHASM, {}, S.Plinth)
	caveFloor(f, F, "CaveFloor", CAVE_FLOOR, CHASM, CAVE_A, { { LIFT.u0, LIFT.u1, LIFT.w0, LIFT.w1 } }, S.Plinth)
	local lava = blk(f, "ChasmLava", F, -CHASM, CHASM, 1, 2, -CAVE_B, CAVE_B, LAVA_HOT, { collide = false, query = false, shadow = false })
	lava:SetAttribute("LavaDps", LAVA_POOL_DPS)
	local glow = Instance.new("PointLight")
	glow.Range = 50
	glow.Brightness = 2.5
	glow.Color = Color3.fromRGB(255, 110, 40)
	glow.Parent = lava
	ctx.lights += 1
	blk(f, "BridgePlanks", F, -CHASM - 1, CHASM + 1, CAVE_FLOOR - 0.6, CAVE_FLOOR, -3, 3, S.Wood)
	for _, side in { -3, 3 } do
		blk(f, "BridgeRope", F, -CHASM - 1, CHASM + 1, CAVE_FLOOR + 3, CAVE_FLOOR + 3.4, side - 0.2, side + 0.2, S.Wood)
		for k = -CHASM, CHASM, 6 do
			blk(f, "BridgePost", F, k - 0.3, k + 0.3, CAVE_FLOOR, CAVE_FLOOR + 3.4, side - 0.3, side + 0.3, S.Wood)
		end
	end
	-- chasm edge rails, leaving the bridge open
	for _, eu in { -CHASM, CHASM } do
		railRun(f, F, false, eu, -CAVE_B + 4, CAVE_B - 4, CAVE_FLOOR, { { -3.5, 3.5 } })
	end
	-- two basalt pillars on the bridge line, floor to dome: they break the 140-stud view down the cave's length
	for _, sgn in { -1, 1 } do
		local u = sgn * 28
		Terrain:FillCylinder(CFrame.new(W(F, u, (CAVE_FLOOR + caveCeiling(u) + 4) / 2, 0)), caveCeiling(u) - CAVE_FLOOR + 4, 4.5, Enum.Material.Basalt)
	end
	-- cover on L1: crates and an ore cart each side (point-symmetric)
	for _, sgn in { -1, 1 } do
		blk(f, "Crate", F, sgn * 30 - 2.5, sgn * 30 + 2.5, CAVE_FLOOR, CAVE_FLOOR + 5, sgn * 12 - 2.5, sgn * 12 + 2.5, S.Wood)
		-- (u 62, not 56: at 56 it left only a 4-stud gap beside the L1->L2 flight and the walk test stuck there)
		blk(f, "Crate", F, sgn * 62 - 2, sgn * 62 + 2, CAVE_FLOOR, CAVE_FLOOR + 4, -sgn * 8 - 2, -sgn * 8 + 2, S.Wood)
		blk(f, "OreCart", F, sgn * 20 - 3, sgn * 20 + 3, CAVE_FLOOR, CAVE_FLOOR + 4, -sgn * 24 - 2, -sgn * 24 + 2, S.Steel)
		lamp(f, W(F, sgn * 40, CAVE_FLOOR + 12, 0), 34)
	end

	-- 3. L2: decks and catwalks. Holes over the L1->L2 flights.
	local holeW = { -50, -42, 6, 30 }
	local holeE = { 42, 50, -30, -6 }
	caveFloor(f, F, "Deck", L2Y, -CAVE_A, -34, { holeW }, S.Grate)
	caveFloor(f, F, "Deck", L2Y, 34, CAVE_A, { holeE }, S.Grate)
	-- Catwalks run along the cave's long sides; each lands at the foot of that side's L2->L3 flight, and the north
	-- one passes the lift's L2 door.
	for _, cw in { { 32, 38 }, { -38, -32 } } do
		slab(f, "Catwalk", F, L2Y, -34, 34, cw[1], cw[2], {}, S.Grate, 0.8)
		railRun(f, F, true, cw[1] - 0.25, -34, 34, L2Y)
		railRun(f, F, true, cw[2] + 0.25, -34, 34, L2Y, if cw[1] > 0 then { { LIFT.u0, LIFT.u1 } } else {})
	end
	-- deck edges facing the chasm (gaps where the catwalks join)
	railRun(f, F, false, -34, -46, 46, L2Y, { { 31.5, 38.5 }, { -38.5, -31.5 } })
	railRun(f, F, false, 34, -46, 46, L2Y, { { 31.5, 38.5 }, { -38.5, -31.5 } })
	-- rails round the flight holes (open where the flight arrives)
	holeRails(f, F, holeW, L2Y, "z0")
	holeRails(f, F, holeE, L2Y, "z1")
	-- control room on the west deck: doors east and north, windows over the chasm
	local cr = { u0 = -68, u1 = -54, w0 = -12, w1 = 12, h = 10 }
	wallZ(f, "ControlWall", F, cr.u1, cr.w0, cr.w1, L2Y, L2Y + cr.h, { { -3, 3, L2Y, L2Y + 8 }, { -10, -5, L2Y + 3.5, L2Y + 6.5 }, { 5, 10, L2Y + 3.5, L2Y + 6.5 } }, S.DarkConcrete)
	wallZ(f, "ControlWall", F, cr.u0, cr.w0, cr.w1, L2Y, L2Y + cr.h, {}, S.DarkConcrete)
	wallX(f, "ControlWall", F, cr.w1, cr.u0, cr.u1, L2Y, L2Y + cr.h, { { -64, -58, L2Y, L2Y + 8 } }, S.DarkConcrete)
	wallX(f, "ControlWall", F, cr.w0, cr.u0, cr.u1, L2Y, L2Y + cr.h, {}, S.DarkConcrete)
	slab(f, "ControlRoof", F, L2Y + cr.h + 1, cr.u0, cr.u1, cr.w0, cr.w1, {}, S.Metal)
	for k = -8, 8, 8 do
		blk(f, "Console", F, cr.u0 + 1, cr.u0 + 3, L2Y, L2Y + 3.5, k - 3, k + 3, S.Metal)
		blk(f, "ConsoleScreen", F, cr.u0 + 3, cr.u0 + 3.1, L2Y + 2, L2Y + 3.3, k - 2.5, k + 2.5, { Color3.fromRGB(255, 150, 60), Enum.Material.Neon }, { collide = false, query = false })
	end
	lamp(f, W(F, (cr.u0 + cr.u1) / 2, L2Y + cr.h - 0.4, 0), 20)
	-- east deck: crates for cover
	for _, c in { { 56, 10 }, { 62, -2 }, { 50, -16 } } do
		blk(f, "Crate", F, c[1] - 2.5, c[1] + 2.5, L2Y, L2Y + 5, c[2] - 2.5, c[2] + 2.5, S.Wood)
	end
	lamp(f, W(F, 54, L2Y + 12, 0), 30)

	-- 4. L3: the turbine hall deck, notched where the L2->L3 flights arrive.
	local notchW = { -44, -34, -30, -6 }
	local notchE = { 34, 44, 6, 30 }
	slab(f, "TurbineDeck", F, L3Y, -44, 44, -30, 30, { notchW, notchE }, S.Grate, 1.2)
	railRun(f, F, false, -44, -6, 30, L3Y)
	railRun(f, F, false, 44, -30, 6, L3Y)
	railRun(f, F, true, -30, -34, 44, L3Y)
	railRun(f, F, true, 30, -44, 34, L3Y, { { LIFT.u0, LIFT.u1 } })
	railRun(f, F, false, -34, -30, -10, L3Y)
	railRun(f, F, false, 34, 10, 30, L3Y)
	for _, t in { { -20, 14 }, { 0, 0 }, { 20, -14 } } do
		local c = W(F, t[1], L3Y + 6.5, t[2])
		blk(f, "TurbinePlinth", F, t[1] - 8, t[1] + 8, L3Y, L3Y + 1.5, t[2] - 4, t[2] + 4, S.DarkConcrete)
		part(f, "Turbine", CFrame.new(c), Vector3.new(16, 10, 10), S.Steel, { shape = Enum.PartType.Cylinder })
		part(f, "TurbineBand", CFrame.new(c), Vector3.new(1.5, 10.6, 10.6), { Color3.fromRGB(255, 140, 40), Enum.Material.Neon }, { shape = Enum.PartType.Cylinder, collide = false, query = false })
		local pipeTop = caveCeiling(t[1]) + 2
		local pipeMid = W(F, t[1], (L3Y + 11 + pipeTop) / 2, t[2])
		part(f, "Pipe", CFrame.new(pipeMid) * CFrame.Angles(0, 0, math.rad(90)), Vector3.new(pipeTop - L3Y - 11, 2.4, 2.4), S.Metal, { shape = Enum.PartType.Cylinder, collide = false, query = false })
	end
	lamp(f, W(F, -24, L3Y + 14, -16), 34)
	lamp(f, W(F, 24, L3Y + 14, 16), 34)

	-- 5. Stairs (point-symmetric): L1->L2 west up toward -w, east toward +w; L2->L3 the other way.
	stair(f, F, -50, -42, 30, 6, CAVE_FLOOR, L2Y, S.Steel)
	stair(f, F, 42, 50, -30, -6, CAVE_FLOOR, L2Y, S.Steel)
	stair(f, F, -42, -34, -30, -6, L2Y, L3Y, S.Steel)
	stair(f, F, 34, 42, 30, 6, L2Y, L3Y, S.Steel)

	-- 6. Lift shaft from L1 to the summit station, landings at L2 and L3, the station on the south flank.
	local shaftTop = SUMMIT_Y + 10
	Terrain:FillBlock(CFrame.new(W(F, (LIFT.u0 + LIFT.u1) / 2, (40 + shaftTop + 2) / 2, (LIFT.w0 + LIFT.w1) / 2)), Vector3.new(12, shaftTop + 2 - 40, 12), Enum.Material.Air)
	-- (at L2 the north catwalk runs past the lift door; at L3 a short landing joins it to the turbine deck)
	blk(f, "LiftLanding", F, LIFT.u0, LIFT.u1, L3Y - 1.2, L3Y, 30, LIFT.w0, S.Grate)
	railRun(f, F, false, LIFT.u0 - 0.25, 30, LIFT.w0, L3Y)
	railRun(f, F, false, LIFT.u1 + 0.25, 30, LIFT.w0, L3Y)
	local shaft = folder(f, "LiftShaft")
	local stops = { CAVE_FLOOR, L2Y, L3Y, SUMMIT_Y }
	for _, c in { { LIFT.u0, LIFT.w0 }, { LIFT.u1, LIFT.w0 }, { LIFT.u0, LIFT.w1 }, { LIFT.u1, LIFT.w1 } } do
		blk(shaft, "ShaftPost", F, c[1] - 0.5, c[1] + 0.5, CAVE_FLOOR, shaftTop, c[2] - 0.5, c[2] + 0.5, S.Steel)
	end
	local grill = { Color3.fromRGB(70, 76, 82), Enum.Material.DiamondPlate }
	wallZ(shaft, "ShaftGrill", F, LIFT.u0 - 0.6, LIFT.w0, LIFT.w1, CAVE_FLOOR, shaftTop, {}, grill, { transparency = 0.45 })
	wallZ(shaft, "ShaftGrill", F, LIFT.u1 + 0.6, LIFT.w0, LIFT.w1, CAVE_FLOOR, shaftTop, {}, grill, { transparency = 0.45 })
	local openN, openS = {}, {}
	for _, y in { CAVE_FLOOR, L2Y, L3Y } do
		table.insert(openN, { LIFT.u0, LIFT.u1, y, y + 9 })
	end
	table.insert(openS, { LIFT.u0, LIFT.u1, SUMMIT_Y, SUMMIT_Y + 9 })
	wallX(shaft, "ShaftGrill", F, LIFT.w0 - 0.6, LIFT.u0, LIFT.u1, CAVE_FLOOR, shaftTop, openN, grill, { transparency = 0.45 })
	wallX(shaft, "ShaftGrill", F, LIFT.w1 + 0.6, LIFT.u0, LIFT.u1, CAVE_FLOOR, shaftTop, openS, grill, { transparency = 0.45 })
	blk(shaft, "ShaftRoof", F, LIFT.u0 - 1.5, LIFT.u1 + 1.5, shaftTop, shaftTop + 1, LIFT.w0 - 1.5, LIFT.w1 + 1.5, S.Metal)
	-- the car: unanchored, slides on a PrismaticConstraint (servo) driven by the VolcanoLift script
	local track = part(shaft, "LiftTrack", CFrame.new(W(F, (LIFT.u0 + LIFT.u1) / 2, CAVE_FLOOR - 1.5, (LIFT.w0 + LIFT.w1) / 2)), Vector3.new(2, 1, 2), S.Metal, { collide = false, query = false })
	local car = Instance.new("Model")
	car.Name = "LiftCar"
	local cu, cw = (LIFT.u0 + LIFT.u1) / 2, (LIFT.w0 + LIFT.w1) / 2
	local floorP = part(car, "CarFloor", CFrame.new(W(F, cu, CAVE_FLOOR - 0.5, cw)), Vector3.new(6.6, 1, 6.6), S.Grate)
	local pieces = {
		part(car, "CarWall", CFrame.new(W(F, cu - 3.1, CAVE_FLOOR + 4.5, cw)), Vector3.new(0.4, 9, 6.6), grill, { transparency = 0.3 }),
		part(car, "CarWall", CFrame.new(W(F, cu + 3.1, CAVE_FLOOR + 4.5, cw)), Vector3.new(0.4, 9, 6.6), grill, { transparency = 0.3 }),
		part(car, "CarRoof", CFrame.new(W(F, cu, CAVE_FLOOR + 9.2, cw)), Vector3.new(6.6, 0.4, 6.6), S.Metal),
		part(car, "CarStripe", CFrame.new(W(F, cu, CAVE_FLOOR + 0.05, cw)), Vector3.new(6.6, 0.1, 0.6), S.Hazard, { collide = false, query = false }),
	}
	for _, pc in pieces do
		pc.Anchored = false
		pc.Massless = true
		local wc = Instance.new("WeldConstraint")
		wc.Part0 = floorP
		wc.Part1 = pc
		wc.Parent = pc
	end
	floorP.Anchored = false
	local carLight = Instance.new("PointLight")
	carLight.Range = 14
	carLight.Brightness = 1
	carLight.Color = Color3.fromRGB(255, 220, 170)
	carLight.Parent = pieces[3]
	ctx.lights += 1
	local a0 = Instance.new("Attachment")
	a0.Name = "TrackAttachment"
	a0.Parent = track
	a0.Position = Vector3.new(0, 1, 0)
	a0.Axis = Vector3.yAxis
	a0.SecondaryAxis = Vector3.xAxis
	local a1 = Instance.new("Attachment")
	a1.Name = "CarAttachment"
	a1.Parent = floorP
	a1.Axis = Vector3.yAxis
	a1.SecondaryAxis = Vector3.xAxis
	local pr = Instance.new("PrismaticConstraint")
	pr.Name = "LiftSlide"
	pr.Attachment0 = a0
	pr.Attachment1 = a1
	pr.ActuatorType = Enum.ActuatorType.Servo
	pr.ServoMaxForce = 1e8
	pr.Speed = 12
	pr.LimitsEnabled = true
	pr.LowerLimit = 0
	pr.UpperLimit = SUMMIT_Y - CAVE_FLOOR + 0.5
	pr.TargetPosition = 0
	pr.Parent = floorP
	car.PrimaryPart = floorP
	car.Parent = shaft
	shaft:SetAttribute("Stops", table.concat(stops, ","))
	shaft:SetAttribute("Base", CAVE_FLOOR)
	local liftScript = Instance.new("Script")
	liftScript.Name = "VolcanoLift"
	liftScript.RunContext = Enum.RunContext.Server
	liftScript.Source = LIFT_SRC -- tools/emberisle/VolcanoLift.server.luau, prepended by build_emberisle.mjs
	liftScript.Parent = shaft
	-- summit station: a grated ledge on the town-side flank where the shaft comes out; players walk down the slope
	local sw0, sw1 = LIFT.w1, LIFT.w1 + 16
	Terrain:FillBlock(CFrame.new(W(F, 20, SUMMIT_Y + 8, (sw0 + sw1) / 2)), Vector3.new(24, 16, sw1 - sw0 + 4), Enum.Material.Air)
	-- rock under the deck (stops 2 studs short of the shaft so the car never meets terrain)
	Terrain:FillBlock(CFrame.new(W(F, 20, SUMMIT_Y - 9.2, (sw0 + sw1) / 2 + 2)), Vector3.new(22, 16, sw1 - sw0), Enum.Material.Basalt)
	slab(f, "SummitDeck", F, SUMMIT_Y, 10, 30, sw0, sw1, {}, S.Grate, 1.2)
	railRun(f, F, false, 10, sw0, sw1, SUMMIT_Y)
	railRun(f, F, false, 30, sw0, sw1, SUMMIT_Y)
	railRun(f, F, true, sw1, 10, 30, SUMMIT_Y, { { 13, 27 } })
	blk(f, "SummitSign", F, LIFT.u0, LIFT.u1, SUMMIT_Y + 10, SUMMIT_Y + 11.5, LIFT.w1 + 1.4, LIFT.w1 + 1.6, S.Hazard, { collide = false, query = false })

	-- 7. Entrances: the west mine tunnel toward the north road, the east blast-door tunnel toward the resort.
	-- (layout volcano.cave_tunnels: `from` is the cave end, 4 studs inside the cave's tip)
	local derived = HttpService:JSONDecode(DERIVED_JSON)
	local profiles = {}
	for _, ct in derived.cave_tunnels or {} do
		profiles[ct.id] = ct.prof
	end
	for _, t in v.cave_tunnels or {} do
		if profiles[t.id] then
			caveTunnel(f, t, profiles[t.id])
		else
			warn("[EmberIsle] no heights for " .. t.id .. ": rerun terrain_gen.py")
		end
	end

	-- 8. Tripo volcano props (TRIPO_LEDGER "Volcano batch"); u, w are cave-local, so layout x = cx + u, z = cz + w.
	-- Yaw 0 faces -w. Solid ones are cover and fall back to boxes when the kit isn't imported.
	local cx, cz = v.c[1], v.c[2]
	local props = folder(f, "Props")
	for _, c in { { -64, 180 }, { -58, 180 } } do -- control room, against its south wall, screens into the room
		prop(props, "console", cx + c[1], cz - 12 + 0.6 + 1.8, c[2], L2Y)
	end
	prop(props, "vault_door", cx - 40, cz + 41, 0, CAVE_FLOOR, false) -- set into the L1 rock wall, south side
	for _, sgn in { -1, 1 } do
		prop(props, "wellhead", cx + sgn * 34, cz - sgn * 14, if sgn > 0 then 0 else 180, CAVE_FLOOR)
		prop(props, "fan_generator", cx + sgn * 58, cz + sgn * (if sgn > 0 then 18 else 20), if sgn > 0 then 0 else 180, L2Y)
		prop(props, "pipe_manifold", cx + sgn * 20, cz + sgn * 14, 0, L3Y)
		-- beacons either side of the lift door on the summit deck
		prop(props, "beacon", cx + 20 + sgn * 8, cz + LIFT.w1 + 1.5, 0, SUMMIT_Y, false)
	end
	-- Summit cable line: pylon_top (reachable from the summit deck, so it has colliders) is a station head (a deck about 14 up on one leg, a wheel
	-- truss on top), set past the deck's west edge with its deck level with the summit. A cable runs from its truss
	-- down the north flank to the mining camp by the watchtower; the cable car hangs on it a quarter of the way down.
	do
		local sx, sz = cx + 10 - 9, cz + 54
		prop(props, "pylon_top", sx, sz, 90, SUMMIT_Y - 14, false)
		local top = P(sx, SUMMIT_Y + 7, sz)
		local campX, campZ = -40, -214
		local bottom = P(campX, (groundAt(campX, campZ) or 20) + 26, campZ)
		local span = bottom - top
		part(props, "CableLine", CFrame.lookAt((top + bottom) / 2, bottom), Vector3.new(0.35, 0.35, span.Magnitude), S.Steel, { collide = false, query = false, shadow = false })
		local hang = top + span * 0.25
		local flat = Vector2.new(span.X, span.Z).Unit
		prop(props, "cable_car", hang.X - O.X, hang.Z - O.Z, math.deg(math.atan2(-flat.Y, flat.X)), hang.Y - O.Y - 10.3, false)
	end
	-- a sealed blast door in the blast tunnel's south wall, 40 studs in (floor there is about 13)
	prop(props, "blast_door", cx + 68 + 40, cz + 7 + 2.75, 0, CAVE_FLOOR + 1, false)
end


local function buildVolcano(parent: Instance)
	local f = folder(parent, "Volcano")
	local v = LAYOUT.volcano
	local floorY = groundAt(v.c[1], v.c[2])
	if floorY == nil then
		return
	end
	-- Pool: a flat Neon disc on the crater floor. It is wider than the flat floor, so the bowl walls hide its rim.
	local poolTop = floorY + 1.4
	local poolD = v.crater_r * 1.3
	local pool = part(f, "LavaPool", CFrame.new(P(v.c[1], poolTop - 0.5, v.c[2])) * CFrame.Angles(0, 0, math.rad(90)),
		Vector3.new(1, poolD, poolD), LAVA_HOT, { shape = Enum.PartType.Cylinder, collide = false, query = false, shadow = false })
	pool:SetAttribute("LavaDps", LAVA_POOL_DPS)
	local glow = Instance.new("PointLight")
	glow.Range = 60
	glow.Brightness = 3
	glow.Color = Color3.fromRGB(255, 120, 40)
	glow.Parent = pool
	ctx.lights += 1

	-- Plume, embers and haze hang off one attachment just above the pool.
	local vent = Instance.new("Attachment")
	vent.Name = "Vent"
	vent.WorldPosition = P(v.c[1], poolTop + 4, v.c[2])
	vent.Parent = pool
	emitter(vent, "AshPlume", {
		Rate = 2.5,
		Lifetime = NumberRange.new(20, 28),
		Speed = NumberRange.new(9, 13),
		SpreadAngle = Vector2.new(12, 12),
		Acceleration = Vector3.new(1.6, 0.6, 0.8), -- a light breeze bends the column east
		Drag = 0.15,
		Size = seq(0, 14, 0.4, 42, 1, 90),
		Transparency = seq(0, 0.35, 0.6, 0.55, 1, 1),
		Color = ColorSequence.new(Color3.fromRGB(58, 52, 50), Color3.fromRGB(120, 114, 110)),
		RotSpeed = NumberRange.new(-8, 8),
		Rotation = NumberRange.new(0, 360),
		LightInfluence = 0.9,
		Texture = "rbxasset://textures/particles/smoke_main.dds",
	})
	emitter(vent, "Underglow", { -- the bottom of the column lit orange by the lava
		Rate = 1.5,
		Lifetime = NumberRange.new(3, 5),
		Speed = NumberRange.new(5, 8),
		SpreadAngle = Vector2.new(15, 15),
		Size = seq(0, 10, 1, 26),
		Transparency = seq(0, 0.6, 1, 1),
		Color = ColorSequence.new(Color3.fromRGB(255, 120, 50)),
		LightEmission = 0.6,
		LightInfluence = 0,
		Texture = "rbxasset://textures/particles/smoke_main.dds",
	})
	emitter(vent, "Embers", {
		Rate = 8,
		Lifetime = NumberRange.new(2, 4),
		Speed = NumberRange.new(10, 18),
		SpreadAngle = Vector2.new(35, 35),
		Acceleration = Vector3.new(0, -7, 0),
		Size = seq(0, 0.6, 1, 0),
		Color = ColorSequence.new(Color3.fromRGB(255, 190, 80), Color3.fromRGB(255, 70, 10)),
		LightEmission = 1,
		LightInfluence = 0,
		Texture = "rbxasset://textures/particles/sparkles_main.dds",
	})
	emitter(vent, "HeatHaze", { -- faint, slow, wobbling sheets right over the lava
		Rate = 3,
		Lifetime = NumberRange.new(2, 3),
		Speed = NumberRange.new(2, 4),
		SpreadAngle = Vector2.new(50, 50),
		Size = seq(0, 8, 1, 18),
		Transparency = seq(0, 0.93, 0.5, 0.88, 1, 1),
		Color = ColorSequence.new(Color3.fromRGB(255, 200, 150)),
		LightEmission = 0.3,
		RotSpeed = NumberRange.new(-30, 30),
		Texture = "rbxasset://textures/particles/smoke_main.dds",
	})

	-- Flows: Neon strips on the terrain channels, narrowing and cooling toward their ends.
	local litFlow = false
	for i, fl in v.flows do
		local pts = flowPath(v, fl)
		local prev: Vector3? = nil
		for k, p2 in pts do
			local y = groundAt(p2.X, p2.Y)
			if y == nil then
				prev = nil
				continue
			end
			local p = P(p2.X, y + 0.25, p2.Y)
			if prev then
				local t = k / #pts
				local mid, seg = (prev + p) / 2, p - prev
				local strip = part(f, "LavaFlow", CFrame.lookAt(mid, mid + seg), Vector3.new(fl.w * 0.6 * (1 - 0.45 * t), 0.4, seg.Magnitude + 1.2),
					{ Color3.fromRGB(255, 118, 24):Lerp(Color3.fromRGB(200, 44, 12), t), Enum.Material.Neon },
					{ collide = false, query = false, shadow = false })
				strip:SetAttribute("LavaDps", LAVA_FLOW_DPS)
				-- One light partway down the east flow (i = 2), which the town and resort look at.
				if i == 2 and not litFlow and t > 0.45 then
					local l = Instance.new("PointLight")
					l.Range = 40
					l.Brightness = 2
					l.Color = Color3.fromRGB(255, 110, 40)
					l.Parent = strip
					ctx.lights += 1
					litFlow = true
				end
			end
			prev = p
		end
	end

	-- The cave inside the cone, before the damage script so its chasm lava is in the script's list.
	buildVolcanoInterior(f)

	-- Slope dressing (Tripo volcano props). Angles in degrees as for flows (0 = +X, 90 = +Z), r from the centre.
	-- Kept off the mine tunnel / west flow (140-170), the blast tunnel / east flow (-10-30) and the summit path (80-100),
	-- and off 225-330, where the cone ends in sea cliffs at the map's north edge (props there sat in the water).
	local slope = folder(f, "SlopeProps")
	local function at(a: number, r: number): (number, number)
		return v.c[1] + r * math.cos(math.rad(a)), v.c[2] + r * math.sin(math.rad(a))
	end
	local function outYaw(a: number): number -- front (-Z) facing away from the centre
		return math.deg(math.atan2(-math.cos(math.rad(a)), -math.sin(math.rad(a))))
	end
	local function onSlope(name: string, a: number, r: number, solid: boolean, sink: number?)
		local x, z = at(a, r)
		local g = groundAt(x, z)
		if g then
			prop(slope, name, x, z, outYaw(a) + (a * 7) % 40 - 20, g - (sink or 1), solid)
		end
	end
	for _, s in { { 45, 120 }, { 60, 150 }, { 120, 110 }, { 205, 140 }, { 185, 175 }, { 125, 145 }, { 65, 178 }, { 108, 160 }, { 200, 185 } } do
		onSlope("boulder", s[1], s[2], true)
	end
	for _, s in { { 215, 100 }, { 130, 95 }, { 40, 165 }, { 125, 165 } } do
		onSlope("cliff_chunk", s[1], s[2], true, 1.5)
	end
	for _, s in { { 60, 44 }, { 130, 48 }, { 200, 46 }, { 250, 42 }, { 310, 42 } } do
		onSlope("sulfur_rock", s[1], s[2], false, 0.5)
	end
	-- cooled lava where the two flows end (west flow a = 160, end 132; east flow a = 20, end 140)
	for _, s in { { 165, 138 }, { 155, 126 }, { 25, 148 }, { 14, 134 } } do
		onSlope("lava_slab", s[1], s[2], true, 0.8)
	end
	onSlope("lava_channel", 160, 136, false, 0.5)
	onSlope("lava_channel", 20, 144, false, 0.5)
	-- a sealed old adit on the north-west flank, and the mining camp by the two tunnel exits
	onSlope("mine_entrance", 120, 150, true, 2)
	prop(slope, "watchtower", -44, -208, 30, nil, false) -- beside the mine tunnel's cutting
	prop(slope, "freight_lift", 287, -261, 90, nil, false) -- beside the blast tunnel's exit

	-- Swing bars across the two cave tunnel exits, 12 studs past each portal where the ground is flat (14 and
	-- 18): the bar crosses the path, so players swing along it.
	swingGantry(slope, "SwingGantryBlast", 304, -283, 90, 14, 10)
	swingGantry(slope, "SwingGantryMine", -66.1, -216.9, 59.7, 14, 10)

	-- Geothermal plant (volcano_outside.jpg; TRIPO_LEDGER row 19 built from parts and kit pieces instead): a terrace
	-- cut into the west flank with a turbine hall, a pump shed, pipes along the front, cooling units and a
	-- steaming stack. Local x runs along the slope, +z faces downhill. The buildings are solid boxes with no interior.
	do
		local ga, gr = 195, 110 -- ground about 49 here, mid-slope on the land side
		local gx, gz = at(ga, gr)
		local g = groundAt(gx, gz)
		if g then
			local out = Vector3.new(math.cos(math.rad(ga)), 0, math.sin(math.rad(ga)))
			local F = frame(gx, gz, g, out)
			local plant = folder(slope, "GeoPlant")
			prepGround(F, -21, 23, -13, 13, 2, 22)
			blk(plant, "Pad", F, -21, 23, -1, 0, -13, 13, S.Concrete)
			blk(plant, "TurbineHall", F, -17, -3, 0, 10, -11, 1, S.Rust)
			blk(plant, "HallRoof", F, -17.6, -2.4, 10, 10.8, -11.6, 1.6, S.DarkConcrete)
			blk(plant, "PumpShed", F, -3, 8, 0, 7, -11, -3, S.Rust)
			blk(plant, "ShedRoof", F, -3, 8.6, 7, 7.6, -11.6, -2.4, S.DarkConcrete)
			local function lp(dx: number, dz: number): (number, number)
				local w = W(F, dx, 0, dz)
				return w.X - O.X, w.Z - O.Z
			end
			local yawOut = math.deg(math.atan2(-out.X, -out.Z)) -- kit front (-Z) toward downhill
			local x1, z1 = lp(15, -4)
			prop(plant, "fan_generator", x1, z1, yawOut, g)
			local x2, z2 = lp(-6, 6)
			prop(plant, "pipe_manifold", x2, z2, yawOut, g)
			local x3, z3 = lp(12, 7)
			prop(plant, "generator", x3, z3, yawOut, g, true)
			local x4, z4 = lp(-18, 8)
			prop(plant, "wellhead", x4, z4, yawOut + 90, g)
			local stackBase = W(F, -8, 10.8, -6)
			local stack = part(plant, "Stack", CFrame.new(stackBase + Vector3.new(0, 4, 0)) * CFrame.Angles(0, 0, math.rad(90)), Vector3.new(8, 2.4, 2.4), S.Steel, { shape = Enum.PartType.Cylinder })
			local top = Instance.new("Attachment")
			top.Name = "StackTop"
			top.WorldPosition = stackBase + Vector3.new(0, 8.4, 0)
			top.Parent = stack
			emitter(top, "Steam", {
				Rate = 1.2,
				Lifetime = NumberRange.new(6, 9),
				Speed = NumberRange.new(4, 6),
				SpreadAngle = Vector2.new(8, 8),
				Acceleration = Vector3.new(1, 0.5, 0.5),
				Size = seq(0, 2, 0.5, 6, 1, 10),
				Transparency = seq(0, 0.45, 1, 1),
				Color = ColorSequence.new(Color3.fromRGB(235, 235, 232)),
				LightInfluence = 1,
				Texture = "rbxasset://textures/particles/smoke_main.dds",
			})
			lamp(plant, W(F, 0, 9, 10), 28)
		end
	end

	local dmg = Instance.new("Script")
	dmg.Name = "LavaDamage"
	dmg.RunContext = Enum.RunContext.Server
	dmg.Source = LAVA_SRC -- tools/emberisle/LavaDamage.server.luau, prepended by build_emberisle.mjs
	dmg.Parent = f
end

local function buildDressing(parent: Instance)
	local f = folder(parent, "Dressing")
	-- Port: crane at the ship berth, the patrol boat moored in it, containers on the quay.
	prop(f, "harbor_crane", -436, -12, 90, nil, false)
	prop(f, "patrol_boat", -466, 6, 0, -1.5, false)
	prop(f, "container_stack", -330, -12, 0)
	prop(f, "container_stack", -300, -128, 90)
	prop(f, "container_stack", -268, -40, 15)
	prop(f, "cable_winch", -446, -64, 90)
	prop(f, "fuel_tank", -470, -110, 0)
	prop(f, "fuel_tank", -452, -110, 0)
	prop(f, "generator", -350, -150, 0)
	-- Town: trucks, barriers, palms, lamps, planters and hydrants along the roads.
	prop(f, "armored_truck", 330, -60, 70)
	prop(f, "armored_truck", 250, -50, -20)
	for _, s in { { 300, -40, 0 }, { 360, -40, 0 }, { 336, -110, 75 }, { 470, -40, 0 } } do
		prop(f, "road_barrier", s[1], s[2] + 8, s[3])
	end
	for _, s in { { 270, -30 }, { 320, -20 }, { 400, -22 }, { 300, -70 }, { 360, -70 }, { 420, -60 }, { 350, -150 } } do
		prop(f, "street_lamp", s[1], s[2], 0, nil, false)
	end
	for _, s in { { 255, -5 }, { 345, 12 }, { 420, 10 }, { 255, -95 }, { 330, -130 }, { 400, -150 }, { 320, -185 }, { 410, -205 } } do
		prop(f, "palm", s[1], s[2], s[1] % 360, nil, false)
	end
	for _, s in { { 310, -28 }, { 350, -28 }, { 310, -60 } } do
		prop(f, "planter", s[1], s[2], 0, nil, false)
		prop(f, "hydrant", s[1] + 6, s[2], 0, nil, false)
	end
	-- Mid and flanks: sandbags and barriers where the lanes cross, palms on the south island.
	for _, s in { { -140, 236, 0 }, { 140, 236, 0 }, { -40, 250, 90 }, { 40, 250, 90 }, { -300, 238, 0 }, { 300, 238, 0 } } do
		prop(f, "sandbags_crates", s[1], s[2], s[3])
	end
	for _, s in { { -90, 232 }, { -20, 262 }, { 20, 262 }, { 90, 232 } } do
		prop(f, "palm", s[1], s[2], s[1], nil, false)
	end
	for _, s in { { -515, 128, 0 }, { 515, 128, 0 }, { -515, -24, 0 }, { 515, -24, 0 } } do
		prop(f, "traffic_cone", s[1] - 6, s[2], 0, nil, false)
		prop(f, "traffic_cone", s[1] + 6, s[2], 0, nil, false)
	end
	-- Industrial yard under the north ridge: containers and a floodlight.
	prop(f, "container_stack", -120, -200, 30)
	prop(f, "container_stack", -70, -170, -10)
	prop(f, "floodlight_tower", -100, -150, 0, nil, false)
	prop(f, "chain_fence", -140, -150, 90, nil, false)
	prop(f, "chain_fence", -128, -150, 90, nil, false)
end

-- ---------------------------------------------------------------------------------------------------------
-- Lighting: late volcanic sunset
-- ---------------------------------------------------------------------------------------------------------
local function buildLighting(model: Model)
	local cfg = Instance.new("Configuration")
	cfg.Name = "ArenaLighting"
	cfg:SetAttribute("ClockTime", 17.6)
	cfg:SetAttribute("GeographicLatitude", 18)
	cfg:SetAttribute("Brightness", 2.6)
	cfg:SetAttribute("ExposureCompensation", 0.15)
	cfg:SetAttribute("Ambient", Color3.fromRGB(78, 62, 58))
	cfg:SetAttribute("OutdoorAmbient", Color3.fromRGB(142, 112, 100))
	cfg:SetAttribute("EnvironmentDiffuseScale", 0.6)
	cfg:SetAttribute("EnvironmentSpecularScale", 0.5)
	cfg:SetAttribute("GlobalShadows", true)
	cfg:SetAttribute("FogStart", 0)
	cfg:SetAttribute("FogEnd", 100000)
	cfg:SetAttribute("FogColor", Color3.fromRGB(200, 150, 130))
	-- Horizon: haze thick enough at sea level to melt the ocean edge into a warm sky, thin up close so the
	-- lanes stay readable.
	local atm = Instance.new("Atmosphere")
	atm.Density = 0.34
	atm.Offset = 0.22
	atm.Color = Color3.fromRGB(214, 170, 150)
	atm.Decay = Color3.fromRGB(96, 92, 110)
	atm.Glare = 0.6
	atm.Haze = 1.8
	atm.Parent = cfg
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Brightness = 0.02
	cc.Contrast = 0.12
	cc.Saturation = 0.1
	cc.TintColor = Color3.fromRGB(255, 236, 222)
	cc.Parent = cfg
	local bloom = Instance.new("BloomEffect")
	bloom.Intensity = 0.6
	bloom.Size = 24
	bloom.Threshold = 1.3
	bloom.Parent = cfg
	local rays = Instance.new("SunRaysEffect")
	rays.Intensity = 0.08
	rays.Spread = 0.6
	rays.Parent = cfg
	cfg.Parent = model
end

-- ---------------------------------------------------------------------------------------------------------
-- Kit normalisation (after importing the GLBs into ServerStorage.EmberIsleKit / SharedKit)
-- ---------------------------------------------------------------------------------------------------------
-- The Studio importer turns Blender modules 180 degrees about Y; `turn` (default true) undoes that. Afterwards
-- each template's pivot is its bottom centre with identity rotation, so its front (Blender -Y) faces -Z.
function Builder.normalize(container: Instance, turn: boolean?): string
	local out = {}
	for _, m in container:GetChildren() do
		if m:IsA("Model") or m:IsA("BasePart") then
			local model: Model
			if m:IsA("BasePart") then
				model = Instance.new("Model")
				model.Name = m.Name
				model.Parent = container
				m.Parent = model
			else
				model = m :: Model
			end
			if turn ~= false then
				model:PivotTo(CFrame.Angles(0, math.pi, 0) * model:GetPivot())
			end
			local cf, size = model:GetBoundingBox()
			model.WorldPivot = CFrame.new(cf.Position.X, cf.Position.Y - size.Y / 2, cf.Position.Z)
			model:PivotTo(CFrame.new())
			for _, d in model:GetDescendants() do
				if d:IsA("BasePart") then
					d.Anchored = true
				end
			end
			table.insert(out, string.format("%s %.2fx%.2fx%.2f", model.Name, size.X, size.Y, size.Z))
		end
	end
	table.sort(out)
	return table.concat(out, "\n")
end

-- ---------------------------------------------------------------------------------------------------------
-- Build
-- ---------------------------------------------------------------------------------------------------------
function Builder.build(opts: any?): string
	local o = opts or {}
	local arenas = ServerStorage:FindFirstChild("CrosswireArenas")
	if arenas == nil then
		arenas = Instance.new("Folder")
		arenas.Name = "CrosswireArenas"
		arenas.Parent = ServerStorage
	end
	if o.only == "volcano" then
		-- Rebuild just the volcano dressing in the existing arena (after rewriting the volcano terrain chunks).
		local model = arenas:FindFirstChild("EmberIsle") or workspace:FindFirstChild("EmberIsle")
		assert(model, "EmberIsle is not built yet: run a full build first")
		local was = model:FindFirstChild("Volcano")
		if was then
			was:Destroy()
		end
		ctx = { parts = 0, lights = 0, skins = 0, props = 0, missing = {} }
		buildVolcano(model)
		return string.format("Volcano rebuilt in %s: %d parts, %d lights", model:GetFullName(), ctx.parts, ctx.lights)
	end
	local old = arenas:FindFirstChild("EmberIsle") or workspace:FindFirstChild("EmberIsle")
	if old then
		old:Destroy()
	end
	ctx = {
		parts = 0,
		lights = 0,
		skins = 0,
		props = 0,
		missing = {},
		kit = ServerStorage:FindFirstChild("EmberIsleKit"),
		shared = ServerStorage:FindFirstChild("SharedKit"),
	}
	if o.graybox then
		ctx.kit = nil
		ctx.shared = nil
	end
	local model = Instance.new("Model")
	model.Name = "EmberIsle"
	model:SetAttribute("DisplayName", "EMBER ISLE")
	model:SetAttribute("Mode", "TDM")
	model:SetAttribute("MapId", "emberisle")
	model:SetAttribute("Origin", O)
	local spawns = folder(model, "Spawns")
	local buildings = folder(model, "Buildings")
	local derived = HttpService:JSONDecode(DERIVED_JSON)
	local tunnelY = {}
	for _, t in derived.tunnels do
		tunnelY[t.id] = t
	end
	local steps = {
		function()
			buildBase(buildings, spawns, "Red")
		end,
		function()
			buildBase(buildings, spawns, "Blue")
		end,
		function()
			buildRelay(buildings)
			buildWarehouse(buildings)
		end,
		function()
			buildResort(buildings)
			buildHouse(buildings, "HouseA", 290, -10, -Vector3.zAxis)
			buildHouse(buildings, "HouseB", 375, -5, -Vector3.zAxis)
			buildHouse(buildings, "HouseC", 285, -95, Vector3.zAxis)
			-- Faces +Z (toward the town square). Facing -X, its roof stair had no navmesh path, so bots never used it.
			buildHouse(buildings, "HouseD", 392, -82, Vector3.zAxis)
		end,
		function()
			local crossings = folder(model, "Bridges")
			for _, b in LAYOUT.bridges do
				buildBridge(crossings, b)
			end
		end,
		function()
			local tunnels = folder(model, "Tunnels")
			for _, t in LAYOUT.tunnels do
				local d = tunnelY[t.id]
				buildTunnel(tunnels, t, d.ya, d.yb)
			end
		end,
		function()
			buildVolcano(model)
			buildDressing(model)
			buildLighting(model)
		end,
	}
	for _, s in steps do
		s()
		task.wait()
	end
	local view = Instance.new("Part")
	view.Name = "SpectatorView"
	view.Anchored = true
	view.CanCollide = false
	view.CanQuery = false
	view.CanTouch = false
	view.Transparency = 1
	view.Size = Vector3.new(1, 1, 1)
	view.CFrame = CFrame.lookAt(P(0, 330, 560), P(0, 20, 60))
	view.Parent = model
	model.Parent = if o.workspace then workspace else arenas
	local missing = {}
	for k in ctx.missing do
		table.insert(missing, k)
	end
	table.sort(missing)
	local summary = string.format(
		"EmberIsle built in %s: %d shell parts, %d lights, %d skins, %d props; missing templates: %s",
		model.Parent:GetFullName(),
		ctx.parts,
		ctx.lights,
		ctx.skins,
		ctx.props,
		if #missing > 0 then table.concat(missing, ", ") else "none"
	)
	model:SetAttribute("BuildSummary", summary)
	return summary
end

return Builder
