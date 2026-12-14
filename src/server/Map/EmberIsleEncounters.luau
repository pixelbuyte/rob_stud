--!strict
-- Ember Isle dragon roost (BLACKLINE). Adds the Ash Dragon encounter to the Studio-owned Ember Isle arena
-- (tools/emberisle/EmberIsleBuilder.luau builds the map; this module never edits it). Called once from
-- ArenaSystem.init (the [EmberIsleEncounters] block there) while the arena is still in ServerStorage; nothing
-- here is saved into the place, so it survives every Ember Isle rebuild.
--
-- Where: the south island (layout pad `south_isle`, flat ground Y 12 from x -96..96, z 212..296), the neutral
-- flank both teams reach by the short SW / SE bridges. The volcano stands behind it to the north.
--   Rest dais       round dark-stone platform with ember cracks at (0, 240), d 44: the defeated dragon rests on
--                   it (RestSpot) and the ride lands on its centre disc (LandingPad).
--   Perch spire     basalt rock column on the south shore, top Y 22 at (0, 291), facing north over the island.
--   Flight lane     ellipse above the island, Y 44..52, clear of the palms.
--   Entrance / Exit over the south sea.
-- The island's palms (+-90, 232), (+-20, 262) and sandbags (+-40, 250), (+-140, 236) are left where they are.
--
-- Anchor contract (the same as Ashwater's, read by RoofGnawerSystem / DragonCore; docs/blackline/DRAGON_V2.md):
--   Encounters.RoofGnawer (Variant "basalt", ClawSnatch true): Perch, CourtyardZone, AirspaceZone,
--   LandingPad (VISIBLE, collidable, CanQuery on), RestSpot, Folder FlightPoints (FP1..FP6), Entrance, Exit.
-- Geometry lives in a sibling Folder "EncounterChambers". Both folders carry EncountersVersion.
-- Coordinates are Ember Isle layout studs (+X east, +Z south, sea level Y 0), offset by the arena's Origin
-- attribute (the builder sets it to layout.origin, 6000, 0, 0).

local EmberIsleEncounters = {}

-- v1: south island roost.
EmberIsleEncounters.VERSION = 1

local ORIGIN = Vector3.new(6000, 0, 0) -- layout.origin (fallback when the arena has no Origin attribute)
local Y = 12 -- south island ground

type Props = {
	color: Color3?,
	material: Enum.Material?,
	transparency: number?,
	collide: boolean?,
	query: boolean?,
	shadow: boolean?,
	shape: Enum.PartType?,
}

local C = {
	Basalt = Color3.fromRGB(50, 48, 52),
	BasaltDark = Color3.fromRGB(34, 32, 36),
	Rock = Color3.fromRGB(86, 76, 68),
	Stone = Color3.fromRGB(72, 68, 70),
	Hazard = Color3.fromRGB(240, 170, 30),
	Ember = Color3.fromRGB(255, 104, 24),
	EmberLight = Color3.fromRGB(255, 140, 70),
	Pad = Color3.fromRGB(66, 62, 64),
	Sign = Color3.fromRGB(28, 24, 26),
}

local BASALT: Props = { color = C.Basalt, material = Enum.Material.Basalt }
local BASALT_DARK: Props = { color = C.BasaltDark, material = Enum.Material.Basalt }
local ROCK: Props = { color = C.Rock, material = Enum.Material.Rock }
local MARKER: Props = { transparency = 1, collide = false, query = false, shadow = false }

local function cosmetic(color: Color3, material: Enum.Material, transparency: number?): Props
	return { color = color, material = material, transparency = transparency, collide = false, query = false, shadow = false }
end

local EMBER_COS = cosmetic(C.Ember, Enum.Material.Neon)
local HAZARD_COS = cosmetic(C.Hazard, Enum.Material.SmoothPlastic)

type Ctx = { offset: Vector3, geo: Folder, enc: Folder, parts: number, lights: number }

local function W(ctx: Ctx, x: number, y: number, z: number): Vector3
	return Vector3.new(x, y, z) + ctx.offset
end

local function folder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

local function newPart(ctx: Ctx, parent: Instance, name: string, cf: CFrame, size: Vector3, props: Props): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if props.shape then
		p.Shape = props.shape
	end
	p.Size = size
	p.CFrame = cf
	p.Color = props.color or C.Basalt
	p.Material = props.material or Enum.Material.Basalt
	p.Transparency = props.transparency or 0
	p.CanCollide = if props.collide == nil then true else props.collide
	p.CanQuery = if props.query == nil then true else props.query
	p.CanTouch = false
	p.CastShadow = if props.shadow == nil then true else props.shadow
	p.Parent = parent
	ctx.parts += 1
	return p
end

-- Axis-aligned box from layout min/max corners.
local function box(ctx: Ctx, parent: Instance, name: string, x0: number, x1: number, y0: number, y1: number, z0: number, z1: number, props: Props): Part
	local size = Vector3.new(math.abs(x1 - x0), math.abs(y1 - y0), math.abs(z1 - z0))
	return newPart(ctx, parent, name, CFrame.new(W(ctx, (x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)), size, props)
end

-- Flat disc (a Cylinder part lying down): centre (x, top - thickness / 2, z).
local function disc(ctx: Ctx, parent: Instance, name: string, x: number, z: number, top: number, thickness: number, diameter: number, props: Props): Part
	local p = table.clone(props)
	p.shape = Enum.PartType.Cylinder
	local cf = CFrame.new(W(ctx, x, top - thickness / 2, z)) * CFrame.Angles(0, 0, math.rad(90))
	return newPart(ctx, parent, name, cf, Vector3.new(thickness, diameter, diameter), p)
end

local function marker(ctx: Ctx, parent: Instance, name: string, at: Vector3, lookAt: Vector3?, size: Vector3?): Part
	local p = W(ctx, at.X, at.Y, at.Z)
	local cf = if lookAt then CFrame.lookAt(p, W(ctx, lookAt.X, lookAt.Y, lookAt.Z)) else CFrame.new(p)
	return newPart(ctx, parent, name, cf, size or Vector3.new(2, 2, 2), MARKER)
end

local function zone(ctx: Ctx, parent: Instance, name: string, x0: number, x1: number, y0: number, y1: number, z0: number, z1: number): Part
	return box(ctx, parent, name, x0, x1, y0, y1, z0, z1, MARKER)
end

local function light(ctx: Ctx, at: BasePart, color: Color3, range: number, brightness: number)
	local l = Instance.new("PointLight")
	l.Color = color
	l.Range = range
	l.Brightness = brightness
	l.Shadows = false
	l.Parent = at
	ctx.lights += 1
end

-- A glowing crack: a thin neon strip from (x0, z0) to (x1, z1), just above `top`.
local function crack(ctx: Ctx, x0: number, z0: number, x1: number, z1: number, top: number, width: number)
	local a, b = W(ctx, x0, top + 0.04, z0), W(ctx, x1, top + 0.04, z1)
	local len = (b - a).Magnitude
	newPart(ctx, ctx.geo, "EmberCrack", CFrame.lookAt((a + b) / 2, b), Vector3.new(width, 0.08, len), EMBER_COS)
end

local function sign(ctx: Ctx, name: string, at: Vector3, facing: Vector3, width: number, height: number, text: string, color: Color3)
	local p = W(ctx, at.X, at.Y, at.Z)
	local cf = CFrame.lookAt(p, p + facing)
	local plate = newPart(ctx, ctx.geo, name, cf, Vector3.new(width, height, 0.4), cosmetic(C.Sign, Enum.Material.Slate))
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0
	gui.Brightness = 2
	gui.Parent = plate
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.4
	label.Text = text
	label.Parent = gui
	newPart(ctx, ctx.geo, name .. "Trim", cf * CFrame.new(0, height / 2 + 0.2, 0.1), Vector3.new(width + 0.6, 0.4, 0.5), HAZARD_COS)
	newPart(ctx, ctx.geo, name .. "Trim", cf * CFrame.new(0, -height / 2 - 0.2, 0.1), Vector3.new(width + 0.6, 0.4, 0.5), HAZARD_COS)
end

local function buildRoost(ctx: Ctx)
	local enc = folder(ctx.enc, "RoofGnawer")
	enc:SetAttribute("Variant", "basalt")
	enc:SetAttribute("ClawSnatch", true)
	enc:SetAttribute("DisplayName", "EMBER ROOST")

	-- Rest dais: two stone steps (0.5 each, an easy walk-up), ember ring in the groove between them, cracks
	-- across the top. The centre disc is the LandingPad itself (below).
	local DAIS_X, DAIS_Z = 0, 240
	local top = Y + 1
	disc(ctx, ctx.geo, "DaisBase", DAIS_X, DAIS_Z, Y + 0.5, 1.5, 44, { color = C.BasaltDark, material = Enum.Material.Slate })
	disc(ctx, ctx.geo, "DaisRing", DAIS_X, DAIS_Z, Y + 0.56, 0.1, 40.6, EMBER_COS)
	disc(ctx, ctx.geo, "DaisTop", DAIS_X, DAIS_Z, top, 1.5, 40, { color = C.Stone, material = Enum.Material.Slate })
	for i = 0, 5 do
		local a = math.rad(i * 60 + 15)
		local r0, r1 = 9.5, 19
		crack(ctx, DAIS_X + math.cos(a) * r0, DAIS_Z + math.sin(a) * r0, DAIS_X + math.cos(a + 0.18) * r1, DAIS_Z + math.sin(a + 0.18) * r1, top, 0.35)
	end
	local glow = disc(ctx, ctx.geo, "DaisGlow", DAIS_X, DAIS_Z, Y + 0.6, 0.1, 2, EMBER_COS)
	light(ctx, glow, C.EmberLight, 36, 1.4)

	-- Landing pad: visible, collidable, CanQuery on (the dragon system reads .Position). Sits on the dais top.
	local PAD_Z = 248
	local pad = disc(ctx, enc, "LandingPad", DAIS_X, PAD_Z, top + 0.3, 0.3, 16, { color = C.Pad, material = Enum.Material.Slate })
	pad.CanTouch = false
	disc(ctx, ctx.geo, "LandingPadRing", DAIS_X, PAD_Z, top + 0.06, 0.12, 17.6, cosmetic(C.Hazard, Enum.Material.Neon))
	newPart(ctx, ctx.geo, "LandingPadMark", CFrame.new(W(ctx, DAIS_X, top + 0.33, PAD_Z)) * CFrame.Angles(0, math.rad(45), 0), Vector3.new(6, 0.06, 6), HAZARD_COS)

	-- Perch spire on the south shore: a stepped basalt column, flat top Y 22, facing north over the island.
	box(ctx, ctx.geo, "PerchFoot", -10, 10, Y - 6, Y + 2, 282, 298, ROCK)
	box(ctx, ctx.geo, "PerchColumn", -7, 7, Y + 2, 21, 284, 296, BASALT)
	box(ctx, ctx.geo, "PerchTop", -8, 8, 21, 22, 283, 297, BASALT_DARK)
	box(ctx, ctx.geo, "PerchLip", -8, 8, 21.4, 22.2, 282.4, 283, HAZARD_COS)
	for _, x in { -5, 5 } do
		box(ctx, ctx.geo, "PerchCorbel", x - 1, x + 1, Y + 2, 19, 281, 284, ROCK)
	end
	local seam = box(ctx, ctx.geo, "PerchSeam", -0.3, 0.3, Y + 2, 20.5, 283.6, 283.8, EMBER_COS)
	light(ctx, seam, C.EmberLight, 24, 1)
	sign(ctx, "RoostSign", Vector3.new(0, Y + 5, 280.6), -Vector3.zAxis, 12, 2.6, "DRAGON ROOST", C.Ember)

	-- Anchors.
	marker(ctx, enc, "Perch", Vector3.new(0, 22, 290), Vector3.new(0, 22, 250), Vector3.new(6, 0.2, 4))
	zone(ctx, enc, "CourtyardZone", -92, 92, Y, Y + 12, 214, 294)
	zone(ctx, enc, "AirspaceZone", -96, 96, Y, 100, 208, 298)
	marker(ctx, enc, "RestSpot", Vector3.new(DAIS_X, top, 234), Vector3.new(DAIS_X, top, 214), Vector3.new(12, 0.2, 16))
	marker(ctx, enc, "Entrance", Vector3.new(-50, Y + 3, 300), Vector3.new(-50, Y + 3, 270), Vector3.new(12, 6, 2))
	marker(ctx, enc, "Exit", Vector3.new(50, Y + 3, 300), Vector3.new(50, Y + 3, 330), Vector3.new(12, 6, 2))
	local fp = folder(enc, "FlightPoints")
	-- Ellipse lane above the island, clear of the palms and the perch (Y 22).
	for i = 1, 6 do
		local a = math.rad((i - 1) * 60)
		local p = marker(ctx, fp, "FP" .. i, Vector3.new(math.cos(a) * 62, 44 + (i % 2) * 8, 252 + math.sin(a) * 26), nil, Vector3.new(2, 2, 2))
		p:SetAttribute("Order", i)
	end
end

-- Layout -> world offset for `arena`: its Origin attribute (set by the Ember Isle builder), else ORIGIN.
function EmberIsleEncounters.offsetFor(arena: Instance): Vector3
	local o = arena:GetAttribute("Origin")
	return if typeof(o) == "Vector3" then o else ORIGIN
end

-- True when `arena` needs a (re)build: no Encounters folder, or one we generated at an older version.
-- A hand-made Encounters folder (no EncountersVersion attribute) is left alone.
function EmberIsleEncounters.needsBuild(arena: Instance): boolean
	local enc = arena:FindFirstChild("Encounters")
	if enc == nil then
		return true
	end
	local v = enc:GetAttribute("EncountersVersion")
	return typeof(v) == "number" and v < EmberIsleEncounters.VERSION
end

-- Builds the roost and anchors into `arena` (the EmberIsle Model). Returns the Encounters folder.
function EmberIsleEncounters.build(arena: Instance, force: boolean?): Folder
	local existing = arena:FindFirstChild("Encounters")
	if existing and existing:IsA("Folder") and not force and not EmberIsleEncounters.needsBuild(arena) then
		return existing
	end
	if existing then
		if existing:GetAttribute("EncountersVersion") == nil and not force then
			return existing :: Folder -- hand-made anchors: keep them
		end
		existing:Destroy()
	end
	local oldGeo = arena:FindFirstChild("EncounterChambers")
	if oldGeo then
		oldGeo:Destroy()
	end

	local geo = Instance.new("Folder")
	geo.Name = "EncounterChambers"
	local enc = Instance.new("Folder")
	enc.Name = "Encounters"
	local ctx: Ctx = { offset = EmberIsleEncounters.offsetFor(arena), geo = geo, enc = enc, parts = 0, lights = 0 }
	buildRoost(ctx)
	for _, f in { geo, enc } do
		f:SetAttribute("EncountersVersion", EmberIsleEncounters.VERSION)
		f:SetAttribute("GeneratedBy", "EmberIsleEncounters")
	end
	geo:SetAttribute("PartCount", ctx.parts)
	geo:SetAttribute("LightCount", ctx.lights)
	geo.Parent = arena
	enc.Parent = arena
	return enc
end

-- Build when needed (called by ArenaSystem.init). Returns true when it built something.
function EmberIsleEncounters.ensure(arena: Instance): boolean
	if not EmberIsleEncounters.needsBuild(arena) then
		return false
	end
	EmberIsleEncounters.build(arena)
	return true
end

return EmberIsleEncounters
