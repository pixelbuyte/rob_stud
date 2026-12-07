--!strict
-- MapSpec: data-only description of the Tenderlight Docks graybox (Milestone 2, full map).
-- MapBuilder turns this into parts. Coordinates are world studs; floors are given as TOP surface Y.
-- This file is the single source of truth for the map. Change geometry here, never in Studio.
-- Floors: dock 12, ferry 12, training 6, warehouse 8, pier and causeway 4, sunken bay 2.5,
-- high loop 14 (loop arms, loft, pier head). Base water 2; flood stages in GameConfig.Tide.

export type ColorKey =
	"Surface"
	| "SurfaceLight"
	| "Seabed"
	| "Water"
	| "Accent"
	| "CraneYellow"
	| "SignalBad"
	| "SignalGood"
	| "FerryHull"
	| "FerryTrim"
	| "PodShell"
	| "PodFace"
	| "BaseDark"
	| "Text"
	| "WarehouseWall"

-- A solid block given by its top surface centre, footprint and depth below the top.
export type SlabSpec = {
	name: string,
	topCenter: Vector3, -- centre of the walkable top surface
	sizeX: number,
	sizeZ: number,
	depth: number, -- how far the block extends below its top surface
	color: ColorKey,
	material: Enum.Material,
	collide: boolean,
	transparency: number?,
}

-- A sloped walkable slab from the top-centre of one edge to the top-centre of the other.
export type RampSpec = {
	name: string,
	from: Vector3,
	to: Vector3,
	width: number,
	thickness: number,
	color: ColorKey,
	material: Enum.Material,
}

-- A railing along a floor line (from/to are points ON the floor; the rail stands on them).
export type RailSpec = {
	from: Vector3,
	to: Vector3,
	height: number,
	color: ColorKey,
}

-- A flat disc marker lying on a floor (not collidable).
export type DiscSpec = {
	name: string,
	center: Vector3, -- point on the floor surface
	diameter: number,
	color: ColorKey,
}

-- A free-standing block (columns, beams, walls, props). Given by centre; axis-aligned.
export type BlockSpec = {
	name: string,
	center: Vector3,
	size: Vector3,
	color: ColorKey,
	material: Enum.Material,
	collide: boolean,
}

-- A text sign: a thin board standing on the floor, text on the face pointing along `facing`.
export type SignSpec = {
	name: string,
	base: Vector3, -- floor point under the sign's centre
	width: number,
	height: number,
	facing: Vector3, -- unit vector the text faces
	text: string,
	color: ColorKey, -- board colour
	textColor: ColorKey,
}

-- A prompt anchor: an invisible or small part carrying a ProximityPrompt.
export type PromptSpec = {
	id: string, -- stable id used by server code
	position: Vector3, -- centre of the anchor part
	actionText: string,
	objectText: string,
	holdSeconds: number,
	maxDistance: number,
	visibleBlock: Vector3?, -- size of a visible yellow block, or nil for an invisible anchor
	keyboardKey: Enum.KeyCode?, -- default E; set when a nearby prompt must not share E
	gamepadKey: Enum.KeyCode?, -- default ButtonX
}

-- A crane target: a socket on a floor where a pod rests (pickup) or lands (drop).
export type TargetSpec = {
	id: string, -- e.g. "TrainingPad", "WarehouseFloor", "FerryPad"
	kind: "Pickup" | "Drop",
	label: string, -- shown in the target preview, e.g. "Training pad"
	socket: Vector3, -- floor point where the pod's base centre rests
}

export type GaugeSpec = {
	name: string,
	base: Vector3, -- seabed point under the post
	height: number,
	stripe: number, -- stripe height in studs
}

-- One authored pod layout. Every layout places every id in MapSpec.PodIds on a Pickup target.
export type LayoutSpec = {
	id: string, -- "A" | "B"; replicated as Snapshot.layoutId
	label: string, -- shown on the HUD, e.g. "Pier run"
	starts: { [string]: string }, -- pod id -> pickup target id
}

-- A vertical sliding gate. The panel (visual, never collides) sinks `travel` studs into the sill when
-- open. A separate invisible collider of `colliderSize` stays at `closedCenter` and only changes
-- CanCollide when the gate reaches Closed (on) or Open (off). The gate may only close while no
-- character is inside the clearance box.
export type GateSpec = {
	id: string, -- stable id, replicated in GateSnapshot.id
	promptId: string, -- the PromptSpec that toggles it (its anchor sits in the doorway: both sides reach it)
	label: string,
	closedCenter: Vector3, -- centre of panel and collider when closed
	panelSize: Vector3, -- world-axis size of the visible panel
	colliderSize: Vector3, -- world-axis size of the invisible collider
	travel: number, -- studs the panel moves down from closed to open
	color: ColorKey,
	clearanceCenter: Vector3,
	clearanceSize: Vector3, -- no character part may be inside this box when the gate starts or ends closing
	floodOpenStage: number?, -- this tide stage's warning forces the gate open and holds it open for the run
}

local MapSpec = {}

MapSpec.LayoutVersion = 2
MapSpec.RuntimeFolderName = "TideliftRuntime"

-- Player spawn: on the safe dock, facing the training platform (+Z).
MapSpec.Spawn = {
	position = Vector3.new(-12, 12, -6), -- floor point
	facing = Vector3.new(0, 0, 1),
	size = Vector3.new(6, 1, 6),
}

MapSpec.Slabs = {
	{
		name = "SafeDock",
		topCenter = Vector3.new(0, 12, 0),
		sizeX = 64,
		sizeZ = 32,
		depth = 14,
		color = "Surface",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "TrainingPlatform",
		topCenter = Vector3.new(0, 6, 48),
		sizeX = 40,
		sizeZ = 30,
		depth = 8,
		color = "Surface",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		-- Widened from 8 to 12 in Milestone 2: it is part of the high route to the pier.
		name = "HighCatwalk",
		topCenter = Vector3.new(38, 12, 0),
		sizeX = 12,
		sizeZ = 12,
		depth = 1,
		color = "SurfaceLight",
		material = Enum.Material.Metal,
		collide = true,
	},
	{
		name = "FerryHull",
		topCenter = Vector3.new(64, 12, 0),
		sizeX = 40,
		sizeZ = 28,
		depth = 10,
		color = "FerryHull",
		material = Enum.Material.SmoothPlastic,
		collide = true,
	},
	-- High loop (Y 14, 12 wide, never floods): west arm dock -> warehouse loft, east arm ferry -> pier head.
	{
		name = "LoopWest", -- X -52..-40, Z 0..53
		topCenter = Vector3.new(-46, 14, 26.5),
		sizeX = 12,
		sizeZ = 53,
		depth = 22,
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "LoopEast", -- X 72..84, Z 22..69
		topCenter = Vector3.new(78, 14, 45.5),
		sizeX = 12,
		sizeZ = 47,
		depth = 22,
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "PierHead", -- X 46..72, Z 57..69; top of the pier escape ramp
		topCenter = Vector3.new(59, 14, 63),
		sizeX = 26,
		sizeZ = 12,
		depth = 22,
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "WarehouseLoft", -- X -64..-31.5, Z 54.5..66.5; raised loading platform inside the warehouse
		topCenter = Vector3.new(-47.75, 14, 60.5),
		sizeX = 32.5,
		sizeZ = 12,
		depth = 6,
		color = "SurfaceLight",
		material = Enum.Material.Metal,
		collide = true,
	},
	-- Outer pier and the low causeway from the training platform (Y 4, first to flood).
	{
		name = "PierDeck", -- X 46..74, Z 69..123
		topCenter = Vector3.new(60, 4, 96),
		sizeX = 28,
		sizeZ = 54,
		depth = 12,
		color = "Surface",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "CausewayA", -- X 28..40, Z 51..81
		topCenter = Vector3.new(34, 4, 66),
		sizeX = 12,
		sizeZ = 30,
		depth = 12,
		color = "Surface",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "CausewayB", -- X 40..46, Z 69..81; joins the pier deck's west edge
		topCenter = Vector3.new(43, 4, 75),
		sizeX = 6,
		sizeZ = 12,
		depth = 12,
		color = "Surface",
		material = Enum.Material.Concrete,
		collide = true,
	},
	-- Warehouse shortcut: apron outside the gate, then the warehouse floor (Y 8) and the sunken bay.
	{
		name = "GateApron", -- X -30..-8, Z 73..85
		topCenter = Vector3.new(-19, 8, 79),
		sizeX = 22,
		sizeZ = 12,
		depth = 16,
		color = "Surface",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "WarehouseFloorWest", -- X -84.5..-50, Z 54.5..97.5
		topCenter = Vector3.new(-67.25, 8, 76),
		sizeX = 34.5,
		sizeZ = 43,
		depth = 16,
		color = "Surface",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "WarehouseFloorMid", -- X -50..-38, Z 54.5..85.5
		topCenter = Vector3.new(-44, 8, 70),
		sizeX = 12,
		sizeZ = 31,
		depth = 16,
		color = "Surface",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "WarehouseFloorEast", -- X -38..-31.5, Z 54.5..97.5
		topCenter = Vector3.new(-34.75, 8, 76),
		sizeX = 6.5,
		sizeZ = 43,
		depth = 16,
		color = "Surface",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "WarehouseBay", -- X -50..-38, Z 85.5..97.5; sunken bay, floods at stage 1
		topCenter = Vector3.new(-44, 2.5, 91.5),
		sizeX = 12,
		sizeZ = 12,
		depth = 10.5,
		color = "Surface",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "Seabed",
		topCenter = Vector3.new(26, -8, 24),
		sizeX = 420,
		sizeZ = 420,
		depth = 2,
		color = "Seabed",
		material = Enum.Material.Slate,
		collide = true,
	},
	{
		-- Visible water. The server never moves it; each client poses it from Snapshot.tide.
		name = "Water",
		topCenter = Vector3.new(26, 2, 24),
		sizeX = 420,
		sizeZ = 420,
		depth = 1,
		color = "Water",
		material = Enum.Material.SmoothPlastic,
		collide = false,
		transparency = 0.35,
	},
} :: { SlabSpec }

MapSpec.Ramps = {
	{
		name = "DockRamp",
		from = Vector3.new(-12, 12, 16), -- dock north edge
		to = Vector3.new(-12, 6, 33), -- training south edge
		width = 14,
		thickness = 1,
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
	},
	{
		name = "LoopRampWest", -- dock west edge up to the west loop arm
		from = Vector3.new(-32, 12, 6),
		to = Vector3.new(-40, 14, 6),
		width = 12,
		thickness = 1,
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
	},
	{
		name = "FerryLoopRamp", -- ferry north edge up to the east loop arm
		from = Vector3.new(78, 12, 14),
		to = Vector3.new(78, 14, 22),
		width = 12,
		thickness = 1,
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
	},
	{
		name = "ShortcutRamp", -- training north edge up to the gate apron
		from = Vector3.new(-14, 6, 63),
		to = Vector3.new(-14, 8, 73),
		width = 12,
		thickness = 1,
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
	},
	{
		name = "CausewayRamp", -- training east edge down to the causeway
		from = Vector3.new(20, 6, 57),
		to = Vector3.new(28, 4, 57),
		width = 12,
		thickness = 1,
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
	},
	{
		name = "PierEscapeRamp", -- the pier deck's escape route up to the pier head
		from = Vector3.new(60, 4, 94),
		to = Vector3.new(60, 14, 69),
		width = 12,
		thickness = 1,
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
	},
	{
		name = "LoftRamp", -- warehouse loft down to the warehouse floor (exit when the floor floods)
		from = Vector3.new(-58, 14, 66.5),
		to = Vector3.new(-58, 8, 82.5),
		width = 12,
		thickness = 1,
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
	},
} :: { RampSpec }

local RAIL_H = 3.2

MapSpec.Rails = {
	-- Safe dock (X -32..32, Z -16..16, Y 12). Openings: ramp X -19..-5 on north, catwalk Z -6..6 on east,
	-- west loop ramp Z 0..12 on west.
	{ from = Vector3.new(-32, 12, -16), to = Vector3.new(32, 12, -16), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-32, 12, -16), to = Vector3.new(-32, 12, 0), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-32, 12, 12), to = Vector3.new(-32, 12, 16), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-32, 12, 16), to = Vector3.new(-19, 12, 16), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-5, 12, 16), to = Vector3.new(32, 12, 16), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(32, 12, -16), to = Vector3.new(32, 12, -6), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(32, 12, 6), to = Vector3.new(32, 12, 16), height = RAIL_H, color = "SurfaceLight" },
	-- Dock ramp sides (sloped)
	{ from = Vector3.new(-19, 12, 16), to = Vector3.new(-19, 6, 33), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-5, 12, 16), to = Vector3.new(-5, 6, 33), height = RAIL_H, color = "SurfaceLight" },
	-- Training platform (X -20..20, Z 33..63, Y 6). Openings: dock ramp (south), shortcut ramp X -20..-8
	-- (north), causeway ramp Z 51..63 (east).
	{ from = Vector3.new(-5, 6, 33), to = Vector3.new(20, 6, 33), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-20, 6, 33), to = Vector3.new(-20, 6, 63), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-8, 6, 63), to = Vector3.new(20, 6, 63), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(20, 6, 33), to = Vector3.new(20, 6, 51), height = RAIL_H, color = "SurfaceLight" },
	-- Shortcut ramp sides and gate apron (X -30..-8, Z 73..85, Y 8; west edge is the gate doorway)
	{ from = Vector3.new(-20, 6, 63), to = Vector3.new(-20, 8, 73), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-8, 6, 63), to = Vector3.new(-8, 8, 73), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-30, 8, 73), to = Vector3.new(-20, 8, 73), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-30, 8, 85), to = Vector3.new(-8, 8, 85), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-8, 8, 73), to = Vector3.new(-8, 8, 85), height = RAIL_H, color = "SurfaceLight" },
	-- Causeway ramp sides and causeway (X 28..46, Y 4)
	{ from = Vector3.new(20, 6, 51), to = Vector3.new(28, 4, 51), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(20, 6, 63), to = Vector3.new(28, 4, 63), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(28, 4, 51), to = Vector3.new(40, 4, 51), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(28, 4, 63), to = Vector3.new(28, 4, 81), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(40, 4, 51), to = Vector3.new(40, 4, 69), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(28, 4, 81), to = Vector3.new(46, 4, 81), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(40, 4, 69), to = Vector3.new(46, 4, 69), height = RAIL_H, color = "SurfaceLight" },
	-- Pier deck (X 46..74, Z 69..123, Y 4). South edge is the pier head wall; causeway joins at Z 69..81.
	{ from = Vector3.new(46, 4, 81), to = Vector3.new(46, 4, 123), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(46, 4, 123), to = Vector3.new(74, 4, 123), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(74, 4, 69), to = Vector3.new(74, 4, 123), height = RAIL_H, color = "SurfaceLight" },
	-- Pier escape ramp sides (sloped, blue: it leads to the high route)
	{ from = Vector3.new(54, 4, 94), to = Vector3.new(54, 14, 69), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(66, 4, 94), to = Vector3.new(66, 14, 69), height = RAIL_H, color = "Accent" },
	-- Pier head (X 46..72, Z 57..69, Y 14). East edge joins the east loop arm; ramp opening X 54..66.
	{ from = Vector3.new(46, 14, 57), to = Vector3.new(72, 14, 57), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(46, 14, 57), to = Vector3.new(46, 14, 69), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(46, 14, 69), to = Vector3.new(54, 14, 69), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(66, 14, 69), to = Vector3.new(72, 14, 69), height = RAIL_H, color = "Accent" },
	-- East loop arm (X 72..84, Z 22..69, Y 14) and its ramp from the ferry
	{ from = Vector3.new(72, 14, 22), to = Vector3.new(72, 14, 57), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(84, 14, 22), to = Vector3.new(84, 14, 69), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(72, 14, 69), to = Vector3.new(84, 14, 69), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(72, 12, 14), to = Vector3.new(72, 14, 22), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(84, 12, 14), to = Vector3.new(84, 14, 22), height = RAIL_H, color = "Accent" },
	-- High catwalk (blue rails mark the high route), widened to Z -6..6
	{ from = Vector3.new(32, 12, -6), to = Vector3.new(44, 12, -6), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(32, 12, 6), to = Vector3.new(44, 12, 6), height = RAIL_H, color = "Accent" },
	-- Ferry deck (X 44..84, Z -14..14, Y 12). Openings: catwalk Z -6..6 (west), loop ramp X 72..84 (north).
	{ from = Vector3.new(44, 12, -14), to = Vector3.new(44, 12, -6), height = RAIL_H, color = "FerryTrim" },
	{ from = Vector3.new(44, 12, 6), to = Vector3.new(44, 12, 14), height = RAIL_H, color = "FerryTrim" },
	{ from = Vector3.new(44, 12, 14), to = Vector3.new(72, 12, 14), height = RAIL_H, color = "FerryTrim" },
	{ from = Vector3.new(44, 12, -14), to = Vector3.new(84, 12, -14), height = RAIL_H, color = "FerryTrim" },
	{ from = Vector3.new(84, 12, -14), to = Vector3.new(84, 12, 14), height = RAIL_H, color = "FerryTrim" },
	-- West loop ramp sides and west loop arm (X -52..-40, Z 0..53, Y 14). North end runs into the loft.
	{ from = Vector3.new(-32, 12, 0), to = Vector3.new(-40, 14, 0), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(-32, 12, 12), to = Vector3.new(-40, 14, 12), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(-52, 14, 0), to = Vector3.new(-40, 14, 0), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(-52, 14, 0), to = Vector3.new(-52, 14, 53), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(-40, 14, 12), to = Vector3.new(-40, 14, 53), height = RAIL_H, color = "Accent" },
	-- Warehouse loft (X -64..-31.5, Z 54.5..66.5, Y 14). Loft ramp opening X -64..-52 on the north edge.
	{ from = Vector3.new(-64, 14, 54.5), to = Vector3.new(-64, 14, 66.5), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(-52, 14, 66.5), to = Vector3.new(-31.5, 14, 66.5), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(-64, 14, 66.5), to = Vector3.new(-64, 8, 82.5), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(-52, 14, 66.5), to = Vector3.new(-52, 8, 82.5), height = RAIL_H, color = "Accent" },
	-- Sunken bay edge on the warehouse floor (Y 8). Gaps over the bay step (south-west corner).
	{ from = Vector3.new(-47, 8, 85.5), to = Vector3.new(-38, 8, 85.5), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-50, 8, 88.5), to = Vector3.new(-50, 8, 97.5), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-38, 8, 85.5), to = Vector3.new(-38, 8, 97.5), height = RAIL_H, color = "SurfaceLight" },
} :: { RailSpec }

MapSpec.Discs = {
	-- Pickup rings (one per pickup target)
	{ name = "PickupRing", center = Vector3.new(0, 6, 48), diameter = 10, color = "CraneYellow" },
	{ name = "WarehouseFloorRing", center = Vector3.new(-72, 8, 76), diameter = 10, color = "CraneYellow" },
	{ name = "WarehouseBayRing", center = Vector3.new(-44, 2.5, 91.5), diameter = 8, color = "CraneYellow" },
	{ name = "PierHeadRing", center = Vector3.new(52, 14, 63), diameter = 10, color = "CraneYellow" },
	{ name = "PierEndRing", center = Vector3.new(60, 4, 112), diameter = 10, color = "CraneYellow" },
	-- Ferry landing pads (one per drop target, 9 studs apart along Z)
	{ name = "FerryLandingPad", center = Vector3.new(64, 12, 0), diameter = 8, color = "CraneYellow" },
	{ name = "FerryLandingPadLeft", center = Vector3.new(64, 12, 9), diameter = 8, color = "CraneYellow" },
	{ name = "FerryLandingPadRight", center = Vector3.new(64, 12, -9), diameter = 8, color = "CraneYellow" },
} :: { DiscSpec }

-- Structure blocks: warehouse walls (shell open to the sky so the crane can reach in), gate lintel and
-- sill, and the step out of the sunken bay. Walls stand on the seabed.
MapSpec.Blocks = {
	{
		name = "WallSouthWest", -- X -86..-52
		center = Vector3.new(-69, 5.5, 53.75),
		size = Vector3.new(34, 27, 1.5),
		color = "WarehouseWall",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "WallSouthLow", -- X -52..-40, top 14: the west loop arm walks across it into the loft
		center = Vector3.new(-46, 3, 53.75),
		size = Vector3.new(12, 22, 1.5),
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "WallSouthEast", -- X -40..-30
		center = Vector3.new(-35, 5.5, 53.75),
		size = Vector3.new(10, 27, 1.5),
		color = "WarehouseWall",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "WallNorth",
		center = Vector3.new(-58, 5.5, 98.25),
		size = Vector3.new(56, 27, 1.5),
		color = "WarehouseWall",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "WallWest",
		center = Vector3.new(-85.25, 5.5, 76),
		size = Vector3.new(1.5, 27, 43),
		color = "WarehouseWall",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "WallEastSouth", -- Z 54.5..73
		center = Vector3.new(-30.75, 5.5, 63.75),
		size = Vector3.new(1.5, 27, 18.5),
		color = "WarehouseWall",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "WallEastNorth", -- Z 85..97.5
		center = Vector3.new(-30.75, 5.5, 91.25),
		size = Vector3.new(1.5, 27, 12.5),
		color = "WarehouseWall",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "GateLintel", -- above the doorway (doorway Y 8..18, Z 73..85)
		center = Vector3.new(-30.75, 18.5, 79),
		size = Vector3.new(1.5, 1, 12),
		color = "WarehouseWall",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "GateSill", -- walkable threshold, top 8; the open gate panel sinks inside it
		center = Vector3.new(-30.75, 0, 79),
		size = Vector3.new(1.5, 16, 12),
		color = "Surface",
		material = Enum.Material.Concrete,
		collide = true,
	},
	{
		name = "BayStep", -- top 5.25: 2.75 up from the bay floor, 2.75 up to the warehouse floor
		center = Vector3.new(-48.5, -1.375, 87),
		size = Vector3.new(3, 13.25, 3),
		color = "SurfaceLight",
		material = Enum.Material.Concrete,
		collide = true,
	},
} :: { BlockSpec }

MapSpec.Gates = {
	{
		id = "WarehouseGate",
		promptId = "WarehouseGate",
		label = "Warehouse gate",
		closedCenter = Vector3.new(-30.75, 13, 79),
		panelSize = Vector3.new(1, 10, 12),
		colliderSize = Vector3.new(1.5, 10, 12),
		travel = 10.1, -- open panel top at Y 7.9, hidden inside the sill
		color = "CraneYellow",
		clearanceCenter = Vector3.new(-30.75, 13, 79),
		clearanceSize = Vector3.new(10, 10, 14),
		floodOpenStage = 3, -- stage 3 floods the apron and warehouse floor: the gate is the apron's exit
	},
} :: { GateSpec }

-- Crane gantry: static frame only. Rails run along X outside the walkable areas; columns stand in water.
-- Frame: columns at X -80 / 82 and Z -20 / 120. GameConfig.CraneFootprint stays inside it with trolley
-- and bridge clearance (checked by the scratchpad geometry script).
local RAIL_Y = 34
MapSpec.CraneFrame = {
	{
		name = "ColumnSW",
		center = Vector3.new(-80, 13, -20),
		size = Vector3.new(3, 42, 3),
		color = "CraneYellow",
		material = Enum.Material.Metal,
		collide = true,
	},
	{
		name = "ColumnSE",
		center = Vector3.new(82, 13, -20),
		size = Vector3.new(3, 42, 3),
		color = "CraneYellow",
		material = Enum.Material.Metal,
		collide = true,
	},
	{
		name = "ColumnNW",
		center = Vector3.new(-80, 13, 120),
		size = Vector3.new(3, 42, 3),
		color = "CraneYellow",
		material = Enum.Material.Metal,
		collide = true,
	},
	{
		name = "ColumnNE",
		center = Vector3.new(82, 13, 120),
		size = Vector3.new(3, 42, 3),
		color = "CraneYellow",
		material = Enum.Material.Metal,
		collide = true,
	},
	{
		name = "RailSouth",
		center = Vector3.new(1, RAIL_Y + 1, -20),
		size = Vector3.new(165, 2, 2.5),
		color = "CraneYellow",
		material = Enum.Material.Metal,
		collide = false,
	},
	{
		name = "RailNorth",
		center = Vector3.new(1, RAIL_Y + 1, 120),
		size = Vector3.new(165, 2, 2.5),
		color = "CraneYellow",
		material = Enum.Material.Metal,
		collide = false,
	},
} :: { BlockSpec }

-- Moving crane parts. The server builds them at the home pose; clients hide these and draw local copies
-- driven by the replicated motion plan. All are anchored and non-colliding.
MapSpec.CraneRig = {
	railY = RAIL_Y, -- bridge rides at this height
	bridgeSpanZ = { -20, 120 }, -- bridge runs between the two rails
	bridgeSize = Vector3.new(3, 2.5, 142), -- X width, Y height, Z length (span + 2)
	trolleySize = Vector3.new(5, 2, 5),
	hookSize = Vector3.new(3, 1.2, 3), -- hook's bottom face is the logical hook point
	cableThickness = 0.35,
	hookHome = Vector3.new(0, 25, 24), -- logical hook point at rest (bottom centre of hook)
}

-- Order matters: CraneService lists valid targets and InputController cycles them in this order.
-- Labels for the side ferry pads are as seen from the dock (looking +X, +Z is on the left).
MapSpec.Targets = {
	{ id = "TrainingPad", kind = "Pickup", label = "Training pad", socket = Vector3.new(0, 6, 48) },
	{ id = "WarehouseFloor", kind = "Pickup", label = "Warehouse floor", socket = Vector3.new(-72, 8, 76) },
	{ id = "WarehouseBay", kind = "Pickup", label = "Sunken bay", socket = Vector3.new(-44, 2.5, 91.5) },
	{ id = "PierHead", kind = "Pickup", label = "Pier head", socket = Vector3.new(52, 14, 63) },
	{ id = "PierEnd", kind = "Pickup", label = "Pier end", socket = Vector3.new(60, 4, 112) },
	{ id = "FerryPad", kind = "Drop", label = "Ferry pad", socket = Vector3.new(64, 12, 0) },
	{ id = "FerryPadLeft", kind = "Drop", label = "Ferry pad left", socket = Vector3.new(64, 12, 9) },
	{ id = "FerryPadRight", kind = "Drop", label = "Ferry pad right", socket = Vector3.new(64, 12, -9) },
} :: { TargetSpec }

-- The rescue pod shape, shared by every pod: about 5 wide x 5 deep x 4 high, pivot at bottom centre,
-- CarrySocket at top centre. MapBuilder builds one model per id in PodIds (named by id).
MapSpec.Pod = {
	size = Vector3.new(5, 4, 5),
	faceDirection = Vector3.new(0, 0, -1), -- the bot face looks toward the dock and spawn
}

MapSpec.PodIds = { "Pod1", "Pod2", "Pod3" }

-- Two authored layouts; RoundService alternates them run by run (A, B, A, ...). Pod1 always starts at
-- training. Each layout has exactly one pod that the tide can flood (latch point under water), so at
-- least two pods stay recoverable at every stage: A floods the pier end at stage 3, B floods the
-- sunken bay at stage 2.
MapSpec.Layouts = {
	{
		id = "A",
		label = "Pier run",
		starts = { Pod1 = "TrainingPad", Pod2 = "WarehouseFloor", Pod3 = "PierEnd" },
	},
	{
		id = "B",
		label = "Warehouse run",
		starts = { Pod1 = "TrainingPad", Pod2 = "PierHead", Pod3 = "WarehouseBay" },
	},
} :: { LayoutSpec }

MapSpec.Prompts = {
	{
		id = "Console",
		position = Vector3.new(-4, 13.5, 6),
		actionText = "Operate crane",
		objectText = "Crane console",
		holdSeconds = 0,
		maxDistance = 10,
		visibleBlock = Vector3.new(4, 3, 2),
	},
	{
		id = "ResetCrane",
		position = Vector3.new(-1, 12.75, 6),
		actionText = "Reset crane",
		objectText = "Stalled hook",
		holdSeconds = 1,
		maxDistance = 8,
		visibleBlock = Vector3.new(1.5, 1.5, 1.5),
		-- Not E: from the east side of the console the reset block is nearer, and both prompts are
		-- OnePerButton, so a shared key let Reset take the console's E (playtest row 3.12).
		keyboardKey = Enum.KeyCode.R,
		gamepadKey = Enum.KeyCode.ButtonY,
	},
	{
		id = "StartBoard",
		position = Vector3.new(-22, 15, -6),
		actionText = "Start rescue",
		objectText = "Rescue board",
		holdSeconds = 0,
		maxDistance = 12,
		visibleBlock = nil,
	},
	{
		id = "PingTrainingPad",
		position = Vector3.new(12, 7.5, 40),
		actionText = "Mark pickup",
		objectText = "Spotter post",
		holdSeconds = 0,
		maxDistance = 10,
		visibleBlock = Vector3.new(1, 3, 1),
	},
	{
		id = "PingWarehouse", -- on the loft, overlooking the warehouse floor and the sunken bay
		position = Vector3.new(-46, 15.5, 65.5),
		actionText = "Mark pickup",
		objectText = "Spotter post",
		holdSeconds = 0,
		maxDistance = 10,
		visibleBlock = Vector3.new(1, 3, 1),
	},
	{
		id = "PingPierHead",
		position = Vector3.new(68, 15.5, 62),
		actionText = "Mark pickup",
		objectText = "Spotter post",
		holdSeconds = 0,
		maxDistance = 10,
		visibleBlock = Vector3.new(1, 3, 1),
	},
	{
		id = "PingPierEnd", -- on the low pier deck: exposed, floods at stage 1
		position = Vector3.new(68, 5.5, 104),
		actionText = "Mark pickup",
		objectText = "Spotter post",
		holdSeconds = 0,
		maxDistance = 10,
		visibleBlock = Vector3.new(1, 3, 1),
	},
	{
		id = "PingFerryPad",
		position = Vector3.new(56, 13.5, 10),
		actionText = "Mark landing",
		objectText = "Spotter post",
		holdSeconds = 0,
		maxDistance = 10,
		visibleBlock = Vector3.new(1, 3, 1),
	},
	{
		-- Anchor in the middle of the doorway: one prompt reaches both sides. The server swaps the action
		-- text between "Open gate" and "Close gate".
		id = "WarehouseGate",
		position = Vector3.new(-30.75, 10.5, 79),
		actionText = "Open gate",
		objectText = "Warehouse gate",
		holdSeconds = 0,
		maxDistance = 8,
		visibleBlock = nil,
	},
	{
		-- Enabled by the server only while Running with at least GameConfig.PodsToWin pods delivered.
		id = "FerryLever",
		position = Vector3.new(48, 13.5, -9.5),
		actionText = "Finish run",
		objectText = "Ferry lever",
		holdSeconds = 1,
		maxDistance = 10,
		visibleBlock = Vector3.new(1, 3, 1),
	},
} :: { PromptSpec }

-- Maps a ping prompt id to the crane targets it can mark, in priority order. PingService marks the first
-- candidate that is valid right now (a pickup holding a hookable pod of this run, or an empty drop pad).
-- A post whose candidates include no pickup of the current layout and no drop target is hidden.
MapSpec.PingPromptTargets = {
	PingTrainingPad = { "TrainingPad" },
	PingWarehouse = { "WarehouseFloor", "WarehouseBay" },
	PingPierHead = { "PierHead" },
	PingPierEnd = { "PierEnd" },
	PingFerryPad = { "FerryPad", "FerryPadLeft", "FerryPadRight" },
} :: { [string]: { string } }

MapSpec.Signs = {
	{
		name = "RescueBoard",
		base = Vector3.new(-22, 12, -6),
		width = 10,
		height = 6,
		facing = Vector3.new(1, 0, 0),
		text = "TIDELIFT",
		color = "BaseDark",
		textColor = "Text",
	},
	{
		name = "TrainingNumber",
		base = Vector3.new(0, 6, 62),
		width = 8,
		height = 8,
		facing = Vector3.new(0, 0, -1),
		text = "1",
		color = "BaseDark",
		textColor = "CraneYellow",
	},
	{
		name = "WarehouseNumber", -- on the gate apron, facing the dock
		base = Vector3.new(-24, 8, 84),
		width = 6,
		height = 8,
		facing = Vector3.new(0, 0, -1),
		text = "2",
		color = "BaseDark",
		textColor = "CraneYellow",
	},
	{
		name = "PierNumber", -- on the pier head, facing the dock; top Y 20 stays under the carried pod (21)
		base = Vector3.new(60, 14, 58),
		width = 6,
		height = 5,
		facing = Vector3.new(0, 0, -1),
		text = "3",
		color = "BaseDark",
		textColor = "CraneYellow",
	},
	{
		name = "FerrySign",
		base = Vector3.new(80, 12, 0),
		width = 12,
		height = 5,
		facing = Vector3.new(-1, 0, 0),
		text = "FERRY",
		color = "FerryTrim",
		textColor = "Text",
	},
	{
		name = "LeverSign", -- next to the ferry lever, facing the catwalk
		base = Vector3.new(46.5, 12, -11.5),
		width = 3.5,
		height = 2.5,
		facing = Vector3.new(-1, 0, 0),
		text = "FINISH",
		color = "BaseDark",
		textColor = "Text",
	},
} :: { SignSpec }

MapSpec.Gauges = {
	-- Top at Y 20: the carried pod (Y 21 to 25) passes 2.4 studs from this gauge on the pad-to-ferry line.
	{ name = "TideGauge", base = Vector3.new(36, -8, 24), height = 28, stripe = 2 },
} :: { GaugeSpec }

return MapSpec
