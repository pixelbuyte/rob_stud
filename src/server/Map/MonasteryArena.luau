--!strict
-- Monastery arena generator (BLACKLINE TDM map, home of the Bellvine and Roof Gnawer encounters).
-- Everything is built from anchored Studio parts; there are no meshes yet.
--
-- ArenaSystem.init calls build(ServerStorage.CrosswireArenas) when the place has no saved
-- "Monastery" model, so the arena always exists at runtime. To bake it into the place instead
-- (Studio command bar, edit mode):
--   require(game.ServerScriptService.CrosswireServer.Map.MonasteryArena).build(game.ServerStorage.CrosswireArenas, { replace = true })
-- A baked copy wins over the generator (ArenaSystem only builds when the model is missing), so
-- re-bake or delete the saved copy after editing this file.
--
-- Plan view (X east, Z north; ~220 x 160 studs, ground top at Y 0). Teal spawns at -X, Amber at
-- +X; every team-side feature is written for the Teal half and mirrored (exact X mirror, so
-- travel times match).
--
--   Z  80 +-----------------------------------------------------------------------+
--         |  N garden     +------ GREENHOUSE X -22..22, Z 40..76 ------+  N garden  |
--         |  hedges, well |  Bellvine at (0, 0.5, 57), door Z 40       |  (mirror)  |
--         |               +---------- side doors X +-22, Z 46..54 -----+            |
--   23    |  TEAL   ======= rose-window wall X -30..30 (arch door X -5..5) =======   AMBER
--         |  spawn  |west|        CLOISTER GARTH X -24..24, Z -20..20   |east|  spawn |
--         |  X<-86  |walk|        fountain, planters                   |walk|  X>86  |
--  -20    |  screen  ------ low walls ---- corridor Z -26..-20 ------------  screen   |
--  -26    |  X-78  ramp X-40..-31  ROOFTOP COURTYARD X -30..30, Z -78..-26  ramp     |
--         |                        floor Y 16, undercroft below (Y 0..14)            |
--  -80    +-----------------------------------------------------------------------+
--
-- Folders:
--   Gameplay    collision + shot geometry (CanQuery on). Greenhouse glass collides but lets
--               shots through (CanQuery off) so the sightlines it shows are real.
--   Cosmetic    lamps, banners, ivy, flowers, trims (no collision, CanQuery off)
--   Spawns      team SpawnLocations (Duration = Config.Match.SpawnShieldSeconds)
--   Encounters  anchor parts for the encounter systems (contract below; never rename)
--
-- Encounter anchor contract (all anchored; markers are invisible, CanCollide/CanQuery/CanTouch off):
--   Encounters.Bellvine.BellvineRoot     plant base on the greenhouse floor (Y = floor top), LookVector = facing (toward the door)
--   Encounters.Bellvine.GreenhouseZone   box over the greenhouse interior
--   Encounters.Bellvine.RescueWaypoint   just outside the main greenhouse door
--   Encounters.RoofGnawer.Perch          top of the courtyard back wall (Y = ledge top), LookVector into the courtyard
--   Encounters.RoofGnawer.CourtyardZone  box over the open courtyard floor (X -30..30, Y 16..28, Z -69..-26; arcade excluded)
--   Encounters.RoofGnawer.AirspaceZone   marked rooftop airspace the dragon may fly in (X -42..42, Y 16..72, Z -68..-18)
--   Encounters.RoofGnawer.LandingPad     VISIBLE circular pad on the courtyard floor (Cylinder, collidable, CanQuery on; use .Position)
--   Encounters.RoofGnawer.RestSpot       where the defeated dragon lands (Y = floor top), LookVector north

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("CrosswireShared"):WaitForChild("Config"))

type Props = {
	color: Color3?,
	material: Enum.Material?,
	transparency: number?,
	collide: boolean?,
	query: boolean?,
	shadow: boolean?,
	shape: Enum.PartType?,
}

export type BuildOptions = {
	replace: boolean?, -- destroy an existing Monastery under `parent` first (default: keep it and return it)
}

local V = Vector3.new
local rad = math.rad

local ARENA_NAME = "Monastery"
local FLOOR_Y = 0
local COURT_Y = 16 -- rooftop courtyard floor top
local WALL_H = 20

local C = {
	Stone = Color3.fromRGB(112, 110, 118), -- Slate walls
	StoneLight = Color3.fromRGB(146, 142, 146), -- Cobblestone trims, pillars
	StoneDark = Color3.fromRGB(74, 72, 80),
	Floor = Color3.fromRGB(98, 96, 102),
	Flag = Color3.fromRGB(126, 120, 116),
	GreenFloor = Color3.fromRGB(132, 128, 122),
	Grass = Color3.fromRGB(66, 92, 54),
	Hedge = Color3.fromRGB(52, 84, 46),
	Ivy = Color3.fromRGB(58, 104, 50),
	Wood = Color3.fromRGB(92, 64, 44),
	Iron = Color3.fromRGB(46, 48, 54),
	Frame = Color3.fromRGB(58, 78, 72), -- verdigris greenhouse frame
	Glass = Color3.fromRGB(160, 206, 196),
	Lamp = Color3.fromRGB(255, 188, 112),
	LampLight = Color3.fromRGB(255, 178, 104),
	Gold = Color3.fromRGB(214, 168, 88),
	Plum = Color3.fromRGB(86, 36, 66), -- neutral banners
	Purple = Color3.fromRGB(150, 96, 210),
	TealGlow = Color3.fromRGB(96, 232, 204),
	Water = Color3.fromRGB(52, 98, 120),
	Soil = Color3.fromRGB(58, 44, 34),
	Rose = Color3.fromRGB(255, 166, 86),
	RoseInner = Color3.fromRGB(150, 110, 220),
	Pad = Color3.fromRGB(66, 64, 76),
	PadMark = Color3.fromRGB(255, 204, 96),
}

local function cosmetic(color: Color3, material: Enum.Material, transparency: number?): Props
	return {
		color = color,
		material = material,
		transparency = transparency,
		collide = false,
		query = false,
		shadow = false,
	}
end

local STONE: Props = { color = C.Stone, material = Enum.Material.Slate }
local STONE_LIGHT: Props = { color = C.StoneLight, material = Enum.Material.Cobblestone }
local STONE_DARK: Props = { color = C.StoneDark, material = Enum.Material.Slate }
local FLOOR: Props = { color = C.Floor, material = Enum.Material.Cobblestone }
local WOOD: Props = { color = C.Wood, material = Enum.Material.WoodPlanks }
local IRON: Props = { color = C.Iron, material = Enum.Material.Metal }
local FRAME: Props = { color = C.Frame, material = Enum.Material.Metal }
local HEDGE: Props = { color = C.Hedge, material = Enum.Material.Grass }
-- Collides (keeps players in the right lanes) but never blocks shots.
local GLASS: Props =
	{ color = C.Glass, material = Enum.Material.Glass, transparency = 0.62, query = false, shadow = false }
local BOUNDARY: Props = { transparency = 1, query = false, shadow = false }
local MARKER: Props = { transparency = 1, collide = false, query = false, shadow = false }

local IRON_COS = cosmetic(C.Iron, Enum.Material.Metal)
local FRAME_COS = cosmetic(C.Frame, Enum.Material.Metal)
local TRIM_COS = cosmetic(C.StoneLight, Enum.Material.Cobblestone)
local DARK_COS = cosmetic(C.StoneDark, Enum.Material.Slate)
local IVY_COS = cosmetic(C.Ivy, Enum.Material.Grass)
local LAMP_COS = cosmetic(C.Lamp, Enum.Material.Neon)
local FLAG_COS = cosmetic(C.Flag, Enum.Material.Slate)
local GRASS_COS = cosmetic(C.Grass, Enum.Material.Grass)
local GOLD_COS = cosmetic(C.Gold, Enum.Material.Metal)

type Ctx = {
	model: Model,
	g: Folder, -- Gameplay
	c: Folder, -- Cosmetic
	spawns: Folder,
	bellvine: Folder,
	gnawer: Folder,
	rng: Random,
	parts: number,
	lights: number,
}

local ctx: Ctx

local MonasteryArena = {}

----------------------------------------------------------------------------------------
-- Primitive helpers
----------------------------------------------------------------------------------------

local function folder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

local function style(p: BasePart, props: Props?)
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = (props and props.material) or Enum.Material.Slate
	p.Color = (props and props.color) or C.Stone
	p.Transparency = (props and props.transparency) or 0
	p.CanCollide = if props and props.collide ~= nil then props.collide else true
	p.CanQuery = if props and props.query ~= nil then props.query else true
	p.CanTouch = false
	p.CastShadow = if props and props.shadow ~= nil then props.shadow else true
end

local function newPart(parent: Instance, name: string, cframe: CFrame, size: Vector3, props: Props?): Part
	local p = Instance.new("Part")
	p.Name = name
	if props and props.shape then
		p.Shape = props.shape
	end
	p.Size = size
	p.CFrame = cframe
	style(p, props)
	p.Parent = parent
	ctx.parts += 1
	return p
end

local function wedge(parent: Instance, name: string, cframe: CFrame, size: Vector3, props: Props?): WedgePart
	local p = Instance.new("WedgePart")
	p.Name = name
	p.Size = size
	p.CFrame = cframe
	style(p, props)
	p.Parent = parent
	ctx.parts += 1
	return p
end

local function box(parent: Instance, name: string, a: Vector3, b: Vector3, props: Props?): Part
	local lo = a:Min(b)
	local hi = a:Max(b)
	return newPart(parent, name, CFrame.new((lo + hi) / 2), hi - lo, props)
end

local function withShape(props: Props?, shape: Enum.PartType): Props
	local copy: Props = if props then table.clone(props) else {}
	copy.shape = shape
	return copy
end

-- Upright cylinder standing on `base` (bottom centre).
local function vcyl(
	parent: Instance,
	name: string,
	base: Vector3,
	diameter: number,
	height: number,
	props: Props?
): Part
	local cf = CFrame.new(base + V(0, height / 2, 0)) * CFrame.Angles(0, 0, rad(90))
	return newPart(parent, name, cf, V(height, diameter, diameter), withShape(props, Enum.PartType.Cylinder))
end

local function ball(parent: Instance, name: string, center: Vector3, diameter: number, props: Props?): Part
	return newPart(
		parent,
		name,
		CFrame.new(center),
		V(diameter, diameter, diameter),
		withShape(props, Enum.PartType.Ball)
	)
end

-- A slab whose top surface runs from `bottom` to `top` (both on the walking surface).
local function ramp(
	parent: Instance,
	name: string,
	bottom: Vector3,
	top: Vector3,
	width: number,
	thickness: number,
	props: Props?
): Part
	local mid = (bottom + top) / 2
	local length = (top - bottom).Magnitude
	local cf = CFrame.lookAt(mid, top) * CFrame.new(0, -thickness / 2, 0)
	return newPart(parent, name, cf, V(width, thickness, length), props)
end

-- Part whose front (-Z) faces `facing`.
local function facingPart(
	parent: Instance,
	name: string,
	center: Vector3,
	facing: Vector3,
	size: Vector3,
	props: Props?
): Part
	return newPart(parent, name, CFrame.lookAt(center, center + facing), size, props)
end

local function pointLight(parent: BasePart, color: Color3, range: number, brightness: number)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = brightness
	light.Shadows = false
	light.Parent = parent
	ctx.lights += 1
end

-- Mirror a Teal-half coordinate onto the half selected by f (1 = Teal / -X, -1 = Amber / +X).
local function mx(v: Vector3, f: number): Vector3
	return V(v.X * f, v.Y, v.Z)
end

local function boxM(parent: Instance, name: string, a: Vector3, b: Vector3, f: number, props: Props?): Part
	return box(parent, name, mx(a, f), mx(b, f), props)
end

----------------------------------------------------------------------------------------
-- Dressing helpers
----------------------------------------------------------------------------------------

local function lampPost(base: Vector3)
	box(ctx.g, "LampPost", base + V(-0.4, 0, -0.4), base + V(0.4, 9, 0.4), IRON)
	box(ctx.c, "LampArm", base + V(-0.15, 8.6, -0.15), base + V(0.15, 9.2, 0.15), IRON_COS)
	local lantern = box(ctx.c, "Lantern", base + V(-0.7, 9, -0.7), base + V(0.7, 10.6, 0.7), LAMP_COS)
	box(ctx.c, "LanternCap", base + V(-0.95, 10.6, -0.95), base + V(0.95, 11.1, 0.95), IRON_COS)
	pointLight(lantern, C.LampLight, 22, 1.1)
end

local function wallLantern(pos: Vector3, facing: Vector3, range: number)
	local unit = facing.Unit
	facingPart(ctx.c, "LanternBracket", pos - unit * 0.6 + V(0, 1, 0), facing, V(0.3, 0.3, 1.2), IRON_COS)
	local lantern = facingPart(ctx.c, "WallLantern", pos, facing, V(1, 1.4, 1), LAMP_COS)
	facingPart(ctx.c, "LanternCap", pos + V(0, 0.9, 0), facing, V(1.3, 0.4, 1.3), IRON_COS)
	pointLight(lantern, C.LampLight, range, 1)
end

local function hangingLantern(pos: Vector3, chain: number, range: number)
	box(ctx.c, "LanternChain", pos + V(-0.08, 0.7, -0.08), pos + V(0.08, 0.7 + chain, 0.08), IRON_COS)
	local lantern = box(ctx.c, "HangingLantern", pos + V(-0.6, -0.7, -0.6), pos + V(0.6, 0.7, 0.6), LAMP_COS)
	box(ctx.c, "LanternCap", pos + V(-0.8, 0.7, -0.8), pos + V(0.8, 1, 0.8), IRON_COS)
	pointLight(lantern, C.LampLight, range, 1.1)
end

-- Hanging cloth banner with a geometric emblem (diamond outline + centre dot). No religious symbols.
local function banner(name: string, center: Vector3, facing: Vector3, w: number, h: number, cloth: Color3, dot: Color3?)
	local cf = CFrame.lookAt(center, center + facing)
	newPart(ctx.c, name, cf, V(w, h, 0.2), cosmetic(cloth, Enum.Material.Fabric))
	newPart(ctx.c, name .. "Rod", cf * CFrame.new(0, h / 2 + 0.2, 0), V(w + 1.2, 0.3, 0.3), IRON_COS)
	newPart(ctx.c, name .. "Hem", cf * CFrame.new(0, -h / 2 + 0.7, -0.12), V(w, 0.35, 0.06), GOLD_COS)
	local e = cf * CFrame.new(0, h * 0.1, -0.12) * CFrame.Angles(0, 0, rad(45))
	newPart(ctx.c, name .. "Emblem", e, V(w * 0.44, w * 0.44, 0.06), GOLD_COS)
	newPart(
		ctx.c,
		name .. "EmblemInner",
		e * CFrame.new(0, 0, -0.04),
		V(w * 0.28, w * 0.28, 0.06),
		cosmetic(cloth, Enum.Material.Fabric)
	)
	newPart(
		ctx.c,
		name .. "EmblemDot",
		e * CFrame.new(0, 0, -0.08),
		V(w * 0.1, w * 0.1, 0.06),
		cosmetic(dot or C.Gold, Enum.Material.Neon)
	)
end

local function sign(
	name: string,
	center: Vector3,
	facing: Vector3,
	size: Vector2,
	text: string,
	color: Color3,
	back: Color3
)
	local p =
		facingPart(ctx.c, name, center, facing, V(size.X, size.Y, 0.25), cosmetic(back, Enum.Material.SmoothPlastic))
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = color
	label.TextScaled = true
	label.Font = Enum.Font.GothamBlack
	label.Parent = gui
	gui.Parent = p
end

-- Flat ivy patch on a wall face plus a few leaf clumps.
local function ivy(pos: Vector3, facing: Vector3, w: number, h: number)
	local cf = CFrame.lookAt(pos, pos + facing)
	newPart(ctx.c, "Ivy", cf, V(w, h, 0.2), IVY_COS)
	for _ = 1, 2 do
		local ox = ctx.rng:NextNumber(-w / 2, w / 2)
		local oy = ctx.rng:NextNumber(-h / 2, h / 2)
		newPart(
			ctx.c,
			"IvyClump",
			cf * CFrame.new(ox, oy, -0.2),
			V(1.6, 1.6, 0.6),
			withShape(IVY_COS, Enum.PartType.Ball)
		)
	end
end

-- Small flowers scattered over the top of a planter (lo/hi = footprint corners, y = soil top).
local function flowers(lo: Vector3, hi: Vector3, y: number, count: number, glow: boolean)
	local color = if glow then C.TealGlow else C.Purple
	local material = if glow then Enum.Material.Neon else Enum.Material.SmoothPlastic
	for _ = 1, count do
		local x = ctx.rng:NextNumber(math.min(lo.X, hi.X) + 0.5, math.max(lo.X, hi.X) - 0.5)
		local z = ctx.rng:NextNumber(math.min(lo.Z, hi.Z) + 0.5, math.max(lo.Z, hi.Z) - 0.5)
		local stem = ctx.rng:NextNumber(0.5, 1.2)
		box(
			ctx.c,
			"Stem",
			V(x - 0.06, y, z - 0.06),
			V(x + 0.06, y + stem, z + 0.06),
			cosmetic(C.Ivy, Enum.Material.Grass)
		)
		ball(ctx.c, "Flower", V(x, y + stem, z), ctx.rng:NextNumber(0.5, 0.9), cosmetic(color, material))
	end
end

-- Raised stone planter (collidable cover) with soil and flowers.
local function planter(lo: Vector3, hi: Vector3, height: number, count: number, glow: boolean)
	local a = lo:Min(hi)
	local b = lo:Max(hi)
	box(ctx.g, "Planter", V(a.X, a.Y, a.Z), V(b.X, a.Y + height, b.Z), STONE_LIGHT)
	box(
		ctx.c,
		"Soil",
		V(a.X + 0.4, a.Y + height, a.Z + 0.4),
		V(b.X - 0.4, a.Y + height + 0.1, b.Z - 0.4),
		cosmetic(C.Soil, Enum.Material.Ground)
	)
	flowers(V(a.X, 0, a.Z), V(b.X, 0, b.Z), a.Y + height + 0.1, count, glow)
end

local function crateStack(base: Vector3)
	box(ctx.g, "Crate", base + V(-2, 0, -2), base + V(2, 4, 2), WOOD)
	box(ctx.g, "Crate", base + V(-1.5, 4, -1.5), base + V(1.5, 7, 1.5), WOOD)
end

local function barrel(base: Vector3)
	vcyl(ctx.g, "Barrel", base, 2.6, 3.6, WOOD)
	vcyl(ctx.c, "BarrelHoop", base + V(0, 2.6, 0), 2.7, 0.25, IRON_COS)
end

-- Crenellated parapet along one axis: low wall plus merlons every 4 studs.
local function parapet(a: Vector3, b: Vector3, wallTop: number)
	local lo = a:Min(b)
	local hi = a:Max(b)
	box(ctx.g, "Parapet", lo, V(hi.X, wallTop, hi.Z), STONE)
	local alongX = (hi.X - lo.X) >= (hi.Z - lo.Z)
	local length = if alongX then hi.X - lo.X else hi.Z - lo.Z
	local n = math.floor(length / 4)
	local start = (length - (n - 1) * 4) / 2
	for i = 0, n - 1 do
		local t = start + i * 4
		if alongX then
			box(ctx.g, "Merlon", V(lo.X + t - 1, wallTop, lo.Z), V(lo.X + t + 1, wallTop + 1.5, hi.Z), STONE)
		else
			box(ctx.g, "Merlon", V(lo.X, wallTop, lo.Z + t - 1), V(hi.X, wallTop + 1.5, lo.Z + t + 1), STONE)
		end
	end
end

-- Glass wall segment (collides, shots pass) with mullions, a transom and a header.
local function glassWall(a: Vector3, b: Vector3)
	local lo = a:Min(b)
	local hi = a:Max(b)
	box(ctx.g, "GlassPane", lo, hi, GLASS)
	local size = hi - lo
	local alongX = size.X >= size.Z
	local length = if alongX then size.X else size.Z
	local n = math.max(1, math.floor(length / 4.5 + 0.5))
	for i = 1, n - 1 do
		local t = i / n
		if alongX then
			local x = lo.X + size.X * t
			box(ctx.c, "Mullion", V(x - 0.15, lo.Y, lo.Z - 0.1), V(x + 0.15, hi.Y, hi.Z + 0.1), FRAME_COS)
		else
			local z = lo.Z + size.Z * t
			box(ctx.c, "Mullion", V(lo.X - 0.1, lo.Y, z - 0.15), V(hi.X + 0.1, hi.Y, z + 0.15), FRAME_COS)
		end
	end
	local midY = lo.Y + size.Y * 0.55
	box(ctx.c, "Transom", V(lo.X - 0.1, midY - 0.12, lo.Z - 0.1), V(hi.X + 0.1, midY + 0.12, hi.Z + 0.1), FRAME_COS)
	box(ctx.c, "Header", V(lo.X - 0.15, hi.Y - 0.3, lo.Z - 0.15), V(hi.X + 0.15, hi.Y, hi.Z + 0.15), FRAME_COS)
end

----------------------------------------------------------------------------------------
-- Sections
----------------------------------------------------------------------------------------

local function buildShell()
	local g, c = ctx.g, ctx.c
	box(g, "Ground", V(-112, FLOOR_Y - 2, -82), V(112, FLOOR_Y, 82), FLOOR)
	-- Perimeter walls, coping and the invisible boundary above them.
	box(g, "WallNorth", V(-112, 0, 80), V(112, WALL_H, 82), STONE)
	box(g, "WallSouth", V(-112, 0, -82), V(112, WALL_H, -80), STONE)
	box(g, "WallWest", V(-112, 0, -82), V(-110, WALL_H, 82), STONE)
	box(g, "WallEast", V(110, 0, -82), V(112, WALL_H, 82), STONE)
	box(c, "CopingNorth", V(-112.4, WALL_H, 79.6), V(112.4, WALL_H + 0.8, 82.4), TRIM_COS)
	box(c, "CopingSouth", V(-112.4, WALL_H, -82.4), V(112.4, WALL_H + 0.8, -79.6), TRIM_COS)
	box(c, "CopingWest", V(-112.4, WALL_H, -82.4), V(-109.6, WALL_H + 0.8, 82.4), TRIM_COS)
	box(c, "CopingEast", V(109.6, WALL_H, -82.4), V(112.4, WALL_H + 0.8, 82.4), TRIM_COS)
	box(g, "BoundaryNorth", V(-112, WALL_H, 80), V(112, 96, 82), BOUNDARY)
	box(g, "BoundarySouth", V(-112, WALL_H, -82), V(112, 96, -80), BOUNDARY)
	box(g, "BoundaryWest", V(-112, WALL_H, -82), V(-110, 96, 82), BOUNDARY)
	box(g, "BoundaryEast", V(110, WALL_H, -82), V(112, 96, 82), BOUNDARY)
	-- Buttresses on the long walls (outside the courtyard section of the south wall).
	for x = -96, 96, 24 do
		box(g, "Buttress", V(x - 1.2, 0, 77.5), V(x + 1.2, 15, 80), STONE_DARK)
		if math.abs(x) > 36 then
			box(g, "Buttress", V(x - 1.2, 0, -80), V(x + 1.2, 15, -77.5), STONE_DARK)
		end
	end
	for z = -60, 60, 30 do
		if math.abs(z) > 24 then -- keep the spawn house walls clear
			for _, f in { 1, -1 } do
				boxM(g, "Buttress", V(-110, 0, z - 1.2), V(-107.5, 15, z + 1.2), f, STONE_DARK)
			end
		end
	end
	-- Ivy accents on the perimeter.
	for _, p in { V(-60, 9, 79.8), V(-18, 7, 79.8), V(36, 10, 79.8), V(84, 8, 79.8) } do
		ivy(p, V(0, 0, -1), ctx.rng:NextNumber(4, 7), ctx.rng:NextNumber(6, 11))
	end
	for _, p in { V(-60, 8, -79.8), V(60, 9, -79.8) } do
		ivy(p, V(0, 0, 1), 6, 9)
	end
	for _, f in { 1, -1 } do
		ivy(mx(V(-109.8, 9, 40), f), mx(V(1, 0, 0), f), 6, 10)
		ivy(mx(V(-109.8, 7, -50), f), mx(V(1, 0, 0), f), 5, 8)
	end
end

-- Team spawn house, screen wall and side court for one team (Teal: f = 1, Amber: f = -1).
local function buildTeamSide(teamName: string, f: number)
	local g, c = ctx.g, ctx.c
	local team = Config.Teams[teamName]
	local east = mx(V(1, 0, 0), f) -- toward the middle of the map

	-- Spawn house: walls at Z +-20, roof at Y 14, open front at X -86 onto an 8-wide exit lane.
	boxM(g, "SpawnFloor", V(-110, 0, -18), V(-86, 0.4, 18), f, STONE_LIGHT)
	boxM(g, "SpawnWallN", V(-110, 0, 18), V(-85, 14, 20.5), f, STONE)
	boxM(g, "SpawnWallS", V(-110, 0, -20.5), V(-85, 14, -18), f, STONE)
	boxM(g, "SpawnRoof", V(-110, 14, -20.5), V(-85, 15.5, 20.5), f, STONE_DARK)
	boxM(c, "SpawnRoofTrim", V(-85.4, 13.4, -20.9), V(-84.6, 15.9, 20.9), f, TRIM_COS)
	for _, z in { -7, 7 } do
		boxM(g, "SpawnPillar", V(-87.5, 0, z - 1), V(-85.5, 14, z + 1), f, STONE_LIGHT)
	end
	-- Screen wall: hides the spawn interior from the map; exits are the lane ends at Z +-21.
	boxM(g, "SpawnScreen", V(-78, 0, -23), V(-75, 12, 23), f, STONE)
	boxM(c, "SpawnScreenCap", V(-78.4, 12, -23.4), V(-74.6, 12.8, 23.4), f, TRIM_COS)
	boxM(
		c,
		"TeamZone",
		V(-110, 0.41, -18),
		V(-86, 0.46, 18),
		f,
		cosmetic(team.Color, Enum.Material.SmoothPlastic, 0.82)
	)
	boxM(c, "TeamStripe", V(-85.3, 11.6, -18), V(-85.1, 12.1, 18), f, cosmetic(team.Color, Enum.Material.Neon))
	local strip = boxM(c, "SpawnLight", V(-102, 13.7, -1), V(-94, 14, 1), f, cosmetic(team.Color, Enum.Material.Neon))
	pointLight(strip, team.Color, 20, 1.2)
	banner("TeamBannerBack", mx(V(-109.75, 8, 0), f), east, 6, 9, team.Color, team.Dim)
	banner("TeamBannerScreen", mx(V(-74.85, 6.8, 0), f), east, 5, 8, team.Color, team.Dim)
	sign(
		"TeamSign",
		mx(V(-78.15, 8.5, 0), f),
		-east,
		Vector2.new(12, 3),
		team.Symbol .. " " .. team.DisplayName .. " " .. team.Symbol,
		team.Color,
		team.Dim
	)
	-- Exit baffles: past each lane end a wall (Z +-29..31) blocks the diagonal views from the
	-- side courts into the spawn, and a pier (X -60..-57) cuts the straight line along the
	-- corridor / garden walk into the exits. Leave the lane, turn east, pass either side of the pier.
	for _, sz in { 1, -1 } do
		boxM(g, "ExitBaffle", V(-92, 0, sz * 29), V(-66, 9, sz * 31), f, STONE)
		boxM(c, "ExitBaffleCap", V(-92.3, 9, sz * 28.7), V(-65.7, 9.6, sz * 31.3), f, TRIM_COS)
		boxM(g, "ExitPier", V(-60, 0, sz * 17), V(-57, 8, sz * 27), f, STONE_DARK)
		boxM(c, "ExitPierCap", V(-60.3, 8, sz * 16.7), V(-56.7, 8.6, sz * 27.3), f, TRIM_COS)
		ivy(mx(V(-56.85, 4, sz * 22), f), east, 2.5, 5)
	end
	for i, p in { V(-102, 0.9, -6), V(-102, 0.9, 6), V(-94, 0.9, -6), V(-94, 0.9, 6) } do
		local spawn = Instance.new("SpawnLocation")
		spawn.Name = teamName .. "Spawn" .. i
		spawn.Anchored = true
		spawn.Size = V(5, 1, 5)
		spawn.CFrame = CFrame.lookAt(mx(p, f), mx(p, f) + east)
		spawn.TeamColor = BrickColor.new(team.BrickColor)
		spawn.Neutral = false
		spawn.AllowTeamChangeOnTouch = false
		spawn.Duration = Config.Match.SpawnShieldSeconds
		spawn.Material = Enum.Material.SmoothPlastic
		spawn.Color = team.Dim
		spawn.TopSurface = Enum.SurfaceType.Smooth
		spawn.CanTouch = true
		spawn.Parent = ctx.spawns
		ctx.parts += 1
	end

	-- North garden (Z 23..80).
	boxM(g, "Hedge", V(-54, 0, 33), V(-42, 3.5, 36), f, HEDGE)
	boxM(g, "Hedge", V(-50, 0, 54), V(-36, 3.5, 57), f, HEDGE)
	boxM(g, "Hedge", V(-72, 0, 66), V(-62, 3.5, 69), f, HEDGE)
	boxM(g, "RuinWall", V(-62, 0, 40), V(-60, 6, 46), f, STONE)
	boxM(g, "RuinWall", V(-62, 0, 46), V(-60, 3.8, 50), f, STONE)
	boxM(c, "Rubble", V(-59.5, 0, 47), V(-58, 0.8, 48.6), f, DARK_COS)
	ivy(mx(V(-59.85, 3.2, 43), f), east, 3, 4)
	-- Well.
	vcyl(g, "Well", mx(V(-44, 0, 40), f), 6, 3, STONE_LIGHT)
	vcyl(c, "WellWater", mx(V(-44, 2.9, 40), f), 4.8, 0.15, cosmetic(C.Water, Enum.Material.Glass, 0.2))
	boxM(g, "WellPost", V(-46.9, 3, 39.6), V(-46.3, 7.2, 40.4), f, WOOD)
	boxM(g, "WellPost", V(-41.7, 3, 39.6), V(-41.1, 7.2, 40.4), f, WOOD)
	boxM(c, "WellBeam", V(-47.2, 7.2, 39.7), V(-40.8, 7.6, 40.3), f, cosmetic(C.Wood, Enum.Material.WoodPlanks))
	boxM(c, "WellRoof", V(-47.6, 7.6, 38.2), V(-40.4, 8.2, 41.8), f, DARK_COS)
	-- Geometric obelisk.
	boxM(g, "Plinth", V(-86, 0, 50), V(-82, 3, 54), f, STONE_LIGHT)
	boxM(g, "Obelisk", V(-85, 3, 51), V(-83, 11, 53), f, STONE_DARK)
	boxM(c, "ObeliskCap", V(-85.3, 11, 50.7), V(-82.7, 11.6, 53.3), f, GOLD_COS)
	-- Flower bed along the north wall.
	planter(mx(V(-104, 0, 73.6), f), mx(V(-74, 0, 77.4), f), 1.5, 14, false)
	lampPost(mx(V(-48, 0, 27), f))
	lampPost(mx(V(-40, 0, 72), f))
	boxM(c, "PathGreenhouse", V(-38, 0.02, 47), V(-22, 0.08, 53), f, FLAG_COS)

	-- Middle approach to the cloister (Z -20..20).
	boxM(g, "LowWall", V(-62, 0, -6), V(-60, 3.5, 6), f, STONE)
	boxM(c, "LowWallCap", V(-62.2, 3.5, -6.2), V(-59.8, 3.8, 6.2), f, TRIM_COS)
	crateStack(mx(V(-48, 0, 12), f))
	barrel(mx(V(-47, 0, -12), f))
	barrel(mx(V(-44.5, 0, -14), f))
	vcyl(g, "BrokenColumn", mx(V(-40, 0, 7), f), 2.4, 8, STONE_LIGHT)
	vcyl(g, "BrokenColumn", mx(V(-40, 0, -7), f), 2.4, 5, STONE_LIGHT)
	vcyl(c, "ColumnBase", mx(V(-40, 0, 7), f), 3.2, 0.6, TRIM_COS)
	vcyl(c, "ColumnBase", mx(V(-40, 0, -7), f), 3.2, 0.6, TRIM_COS)
	lampPost(mx(V(-68, 0, 14), f))

	-- South court and the ramp to the rooftop courtyard (Z -80..-20).
	boxM(g, "LowWall", V(-62, 0, -48), V(-50, 3.5, -46), f, STONE)
	boxM(c, "LowWallCap", V(-62.2, 3.5, -48.2), V(-49.8, 3.8, -45.8), f, TRIM_COS)
	crateStack(mx(V(-62, 0, -68), f))
	boxM(g, "Cart", V(-56, 0, -34), V(-50, 2.6, -30), f, WOOD)
	boxM(c, "CartBoard", V(-56, 2.6, -34), V(-55.6, 3.6, -30), f, cosmetic(C.Wood, Enum.Material.WoodPlanks))
	boxM(c, "CartBoard", V(-50.4, 2.6, -34), V(-50, 3.6, -30), f, cosmetic(C.Wood, Enum.Material.WoodPlanks))
	for _, x in { -56.3, -49.7 } do
		newPart(
			c,
			"CartWheel",
			CFrame.new(mx(V(x, 1.3, -32), f)),
			V(0.5, 2.6, 2.6),
			withShape(cosmetic(C.Wood, Enum.Material.WoodPlanks), Enum.PartType.Cylinder)
		)
	end
	lampPost(mx(V(-66, 0, -40), f))

	-- Ramp: ground at Z -30 up to the landing at Z -62 (Y 16), flush against the undercroft wall.
	ramp(g, "CourtyardRamp", mx(V(-35.5, 0, -30), f), mx(V(-35.5, COURT_Y, -62), f), 9, 1, STONE_LIGHT)
	-- Solid fill under the slab (stepped, kept below the walking surface).
	for i = 1, 3 do
		local zTop = -30 - 8 * i
		local fillTop = 4 * i - 1.4
		boxM(g, "RampFill", V(-40, 0, zTop - 8), V(-31, fillTop, zTop), f, STONE)
	end
	for i = 0, 4 do
		local z = -30 - 8 * i
		local y = 4 * i
		boxM(c, "RampPost", V(-40.3, y, z - 0.2), V(-39.9, y + 3.2, z + 0.2), f, IRON_COS)
	end
	ramp(c, "RampRail", mx(V(-40.1, 3.2, -30), f), mx(V(-40.1, COURT_Y + 3.2, -62), f), 0.3, 0.3, IRON_COS)
	-- Landing beside the courtyard (gap in the parapet at Z -70..-62).
	boxM(g, "Landing", V(-42, COURT_Y - 2, -71), V(-31, COURT_Y, -62), f, STONE_LIGHT)
	boxM(g, "LandingPillar", V(-42, 0, -71), V(-40, COURT_Y - 2, -69), f, STONE_DARK)
	boxM(g, "LandingPillar", V(-42, 0, -64), V(-40, COURT_Y - 2, -62), f, STONE_DARK)
	boxM(g, "LandingParapet", V(-42, COURT_Y, -71), V(-41, COURT_Y + 3, -62), f, STONE)
	boxM(g, "LandingParapet", V(-41, COURT_Y, -71), V(-31, COURT_Y + 3, -70.2), f, STONE)
	ivy(mx(V(-42.15, 7, -63), f), -east, 1.8, 8)
end

local function buildCloister()
	local g, c = ctx.g, ctx.c
	-- Garth floor: grass halves with a flagstone strip along the X axis.
	box(c, "GarthGrass", V(-24, 0.02, 4), V(24, 0.08, 20), GRASS_COS)
	box(c, "GarthGrass", V(-24, 0.02, -20), V(24, 0.08, -4), GRASS_COS)
	box(c, "GarthPath", V(-30, 0.02, -4), V(30, 0.09, 4), FLAG_COS)
	box(c, "NorthPath", V(-5, 0.02, 23), V(5, 0.09, 40), FLAG_COS)

	-- Rose-window wall with a pointed-arch doorway to the north garden.
	box(g, "RoseWallW", V(-30, 0, 20), V(-5, 28, 23), STONE)
	box(g, "RoseWallE", V(5, 0, 20), V(30, 28, 23), STONE)
	box(g, "RoseWallLintel", V(-5, 11, 20), V(5, 28, 23), STONE)
	box(c, "RoseWallCoping", V(-30.4, 28, 19.6), V(30.4, 28.8, 23.4), TRIM_COS)
	for _, x in { -5, 5 } do
		box(c, "DoorJamb", V(x - 0.6, 0, 19.7), V(x + 0.6, 11, 20), TRIM_COS)
	end
	for _, s in { -1, 1 } do
		local cf = CFrame.new(s * 2.4, 12.2, 19.85) * CFrame.Angles(0, 0, rad(-s * 34))
		newPart(c, "ArchTrim", cf, V(6, 0.9, 0.3), TRIM_COS)
	end
	-- Rose window (south face): stone ring, glowing glass, inner ring, 12 spokes, hub.
	local wz = 19.8
	local function disc(name: string, d: number, depth: number, props: Props)
		local cf = CFrame.new(0, 19.5, wz - depth) * CFrame.Angles(0, rad(90), 0)
		return newPart(c, name, cf, V(0.3, d, d), withShape(props, Enum.PartType.Cylinder))
	end
	disc("RoseRing", 15, 0, DARK_COS)
	local glass = disc("RoseGlass", 13, 0.06, cosmetic(C.Rose, Enum.Material.Neon))
	disc("RoseInnerRing", 7.6, 0.12, DARK_COS)
	disc("RoseInnerGlass", 6.6, 0.18, cosmetic(C.RoseInner, Enum.Material.Neon))
	for k = 0, 5 do
		local cf = CFrame.new(0, 19.5, wz - 0.3) * CFrame.Angles(0, 0, rad(k * 30))
		newPart(c, "RoseSpoke", cf, V(0.55, 13, 0.4), DARK_COS)
	end
	disc("RoseHub", 2.6, 0.45, TRIM_COS)
	pointLight(glass, C.Rose, 26, 0.9)
	banner("BannerRoseW", V(-18, 17, 19.75), V(0, 0, -1), 5, 10, C.Plum, nil)
	banner("BannerRoseE", V(18, 17, 19.75), V(0, 0, -1), 5, 10, C.Plum, nil)
	wallLantern(V(-10, 9, 19.3), V(0, 0, -1), 18)
	wallLantern(V(10, 9, 19.3), V(0, 0, -1), 18)
	for _, p in { V(-26, 6, 19.85), V(-13, 4.5, 19.85), V(23, 8, 19.85) } do
		ivy(p, V(0, 0, -1), ctx.rng:NextNumber(2.5, 4), ctx.rng:NextNumber(6, 10))
	end
	for _, p in { V(-22, 7, 23.15), V(16, 5, 23.15) } do
		ivy(p, V(0, 0, 1), 4, 8)
	end

	-- Covered walkways on the west and east sides (roof Y 12..13.2) with pillar arcades.
	for _, f in { 1, -1 } do
		boxM(g, "WalkRoof", V(-30.4, 12, -20), V(-23.6, 13.2, 20), f, STONE_DARK)
		boxM(c, "WalkRoofTrim", V(-30.6, 13.2, -20.2), V(-23.4, 13.6, 20.2), f, TRIM_COS)
		boxM(c, "WalkFloor", V(-30, 0.02, -20), V(-24, 0.08, 20), f, FLAG_COS)
		for _, z in { -18, -12, -6, 6, 12, 18 } do
			for _, x in { -24.6, -29.4 } do
				boxM(g, "ArcadePillar", V(x - 0.8, 0, z - 0.8), V(x + 0.8, 12, z + 0.8), f, STONE_LIGHT)
				boxM(c, "PillarCapital", V(x - 1.1, 11.2, z - 1.1), V(x + 1.1, 12, z + 1.1), f, TRIM_COS)
			end
		end
		-- Parapets between the outer pillars (cover facing the side courts).
		for _, z in { -15, 15 } do
			boxM(g, "WalkParapet", V(-30, 0, z - 2.2), V(-29, 3.2, z + 2.2), f, STONE)
		end
		hangingLantern(mx(V(-27, 10.2, -9), f), 1, 18)
		hangingLantern(mx(V(-27, 10.2, 9), f), 1, 18)
	end

	-- Fountain at the centre.
	vcyl(g, "FountainBasin", V(0, 0, 0), 12, 2.6, STONE_LIGHT)
	vcyl(c, "FountainWater", V(0, 2.5, 0), 10.6, 0.15, cosmetic(C.Water, Enum.Material.Glass, 0.15))
	vcyl(g, "FountainColumn", V(0, 2.6, 0), 2, 3, STONE)
	vcyl(c, "FountainBowl", V(0, 5.6, 0), 4.2, 0.7, TRIM_COS)
	vcyl(c, "FountainTop", V(0, 6.3, 0), 1, 1.2, cosmetic(C.TealGlow, Enum.Material.Neon))
	-- Garth planters.
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			planter(V(sx * 9, 0, sz * 9.5), V(sx * 17, 0, sz * 14.5), 3, 8, sx * sz > 0)
		end
	end
	-- Low walls on the south edge of the garth, open in the middle.
	box(g, "GarthWallW", V(-24, 0, -20.5), V(-8, 3.5, -19.5), STONE)
	box(g, "GarthWallE", V(8, 0, -20.5), V(24, 3.5, -19.5), STONE)
	box(c, "GarthWallCap", V(-24.2, 3.5, -20.7), V(-7.8, 3.8, -19.3), TRIM_COS)
	box(c, "GarthWallCap", V(7.8, 3.5, -20.7), V(24.2, 3.8, -19.3), TRIM_COS)

	-- North garden walk between the rose wall and the greenhouse.
	for _, f in { 1, -1 } do
		boxM(g, "GardenHedge", V(-18, 0, 29), V(-10, 3.5, 32), f, HEDGE)
		lampPost(mx(V(-10, 0, 37), f))
	end
end

local function buildGreenhouse()
	local g, c = ctx.g, ctx.c
	box(g, "GreenhouseFloor", V(-22, 0, 40), V(22, 0.5, 76), { color = C.GreenFloor, material = Enum.Material.Slate })
	box(c, "GreenhouseAisle", V(-4, 0.5, 40), V(4, 0.55, 52), FLAG_COS)
	-- Stone knee walls (Y 0..3); door gaps: south X -8..8, west/east Z 46..54.
	box(g, "KneeSouthW", V(-22, 0, 40), V(-8, 3, 41), STONE)
	box(g, "KneeSouthE", V(8, 0, 40), V(22, 3, 41), STONE)
	box(g, "KneeNorth", V(-22, 0, 75), V(22, 3, 76), STONE)
	for _, f in { 1, -1 } do
		boxM(g, "KneeSide", V(-22, 0, 40), V(-21, 3, 46), f, STONE)
		boxM(g, "KneeSide", V(-22, 0, 54), V(-21, 3, 76), f, STONE)
	end
	-- Glass above the knee walls (Y 3..14) and the transoms over the doors.
	glassWall(V(-22, 3, 40.3), V(-8, 14, 40.7))
	glassWall(V(8, 3, 40.3), V(22, 14, 40.7))
	glassWall(V(-8, 11, 40.3), V(8, 14, 40.7))
	glassWall(V(-22, 3, 75.3), V(22, 14, 75.7))
	for _, f in { 1, -1 } do
		glassWall(mx(V(-21.7, 3, 40), f), mx(V(-21.3, 14, 46), f))
		glassWall(mx(V(-21.7, 3, 54), f), mx(V(-21.3, 14, 76), f))
		glassWall(mx(V(-21.7, 10, 46), f), mx(V(-21.3, 14, 54), f))
	end
	-- Frame posts (collidable) at the corners and door edges.
	for _, p in
		{ V(-21.5, 0, 40.5), V(21.5, 0, 40.5), V(-21.5, 0, 75.5), V(21.5, 0, 75.5), V(-8, 0, 40.5), V(8, 0, 40.5) }
	do
		box(g, "FramePost", p + V(-0.6, 0, -0.6), p + V(0.6, 14, 0.6), FRAME)
	end
	for _, f in { 1, -1 } do
		for _, z in { 46, 54 } do
			boxM(g, "FramePost", V(-22.1, 0, z - 0.6), V(-20.9, 14, z + 0.6), f, FRAME)
		end
	end
	-- Pitched glass roof: ridge along Z at X 0 / Y 22, eaves at X +-22 / Y 14.
	local pitch = math.atan(8 / 22)
	local slope = math.sqrt(22 * 22 + 8 * 8)
	for _, s in { -1, 1 } do
		local plane = CFrame.new(s * 11, 18, 58) * CFrame.Angles(0, 0, -s * pitch)
		newPart(g, "RoofGlass", plane, V(slope + 0.6, 0.3, 36.6), GLASS)
		for z = 40.5, 75.5, 5 do
			local rafter = CFrame.new(s * 11, 18, z) * CFrame.Angles(0, 0, -s * pitch) * CFrame.new(0, -0.3, 0)
			newPart(c, "Rafter", rafter, V(slope, 0.35, 0.35), FRAME_COS)
		end
		box(c, "Eave", V(s * 22 - 0.4, 13.7, 39.6), V(s * 22 + 0.4, 14.3, 76.4), FRAME_COS)
	end
	box(c, "Ridge", V(-0.4, 21.8, 39.6), V(0.4, 22.4, 76.4), FRAME_COS)
	-- Gable glass (wedges: tall side at the ridge).
	for _, z in { 40.5, 75.5 } do
		wedge(
			c,
			"GableGlass",
			CFrame.fromMatrix(V(-11, 18, z), V(0, 0, -1), V(0, 1, 0), V(1, 0, 0)),
			V(0.3, 8, 22),
			cosmetic(C.Glass, Enum.Material.Glass, 0.62)
		)
		wedge(
			c,
			"GableGlass",
			CFrame.fromMatrix(V(11, 18, z), V(0, 0, 1), V(0, 1, 0), V(-1, 0, 0)),
			V(0.3, 8, 22),
			cosmetic(C.Glass, Enum.Material.Glass, 0.62)
		)
	end
	-- Planters along the walls, kept outside a 15-stud circle around the plant at (0, 57).
	for _, f in { 1, -1 } do
		planter(mx(V(-21, 0.5, 56), f), mx(V(-18, 0.5, 74), f), 2.5, 9, f > 0)
		planter(mx(V(-21, 0.5, 41.2), f), mx(V(-13, 0.5, 43.6), f), 2.5, 6, f < 0)
		for _, z in { 60, 68 } do
			ball(c, "Shrub", mx(V(-19.5, 4.2, z), f), 2.6, cosmetic(C.Hedge, Enum.Material.Grass))
		end
	end
	planter(V(-14, 0.5, 72.6), V(14, 0.5, 75), 2.5, 12, true)
	-- Soil bed where Bellvine roots (cosmetic only; the root anchor sits on the floor top).
	vcyl(c, "BellvineBed", V(0, 0.5, 57), 7, 0.1, cosmetic(C.Soil, Enum.Material.Ground))
	vcyl(c, "BellvineBedRim", V(0, 0.5, 57), 7.8, 0.06, TRIM_COS)
	-- Hanging vines and lanterns.
	for _, p in { V(-15, 11, 47), V(15, 11, 47), V(-12, 12, 66), V(12, 12, 66) } do
		box(c, "HangingVine", p + V(-0.2, 0, -0.2), p + V(0.2, 3, 0.2), IVY_COS)
		ball(c, "VineLeaves", p + V(0, 3, 0), 1.8, IVY_COS)
	end
	hangingLantern(V(-10, 11.5, 50), 2.5, 18)
	hangingLantern(V(10, 11.5, 50), 2.5, 18)
	hangingLantern(V(0, 13, 69), 2.5, 20)
	ivy(V(-14, 1.5, 39.85), V(0, 0, -1), 5, 2.6)
	ivy(V(15, 1.5, 39.85), V(0, 0, -1), 4, 2.6)
end

local function buildUndercroftAndCourtyard()
	local g, c = ctx.g, ctx.c
	-- Courtyard floor slab (its underside is the undercroft ceiling at Y 14).
	box(g, "CourtyardFloor", V(-31, COURT_Y - 2, -78), V(31, COURT_Y, -26), STONE_LIGHT)
	box(c, "CourtyardPaving", V(-30, COURT_Y + 0.01, -69.5), V(30, COURT_Y + 0.06, -27), FLAG_COS)
	-- Back wall (south): undercroft wall below, arcade back wall and the perch wall above.
	box(g, "CourtyardBackWall", V(-32, 0, -80), V(32, 34, -78), STONE)
	-- Undercroft walls. West/east: one door each at Z -76..-71. North: three arches.
	for _, f in { 1, -1 } do
		boxM(g, "UndercroftWall", V(-31, 0, -78), V(-30, COURT_Y - 2, -76), f, STONE)
		boxM(g, "UndercroftWall", V(-31, 0, -71), V(-30, COURT_Y - 2, -27), f, STONE)
		boxM(g, "UndercroftLintel", V(-31, 10, -76), V(-30, COURT_Y - 2, -71), f, STONE)
	end
	for _, span in { { -31, -20 }, { -12, -4 }, { 4, 12 }, { 20, 31 } } do
		box(g, "UndercroftNorth", V(span[1], 0, -27), V(span[2], COURT_Y - 2, -26), STONE)
	end
	for _, span in { { -20, -12 }, { -4, 4 }, { 12, 20 } } do
		box(g, "UndercroftArch", V(span[1], 10, -27), V(span[2], COURT_Y - 2, -26), STONE)
		box(
			c,
			"ArchKeystone",
			V((span[1] + span[2]) / 2 - 0.7, 9.4, -25.85),
			V((span[1] + span[2]) / 2 + 0.7, 11, -25.7),
			TRIM_COS
		)
	end
	-- Undercroft pillars and cover.
	for _, x in { -18, -6, 6, 18 } do
		for _, z in { -38, -52, -64 } do
			box(g, "UndercroftPillar", V(x - 1, 0, z - 1), V(x + 1, COURT_Y - 2, z + 1), STONE_DARK)
		end
	end
	for _, f in { 1, -1 } do
		boxM(g, "UndercroftLowWall", V(-14, 0, -46), V(-6, 3.5, -45), f, STONE)
		crateStack(mx(V(-22, 0, -58), f))
		hangingLantern(mx(V(-12, 12.3, -45), f), 0.7, 20)
	end
	box(g, "UndercroftLowWall", V(-4, 0, -74), V(4, 3.5, -72), STONE)
	hangingLantern(V(0, 12.3, -62), 0.7, 20)

	-- Crenellated parapets: north edge and the west/east edges up to the ramp landings.
	parapet(V(-31, COURT_Y, -27), V(31, COURT_Y, -26), COURT_Y + 3)
	for _, f in { 1, -1 } do
		parapet(mx(V(-31, COURT_Y, -62), f), mx(V(-30, COURT_Y, -27), f), COURT_Y + 3)
		boxM(g, "ArcadeEndWall", V(-31, COURT_Y, -78), V(-30, 28.5, -70), f, STONE)
	end
	for _, p in { V(-18, COURT_Y + 1.5, -25.85), V(9, COURT_Y + 1.5, -25.85) } do
		ivy(p, V(0, 0, 1), 4, 2.6)
	end

	-- Arcade along the south side (roof Y 27..28.5), open to the courtyard.
	box(g, "ArcadeRoof", V(-31, 27, -78), V(31, 28.5, -69.5), STONE_DARK)
	box(c, "ArcadeRoofTrim", V(-31.2, 28.5, -69.9), V(31.2, 28.9, -69.3), TRIM_COS)
	box(c, "ArcadeBeam", V(-30, 25.4, -71.2), V(30, 27, -69.8), STONE_DARK)
	for x = -25, 25, 10 do
		box(g, "ArcadeColumn", V(x - 0.8, COURT_Y, -71.3), V(x + 0.8, 27, -69.7), STONE_LIGHT)
		box(c, "ColumnCapital", V(x - 1.1, 24.8, -71.6), V(x + 1.1, 25.4, -69.4), TRIM_COS)
	end
	wallLantern(V(-12, 23, -77.3), V(0, 0, 1), 18)
	wallLantern(V(12, 23, -77.3), V(0, 0, 1), 18)
	for _, x in { -20, -6, 6, 20 } do
		banner("BannerArcade", V(x, 23.6, -69.1), V(0, 0, 1), 4, 6, C.Plum, nil)
	end
	-- Perch wall top: merlons either side of the dragon's ledge.
	for x = -30, 30, 4 do
		if math.abs(x) > 8 then
			box(g, "Merlon", V(x - 1, 34, -80), V(x + 1, 35.5, -78), STONE)
		end
	end
	box(g, "PerchLedge", V(-7, 34, -81), V(7, 35, -74), STONE_LIGHT)
	for _, x in { -5, 5 } do
		box(c, "PerchCorbel", V(x - 1, 31.5, -78), V(x + 1, 34, -74.5), DARK_COS)
	end
	ivy(V(-19, 31, -77.85), V(0, 0, 1), 5, 4)
	ivy(V(23, 30.5, -77.85), V(0, 0, 1), 4, 5)

	-- Courtyard cover (corners only, so the middle stays open for the pounce circle).
	for _, f in { 1, -1 } do
		planter(mx(V(-25, COURT_Y, -38), f), mx(V(-19, COURT_Y, -34), f), 3, 7, true)
		planter(mx(V(-25, COURT_Y, -62), f), mx(V(-19, COURT_Y, -58), f), 3, 7, true)
		lampPost(mx(V(-27.5, COURT_Y, -29.5), f))
		lampPost(mx(V(-27.5, COURT_Y, -66.5), f))
	end

	-- Landing pad (visible marked circle; gameplay anchor) and its gold ring / diamond marker.
	local padCenter = V(0, COURT_Y + 0.15, -36)
	local pad =
		newPart(ctx.gnawer, "LandingPad", CFrame.new(padCenter) * CFrame.Angles(0, 0, rad(90)), V(0.3, 16, 16), {
			color = C.Pad,
			material = Enum.Material.Slate,
			shape = Enum.PartType.Cylinder,
			shadow = false,
		})
	pad.CanTouch = false
	vcyl(c, "LandingPadRing", V(0, COURT_Y, -36), 17.4, 0.26, cosmetic(C.PadMark, Enum.Material.Neon))
	newPart(
		c,
		"LandingPadMark",
		CFrame.new(0, COURT_Y + 0.32, -36) * CFrame.Angles(0, rad(45), 0),
		V(7, 0.06, 7),
		cosmetic(C.PadMark, Enum.Material.Neon)
	)
	newPart(
		c,
		"LandingPadMarkInner",
		CFrame.new(0, COURT_Y + 0.35, -36) * CFrame.Angles(0, rad(45), 0),
		V(5.2, 0.06, 5.2),
		cosmetic(C.Pad, Enum.Material.Slate)
	)
end

local function buildAnchors()
	local b, r = ctx.bellvine, ctx.gnawer
	local floorTop = 0.5 -- greenhouse floor
	newPart(b, "BellvineRoot", CFrame.lookAt(V(0, floorTop, 57), V(0, floorTop, 40)), V(2, 0.2, 2), MARKER)
	newPart(b, "GreenhouseZone", CFrame.new(0, floorTop + 10.75, 58), V(42, 21.5, 34), MARKER)
	newPart(b, "RescueWaypoint", CFrame.lookAt(V(0, 3, 37), V(0, 3, 57)), V(2, 2, 2), MARKER)

	newPart(r, "Perch", CFrame.lookAt(V(0, 35, -76.5), V(0, 35, -50)), V(6, 0.2, 4), MARKER)
	-- Open floor only (Z -69..-26): the roofed arcade (Z -78..-69.5, roof Y 27) is left out so the
	-- pounce circle never lands under the arcade roof, where the dragon would clip through it.
	-- BodyInset = 1: the dragon's whole body (not just its pivot) stays inside both zones (DragonConfig.zoneInset).
	local court = newPart(r, "CourtyardZone", CFrame.new(0, COURT_Y + 6, -47.5), V(60, 12, 43), MARKER)
	court:SetAttribute("BodyInset", 1)
	local air = newPart(r, "AirspaceZone", CFrame.new(0, (COURT_Y + 72) / 2, -43), V(84, 72 - COURT_Y, 50), MARKER)
	air:SetAttribute("BodyInset", 1)
	-- Visible marking of the dragon airspace: a faint violet frame floating along its edges
	-- (cosmetic: no collision, no shots). Keep in step with AirspaceZone above.
	local edgeY = COURT_Y + 18
	local edge = cosmetic(C.Purple, Enum.Material.Neon, 0.45)
	box(ctx.c, "AirspaceEdge", V(-42, edgeY - 0.15, -18.15), V(42, edgeY + 0.15, -17.85), edge)
	box(ctx.c, "AirspaceEdge", V(-42, edgeY - 0.15, -68.15), V(42, edgeY + 0.15, -67.85), edge)
	box(ctx.c, "AirspaceEdge", V(-42.15, edgeY - 0.15, -68), V(-41.85, edgeY + 0.15, -18), edge)
	box(ctx.c, "AirspaceEdge", V(41.85, edgeY - 0.15, -68), V(42.15, edgeY + 0.15, -18), edge)
	for _, corner in { V(-42, edgeY, -18), V(42, edgeY, -18), V(-42, edgeY, -68), V(42, edgeY, -68) } do
		ball(ctx.c, "AirspaceBeacon", corner, 1.2, cosmetic(C.Purple, Enum.Material.Neon))
	end
	newPart(r, "RestSpot", CFrame.lookAt(V(0, COURT_Y, -54), V(0, COURT_Y, -40)), V(12, 0.2, 16), MARKER)
end

local function buildLighting(model: Model)
	local cfg = Instance.new("Configuration")
	cfg.Name = "ArenaLighting"
	cfg:SetAttribute("ClockTime", 18.1)
	cfg:SetAttribute("GeographicLatitude", 38)
	cfg:SetAttribute("Brightness", 2)
	cfg:SetAttribute("ExposureCompensation", 0.15)
	cfg:SetAttribute("Ambient", Color3.fromRGB(66, 60, 76))
	cfg:SetAttribute("OutdoorAmbient", Color3.fromRGB(116, 106, 130))
	cfg:SetAttribute("EnvironmentDiffuseScale", 0.5)
	cfg:SetAttribute("EnvironmentSpecularScale", 0.5)
	cfg:SetAttribute("GlobalShadows", true)
	cfg:SetAttribute("FogStart", 0)
	cfg:SetAttribute("FogEnd", 100000)
	cfg:SetAttribute("FogColor", Color3.fromRGB(122, 112, 142))
	local atm = Instance.new("Atmosphere")
	atm.Density = 0.32
	atm.Offset = 0.2
	atm.Color = Color3.fromRGB(172, 152, 192)
	atm.Decay = Color3.fromRGB(92, 74, 112)
	atm.Glare = 0.2
	atm.Haze = 1.6
	atm.Parent = cfg
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Brightness = 0.02
	cc.Contrast = 0.1
	cc.Saturation = 0.05
	cc.TintColor = Color3.fromRGB(246, 238, 255)
	cc.Parent = cfg
	local bloom = Instance.new("BloomEffect")
	bloom.Intensity = 0.6
	bloom.Size = 24
	bloom.Threshold = 1.3
	bloom.Parent = cfg
	cfg.Parent = model
end

----------------------------------------------------------------------------------------
-- Public API
----------------------------------------------------------------------------------------

-- Builds Model "Monastery" under `parent` (default ServerStorage.CrosswireArenas is up to the caller).
-- Returns the existing model unchanged unless opts.replace is set.
function MonasteryArena.build(parent: Instance, opts: BuildOptions?): Model
	local existing = parent:FindFirstChild(ARENA_NAME)
	if existing and existing:IsA("Model") and not (opts and opts.replace) then
		return existing
	end
	if existing then
		existing:Destroy()
	end

	local model = Instance.new("Model")
	model.Name = ARENA_NAME
	model:SetAttribute("DisplayName", "MONASTERY")
	model:SetAttribute("Mode", "TDM")
	model:SetAttribute("MapId", "monastery")
	model:SetAttribute("Generated", true)

	local encounters = folder(model, "Encounters")
	ctx = {
		model = model,
		g = folder(model, "Gameplay"),
		c = folder(model, "Cosmetic"),
		spawns = folder(model, "Spawns"),
		bellvine = folder(encounters, "Bellvine"),
		gnawer = folder(encounters, "RoofGnawer"),
		rng = Random.new(5021),
		parts = 0,
		lights = 0,
	}

	buildShell()
	buildTeamSide("Teal", 1)
	buildTeamSide("Amber", -1)
	buildCloister()
	buildGreenhouse()
	buildUndercroftAndCourtyard()
	buildAnchors()
	buildLighting(model)

	local view = Instance.new("Part")
	view.Name = "SpectatorView"
	view.Anchored = true
	view.CanCollide = false
	view.CanQuery = false
	view.CanTouch = false
	view.Transparency = 1
	view.Size = V(1, 1, 1)
	view.CFrame = CFrame.lookAt(V(0, 150, -205), V(0, 0, -6))
	view.Parent = model

	model:SetAttribute("PartCount", ctx.parts)
	model.Parent = parent
	print(string.format("[Crosswire] Monastery built: %d parts, %d lights", ctx.parts, ctx.lights))
	return model
end

return MonasteryArena
