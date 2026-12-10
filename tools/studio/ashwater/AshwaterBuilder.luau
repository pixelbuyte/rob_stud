-- AshwaterBuilder: builds the Ashwater Caldera arena (map id "ashwater") as
-- ServerStorage.CrosswireArenas.Ashwater. Runs in Studio edit mode through
-- `node tools/studio/build-ashwater.mjs` (Studio MCP execute_luau), which appends a call to build().
--
-- Layers (see docs/blackline/maps/ashwater/README.md):
--   1. Gameplay shell: anchored Studio parts. Walls 1 stud thick, doorways 6 x 8, windows 4 x 3 (sill 4),
--      floors, stairs (invisible WedgePart ramps), ladders (TrussParts), mezzanines and roof hatches.
--      This is the only collision and raycast geometry for buildings.
--   2. Visual skin: Blender kit modules (tools/blender/build_ashwater_kit.py) cloned from
--      ServerStorage.AshwaterKit, CanCollide = false, CanQuery = false. Every skinned 8 x 12 wall panel has
--      an identical opening in the shell, so a visible doorway is always a real doorway. Shell parts under a
--      skin are fully transparent; where no kit module exists (or the kit is missing) the shell stays
--      visible with a Roblox material, so the map is playable as a graybox before any import.
--   3. Props: Tripo meshes cloned from ServerStorage.AshwaterProps (normalised in Blender by
--      tools/blender/process_ashwater_props.py).
--
-- Kit / prop template convention (set by normalize()): each template is a Model whose WorldPivot is the
-- bottom centre of its bounding box with identity rotation, its front (Blender -Y, the exterior face) facing
-- world -Z, i.e. the pivot's LookVector. Place with CFrame.lookAt(base, base + outwardNormal).
--
-- Coordinates: +X east, +Z south, water surface Y = 0, bay floor Y = -16 (FLOOR), quays and yards Y = 6,
-- resort terrace Y = 14, North Road Y = 30. Map footprint about 960 x 600 studs (playable ~880 x 520).
-- These are layout coordinates. The finished model is moved by ORIGIN (-6000, 0, 0), so the arena and its
-- Terrain water sit at world X -6480..-5520 and never overlap the arenas at the world origin (EmberIsle
-- uses +6000). The bay water is permanent Terrain (Builder.water), written by build() at the same offset.

local ServerStorage = game:GetService("ServerStorage")

local Builder = {}

local ORIGIN = Vector3.new(-6000, 0, 0)
-- Bay rectangle in layout coordinates (x0, x1, z0, z1): bay floor, Terrain water, the cliff ring sits on its rim.
local BAY = { -470, 470, -290, 290 }
-- Bay floor top. 16 studs of Terrain water over it: shallow water over a part floor renders almost clear
-- (Roblox tints water by depth), so the bay needs real depth to read as sea. Everything that stands in the
-- bay (quay walls, islets, causeway piers, piles, cliffs) goes down to FLOOR.
local FLOOR = -16
-- Global Terrain water look. Same values as tools/emberisle/write_terrain.mjs (the only other arena with
-- Terrain water), so whichever map is written last leaves the place looking the same.
local WATER_LOOK = {
	WaterColor = Color3.fromRGB(28, 112, 138),
	WaterTransparency = 0.3,
	WaterReflectance = 0.55,
	WaterWaveSize = 0.12,
	WaterWaveSpeed = 8,
}

local PANEL = 8
local COURSE = 12
local T = 1 -- wall thickness

-- { colour, material, jitter }: jitter (0..1) is a per-part brightness / warmth variation, so long runs of
-- the same style (quay walls, cliffs, paving, shed cladding) read as weathered patches instead of one flat tone.
local S = {
	Concrete = { Color3.fromRGB(138, 134, 126), Enum.Material.Concrete, 0.06 },
	Quay = { Color3.fromRGB(118, 112, 102), Enum.Material.Cobblestone, 0.07 }, -- quay walls (sides)
	Paving = { Color3.fromRGB(150, 144, 132), Enum.Material.Pavement, 0.05 }, -- quay and yard tops
	Asphalt = { Color3.fromRGB(52, 52, 56), Enum.Material.Asphalt, 0.04 },
	Steel = { Color3.fromRGB(104, 116, 122), Enum.Material.CorrodedMetal, 0.08 },
	Rust = { Color3.fromRGB(150, 78, 40), Enum.Material.CorrodedMetal, 0.1 },
	Grate = { Color3.fromRGB(82, 88, 94), Enum.Material.DiamondPlate, 0.04 },
	Dark = { Color3.fromRGB(34, 36, 40), Enum.Material.Metal },
	Stucco = { Color3.fromRGB(232, 218, 190), Enum.Material.Plaster, 0.05 },
	Terracotta = { Color3.fromRGB(176, 88, 56), Enum.Material.Brick, 0.06 },
	Tile = { Color3.fromRGB(212, 192, 160), Enum.Material.Limestone, 0.04 },
	Seawall = { Color3.fromRGB(186, 170, 142), Enum.Material.Sandstone, 0.06 }, -- resort terrace sides
	Wood = { Color3.fromRGB(116, 80, 52), Enum.Material.WoodPlanks, 0.08 },
	Teal = { Color3.fromRGB(32, 112, 120), Enum.Material.Metal },
	Hazard = { Color3.fromRGB(240, 170, 30), Enum.Material.SmoothPlastic },
	Basalt = { Color3.fromRGB(50, 48, 52), Enum.Material.Basalt, 0.08 },
	Rock = { Color3.fromRGB(86, 76, 68), Enum.Material.Rock, 0.1 },
	Moss = { Color3.fromRGB(78, 100, 54), Enum.Material.LeafyGrass, 0.1 },
	Scrub = { Color3.fromRGB(104, 96, 72), Enum.Material.Ground, 0.08 }, -- shelf and headland tops
	Sand = { Color3.fromRGB(122, 108, 84), Enum.Material.Sand, 0.05 },
	Lava = { Color3.fromRGB(255, 104, 24), Enum.Material.Neon },
	BlueTeam = { Color3.fromRGB(52, 138, 255), Enum.Material.SmoothPlastic },
	RedTeam = { Color3.fromRGB(236, 62, 58), Enum.Material.SmoothPlastic },
}

local FAMILY = { Corr = "Corr", Conc = "Conc", Stucco = "Stucco" }
-- Shipyard dry dock pit (plan rect incl. its 1-stud walls), open to the inlet at z 56.
local DOCK_CUT = { -301, -275, -25, 56 }
local FAMILY_SHELL = { Corr = S.Steel, Conc = S.Concrete, Stucco = S.Stucco }

local ctx: any = nil

-- ---------------------------------------------------------------------------------------------------------
-- Primitives
-- ---------------------------------------------------------------------------------------------------------
local function folder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

local function boxPart(parent: Instance, name: string, cf: CFrame, size: Vector3, style, opt: any?): BasePart
	local o = opt or {}
	local p: BasePart = Instance.new(o.class or "Part") :: any
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = style[1]
	if style[3] then
		-- Seeded per build, so a rebuild gives the same patchwork.
		local j = style[3]
		local k = 1 + ctx.rng:NextNumber(-j, j)
		local w = ctx.rng:NextNumber(-j, j) * 0.5
		local c = style[1]
		p.Color = Color3.new(
			math.clamp(c.R * k * (1 + w), 0, 1),
			math.clamp(c.G * k, 0, 1),
			math.clamp(c.B * k * (1 - w), 0, 1)
		)
	end
	p.Material = style[2]
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanTouch = false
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
	if o.reflect then
		p.Reflectance = o.reflect
	end
	p.Parent = parent
	ctx.parts += 1
	return p
end

local function aabb(parent, name, x0, x1, y0, y1, z0, z1, style, opt: any?): BasePart
	if x1 < x0 then
		x0, x1 = x1, x0
	end
	if y1 < y0 then
		y0, y1 = y1, y0
	end
	if z1 < z0 then
		z0, z1 = z1, z0
	end
	return boxPart(
		parent,
		name,
		CFrame.new((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2),
		Vector3.new(x1 - x0, y1 - y0, z1 - z0),
		style,
		opt
	)
end

-- Rectangle (a0, a1, b0, b1) minus a list of holes, as non-overlapping rectangles.
local function subtract(rect, holes)
	local pieces = { rect }
	for _, h in holes do
		local nextPieces = {}
		for _, r in pieces do
			local x0, x1, z0, z1 = r[1], r[2], r[3], r[4]
			local hx0, hx1, hz0, hz1 = h[1], h[2], h[3], h[4]
			if hx0 >= x1 or hx1 <= x0 or hz0 >= z1 or hz1 <= z0 then
				table.insert(nextPieces, r)
			else
				if x0 < hx0 then
					table.insert(nextPieces, { x0, hx0, z0, z1 })
				end
				if hx1 < x1 then
					table.insert(nextPieces, { hx1, x1, z0, z1 })
				end
				local mx0, mx1 = math.max(x0, hx0), math.min(x1, hx1)
				if z0 < hz0 then
					table.insert(nextPieces, { mx0, mx1, z0, hz0 })
				end
				if hz1 < z1 then
					table.insert(nextPieces, { mx0, mx1, hz1, z1 })
				end
			end
		end
		pieces = nextPieces
	end
	return pieces
end

local function overlaps(r, h): boolean
	return not (h[1] >= r[2] or h[2] <= r[1] or h[3] >= r[4] or h[4] <= r[3])
end

-- Clone a kit / prop template to `cf` (pivot = bottom centre, LookVector = front). Skin is never collidable.
local function place(parent: Instance, source: Instance?, name: string, cf: CFrame, solid: boolean?): Model?
	if source == nil then
		return nil
	end
	local tpl = source:FindFirstChild(name)
	if tpl == nil then
		ctx.missing[name] = true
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
			end
		end
	end
	m.Parent = parent
	if solid then
		ctx.props += 1
	else
		ctx.skins += 1
	end
	return m :: Model
end

local function skin(parent: Instance, name: string, cf: CFrame): Model?
	return place(parent, ctx.kit, name, cf, false)
end

local function prop(parent: Instance, name: string, pos: Vector3, yawDeg: number?, solid: boolean?): Model?
	local cf = CFrame.new(pos) * CFrame.Angles(0, math.rad(yawDeg or 0), 0)
	return place(parent, ctx.propsFolder, name, cf, if solid == nil then true else solid)
end

local function hasKit(name: string): boolean
	return ctx.kit ~= nil and ctx.kit:FindFirstChild(name) ~= nil
end

-- ---------------------------------------------------------------------------------------------------------
-- Building pieces
-- ---------------------------------------------------------------------------------------------------------
-- Wall along `dir` (unit X or Z) from base point `a` (on the centreline, at the floor), `len` studs long,
-- one 12-stud course per string in `courses`. Panel codes per 8 studs:
--   W plain, D door (6 x 8), N window (4 x 3, sill 4), R roller door (consumes 2 panels, 10 x 9 opening),
--   O open (no wall), X shell only (no skin), - nothing in this course (wall shorter here).
-- `holes` adds custom openings in wall coordinates {u0, u1, v0, v1} (v from the base); panels they touch keep
-- a visible shell and no skin. `n` = outward normal (exterior faces it).
local function wall(parent: Instance, name: string, spec)
	local a: Vector3, dir: Vector3, n: Vector3 = spec.a, spec.dir, spec.n
	local family = spec.family
	local shellStyle = spec.style or FAMILY_SHELL[family]
	local nP = math.floor(spec.len / PANEL + 0.5)
	local holes = table.clone(spec.holes or {})
	local custom = table.clone(spec.holes or {})
	local cells = {}
	for c, row in spec.courses do
		local v0 = (c - 1) * COURSE
		local i = 0
		while i < nP do
			local ch = string.sub(row, i + 1, i + 1)
			local u0 = i * PANEL
			local cell = { c = c, i = i, u0 = u0, v0 = v0, kind = ch, w = 1 }
			if ch == "D" then
				table.insert(holes, { u0 + 1, u0 + 7, v0, v0 + 8 })
			elseif ch == "N" then
				table.insert(holes, { u0 + 2, u0 + 6, v0 + 4, v0 + 7 })
			elseif ch == "R" then
				table.insert(holes, { u0 + 3, u0 + 13, v0, v0 + 9 })
				cell.w = 2
				i += 1
			end
			table.insert(cells, cell)
			i += 1
		end
	end
	local function toWorld(u: number, v: number): Vector3
		return a + dir * u + Vector3.yAxis * v
	end
	local function shellPiece(r, transparent: boolean)
		local center = toWorld((r[1] + r[2]) / 2, (r[3] + r[4]) / 2)
		boxPart(
			parent,
			name,
			CFrame.fromMatrix(center, dir, Vector3.yAxis),
			Vector3.new(r[2] - r[1], r[4] - r[3], T),
			shellStyle,
			{ transparency = if transparent then 1 else nil }
		)
	end
	-- Merge runs of plain skinned (or plain unskinned) panels per course into one shell part.
	local run: any = nil
	local function flush()
		if run then
			shellPiece({ run.u0, run.u1, run.v0, run.v0 + COURSE }, run.skinned)
			run = nil
		end
	end
	for _, cell in cells do
		local rect = { cell.u0, cell.u0 + PANEL * cell.w, cell.v0, cell.v0 + COURSE }
		local kind = cell.kind
		local touchedByCustom = false
		for _, h in custom do
			if overlaps(rect, h) then
				touchedByCustom = true
			end
		end
		if kind == "O" or kind == "-" then
			flush()
		elseif kind == "W" and not touchedByCustom then
			local skinned = hasKit("AW_Wall" .. family)
			if run and run.skinned == skinned and run.v0 == cell.v0 and run.u1 == cell.u0 then
				run.u1 = rect[2]
			else
				flush()
				run = { u0 = rect[1], u1 = rect[2], v0 = cell.v0, skinned = skinned }
			end
			if skinned then
				local base = toWorld(cell.u0 + PANEL / 2, cell.v0)
				skin(parent, "AW_Wall" .. family, CFrame.lookAt(base, base + n))
			end
		else
			flush()
			local module = nil
			if not touchedByCustom then
				if kind == "D" then
					module = "AW_Wall" .. family .. "Door"
				elseif kind == "N" then
					module = "AW_Wall" .. family .. "Window"
				end
			end
			local skinned = module ~= nil and hasKit(module)
			for _, r in subtract(rect, holes) do
				shellPiece(r, skinned)
			end
			if skinned then
				local base = toWorld(cell.u0 + PANEL / 2, cell.v0)
				skin(parent, module :: string, CFrame.lookAt(base, base + n))
			elseif kind == "R" then
				local base = toWorld(cell.u0 + PANEL, cell.v0)
				skin(parent, "AW_RollerDoor", CFrame.lookAt(base, base + n))
			end
		end
	end
	flush()
end

-- Four walls around a centreline rectangle x0..x1, z0..z1 (multiples of 8). Each side spec: courses + holes.
-- North = -Z side, south = +Z side, west = -X, east = +X. X walls run west to east, Z walls north to south.
local function shell4(parent: Instance, name: string, x0, x1, z0, z1, floorY, family, sides)
	local function side(key, a, dir, n, len)
		local s = sides[key]
		if s then
			wall(parent, name .. "_" .. key, {
				a = a,
				dir = dir,
				n = n,
				len = len,
				family = family,
				courses = s.courses,
				holes = s.holes,
				style = s.style,
			})
		end
	end
	side("N", Vector3.new(x0, floorY, z0), Vector3.xAxis, -Vector3.zAxis, x1 - x0)
	side("S", Vector3.new(x0, floorY, z1), Vector3.xAxis, Vector3.zAxis, x1 - x0)
	side("W", Vector3.new(x0, floorY, z0), Vector3.zAxis, -Vector3.xAxis, z1 - z0)
	side("E", Vector3.new(x1, floorY, z0), Vector3.zAxis, Vector3.xAxis, z1 - z0)
	-- Corner columns hide the overlapping panel ends.
	local h = 0
	for _, s in sides do
		h = math.max(h, #s.courses * COURSE)
	end
	for _, cx in { x0, x1 } do
		for _, cz in { z0, z1 } do
			for c = 0, h / COURSE - 1 do
				skin(parent, "AW_Column", CFrame.new(cx, floorY + c * COURSE, cz))
			end
		end
	end
end

-- Floor slab with its walking surface at `top` (holes in plan: {x0, x1, z0, z1}). With a floor skin the slab
-- top sits 0.05 below the skin top so they don't z-fight.
local function slab(parent, name, x0, x1, z0, z1, top, thick, style, holes, skinName: string?)
	local useSkin = skinName ~= nil and hasKit(skinName)
	local t = if useSkin then top - 0.05 else top
	for _, r in subtract({ x0, x1, z0, z1 }, holes or {}) do
		aabb(parent, name, r[1], r[2], t - thick, t, r[3], r[4], style)
	end
	if useSkin then
		local x = x0
		while x + PANEL <= x1 + 0.01 do
			local z = z0
			while z + PANEL <= z1 + 0.01 do
				local tile = { x, x + PANEL, z, z + PANEL }
				local blocked = false
				for _, h in holes or {} do
					if overlaps(tile, h) then
						blocked = true
					end
				end
				if not blocked then
					skin(parent, skinName :: string, CFrame.new(x + PANEL / 2, top - 0.5, z + PANEL / 2))
				end
				z += PANEL
			end
			x += PANEL
		end
	end
end

-- Steel stair: 12 rise over 16 run, 4 wide. `bottom` = centre of the bottom edge at the lower floor, `d` = the
-- horizontal climbing direction. Collision is an invisible WedgePart ramp (high end at the wedge's back, +Z).
local function stair(parent, name, bottom: Vector3, d: Vector3, rise: number?)
	local r = rise or 12
	local run = r * 16 / 12
	local mid = bottom + d * (run / 2) + Vector3.yAxis * (r / 2)
	local skinned = r == 12 and hasKit("AW_Stair")
	boxPart(parent, name, CFrame.lookAt(mid, mid - d), Vector3.new(4, r, run), S.Grate, {
		class = "WedgePart",
		transparency = if skinned then 1 else nil,
	})
	if skinned then
		local base = bottom + d * (run / 2)
		skin(parent, "AW_Stair", CFrame.lookAt(base, base - d))
	end
end

-- Safety rail from p0 to p1 (horizontal, along X or Z) standing on height y. The shell rail blocks movement
-- but not shots (CanQuery = false): the visible rail is mostly air.
local function rail(parent, name, p0: Vector3, p1: Vector3)
	local len = (p1 - p0).Magnitude
	local dir = (p1 - p0).Unit
	local skinned = hasKit("AW_Rail")
	local covered = if skinned then math.floor(len / PANEL + 0.01) * PANEL else 0
	if covered > 0 then
		local c = p0 + dir * (covered / 2) + Vector3.yAxis * 1.75
		boxPart(parent, name, CFrame.fromMatrix(c, dir, Vector3.yAxis), Vector3.new(covered, 3.5, 0.5), S.Hazard, {
			transparency = 1,
			query = false,
		})
	end
	if len - covered > 0.01 then
		local c = p0 + dir * ((covered + len) / 2) + Vector3.yAxis * 1.75
		boxPart(parent, name, CFrame.fromMatrix(c, dir, Vector3.yAxis), Vector3.new(len - covered, 3.5, 0.5), S.Hazard, {
			query = false,
		})
	end
	if skinned then
		local k = 0
		while (k + 1) * PANEL <= len + 0.01 do
			local base = p0 + dir * (k * PANEL + PANEL / 2)
			skin(parent, "AW_Rail", CFrame.fromMatrix(base, dir, Vector3.yAxis))
			k += 1
		end
	end
end

-- Ladder: a climbable TrussPart (invisible under the ladder skin) from y0 to y1 at (x, z). `face` = the
-- direction the climber faces (toward the wall).
local function ladder(parent, name, x, z, y0, y1, face: Vector3)
	local skinned = hasKit("AW_Ladder")
	aabb(parent, name, x - 1, x + 1, y0, y1, z - 1, z + 1, S.Steel, {
		class = "TrussPart",
		transparency = if skinned then 1 else nil,
	})
	if skinned then
		local y = y0
		while y < y1 - 0.5 do
			local base = Vector3.new(x, y, z)
			skin(parent, "AW_Ladder", CFrame.lookAt(base, base - face))
			y += 12
		end
	end
end

-- Roof with a 4 x 4 hatch at (hx, hz) and a 3-stud parapet. Ladder comes from `ladderFrom` below.
local function roof(parent, name, x0, x1, z0, z1, top, hatch, ladderFrom: number?, ladderFace: Vector3?, gapS: { number }?)
	local holes = {}
	if hatch then
		table.insert(holes, { hatch.X - 2, hatch.X + 2, hatch.Z - 2, hatch.Z + 2 })
	end
	slab(parent, name, x0 - 0.5, x1 + 0.5, z0 - 0.5, z1 + 0.5, top, 1, S.Concrete, holes)
	if hasKit("AW_RoofCorr") then
		local x = x0
		while x + PANEL <= x1 + 0.01 do
			local z = z0
			while z + PANEL <= z1 + 0.01 do
				local tile = { x, x + PANEL, z, z + PANEL }
				if not (hatch and overlaps(tile, holes[1])) then
					skin(parent, "AW_RoofCorr", CFrame.new(x + PANEL / 2, top, z + PANEL / 2))
				end
				z += PANEL
			end
			x += PANEL
		end
	end
	-- Parapet (visible shell, low cover on the roof).
	local p = 1.5
	aabb(parent, name .. "_Parapet", x0 - 0.5, x1 + 0.5, top, top + p, z0 - 0.5, z0 + 0.5, S.Rust)
	if gapS then
		aabb(parent, name .. "_Parapet", x0 - 0.5, gapS[1], top, top + p, z1 - 0.5, z1 + 0.5, S.Rust)
		aabb(parent, name .. "_Parapet", gapS[2], x1 + 0.5, top, top + p, z1 - 0.5, z1 + 0.5, S.Rust)
	else
		aabb(parent, name .. "_Parapet", x0 - 0.5, x1 + 0.5, top, top + p, z1 - 0.5, z1 + 0.5, S.Rust)
	end
	aabb(parent, name .. "_Parapet", x0 - 0.5, x0 + 0.5, top, top + p, z0 + 0.5, z1 - 0.5, S.Rust)
	aabb(parent, name .. "_Parapet", x1 - 0.5, x1 + 0.5, top, top + p, z0 + 0.5, z1 - 0.5, S.Rust)
	if hatch then
		-- Low curb shell (0.6) so climbers can step out; the skin curb is the visible 1-stud frame.
		local hx, hz = hatch.X, hatch.Z
		local skinned = hasKit("AW_RoofHatch")
		local opt = { transparency = if skinned then 1 else nil }
		aabb(parent, name .. "_Curb", hx - 3, hx + 3, top, top + 0.6, hz - 3, hz - 2, S.Concrete, opt)
		aabb(parent, name .. "_Curb", hx - 3, hx + 3, top, top + 0.6, hz + 2, hz + 3, S.Concrete, opt)
		aabb(parent, name .. "_Curb", hx - 3, hx - 2, top, top + 0.6, hz - 2, hz + 2, S.Concrete, opt)
		aabb(parent, name .. "_Curb", hx + 2, hx + 3, top, top + 0.6, hz - 2, hz + 2, S.Concrete, opt)
		skin(parent, "AW_RoofHatch", CFrame.new(hx, top, hz))
		if ladderFrom then
			-- The truss is centred on the far edge of the 4 x 4 hole (offset 2 studs against `face`, half of it under
			-- the slab), so the climber, who hangs about 0.9 studs off its `face` side, has ~1.1 studs of hole behind
			-- them. Centred (or offset 1), climbers caught the slab edge and stalled under the roof (playtest
			-- 2026-12-08). At the top they step over the truss head onto the roof.
			local f = ladderFace or Vector3.zAxis
			ladder(parent, name .. "_Ladder", hx - 2 * f.X, hz - 2 * f.Z, ladderFrom, top + 2.5, f)
		end
	end
end

-- Simple cover pieces (Studio parts) until the shared kit's barriers / crates land.
local function crate(parent, x, z, y, w, h, style)
	return aabb(parent, "Crate", x - w / 2, x + w / 2, y, y + h, z - w / 2, z + w / 2, style or S.Wood)
end

local function barrier(parent, p0: Vector3, p1: Vector3, h: number?)
	local len = (p1 - p0).Magnitude
	local dir = (p1 - p0).Unit
	local hh = h or 3.5
	local c = (p0 + p1) / 2 + Vector3.yAxis * hh / 2
	return boxPart(parent, "Barrier", CFrame.fromMatrix(c, dir, Vector3.yAxis), Vector3.new(len, hh, 1.6), S.Concrete)
end

-- Horizontal slab between two plan points (bridges / causeways), top at y, any angle.
local function deck(parent, name, p0: Vector3, p1: Vector3, width, y, thick, style, rails: boolean?)
	local flat0, flat1 = Vector3.new(p0.X, y, p0.Z), Vector3.new(p1.X, y, p1.Z)
	local len = (flat1 - flat0).Magnitude
	local dir = (flat1 - flat0).Unit
	local c = (flat0 + flat1) / 2 - Vector3.yAxis * thick / 2
	boxPart(parent, name, CFrame.fromMatrix(c, dir, Vector3.yAxis), Vector3.new(len, thick, width), style)
	local side = dir:Cross(Vector3.yAxis)
	if rails then
		for _, s in { -1, 1 } do
			local o = side * s * (width / 2 - 0.8)
			-- Waist-high concrete curb with gaps every 24 studs (cover, and you can drop to the water).
			local k = 0
			while k * 24 + 16 <= len do
				local a = flat0 + dir * (k * 24 + 4) + o
				local b = flat0 + dir * (k * 24 + 16) + o
				barrier(parent, a, b, 3)
				k += 1
			end
		end
	end
	-- Piers under the deck.
	local k = 12
	while k < len - 4 do
		local p = flat0 + dir * k
		aabb(parent, name .. "_Pier", p.X - 2, p.X + 2, FLOOR, y - thick, p.Z - 2, p.Z + 2, S.Concrete)
		k += 24
	end
end

-- Ramp between two heights along a plan direction (visible concrete wedge).
local function ramp(parent, name, bottom: Vector3, d: Vector3, rise: number, run: number, width: number, style)
	local mid = bottom + d * (run / 2) + Vector3.yAxis * (rise / 2)
	return boxPart(parent, name, CFrame.lookAt(mid, mid - d), Vector3.new(width, rise, run), style or S.Concrete, {
		class = "WedgePart",
	})
end

-- Ceiling lamps: a grid of small neon panels hung under `ceiling`, each with one PointLight. Visual only
-- (no collision, no query). Spacing ~16-24 studs keeps the light count low for mobile.
local LAMP = { Color3.fromRGB(255, 222, 170), Enum.Material.Neon }
local function lamps(parent, name, x0, x1, z0, z1, ceiling, spacing: number?)
	local step = spacing or 16
	local nx = math.max(1, math.floor((x1 - x0) / step + 0.5))
	local nz = math.max(1, math.floor((z1 - z0) / step + 0.5))
	for i = 1, nx do
		for k = 1, nz do
			local x = x0 + (i - 0.5) * (x1 - x0) / nx
			local z = z0 + (k - 0.5) * (z1 - z0) / nz
			local p = boxPart(parent, name, CFrame.new(x, ceiling - 0.55, z), Vector3.new(2.4, 0.3, 1.2), LAMP, {
				collide = false,
				query = false,
				shadow = false,
			})
			local l = Instance.new("PointLight")
			l.Range = 22
			l.Brightness = 0.7
			l.Color = LAMP[1]
			l.Shadows = false
			l.Parent = p
			ctx.lights += 1
		end
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- Zones
-- ---------------------------------------------------------------------------------------------------------
local function buildTerrain(root: Instance)
	local f = folder(root, "Terrain")
	-- Bay floor and water.
	-- The shipyard dry dock is carved out of the bay floor and the shipyard land (DOCK_CUT).
	-- It lives in a "Bounds" folder: PropSystem never stands random props on a Bounds part (they landed under
	-- the water) and clamps its search to the Bounds box (the whole map).
	-- The bay floor and the water are Terrain (Builder.water: sand FLOOR - 4..FLOOR, water FLOOR..0 over BAY).
	-- The floor must not be a part: Studio does not render Terrain water above a big part floor (the voxels
	-- are there, the bay just shows the floor). Bounds keeps one invisible marker part, far under the floor,
	-- only for its X/Z extent.
	local bounds = folder(f, "Bounds")
	aabb(bounds, "BoundsMarker", BAY[1], BAY[2], FLOOR - 64, FLOOR - 63, BAY[3], BAY[4], S.Sand, {
		transparency = 1,
		collide = false,
		query = false,
		shadow = false,
	})
	local Y = 6
	-- Land masses (quay walls go down to the bay floor). Each is a body in its side style with a 0.4-stud cap
	-- in its top style (paving on quays, scrub and grass on the headlands), so a quay reads as a cobbled wall
	-- with a paved top instead of one grey block. Heights are unchanged: the cap ends at the old top.
	local land = {
		{ "Shipyard", -440, -160, -170, 56, Y, S.Quay, S.Paving },
		{ "ShipyardSpit", -440, -336, 56, 140, Y, S.Rock, S.Scrub },
		{ "BlueShore", -200, -150, 56, 150, Y, S.Quay, S.Paving },
		{ "BlueHead", -260, -200, 110, 210, Y, S.Rock, S.Moss },
		-- Red is the point reflection of blue through the island centre.
		{ "RedShore", 150, 200, -150, -56, Y, S.Quay, S.Paving },
		{ "RedHead", 200, 260, -210, -110, Y, S.Rock, S.Moss },
		{ "Relay", -56, 56, -48, 48, Y, S.Quay, S.Paving },
		{ "Fishery", 40, 300, 160, 262, Y, S.Quay, S.Paving },
		{ "Boardwalk", 200, 244, -110, 160, Y, S.Wood },
		{ "Resort", 244, 440, -150, 190, 14, S.Seawall, S.Tile },
		{ "NorthShelf", -440, 440, -262, -206, 30, S.Rock, S.Scrub },
	}
	for _, l in land do
		local name, x0, x1, z0, z1, top, style, cap = l[1], l[2], l[3], l[4], l[5], l[6], l[7], l[8]
		for _, r in subtract({ x0, x1, z0, z1 }, { DOCK_CUT }) do
			aabb(f, name, r[1], r[2], FLOOR, if cap then top - 0.4 else top, r[3], r[4], style)
			if cap then
				aabb(f, name .. "Top", r[1], r[2], top - 0.4, top, r[3], r[4], cap)
			end
		end
	end
	-- North Road asphalt on the shelf, with crash barriers on the bay edge.
	aabb(f, "NorthRoad", -420, 420, 30, 30.2, -246, -222, S.Asphalt)
	for x = -400, 380, 40 do
		barrier(f, Vector3.new(x, 30, -207), Vector3.new(x + 24, 30, -207), 2.5)
	end
	-- West ramp: shipyard (Y 6) up to the road (Y 30) along -Z at x -420..-396.
	ramp(f, "RoadRampWest", Vector3.new(-408, Y, -170), -Vector3.zAxis, 24, 36, 24, S.Asphalt)
	aabb(f, "RampFill", -420, -396, FLOOR, Y, -206, -170, S.Rock)
	-- East ramp: resort terrace (Y 14) up to the road along -Z.
	ramp(f, "RoadRampEast", Vector3.new(404, 14, -150), -Vector3.zAxis, 16, 56, 24, S.Asphalt)
	aabb(f, "RampFill", 392, 416, FLOOR, 14, -206, -150, S.Rock)
	-- Red footpath: red shore (Y 6) up to the road.
	ramp(f, "RedRoadRamp", Vector3.new(230, Y, -150), -Vector3.zAxis, 24, 56, 12, S.Concrete)
	-- Yard ramp: shipyard yard (Y 6) up to the road at x -230, the blue-side counterpart of the red footpath
	-- (without it blue's nearest way up is the far-west ramp: 889 studs from the blue pad to mid-road).
	ramp(f, "YardRoadRamp", Vector3.new(-230, Y, -170), -Vector3.zAxis, 24, 36, 12, S.Concrete)
	aabb(f, "RampFill", -236, -224, FLOOR, Y, -206, -170, S.Rock)
	-- Resort seawall stairs: boardwalk (Y 6) to terrace (Y 14), three flights facing the bay.
	for _, z in { -60, 20, 120 } do
		ramp(f, "TerraceSteps", Vector3.new(232, Y, z), Vector3.xAxis, 8, 12, 12, S.Tile)
	end
	ramp(f, "RedHeadToResort", Vector3.new(232, Y, -130), Vector3.xAxis, 8, 12, 16, S.Tile)
	-- Slipways out of the water (wading routes): concrete ramps from 4 studs under the surface up to the quay
	-- top (Y -4 to Y 6 over SLIP_RUN). Each foot sits SLIP_RUN out from the quay face so the ramp top lands flush
	-- with the edge, with no step. The 2026-12-09 Play test found the old 12-stud ramps too steep (players stuck
	-- Swimming at the waterline), three of them ending in a 1.7-2.1 stud step, and the two shore slipways sitting
	-- under the NE/SW causeway decks. The shore ones now sit at z +-130, about 20 studs clear of the causeways.
	local SLIP_RUN = 20
	local slips = {
		{ Vector3.new(-160 + SLIP_RUN, -4, 20), -Vector3.xAxis }, -- shipyard east quay (face x -160)
		{ Vector3.new(-30, -4, 48 + SLIP_RUN), -Vector3.zAxis }, -- relay south (face z 48)
		{ Vector3.new(30, -4, -48 - SLIP_RUN), Vector3.zAxis }, -- relay north (face z -48)
		{ Vector3.new(120, -4, 160 - SLIP_RUN), Vector3.zAxis }, -- fishery (face z 160)
		{ Vector3.new(200 - SLIP_RUN, -4, 40), Vector3.xAxis }, -- boardwalk (face x 200)
		{ Vector3.new(-150 + SLIP_RUN, -4, 130), -Vector3.xAxis }, -- blue shore (face x -150)
		{ Vector3.new(150 - SLIP_RUN, -4, -130), Vector3.xAxis }, -- red shore (face x 150), blue's point reflection
	}
	-- Slipway markers so a swimmer can find the way out: an amber band on the quay at the ramp top (0.2 proud,
	-- non-colliding, so nothing trips) and two hazard posts with amber neon caps on the quay just outside the
	-- 12-stud ramp width. One low PointLight per slipway (mobile light budget). Styles have no colour jitter,
	-- so the seeded patchwork of later parts is unchanged.
	local BEACON = { Color3.fromRGB(255, 170, 40), Enum.Material.Neon }
	for _, s in slips do
		ramp(f, "Slipway", s[1], s[2], 10, SLIP_RUN, 12, S.Concrete)
		local d: Vector3 = s[2]
		local side = d:Cross(Vector3.yAxis)
		local top = s[1] + d * SLIP_RUN + Vector3.yAxis * 10 -- ramp top edge centre, flush with the quay at Y 6
		local bandC = top + d * 0.5 + Vector3.yAxis * 0.1
		boxPart(f, "SlipwayBand", CFrame.lookAt(bandC, bandC + d), Vector3.new(12, 0.2, 1), S.Hazard, {
			collide = false,
			query = false,
			shadow = false,
		})
		for i, sgn in { 1, -1 } do
			local base = top + side * (sgn * 6.6) + d * 0.6
			boxPart(f, "SlipwayPost", CFrame.new(base + Vector3.yAxis * 3.5), Vector3.new(0.6, 7, 0.6), S.Hazard)
			local cap = boxPart(f, "SlipwayBeacon", CFrame.new(base + Vector3.yAxis * 7.45), Vector3.new(0.9, 0.9, 0.9), BEACON, {
				collide = false,
				query = false,
				shadow = false,
			})
			if i == 1 then
				local l = Instance.new("PointLight")
				l.Range = 14
				l.Brightness = 0.6
				l.Color = BEACON[1]
				l.Shadows = false
				l.Parent = cap
				ctx.lights += 1
			end
		end
	end
	-- Cliff ring (unclimbable, visible boundary).
	local rng = Random.new(1207)
	local function cliffRun(x0, x1, z0, z1, baseY, minH, maxH)
		local alongX = (x1 - x0) > (z1 - z0)
		local len = if alongX then x1 - x0 else z1 - z0
		local pos = 0
		while pos < len do
			local w = rng:NextNumber(28, 52)
			local h = rng:NextNumber(minH, maxH)
			local a0, a1 = pos, math.min(len, pos + w + 6)
			if alongX then
				aabb(f, "Cliff", x0 + a0, x0 + a1, baseY, baseY + h, z0, z1, if rng:NextNumber() < 0.3 then S.Rock else S.Basalt)
				aabb(f, "CliffMoss", x0 + a0 + 3, x0 + a1 - 3, baseY + h, baseY + h + 2, z0 + 2, z1 - 2, S.Moss)
			else
				aabb(f, "Cliff", x0, x1, baseY, baseY + h, z0 + a0, z0 + a1, if rng:NextNumber() < 0.3 then S.Rock else S.Basalt)
				aabb(f, "CliffMoss", x0 + 2, x1 - 2, baseY + h, baseY + h + 2, z0 + a0 + 3, z0 + a1 - 3, S.Moss)
			end
			pos += w
		end
	end
	cliffRun(-480, 480, -300, -262, 30, 40, 70) -- behind the North Road
	cliffRun(-480, -440, -262, 300, FLOOR, 70, 100) -- west
	cliffRun(440, 480, -262, 300, FLOOR, 70, 100) -- east
	cliffRun(-440, 440, 262, 300, FLOOR, 44, 70) -- south
	-- Tunnels: two rock spurs over the North Road, each a 40-long tunnel 20 wide x 15 tall.
	for _, tx in { -120, 150 } do
		aabb(f, "TunnelRock", tx - 20, tx + 20, 45, 70, -262, -206, S.Basalt)
		aabb(f, "TunnelRock", tx - 20, tx + 20, 30, 45, -262, -246, S.Basalt)
		aabb(f, "TunnelRock", tx - 20, tx + 20, 30, 45, -222, -206, S.Basalt)
		aabb(f, "TunnelLight", tx - 18, tx + 18, 44.6, 45, -235, -233, S.Lava, { collide = false, query = false })
		for _, s in { -1, 1 } do
			local base = Vector3.new(tx + s * 20, 30, -234)
			skin(f, "AW_TunnelPortal", CFrame.lookAt(base, base + Vector3.xAxis * s))
		end
	end
	-- Rocky islets in the bay (cover for waders), tetrapods and buoys are props.
	for _, r in { { -110, -90, 10 }, { 90, 90, 9 }, { 100, -40, 12 }, { -100, 110, 8 } } do
		aabb(f, "Islet", r[1] - r[3], r[1] + r[3], FLOOR, 5, r[2] - r[3] * 0.7, r[2] + r[3] * 0.7, S.Basalt)
		aabb(f, "IsletMoss", r[1] - r[3] + 2, r[1] + r[3] - 2, 5, 6, r[2] - r[3] * 0.7 + 1, r[2] + r[3] * 0.7 - 1, S.Moss)
	end
	-- Volcano backdrop (decoration only, far beyond the north cliffs).
	local v = folder(root, "Backdrop")
	for i = 0, 7 do
		local r = 420 - i * 48
		local y0 = 60 + i * 34
		local p = boxPart(v, "Volcano", CFrame.new(0, y0 + 17, -820) * CFrame.Angles(0, math.rad(i * 11), 0), Vector3.new(r * 2, 34, r * 2), S.Basalt, {
			collide = false,
			query = false,
			shadow = false,
		})
		p.Shape = Enum.PartType.Cylinder
		p.CFrame = CFrame.new(0, y0 + 17, -820) * CFrame.Angles(0, 0, math.rad(90))
		p.Size = Vector3.new(34, r * 2, r * 2)
	end
	for i, ang in { -30, 10, 40 } do
		local a = math.rad(ang)
		aabb(v, "LavaFlow", math.sin(a) * 120 - 6, math.sin(a) * 120 + 6, 120 + i * 20, 300, -820 + 100, -820 + 140, S.Lava, {
			collide = false,
			query = false,
			shadow = false,
		})
	end
	aabb(v, "LavaCrater", -60, 60, 330, 334, -880, -760, S.Lava, { collide = false, query = false, shadow = false })
end

-- SHIPYARD SHED (vertical slice): flooded dry dock, boat, ground walkways, two stairs, U-shaped mezzanine with
-- an office, doors on every side, a roller door, a sea gate, an exterior stair and a roof hatch.
local function buildShipyardShed(parent: Instance)
	local f = folder(parent, "ShipyardShed")
	local x0, x1, z0, z1 = -320, -256, -40, 48 -- wall centrelines: 64 x 88
	local Y = 6 -- yard level (the land block is the floor; a thin slab on top avoids z-fighting)
	local MZ = Y + 12 -- mezzanine walking surface
	local RF = Y + 25 -- roof walking surface (walls are 24 tall, slab 1)
	local dockX0, dockX1, dockZ0 = -300, -276, -24 -- dock pit (open to the south / inlet)
	local dockFloor = -6
	slab(f, "Floor", x0 + 0.5, x1 - 0.5, z0 + 0.5, z1 - 0.5, Y + 0.2, 0.2, S.Concrete, { { dockX0 - 1, dockX1 + 1, dockZ0 - 1, 64 } })
	-- Dock pit: floor, walls down to the pit floor (inside DOCK_CUT), hazard copings.
	aabb(f, "DockFloor", dockX0, dockX1, dockFloor - 1, dockFloor, dockZ0, 56, S.Concrete)
	aabb(f, "DockWall", dockX0 - 1, dockX0, dockFloor - 1, Y, dockZ0 - 1, 56, S.Concrete)
	aabb(f, "DockWall", dockX1, dockX1 + 1, dockFloor - 1, Y, dockZ0 - 1, 56, S.Concrete)
	aabb(f, "DockWall", dockX0, dockX1, dockFloor - 1, Y, dockZ0 - 1, dockZ0, S.Concrete)
	aabb(f, "DockCoping", dockX0 - 1, dockX0, Y, Y + 0.3, dockZ0 - 1, 56, S.Hazard)
	aabb(f, "DockCoping", dockX1, dockX1 + 1, Y, Y + 0.3, dockZ0 - 1, 56, S.Hazard)
	aabb(f, "DockCoping", dockX0, dockX1, Y, Y + 0.3, dockZ0 - 1, dockZ0, S.Hazard)
	-- Exit stair from the pit floor to the dock-head walkway (rises north against the pit's east side).
	stair(f, "DockStair", Vector3.new(dockX1 - 3, dockFloor, dockZ0 + 16), -Vector3.zAxis)
	-- Keel blocks under the boat (cover in the pit).
	for _, kz in { -6, 6, 18, 30 } do
		aabb(f, "KeelBlock", -291, -285, dockFloor, dockFloor + 3, kz - 1.5, kz + 1.5, S.Wood)
	end

	-- Walls: two 12-stud courses. North/south walls 8 panels along X, west/east 11 panels along Z.
	shell4(f, "Wall", x0, x1, z0, z1, Y, FAMILY.Corr, {
		-- North: ground door (panel 1), roller door (panels 3-4) onto the dock-head walkway.
		N = { courses = { "WDWRWWWW", "NWNWWNWN" } },
		-- South (quay apron): a door from each walkway and the sea gate over the dock (custom hole).
		S = { courses = { "DWXXXWWD", "NWXXXWWN" }, holes = { { dockX0 - x0, dockX1 - x0, -12, 16 } } },
		-- West: two ground doors, clerestory windows on the mezzanine course.
		W = { courses = { "WWDWWWWWDWW", "WNWNWNWNWNW" } },
		-- East: two ground doors, windows, a mezzanine door (panel 5, z 0..8) to the exterior stair.
		E = { courses = { "WDWWNWNWWDW", "NWNWNDNWNWN" } },
	})

	-- Mezzanine at Y 18: west 9.5 wide, north 24 deep (office + walkway), east 9.5 wide.
	for _, r in { { x0 + 0.5, x0 + 10, z0 + 0.5, z1 - 0.5 }, { x0 + 10, x1 - 10, z0 + 0.5, -16 }, { x1 - 10, x1 - 0.5, z0 + 0.5, z1 - 0.5 } } do
		slab(f, "Mezzanine", r[1], r[2], r[3], r[4], MZ, 0.8, S.Grate)
	end
	for _, cz in { -24, -12, 12, 36 } do -- west columns (clear of stair A at z -8..8)
		aabb(f, "Column", x0 + 9, x0 + 10, Y, MZ - 0.8, cz - 0.5, cz + 0.5, S.Rust)
	end
	for _, cz in { -24, -4, 4, 40 } do -- east columns (clear of stair B at z 14..30)
		aabb(f, "Column", x1 - 10, x1 - 9, Y, MZ - 0.8, cz - 0.5, cz + 0.5, S.Rust)
	end
	-- Rails on the open edges, gaps where the stairs arrive.
	rail(f, "Rail", Vector3.new(x0 + 10, MZ, -16), Vector3.new(x0 + 10, MZ, -8))
	rail(f, "Rail", Vector3.new(x0 + 10, MZ, 8), Vector3.new(x0 + 10, MZ, z1 - 0.5))
	rail(f, "Rail", Vector3.new(x0 + 10, MZ, -16), Vector3.new(x1 - 10, MZ, -16))
	rail(f, "Rail", Vector3.new(x1 - 10, MZ, -16), Vector3.new(x1 - 10, MZ, 14))
	rail(f, "Rail", Vector3.new(x1 - 10, MZ, 30), Vector3.new(x1 - 10, MZ, z1 - 0.5))
	-- Stair A: west walkway, rises north, top at z -8 beside the west mezzanine.
	stair(f, "StairA", Vector3.new(x0 + 12, Y, 8), -Vector3.zAxis)
	-- Stair B: east walkway, rises south, top at z 30 beside the east mezzanine.
	stair(f, "StairB", Vector3.new(x1 - 12, Y, 14), Vector3.zAxis)
	-- Office on the north mezzanine (16 x 16, x -304..-288, z -40..-24): door + window facing the hall.
	wall(f, "Office_S", { a = Vector3.new(-304, MZ, -24), dir = Vector3.xAxis, n = Vector3.zAxis, len = 16, family = FAMILY.Conc, courses = { "DN" } })
	wall(f, "Office_W", { a = Vector3.new(-304, MZ, -40), dir = Vector3.zAxis, n = -Vector3.xAxis, len = 16, family = FAMILY.Conc, courses = { "NW" } })
	wall(f, "Office_E", { a = Vector3.new(-288, MZ, -40), dir = Vector3.zAxis, n = Vector3.xAxis, len = 16, family = FAMILY.Conc, courses = { "WN" } })
	-- Roof with the hatch above the east mezzanine (north end); ladder from the mezzanine.
	roof(f, "Roof", x0, x1, z0, z1, RF, Vector3.new(x1 - 5, 0, z0 + 6), MZ, Vector3.xAxis) -- climber exits west, onto the roof
	lamps(f, "Lamp", x0 + 12, x1 - 12, -16, z1 - 4, RF - 1, 20) -- hall, under the roof
	lamps(f, "Lamp", x0 + 1, x0 + 9, -16, z1 - 4, MZ - 0.8, 20) -- under the west mezzanine
	lamps(f, "Lamp", x1 - 9, x1 - 1, -16, z1 - 4, MZ - 0.8, 20) -- under the east mezzanine
	lamps(f, "Lamp", x0 + 10, x1 - 10, z0 + 1, -17, MZ - 0.8, 24) -- under the north mezzanine
	lamps(f, "Lamp", -303, -289, -39, -25, MZ + 12, 16) -- office
	-- Exterior stair on the east side up to a landing at the mezzanine door.
	aabb(f, "ExtLanding", x1 + 0.5, x1 + 8, MZ - 0.8, MZ, -2, 10, S.Grate)
	stair(f, "ExtStair", Vector3.new(x1 + 3, Y, 26), -Vector3.zAxis)
	rail(f, "ExtRail", Vector3.new(x1 + 8, MZ, -2), Vector3.new(x1 + 8, MZ, 10))
	-- Quay apron edge on both sides of the dock channel.
	aabb(f, "ApronEdge", x0 - 4, dockX0 - 1, Y, Y + 0.4, 55, 56, S.Hazard)
	aabb(f, "ApronEdge", dockX1 + 1, x1 + 4, Y, Y + 0.4, 55, 56, S.Hazard)
	-- Ground floor cover.
	crate(f, -312, -30, Y + 0.2, 4, 4)
	crate(f, -312, -25, Y + 0.2, 4, 4)
	crate(f, -312, -25, Y + 4.2, 4, 4, S.Teal)
	crate(f, -264, 40, Y + 0.2, 4, 4)
	crate(f, -268, 40, Y + 0.2, 4, 4, S.Teal)
	crate(f, -312, 40, Y + 0.2, 4, 3)
	-- Props.
	prop(f, "aw_boat_hull", Vector3.new(-288, dockFloor + 3, 14), 0, true)
	prop(f, "aw_winch", Vector3.new(-313, Y + 0.2, 22), 90)
	prop(f, "aw_winch", Vector3.new(-263, Y + 0.2, -10), -90)
	return f
end

-- RELAY ISLAND bunker: 48 x 32 concrete. A central hall (z -8..8) with doors east and west, two rooms north
-- and two south, roof reached by an exterior stair and by a hatch; the relay tower stands on the roof.
local function buildRelay(parent: Instance)
	local f = folder(parent, "RelayBunker")
	local x0, x1, z0, z1 = -24, 24, -16, 16
	local Y = 6
	slab(f, "Floor", x0 + 0.5, x1 - 0.5, z0 + 0.5, z1 - 0.5, Y + 0.2, 0.2, S.Concrete)
	shell4(f, "Wall", x0, x1, z0, z1, Y, FAMILY.Conc, {
		N = { courses = { "WDNNDW" } },
		S = { courses = { "WNDDNW" } },
		W = { courses = { "WDWW" } },
		E = { courses = { "WWDW" } },
	})
	wall(f, "Inner_N", { a = Vector3.new(x0, Y, -8), dir = Vector3.xAxis, n = Vector3.zAxis, len = 48, family = FAMILY.Conc, courses = { "WDWWDW" } })
	wall(f, "Inner_S", { a = Vector3.new(x0, Y, 8), dir = Vector3.xAxis, n = -Vector3.zAxis, len = 48, family = FAMILY.Conc, courses = { "WDWWDW" } })
	wall(f, "Split_N", { a = Vector3.new(0, Y, -16), dir = Vector3.zAxis, n = Vector3.xAxis, len = 8, family = FAMILY.Conc, courses = { "W" } })
	wall(f, "Split_S", { a = Vector3.new(0, Y, 8), dir = Vector3.zAxis, n = Vector3.xAxis, len = 8, family = FAMILY.Conc, courses = { "W" } })
	-- Roof (top Y + 13) with a gap in the south parapet for the exterior stair, hatch in the NE room.
	roof(f, "Roof", x0, x1, z0, z1, Y + 13, Vector3.new(16, 0, -12), Y + 0.2, -Vector3.zAxis, { -4, 4 }) -- climber exits south
	lamps(f, "Lamp", x0 + 1, x1 - 1, -7, 7, Y + 12, 16) -- hall
	lamps(f, "Lamp", x0 + 1, x1 - 1, z0 + 1, -9, Y + 12, 24) -- north rooms
	lamps(f, "Lamp", x0 + 1, x1 - 1, 9, z1 - 1, Y + 12, 24) -- south rooms
	stair(f, "RoofStair", Vector3.new(-4 - 13 * 16 / 12, Y, 19), Vector3.xAxis, 13)
	aabb(f, "StairLanding", -4, 4, Y + 12, Y + 13, 16.5, 22, S.Grate)
	prop(f, "aw_relay_tower", Vector3.new(-8, Y + 13, -4), 0, true)
	for _, p in { { -44, -30 }, { 44, 30 }, { -40, 34 }, { 40, -34 } } do
		barrier(f, Vector3.new(p[1] - 6, Y, p[2]), Vector3.new(p[1] + 6, Y, p[2]))
	end
	for _, t in { { -58, -40 }, { -60, 24 }, { 58, 36 }, { 60, -10 }, { 20, -52 }, { -10, 52 } } do
		prop(f, "aw_tetrapod", Vector3.new(t[1], 0, t[2]), t[1] * 3)
	end
	return f
end

-- RESORT hotel: 48 x 96 stucco on the terrace (Y 14). Lobby with a double-height south half, upper floor
-- (north half + east gallery) with three rooms off a hall, roof terrace with a hatch.
local function buildResort(parent: Instance)
	local f = folder(parent, "ResortHotel")
	local x0, x1, z0, z1 = 304, 352, -40, 56
	local Y = 14
	local F2 = Y + 12
	slab(f, "Floor", x0 + 0.5, x1 - 0.5, z0 + 0.5, z1 - 0.5, Y + 0.2, 0.2, S.Tile, nil, "AW_FloorTile")
	shell4(f, "Wall", x0, x1, z0, z1, Y, FAMILY.Stucco, {
		W = { courses = { "NNDNNDNNDNNN", "NNNNNNNNNNNN" } }, -- bay facade
		E = { courses = { "WNWDWNWWNWDW", "WNWNWNWNWNWN" } },
		N = { courses = { "WDWNWW", "WNWNWN" } },
		S = { courses = { "WNWDNW", "WNWNWN" } },
	})
	local hole = { 320, 324, -12, 4 } -- stairwell
	slab(f, "Floor2", x0 + 0.5, x1 - 0.5, z0 + 0.5, 8, F2, 0.8, S.Tile, { hole })
	slab(f, "Gallery", x1 - 8, x1 - 0.5, 8, z1 - 0.5, F2, 0.8, S.Tile)
	rail(f, "Rail", Vector3.new(x0 + 0.5, F2, 8), Vector3.new(x1 - 8, F2, 8))
	rail(f, "Rail", Vector3.new(x1 - 8, F2, 8), Vector3.new(x1 - 8, F2, z1 - 0.5))
	rail(f, "StairwellRail", Vector3.new(320, F2, -12), Vector3.new(320, F2, 4))
	rail(f, "StairwellRail", Vector3.new(324, F2, -12), Vector3.new(324, F2, 4))
	stair(f, "LobbyStair", Vector3.new(322, Y, 4), -Vector3.zAxis)
	-- Rooms: north of a wall at z -16 (doors into each), split at x 320 and 336.
	wall(f, "Rooms", { a = Vector3.new(x0, F2, -16), dir = Vector3.xAxis, n = Vector3.zAxis, len = 48, family = FAMILY.Stucco, courses = { "WDWDWD" } })
	wall(f, "RoomSplit", { a = Vector3.new(320, F2, -40), dir = Vector3.zAxis, n = Vector3.xAxis, len = 24, family = FAMILY.Stucco, courses = { "WWW" } })
	wall(f, "RoomSplit", { a = Vector3.new(336, F2, -40), dir = Vector3.zAxis, n = Vector3.xAxis, len = 24, family = FAMILY.Stucco, courses = { "WWW" } })
	roof(f, "Roof", x0, x1, z0, z1, F2 + 13, Vector3.new(344, 0, -6), F2, Vector3.xAxis)
	lamps(f, "Lamp", x0 + 1, x1 - 1, z0 + 1, 7, F2 - 0.8, 16) -- lobby north half (under floor 2)
	lamps(f, "Lamp", x0 + 1, x1 - 9, 9, z1 - 1, F2 + 12, 16) -- double-height lobby
	lamps(f, "Lamp", x0 + 1, x1 - 1, z0 + 1, 7, F2 + 12, 16) -- upper floor
	prop(f, "aw_reception_desk", Vector3.new(340, Y + 0.2, 32), -90)
	prop(f, "aw_lobby_sofa", Vector3.new(314, Y + 0.2, 24), 90)
	prop(f, "aw_lobby_sofa", Vector3.new(314, Y + 0.2, 44), 90)
	prop(f, "aw_lobby_sofa", Vector3.new(328, F2, -30), 180)
	for _, p in { { 270, -60 }, { 280, -20 }, { 268, 20 }, { 282, 70 }, { 270, 110 } } do
		skin(f, "AW_Parasol", CFrame.new(p[1], 14, p[2]))
		aabb(f, "Planter", p[1] - 6, p[1] + 6, 14, 17, p[2] + 6, p[2] + 8, S.Terracotta)
	end
	aabb(f, "BoathouseRoof", 204, 240, 18, 19, 70, 110, S.Rust)
	for _, cz in { 70, 90, 110 } do
		aabb(f, "BoathousePost", 204, 205, 6, 18, cz - 0.5, cz + 0.5, S.Wood)
		aabb(f, "BoathousePost", 239, 240, 6, 18, cz - 0.5, cz + 0.5, S.Wood)
	end
	return f
end

-- FISHERY market: two corrugated warehouses (enterable, one with roof access) and a stall square.
local function buildFishery(parent: Instance)
	local f = folder(parent, "Fishery")
	local Y = 6
	local function warehouse(name, x0, z0, roofAccess)
		local g = folder(f, name)
		local x1, z1 = x0 + 40, z0 + 24
		slab(g, "Floor", x0 + 0.5, x1 - 0.5, z0 + 0.5, z1 - 0.5, Y + 0.3, 0.3, S.Concrete)
		shell4(g, "Wall", x0, x1, z0, z1, Y, FAMILY.Corr, {
			N = { courses = { "WDWRWW" .. "" } },
			S = { courses = { "WNWDWN" } },
			W = { courses = { "WDW" } },
			E = { courses = { "WNW" } },
		})
		aabb(g, "Roof", x0 - 0.5, x1 + 0.5, Y + 12, Y + 13, z0 - 0.5, z1 + 0.5, S.Rust)
		lamps(g, "Lamp", x0 + 1, x1 - 1, z0 + 1, z1 - 1, Y + 12, 20)
		-- Interior racks (cover).
		aabb(g, "Rack", x0 + 6, x0 + 18, Y, Y + 6, z0 + 10, z0 + 12, S.Steel)
		aabb(g, "Rack", x0 + 22, x0 + 34, Y, Y + 6, z0 + 14, z0 + 16, S.Steel)
		if roofAccess then
			ladder(g, "RoofLadder", x1 + 1.5, z0 + 12, Y, Y + 15, -Vector3.xAxis)
			aabb(g, "RoofParapet", x0 - 0.5, x1 + 0.5, Y + 13, Y + 14.5, z1 - 0.5, z1 + 0.5, S.Rust)
		end
	end
	warehouse("WarehouseA", 72, 200, true)
	warehouse("WarehouseB", 168, 216, false)
	-- Stall square between the warehouses and the water.
	for i, p in { { 70, 176 }, { 92, 172 }, { 120, 180 }, { 146, 176 }, { 176, 186 }, { 206, 180 } } do
		prop(f, "aw_market_stall", Vector3.new(p[1], Y, p[2]), (i % 2) * 180)
	end
	for _, p in { { 250, 200 }, { 260, 236 }, { 230, 250 } } do
		crate(f, p[1], p[2], Y, 4, 4)
	end
	return f
end

-- Spawn piers: a concrete spawn building, a wooden pier deck and the team's SpawnLocations.
local function buildSpawn(parent: Instance, spawnsFolder: Folder, team: string)
	local blue = team == "Teal"
	local f = folder(parent, if blue then "BluePier" else "RedPier")
	local s = if blue then 1 else -1 -- red is the point reflection of blue through the centre
	local Y = 6
	-- Building centreline 24 x 16 at (cx, cz).
	local cx, cz = -180 * s, 132 * s
	local x0, x1 = cx - 12, cx + 12
	local z0, z1 = cz - 8, cz + 8
	slab(f, "Floor", x0 + 0.5, x1 - 0.5, z0 + 0.5, z1 - 0.5, Y + 0.3, 0.3, S.Concrete)
	shell4(f, "Wall", x0, x1, z0, z1, Y, FAMILY.Conc, {
		N = { courses = { if blue then "NDN" else "NDN" } },
		S = { courses = { "NDN" } },
		W = { courses = { "DN" } },
		E = { courses = { "ND" } },
	})
	aabb(f, "Roof", x0 - 0.5, x1 + 0.5, Y + 12, Y + 13, z0 - 0.5, z1 + 0.5, S.Concrete)
	lamps(f, "Lamp", x0 + 1, x1 - 1, z0 + 1, z1 - 1, Y + 12, 12)
	aabb(f, "TeamStripe", x0 - 0.6, x1 + 0.6, Y + 10, Y + 11, z0 - 0.6, z1 + 0.6, if blue then S.BlueTeam else S.RedTeam)
	-- Pier deck out over the water.
	local px0, px1 = (if blue then -190 else 120), (if blue then -120 else 190)
	local pz0, pz1 = (if blue then 150 else -206), (if blue then 206 else -150)
	aabb(f, "PierDeck", px0, px1, Y - 1, Y, pz0, pz1, S.Wood)
	if hasKit("AW_PierDeck") then
		for x = px0, px1 - 16, 16 do
			for z = pz0, pz1 - 16, 16 do
				skin(f, "AW_PierDeck", CFrame.new(x + 8, Y - 1 + 0.02, z + 8))
			end
		end
	end
	for x = px0 + 4, px1 - 4, 16 do
		for _, z in { pz0 + 4, pz1 - 4 } do
			aabb(f, "Pile", x - 0.8, x + 0.8, FLOOR, Y - 1, z - 0.8, z + 0.8, S.Wood)
			skin(f, "AW_Bollard", CFrame.new(x, Y, z))
		end
	end
	-- Team pad and spawns.
	local padX, padZ = (px0 + px1) / 2, (pz0 + pz1) / 2
	aabb(f, "TeamPad", padX - 10, padX + 10, Y, Y + 0.1, padZ - 10, padZ + 10, if blue then S.BlueTeam else S.RedTeam)
	local spots = {
		Vector3.new(padX - 6, Y, padZ - 6),
		Vector3.new(padX + 6, Y, padZ - 6),
		Vector3.new(padX - 6, Y, padZ + 6),
		Vector3.new(padX + 6, Y, padZ + 6),
		Vector3.new(cx - 6, Y + 0.3, cz),
		Vector3.new(cx + 6, Y + 0.3, cz),
	}
	for i, p in spots do
		local sp = Instance.new("SpawnLocation")
		sp.Name = team .. "Spawn" .. i
		sp.Anchored = true
		sp.Size = Vector3.new(6, 0.4, 6)
		sp.CFrame = CFrame.new(p + Vector3.yAxis * 0.2)
		sp.Neutral = false
		sp.TeamColor = BrickColor.new(if blue then "Teal" else "Deep orange")
		sp.Color = if blue then S.BlueTeam[1] else S.RedTeam[1]
		sp.Material = Enum.Material.SmoothPlastic
		sp.Duration = 0
		sp.CanTouch = false
		sp.Transparency = 0.6
		sp.Parent = spawnsFolder
		ctx.parts += 1
	end
	-- Cover on the pier so spawns are screened.
	barrier(f, Vector3.new(padX - 14, Y, padZ - 16 * s), Vector3.new(padX - 2, Y, padZ - 16 * s))
	barrier(f, Vector3.new(padX + 2, Y, padZ + 16 * s), Vector3.new(padX + 14, Y, padZ + 16 * s))
	return f
end

local function buildCrossings(parent: Instance)
	local f = folder(parent, "Causeways")
	local Y = 6
	deck(f, "WestCauseway", Vector3.new(-160, 0, 0), Vector3.new(-56, 0, 0), 16, Y, 2, S.Quay, true)
	deck(f, "NECauseway", Vector3.new(44, 0, -40), Vector3.new(160, 0, -100), 16, Y, 2, S.Quay, true)
	deck(f, "SouthCauseway", Vector3.new(30, 0, 44), Vector3.new(100, 0, 166), 16, Y, 2, S.Quay, true)
	-- SW causeway: the point reflection of the NE one, so both spawns reach the island equally fast (README).
	deck(f, "SWCauseway", Vector3.new(-44, 0, 40), Vector3.new(-160, 0, 100), 16, Y, 2, S.Quay, true)
	-- Shipyard yard dressing: buoys in the bay channel.
	for _, b in { { -110, -40 }, { -60, 120 }, { 60, -120 }, { 110, 40 }, { 0, 140 }, { 0, -140 } } do
		prop(f, "aw_buoy", Vector3.new(b[1], 0, b[2]), 0)
	end
	for _, r in { { -420, -40, "aw_rock_a" }, { -430, 100, "aw_rock_b" }, { 420, 170, "aw_rock_a" }, { 140, -250, "aw_rock_b" }, { -230, 180, "aw_rock_a" }, { 210, -240, "aw_rock_b" } } do
		prop(f, r[3], Vector3.new(r[1], 6, r[2]), r[1])
	end
	return f
end

local function buildYard(parent: Instance)
	local f = folder(parent, "ShipyardYard")
	local Y = 6
	-- Containers / barriers as Studio-part cover until the shared kit lands.
	for i, p in { { -230, -60 }, { -230, -80 }, { -200, 30 }, { -210, -120 }, { -380, 0 }, { -380, 24 } } do
		aabb(f, "Container", p[1] - 4, p[1] + 4, Y, Y + 8.5, p[2] - 10, p[2] + 10, if i % 2 == 0 then S.Rust else S.Teal)
	end
	for _, z in { -140, -100, 60 } do
		barrier(f, Vector3.new(-250, Y, z), Vector3.new(-236, Y, z))
	end
	-- Crane rail lines on the quay (visual) and the quay edge hazard band.
	aabb(f, "QuayEdge", -161, -160, Y, Y + 0.4, -170, 56, S.Hazard)
	return f
end

local function buildLighting(model: Model)
	local cfg = Instance.new("Configuration")
	cfg.Name = "ArenaLighting"
	cfg:SetAttribute("ClockTime", 17.3)
	cfg:SetAttribute("GeographicLatitude", 28)
	cfg:SetAttribute("Brightness", 2.4)
	cfg:SetAttribute("ExposureCompensation", 0.1)
	cfg:SetAttribute("Ambient", Color3.fromRGB(70, 62, 60))
	cfg:SetAttribute("OutdoorAmbient", Color3.fromRGB(132, 116, 108))
	cfg:SetAttribute("EnvironmentDiffuseScale", 0.6)
	cfg:SetAttribute("EnvironmentSpecularScale", 0.5)
	cfg:SetAttribute("GlobalShadows", true)
	cfg:SetAttribute("FogStart", 0)
	cfg:SetAttribute("FogEnd", 100000)
	cfg:SetAttribute("FogColor", Color3.fromRGB(190, 170, 160))
	-- Light haze: Offset lifts the fog band off the horizon so the cliff ring and the volcano fade into the
	-- sky instead of ending at a hard edge; Density stays low so the far side of the bay is still readable.
	local atm = Instance.new("Atmosphere")
	atm.Density = 0.3
	atm.Offset = 0.3
	atm.Color = Color3.fromRGB(214, 190, 170)
	atm.Decay = Color3.fromRGB(120, 98, 92)
	atm.Glare = 0.25
	atm.Haze = 1.8
	atm.Parent = cfg
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Brightness = 0.02
	cc.Contrast = 0.12
	cc.Saturation = 0.06
	cc.TintColor = Color3.fromRGB(255, 242, 230)
	cc.Parent = cfg
	local bloom = Instance.new("BloomEffect")
	bloom.Intensity = 0.5
	bloom.Size = 24
	bloom.Threshold = 1.4
	bloom.Parent = cfg
	local rays = Instance.new("SunRaysEffect")
	rays.Intensity = 0.06
	rays.Spread = 0.6
	rays.Parent = cfg
	cfg.Parent = model
end

-- ---------------------------------------------------------------------------------------------------------
-- Template normalisation (run once after a batch import): pivot = bottom centre, identity rotation.
-- The importer already lands Blender -Y (front) on world -Z; see README "Import".
-- ---------------------------------------------------------------------------------------------------------
function Builder.normalize(container: Instance): string
	local out = {}
	for _, m in container:GetChildren() do
		if m:IsA("Model") then
			local cf, size = m:GetBoundingBox()
			m.WorldPivot = CFrame.new(cf.Position.X, cf.Position.Y - size.Y / 2, cf.Position.Z)
			m:PivotTo(CFrame.new())
			table.insert(out, string.format("%s %.2fx%.2fx%.2f", m.Name, size.X, size.Y, size.Z))
		end
	end
	return table.concat(out, "\n")
end

-- Split the two combined imports (Workspace models from AW_Kit_All.glb and AW_Props_All.glb) into templates:
-- ServerStorage.AshwaterKit.<Module> and ServerStorage.AshwaterProps.<prop>, each pivoted at its Blender origin
-- (bottom centre) and moved to the world origin.
--   Kit: objects are named <Module>_<Role>. All modules share the scene origin, found from AW_Column
--   (1 x 12 x 1, symmetric): origin = its bounding-box centre minus half its height.
--   Props: one object per prop, each centred on X/Z with its bottom at its origin, so the bounding-box
--   bottom centre is exact.
function Builder.templates(kitName: string?, propsName: string?): string
	local out = {}
	local function container(name)
		local c = ServerStorage:FindFirstChild(name)
		if c then
			c:Destroy()
		end
		c = Instance.new("Folder")
		c.Name = name
		c.Parent = ServerStorage
		return c
	end
	local function parts(root: Instance)
		local list = {}
		for _, d in root:GetDescendants() do
			if d:IsA("BasePart") then
				table.insert(list, d)
			end
		end
		return list
	end
	local function asTemplate(model: Model)
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = true
				d.CanTouch = false
				d.CanCollide = false
				d.CanQuery = false
				d.CastShadow = true
			end
		end
	end
	local kitSrc = workspace:FindFirstChild(kitName or "AW_Kit_All")
	if kitSrc then
		local groups: { [string]: { BasePart } } = {}
		for _, p in parts(kitSrc) do
			local key = p.Name:match("^(AW_%w+)_%w+$") or p.Name
			groups[key] = groups[key] or {}
			table.insert(groups[key], p)
		end
		local col = groups["AW_Column"]
		assert(col, "AW_Column not found in " .. kitSrc.Name)
		local m0 = Instance.new("Model")
		for _, p in col do
			p:Clone().Parent = m0
		end
		local ccf, csize = m0:GetBoundingBox()
		m0:Destroy()
		local origin = ccf.Position - Vector3.new(0, csize.Y / 2, 0)
		table.insert(out, string.format("kit origin %.2f, %.2f, %.2f (column %.2fx%.2fx%.2f)", origin.X, origin.Y, origin.Z, csize.X, csize.Y, csize.Z))
		local kit = container("AshwaterKit")
		for key, list in groups do
			local m = Instance.new("Model")
			m.Name = key
			for _, p in list do
				p.Parent = m
			end
			m.WorldPivot = CFrame.new(origin)
			m:PivotTo(CFrame.new())
			asTemplate(m)
			m.Parent = kit
			local _, size = m:GetBoundingBox()
			table.insert(out, string.format("%s %.2fx%.2fx%.2f", key, size.X, size.Y, size.Z))
		end
		kitSrc:Destroy()
	end
	local propSrc = workspace:FindFirstChild(propsName or "AW_Props_All")
	if propSrc then
		local props = container("AshwaterProps")
		for _, p in parts(propSrc) do
			local key = p.Name:match("^(aw_[%a_]+)") or p.Name
			local m = props:FindFirstChild(key) :: Model?
			if m == nil then
				m = Instance.new("Model")
				m.Name = key
				m.Parent = props
			end
			p.Parent = m
		end
		for _, m in props:GetChildren() do
			local cf, size = (m :: Model):GetBoundingBox()
			;(m :: Model).WorldPivot = CFrame.new(cf.Position.X, cf.Position.Y - size.Y / 2, cf.Position.Z)
			;(m :: Model):PivotTo(CFrame.new())
			asTemplate(m :: Model)
			table.insert(out, string.format("%s %.2fx%.2fx%.2f", m.Name, size.X, size.Y, size.Z))
		end
		propSrc:Destroy()
	end
	if #out == 0 then
		return "nothing to split: import AW_Kit_All.glb / AW_Props_All.glb into Workspace first"
	end
	table.sort(out)
	return table.concat(out, "\n")
end

-- Terrain for the bay: a sand floor (FLOOR - 4..FLOOR) and water FLOOR..0 (surface at Y 0, voxel-aligned)
-- over BAY at ORIGIN. Land masses, islets and causeway piers are opaque parts, so water voxels inside them
-- never show. Written in 64-stud tiles, yielding per row. The region is cleared first
-- (FLOOR - 4 .. 8), so re-running is safe. Permanent in the place: the arena sits at its own offset, so the water
-- never shows on another map and ArenaSystem needs no unload hook. Builder.clearWater() removes it.
-- Cut points for one bay axis: the two ends plus every multiple of 64 in between. ORIGIN is a multiple of 4,
-- so the inner cuts land on the 4-stud voxel grid. The old cuts (BAY start + 64k, e.g. z -98) split voxels
-- between two FillBlocks, and the second call left them at 0.5 occupancy. In the top layer that made seams where
-- the water surface sat at about Y -2 and the swim float held the head under water (Play test 2026-12-10).
local function bayCuts(a: number, b: number): { number }
	local cuts = { a }
	local c = (math.floor(a / 64) + 1) * 64
	while c < b do
		table.insert(cuts, c)
		c += 64
	end
	table.insert(cuts, b)
	return cuts
end

local function fillBay(material: Enum.Material, y0: number, y1: number)
	local T = workspace.Terrain
	local xs, zs = bayCuts(BAY[1], BAY[2]), bayCuts(BAY[3], BAY[4])
	for i = 1, #xs - 1 do
		local x, sx = xs[i], xs[i + 1] - xs[i]
		for j = 1, #zs - 1 do
			local z, sz = zs[j], zs[j + 1] - zs[j]
			local c = ORIGIN + Vector3.new(x + sx / 2, (y0 + y1) / 2, z + sz / 2)
			T:FillBlock(CFrame.new(c), Vector3.new(sx, y1 - y0, sz), material)
		end
		-- Yield per row: without it Studio keeps the voxels but never re-meshes most of the bay, so the water
		-- exists (ReadVoxels says Water) yet doesn't render.
		task.wait()
	end
end

function Builder.water(): string
	fillBay(Enum.Material.Air, FLOOR - 4, 8)
	fillBay(Enum.Material.Sand, FLOOR - 4, FLOOR)
	fillBay(Enum.Material.Water, FLOOR, 0)
	for k, v in WATER_LOOK do
		(workspace.Terrain :: any)[k] = v
	end
	return string.format("Ashwater Terrain water written: X %d..%d, Z %d..%d, Y %d..0", ORIGIN.X + BAY[1], ORIGIN.X + BAY[2], BAY[3], BAY[4], FLOOR)
end

function Builder.clearWater(): string
	fillBay(Enum.Material.Air, FLOOR - 4, 8)
	return "Ashwater Terrain water cleared"
end

function Builder.build(opts: any?): string
	local o = opts or {}
	local arenas = ServerStorage:FindFirstChild("CrosswireArenas")
	if arenas == nil then
		arenas = Instance.new("Folder")
		arenas.Name = "CrosswireArenas"
		arenas.Parent = ServerStorage
	end
	local old = arenas:FindFirstChild("Ashwater") or workspace:FindFirstChild("Ashwater")
	if old then
		old:Destroy()
	end
	ctx = {
		parts = 0,
		lights = 0,
		skins = 0,
		props = 0,
		missing = {},
		rng = Random.new(1207),
		kit = ServerStorage:FindFirstChild("AshwaterKit"),
		propsFolder = ServerStorage:FindFirstChild("AshwaterProps"),
	}
	if o.graybox then
		ctx.kit = nil
		ctx.propsFolder = nil
	end
	local model = Instance.new("Model")
	model.Name = "Ashwater"
	model:SetAttribute("DisplayName", "ASHWATER CALDERA")
	model:SetAttribute("Mode", "TDM")
	model:SetAttribute("MapId", "ashwater")
	local spawns = folder(model, "Spawns")
	buildTerrain(model)
	local buildings = folder(model, "Buildings")
	buildShipyardShed(buildings)
	buildRelay(buildings)
	buildResort(buildings)
	buildFishery(buildings)
	buildSpawn(buildings, spawns, "Teal")
	buildSpawn(buildings, spawns, "Amber")
	buildCrossings(model)
	buildYard(model)
	buildLighting(model)
	local view = Instance.new("Part")
	view.Name = "SpectatorView"
	view.Anchored = true
	view.CanCollide = false
	view.CanQuery = false
	view.CanTouch = false
	view.Transparency = 1
	view.Size = Vector3.new(1, 1, 1)
	view.CFrame = CFrame.lookAt(Vector3.new(-40, 210, 330), Vector3.new(0, 0, -20))
	view.Parent = model
	-- Everything above is in layout coordinates; move the whole arena to its world slot.
	model:PivotTo(model:GetPivot() + ORIGIN)
	model.Parent = if o.workspace then workspace else arenas
	local waterNote = if o.noWater then "Terrain water skipped" else Builder.water()
	local missing = {}
	for k in ctx.missing do
		table.insert(missing, k)
	end
	table.sort(missing)
	local summary = string.format(
		"Ashwater built in %s at X offset %d: %d shell parts, %d lights, %d skin modules, %d props; missing templates: %s; %s",
		model.Parent:GetFullName(),
		ORIGIN.X,
		ctx.parts,
		ctx.lights,
		ctx.skins,
		ctx.props,
		if #missing > 0 then table.concat(missing, ", ") else "none",
		waterNote
	)
	model:SetAttribute("BuildSummary", summary)
	return summary
end

return Builder
