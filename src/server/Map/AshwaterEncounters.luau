--!strict
-- Ashwater encounter chambers (BLACKLINE). Code-built, anchored basalt chambers bolted onto the Studio-owned
-- Ashwater arena, plus the `Encounters` anchors the encounter systems read. Called once from ArenaSystem.init
-- (see the [AshwaterEncounters] block there) while the arena is still in ServerStorage; nothing here is saved
-- into the place.
--
-- Layout coordinates are the ones tools/studio/ashwater/AshwaterBuilder.luau uses (bay centre = 0,0; quay tops
-- Y 6). The builder moves the finished model by ORIGIN, so this module reads the real offset back from the
-- arena's BoundsMarker (layout centre 0, -79.5, 0) and falls back to ORIGIN.
--
-- Where things are (layout X/Z, all floors Y 6). Map + reasoning: docs/blackline/maps/ashwater/ENCOUNTERS.md
--   Ember Roost (dragon)        open-air bowl in the empty SE water pocket   x 300..440  z 190..262
--   Ash Greenhouse (Bellvine)   roofed basalt cave west of BlueHead          x -318..-260 z 152..206
--   Cinder Terrace (Orchid)     open terrace past the greenhouse             x -394..-318 z 146..208
--   Choir Hollow (Choir Moss)   roofed cave east of RedHead, two exits       x 260..318  z -206..-160
--   Husk Hall (Cloister Husk)   roofed hall behind the hollow, via a passage x 318..392  z -206..-150
-- Every chamber is a cul-de-sac off a headland or the fishery: no new way between two existing places.
--
-- Anchor contract (Folder "Encounters" under the arena Model; markers are anchored, invisible,
-- CanCollide / CanTouch / CanQuery off unless noted; zones are axis-aligned boxes):
--   RoofGnawer   (Variant "basalt", ClawSnatch true)
--                Perch, CourtyardZone, AirspaceZone, LandingPad (VISIBLE, collidable, CanQuery on), RestSpot,
--                Folder FlightPoints (FP1..FP6 inside AirspaceZone), Entrance, Exit
--   Bellvine     (Variant "volcanic")  BellvineRoot, GreenhouseZone, RescueWaypoint
--   CinderOrchid OrchidRoot, LedgeZone
--   ChoirMoss    MossRoot, ChamberZone, Folder Stalks (3 glowing Parts, CanQuery ON, attribute StalkId), Exit1, Exit2
--   CloisterHusk HuskSpawn, RoomZone, DodgeLane, SlamLine (LookVector = slam direction, Size.Z = length)
-- Geometry lives in a sibling Folder "EncounterChambers". Both folders carry EncountersVersion.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("CrosswireShared")
local EnvConfig = require(Shared:WaitForChild("Environment"):WaitForChild("EnvConfig"))

local AshwaterEncounters = {}

-- v2 (review pass): walls a jumper could mount (JumpPower 50 = 7.2-stud jump) raised to 8+ studs above the
-- nearest standing surface; a tall terrace wall stops the 6-stud jump from the Shipyard spit; the terrace's
-- misleading "stand on teal" bands are gone (the orchid aims its circles at players, so no floor is safe).
AshwaterEncounters.VERSION = 2

local ORIGIN = Vector3.new(-6000, 0, 0) -- AshwaterBuilder ORIGIN (fallback only)
local BOUNDS_LAYOUT_CENTRE = Vector3.new(0, -79.5, 0) -- BoundsMarker centre in layout coordinates
local FLOOR = -16 -- bay floor
local Y = 6 -- quay / chamber floor top

export type BuildOptions = {
	origin: Vector3?, -- layout -> world offset; default read from the BoundsMarker
	force: boolean?, -- rebuild even when the stored version is current
}

type Props = {
	color: Color3?,
	material: Enum.Material?,
	transparency: number?,
	collide: boolean?,
	query: boolean?,
	touch: boolean?,
	shadow: boolean?,
	shape: Enum.PartType?,
}

local C = {
	Basalt = Color3.fromRGB(50, 48, 52),
	BasaltDark = Color3.fromRGB(34, 32, 36),
	Rock = Color3.fromRGB(86, 76, 68),
	Hazard = Color3.fromRGB(240, 170, 30),
	Ember = Color3.fromRGB(255, 104, 24),
	EmberLight = Color3.fromRGB(255, 140, 70),
	Safe = Color3.fromRGB(70, 230, 200),
	Moss = Color3.fromRGB(150, 255, 170),
	Pad = Color3.fromRGB(66, 62, 64),
	Sign = Color3.fromRGB(28, 24, 26),
}

local BASALT: Props = { color = C.Basalt, material = Enum.Material.Basalt }
local BASALT_DARK: Props = { color = C.BasaltDark, material = Enum.Material.Basalt }
local ROCK: Props = { color = C.Rock, material = Enum.Material.Rock }
local MARKER: Props = { transparency = 1, collide = false, query = false, touch = false, shadow = false }

local function cosmetic(color: Color3, material: Enum.Material, transparency: number?): Props
	return {
		color = color,
		material = material,
		transparency = transparency,
		collide = false,
		query = false,
		touch = false,
		shadow = false,
	}
end

local HAZARD_COS = cosmetic(C.Hazard, Enum.Material.SmoothPlastic)
local EMBER_COS = cosmetic(C.Ember, Enum.Material.Neon)
local SAFE_COS = cosmetic(C.Safe, Enum.Material.Neon, 0.25)
local SAFE_PAINT = cosmetic(C.Safe, Enum.Material.SmoothPlastic, 0.35)
local HAZARD_PAINT = cosmetic(C.Hazard, Enum.Material.SmoothPlastic, 0.2)

-- ------------------------------------------------------------------------------------------------ build state
type Ctx = {
	offset: Vector3,
	geo: Folder,
	enc: Folder,
	parts: number,
	lights: number,
}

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
	p.CanTouch = if props.touch == nil then false else props.touch
	p.CastShadow = if props.shadow == nil then true else props.shadow
	p.Parent = parent
	ctx.parts += 1
	return p
end

-- Axis-aligned box from layout min/max corners.
local function box(
	ctx: Ctx,
	parent: Instance,
	name: string,
	x0: number,
	x1: number,
	y0: number,
	y1: number,
	z0: number,
	z1: number,
	props: Props
): Part
	local size = Vector3.new(math.abs(x1 - x0), math.abs(y1 - y0), math.abs(z1 - z0))
	local centre = W(ctx, (x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)
	return newPart(ctx, parent, name, CFrame.new(centre), size, props)
end

local function marker(ctx: Ctx, parent: Instance, name: string, at: Vector3, lookAt: Vector3?, size: Vector3?): Part
	local p = W(ctx, at.X, at.Y, at.Z)
	local cf = if lookAt then CFrame.lookAt(p, W(ctx, lookAt.X, lookAt.Y, lookAt.Z)) else CFrame.new(p)
	return newPart(ctx, parent, name, cf, size or Vector3.new(2, 2, 2), MARKER)
end

-- Axis-aligned zone box (marker) from layout min/max corners.
local function zone(
	ctx: Ctx,
	parent: Instance,
	name: string,
	x0: number,
	x1: number,
	y0: number,
	y1: number,
	z0: number,
	z1: number
): Part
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

-- Glowing sign plate: a thin dark slab with big neon-coloured text on the face pointing toward `facing`.
local function sign(
	ctx: Ctx,
	name: string,
	at: Vector3,
	facing: Vector3,
	width: number,
	height: number,
	text: string,
	color: Color3
)
	local p = W(ctx, at.X, at.Y, at.Z)
	local cf = CFrame.lookAt(p, p + facing)
	local plate =
		newPart(ctx, ctx.geo, name, cf, Vector3.new(width, height, 0.4), cosmetic(C.Sign, Enum.Material.Slate))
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
	-- amber hazard frame above and below the plate
	newPart(
		ctx,
		ctx.geo,
		name .. "Trim",
		cf * CFrame.new(0, height / 2 + 0.2, 0.1),
		Vector3.new(width + 0.6, 0.4, 0.5),
		HAZARD_COS
	)
	newPart(
		ctx,
		ctx.geo,
		name .. "Trim",
		cf * CFrame.new(0, -height / 2 - 0.2, 0.1),
		Vector3.new(width + 0.6, 0.4, 0.5),
		HAZARD_COS
	)
end

-- Door frame: amber hazard posts + lintel stripe around an opening in a wall running along X (axis "x") or Z.
local function doorFrame(
	ctx: Ctx,
	axis: "x" | "z",
	wallCoord: number,
	a0: number,
	a1: number,
	top: number,
	thickness: number
)
	local t = thickness / 2 + 0.15
	if axis == "x" then
		-- wall along X at z = wallCoord; opening spans x a0..a1
		box(ctx, ctx.geo, "DoorTrim", a0 - 0.6, a0, Y, top, wallCoord - t, wallCoord + t, HAZARD_COS)
		box(ctx, ctx.geo, "DoorTrim", a1, a1 + 0.6, Y, top, wallCoord - t, wallCoord + t, HAZARD_COS)
		box(ctx, ctx.geo, "DoorTrim", a0 - 0.6, a1 + 0.6, top, top + 0.6, wallCoord - t, wallCoord + t, HAZARD_COS)
	else
		box(ctx, ctx.geo, "DoorTrim", wallCoord - t, wallCoord + t, Y, top, a0 - 0.6, a0, HAZARD_COS)
		box(ctx, ctx.geo, "DoorTrim", wallCoord - t, wallCoord + t, Y, top, a1, a1 + 0.6, HAZARD_COS)
		box(ctx, ctx.geo, "DoorTrim", wallCoord - t, wallCoord + t, top, top + 0.6, a0 - 0.6, a1 + 0.6, HAZARD_COS)
	end
end

-- Wall running along Z at x0..x1 from z0 to z1 with openings { {from, to, doorTop} }, solid above each door.
local function wallZ(
	ctx: Ctx,
	name: string,
	x0: number,
	x1: number,
	z0: number,
	z1: number,
	top: number,
	openings: { { number } },
	props: Props?
)
	local style = props or BASALT
	table.sort(openings, function(a, b)
		return a[1] < b[1]
	end)
	local cursor = z0
	for _, o in openings do
		if o[1] > cursor then
			box(ctx, ctx.geo, name, x0, x1, Y, top, cursor, o[1], style)
		end
		if top > o[3] then
			box(ctx, ctx.geo, name .. "Lintel", x0, x1, o[3], top, o[1], o[2], style)
		end
		doorFrame(ctx, "z", (x0 + x1) / 2, o[1], o[2], o[3], x1 - x0)
		cursor = o[2]
	end
	if cursor < z1 then
		box(ctx, ctx.geo, name, x0, x1, Y, top, cursor, z1, style)
	end
end

-- Floor seam: a thin ember-neon crack lying on the floor (cosmetic) from (x0, z0) to (x1, z1).
local function seam(ctx: Ctx, x0: number, z0: number, x1: number, z1: number, width: number?)
	local a = W(ctx, x0, Y + 0.06, z0)
	local b = W(ctx, x1, Y + 0.06, z1)
	local len = (b - a).Magnitude
	newPart(ctx, ctx.geo, "EmberSeam", CFrame.lookAt((a + b) / 2, b), Vector3.new(width or 0.6, 0.1, len), EMBER_COS)
end

-- Wall seam: a vertical ember strip on a wall face (cosmetic).
local function wallSeam(ctx: Ctx, x: number, z: number, y0: number, y1: number)
	box(ctx, ctx.geo, "EmberVein", x - 0.25, x + 0.25, y0, y1, z - 0.25, z + 0.25, EMBER_COS)
end

-- Invisible PropSystem keep-out (EnvProtected): random props never stand inside an encounter space.
local function keepOut(ctx: Ctx, x0: number, x1: number, z0: number, z1: number, top: number)
	local p = box(ctx, ctx.geo, "PropKeepOut", x0, x1, Y, top, z0, z1, MARKER)
	CollectionService:AddTag(p, EnvConfig.Tags.Protected)
end

-- Floor slab from the bay floor up to Y, quay-style, so the chamber stands on the water like the other lands.
local function floorSlab(ctx: Ctx, name: string, x0: number, x1: number, z0: number, z1: number)
	box(ctx, ctx.geo, name, x0, x1, FLOOR, Y, z0, z1, BASALT_DARK)
end

-- ------------------------------------------------------------------------------------------------ chambers

-- Ember Roost: the dragon's open-air bowl in the SE water pocket (east of the Fishery, south of the resort).
-- Two doors in the west wall (IN / OUT) off the Fishery quay; tall rim walls so nobody drops in from the resort
-- terrace (Y 14); cliffs close the south and east sides. Low perch ledge on the east wall, pad in the middle.
local function buildRoost(ctx: Ctx)
	local enc = folder(ctx.enc, "RoofGnawer")
	enc:SetAttribute("Variant", "basalt")
	enc:SetAttribute("ClawSnatch", true)
	enc:SetAttribute("DisplayName", "EMBER ROOST")

	floorSlab(ctx, "RoostFloor", 300, 440, 190, 262)
	-- North rim against the resort seawall: 10 studs above the terrace, unclimbable.
	box(ctx, ctx.geo, "RoostRimNorth", 300, 440, Y, 24, 190, 194, BASALT)
	box(ctx, ctx.geo, "RoostRimNorthCap", 300, 440, 24, 25, 189.5, 194.5, ROCK)
	-- South and east: low basalt kerbs against the cliffs (the cliffs are the real wall).
	box(ctx, ctx.geo, "RoostRimSouth", 300, 440, Y, 18, 260, 262, BASALT)
	box(ctx, ctx.geo, "RoostRimEast", 438, 440, Y, 18, 194, 260, BASALT)
	-- West wall with the two doors: IN (z 204..216) and OUT (z 238..250), 12 wide, 10 tall. Top Y 24 like the
	-- north rim: its north end is 4 studs from the resort terrace (Y 14), and a Y 20 top was a reachable jump.
	wallZ(ctx, "RoostWallWest", 300, 304, 194, 260, 24, { { 204, 216, Y + 10 }, { 238, 250, Y + 10 } })
	sign(ctx, "RoostSignIn", Vector3.new(299.6, 19, 210), -Vector3.xAxis, 10, 2.6, "EMBER ROOST  >  IN", C.Hazard)
	sign(ctx, "RoostSignOut", Vector3.new(299.6, 19, 244), -Vector3.xAxis, 10, 2.6, "<  OUT", C.Safe)
	-- Inside the same doors, facing in: big readable labels.
	sign(ctx, "RoostSignDragon", Vector3.new(304.4, 18.4, 227), Vector3.xAxis, 14, 3, "DRAGON ROOST", C.Ember)

	-- Low perch: a 10-stud basalt ledge on the east wall facing west; corbels and hazard edge.
	box(ctx, ctx.geo, "PerchLedge", 424, 438, Y, 16, 220, 236, BASALT)
	box(ctx, ctx.geo, "PerchLip", 423.4, 424, 15.4, 16.2, 220, 236, HAZARD_COS)
	for _, z in { 222, 234 } do
		box(ctx, ctx.geo, "PerchCorbel", 421, 424, Y, 13, z - 1, z + 1, ROCK)
	end
	wallSeam(ctx, 423.6, 228, Y, 15)

	-- Cover: four basalt outcrops, chest height, spread so there is always one between you and the perch.
	for _, c in { { 336, 208 }, { 336, 248 }, { 392, 212 }, { 392, 244 } } do
		box(ctx, ctx.geo, "Outcrop", c[1] - 4, c[1] + 4, Y, Y + 6, c[2] - 3, c[2] + 3, ROCK)
		box(ctx, ctx.geo, "OutcropCap", c[1] - 4.3, c[1] + 4.3, Y + 6, Y + 6.6, c[2] - 3.3, c[2] + 3.3, BASALT)
	end
	-- Ember seams in the floor (decor, also points at the pad from both doors).
	seam(ctx, 306, 210, 360, 222)
	seam(ctx, 306, 244, 360, 234)
	seam(ctx, 384, 228, 422, 228)

	-- Landing pad: visible, collidable, CanQuery on (the dragon system reads .Position).
	local padCentre = W(ctx, 372, Y + 0.15, 228)
	local pad = newPart(
		ctx,
		enc,
		"LandingPad",
		CFrame.new(padCentre) * CFrame.Angles(0, 0, math.rad(90)),
		Vector3.new(0.3, 16, 16),
		{
			color = C.Pad,
			material = Enum.Material.Slate,
			shape = Enum.PartType.Cylinder,
		}
	)
	pad.CanTouch = false
	newPart(
		ctx,
		ctx.geo,
		"LandingPadRing",
		CFrame.new(W(ctx, 372, Y + 0.05, 228)) * CFrame.Angles(0, 0, math.rad(90)),
		Vector3.new(0.12, 17.6, 17.6),
		{
			color = C.Hazard,
			material = Enum.Material.Neon,
			shape = Enum.PartType.Cylinder,
			collide = false,
			query = false,
			shadow = false,
		}
	)
	newPart(
		ctx,
		ctx.geo,
		"LandingPadMark",
		CFrame.new(W(ctx, 372, Y + 0.33, 228)) * CFrame.Angles(0, math.rad(45), 0),
		Vector3.new(6, 0.06, 6),
		HAZARD_COS
	)

	-- Lights: warm, from the seams.
	local l1 = box(ctx, ctx.geo, "RoostGlow", 340, 341, Y + 0.1, Y + 0.3, 227, 228, EMBER_COS)
	light(ctx, l1, C.EmberLight, 40, 1.2)
	local l2 = box(ctx, ctx.geo, "RoostGlow", 404, 405, Y + 0.1, Y + 0.3, 227, 228, EMBER_COS)
	light(ctx, l2, C.EmberLight, 40, 1.2)

	-- Anchors.
	marker(ctx, enc, "Perch", Vector3.new(430, 16, 228), Vector3.new(380, 16, 228), Vector3.new(6, 0.2, 4))
	zone(ctx, enc, "CourtyardZone", 306, 420, Y, Y + 12, 196, 260)
	zone(ctx, enc, "AirspaceZone", 304, 438, Y, 96, 194, 260)
	marker(ctx, enc, "RestSpot", Vector3.new(356, Y, 228), Vector3.new(320, Y, 228), Vector3.new(12, 0.2, 16))
	marker(ctx, enc, "Entrance", Vector3.new(302, Y + 3, 210), Vector3.new(330, Y + 3, 210), Vector3.new(12, 6, 2))
	marker(ctx, enc, "Exit", Vector3.new(302, Y + 3, 244), Vector3.new(280, Y + 3, 244), Vector3.new(12, 6, 2))
	local fp = folder(enc, "FlightPoints")
	-- Ellipse lane above the bowl, high enough to clear the rims (Y 24) and the perch.
	for i = 1, 6 do
		local a = math.rad((i - 1) * 60)
		local x = 372 + math.cos(a) * 46
		local z = 228 + math.sin(a) * 22
		local y = 34 + (i % 2) * 8
		local p = marker(ctx, fp, "FP" .. i, Vector3.new(x, y, z), nil, Vector3.new(2, 2, 2))
		p:SetAttribute("Order", i)
	end

	keepOut(ctx, 304, 438, 194, 260, Y + 14)
end

-- Ash Greenhouse (volcanic Bellvine) + Cinder Terrace (Cinder Orchid): a basalt island off BlueHead's west quay.
-- The greenhouse has two doors (east to BlueHead, west to the terrace); a railed walkway along the north side
-- also reaches the terrace, so neither space is a single-door trap.
local function buildWestIsland(ctx: Ctx)
	floorSlab(ctx, "AshIslandFloor", -394, -260, 146, 208)
	-- Low kerb walls along the water (the island never ends in a drop you did not choose).
	-- North side: the Shipyard spit (x -440..-336, top Y 6) ends only 6 studs north of the terrace at z 140,
	-- an easy running jump. The terrace stretch gets a 10-stud wall (Y 16) so the island stays a cul-de-sac off
	-- BlueHead; the walkway stretch (x -318..-260, 18+ studs from the spit corner) keeps the low kerb.
	box(ctx, ctx.geo, "TerraceWallNorth", -396, -318, Y, Y + 10, 146, 147, BASALT)
	box(ctx, ctx.geo, "TerraceWallNorthCap", -396, -318, Y + 10, Y + 10.4, 145.8, 147.2, ROCK)
	box(ctx, ctx.geo, "IslandKerbNorth", -318, -260, Y, Y + 3, 146, 146.8, BASALT)
	box(ctx, ctx.geo, "IslandKerbNorthTrim", -318, -260, Y + 3, Y + 3.3, 145.9, 146.9, HAZARD_COS)
	box(ctx, ctx.geo, "IslandKerbSouth", -394, -260, Y, Y + 3, 207.2, 208, BASALT)
	box(ctx, ctx.geo, "IslandKerbSouthTrim", -394, -260, Y + 3, Y + 3.3, 207.1, 208.1, HAZARD_COS)

	-- ---- Ash Greenhouse: interior x -316..-264 (52) by z 154..204 (50), roof underside Y 28.
	local b = folder(ctx.enc, "Bellvine")
	b:SetAttribute("Variant", "volcanic")
	b:SetAttribute("DisplayName", "ASH GREENHOUSE")
	local top = 28
	box(ctx, ctx.geo, "GreenhouseRoof", -318, -262, top, top + 2, 152, 206, BASALT)
	box(ctx, ctx.geo, "GreenhouseWallNorth", -318, -262, Y, top, 152, 154, BASALT)
	box(ctx, ctx.geo, "GreenhouseWallSouth", -318, -262, Y, top, 204, 206, BASALT)
	wallZ(ctx, "GreenhouseWallEast", -264, -262, 154, 204, top, { { 173, 185, Y + 10 } })
	wallZ(ctx, "GreenhouseWallWest", -318, -316, 154, 204, top, { { 173, 185, Y + 10 } })
	sign(ctx, "GreenhouseSign", Vector3.new(-261.6, 19.5, 179), Vector3.xAxis, 12, 2.8, "ASH GREENHOUSE", C.Ember)
	sign(ctx, "GreenhouseSignWest", Vector3.new(-318.4, 19.5, 179), -Vector3.xAxis, 10, 2.6, "> GREENHOUSE", C.Ember)
	-- Cover only near the walls: the floor within 14 studs of the plant stays clear so a rescuer can reach
	-- either root knot from any side.
	for _, c in { { -308, 160 }, { -272, 160 }, { -308, 198 }, { -272, 198 } } do
		box(ctx, ctx.geo, "GreenhouseCover", c[1] - 3, c[1] + 3, Y, Y + 4.5, c[2] - 2, c[2] + 2, ROCK)
	end
	-- Ember veins in the walls and a scorched ring painted round the plant (sweep reach reminder).
	for _, z in { 160, 198 } do
		wallSeam(ctx, -263.6, z, Y, top - 2)
		wallSeam(ctx, -316.4, z, Y, top - 2)
	end
	for i = 0, 7 do
		local a0 = math.rad(i * 45 + 8)
		local a1 = math.rad(i * 45 + 37)
		seam(
			ctx,
			-290 + math.cos(a0) * 18,
			179 + math.sin(a0) * 18,
			-290 + math.cos(a1) * 18,
			179 + math.sin(a1) * 18,
			0.5
		)
	end
	local g1 = box(ctx, ctx.geo, "GreenhouseLamp", -291, -289, top - 0.6, top, 166, 168, EMBER_COS)
	light(ctx, g1, C.EmberLight, 36, 1.1)
	local g2 = box(ctx, ctx.geo, "GreenhouseLamp", -291, -289, top - 0.6, top, 190, 192, EMBER_COS)
	light(ctx, g2, C.EmberLight, 36, 1.1)

	marker(ctx, b, "BellvineRoot", Vector3.new(-290, Y, 179), Vector3.new(-262, Y, 179), Vector3.new(2, 0.2, 2))
	zone(ctx, b, "GreenhouseZone", -316, -264, Y, Y + 21.5, 154, 204)
	marker(ctx, b, "RescueWaypoint", Vector3.new(-256, Y + 3, 179), Vector3.new(-290, Y + 3, 179))
	keepOut(ctx, -316, -264, 154, 204, top - 1)

	-- ---- Cinder Terrace: open-air, x -394..-318, z 146..208. The orchid stands on a low plinth at the back
	-- (west); three amber burn lanes fan out from it (decor: the whole terrace is in range). There are no
	-- painted safe bands: CinderOrchidSystem aims its circles at players, so the only safe floor is the gap
	-- between the circles it paints each volley.
	local o = folder(ctx.enc, "CinderOrchid")
	o:SetAttribute("DisplayName", "CINDER TERRACE")
	box(ctx, ctx.geo, "TerraceBackWall", -396, -394, Y, 22, 146, 208, BASALT)
	box(ctx, ctx.geo, "OrchidPlinth", -392, -380, Y, Y + 2, 170, 188, ROCK)
	box(ctx, ctx.geo, "OrchidPlinthEdge", -380, -379.4, Y + 1.6, Y + 2.2, 170, 188, HAZARD_COS)
	local orchidAt = Vector3.new(-386, Y + 2, 179)
	-- Burn lanes (amber) toward the east, and the safe bands between them (teal). Painted on the floor.
	local lanes = { -22, 0, 22 } -- lane end offsets in Z at the far (east) edge
	for i, dz in lanes do
		local a = W(ctx, -379, Y + 0.05, 179)
		local bEnd = W(ctx, -322, Y + 0.05, 179 + dz)
		local len = (bEnd - a).Magnitude
		newPart(
			ctx,
			ctx.geo,
			"BurnLane" .. i,
			CFrame.lookAt((a + bEnd) / 2, bEnd),
			Vector3.new(5, 0.08, len),
			HAZARD_PAINT
		)
	end
	sign(ctx, "TerraceSign", Vector3.new(-330, Y + 6, 147.4), Vector3.zAxis, 12, 2.6, "CINDER TERRACE", C.Hazard)
	sign(
		ctx,
		"TerraceRings",
		Vector3.new(-393.6, Y + 9, 160),
		Vector3.xAxis,
		10,
		2.4,
		"STEP OUT OF THE RINGS",
		C.Hazard
	)
	local t1 = box(ctx, ctx.geo, "TerraceGlow", -389, -387, Y + 2, Y + 2.4, 178, 180, EMBER_COS)
	light(ctx, t1, C.EmberLight, 34, 1.2)

	marker(ctx, o, "OrchidRoot", orchidAt, Vector3.new(-330, Y + 2, 179), Vector3.new(2, 0.2, 2))
	zone(ctx, o, "LedgeZone", -394, -318, Y, Y + 20, 147, 207)
	keepOut(ctx, -394, -318, 147, 207, Y + 14)
end

-- Choir Hollow (Choir Moss) + Husk Hall (Cloister Husk): the pocket between RedHead, the north shelf face, the
-- resort seawall and the east ramp. Both are roofed; north and east walls rise to Y 38 so nobody steps onto the
-- roofs from the shelf (Y 30) or the ramp, and the south wall closes the resort terrace (Y 14) side.
local function buildEastPocket(ctx: Ctx)
	floorSlab(ctx, "HollowFloor", 260, 392, -206, -150)
	-- Outer walls. North and east tops at Y 38: 8 studs above the shelf (Y 30) and the top of the east ramp
	-- (Y 30), more than the 7.2-stud jump, so nobody climbs onto the roofs (a Y 36 top was mountable).
	box(ctx, ctx.geo, "PocketWallNorth", 260, 392, Y, 38, -206, -204, BASALT)
	box(ctx, ctx.geo, "PocketWallEast", 390, 392, Y, 38, -204, -150, BASALT)
	box(ctx, ctx.geo, "PocketWallSouth", 260, 390, Y, 28, -152, -150, BASALT)

	-- ---- Choir Hollow: interior x 262..316 (54) by z -204..-162 (42), roof underside Y 26.
	local m = folder(ctx.enc, "ChoirMoss")
	m:SetAttribute("DisplayName", "CHOIR HOLLOW")
	local mTop = 26
	box(ctx, ctx.geo, "HollowRoof", 260, 318, mTop, mTop + 2, -204, -160, BASALT)
	box(ctx, ctx.geo, "HollowWallSouth", 260, 318, Y, mTop, -162, -160, BASALT)
	box(ctx, ctx.geo, "HollowWallEast", 316, 318, Y, mTop, -204, -162, BASALT)
	-- West wall with two exits onto RedHead: Exit1 (z -196..-186) and Exit2 (z -176..-166).
	wallZ(ctx, "HollowWallWest", 260, 262, -204, -162, mTop, { { -196, -186, Y + 9 }, { -176, -166, Y + 9 } })
	sign(ctx, "HollowSign", Vector3.new(259.6, 18.6, -181), -Vector3.xAxis, 12, 2.6, "CHOIR HOLLOW", C.Moss)
	-- Stalks: shoot them to silence the choir. Bright, tall, the same everywhere.
	local stalks = folder(m, "Stalks")
	for i, s in { { 282, -196 }, { 300, -170 }, { 304, -194 } } do
		local stalk =
			newPart(ctx, stalks, "Stalk" .. i, CFrame.new(W(ctx, s[1], Y + 4, s[2])), Vector3.new(1.4, 8, 1.4), {
				color = C.Moss,
				material = Enum.Material.Neon,
				collide = false,
				query = true,
				touch = false,
				shadow = false,
			})
		stalk:SetAttribute("StalkId", i)
		box(ctx, ctx.geo, "StalkBase", s[1] - 1.4, s[1] + 1.4, Y, Y + 0.8, s[2] - 1.4, s[2] + 1.4, ROCK)
		light(ctx, stalk, C.Moss, 14, 0.9)
	end
	for _, c in { { 276, -172 }, { 290, -184 } } do
		box(ctx, ctx.geo, "HollowCover", c[1] - 3, c[1] + 3, Y, Y + 4.5, c[2] - 2, c[2] + 2, ROCK)
	end
	wallSeam(ctx, 316.4 - 0.8, -183, Y, mTop - 2)
	marker(ctx, m, "MossRoot", Vector3.new(310, Y, -183), Vector3.new(270, Y, -183), Vector3.new(2, 0.2, 2))
	zone(ctx, m, "ChamberZone", 262, 316, Y, mTop, -204, -162)
	-- LookVector points out of the hollow; Size.X spans the doorway (world Z).
	marker(ctx, m, "Exit1", Vector3.new(261, Y + 3, -191), Vector3.new(250, Y + 3, -191), Vector3.new(10, 6, 2))
	marker(ctx, m, "Exit2", Vector3.new(261, Y + 3, -171), Vector3.new(250, Y + 3, -171), Vector3.new(10, 6, 2))
	keepOut(ctx, 262, 316, -204, -162, mTop - 1)

	-- ---- Husk Passage: 8-wide roofed corridor from RedHead (x 260) along the south wall to the hall.
	box(ctx, ctx.geo, "PassageRoof", 260, 320, mTop, mTop + 2, -160, -150, BASALT)
	box(ctx, ctx.geo, "PassageLintel", 260, 262, Y + 9, mTop, -160, -152, BASALT)
	doorFrame(ctx, "z", 261, -160, -152, Y + 9, 2)
	sign(ctx, "PassageSign", Vector3.new(259.6, 18.6, -156), -Vector3.xAxis, 8, 2.4, "HUSK HALL >", C.Hazard)
	local p1 = box(ctx, ctx.geo, "PassageLamp", 289, 291, mTop - 0.6, mTop, -157, -155, EMBER_COS)
	light(ctx, p1, C.EmberLight, 22, 0.9)

	-- ---- Husk Hall: interior x 320..390 (70) by z -204..-152 (52), roof underside Y 24 (lower than the walls).
	local h = folder(ctx.enc, "CloisterHusk")
	h:SetAttribute("DisplayName", "HUSK HALL")
	local hTop = 24
	box(ctx, ctx.geo, "HallRoof", 318, 390, hTop, hTop + 2, -204, -152, BASALT)
	-- West wall: solid except the passage mouth (z -160..-152).
	wallZ(ctx, "HallWallWest", 318, 320, -204, -152, hTop, { { -160, -152, Y + 9 } })
	-- Slam line: a straight amber strip from the husk to the west wall; dodge lane: teal, right beside it.
	local slamC = W(ctx, 353, Y + 0.05, -180)
	local slamCf = CFrame.lookAt(slamC, slamC - Vector3.xAxis)
	newPart(ctx, ctx.geo, "SlamPaint", slamCf, Vector3.new(6, 0.08, 56), HAZARD_PAINT)
	local dodgeC = W(ctx, 353, Y + 0.05, -169)
	local dodgeCf = CFrame.lookAt(dodgeC, dodgeC - Vector3.xAxis)
	newPart(ctx, ctx.geo, "DodgePaint", dodgeCf, Vector3.new(6, 0.08, 56), SAFE_PAINT)
	for i = 0, 5 do
		-- teal chevrons pointing along the dodge lane
		local cx = 330 + i * 9
		newPart(
			ctx,
			ctx.geo,
			"DodgeChevron",
			CFrame.new(W(ctx, cx, Y + 0.1, -169)) * CFrame.Angles(0, math.rad(45), 0),
			Vector3.new(2.6, 0.06, 0.6),
			SAFE_COS
		)
	end
	sign(ctx, "HallSignSlam", Vector3.new(389.6, 15, -180), -Vector3.xAxis, 10, 2.4, "SLAM LINE", C.Hazard)
	sign(ctx, "HallSignDodge", Vector3.new(389.6, 15, -167), -Vector3.xAxis, 10, 2.4, "DODGE HERE", C.Safe)
	for _, c in { { 334, -196 }, { 364, -196 } } do
		box(ctx, ctx.geo, "HallCover", c[1] - 4, c[1] + 4, Y, Y + 4.5, c[2] - 2, c[2] + 2, ROCK)
	end
	for _, x in { 340, 370 } do
		wallSeam(ctx, x, -203.6, Y, hTop - 2)
	end
	local h1 = box(ctx, ctx.geo, "HallLamp", 339, 341, hTop - 0.6, hTop, -179, -177, EMBER_COS)
	light(ctx, h1, C.EmberLight, 34, 1.1)
	local h2 = box(ctx, ctx.geo, "HallLamp", 369, 371, hTop - 0.6, hTop, -179, -177, EMBER_COS)
	light(ctx, h2, C.EmberLight, 34, 1.1)

	marker(ctx, h, "HuskSpawn", Vector3.new(382, Y, -180), Vector3.new(330, Y, -180), Vector3.new(4, 0.2, 4))
	zone(ctx, h, "RoomZone", 320, 390, Y, hTop, -204, -152)
	local dodge = newPart(ctx, h, "DodgeLane", dodgeCf + Vector3.new(0, 0.05, 0), Vector3.new(6, 0.2, 56), MARKER)
	dodge:SetAttribute("Side", "south")
	local slam = newPart(ctx, h, "SlamLine", slamCf + Vector3.new(0, 0.05, 0), Vector3.new(6, 0.2, 56), MARKER)
	slam:SetAttribute("Length", 56)
	keepOut(ctx, 320, 390, -204, -152, hTop - 1)
end

-- ------------------------------------------------------------------------------------------------ public API

-- Layout -> world offset for `arena`: BoundsMarker centre minus its layout centre; ORIGIN when it is missing.
function AshwaterEncounters.offsetFor(arena: Instance): Vector3
	local bounds = arena:FindFirstChild("BoundsMarker", true)
	if bounds and bounds:IsA("BasePart") then
		return bounds.Position - BOUNDS_LAYOUT_CENTRE
	end
	return ORIGIN
end

-- True when `arena` needs a (re)build: no Encounters folder, or one we generated at an older version.
-- A hand-made Encounters folder (no EncountersVersion attribute) is left alone.
function AshwaterEncounters.needsBuild(arena: Instance): boolean
	local enc = arena:FindFirstChild("Encounters")
	if enc == nil then
		return true
	end
	local v = enc:GetAttribute("EncountersVersion")
	return typeof(v) == "number" and v < AshwaterEncounters.VERSION
end

-- Builds the chambers and anchors into `arena` (the Ashwater Model). Replaces an earlier generated build.
-- Returns the Encounters folder.
function AshwaterEncounters.build(arena: Instance, opts: BuildOptions?): Folder
	local o: BuildOptions = opts or {}
	local existing = arena:FindFirstChild("Encounters")
	if existing and existing:IsA("Folder") and not o.force and not AshwaterEncounters.needsBuild(arena) then
		return existing
	end
	if existing and existing:GetAttribute("EncountersVersion") ~= nil then
		existing:Destroy()
	elseif existing then
		-- hand-made anchors: keep them, only rebuild when forced (then they are replaced)
		if not o.force then
			return existing :: Folder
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
	local ctx: Ctx = {
		offset = o.origin or AshwaterEncounters.offsetFor(arena),
		geo = geo,
		enc = enc,
		parts = 0,
		lights = 0,
	}
	buildRoost(ctx)
	buildWestIsland(ctx)
	buildEastPocket(ctx)

	for _, f in { geo, enc } do
		f:SetAttribute("EncountersVersion", AshwaterEncounters.VERSION)
		f:SetAttribute("GeneratedBy", "AshwaterEncounters")
	end
	geo:SetAttribute("PartCount", ctx.parts)
	geo:SetAttribute("LightCount", ctx.lights)
	geo.Parent = arena
	enc.Parent = arena
	return enc
end

-- Build when needed (called by ArenaSystem.init). Returns true when it built something.
function AshwaterEncounters.ensure(arena: Instance): boolean
	if not AshwaterEncounters.needsBuild(arena) then
		return false
	end
	AshwaterEncounters.build(arena)
	return true
end

-- Where each chamber's anchor sits (world), for dev teleports and the docs.
local TP_ANCHOR: { [string]: { string } } = {
	dragon = { "RoofGnawer", "RestSpot" },
	roost = { "RoofGnawer", "RestSpot" },
	bellvine = { "Bellvine", "RescueWaypoint" },
	orchid = { "CinderOrchid", "LedgeZone" },
	moss = { "ChoirMoss", "Exit1" },
	husk = { "CloisterHusk", "DodgeLane" },
}

local function findArena(): Instance?
	local storage = game:GetService("ServerStorage"):FindFirstChild("CrosswireArenas")
	local inWorld = workspace:FindFirstChild("Ashwater")
	if inWorld then
		return inWorld
	end
	return if storage then storage:FindFirstChild("Ashwater") else nil
end

-- Studio dev command: /cwashenc [list | tp <dragon|bellvine|orchid|moss|husk> | rebuild]
-- `args` as DevCommands passes them: args[1] is the command name, args[2] the subcommand.
function AshwaterEncounters.dev(player: Player?, args: { string }): string
	local arena = findArena()
	if arena == nil then
		return "no Ashwater arena in this place"
	end
	local sub = string.lower(args[2] or "list")
	if sub == "rebuild" then
		-- The running encounter systems hold the current anchor parts; swapping them under a live arena would
		-- leave the orchid / moss / husk / Bellvine / dragon pointing at destroyed parts.
		if arena:IsDescendantOf(workspace) then
			return "Ashwater is the active arena: /cwmap another arena first, then /cwashenc rebuild"
		end
		local enc = AshwaterEncounters.build(arena, { force = true })
		local geo = arena:FindFirstChild("EncounterChambers")
		return string.format(
			"rebuilt v%d: %d anchor folders, %s parts, %s lights (systems pick it up on the next arena start)",
			AshwaterEncounters.VERSION,
			#enc:GetChildren(),
			tostring(geo and geo:GetAttribute("PartCount")),
			tostring(geo and geo:GetAttribute("LightCount"))
		)
	end
	local enc = arena:FindFirstChild("Encounters")
	if enc == nil then
		return "Ashwater has no Encounters folder (try /cwashenc rebuild)"
	end
	if sub == "tp" then
		if not arena:IsDescendantOf(workspace) then
			return "Ashwater is not the active arena (/cwmap Ashwater first)"
		end
		local spec = TP_ANCHOR[string.lower(args[3] or "")]
		if spec == nil then
			return "usage: /cwashenc tp <dragon|bellvine|orchid|moss|husk>"
		end
		local f = enc:FindFirstChild(spec[1])
		local target = if f then f:FindFirstChild(spec[2]) else nil
		if target and target:IsA("Folder") then
			target = target:FindFirstChildWhichIsA("BasePart")
		end
		local character = if player then player.Character else nil
		if target == nil or not target:IsA("BasePart") or character == nil then
			return "anchor or character missing"
		end
		-- Zones (tall boxes): land on their floor instead of in mid-air at the box centre.
		local at = target.Position
		if target.Size.Y > 6 then
			at -= Vector3.new(0, target.Size.Y / 2, 0)
		end
		character:SetAttribute("CrosswireDevMove", os.clock())
		character:PivotTo(CFrame.new(at + Vector3.new(0, 4, 0)))
		return "teleported to " .. spec[1] .. "." .. spec[2]
	end
	local lines =
		{ string.format("Ashwater encounters v%s", tostring(enc:GetAttribute("EncountersVersion") or "hand-made")) }
	for _, f in enc:GetChildren() do
		local names = {}
		for _, c in f:GetChildren() do
			table.insert(names, c.Name)
		end
		table.sort(names)
		table.insert(
			lines,
			string.format("%s [%s]: %s", f.Name, tostring(f:GetAttribute("Variant") or "-"), table.concat(names, ", "))
		)
	end
	return table.concat(lines, "\n")
end

return AshwaterEncounters
