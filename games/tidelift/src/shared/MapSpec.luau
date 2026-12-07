--!strict
-- MapSpec: data-only description of the Tenderlight Docks graybox (Milestone 1).
-- MapBuilder turns this into parts. Coordinates are world studs; floors are given as TOP surface Y.
-- This file is the single source of truth for the map. Change geometry here, never in Studio.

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

-- A free-standing block (columns, beams, props). Given by centre.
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
	id: string, -- "TrainingPad" | "FerryPad"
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

export type FutureZone = {
	name: string,
	center: Vector3, -- top surface centre
	sizeX: number,
	sizeZ: number,
	note: string,
}

local MapSpec = {}

MapSpec.LayoutVersion = 1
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
		name = "HighCatwalk",
		topCenter = Vector3.new(38, 12, 0),
		sizeX = 12,
		sizeZ = 8,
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
} :: { RampSpec }

local RAIL_H = 3.2

MapSpec.Rails = {
	-- Safe dock (X -32..32, Z -16..16, Y 12). Openings: ramp X -19..-5 on north, catwalk Z -4..4 on east.
	{ from = Vector3.new(-32, 12, -16), to = Vector3.new(32, 12, -16), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-32, 12, -16), to = Vector3.new(-32, 12, 16), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-32, 12, 16), to = Vector3.new(-19, 12, 16), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-5, 12, 16), to = Vector3.new(32, 12, 16), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(32, 12, -16), to = Vector3.new(32, 12, -4), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(32, 12, 4), to = Vector3.new(32, 12, 16), height = RAIL_H, color = "SurfaceLight" },
	-- Ramp sides (sloped)
	{ from = Vector3.new(-19, 12, 16), to = Vector3.new(-19, 6, 33), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-5, 12, 16), to = Vector3.new(-5, 6, 33), height = RAIL_H, color = "SurfaceLight" },
	-- Training platform (X -20..20, Z 33..63, Y 6). Opening for the ramp on the south edge.
	{ from = Vector3.new(-5, 6, 33), to = Vector3.new(20, 6, 33), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-20, 6, 33), to = Vector3.new(-20, 6, 63), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(-20, 6, 63), to = Vector3.new(20, 6, 63), height = RAIL_H, color = "SurfaceLight" },
	{ from = Vector3.new(20, 6, 33), to = Vector3.new(20, 6, 63), height = RAIL_H, color = "SurfaceLight" },
	-- High catwalk (blue rails mark the high route)
	{ from = Vector3.new(32, 12, -4), to = Vector3.new(44, 12, -4), height = RAIL_H, color = "Accent" },
	{ from = Vector3.new(32, 12, 4), to = Vector3.new(44, 12, 4), height = RAIL_H, color = "Accent" },
	-- Ferry deck (X 44..84, Z -14..14, Y 12). Opening for the catwalk on the west edge.
	{ from = Vector3.new(44, 12, -14), to = Vector3.new(44, 12, -4), height = RAIL_H, color = "FerryTrim" },
	{ from = Vector3.new(44, 12, 4), to = Vector3.new(44, 12, 14), height = RAIL_H, color = "FerryTrim" },
	{ from = Vector3.new(44, 12, 14), to = Vector3.new(84, 12, 14), height = RAIL_H, color = "FerryTrim" },
	{ from = Vector3.new(44, 12, -14), to = Vector3.new(84, 12, -14), height = RAIL_H, color = "FerryTrim" },
	{ from = Vector3.new(84, 12, -14), to = Vector3.new(84, 12, 14), height = RAIL_H, color = "FerryTrim" },
} :: { RailSpec }

MapSpec.Discs = {
	{ name = "PickupRing", center = Vector3.new(0, 6, 48), diameter = 10, color = "CraneYellow" },
	{ name = "FerryLandingPad", center = Vector3.new(64, 12, 0), diameter = 12, color = "CraneYellow" },
} :: { DiscSpec }

-- Crane gantry: static frame only. Rails run along X outside the walkable areas; columns stand in water.
local RAIL_Y = 34
MapSpec.CraneFrame = {
	{
		name = "ColumnSW",
		center = Vector3.new(-30, 13, -20),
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
		center = Vector3.new(-30, 13, 68),
		size = Vector3.new(3, 42, 3),
		color = "CraneYellow",
		material = Enum.Material.Metal,
		collide = true,
	},
	{
		name = "ColumnNE",
		center = Vector3.new(82, 13, 68),
		size = Vector3.new(3, 42, 3),
		color = "CraneYellow",
		material = Enum.Material.Metal,
		collide = true,
	},
	{
		name = "RailSouth",
		center = Vector3.new(26, RAIL_Y + 1, -20),
		size = Vector3.new(115, 2, 2.5),
		color = "CraneYellow",
		material = Enum.Material.Metal,
		collide = false,
	},
	{
		name = "RailNorth",
		center = Vector3.new(26, RAIL_Y + 1, 68),
		size = Vector3.new(115, 2, 2.5),
		color = "CraneYellow",
		material = Enum.Material.Metal,
		collide = false,
	},
} :: { BlockSpec }

-- Moving crane parts. The server builds them at the home pose; clients hide these and draw local copies
-- driven by the replicated motion plan. All are anchored and non-colliding.
MapSpec.CraneRig = {
	railY = RAIL_Y, -- bridge rides at this height
	bridgeSpanZ = { -20, 68 }, -- bridge runs between the two rails
	bridgeSize = Vector3.new(3, 2.5, 90), -- X width, Y height, Z length
	trolleySize = Vector3.new(5, 2, 5),
	hookSize = Vector3.new(3, 1.2, 3), -- hook's bottom face is the logical hook point
	cableThickness = 0.35,
	hookHome = Vector3.new(0, 25, 24), -- logical hook point at rest (bottom centre of hook)
}

MapSpec.Targets = {
	{ id = "TrainingPad", kind = "Pickup", label = "Training pad", socket = Vector3.new(0, 6, 48) },
	{ id = "FerryPad", kind = "Drop", label = "Ferry pad", socket = Vector3.new(64, 12, 0) },
} :: { TargetSpec }

-- The rescue pod: about 5 wide x 5 deep x 4 high, pivot at bottom centre, CarrySocket at top centre.
MapSpec.Pod = {
	id = "Pod1",
	startTarget = "TrainingPad",
	size = Vector3.new(5, 4, 5),
	faceDirection = Vector3.new(0, 0, -1), -- the bot face looks toward the dock and spawn
}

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
		id = "PingFerryPad",
		position = Vector3.new(56, 13.5, 10),
		actionText = "Mark landing",
		objectText = "Spotter post",
		holdSeconds = 0,
		maxDistance = 10,
		visibleBlock = Vector3.new(1, 3, 1),
	},
} :: { PromptSpec }

-- Maps a ping prompt id to the crane target it marks.
MapSpec.PingPromptTargets = {
	PingTrainingPad = "TrainingPad",
	PingFerryPad = "FerryPad",
} :: { [string]: string }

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
		name = "FerrySign",
		base = Vector3.new(80, 12, 0),
		width = 12,
		height = 5,
		facing = Vector3.new(-1, 0, 0),
		text = "FERRY",
		color = "FerryTrim",
		textColor = "Text",
	},
} :: { SignSpec }

MapSpec.Gauges = {
	-- Top at Y 20: the carried pod (Y 21 to 25) passes 2.4 studs from this gauge on the pad-to-ferry line.
	{ name = "TideGauge", base = Vector3.new(36, -8, 24), height = 28, stripe = 2 },
} :: { GaugeSpec }

-- Milestone 2 zones, recorded so later work keeps the same layout. Not built in Milestone 1.
MapSpec.Future = {
	{
		name = "Warehouse",
		center = Vector3.new(-58, 8, 76),
		sizeX = 56,
		sizeZ = 46,
		note = "Shortcut; gate opens from both sides",
	},
	{
		name = "OuterPier",
		center = Vector3.new(60, 4, 96),
		sizeX = 28,
		sizeZ = 54,
		note = "Optional pod, first to flood, elevated escape ramp",
	},
	{
		name = "HighLoop",
		center = Vector3.new(0, 14, 0),
		sizeX = 12,
		sizeZ = 12,
		note = "12+ wide always-open loop around the outer edge at Y=14",
	},
} :: { FutureZone }

return MapSpec
