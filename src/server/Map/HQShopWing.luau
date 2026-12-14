--!strict
-- BLACKLINE HQ shop wing: a walk-in UGC boutique built from Studio parts on the east side of the HQ
-- lobby (Workspace.BlacklineHQ.ShopWing). Exposed red brick, a warm wood floor, a checkered checkout
-- zone, neon signs (UGC SHOP, NEW DROPS, CHECKOUT, DESIGN STUDIO), clothing racks and wall shelves, a
-- lit sneaker wall, glass display cases, mannequins on rim-lit podiums, a black ceiling truss with
-- spotlights, big windows, a lounge corner and a design-studio corner.
--
-- HQBuilder calls HQShopWing.ensure(hq, { center, room }) from both its build and ensure paths, so a
-- fresh HQ and a copy baked into the place both get the wing. It is skipped when ShopWing already
-- exists; { replace = true } rebuilds it. Never yields (the R15 mannequins are swapped in on a thread).
--
-- Dev builder (Studio command bar; bakes the wing into the place's HQ, rebuilding it if present):
--   require(game.ServerScriptService.CrosswireServer.Map.HQShopWing).build(workspace.BlacklineHQ, { replace = true })
--
-- Layout (top view, offsets from HQBuilder.CENTER; lobby X < 48, wing interior X 50..114, Z -40..+40):
--
--   Z=+40  ┌ hangers  shelves ┬ UGC SHOP  mirrors ┬── NEW DROPS sneaker wall ──┬ trophies ┐
--          │   rack 1         │      rack 2        │            truss A ║       │          │
--   Z=+28  ╵                                                            ║   lounge      big │
--  lobby    OPENING     podium 2      podium 4                          ║   (sofas,  window │
--  (main    Z -6..+28  ═══════════ truss B (spotlights) ════════════════╣    rug)   Z -14..│
--  room)    34 x 21    podium 1      podium 3                           ║              +34 │
--   Z=-6   ╷              podium 5                                      ║                  │
--          │        case 1         case 2          ┌── DESIGN STUDIO ───┴───────────────── │
--          │ window  ░░ checker ░░  CHECKOUT ░░    │ desks, monitors, chairs, pinboard,    │
--   Z=-40  └─────────────────── counter ───────────┴─ dress form, wall screen ────────────┘
--             X=50                 X=80             X=92                                X=114
--
-- Opening: the lobby's east wall (Shell.WallEast) is replaced by WallEastSouth / WallEastNorth /
--   WallEastHeader around a 34 x 21 stud opening at Z -6..+28. The two east pillars at Z 0 and 16 (and
--   their bands) and the five decorative side-wall lockers in that span are removed. Spawns, cameras,
--   the command table, lighting and the HQ props are untouched.
-- Prompts: ProximityPrompt "DesignShopPrompt" (attribute HQAction = "DesignShop", ActionText "Design
--   Shop", ObjectText "UGC Shop") under ShopWing.Checkout.Counter and ShopWing.Podiums.Podium_1 /
--   Podium_3 (.Base), each in an Attachment "PromptDesignShop". The client opens the shop; the server's
--   SessionSystem ignores this action (it is not in its PROMPT_ACTIONS).
-- Mannequins: ShopWing.Mannequins.Mannequin_1..5 with attributes Mannequin = true, MannequinSlot = n and
--   MannequinStand (CFrame: podium top centre, facing the opening). Built first as plain part figures
--   (MannequinFallback = true), then replaced on a thread by anchored R15 rigs from
--   Players:CreateHumanoidModelFromDescription (default description, mannequin-white body colours,
--   no accessories). The podium Models carry the same MannequinSlot / MannequinStand attributes.
-- ShopWingCamera: invisible Part in ShopWing whose CFrame is a wide shot of the wing.
-- Collision: walls, glass, counters, cabinets, sofas, desks and podiums collide; small dressing has
--   CanCollide / CanQuery off, with invisible "Blocker" boxes where players would walk into it.

local Players = game:GetService("Players")

local HQShopWing = {}

HQShopWing.NAME = "ShopWing"
HQShopWing.ACTION = "DesignShop"
HQShopWing.CAMERA = "ShopWingCamera"

export type RoomSpec = { width: number, depth: number, height: number, wall: number }
export type Options = { replace: boolean?, center: Vector3?, room: RoomSpec? }

local ACTION_ATTRIBUTE = "HQAction" -- HQBuilder.ACTION_ATTRIBUTE
local DEFAULT_CENTER = Vector3.new(0, 600, 0) -- HQBuilder.CENTER
local DEFAULT_ROOM: RoomSpec = { width = 96, depth = 80, height = 26, wall = 2 } -- HQBuilder ROOM

----------------------------------------------------------------------------------------------------
-- Layout and palette
----------------------------------------------------------------------------------------------------

-- Wing coordinates: u = 0 at the outer face of the lobby's east wall (X 50 for the default room),
-- u = 64 at the back wall; Z as in the HQ; Y = 0 is the floor top.
local WING = { length = 64, z0 = -40, z1 = 40, height = 26, wall = 2 }
local OPENING = { z0 = -6, z1 = 28, height = 21 }
local PROMPT_DISTANCE = 10
local SEED = 20261208

type Slot = { u: number, z: number, prompt: boolean }
local SLOTS: { Slot } = {
	{ u = 14, z = 4, prompt = true },
	{ u = 22, z = 16, prompt = false },
	{ u = 32, z = 6, prompt = true },
	{ u = 40, z = 18, prompt = false },
	{ u = 26, z = -6, prompt = false },
}
local PODIUM = { diameter = 6, height = 1.2, top = 1.3 }

local COLORS = {
	Brick = Color3.fromRGB(150, 70, 55),
	Wood = Color3.fromRGB(160, 105, 65),
	WoodDark = Color3.fromRGB(104, 66, 42),
	CheckerBlack = Color3.fromRGB(24, 24, 26),
	CheckerWhite = Color3.fromRGB(236, 236, 232),
	Ceiling = Color3.fromRGB(28, 28, 31),
	Truss = Color3.fromRGB(22, 22, 24),
	Graphite = Color3.fromRGB(38, 38, 44),
	Panel = Color3.fromRGB(46, 46, 52),
	Black = Color3.fromRGB(18, 18, 20),
	White = Color3.fromRGB(238, 238, 240),
	Chrome = Color3.fromRGB(205, 208, 214),
	Steel = Color3.fromRGB(80, 82, 86),
	Glass = Color3.fromRGB(190, 220, 235),
	Mirror = Color3.fromRGB(205, 215, 222),
	NeonYellow = Color3.fromRGB(255, 214, 64),
	NeonPink = Color3.fromRGB(255, 70, 190),
	NeonPurple = Color3.fromRGB(168, 85, 255),
	NeonTeal = Color3.fromRGB(40, 230, 220),
	NeonBlue = Color3.fromRGB(130, 205, 255),
	MirrorFrame = Color3.fromRGB(255, 224, 160),
	Warm = Color3.fromRGB(255, 226, 190),
	Sofa = Color3.fromRGB(214, 186, 148),
	SofaBase = Color3.fromRGB(150, 110, 75),
	Rug = Color3.fromRGB(128, 120, 112),
	StudioRug = Color3.fromRGB(52, 50, 58),
	Cork = Color3.fromRGB(196, 150, 100),
	Pot = Color3.fromRGB(240, 240, 236),
	Terracotta = Color3.fromRGB(190, 105, 65),
	Leaf = Color3.fromRGB(86, 168, 72),
	LeafDark = Color3.fromRGB(58, 132, 58),
	Trunk = Color3.fromRGB(96, 66, 40),
	Gold = Color3.fromRGB(230, 180, 60),
	Mannequin = Color3.fromRGB(236, 236, 236),
	ScreenDark = Color3.fromRGB(30, 36, 64),
}

local CLOTHES: { Color3 } = {
	Color3.fromRGB(246, 170, 200), -- pink
	Color3.fromRGB(180, 150, 230), -- lavender
	Color3.fromRGB(40, 52, 96), -- navy
	Color3.fromRGB(30, 30, 34), -- black
	Color3.fromRGB(240, 240, 240), -- white
	Color3.fromRGB(160, 162, 168), -- heather
	Color3.fromRGB(225, 180, 60), -- mustard
	Color3.fromRGB(60, 170, 170), -- teal
	Color3.fromRGB(200, 60, 60), -- red
	Color3.fromRGB(130, 190, 240), -- sky
	Color3.fromRGB(110, 120, 70), -- olive
	Color3.fromRGB(235, 220, 190), -- cream
	Color3.fromRGB(130, 70, 170), -- purple
	Color3.fromRGB(240, 130, 60), -- orange
}
local SNEAKERS: { Color3 } = {
	Color3.fromRGB(210, 50, 50),
	Color3.fromRGB(240, 240, 240),
	Color3.fromRGB(35, 35, 38),
	Color3.fromRGB(60, 110, 220),
	Color3.fromRGB(245, 120, 180),
	Color3.fromRGB(120, 220, 190),
	Color3.fromRGB(245, 210, 70),
	Color3.fromRGB(150, 90, 220),
}
local BOOKS: { Color3 } = {
	Color3.fromRGB(200, 70, 70),
	Color3.fromRGB(70, 110, 190),
	Color3.fromRGB(230, 190, 80),
	Color3.fromRGB(90, 160, 110),
	Color3.fromRGB(150, 90, 170),
	Color3.fromRGB(230, 230, 225),
	Color3.fromRGB(60, 60, 64),
}
local PAPERS: { Color3 } = {
	Color3.fromRGB(245, 245, 240),
	Color3.fromRGB(250, 235, 200),
	Color3.fromRGB(220, 235, 250),
	Color3.fromRGB(250, 215, 230),
}

local SOUTHWARD = Vector3.new(0, 0, -1) -- out of the north wall
local NORTHWARD = Vector3.new(0, 0, 1) -- out of the south wall
local WESTWARD = Vector3.new(-1, 0, 0) -- out of the back (east) wall
local EASTWARD = Vector3.new(1, 0, 0)

-- Build state (set at the start of each build; build never yields).
local origin = DEFAULT_CENTER
local wingX0 = DEFAULT_ROOM.width / 2 + DEFAULT_ROOM.wall
local rng = Random.new(SEED)

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function P(u: number, y: number, z: number): Vector3
	return origin + Vector3.new(wingX0 + u, y, z)
end

-- A frame at a wall point: LookVector = facing (into the room). Local X runs along the wall, local Y
-- is up, and CFrame.new(x, y, -out) moves `out` studs into the room.
local function wallFrame(u: number, y: number, z: number, facing: Vector3): CFrame
	local at = P(u, y, z)
	return CFrame.lookAt(at, at + facing)
end

local function pick(list: { Color3 }): Color3
	return list[rng:NextInteger(1, #list)]
end

type PartOptions = {
	collide: boolean?,
	query: boolean?,
	shadow: boolean?,
	transparency: number?,
	shape: Enum.PartType?,
	reflectance: number?,
}

-- Anchored part; collides (and casts a shadow) unless told otherwise.
local function part(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, opts: PartOptions?): Part
	local o: PartOptions = opts or {}
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	if o.shape then
		p.Shape = o.shape
	end
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = if o.collide == nil then true else o.collide
	p.CanQuery = if o.query == nil then p.CanCollide else o.query
	p.CanTouch = false
	p.CastShadow = if o.shadow == nil then p.CanCollide else o.shadow
	p.Transparency = o.transparency or 0
	p.Reflectance = o.reflectance or 0
	p.Parent = parent
	return p
end

-- Decorative part: no collision, no queries, no shadow unless asked.
local function deco(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, opts: PartOptions?): Part
	local o: PartOptions = opts or {}
	return part(parent, name, size, cf, color, material, {
		collide = false,
		query = false,
		shadow = o.shadow == true,
		transparency = o.transparency,
		shape = o.shape,
		reflectance = o.reflectance,
	})
end

-- Invisible collision box so players don't walk into non-colliding dressing. (Roblox keeps CanQuery on
-- while CanCollide is on, so it is left at the default.)
local function blocker(parent: Instance, size: Vector3, cf: CFrame): Part
	return part(parent, "Blocker", size, cf, COLORS.Graphite, Enum.Material.SmoothPlastic, {
		collide = true,
		shadow = false,
		transparency = 1,
	})
end

-- Upright cylinder (Roblox cylinders run along X, so it is turned onto Y). Decorative by default.
local function vcyl(parent: Instance, name: string, height: number, diameter: number, center: Vector3, color: Color3, material: Enum.Material, opts: PartOptions?): Part
	local o: PartOptions = opts or {}
	local collide = o.collide == true
	return part(parent, name, Vector3.new(height, diameter, diameter), CFrame.new(center) * CFrame.Angles(0, 0, math.rad(90)), color, material, {
		collide = collide,
		query = if o.query == nil then collide else o.query,
		shadow = if o.shadow == nil then collide else o.shadow,
		transparency = o.transparency,
		shape = Enum.PartType.Cylinder,
		reflectance = o.reflectance,
	})
end

-- Decorative bar from a to b (square section).
local function bar(parent: Instance, name: string, a: Vector3, b: Vector3, thickness: number, color: Color3, material: Enum.Material): Part
	local offset = b - a
	local length = offset.Magnitude
	local up = if math.abs(offset.Unit.Y) > 0.98 then Vector3.xAxis else Vector3.yAxis
	return deco(parent, name, Vector3.new(thickness, thickness, length + thickness * 0.5), CFrame.lookAt((a + b) / 2, b, up), color, material)
end

local function folder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

local function model(parent: Instance, name: string): Model
	local m = Instance.new("Model")
	m.Name = name
	m.Parent = parent
	return m
end

local function marker(parent: Instance, name: string, cf: CFrame): Part
	return deco(parent, name, Vector3.new(1, 1, 1), cf, COLORS.NeonYellow, Enum.Material.SmoothPlastic, { transparency = 1 })
end

local function pointLight(anchor: BasePart, color: Color3, range: number, brightness: number)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = brightness
	light.Shadows = false
	light.Parent = anchor
end

local function shopPrompt(anchor: BasePart, at: Vector3): ProximityPrompt
	local attachment = Instance.new("Attachment")
	attachment.Name = "PromptDesignShop"
	attachment.Parent = anchor
	attachment.WorldPosition = at
	local p = Instance.new("ProximityPrompt")
	p.Name = "DesignShopPrompt"
	p.ActionText = "Design Shop"
	p.ObjectText = "UGC Shop"
	p.HoldDuration = 0
	p.MaxActivationDistance = PROMPT_DISTANCE
	p.RequiresLineOfSight = false
	p.KeyboardKeyCode = Enum.KeyCode.E
	p.GamepadKeyCode = Enum.KeyCode.ButtonX
	p.Style = Enum.ProximityPromptStyle.Default
	p:SetAttribute(ACTION_ATTRIBUTE, HQShopWing.ACTION)
	p.Parent = attachment
	return p
end

----------------------------------------------------------------------------------------------------
-- Neon
----------------------------------------------------------------------------------------------------

-- Neon sign: a SurfaceGui TextLabel on a thin invisible carrier, outlined by four Neon tubes.
-- `frame` is the sign centre with LookVector toward the viewers.
local function neonSign(parent: Instance, name: string, text: string, frame: CFrame, size: Vector2, color: Color3, light: boolean): Model
	local sign = model(parent, name)
	local carrier = deco(sign, "Carrier", Vector3.new(size.X, size.Y, 0.1), frame, color, Enum.Material.SmoothPlastic, { transparency = 1 })
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Neon"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = math.clamp(math.floor(90 / size.Y), 10, 40)
	gui.LightInfluence = 0
	gui.Brightness = 2.2
	gui.MaxDistance = 200
	gui.Parent = carrier
	local l = Instance.new("TextLabel")
	l.Name = "Text"
	l.BackgroundTransparency = 1
	l.Position = UDim2.fromScale(0.06, 0.12)
	l.Size = UDim2.fromScale(0.88, 0.76)
	l.Font = Enum.Font.FredokaOne
	l.Text = text
	l.TextScaled = true
	l.TextColor3 = color:Lerp(Color3.new(1, 1, 1), 0.6)
	l.Parent = gui
	local glow = Instance.new("UIStroke")
	glow.Color = color
	glow.Thickness = 3
	glow.Transparency = 0.1
	glow.Parent = l
	local t = 0.16
	local hw, hh = size.X / 2, size.Y / 2
	deco(sign, "Tube", Vector3.new(size.X + t, t, t), frame * CFrame.new(0, hh, -0.08), color, Enum.Material.Neon)
	deco(sign, "Tube", Vector3.new(size.X + t, t, t), frame * CFrame.new(0, -hh, -0.08), color, Enum.Material.Neon)
	deco(sign, "Tube", Vector3.new(t, size.Y, t), frame * CFrame.new(hw, 0, -0.08), color, Enum.Material.Neon)
	deco(sign, "Tube", Vector3.new(t, size.Y, t), frame * CFrame.new(-hw, 0, -0.08), color, Enum.Material.Neon)
	if light then
		pointLight(carrier, color, 12, 1.1)
	end
	return sign
end

local function sparkle(parent: Instance, frame: CFrame, x: number, y: number, size: number, color: Color3)
	deco(parent, "Sparkle", Vector3.new(size, size, 0.12), frame * CFrame.new(x, y, -0.1) * CFrame.Angles(0, 0, math.rad(45)), color, Enum.Material.Neon)
end

-- Neon clothes-hanger icon on a wall; `frame` is the icon centre facing out.
local function hangerIcon(parent: Instance, frame: CFrame, scale: number, color: Color3)
	local function pt(x: number, y: number): Vector3
		return (frame * CFrame.new(x * scale, y * scale, -0.1)).Position
	end
	local t = 0.16
	local top, neck = pt(0, 1.0), pt(0, 0.55)
	local left, right = pt(-1.1, -0.35), pt(1.1, -0.35)
	bar(parent, "Hanger", pt(0.32, 1.18), top, t, color, Enum.Material.Neon)
	bar(parent, "Hanger", top, neck, t, color, Enum.Material.Neon)
	bar(parent, "Hanger", neck, left, t, color, Enum.Material.Neon)
	bar(parent, "Hanger", neck, right, t, color, Enum.Material.Neon)
	bar(parent, "Hanger", left, right, t, color, Enum.Material.Neon)
end

----------------------------------------------------------------------------------------------------
-- Furniture kit
----------------------------------------------------------------------------------------------------

type Fill = (parent: Instance, top: CFrame, width: number, depth: number, row: number) -> ()

local function foldedFill(parent: Instance, top: CFrame, width: number, depth: number, _row: number)
	local count = math.max(1, math.floor(width / 1.65))
	local step = width / count
	for i = 1, count do
		local h = rng:NextNumber(0.45, 0.95)
		local x = -width / 2 + (i - 0.5) * step
		deco(parent, "Folded", Vector3.new(math.min(1.35, step - 0.15), h, math.min(1.15, depth - 0.2)), top * CFrame.new(x, h / 2, 0), pick(CLOTHES), Enum.Material.Fabric)
	end
end

local function bookFill(parent: Instance, top: CFrame, width: number, depth: number, _row: number)
	local x = -width / 2
	local count = 0
	while x < width / 2 - 0.45 and count < 9 do
		local w = rng:NextNumber(0.25, 0.45)
		local h = rng:NextNumber(0.8, 1.3)
		deco(parent, "Book", Vector3.new(w, h, math.min(depth - 0.3, 1.0)), top * CFrame.new(x + w / 2, h / 2, 0), pick(BOOKS), Enum.Material.SmoothPlastic)
		x += w + (if rng:NextNumber() < 0.2 then 0.6 else 0.04)
		count += 1
	end
end

local function trophyFill(parent: Instance, top: CFrame, width: number, _depth: number, _row: number)
	for _, x in { -width / 3, 0, width / 3 } do
		local base = top * CFrame.new(x, 0, 0)
		deco(parent, "TrophyBase", Vector3.new(0.6, 0.3, 0.6), base * CFrame.new(0, 0.15, 0), COLORS.Graphite, Enum.Material.SmoothPlastic)
		deco(parent, "TrophyCup", Vector3.new(0.9, 0.7, 0.7), base * CFrame.new(0, 0.75, 0) * CFrame.Angles(0, 0, math.rad(90)), COLORS.Gold, Enum.Material.Metal, {
			shape = Enum.PartType.Cylinder,
			reflectance = 0.15,
		})
	end
end

-- Wall shelf unit: white back and sides, wood boards at the given heights, optional fill per board.
-- `frame` is the floor point at the wall face, facing into the room.
local function shelfUnit(parent: Instance, name: string, frame: CFrame, width: number, height: number, depth: number, boards: { number }, fill: Fill?): Model
	local m = model(parent, name)
	deco(m, "Back", Vector3.new(width, height, 0.2), frame * CFrame.new(0, height / 2, -0.1), COLORS.White, Enum.Material.SmoothPlastic, { shadow = true })
	for _, side in { -1, 1 } do
		deco(m, "Side", Vector3.new(0.25, height, depth), frame * CFrame.new(side * (width / 2 - 0.125), height / 2, -depth / 2), COLORS.White, Enum.Material.SmoothPlastic)
	end
	for row, y in boards do
		deco(m, "Board", Vector3.new(width - 0.5, 0.2, depth - 0.2), frame * CFrame.new(0, y, -depth / 2 - 0.1), COLORS.Wood, Enum.Material.WoodPlanks)
		if fill then
			fill(m, frame * CFrame.new(0, y + 0.1, -depth / 2 - 0.1), width - 0.9, depth - 0.2, row)
		end
	end
	blocker(m, Vector3.new(width, height, depth), frame * CFrame.new(0, height / 2, -depth / 2))
	return m
end

-- One hung garment; `hang` is the rail point, its local X along the rail.
local function garment(parent: Instance, hang: CFrame)
	local long = rng:NextNumber() < 0.35
	local h = if long then rng:NextNumber(3.0, 3.5) else rng:NextNumber(2.0, 2.6)
	local w = if long then 1.5 else 1.9
	deco(parent, "Garment", Vector3.new(0.32, h, w), hang * CFrame.new(0, -0.15 - h / 2, 0), pick(CLOTHES), Enum.Material.Fabric)
end

-- Free-standing chrome rack; `center` is the floor point, the rail runs along its local X.
local function clothingRack(parent: Instance, name: string, center: CFrame, length: number, count: number): Model
	local m = model(parent, name)
	local railY = 5.2
	for _, side in { -1, 1 } do
		local x = side * length / 2
		deco(m, "Foot", Vector3.new(0.3, 0.2, 2.2), center * CFrame.new(x, 0.1, 0), COLORS.Chrome, Enum.Material.Metal)
		deco(m, "Upright", Vector3.new(0.2, railY, 0.2), center * CFrame.new(x, railY / 2, 0), COLORS.Chrome, Enum.Material.Metal)
	end
	deco(m, "Rail", Vector3.new(length, 0.16, 0.16), center * CFrame.new(0, railY, 0), COLORS.Chrome, Enum.Material.Metal)
	local span = length - 1
	for i = 1, count do
		garment(m, center * CFrame.new(-span / 2 + (i - 0.5) * span / count, railY, 0))
	end
	blocker(m, Vector3.new(length, railY, 2), center * CFrame.new(0, railY / 2, 0))
	return m
end

-- Wall-mounted garment rail at height y; `frame` at the wall face, facing out.
local function wallRail(parent: Instance, name: string, frame: CFrame, width: number, y: number, count: number): Model
	local m = model(parent, name)
	for _, side in { -1, 1 } do
		deco(m, "Bracket", Vector3.new(0.15, 0.15, 1.1), frame * CFrame.new(side * (width / 2 - 0.2), y, -0.55), COLORS.Chrome, Enum.Material.Metal)
	end
	deco(m, "Rail", Vector3.new(width, 0.14, 0.14), frame * CFrame.new(0, y, -1.0), COLORS.Chrome, Enum.Material.Metal)
	local span = width - 0.8
	for i = 1, count do
		garment(m, frame * CFrame.new(-span / 2 + (i - 0.5) * span / count, y, -1.0))
	end
	blocker(m, Vector3.new(width, 3.6, 2.2), frame * CFrame.new(0, y - 1.8, -1.1))
	return m
end

-- Sneaker; `base` is the bottom-centre with LookVector toward the toe.
local function sneaker(parent: Instance, base: CFrame, color: Color3)
	deco(parent, "Sole", Vector3.new(0.62, 0.22, 1.45), base * CFrame.new(0, 0.11, 0), COLORS.White, Enum.Material.SmoothPlastic)
	deco(parent, "Upper", Vector3.new(0.58, 0.5, 1.05), base * CFrame.new(0, 0.45, 0.18), color, Enum.Material.Fabric)
end

-- Shopping bag; `base` is the bottom-centre.
local function bag(parent: Instance, base: CFrame, color: Color3)
	deco(parent, "Bag", Vector3.new(1.1, 1.3, 0.55), base * CFrame.new(0, 0.65, 0), color, Enum.Material.SmoothPlastic)
	deco(parent, "BagHandle", Vector3.new(0.7, 0.32, 0.05), base * CFrame.new(0, 1.46, 0), COLORS.Black, Enum.Material.SmoothPlastic)
end

local function cap(parent: Instance, base: CFrame, color: Color3)
	deco(parent, "Cap", Vector3.new(0.9, 0.5, 0.9), base * CFrame.new(0, 0.25, 0), color, Enum.Material.Fabric)
	deco(parent, "Brim", Vector3.new(0.9, 0.08, 0.6), base * CFrame.new(0, 0.04, -0.7), color, Enum.Material.Fabric)
end

-- Sofa; `frame` is the floor centre with LookVector the way the seat faces.
local function sofa(parent: Instance, name: string, frame: CFrame, length: number)
	local m = model(parent, name)
	part(m, "Base", Vector3.new(length, 1.2, 3.2), frame * CFrame.new(0, 0.6, 0), COLORS.SofaBase, Enum.Material.Fabric)
	deco(m, "Cushion", Vector3.new(length - 1.6, 0.5, 2.4), frame * CFrame.new(0, 1.45, -0.2), COLORS.Sofa, Enum.Material.Fabric, { shadow = true })
	part(m, "Back", Vector3.new(length, 2.2, 0.8), frame * CFrame.new(0, 2.3, 1.2), COLORS.Sofa, Enum.Material.Fabric)
	for _, side in { -1, 1 } do
		deco(m, "Arm", Vector3.new(0.8, 1.2, 3.2), frame * CFrame.new(side * (length / 2 - 0.4), 1.8, 0), COLORS.Sofa, Enum.Material.Fabric, { shadow = true })
	end
end

-- Desk; `frame` is the floor centre with LookVector toward the person sitting at it.
local function desk(parent: Instance, frame: CFrame, length: number, depth: number)
	part(parent, "DeskTop", Vector3.new(length, 0.25, depth), frame * CFrame.new(0, 3.0, 0), COLORS.Black, Enum.Material.SmoothPlastic)
	for _, side in { -1, 1 } do
		deco(parent, "DeskLeg", Vector3.new(0.3, 2.9, depth - 0.2), frame * CFrame.new(side * (length / 2 - 0.3), 1.45, 0), COLORS.Black, Enum.Material.SmoothPlastic)
	end
	deco(parent, "DeskGlow", Vector3.new(length - 0.8, 0.08, 0.08), frame * CFrame.new(0, 2.84, -(depth / 2 - 0.1)), COLORS.NeonPurple, Enum.Material.Neon)
end

-- Monitor standing on a desk; `frame` is the bottom-centre with LookVector the screen's facing.
local function monitor(parent: Instance, frame: CFrame, w: number, h: number, content: Color3)
	deco(parent, "MonitorStand", Vector3.new(0.3, 0.7, 0.3), frame * CFrame.new(0, 0.35, 0.1), COLORS.Black, Enum.Material.SmoothPlastic)
	deco(parent, "MonitorBody", Vector3.new(w, h, 0.18), frame * CFrame.new(0, 0.7 + h / 2, 0.1), COLORS.Black, Enum.Material.SmoothPlastic)
	deco(parent, "MonitorScreen", Vector3.new(w - 0.2, h - 0.2, 0.05), frame * CFrame.new(0, 0.7 + h / 2, -0.01), content, Enum.Material.Neon)
end

-- Gaming chair; `frame` is the floor centre with LookVector the way the seat faces.
local function chair(parent: Instance, frame: CFrame, accent: Color3)
	local m = model(parent, "Chair")
	deco(m, "ChairBase", Vector3.new(0.2, 2.2, 2.2), frame * CFrame.new(0, 0.15, 0) * CFrame.Angles(0, 0, math.rad(90)), COLORS.Black, Enum.Material.Metal, {
		shape = Enum.PartType.Cylinder,
	})
	deco(m, "ChairColumn", Vector3.new(0.3, 1.6, 0.3), frame * CFrame.new(0, 1.0, 0), COLORS.Steel, Enum.Material.Metal)
	part(m, "ChairSeat", Vector3.new(2.2, 0.45, 2.2), frame * CFrame.new(0, 2.0, 0), COLORS.Black, Enum.Material.Fabric)
	local back = frame * CFrame.new(0, 3.6, 1.0) * CFrame.Angles(math.rad(8), 0, 0)
	deco(m, "ChairBack", Vector3.new(2.0, 3.0, 0.4), back, COLORS.Black, Enum.Material.Fabric, { shadow = true })
	deco(m, "ChairStripe", Vector3.new(0.5, 2.6, 0.42), back * CFrame.new(0, 0, -0.02), accent, Enum.Material.Fabric)
end

-- Low-poly potted plant at (u, z).
local function plant(parent: Instance, u: number, z: number, scale: number, potColor: Color3)
	local m = model(parent, "Plant")
	local base = P(u, 0, z)
	local s = scale
	vcyl(m, "Pot", 1.6 * s, 1.8 * s, base + Vector3.new(0, 0.8 * s, 0), potColor, Enum.Material.SmoothPlastic, { collide = true, shadow = true })
	deco(m, "Trunk", Vector3.new(0.3 * s, 2.2 * s, 0.3 * s), CFrame.new(base + Vector3.new(0, 2.4 * s, 0)), COLORS.Trunk, Enum.Material.Wood)
	deco(m, "Leaves", Vector3.new(2.4, 2.0, 2.4) * s, CFrame.new(base + Vector3.new(0, 3.9 * s, 0)) * CFrame.Angles(math.rad(20), math.rad(35), math.rad(15)), COLORS.Leaf, Enum.Material.SmoothPlastic, {
		shadow = true,
	})
	deco(m, "Leaves", Vector3.new(1.8, 1.6, 1.8) * s, CFrame.new(base + Vector3.new(0.6, 5.0, 0.3) * s) * CFrame.Angles(math.rad(-15), math.rad(10), math.rad(30)), COLORS.LeafDark, Enum.Material.SmoothPlastic, {
		shadow = true,
	})
	deco(m, "Leaves", Vector3.new(1.6, 1.4, 1.6) * s, CFrame.new(base + Vector3.new(-0.5, 4.7, -0.4) * s) * CFrame.Angles(math.rad(30), math.rad(60), math.rad(-10)), COLORS.Leaf, Enum.Material.SmoothPlastic, {
		shadow = true,
	})
end

-- Glass display case; `center` is the floor centre, length along its local X.
local function displayCase(parent: Instance, name: string, center: CFrame, length: number)
	local m = model(parent, name)
	part(m, "Cabinet", Vector3.new(length, 2.8, 2.6), center * CFrame.new(0, 1.4, 0), COLORS.Graphite, Enum.Material.SmoothPlastic)
	for _, side in { -1, 1 } do
		deco(m, "CaseGlow", Vector3.new(length, 0.12, 0.06), center * CFrame.new(0, 0.3, side * 1.33), COLORS.NeonPink, Enum.Material.Neon)
	end
	deco(m, "Glass", Vector3.new(length, 1.9, 2.6), center * CFrame.new(0, 3.75, 0), COLORS.Glass, Enum.Material.Glass, { transparency = 0.75 })
	local top = center * CFrame.new(0, 2.8, 0)
	cap(m, top * CFrame.new(-length / 2 + 1.0, 0, 0.2), pick(CLOTHES))
	deco(m, "Sunglasses", Vector3.new(1.0, 0.3, 0.12), top * CFrame.new(-0.3, 0.3, 0) * CFrame.Angles(math.rad(-20), 0, 0), COLORS.Black, Enum.Material.Glass)
	cap(m, top * CFrame.new(0.9, 0, 0.2), pick(CLOTHES))
	deco(m, "MiniBag", Vector3.new(0.7, 0.7, 0.35), top * CFrame.new(length / 2 - 0.8, 0.35, 0), COLORS.NeonPink, Enum.Material.SmoothPlastic)
end

-- Box truss along the centre line a -> b with zig-zag braces on both sides.
local function truss(parent: Instance, name: string, a: Vector3, b: Vector3, width: number, height: number, step: number): Model
	local m = model(parent, name)
	local length = (b - a).Magnitude
	local frame = CFrame.lookAt(a, b)
	local hw, hh = width / 2, height / 2
	local function pt(s: number, x: number, y: number): Vector3
		return (frame * CFrame.new(x, y, -s)).Position
	end
	for _, x in { -hw, hw } do
		for _, y in { -hh, hh } do
			bar(m, "Chord", pt(0, x, y), pt(length, x, y), 0.3, COLORS.Truss, Enum.Material.Metal)
		end
	end
	local count = math.max(1, math.floor(length / step + 0.5))
	local seg = length / count
	for i = 0, count - 1 do
		local rising = i % 2 == 0
		for _, x in { -hw, hw } do
			bar(m, "Brace", pt(i * seg, x, if rising then -hh else hh), pt((i + 1) * seg, x, if rising then hh else -hh), 0.16, COLORS.Truss, Enum.Material.Metal)
		end
	end
	return m
end

-- Spotlight can hanging at `at`, aimed at `target`; `light` adds a SpotLight.
local function spot(parent: Instance, at: Vector3, target: Vector3, light: boolean)
	local m = model(parent, "Spot")
	bar(m, "SpotYoke", at + Vector3.new(0, 0.6, 0), at, 0.14, COLORS.Truss, Enum.Material.Metal)
	-- Turning the cylinder 90 degrees about Y lays its axis (local X) along the look direction.
	local look = CFrame.lookAt(at, target)
	deco(m, "SpotCan", Vector3.new(1.3, 0.8, 0.8), look * CFrame.Angles(0, math.rad(90), 0), COLORS.Truss, Enum.Material.Metal, {
		shape = Enum.PartType.Cylinder,
	})
	local lens = deco(m, "SpotLens", Vector3.new(0.08, 0.66, 0.66), look * CFrame.new(0, 0, -0.66) * CFrame.Angles(0, math.rad(90), 0), COLORS.Warm, Enum.Material.Neon, {
		shape = Enum.PartType.Cylinder,
	})
	if light then
		local s = Instance.new("SpotLight")
		s.Face = Enum.NormalId.Right -- the lens's +X faces along the look direction
		s.Angle = 45
		s.Range = 26
		s.Brightness = 2.2
		s.Color = COLORS.Warm
		s.Shadows = false
		s.Parent = lens
	end
end

----------------------------------------------------------------------------------------------------
-- Opening into the lobby (edits the HQ's own shell)
----------------------------------------------------------------------------------------------------

local function openLobbyWall(hq: Model, room: RoomSpec)
	local shellFound = hq:FindFirstChild("Shell")
	local shell: Instance = if shellFound then shellFound else hq
	if shell:FindFirstChild("WallEastSouth") then
		return -- already opened
	end
	local color = Color3.fromRGB(46, 47, 50) -- HQBuilder COLORS.Wall
	local material = Enum.Material.Concrete
	local old = shell:FindFirstChild("WallEast")
	if old and old:IsA("BasePart") then
		color = old.Color
		material = old.Material
		old:Destroy()
	end
	local x = room.width / 2 + room.wall / 2
	local h, t = room.height, room.wall
	local zs, zn = -room.depth / 2, room.depth / 2
	local function at(y: number, z: number): CFrame
		return CFrame.new(origin + Vector3.new(x, y, z))
	end
	part(shell, "WallEastSouth", Vector3.new(t, h, OPENING.z0 - zs), at(h / 2, (zs + OPENING.z0) / 2), color, material)
	part(shell, "WallEastNorth", Vector3.new(t, h, zn - OPENING.z1), at(h / 2, (OPENING.z1 + zn) / 2), color, material)
	part(shell, "WallEastHeader", Vector3.new(t, h - OPENING.height, OPENING.z1 - OPENING.z0), at((h + OPENING.height) / 2, (OPENING.z0 + OPENING.z1) / 2), color, material)
	shell:SetAttribute("ShopWingOpening", true)
end

-- Removes the lobby's east pillars, pillar bands and decorative lockers that stand in the opening.
local function clearOpening(hq: Model, room: RoomSpec)
	local edge = room.width / 2 - 6
	local targets: { [string]: { [string]: boolean } } = {
		Structure = { Pillar = true, PillarBand = true },
		Props = { Locker = true },
	}
	for folderName, names in targets do
		local holder = hq:FindFirstChild(folderName)
		if holder then
			for _, child in holder:GetChildren() do
				if child:IsA("BasePart") and names[child.Name] then
					local rel = child.Position - origin
					local half = child.Size.Z / 2 -- these parts are axis-aligned
					if rel.X > edge and rel.Y < OPENING.height and rel.Z + half > OPENING.z0 + 0.01 and rel.Z - half < OPENING.z1 - 0.01 then
						child:Destroy()
					end
				end
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Wing sections
----------------------------------------------------------------------------------------------------

local function buildShell(wing: Model)
	local shell = folder(wing, "Shell")
	local L, T, H = WING.length, WING.wall, WING.height
	local depth = WING.z1 - WING.z0 + 2 * T
	part(shell, "Floor", Vector3.new(L + T, 2, depth), CFrame.new(P((L + T) / 2, -1, 0)), COLORS.Wood, Enum.Material.WoodPlanks)
	part(shell, "Ceiling", Vector3.new(L + T, 2, depth), CFrame.new(P((L + T) / 2, H + 1, 0)), COLORS.Ceiling, Enum.Material.Metal)
	part(shell, "WallNorth", Vector3.new(L + T, H, T), CFrame.new(P((L + T) / 2, H / 2, WING.z1 + T / 2)), COLORS.Brick, Enum.Material.Brick)

	-- South wall with a window at u 2..14, y 3..18.
	local zs = WING.z0 - T / 2
	part(shell, "WallSouthWest", Vector3.new(2, H, T), CFrame.new(P(1, H / 2, zs)), COLORS.Brick, Enum.Material.Brick)
	part(shell, "WallSouthEast", Vector3.new(L + T - 14, H, T), CFrame.new(P((14 + L + T) / 2, H / 2, zs)), COLORS.Brick, Enum.Material.Brick)
	part(shell, "WallSouthSill", Vector3.new(12, 3, T), CFrame.new(P(8, 1.5, zs)), COLORS.Brick, Enum.Material.Brick)
	part(shell, "WallSouthHead", Vector3.new(12, H - 18, T), CFrame.new(P(8, (18 + H) / 2, zs)), COLORS.Brick, Enum.Material.Brick)
	part(shell, "WindowSouth", Vector3.new(12, 15, 0.3), CFrame.new(P(8, 10.5, zs)), COLORS.Glass, Enum.Material.Glass, { transparency = 0.6, shadow = false })
	deco(shell, "Mullion", Vector3.new(0.4, 15, 0.4), CFrame.new(P(8, 10.5, zs + 0.35)), COLORS.Black, Enum.Material.Metal)
	deco(shell, "Ledge", Vector3.new(12.4, 0.3, 0.8), CFrame.new(P(8, 3.1, WING.z0 + 0.35)), COLORS.Black, Enum.Material.Metal)

	-- Back (east) wall: a 48-stud window band at Z -14..34, y 2..20, lined up with the opening so the
	-- lobby looks straight through the shop to the sky.
	local ue = L + T / 2
	part(shell, "BackWallSouth", Vector3.new(T, H, 26), CFrame.new(P(ue, H / 2, -27)), COLORS.Brick, Enum.Material.Brick)
	part(shell, "BackWallNorth", Vector3.new(T, H, 6), CFrame.new(P(ue, H / 2, 37)), COLORS.Brick, Enum.Material.Brick)
	part(shell, "BackWallSill", Vector3.new(T, 2, 48), CFrame.new(P(ue, 1, 10)), COLORS.Brick, Enum.Material.Brick)
	part(shell, "BackWallHead", Vector3.new(T, H - 20, 48), CFrame.new(P(ue, (20 + H) / 2, 10)), COLORS.Brick, Enum.Material.Brick)
	part(shell, "WindowBack", Vector3.new(0.3, 18, 48), CFrame.new(P(ue, 11, 10)), COLORS.Glass, Enum.Material.Glass, { transparency = 0.6, shadow = false })
	for _, z in { -2, 10, 22 } do
		deco(shell, "Mullion", Vector3.new(0.4, 18, 0.4), CFrame.new(P(ue - 0.35, 11, z)), COLORS.Black, Enum.Material.Metal)
	end
	deco(shell, "Transom", Vector3.new(0.4, 0.4, 48), CFrame.new(P(ue - 0.35, 15, 10)), COLORS.Black, Enum.Material.Metal)
	deco(shell, "Ledge", Vector3.new(0.9, 0.3, 48.4), CFrame.new(P(L - 0.45, 2.1, 10)), COLORS.Black, Enum.Material.Metal)

	-- Brick facing on the wing side of the lobby wall, around the opening.
	local z0, z1, oh = OPENING.z0, OPENING.z1, OPENING.height
	deco(shell, "Cladding", Vector3.new(0.4, H, z0 - WING.z0), CFrame.new(P(0.2, H / 2, (WING.z0 + z0) / 2)), COLORS.Brick, Enum.Material.Brick, { shadow = true })
	deco(shell, "Cladding", Vector3.new(0.4, H, WING.z1 - z1), CFrame.new(P(0.2, H / 2, (z1 + WING.z1) / 2)), COLORS.Brick, Enum.Material.Brick, { shadow = true })
	deco(shell, "Cladding", Vector3.new(0.4, H - oh, z1 - z0), CFrame.new(P(0.2, (H + oh) / 2, (z0 + z1) / 2)), COLORS.Brick, Enum.Material.Brick, { shadow = true })
end

local function buildOpening(wing: Model)
	local f = folder(wing, "Opening")
	local z0, z1, oh = OPENING.z0, OPENING.z1, OPENING.height
	local mid, width = (z0 + z1) / 2, z1 - z0
	deco(f, "Threshold", Vector3.new(3.4, 0.08, width), CFrame.new(P(-1, 0.04, mid)), COLORS.Steel, Enum.Material.DiamondPlate)
	deco(f, "Jamb", Vector3.new(3.0, oh, 0.8), CFrame.new(P(-0.9, oh / 2, z0 - 0.4)), COLORS.Black, Enum.Material.Metal, { shadow = true })
	deco(f, "Jamb", Vector3.new(3.0, oh, 0.8), CFrame.new(P(-0.9, oh / 2, z1 + 0.4)), COLORS.Black, Enum.Material.Metal, { shadow = true })
	deco(f, "HeaderTrim", Vector3.new(3.0, 0.8, width + 1.6), CFrame.new(P(-0.9, oh - 0.4, mid)), COLORS.Black, Enum.Material.Metal, { shadow = true })
	deco(f, "HeaderGlow", Vector3.new(0.12, 0.18, width), CFrame.new(P(-2.46, oh - 0.4, mid)), COLORS.NeonYellow, Enum.Material.Neon)
	-- Lobby-side sign on the header, facing west into the lobby (kept under the lobby beams).
	local signAt = P(-2.12, 22.5, mid)
	neonSign(f, "LobbySign", "UGC SHOP", CFrame.lookAt(signAt, signAt + WESTWARD), Vector2.new(20, 2.3), COLORS.NeonYellow, true)
end

local function buildCheckerFloor(wing: Model)
	local f = folder(wing, "CheckerFloor")
	-- u 10..42, Z -40..-16: the checkout and display-case zone.
	deco(f, "Base", Vector3.new(32, 0.06, 24), CFrame.new(P(26, 0.03, -28)), COLORS.CheckerWhite, Enum.Material.Marble)
	for i = 0, 7 do
		for j = 0, 5 do
			if (i + j) % 2 == 0 then
				deco(f, "Tile", Vector3.new(4, 0.08, 4), CFrame.new(P(12 + i * 4, 0.04, -38 + j * 4)), COLORS.CheckerBlack, Enum.Material.Marble)
			end
		end
	end
	displayCase(f, "DisplayCase", CFrame.new(P(16, 0, -23)), 6)
	displayCase(f, "DisplayCase", CFrame.new(P(33, 0, -19)), 6)
end

local function buildNorthWall(wing: Model)
	local f = folder(wing, "NorthWall")
	local wz = WING.z1

	-- Brick corner (u 2..18): neon hangers, a folded-clothes shelf, a wall rail over a low shelf, a rack.
	local hangerColors = { COLORS.NeonTeal, COLORS.NeonYellow, COLORS.NeonPink }
	for i, u in { 5, 10, 15 } do
		hangerIcon(f, wallFrame(u, 17.5, wz, SOUTHWARD), 1.4, hangerColors[i])
	end
	sparkle(f, wallFrame(18.6, 19.2, wz, SOUTHWARD), 0, 0, 0.7, COLORS.NeonYellow)
	shelfUnit(f, "ShelfFolded", wallFrame(6, 0, wz, SOUTHWARD), 7, 9.4, 1.6, { 0.8, 3.6, 6.4, 9.2 }, foldedFill)
	shelfUnit(f, "ShelfLow", wallFrame(14.5, 0, wz, SOUTHWARD), 7, 3.6, 1.6, { 0.6, 3.4 }, foldedFill)
	wallRail(f, "WallRail", wallFrame(14.5, 0, wz, SOUTHWARD), 7, 8.6, 9)
	clothingRack(f, "Rack", CFrame.new(P(10, 0, 33.5)), 11, 14)

	-- UGC SHOP feature panel (u 20..40): dark panel, yellow sign, two lit mirrors, shelves, a rack.
	local panel = wallFrame(30, 0, wz, SOUTHWARD)
	deco(f, "FeaturePanel", Vector3.new(20, 22, 0.5), panel * CFrame.new(0, 11, -0.25), COLORS.Graphite, Enum.Material.SmoothPlastic, { shadow = true })
	local signFrame = wallFrame(30, 18.6, wz - 0.6, SOUTHWARD)
	neonSign(f, "UGCShopSign", "UGC SHOP", signFrame, Vector2.new(14, 3.6), COLORS.NeonYellow, true)
	sparkle(f, signFrame, -8.1, 1.4, 0.8, COLORS.NeonYellow)
	sparkle(f, signFrame, 8.1, -1.0, 0.55, COLORS.NeonYellow)
	for _, u in { 22.6, 37.4 } do
		local m = model(f, "Mirror")
		local mf = wallFrame(u, 6.25, wz - 0.58, SOUTHWARD)
		deco(m, "Glass", Vector3.new(3.2, 9.5, 0.15), mf, COLORS.Mirror, Enum.Material.Glass, { reflectance = 0.5 })
		local t = 0.16
		deco(m, "Frame", Vector3.new(3.2 + t, t, t), mf * CFrame.new(0, 4.75, -0.1), COLORS.MirrorFrame, Enum.Material.Neon)
		deco(m, "Frame", Vector3.new(3.2 + t, t, t), mf * CFrame.new(0, -4.75, -0.1), COLORS.MirrorFrame, Enum.Material.Neon)
		deco(m, "Frame", Vector3.new(t, 9.5, t), mf * CFrame.new(1.6, 0, -0.1), COLORS.MirrorFrame, Enum.Material.Neon)
		deco(m, "Frame", Vector3.new(t, 9.5, t), mf * CFrame.new(-1.6, 0, -0.1), COLORS.MirrorFrame, Enum.Material.Neon)
	end
	shelfUnit(f, "ShelfFeature", panel * CFrame.new(0, 0, -0.5), 10, 11, 1.6, { 0.8, 3.4, 6.0, 8.6 }, foldedFill)
	clothingRack(f, "Rack", CFrame.new(P(30, 0, 33)), 9, 12)

	-- NEW DROPS sneaker wall (u 42..60): white backing, 3 x 4 glowing shelves, pink sign.
	local sw = model(f, "SneakerWall")
	local wallAt = wallFrame(51, 0, wz, SOUTHWARD)
	part(sw, "Plinth", Vector3.new(18, 3, 1.6), wallAt * CFrame.new(0, 1.5, -0.8), COLORS.White, Enum.Material.SmoothPlastic)
	deco(sw, "Backing", Vector3.new(18, 11, 0.4), wallAt * CFrame.new(0, 8.5, -0.2), COLORS.White, Enum.Material.SmoothPlastic, { shadow = true })
	for _, y in { 4.6, 8.0, 11.4 } do
		for _, x in { -6.6, -2.2, 2.2, 6.6 } do
			deco(sw, "GlowShelf", Vector3.new(3.6, 0.15, 1.5), wallAt * CFrame.new(x, y, -0.4 - 0.75), COLORS.NeonBlue, Enum.Material.Neon)
			sneaker(sw, wallAt * CFrame.new(x, y + 0.075, -1.15) * CFrame.Angles(0, math.rad(90), 0), pick(SNEAKERS))
		end
	end
	blocker(sw, Vector3.new(18, 12, 2.2), wallAt * CFrame.new(0, 6, -1.1))
	local dropsFrame = wallFrame(51, 16.4, wz - 0.4, SOUTHWARD)
	neonSign(sw, "NewDropsSign", "NEW DROPS", dropsFrame, Vector2.new(12, 3), COLORS.NeonPink, true)
	sparkle(sw, dropsFrame, -7.2, 1.0, 0.7, COLORS.NeonPink)
	sparkle(sw, dropsFrame, 7.2, -0.6, 0.5, COLORS.NeonPink)
end

local function buildLounge(wing: Model)
	local f = folder(wing, "Lounge")
	deco(f, "Rug", Vector3.new(14, 0.08, 16), CFrame.new(P(54, 0.04, 12)), COLORS.Rug, Enum.Material.Fabric)
	sofa(f, "Sofa", CFrame.lookAt(P(59.8, 0, 12), P(58.8, 0, 12)), 8)
	sofa(f, "Sofa", CFrame.lookAt(P(51, 0, 19.8), P(51, 0, 18.8)), 7)
	part(f, "CoffeeTableBase", Vector3.new(3, 1.45, 1.8), CFrame.new(P(52.5, 0.725, 11.5)), COLORS.Graphite, Enum.Material.SmoothPlastic)
	deco(f, "CoffeeTableTop", Vector3.new(4, 0.3, 2.6), CFrame.new(P(52.5, 1.6, 11.5)), COLORS.WoodDark, Enum.Material.WoodPlanks, { shadow = true })
	deco(f, "Magazine", Vector3.new(1.2, 0.08, 0.9), CFrame.new(P(51.8, 1.79, 11.2)) * CFrame.Angles(0, math.rad(18), 0), COLORS.NeonPink, Enum.Material.SmoothPlastic)
	-- Trophy shelf against the back wall's north pier.
	shelfUnit(f, "TrophyShelf", CFrame.lookAt(P(WING.length, 0, 37), P(WING.length, 0, 37) + WESTWARD), 5, 9.4, 1.8, { 0.6, 2.9, 5.2, 7.5 }, function(parent: Instance, top: CFrame, width: number, depth: number, row: number)
		if row == 2 or row == 3 then
			trophyFill(parent, top, width, depth, row)
		else
			bookFill(parent, top, width, depth, row)
		end
	end)
end

local function buildStudio(wing: Model)
	local f = folder(wing, "DesignStudio")
	-- Partitions: west at u 42..43 (Z -40..-27), north at Z -21..-20 (u 49..64); open corner between.
	part(f, "PartitionWest", Vector3.new(1, 12, 13), CFrame.new(P(42.5, 6, -33.5)), COLORS.Panel, Enum.Material.SmoothPlastic)
	part(f, "PartitionNorth", Vector3.new(15, 12, 1), CFrame.new(P(56.5, 6, -20.5)), COLORS.Panel, Enum.Material.SmoothPlastic)
	deco(f, "PartitionGlow", Vector3.new(1.05, 0.15, 13), CFrame.new(P(42.5, 12.07, -33.5)), COLORS.NeonPurple, Enum.Material.Neon)
	deco(f, "PartitionGlow", Vector3.new(15, 0.15, 1.05), CFrame.new(P(56.5, 12.07, -20.5)), COLORS.NeonPurple, Enum.Material.Neon)
	local signAt = P(56.5, 9.0, -19.95)
	local signFrame = CFrame.lookAt(signAt, signAt + NORTHWARD)
	neonSign(f, "DesignStudioSign", "DESIGN STUDIO", signFrame, Vector2.new(12, 2.6), COLORS.NeonPurple, true)
	sparkle(f, signFrame, -6.8, 1.0, 0.6, COLORS.NeonPurple)
	deco(f, "StudioRug", Vector3.new(20, 0.06, 18), CFrame.new(P(53.5, 0.03, -30.5)), COLORS.StudioRug, Enum.Material.Fabric)

	-- Desk along the south wall with three monitors, a PC tower and a chair.
	desk(f, CFrame.lookAt(P(53, 0, -38.3), P(53, 0, -37.3)), 13, 3)
	local screens = { COLORS.ScreenDark, Color3.fromRGB(120, 60, 200), Color3.fromRGB(40, 120, 150) }
	for i, u in { 49.6, 53, 56.4 } do
		monitor(f, CFrame.lookAt(P(u, 3.125, -39.0), P(u, 3.125, -38.0)), 3, 1.8, screens[i])
	end
	part(f, "PCTower", Vector3.new(1.1, 2.6, 2.4), CFrame.new(P(61.2, 1.3, -38.6)), COLORS.Black, Enum.Material.SmoothPlastic)
	deco(f, "PCGlow", Vector3.new(0.15, 2.2, 0.06), CFrame.new(P(61.2, 1.3, -37.38)), COLORS.NeonTeal, Enum.Material.Neon)
	chair(f, CFrame.lookAt(P(53, 0, -34.6), P(53, 0, -35.6)), COLORS.NeonPurple)

	-- Desk along the back wall with a drawing tablet, a big wall screen and a chair.
	desk(f, CFrame.lookAt(P(62.5, 0, -29), P(61.5, 0, -29)), 9, 3)
	deco(f, "Tablet", Vector3.new(1.5, 0.08, 2.2), CFrame.new(P(62.0, 3.17, -29)), COLORS.Black, Enum.Material.SmoothPlastic)
	deco(f, "TabletScreen", Vector3.new(1.1, 0.02, 1.8), CFrame.new(P(62.0, 3.22, -29)), COLORS.ScreenDark, Enum.Material.Neon)
	local wallAt = P(WING.length - 0.15, 8.2, -29)
	local wallScreen = CFrame.lookAt(wallAt, wallAt + WESTWARD)
	deco(f, "WallScreen", Vector3.new(7.4, 4.4, 0.2), wallScreen, COLORS.Black, Enum.Material.SmoothPlastic)
	deco(f, "WallScreenGlow", Vector3.new(7, 4, 0.05), wallScreen * CFrame.new(0, 0, -0.12), COLORS.ScreenDark, Enum.Material.Neon)
	local designs = { COLORS.NeonPink, COLORS.NeonYellow, COLORS.NeonTeal, COLORS.NeonPurple }
	for i, x in { -2.4, -0.8, 0.8, 2.4 } do
		deco(f, "Design", Vector3.new(1.3, 1.8, 0.04), wallScreen * CFrame.new(x, 0, -0.16), designs[i], Enum.Material.Neon)
	end
	chair(f, CFrame.lookAt(P(58.6, 0, -29), P(59.6, 0, -29)), COLORS.NeonPink)

	-- Pinboard on the west partition's inside face.
	local pin = CFrame.lookAt(P(43, 0, -33.5), P(43, 0, -33.5) + EASTWARD)
	deco(f, "PinboardFrame", Vector3.new(6.4, 4.8, 0.1), pin * CFrame.new(0, 7, -0.05), COLORS.WoodDark, Enum.Material.Wood)
	deco(f, "Pinboard", Vector3.new(6, 4.4, 0.08), pin * CFrame.new(0, 7, -0.12), COLORS.Cork, Enum.Material.Fabric)
	for i, x in { -2, 0, 2 } do
		for j, y in { 6.0, 8.0 } do
			local tilt = math.rad(if (i + j) % 2 == 0 then 5 else -6)
			deco(f, "Sketch", Vector3.new(1.2, 1.5, 0.03), pin * CFrame.new(x, y, -0.18) * CFrame.Angles(0, 0, tilt), pick(PAPERS), Enum.Material.SmoothPlastic)
		end
	end

	-- Dress form, fabric rolls, a wall shelf.
	local form = model(f, "DressForm")
	local fb = P(45.8, 0, -31)
	vcyl(form, "FormBase", 0.2, 1.8, fb + Vector3.new(0, 0.1, 0), COLORS.Black, Enum.Material.Metal)
	deco(form, "FormPole", Vector3.new(0.18, 3.2, 0.18), CFrame.new(fb + Vector3.new(0, 1.7, 0)), COLORS.Steel, Enum.Material.Metal)
	vcyl(form, "FormTorso", 2.4, 1.7, fb + Vector3.new(0, 4.4, 0), COLORS.White, Enum.Material.Fabric, { shadow = true })
	vcyl(form, "FormNeck", 0.5, 0.5, fb + Vector3.new(0, 5.85, 0), COLORS.White, Enum.Material.Fabric)
	deco(form, "FormCap", Vector3.new(0.6, 0.6, 0.6), CFrame.new(fb + Vector3.new(0, 6.25, 0)), COLORS.Black, Enum.Material.SmoothPlastic, { shape = Enum.PartType.Ball })
	blocker(form, Vector3.new(1.8, 6, 1.8), CFrame.new(fb + Vector3.new(0, 3, 0)))
	local rollColors = { COLORS.NeonPink, COLORS.NeonYellow, COLORS.NeonTeal }
	for i, u in { 43.8, 44.5, 45.2 } do
		local cf = CFrame.new(P(u, 2, -39.1)) * CFrame.Angles(math.rad(8), 0, math.rad(90 + (i - 2) * 6))
		deco(f, "FabricRoll", Vector3.new(4, 0.6, 0.6), cf, rollColors[i], Enum.Material.Fabric, { shape = Enum.PartType.Cylinder })
	end
	local shelf = wallFrame(53, 0, WING.z0, NORTHWARD)
	deco(f, "WallShelf", Vector3.new(9, 0.2, 1.2), shelf * CFrame.new(0, 8.4, -0.6), COLORS.Wood, Enum.Material.WoodPlanks)
	bookFill(f, shelf * CFrame.new(-1.5, 8.5, -0.6), 5, 1.2, 1)
	local potAt = (shelf * CFrame.new(3.2, 8.5, -0.6)).Position
	vcyl(f, "ShelfPot", 0.6, 0.6, potAt + Vector3.new(0, 0.3, 0), COLORS.Pot, Enum.Material.SmoothPlastic)
	deco(f, "ShelfLeaves", Vector3.new(0.8, 0.8, 0.8), CFrame.new(potAt + Vector3.new(0, 0.95, 0)) * CFrame.Angles(math.rad(25), math.rad(40), 0), COLORS.Leaf, Enum.Material.SmoothPlastic)

	pointLight(marker(f, "StudioLight", CFrame.new(P(53, 10.5, -30))), COLORS.NeonPurple, 18, 0.8)
end

local function buildCheckout(wing: Model)
	local f = folder(wing, "Checkout")
	local back = wallFrame(30, 0, WING.z0, NORTHWARD)
	deco(f, "BackPanel", Vector3.new(18, 14, 0.4), back * CFrame.new(0, 7, -0.2), COLORS.Graphite, Enum.Material.SmoothPlastic, { shadow = true })
	local signFrame = back * CFrame.new(0, 11.6, -0.5)
	neonSign(f, "CheckoutSign", "CHECKOUT", signFrame, Vector2.new(11, 2.8), COLORS.NeonPink, true)
	sparkle(f, signFrame, 6.4, 1.0, 0.6, COLORS.NeonPink)
	local bagColors = { COLORS.White, COLORS.NeonYellow, COLORS.NeonPink }
	for _, y in { 3.6, 6.6 } do
		deco(f, "BagShelf", Vector3.new(13, 0.2, 1.3), back * CFrame.new(0, y, -1.05), COLORS.White, Enum.Material.SmoothPlastic)
		for i, x in { -4, 0, 4 } do
			bag(f, back * CFrame.new(x, y + 0.1, -1.05), bagColors[i])
		end
	end

	-- Counter (faces +Z, toward the shop floor).
	local counterCF = CFrame.lookAt(P(30, 0, -31), P(30, 0, -30))
	local counter = part(f, "Counter", Vector3.new(14, 3.3, 3), counterCF * CFrame.new(0, 1.65, 0), COLORS.Graphite, Enum.Material.SmoothPlastic)
	deco(f, "CounterTop", Vector3.new(14.4, 0.3, 3.4), counterCF * CFrame.new(0, 3.45, 0), COLORS.White, Enum.Material.Marble, { shadow = true })
	deco(f, "CounterGlow", Vector3.new(14, 0.14, 0.08), counterCF * CFrame.new(0, 0.35, -1.53), COLORS.NeonYellow, Enum.Material.Neon)
	deco(f, "CounterGlow", Vector3.new(14, 0.1, 0.08), counterCF * CFrame.new(0, 3.12, -1.53), COLORS.NeonYellow, Enum.Material.Neon)
	-- Register (screen toward the cashier), card terminal (toward the customer), bags.
	local reg = counterCF * CFrame.new(-3, 3.6, 0.5)
	deco(f, "RegisterBase", Vector3.new(1.8, 0.5, 1.4), reg * CFrame.new(0, 0.25, 0), COLORS.Black, Enum.Material.SmoothPlastic)
	deco(f, "RegisterStalk", Vector3.new(0.2, 0.6, 0.2), reg * CFrame.new(0, 0.8, 0.1), COLORS.Steel, Enum.Material.Metal)
	local screen = reg * CFrame.new(0, 1.35, 0.1) * CFrame.Angles(math.rad(-12), 0, 0)
	deco(f, "RegisterScreen", Vector3.new(1.5, 1.0, 0.12), screen, COLORS.Black, Enum.Material.SmoothPlastic)
	deco(f, "RegisterGlow", Vector3.new(1.3, 0.8, 0.02), screen * CFrame.new(0, 0, 0.07), COLORS.NeonTeal, Enum.Material.Neon)
	deco(f, "CardTerminal", Vector3.new(0.6, 0.25, 0.9), counterCF * CFrame.new(2.5, 3.72, -0.9), COLORS.Black, Enum.Material.SmoothPlastic)
	deco(f, "CardScreen", Vector3.new(0.45, 0.04, 0.35), counterCF * CFrame.new(2.5, 3.86, -1.05), COLORS.NeonTeal, Enum.Material.Neon)
	bag(f, counterCF * CFrame.new(4.6, 3.6, 0.1), COLORS.White)
	bag(f, counterCF * CFrame.new(5.9, 3.6, 0.4) * CFrame.Angles(0, math.rad(-15), 0), COLORS.NeonYellow)
	shopPrompt(counter, (counterCF * CFrame.new(0, 4.2, -2.0)).Position)
end

-- Podiums (synchronous, with the prompts) and part-figure mannequins (swapped for R15 later).
local function fallbackFigure(parent: Instance, slot: number, stand: CFrame): Model
	local m = model(parent, "Mannequin_" .. slot)
	local color, mat = COLORS.Mannequin, Enum.Material.SmoothPlastic
	for _, side in { -1, 1 } do
		deco(m, "Leg", Vector3.new(0.9, 2.6, 0.9), stand * CFrame.new(side * 0.5, 1.3, 0), color, mat, { shadow = true })
		deco(m, "Arm", Vector3.new(0.8, 2.3, 0.8), stand * CFrame.new(side * 1.45, 3.45, 0), color, mat, { shadow = true })
	end
	deco(m, "Torso", Vector3.new(2, 2, 1), stand * CFrame.new(0, 3.6, 0), color, mat, { shadow = true })
	deco(m, "Head", Vector3.new(1.2, 1.2, 1.2), stand * CFrame.new(0, 5.25, 0), color, mat, { shadow = true, shape = Enum.PartType.Ball })
	m.WorldPivot = stand
	m:SetAttribute("Mannequin", true)
	m:SetAttribute("MannequinSlot", slot)
	m:SetAttribute("MannequinStand", stand)
	m:SetAttribute("MannequinFallback", true)
	return m
end

local function buildPodiums(wing: Model)
	local podiums = folder(wing, "Podiums")
	local mannequins = folder(wing, "Mannequins")
	local entrance = P(0, PODIUM.top, (OPENING.z0 + OPENING.z1) / 2)
	for slot, s in SLOTS do
		local m = model(podiums, "Podium_" .. slot)
		local center = P(s.u, 0, s.z)
		local d = PODIUM.diameter
		local base = vcyl(m, "Base", PODIUM.height, d, center + Vector3.new(0, PODIUM.height / 2, 0), COLORS.Graphite, Enum.Material.SmoothPlastic, {
			collide = true,
			query = true,
			shadow = true,
		})
		vcyl(m, "Rim", 0.22, d + 0.25, center + Vector3.new(0, PODIUM.height - 0.18, 0), COLORS.NeonTeal, Enum.Material.Neon)
		vcyl(m, "Top", 0.1, d - 0.1, center + Vector3.new(0, PODIUM.top - 0.05, 0), COLORS.White, Enum.Material.SmoothPlastic)
		local standAt = center + Vector3.new(0, PODIUM.top, 0)
		local stand = CFrame.lookAt(standAt, Vector3.new(entrance.X, standAt.Y, entrance.Z))
		blocker(m, Vector3.new(2.8, 6, 2), stand * CFrame.new(0, 3, 0))
		m:SetAttribute("MannequinSlot", slot)
		m:SetAttribute("MannequinStand", stand)
		if s.prompt then
			shopPrompt(base, (stand * CFrame.new(0, 1.5, -(d / 2 + 0.4))).Position)
		end
		fallbackFigure(mannequins, slot, stand)
	end
end

local function buildCeiling(wing: Model)
	local f = folder(wing, "Ceiling")
	local y = 21.25
	truss(f, "TrussWindow", P(56, y, -18), P(56, y, 38), 1.5, 1.5, 4)
	truss(f, "TrussCross", P(4, y, 12), P(55.25, y, 12), 1.5, 1.5, 4)
	for _, z in { -12, 32 } do
		bar(f, "TrussRod", P(56, WING.height, z), P(56, y + 0.75, z), 0.2, COLORS.Truss, Enum.Material.Metal)
	end
	for _, u in { 10, 46 } do
		bar(f, "TrussRod", P(u, WING.height, 12), P(u, y + 0.75, 12), 0.2, COLORS.Truss, Enum.Material.Metal)
	end
	local hang = y - 0.75 - 0.6
	-- Cross truss: one light per featured podium (slots 1-4).
	for slot = 1, 4 do
		local s = SLOTS[slot]
		spot(f, P(s.u, hang, 12), P(s.u, 4, s.z), true)
	end
	-- Window truss: the sneaker wall (lit), the lounge and the studio sign (fixtures only).
	spot(f, P(56, hang, 33), P(51, 8, 39.5), true)
	spot(f, P(56, hang, 6), P(52.5, 1.6, 11.5), false)
	spot(f, P(56, hang, -10), P(56.5, 9, -20), false)
	-- Soft fill over the whole wing.
	local wash = deco(f, "CeilingWash", Vector3.new(60, 0.2, 76), CFrame.new(P(32, 23.6, 0)), COLORS.Warm, Enum.Material.SmoothPlastic, { transparency = 1 })
	local surface = Instance.new("SurfaceLight")
	surface.Face = Enum.NormalId.Bottom
	surface.Angle = 90
	surface.Range = 30
	surface.Brightness = 1.3
	surface.Color = COLORS.Warm
	surface.Shadows = false
	surface.Parent = wash
end

local function buildPlants(wing: Model)
	local f = folder(wing, "Plants")
	plant(f, 5, -35, 1.1, COLORS.Terracotta)
	plant(f, 2.6, 30, 1.1, COLORS.Pot)
	plant(f, 61, 29, 1.2, COLORS.Pot)
	plant(f, 61.5, -16.5, 1.0, COLORS.Terracotta)
	plant(f, 20.5, -31, 0.9, COLORS.Pot)
end

----------------------------------------------------------------------------------------------------
-- R15 mannequins (async)
----------------------------------------------------------------------------------------------------

local upgrading: { [Instance]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local warnedUpgrade = false

local function configureRig(rig: Model)
	local humanoid = rig:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
		humanoid.BreakJointsOnDeath = false
		humanoid.RequiresNeck = false
		humanoid.EvaluateStateMachine = false
	end
	for _, d in rig:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
end

-- Pivots the rig so its feet stand on `stand` (podium top centre), facing stand.LookVector.
local function standOn(rig: Model, stand: CFrame)
	local box, size = rig:GetBoundingBox()
	local lift = rig:GetPivot().Position.Y - (box.Position.Y - size.Y / 2)
	local at = stand.Position + Vector3.new(0, lift, 0)
	local look = Vector3.new(stand.LookVector.X, 0, stand.LookVector.Z)
	if look.Magnitude < 1e-3 then
		look = SOUTHWARD
	end
	rig:PivotTo(CFrame.lookAt(at, at + look.Unit))
end

local function upgradeOne(fallback: Model)
	if upgrading[fallback] then
		return
	end
	upgrading[fallback] = true
	task.spawn(function()
		local description = Instance.new("HumanoidDescription")
		description.HeadColor = COLORS.Mannequin
		description.TorsoColor = COLORS.Mannequin
		description.LeftArmColor = COLORS.Mannequin
		description.RightArmColor = COLORS.Mannequin
		description.LeftLegColor = COLORS.Mannequin
		description.RightLegColor = COLORS.Mannequin
		local ok, result = pcall(function(): Model
			return Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
		end)
		description:Destroy()
		if not ok or typeof(result) ~= "Instance" or not result:IsA("Model") then
			if not warnedUpgrade then
				warnedUpgrade = true
				warn("[Blackline HQ] shop mannequins stay as part figures: " .. tostring(result))
			end
			return
		end
		local rig: Model = result
		local parent = fallback.Parent
		if parent == nil then
			rig:Destroy() -- the wing was rebuilt meanwhile
			return
		end
		local storedStand = fallback:GetAttribute("MannequinStand")
		local stand: CFrame = if typeof(storedStand) == "CFrame" then storedStand else fallback:GetPivot()
		configureRig(rig)
		standOn(rig, stand)
		rig.Name = fallback.Name
		rig:SetAttribute("Mannequin", true)
		rig:SetAttribute("MannequinSlot", fallback:GetAttribute("MannequinSlot"))
		rig:SetAttribute("MannequinStand", stand)
		rig.Parent = parent
		fallback:Destroy()
	end)
end

-- Swaps every part-figure mannequin in the wing for an R15 rig (on threads; returns at once).
function HQShopWing.upgradeMannequins(wing: Instance)
	local mannequins = wing:FindFirstChild("Mannequins")
	if mannequins == nil then
		return
	end
	for _, child in mannequins:GetChildren() do
		if child:IsA("Model") and child:GetAttribute("MannequinFallback") == true then
			upgradeOne(child)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------------------------------

-- Builds the wing into `hq` (Workspace.BlacklineHQ) and opens the lobby wall into it. Returns the
-- existing ShopWing unless opts.replace. Never yields.
function HQShopWing.build(hq: Model, opts: Options?): Model
	local o: Options = opts or {}
	local room = o.room or DEFAULT_ROOM
	origin = o.center or DEFAULT_CENTER
	wingX0 = room.width / 2 + room.wall
	local existing = hq:FindFirstChild(HQShopWing.NAME)
	if existing then
		if existing:IsA("Model") and not o.replace then
			HQShopWing.upgradeMannequins(existing)
			return existing
		end
		existing:Destroy()
	end
	rng = Random.new(SEED)

	openLobbyWall(hq, room)
	clearOpening(hq, room)

	local wing = Instance.new("Model")
	wing.Name = HQShopWing.NAME
	buildShell(wing)
	buildOpening(wing)
	buildCheckerFloor(wing)
	buildNorthWall(wing)
	buildLounge(wing)
	buildStudio(wing)
	buildCheckout(wing)
	buildPodiums(wing)
	buildCeiling(wing)
	buildPlants(wing)
	marker(wing, HQShopWing.CAMERA, CFrame.lookAt(P(3, 19, -37), P(46, 3, 16)))
	wing.WorldPivot = CFrame.new(P(WING.length / 2, 0, 0))
	wing.Parent = hq
	HQShopWing.upgradeMannequins(wing)
	return wing
end

-- The wing in `hq`, built if missing (a baked HQ gets it too). Never yields.
function HQShopWing.ensure(hq: Model, opts: { center: Vector3?, room: RoomSpec? }?): Model
	local o = opts or {}
	return HQShopWing.build(hq, { replace = false, center = o.center, room = o.room })
end

return HQShopWing
