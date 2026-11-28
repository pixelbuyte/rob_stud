--!strict
-- Floodline Station graybox generator: the whole playable map from plain Parts.
-- Open-air station plaza split by a canal (see Layout.luau for the plan view).
--
-- Bake it into a place (Studio command bar, edit mode):
--   require(game.ServerScriptService.CrosswireServer.Map.FloodlineGraybox).build(workspace, { replace = true })
-- The server also calls build() at runtime when Workspace.FloodlineStation is missing.
--
-- Folder contract used by the gameplay systems (keep these names when editing by hand):
--   Gameplay      collision + shot geometry (CanQuery on)
--   Dynamic       DeckWest / DeckEast (saved EXTENDED), ShutterWest / ShutterEast (saved DOWN)
--   Switches      BridgeSwitch / ShutterSwitch; target parts carry a SwitchId attribute
--   Objective     CoreHome, CorePedestal, DepositTeal, DepositAmber
--   Spawns        team SpawnLocations
--   Cosmetic      signs, lamps, water, skin carriers (CanQuery off: never blocks shots)
--   KitReference  8x12x1 reference wall + import slot for checking Blender imports
--
-- Parts with a `Skin` attribute get Blender kit meshes attached by SkinBinder; child parts
-- marked GrayboxDetail are hidden once their parent is skinned. Parts with WarningLamp=true
-- flash on clients during the bridge warning. Coordinates are written for the Teal half (-X)
-- and mirrored for Amber (+X).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("CrosswireShared"):WaitForChild("Config"))
local Layout = require(script.Parent.Layout)
local LightingPreset = require(script.Parent.Lighting)

type Props = {
	color: Color3?,
	material: Enum.Material?,
	transparency: number?,
	reflectance: number?,
	collide: boolean?,
	query: boolean?,
	shadow: boolean?,
	shape: Enum.PartType?,
	attrs: { [string]: any }?,
}

export type BuildOptions = {
	replace: boolean?, -- destroy an existing FloodlineStation first
	removeDefaults: boolean?, -- remove the template Baseplate + neutral SpawnLocation (default true)
	lighting: boolean?, -- apply the lighting preset (default true)
}

type Ctx = {
	model: Model,
	gameplay: Folder,
	dynamic: Folder,
	switches: Folder,
	objective: Folder,
	spawns: Folder,
	cosmetic: Folder,
	kitref: Folder,
}

local V = Vector3.new
local rad = math.rad

local PALETTE = {
	Stone = Color3.fromRGB(214, 202, 176),
	StoneDark = Color3.fromRGB(150, 140, 124),
	Paving = Color3.fromRGB(176, 96, 64),
	Walk = Color3.fromRGB(168, 158, 140),
	Landing = Color3.fromRGB(196, 186, 164),
	CanalBed = Color3.fromRGB(70, 74, 72),
	Blue = Color3.fromRGB(44, 92, 168),
	Hazard = Config.Colors.Switch,
	Dark = Color3.fromRGB(28, 30, 34),
	Metal = Color3.fromRGB(70, 76, 84),
	Water = Color3.fromRGB(40, 120, 130),
	Glass = Color3.fromRGB(120, 170, 190),
	Warm = Color3.fromRGB(255, 196, 130),
	Foliage = Color3.fromRGB(74, 128, 64),
	Car = Color3.fromRGB(70, 110, 120),
	CarLight = Color3.fromRGB(190, 225, 255),
	Trim = Color3.fromRGB(245, 236, 214),
}

local function cosmetic(color: Color3, material: Enum.Material, transparency: number?): Props
	return { color = color, material = material, transparency = transparency, collide = false, query = false, shadow = false }
end

local function withAttrs(base: Props, attrs: { [string]: any }): Props
	local copy = table.clone(base)
	copy.attrs = attrs
	return copy
end

local STONE: Props = { color = PALETTE.Stone, material = Enum.Material.Limestone }
local STONE_SKIN = withAttrs(STONE, { Skin = "StonePanel" })
local PAVING: Props = { color = PALETTE.Paving, material = Enum.Material.Brick, attrs = { Skin = "PavingTile" } }
local WALK: Props = { color = PALETTE.Walk, material = Enum.Material.Limestone }
local BLUE: Props = { color = PALETTE.Blue, material = Enum.Material.Metal }
-- Graybox railings read as tinted glass balustrades so they don't wall off the view
-- (the Blender Railing skin replaces them with blue posts and rails).
local RAIL: Props = {
	color = PALETTE.Blue,
	material = Enum.Material.Glass,
	transparency = 0.55,
	attrs = { Skin = "Railing", SkinTint = PALETTE.Warm },
}
local DARK: Props = { color = PALETTE.Dark, material = Enum.Material.SmoothPlastic }
local BOUNDARY: Props = { transparency = 1, query = false, shadow = false }
local WATER = cosmetic(PALETTE.Water, Enum.Material.Glass, 0.3)
local NEON_HAZARD = cosmetic(PALETTE.Hazard, Enum.Material.Neon)
local NEON_WARM = cosmetic(PALETTE.Warm, Enum.Material.Neon)
local LINER = withAttrs(cosmetic(PALETTE.Stone, Enum.Material.Limestone), { Skin = "StonePanel" })
local PIPES = withAttrs(cosmetic(PALETTE.Metal, Enum.Material.Metal), { Skin = "PipeBank", SkinTint = PALETTE.Warm })

local Graybox = {}

----------------------------------------------------------------------------------------
-- Primitive helpers
----------------------------------------------------------------------------------------

local function folder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

local function newPart(parent: Instance, name: string, cframe: CFrame, size: Vector3, props: Props?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if props and props.shape then
		p.Shape = props.shape
	end
	p.Size = size
	p.CFrame = cframe
	p.Material = (props and props.material) or Enum.Material.Limestone
	p.Color = (props and props.color) or PALETTE.Stone
	p.Transparency = (props and props.transparency) or 0
	p.Reflectance = (props and props.reflectance) or 0
	p.CanCollide = if props and props.collide ~= nil then props.collide else true
	p.CanQuery = if props and props.query ~= nil then props.query else true
	p.CanTouch = false
	p.CastShadow = if props and props.shadow ~= nil then props.shadow else true
	if props and props.attrs then
		for key, value in props.attrs do
			p:SetAttribute(key, value)
		end
	end
	p.Parent = parent
	return p
end

local function box(parent: Instance, name: string, a: Vector3, b: Vector3, props: Props?): Part
	local minCorner = a:Min(b)
	local maxCorner = a:Max(b)
	return newPart(parent, name, CFrame.new((minCorner + maxCorner) / 2), maxCorner - minCorner, props)
end

local function mirror(v: Vector3, side: number): Vector3
	return V(v.X * side, v.Y, v.Z)
end

local function ramp(parent: Instance, name: string, bottom: Vector3, top: Vector3, width: number, thickness: number, props: Props?): Part
	local mid = (bottom + top) / 2
	local length = (top - bottom).Magnitude
	local cf = CFrame.lookAt(mid, top) * CFrame.new(0, -thickness / 2, 0)
	return newPart(parent, name, cf, V(width, thickness, length), props)
end

-- A part whose local X runs along `along` (horizontal) and whose front (-Z) faces `facing`.
local function oriented(parent: Instance, name: string, center: Vector3, facing: Vector3, size: Vector3, props: Props?): Part
	return newPart(parent, name, CFrame.lookAt(center, center + facing), size, props)
end

local function pointLight(parent: BasePart, color: Color3, range: number, brightness: number): PointLight
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = brightness
	light.Shadows = false
	light.Parent = parent
	return light
end

local function textLabel(parent: Instance, text: string, color: Color3)
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = color
	label.TextScaled = true
	label.Font = Enum.Font.GothamBlack
	label.TextStrokeTransparency = 0.6
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.04, 0)
	padding.PaddingRight = UDim.new(0.04, 0)
	padding.PaddingTop = UDim.new(0.08, 0)
	padding.PaddingBottom = UDim.new(0.08, 0)
	padding.Parent = label
	label.Parent = parent
end

local function sign(parent: Instance, name: string, position: Vector3, facing: Vector3, size: Vector2, text: string, textColor: Color3, background: Color3?): Part
	local p = newPart(parent, name, CFrame.lookAt(position, position + facing), V(size.X, size.Y, 0.2), {
		color = background or PALETTE.Dark,
		material = Enum.Material.SmoothPlastic,
		collide = false,
		query = false,
		shadow = false,
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0
	gui.Brightness = 1.5
	textLabel(gui, text, textColor)
	gui.Parent = p
	return p
end

local function floorSymbol(parent: Instance, name: string, position: Vector3, size: number, text: string, color: Color3)
	local p = newPart(parent, name, CFrame.new(position), V(size, 0.05, size), cosmetic(color, Enum.Material.SmoothPlastic, 1))
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Top
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 30
	gui.LightInfluence = 0
	gui.Brightness = 2
	textLabel(gui, text, color)
	gui.Parent = p
end

local function billboard(adornee: BasePart, text: string, color: Color3, offset: Vector3, maxDistance: number)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Label"
	gui.Size = UDim2.fromOffset(170, 34)
	gui.StudsOffset = offset
	gui.MaxDistance = maxDistance
	gui.AlwaysOnTop = false
	gui.LightInfluence = 0
	textLabel(gui, text, color)
	gui.Parent = adornee
end

local function detail(parent: BasePart, name: string, cframe: CFrame, size: Vector3, props: Props): Part
	local p = newPart(parent, name, cframe, size, props)
	p:SetAttribute("GrayboxDetail", true)
	return p
end

-- Warm lamp post (cosmetic) with a real light.
local function lampPost(parent: Instance, position: Vector3)
	box(parent, "LampPost", position + V(-0.2, 0, -0.2), position + V(0.2, 6.5, 0.2), cosmetic(PALETTE.Dark, Enum.Material.Metal))
	local head = newPart(parent, "LampHead", CFrame.new(position + V(0, 6.9, 0)), V(1.1, 0.8, 1.1), NEON_WARM)
	pointLight(head, PALETTE.Warm, 20, 1.4)
end

-- Bridge warning lamp (skin carrier). Clients flash its neon parts and light during the warning.
local function warningLamp(parent: Instance, position: Vector3)
	local lamp = newPart(parent, "WarningLamp", CFrame.new(position), V(1.2, 1.6, 1.2), {
		color = PALETTE.Dark,
		material = Enum.Material.SmoothPlastic,
		collide = false,
		query = false,
		attrs = { Skin = "WarningLamp", SkinTint = PALETTE.Hazard, WarningLamp = true },
	})
	detail(lamp, "Lens", CFrame.new(position + V(0, 0.35, 0)), V(0.9, 0.8, 0.9), NEON_HAZARD)
	local light = pointLight(lamp, PALETTE.Hazard, 16, 3)
	light.Name = "WarningLight"
	light.Enabled = false
end

----------------------------------------------------------------------------------------
-- Map sections
----------------------------------------------------------------------------------------

local function buildShell(ctx: Ctx)
	local g, c = ctx.gameplay, ctx.cosmetic
	-- Stone boundary walls (visible to Y=24), invisible boundary above them
	for _, spec in {
		{ "North", V(-91, -3, 60), V(91, 24, 61) },
		{ "South", V(-91, -3, -61), V(91, 24, -60) },
		{ "West", V(-91, -3, -60), V(-90, 24, 60) },
		{ "East", V(90, -3, -60), V(91, 24, 60) },
	} do
		local a, b = spec[2] :: Vector3, spec[3] :: Vector3
		box(g, "Wall" .. (spec[1] :: string), a, b, STONE)
		box(g, "Boundary" .. (spec[1] :: string), V(a.X, 24, a.Z), V(b.X, 70, b.Z), BOUNDARY)
	end

	-- Canal: wadeable bed, water surface, dry walks along both banks, dry landing under the deck
	box(g, "CanalBed", V(-16, -3, -60), V(16, Layout.CanalBedY, 60), { color = PALETTE.CanalBed, material = Enum.Material.Slate })
	box(c, "CanalWater", V(-16, Layout.CanalBedY, -60), V(16, -0.05, 60), WATER)
	box(g, "CanalWalkWest", V(-16, -3, -60), V(-11, 0, 42), WALK)
	box(g, "CanalWalkEast", V(11, -3, -60), V(16, 0, 42), WALK)
	box(g, "DryLanding", V(-11, -3, -Layout.LandingHalfZ), V(11, 0, Layout.LandingHalfZ), { color = PALETTE.Landing, material = Enum.Material.Limestone })
	for _, z in { -Layout.LandingHalfZ + 0.3, Layout.LandingHalfZ - 0.3 } do
		box(c, "LandingStripe", V(-11, 0, z - 0.3), V(11, 0.05, z + 0.3), cosmetic(PALETTE.Hazard, Enum.Material.SmoothPlastic))
	end

	-- Canal lights (warm, low)
	for _, side in { -1, 1 } do
		for _, z in { -30, 24 } do
			local glow = box(c, "CanalLight", V(15.6 * side, 7, z - 3), V(15.9 * side, 7.5, z + 3), NEON_WARM)
			pointLight(glow, PALETTE.Warm, 18, 1.2)
		end
	end
end

local function buildCenter(ctx: Ctx)
	local g, c, o = ctx.gameplay, ctx.cosmetic, ctx.objective

	-- Retractable striped deck: two halves that slide 16 studs under the plazas.
	for _, side in { -1, 1 } do
		local deck = Instance.new("Model")
		deck.Name = if side < 0 then "DeckWest" else "DeckEast"
		local cx = 8 * side
		local spin = if side > 0 then CFrame.Angles(0, math.pi, 0) else CFrame.identity
		local collision = newPart(deck, "Collision", CFrame.new(cx, 11.2, 0) * spin, V(16, Layout.DeckThickness, 16), {
			color = PALETTE.Metal,
			material = Enum.Material.DiamondPlate,
			attrs = { Skin = "BridgeDeckSkin", SkinTint = PALETTE.Hazard },
		})
		-- Graybox warning stripes (hidden once the Blender deck skin is attached)
		for i = 0, 3 do
			local x = (0.6 + i * 1.6) * side
			detail(collision, "Stripe", CFrame.new(x, 12.03, 0) * CFrame.Angles(0, rad(35), 0), V(0.8, 0.06, 18), NEON_HAZARD)
		end
		for _, z in { -7.6, 7.6 } do
			detail(collision, "EdgeStripe", CFrame.new(cx, 12.03, z), V(16, 0.06, 0.6), NEON_HAZARD)
		end
		deck.PrimaryPart = collision
		deck:SetAttribute("RetractOffset", V(Layout.DeckRetractDistance * side, -0.1, 0))
		deck:SetAttribute("Side", if side < 0 then "West" else "East")
		deck.Parent = ctx.dynamic
	end

	-- Fixed side girders with blue railings: both crossing ends stay open, the deck slides between.
	box(g, "GirderSouth", V(-16, 9, -8.6), V(16, 12, -8), BLUE)
	box(g, "BridgeRailSouth", V(-16, 12, -8.6), V(16, 15.5, -8.2), RAIL)
	for _, side in { -1, 1 } do
		box(g, "GirderNorth", V(16 * side, 9, 8), V(6 * side, 12, 8.6), BLUE)
		box(g, "BridgeRailNorth", V(16 * side, 12, 8.2), V(6 * side, 15.5, 8.6), RAIL)
		for _, z in { -8.4, 8.4 } do
			warningLamp(c, V(15.6 * side, 16.3, z))
		end
		sign(c, if side < 0 then "SignBridgeWest" else "SignBridgeEast", V(18.6 * side, 13.6, -10.6), V(side, 0, 0), Vector2.new(3.6, 1.2), "B · BRIDGE", PALETTE.Trim)

		-- Railway-style barrier arm (cosmetic). Raised at rest; clients swing it down across
		-- the bridge end while the deck is out, so the route change reads from the spawns.
		local hinge = V(17.6 * side, 15.2, -9.4)
		box(c, "BarrierPost", hinge + V(-0.35, -3.2, -0.35), hinge + V(0.35, 0.4, 0.35), cosmetic(PALETTE.Dark, Enum.Material.Metal))
		local arm = Instance.new("Model")
		arm.Name = "BarrierArm"
		local raised = CFrame.new(hinge) * CFrame.Angles(rad(-90), 0, 0)
		local bar = newPart(arm, "Bar", raised * CFrame.new(0, 0, 8.8), V(0.5, 0.5, 17.6), cosmetic(PALETTE.Hazard, Enum.Material.Neon))
		for i = 1, 4 do
			newPart(arm, "Band", raised * CFrame.new(0, 0, i * 3.6), V(0.56, 0.56, 1.2), cosmetic(PALETTE.Dark, Enum.Material.SmoothPlastic))
		end
		arm.PrimaryPart = bar
		bar.PivotOffset = bar.CFrame:ToObjectSpace(raised) -- the model pivots at the hinge
		arm:SetAttribute("Hinge", hinge)
		arm.Parent = c
	end

	-- Core pier: permanent stone ground beside the deck, with the signal booth.
	local pier = box(g, "CorePier", V(-Layout.PierHalfX, -3, Layout.PierMinZ), V(Layout.PierHalfX, 12, Layout.PierMaxZ), withAttrs(STONE, { Skin = "PavingTile" }))
	pier.Color = PALETTE.Stone
	ramp(g, "PierRamp", V(0, 0, 42), V(0, 12, Layout.PierMaxZ), 12, 1, WALK)
	newPart(o, "CorePedestal", CFrame.new(0, 12.6, 12.5) * CFrame.Angles(0, 0, rad(90)), V(1.2, 4, 4), {
		shape = Enum.PartType.Cylinder,
		color = PALETTE.Dark,
		material = Enum.Material.Metal,
	})
	newPart(c, "CorePedestalRing", CFrame.new(0, 13.24, 12.5) * CFrame.Angles(0, 0, rad(90)), V(0.12, 4.3, 4.3), {
		shape = Enum.PartType.Cylinder,
		color = Config.Colors.Core,
		material = Enum.Material.Neon,
		collide = false,
		query = false,
		shadow = false,
	})
	newPart(o, "CoreHome", CFrame.new(Layout.CoreHome), V(1, 1, 1), { transparency = 1, collide = false, query = false, shadow = false })

	local booth = newPart(g, "SignalBooth", CFrame.new(0, 16, 19), V(6, 8, 6), withAttrs(STONE, { Skin = "SignalBooth", SkinTint = PALETTE.Hazard }))
	for _, face in { V(0, 0, -3.02), V(0, 0, 3.02), V(-3.02, 0, 0), V(3.02, 0, 0) } do
		local size = if face.X ~= 0 then V(0.1, 2, 4.4) else V(4.4, 2, 0.1)
		detail(booth, "Window", CFrame.new(V(0, 17, 19) + face), size, cosmetic(PALETTE.Glass, Enum.Material.Glass, 0.2))
	end
	detail(booth, "Roof", CFrame.new(0, 20.4, 19), V(7, 0.8, 7), { color = PALETTE.Paving, material = Enum.Material.Brick })
	detail(booth, "HazardBand", CFrame.new(0, 13.2, 19), V(6.1, 0.5, 6.1), cosmetic(PALETTE.Hazard, Enum.Material.SmoothPlastic))
end

local function buildSwitch(ctx: Ctx, name: string, id: string, cframe: CFrame, label: string)
	local m = Instance.new("Model")
	m.Name = name
	local diamond = CFrame.Angles(0, 0, rad(45))
	local target = newPart(m, "Target", cframe * diamond, V(2.6, 2.6, 1.2), {
		color = PALETTE.Hazard,
		material = Enum.Material.Neon,
		collide = false,
		shadow = false,
		attrs = { SwitchId = id },
	})
	-- Black frame with hazard notches reads as "industrial switch" from both sides
	newPart(m, "Frame", cframe * CFrame.new(0, 0, 0.75) * diamond, V(3.6, 3.6, 0.5), {
		color = PALETTE.Dark,
		material = Enum.Material.Metal,
		collide = false,
		attrs = { SwitchId = id },
	})
	newPart(m, "TargetBack", cframe * CFrame.new(0, 0, 1.4) * diamond, V(2.6, 2.6, 0.6), {
		color = PALETTE.Hazard,
		material = Enum.Material.Neon,
		collide = false,
		shadow = false,
		attrs = { SwitchId = id },
	})
	local light = Instance.new("PointLight")
	light.Name = "SwitchLight"
	light.Color = PALETTE.Hazard
	light.Range = 14
	light.Brightness = 2.5
	light.Parent = target
	billboard(target, "⚡ " .. label, PALETTE.Hazard, V(0, 3, 0), 110)
	m.PrimaryPart = target
	m:SetAttribute("SwitchId", id)
	m.Parent = ctx.switches
end

local function buildPlatform(ctx: Ctx)
	local g, c = ctx.gameplay, ctx.cosmetic
	local half = Layout.PlatformHalfLength
	local z0, z1 = Layout.PlatformMinZ, Layout.PlatformMaxZ
	local zc = (z0 + z1) / 2

	-- Platform slab (3 thick: the arch openings below are 7 studs, like the StoneArch module)
	box(g, "PlatformDeck", V(-half, 19, z0), V(half, 22, z1), withAttrs(STONE, { Skin = "PavingTile" }))
	-- Embankment with the track bed and the parked train car (behind the north railing)
	box(g, "TrackEmbankment", V(-76, -3, z1), V(76, 22, 60), STONE)
	box(c, "TrackRailNorth", V(-76, 22, 53.25), V(76, 22.5, 53.75), cosmetic(PALETTE.Metal, Enum.Material.Metal))
	box(c, "TrackRailSouth", V(-76, 22, 48.25), V(76, 22.5, 48.75), cosmetic(PALETTE.Metal, Enum.Material.Metal))
	local car = newPart(g, "TrainCar", CFrame.new(0, 27.5, 51), V(30, 10, 10), {
		color = PALETTE.Car,
		material = Enum.Material.SmoothPlastic,
		attrs = { Skin = "SubwayCarShell", SkinTint = PALETTE.CarLight },
	})
	detail(car, "CarWindows", CFrame.new(0, 29, 45.95), V(24, 2.6, 0.2), cosmetic(Color3.fromRGB(30, 50, 60), Enum.Material.Glass, 0.2))
	detail(car, "CarStrip", CFrame.new(0, 26.4, 45.92), V(28, 0.3, 0.15), cosmetic(PALETTE.CarLight, Enum.Material.Neon))
	pointLight(car, PALETTE.CarLight, 26, 1.2)
	box(g, "PlatformRailNorth", V(-half, 22, z1 - 0.4), V(half, 25.5, z1), RAIL)
	box(g, "PlatformBoundary", V(-half, 25.5, z1 - 0.4), V(half, 60, z1), BOUNDARY)

	-- South railing with breaks: the exposed crossings overlooking the Core
	for i, run in { { -64, -50 }, { -46, -30 }, { -26, -12 }, { 12, 26 }, { 30, 46 }, { 50, 64 } } do
		box(g, "PlatformRailS" .. i, V(run[1], 22, z0), V(run[2], 25.5, z0 + 0.4), RAIL)
	end

	-- Stone arch piers under the platform (every 8 studs on the plazas, one big span over the canal)
	for _, side in { 1, -1 } do
		local tag = if side == 1 then "Teal" else "Amber"
		for x = -64, -16, 8 do
			for _, zz in { { z0, z0 + 2 }, { z1 - 2, z1 } } do
				box(g, "ArchPier" .. tag, mirror(V(x - 1.5, 12, zz[1]), side), mirror(V(x + 1.5, 19, zz[2]), side), STONE)
			end
		end
		box(c, "ArcadeSouth" .. tag, mirror(V(-64, 12, z0 - 0.6), side), mirror(V(-16, 22, z0 + 1.4), side), withAttrs(cosmetic(PALETTE.Stone, Enum.Material.Limestone, 1), { Skin = "StoneArch" }))
		-- Canal span piers stand on the canal walks
		box(g, "CanalPier" .. tag, mirror(V(-16, -3, z0), side), mirror(V(-10, 19, z1), side), STONE)
		ramp(g, "PlatformRamp" .. tag, mirror(V(-86, 12, zc), side), mirror(V(-half, 22, zc), side), 8, 1, withAttrs(STONE, { Skin = "PavingTile" }))
		sign(c, "SignPlatform" .. tag, mirror(V(-82, 18, zc - 4.6), side), V(0, 0, -1), Vector2.new(8, 2.2), "U ↑ PLATFORM", PALETTE.Trim)
	end
	box(c, "ArcadeCanal", V(-16, -3, z0 - 0.6), V(16, 22, z0 + 1.4), withAttrs(cosmetic(PALETTE.Stone, Enum.Material.Limestone, 1), { Skin = "StoneArch", SkinMode = "Fit" }))
	-- Cascade from the viaduct into the canal: water that reads from the station terraces
	box(c, "Cascade", V(-10, 0, z0 + 0.4), V(10, 19, z0 + 0.7), cosmetic(Color3.fromRGB(130, 205, 215), Enum.Material.Glass, 0.45))
	box(c, "CascadeFoam", V(-10.5, -0.05, z0 - 1.2), V(10.5, 0.35, z0 + 2), cosmetic(Color3.fromRGB(235, 245, 245), Enum.Material.SmoothPlastic, 0.25))

	-- Shutter gates where the platform crosses the canal edges. Center opening |Z-zc| < 3,
	-- permanent bypass lanes beside it.
	for _, side in { -1, 1 } do
		local tag = if side < 0 then "West" else "East"
		local gx = Layout.GateX * side
		local x0, x1 = gx - 0.5, gx + 0.5
		box(g, "GatePostOuterS" .. tag, V(x0, 22, z0), V(x1, 32, z0 + 0.6), BLUE)
		box(g, "GatePostInnerS" .. tag, V(x0, 22, zc - 4), V(x1, 32, zc - 3), BLUE)
		box(g, "GatePostInnerN" .. tag, V(x0, 22, zc + 3), V(x1, 32, zc + 4), BLUE)
		box(g, "GatePostOuterN" .. tag, V(x0, 22, z1 - 0.6), V(x1, 32, z1), BLUE)
		box(g, "GateHeader" .. tag, V(x0, 32, z0), V(x1, 33.5, z1), BLUE)
		box(g, "ShutterHousing" .. tag, V(gx - 1, 33.5, zc - 4), V(gx + 1, 44, zc + 4), STONE)
		box(c, "HousingBand" .. tag, V(gx - 1.05, 34, zc - 4.05), V(gx + 1.05, 34.6, zc + 4.05), cosmetic(PALETTE.Hazard, Enum.Material.SmoothPlastic))
		box(c, "GateGlowS" .. tag, V(x0, 22, zc - 3.05), V(x1, 32, zc - 2.9), NEON_HAZARD)
		box(c, "GateGlowN" .. tag, V(x0, 22, zc + 2.9), V(x1, 32, zc + 3.05), NEON_HAZARD)

		local shutter = Instance.new("Model")
		shutter.Name = "Shutter" .. tag
		local panel = newPart(shutter, "Collision", CFrame.new(gx, 27, zc) * CFrame.Angles(0, math.pi / 2, 0), V(6, Layout.ShutterHeight, 0.8), {
			color = PALETTE.Metal,
			material = Enum.Material.Metal,
			attrs = { Skin = "ShutterSkin", SkinTint = PALETTE.Hazard },
		})
		newPart(shutter, "EdgeBottom", CFrame.new(gx, 22.2, zc) * CFrame.Angles(0, math.pi / 2, 0), V(6, 0.4, 0.9), NEON_HAZARD)
		shutter.PrimaryPart = panel
		shutter:SetAttribute("StowOffset", V(0, Layout.ShutterStowRise, 0))
		shutter:SetAttribute("Side", tag)
		shutter.Parent = ctx.dynamic
	end

	-- Signal gantry at the platform's center; the shutter switch hangs between two lamps
	box(g, "GantryBeam", V(-0.6, 33, z0 - 2), V(0.6, 34.2, z1 + 2), BLUE)
	box(g, "GantryPostS", V(-0.4, Layout.CanalBedY, z0 - 1.4), V(0.4, 33, z0 - 0.6), BLUE)
	box(g, "GantryPostN", V(-0.4, 22, z1 + 0.6), V(0.4, 33, z1 + 1.4), BLUE)
	for _, z in { zc - 4, zc + 4 } do
		local lamp = newPart(c, "SignalLamp", CFrame.lookAt(V(0, 30.6, z), V(1, 30.6, z)), V(2, 4, 1.5), {
			color = PALETTE.Dark,
			material = Enum.Material.SmoothPlastic,
			collide = false,
			query = false,
			attrs = { Skin = "SignalLamp", SkinTint = PALETTE.Hazard },
		})
		for i = -1, 1 do
			detail(lamp, "Lens", lamp.CFrame * CFrame.new(0, i * 1.15, -0.78), V(0.9, 0.9, 0.1), NEON_HAZARD)
		end
	end
end

local function buildHalf(ctx: Ctx, side: number)
	-- side = 1 builds Teal (-X); side = -1 mirrors to Amber (+X)
	local g, c, o = ctx.gameplay, ctx.cosmetic, ctx.objective
	local teamName = if side == 1 then "Teal" else "Amber"
	local team = Config.Teams[teamName]
	local toMid = V(side, 0, 0)

	local function sb(parent: Instance, name: string, a: Vector3, b: Vector3, props: Props?): Part
		return box(parent, name .. teamName, mirror(a, side), mirror(b, side), props)
	end

	-- Plaza (terracotta paving) and the canal wall below its edge
	sb(g, "Plaza", V(-90, 10, -60), V(-16, 12, 60), PAVING)
	sb(g, "CanalWall", V(-17, -3, -60), V(-16, 10, 44), STONE_SKIN)
	sb(c, "PipesCanalS", V(-16, 4.5, -44), V(-15.2, 7.5, -12), PIPES)
	sb(c, "PipesCanalN", V(-16, 4.5, 11), V(-15.2, 7.5, 24), PIPES)

	-- Lower route: a plaza-level landing, then a ramp down onto the canal walk
	sb(g, "CanalLanding", V(-16, 10, -58), V(-11, 12, -50), PAVING)
	ramp(g, "CanalRamp" .. teamName, mirror(V(-13.5, 0, -22), side), mirror(V(-13.5, 12, -50), side), 5, 1, WALK)
	sb(g, "CanalLandingRail", V(-16, 12, -58.4), V(-11, 15.5, -58), RAIL)
	sb(g, "CanalRampRail", V(-11.4, 12, -58), V(-11, 15.5, -50), RAIL)
	sign(c, "SignCanal" .. teamName, mirror(V(-18.5, 18, -54), side), toMid * -1, Vector2.new(8, 2.2), "L ↓ CANAL WALK", PALETTE.Trim)

	-- Plaza edge railings (open at the bridge, the canal landing, and the platform piers)
	sb(g, "EdgeRailSouth", V(-16.4, 12, -50), V(-16, 15.5, -8.6), RAIL)
	sb(g, "EdgeRailNorth", V(-16.4, 12, 8.6), V(-16, 15.5, 26), RAIL)

	-- Compact station entrance (spawn courtyard) on a terrace 4 studs above the plaza, so the
	-- exits overlook mid. Stone walls, two screened exits, wide steps down, awnings only.
	local T = Layout.TerraceY
	local rise = T - 12
	sb(g, "Terrace", V(-90, 12, -20), V(-66, T, 20), PAVING)
	ramp(g, "TerraceSteps" .. teamName, mirror(V(-56, 12, 0), side), mirror(V(-66, T, 0), side), 40, 1, PAVING)
	sb(g, "TerraceRailN", V(-90, T, 20), V(-56, T + 3.5, 20.4), RAIL)
	sb(g, "TerraceRailS", V(-90, T, -20.4), V(-56, T + 3.5, -20), RAIL)
	sb(g, "StationFrontA", V(-75, T, -16), V(-74, T + 10, -14), STONE_SKIN)
	sb(g, "StationFrontB", V(-75, T, -8), V(-74, T + 10, 8), STONE_SKIN)
	sb(g, "StationFrontC", V(-75, T, 14), V(-74, T + 10, 16), STONE_SKIN)
	sb(g, "StationSideN", V(-90, T, 16), V(-74, T + 10, 17), STONE_SKIN)
	sb(g, "StationSideS", V(-90, T, -17), V(-74, T + 10, -16), STONE_SKIN)
	sb(g, "ScreenN", V(-70, T, 3), V(-69, T + 7, 19), STONE_SKIN)
	sb(g, "ScreenS", V(-70, T, -19), V(-69, T + 7, -3), STONE_SKIN)
	oriented(g, "SpawnCanopy" .. teamName, mirror(V(-82, 21.25 + rise, 0), side), toMid, V(16, 1.5, 12), {
		color = PALETTE.Blue,
		material = Enum.Material.Metal,
		attrs = { Skin = "Awning", SkinTint = PALETTE.Warm },
	})
	for _, z in { -11, 11 } do
		oriented(g, "ExitAwning" .. teamName, mirror(V(-71.5, 20.25 + rise, z), side), toMid, V(10, 1.5, 5), {
			color = PALETTE.Blue,
			material = Enum.Material.Metal,
			attrs = { Skin = "Awning", SkinTint = PALETTE.Warm },
		})
	end
	for _, p in { V(-89, T, -7), V(-89, T, 7), V(-75.5, T, -7), V(-75.5, T, 7) } do
		sb(g, "CanopyPost", p + V(-0.3, 0, -0.3), p + V(0.3, 8.5, 0.3), BLUE)
	end
	local glow = sb(c, "StationLight", V(-86, 20.2 + rise, -1), V(-78, 20.5 + rise, 1), cosmetic(team.Color, Enum.Material.Neon))
	pointLight(glow, team.Color, 18, 1.2)
	for i, p in { V(-86, T + 0.5, -6), V(-86, T + 0.5, 6), V(-80, T + 0.5, -6), V(-80, T + 0.5, 6) } do
		local spawn = Instance.new("SpawnLocation")
		spawn.Name = teamName .. "Spawn" .. i
		spawn.Anchored = true
		spawn.Size = V(5, 1, 5)
		spawn.CFrame = CFrame.new(mirror(p, side))
		spawn.TeamColor = BrickColor.new(team.BrickColor)
		spawn.Neutral = false
		spawn.AllowTeamChangeOnTouch = false
		spawn.Duration = Config.Match.SpawnShieldSeconds
		spawn.Material = Enum.Material.SmoothPlastic
		spawn.Color = team.Dim
		spawn.TopSurface = Enum.SurfaceType.Smooth
		spawn.Parent = ctx.spawns
	end

	-- Team identity: tinted zone, stripe, letter + shape signs
	sb(c, "TeamZone", V(-90, T, -20), V(-66, T + 0.06, 20), cosmetic(team.Color, Enum.Material.SmoothPlastic, 0.82))
	sb(c, "TeamStripe", V(-73.95, T + 9.2, -16), V(-73.85, T + 9.6, 16), cosmetic(team.Color, Enum.Material.Neon))
	sign(c, "SignTeam" .. teamName, mirror(V(-73.85, T + 5.5, 0), side), toMid, Vector2.new(13, 3.6), team.Symbol .. " " .. string.upper(teamName) .. " STATION", team.Color, team.Dim)

	-- Wayfinding from each exit: a sign on the screen pointing the way round, and a glowing
	-- dashed floor line from the door to the open plaza in front of the deposit pad.
	local up = V(0, 1, 0)
	local right = toMid:Cross(up)
	for _, z in { 11, -11 } do
		local route = V(0, 0, if z > 0 then -1 else 1) -- go round the screen toward the center line
		local arrow = if route:Dot(right) > 0 then "▶" else "◀"
		local text = if arrow == "▶" then "CORE ◈ MID  ▶" else "◀  CORE ◈ MID"
		sign(c, "SignWayfinding" .. teamName, mirror(V(-70.12, T + 4.5, z), side), toMid * -1, Vector2.new(9, 2.4), text, team.Color, PALETTE.Dark)
		for i = 0, 3 do
			local dz = z + route.Z * (2 + i * 2.6)
			sb(c, "WayDash", V(-72.3, T + 0.06, dz - 0.7), V(-71.7, T + 0.12, dz + 0.7), cosmetic(team.Color, Enum.Material.Neon))
		end
		for i = 0, 1 do
			local x = -68 + i * 2.5
			local lz = if z > 0 then 1.2 else -1.2
			sb(c, "WayDash", V(x - 0.8, T + 0.06, lz - 0.3), V(x + 0.8, T + 0.12, lz + 0.3), cosmetic(team.Color, Enum.Material.Neon))
		end
	end

	-- Protected-side deposit pad in front of the station
	local padPos = mirror(Layout.DepositCenter, side)
	local pad = newPart(o, "Deposit" .. teamName, CFrame.new(padPos) * CFrame.Angles(0, 0, rad(90)), V(0.3, Layout.DepositRadius * 2, Layout.DepositRadius * 2), {
		shape = Enum.PartType.Cylinder,
		color = team.Color,
		material = Enum.Material.Neon,
		transparency = 0.25,
		collide = false,
		query = false,
		shadow = false,
		attrs = { Team = teamName },
	})
	pointLight(pad, team.Color, 18, 2)
	billboard(pad, team.Symbol .. " " .. string.upper(teamName) .. " DEPOSIT", team.Color, V(0, 6, 0), 70)
	floorSymbol(c, "DepositSymbol" .. teamName, padPos + V(0, 0.2, 0), 7, team.Symbol, team.Dim)
	newPart(c, "DepositBeam" .. teamName, CFrame.new(padPos + V(0, 5, 0)) * CFrame.Angles(0, 0, rad(90)), V(10, 0.8, 0.8), {
		shape = Enum.PartType.Cylinder,
		color = team.Color,
		material = Enum.Material.Neon,
		transparency = 0.88,
		collide = false,
		query = false,
		shadow = false,
	})

	-- Planters and ticket kiosks break the long sightlines; the spawn -> Core view stays open
	local function planter(name: string, center: Vector3, alongZ: boolean)
		local pos = mirror(center, side)
		oriented(g, name .. teamName, pos, if alongZ then V(1, 0, 0) else V(0, 0, -1), V(8, 3, 3), {
			color = PALETTE.Stone,
			material = Enum.Material.Limestone,
			attrs = { Skin = "Planter" },
		})
	end
	planter("PlanterMid", V(-40, 13.5, -1), true)
	planter("PlanterPadN", V(-62, 13.5, 24), false)
	planter("PlanterPadS", V(-62, 13.5, -24), false)
	planter("PlanterSouth", V(-30, 13.5, -36), false)
	planter("PlanterEdge", V(-24, 13.5, -20), true)
	local function kiosk(name: string, center: Vector3)
		oriented(g, name .. teamName, mirror(center, side), toMid, V(3, 7, 3), {
			color = PALETTE.Blue,
			material = Enum.Material.Metal,
			attrs = { Skin = "TicketKiosk", SkinTint = team.Color },
		})
	end
	kiosk("KioskNorth", V(-50, 15.5, 20))
	kiosk("KioskSouth", V(-50, 15.5, -16))
	kiosk("KioskBridge", V(-30, 15.5, -6.5))
	kiosk("KioskPlatform", V(-36, 15.5, 22))

	for _, p in { V(-24, 12, 22), V(-24, 12, -24), V(-56, 12, 34), V(-56, 12, -40), V(-70, 12, 30), V(-19, 12, -44) } do
		lampPost(c, mirror(p, side))
	end

	-- Stone liners on the boundary walls (skin carriers)
	sb(c, "LinerNorthCorner", V(-90, 12, 59.4), V(-76, 24, 60.4), LINER)
	sb(c, "LinerSouth", V(-90, 12, -60.4), V(-17, 24, -59.4), LINER)
	sb(c, "LinerWest", V(-90.6, 12, -59.4), V(-89.6, 24, 59.4), LINER)
end

local function buildKitReference(ctx: Ctx)
	local r = ctx.kitref
	box(r, "ReferenceFloor", V(-124, -1, -10), V(-94, 0, 10), WALK)
	local ref = newPart(r, "ReferenceWall", CFrame.new(-114, 6, 0), V(8, 12, 1), {
		color = PALETTE.StoneDark,
		material = Enum.Material.SmoothPlastic,
		attrs = { ExpectedModule = "WallPanel" },
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 30
	gui.LightInfluence = 0
	textLabel(gui, "REFERENCE WALL\n8 × 12 × 1 studs\nfront = this face (−Z)\norigin = bottom center", PALETTE.Trim)
	gui.Parent = ref
	newPart(r, "ReferencePivot", CFrame.new(-114, 0, 0), V(0.6, 0.6, 0.6), {
		shape = Enum.PartType.Ball,
		color = PALETTE.Hazard,
		material = Enum.Material.Neon,
		collide = false,
		query = false,
	})
	newPart(r, "ImportSlot", CFrame.new(-102, 6, 0), V(8, 12, 1), {
		color = PALETTE.Hazard,
		material = Enum.Material.SmoothPlastic,
		transparency = 0.85,
		collide = false,
		query = false,
		attrs = { Skin = "WallPanel", SkinMode = "Fit" },
	})
end

----------------------------------------------------------------------------------------
-- Public API
----------------------------------------------------------------------------------------

local function removeDefaults(parent: Instance)
	if parent ~= workspace then
		return
	end
	local baseplate = workspace:FindFirstChild("Baseplate")
	if baseplate and baseplate:IsA("Part") then
		baseplate:Destroy()
	end
	local spawn = workspace:FindFirstChild("SpawnLocation")
	if spawn and spawn:IsA("SpawnLocation") and spawn.Neutral then
		spawn:Destroy()
	end
end

function Graybox.build(parent: Instance, options: BuildOptions?): Model
	local opts: BuildOptions = options or {}
	local existing = parent:FindFirstChild(Layout.MapName)
	if existing then
		if opts.replace then
			existing:Destroy()
		elseif existing:IsA("Model") then
			return existing
		end
	end
	if opts.removeDefaults ~= false then
		removeDefaults(parent)
	end

	local model = Instance.new("Model")
	model.Name = Layout.MapName
	local ctx: Ctx = {
		model = model,
		gameplay = folder(model, "Gameplay"),
		dynamic = folder(model, "Dynamic"),
		switches = folder(model, "Switches"),
		objective = folder(model, "Objective"),
		spawns = folder(model, "Spawns"),
		cosmetic = folder(model, "Cosmetic"),
		kitref = folder(model, "KitReference"),
	}

	buildShell(ctx)
	buildCenter(ctx)
	buildPlatform(ctx)
	buildHalf(ctx, 1)
	buildHalf(ctx, -1)
	buildKitReference(ctx)
	-- Bridge switch on the signal booth roof; shutter switch on the platform gantry.
	buildSwitch(ctx, "BridgeSwitch", "Bridge", CFrame.lookAt(V(0, 22.6, 19), V(1, 22.6, 19)), "BRIDGE")
	local zc = (Layout.PlatformMinZ + Layout.PlatformMaxZ) / 2
	buildSwitch(ctx, "ShutterSwitch", "Shutter", CFrame.lookAt(V(0, 29.8, zc), V(1, 29.8, zc)), "SHUTTER")

	model.WorldPivot = CFrame.new()
	model:SetAttribute("CrosswireMapVersion", 2)
	model.Parent = parent

	if opts.lighting ~= false then
		LightingPreset.apply()
	end
	return model
end

return Graybox
