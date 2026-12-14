--!strict
-- BLACKLINE HQ (docs/blackline/FLOW_SPEC.md, "HQ"). A Studio-parts room far above the arenas,
-- centred at about (0, 600, 0). The server builds it at startup when Workspace.BlacklineHQ is
-- missing; a copy baked into the place (HQBuilder.build(workspace, { replace = true }) from the
-- command bar) is kept and only the command-table interface is added when it is missing.
--
-- Layout (top view, the player side of the command table is -Z; the lobby is X -48..48 and the
-- shop wing, Map/HQShopWing.luau, is X 50..114 through a 34-stud opening in the east wall):
--
--             X=-48                                            X=+48       X=+114
--   Z=+40  ┌──────────── BLACKLINE wordmark wall ────────────┬────────────────┐
--          │  lockers                               lockers  │  SHOP WING     │
--   Z=+28  │                                                 ╵  racks, NEW    │
--          │                                                    DROPS, lounge,│
--   Z=+8   │              [ COMMAND TABLE ]                     mannequins,   │
--          │         LOADOUT (-X)     DEPLOY (+X)            ╷  big windows   │
--   Z=-6   │                                                 │                │
--   Z=-28  │        HQSpawn  HQSpawn  HQSpawn  HQSpawn       │  CHECKOUT,     │
--   Z=-34  │                 OpeningCamera                   │  DESIGN STUDIO │
--   Z=-40  └─────────────────────────────────────────────────┴────────────────┘
--
-- Shop wing (Model "ShopWing", built by HQShopWing.ensure from ensureExtras, so a baked HQ gets it
-- too): replaces Shell.WallEast with WallEastSouth / WallEastNorth / WallEastHeader around the opening
-- (Z -6..+28, 21 tall) and removes the east pillars at Z 0 / 16 and the decorative lockers in that
-- span. DesignShop prompts (HQAction "DesignShop") sit on its checkout counter and two podiums; they
-- show up in Refs.allPrompts, and SessionSystem ignores the action (the client opens the shop).
--
-- Contents
--   HQSpawn          plain Parts (not SpawnLocations, so they never steal team spawns); TeamSystem
--                    pivots HQ characters onto them (HQBuilder.spawnCFrame)
--   OpeningCamera    Part whose CFrame is the establishing shot (table + wordmark wall)
--   TableCamera      Part at the command table's CameraCenter socket, looking at the centre screen
--   CommandTable     Model: the imported ReplicatedStorage.BlacklineAssets.HQ.command_table (or a
--                    Studio-parts stand-in with the same proportions), invisible collision boxes,
--                    three SurfaceGui carriers (Screen_Center / Screen_Deploy / Screen_Loadout) and
--                    two ProximityPrompts (attribute HQAction = "Deploy" | "Loadout")
--
-- Command table import (rig.json, contract section 2): Blender (x, y, z) -> Roblox (-x, z, y) for
-- positions and directions. The importer baked the screen tilts into the vertices, so the
-- SurfaceGuis go on thin invisible carrier Parts built from the rig's "screens" block:
--   carrier local CFrame = CFrame.fromMatrix(center + normal * 0.02, -right, up)  (LookVector = normal)
-- World CFrame = table pivot (bottom-centre, checked against the rig bounds) * local CFrame.
--
-- Screen labels (server-updated through HQBuilder.setText unless noted):
--   Center   Header, Title, Clock, Detail, Footer
--   Deploy   Title, Status, Personal (Personal is left to each client: "SEARCHING 0:12")
--   Loadout  Title, Equipped (left to each client: the local player's equipped primary)
--
-- Lighting (EQUIPMENT_SPEC.md section 8: the HQ was too dark). Local lights only, never Lighting:
-- the ceiling lamps run brighter, and an "HQLighting" folder adds a ceiling wash (SurfaceLight),
-- wall washes and a key light over the command table. A baked HQ gets the folder on ensure().
--
-- HQ props (folder "HQProps"), placed when their imported models exist in
-- ReplicatedStorage.BlacklineAssets.HQ (a missing model is skipped, no stand-in):
--   armory_rack   north wall, left    prompt HQAction "Armory" (opens the Armory)
--   locker_bank   north wall, right   prompt HQAction "Locker" (opens the loadout)
--   supply_kiosk  west wall           prompt HQAction "Shop"   (opens the shop; screen reads SHOP)
--   supply_crate  east wall           prompt HQAction "Daily"  (daily supplies; HQBuilder.openCrateLid)
-- Each is placed from its rig.json (blackline/assets/hq/<id>/<id>.rig.json; Blender (x, y, z) ->
-- Roblox (-x, z, y)): pivot at the bounding box's bottom-centre (corrected on import like the
-- command table), invisible collision boxes from the rig, one ProximityPrompt at the rig's prompt
-- socket. Refs.allPrompts lists every HQ prompt (command table and props) for SessionSystem.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local HQShopWing = require(script.Parent.HQShopWing)

local HQBuilder = {}

HQBuilder.NAME = "BlacklineHQ"
HQBuilder.CENTER = Vector3.new(0, 600, 0)
HQBuilder.ACTION_ATTRIBUTE = "HQAction"

export type ScreenName = "Center" | "Deploy" | "Loadout"
export type Refs = {
	model: Model,
	spawns: { BasePart },
	openingCamera: BasePart,
	tableCamera: BasePart?,
	prompts: { [string]: ProximityPrompt }, -- command table prompts by action: "Deploy", "Loadout"
	allPrompts: { ProximityPrompt }, -- every HQ prompt with an HQAction (table and props)
	labels: { [string]: { [string]: TextLabel } }, -- screen -> label name -> label
}

----------------------------------------------------------------------------------------------------
-- Layout and palette (map layout constants, like Map/Layout.luau for Floodline)
----------------------------------------------------------------------------------------------------

local ROOM = {
	width = 96, -- X
	depth = 80, -- Z
	height = 26,
	wall = 2,
}
local TABLE_OFFSET = Vector3.new(0, 0.1, 8) -- table pivot (bottom-centre) from the room centre
local SPAWN_Z = -28
local SPAWN_XS = { -15, -5, 5, 15 }
local SPAWN_HEIGHT = 3.2 -- HumanoidRootPart above the pad top
local OPENING_FROM = Vector3.new(0, 11, -34)
local OPENING_AT = Vector3.new(0, 6, 20)
local SCREEN_PIXELS_PER_STUD = 100
local SCREEN_LIFT = 0.02 -- carrier offset in front of the screen mesh
local CARRIER_THICKNESS = 0.05
local PROMPT_DISTANCE = 7

local COLORS = {
	Floor = Color3.fromRGB(58, 58, 62),
	Wall = Color3.fromRGB(46, 47, 50),
	Ceiling = Color3.fromRGB(30, 31, 34),
	Steel = Color3.fromRGB(52, 54, 58),
	Plate = Color3.fromRGB(80, 82, 86),
	Graphite = Color3.fromRGB(43, 45, 49),
	Dark = Color3.fromRGB(20, 21, 24),
	Screen = Color3.fromRGB(10, 20, 28),
	Text = Color3.fromRGB(242, 238, 230), -- #F2EEE6
	Muted = Color3.fromRGB(170, 174, 182),
	Orange = Color3.fromRGB(255, 122, 26), -- #FF7A1A
	Cyan = Color3.fromRGB(63, 208, 224), -- #3FD0E0
	Lamp = Color3.fromRGB(255, 214, 170),
	LampLight = Color3.fromRGB(255, 196, 140),
	Crate = Color3.fromRGB(104, 86, 62),
	Locker = Color3.fromRGB(62, 66, 72),
}

-- Command table rig (blackline/assets/hq/command_table/command_table.rig.json), Blender space.
type ScreenSpec = { center: Vector3, size: Vector2, normal: Vector3, up: Vector3, right: Vector3 }
local SCREENS: { [string]: ScreenSpec } = {
	Screen_Center = {
		center = Vector3.new(0, 0.85, 5.05),
		size = Vector2.new(6.2, 2.5),
		normal = Vector3.new(0, -0.9397, 0.342),
		up = Vector3.new(0, 0.342, 0.9397),
		right = Vector3.new(1, 0, 0),
	},
	Screen_Deploy = {
		center = Vector3.new(-4.55, -1.05, 4.3),
		size = Vector2.new(2.2, 1.4),
		normal = Vector3.new(0.2531, -0.7791, 0.5736),
		up = Vector3.new(-0.1772, 0.5455, 0.8192),
		right = Vector3.new(0.9511, 0.309, 0),
	},
	Screen_Loadout = {
		center = Vector3.new(4.55, -1.05, 4.3),
		size = Vector2.new(2.2, 1.4),
		normal = Vector3.new(-0.2531, -0.7791, 0.5736),
		up = Vector3.new(0.1772, 0.5455, 0.8192),
		right = Vector3.new(0.9511, -0.309, 0),
	},
}
local SOCKETS = {
	PromptDeploy = Vector3.new(-3.6229, -3.9032, 4.3),
	PromptLoadout = Vector3.new(3.6229, -3.9032, 4.3),
	CameraCenter = Vector3.new(0, -5.258, 7.2731),
	CameraLookAt = Vector3.new(0, 0.85, 5.05),
}
-- Rig bounds: the pivot should be the bottom-centre of these (checked on import).
local RIG_BOUNDS_MIN = Vector3.new(-6.055, -2.605, 0)
local RIG_BOUNDS_MAX = Vector3.new(6.055, 2.5, 6.4373)
local PIVOT_TOLERANCE = 0.25

-- Collision boxes from the rig ("states"[1]."collision"), Blender space, rotation XYZ degrees.
type Box = { name: string, c: Vector3, s: Vector3, r: Vector3, collide: boolean }
local BOXES: { Box } = {
	{ name = "PedestalLeft", c = Vector3.new(-4.9, 0.2, 1.5), s = Vector3.new(2.2, 4.4, 3.0), r = Vector3.zero, collide = true },
	{ name = "PedestalRight", c = Vector3.new(4.9, 0.2, 1.5), s = Vector3.new(2.2, 4.4, 3.0), r = Vector3.zero, collide = true },
	{ name = "Panel", c = Vector3.new(0, 0.9, 1.6), s = Vector3.new(7.6, 0.4, 3.2), r = Vector3.zero, collide = true },
	{ name = "Desk", c = Vector3.new(0, 0, 3.15), s = Vector3.new(12, 5, 0.3), r = Vector3.zero, collide = true },
	{ name = "Housing", c = Vector3.new(0, 1.0004, 4.9953), s = Vector3.new(6.8, 0.37, 3.0), r = Vector3.new(-20, 0, 0), collide = true },
	{ name = "TabletDeploy", c = Vector3.new(-4.5753, -0.9721, 4.2426), s = Vector3.new(2.6, 0.25, 1.8), r = Vector3.new(-35, 0, 18), collide = true },
	{ name = "TabletLoadout", c = Vector3.new(4.5753, -0.9721, 4.2426), s = Vector3.new(2.6, 0.25, 1.8), r = Vector3.new(-35, 0, -18), collide = true },
	{ name = "VisorDeploy", c = Vector3.new(-4.7532, -0.4246, 5.3915), s = Vector3.new(2.6, 0.14, 0.7), r = Vector3.new(-8, 0, 18), collide = false },
	{ name = "VisorLoadout", c = Vector3.new(4.7532, -0.4246, 5.3915), s = Vector3.new(2.6, 0.14, 0.7), r = Vector3.new(-8, 0, -18), collide = false },
}

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

-- Blender (x, y, z) -> Roblox (-x, z, y).
local function conv(v: Vector3): Vector3
	return Vector3.new(-v.X, v.Z, v.Y)
end

-- Blender XYZ Euler (degrees) as a rotation matrix in Blender space: R = Rz * Ry * Rx.
local function blenderRotation(degrees: Vector3): CFrame
	return CFrame.Angles(0, 0, math.rad(degrees.Z)) * CFrame.Angles(0, math.rad(degrees.Y), 0) * CFrame.Angles(math.rad(degrees.X), 0, 0)
end

-- A rig box as a Roblox local CFrame and size: Roblox X = local X, Y = local Z (up), Z = -local Y.
local function boxLocal(box: Box): (CFrame, Vector3)
	local rot = blenderRotation(box.r)
	local ax = conv(rot.XVector)
	local ay = conv(rot.YVector)
	local az = conv(rot.ZVector)
	return CFrame.fromMatrix(conv(box.c), ax, az, -ay), Vector3.new(box.s.X, box.s.Z, box.s.Y)
end

local function screenLocal(spec: ScreenSpec): CFrame
	local normal = conv(spec.normal)
	return CFrame.fromMatrix(conv(spec.center) + normal * SCREEN_LIFT, -conv(spec.right), conv(spec.up))
end

type PartOptions = {
	collide: boolean?,
	transparency: number?,
	shape: Enum.PartType?,
	query: boolean?,
	shadow: boolean?,
}

local function block(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, opts: PartOptions?): Part
	local o: PartOptions = opts or {}
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = if o.collide == nil then true else o.collide
	p.CanQuery = if o.query == nil then p.CanCollide else o.query
	p.CanTouch = false
	p.CastShadow = if o.shadow == nil then true else o.shadow
	p.Transparency = o.transparency or 0
	if o.shape then
		p.Shape = o.shape
	end
	p.Parent = parent
	return p
end

local function marker(parent: Instance, name: string, cf: CFrame): Part
	return block(parent, name, Vector3.new(1, 1, 1), cf, COLORS.Orange, Enum.Material.SmoothPlastic, {
		collide = false,
		query = false,
		transparency = 1,
		shadow = false,
	})
end

local function folder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

type LabelOptions = {
	font: Enum.Font?,
	color: Color3?,
	alignX: Enum.TextXAlignment?,
	maxSize: number?,
	zIndex: number?,
}

local function label(parent: Instance, name: string, text: string, position: UDim2, size: UDim2, opts: LabelOptions?): TextLabel
	local o: LabelOptions = opts or {}
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Position = position
	l.Size = size
	l.Font = o.font or Enum.Font.GothamBold
	l.TextColor3 = o.color or COLORS.Text
	l.TextXAlignment = o.alignX or Enum.TextXAlignment.Left
	l.TextYAlignment = Enum.TextYAlignment.Center
	l.TextScaled = true
	l.Text = text
	l.ZIndex = o.zIndex or 2
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = o.maxSize or 100
	limit.MinTextSize = 6
	limit.Parent = l
	l.Parent = parent
	return l
end

local function icon(parent: Instance, key: string, position: UDim2, size: UDim2)
	local id = Config.Controls.Images.Icons[key]
	if id == nil or id == "" then
		return
	end
	local img = Instance.new("ImageLabel")
	img.Name = "Icon"
	img.BackgroundTransparency = 1
	img.Image = id
	img.ImageColor3 = COLORS.Text
	img.ScaleType = Enum.ScaleType.Fit
	img.Position = position
	img.Size = size
	img.ZIndex = 2
	img.Parent = parent
end

local function surfaceGui(carrier: BasePart, name: string, pixelsPerStud: number): (SurfaceGui, Frame)
	local gui = Instance.new("SurfaceGui")
	gui.Name = name
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = pixelsPerStud
	gui.LightInfluence = 0
	gui.Brightness = 1.6
	gui.MaxDistance = 90
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ClipsDescendants = true
	gui.Parent = carrier
	local root = Instance.new("Frame")
	root.Name = "Root"
	root.Size = UDim2.fromScale(1, 1)
	root.BackgroundColor3 = COLORS.Screen
	root.BackgroundTransparency = 0.04
	root.BorderSizePixel = 0
	root.Parent = gui
	return gui, root
end

local function accentBar(parent: Instance, color: Color3, position: UDim2, size: UDim2)
	local bar = Instance.new("Frame")
	bar.Name = "Accent"
	bar.BackgroundColor3 = color
	bar.BorderSizePixel = 0
	bar.Position = position
	bar.Size = size
	bar.ZIndex = 2
	bar.Parent = parent
end

----------------------------------------------------------------------------------------------------
-- Screens
----------------------------------------------------------------------------------------------------

local function buildCenterScreen(root: Frame)
	accentBar(root, COLORS.Orange, UDim2.fromScale(0, 0), UDim2.new(1, 0, 0, 4))
	label(root, "Header", "BLACKLINE // COMMAND", UDim2.fromScale(0.03, 0.04), UDim2.fromScale(0.6, 0.13), {
		font = Enum.Font.GothamBold,
		color = COLORS.Orange,
	})
	label(root, "Title", "STANDBY", UDim2.fromScale(0.03, 0.2), UDim2.fromScale(0.6, 0.32), {
		font = Enum.Font.GothamBlack,
	})
	label(root, "Clock", "--:--", UDim2.fromScale(0.64, 0.2), UDim2.fromScale(0.33, 0.32), {
		font = Enum.Font.GothamBlack,
		alignX = Enum.TextXAlignment.Right,
	})
	label(root, "Detail", "NO ACTIVE OPERATION", UDim2.fromScale(0.03, 0.56), UDim2.fromScale(0.94, 0.17), {
		font = Enum.Font.GothamBold,
		color = COLORS.Muted,
	})
	label(root, "Footer", "", UDim2.fromScale(0.03, 0.78), UDim2.fromScale(0.94, 0.15), {
		font = Enum.Font.GothamMedium,
		color = COLORS.Cyan,
	})
end

local function buildTabletScreen(root: Frame, title: string, iconKey: string, accent: Color3, lines: { { name: string, text: string, color: Color3 } })
	accentBar(root, accent, UDim2.fromScale(0, 0), UDim2.new(0, 6, 1, 0))
	icon(root, iconKey, UDim2.fromScale(0.07, 0.08), UDim2.fromScale(0.24, 0.38))
	label(root, "Title", title, UDim2.fromScale(0.34, 0.08), UDim2.fromScale(0.63, 0.38), {
		font = Enum.Font.GothamBlack,
	})
	local y = 0.52
	for _, line in lines do
		label(root, line.name, line.text, UDim2.fromScale(0.07, y), UDim2.fromScale(0.9, 0.2), {
			font = Enum.Font.GothamBold,
			color = line.color,
		})
		y += 0.23
	end
end

local function buildScreens(tableRoot: Model, pivot: CFrame)
	local carriers = folder(tableRoot, "ScreenCarriers")
	for name, spec in SCREENS do
		local carrier = block(carriers, name, Vector3.new(spec.size.X, spec.size.Y, CARRIER_THICKNESS), pivot * screenLocal(spec), COLORS.Screen, Enum.Material.SmoothPlastic, {
			collide = false,
			query = false,
			transparency = 1,
			shadow = false,
		})
		local _, root = surfaceGui(carrier, "Display", SCREEN_PIXELS_PER_STUD)
		if name == "Screen_Center" then
			buildCenterScreen(root)
		elseif name == "Screen_Deploy" then
			buildTabletScreen(root, "DEPLOY", "crosshair", COLORS.Orange, {
				{ name = "Status", text = "FIND MATCH", color = COLORS.Text },
				{ name = "Personal", text = "", color = COLORS.Cyan },
			})
		else
			buildTabletScreen(root, "LOADOUT", "rifle", COLORS.Cyan, {
				{ name = "Equipped", text = "CHECK YOUR KIT", color = COLORS.Text },
			})
		end
	end
end

local function buildPrompts(tableRoot: Model, pivot: CFrame)
	local anchor = block(tableRoot, "PromptAnchor", Vector3.new(0.2, 0.2, 0.2), pivot, COLORS.Orange, Enum.Material.SmoothPlastic, {
		collide = false,
		query = false,
		transparency = 1,
		shadow = false,
	})
	local function prompt(socket: Vector3, attachmentName: string, action: string)
		local attachment = Instance.new("Attachment")
		attachment.Name = attachmentName
		attachment.Parent = anchor
		attachment.WorldPosition = (pivot * CFrame.new(conv(socket))).Position
		local p = Instance.new("ProximityPrompt")
		p.Name = action .. "Prompt"
		p.ActionText = action
		p.ObjectText = "Command Table"
		p.MaxActivationDistance = PROMPT_DISTANCE
		p.RequiresLineOfSight = false
		p.HoldDuration = 0
		p.KeyboardKeyCode = Enum.KeyCode.E
		p.GamepadKeyCode = Enum.KeyCode.ButtonX
		p.Style = Enum.ProximityPromptStyle.Default
		p:SetAttribute(HQBuilder.ACTION_ATTRIBUTE, action)
		p.Parent = attachment
	end
	prompt(SOCKETS.PromptDeploy, "PromptDeploy", "Deploy")
	prompt(SOCKETS.PromptLoadout, "PromptLoadout", "Loadout")
end

----------------------------------------------------------------------------------------------------
-- Command table
----------------------------------------------------------------------------------------------------

local function importedTable(): Model?
	local assets = ReplicatedStorage:FindFirstChild("BlacklineAssets")
	local hq = if assets then assets:FindFirstChild("HQ") else nil
	local source = if hq then hq:FindFirstChild("command_table") else nil
	if source and source:IsA("Model") then
		return source
	end
	return nil
end

-- Bottom-centre of the model's parts, in pivot space.
local function measuredBottomCentre(model: Model): Vector3?
	local pivot = model:GetPivot()
	local minV: Vector3? = nil
	local maxV: Vector3? = nil
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			local half = part.Size / 2
			for _, sx in { -1, 1 } do
				for _, sy in { -1, 1 } do
					for _, sz in { -1, 1 } do
						local world = part.CFrame:PointToWorldSpace(Vector3.new(half.X * sx, half.Y * sy, half.Z * sz))
						local p = pivot:PointToObjectSpace(world)
						minV = if minV then minV:Min(p) else p
						maxV = if maxV then maxV:Max(p) else p
					end
				end
			end
		end
	end
	if minV == nil or maxV == nil then
		return nil
	end
	local lo, hi = minV :: Vector3, maxV :: Vector3
	return Vector3.new((lo.X + hi.X) / 2, lo.Y, (lo.Z + hi.Z) / 2)
end

-- The rig's bottom-centre in Roblox pivot space (Blender bounds converted; Z keeps its sign).
local function expectedBottomCentre(): Vector3
	local a, b = conv(RIG_BOUNDS_MIN), conv(RIG_BOUNDS_MAX)
	local lo, hi = a:Min(b), a:Max(b)
	return Vector3.new((lo.X + hi.X) / 2, lo.Y, (lo.Z + hi.Z) / 2)
end

local function placeImported(source: Model, parent: Instance, pivot: CFrame): Model
	local model = source:Clone()
	model.Name = "command_table"
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false -- the rig's collision boxes stand in (see buildCollision)
			d.CanTouch = false
		end
	end
	-- The rig's origin is the bottom-centre; if the import moved the pivot, put it back. The pivot is
	-- rebuilt with the current orientation, so only its position moves. A PrimaryPart owns the pivot
	-- through PivotOffset (WorldPivot is ignored while one is set).
	local measured = measuredBottomCentre(model)
	if measured then
		local drift = measured - expectedBottomCentre()
		if drift.Magnitude > PIVOT_TOLERANCE then
			warn(string.format("[Blackline HQ] command_table pivot is off the bottom-centre by %s; correcting", tostring(drift)))
			local corrected = model:GetPivot() * CFrame.new(drift)
			local primary = model.PrimaryPart
			if primary then
				primary.PivotOffset = primary.CFrame:ToObjectSpace(corrected)
			else
				model.WorldPivot = corrected
			end
		end
	end
	model.Parent = parent
	model:PivotTo(pivot)
	return model
end

-- Studio-parts stand-in with the rig's proportions (desk, centre display, two angled tablets).
local function buildStandIn(parent: Instance, pivot: CFrame): Model
	local model = Instance.new("Model")
	model.Name = "command_table"
	for _, box in BOXES do
		local cf, size = boxLocal(box)
		local isScreenBody = box.name == "Housing" or string.sub(box.name, 1, 6) == "Tablet"
		block(model, box.name, size, pivot * cf, if isScreenBody then COLORS.Dark else COLORS.Graphite, Enum.Material.Metal, {
			collide = box.collide,
		})
	end
	-- Cyan glow strip along the desk's front edge and an orange hazard edge under it.
	local deskFront = pivot * CFrame.new(0, 3.32, -2.45)
	block(model, "Glow", Vector3.new(11.6, 0.08, 0.12), deskFront, COLORS.Cyan, Enum.Material.Neon, { collide = false, shadow = false })
	block(model, "Trim", Vector3.new(12.1, 0.12, 0.14), pivot * CFrame.new(0, 3.0, -2.52), COLORS.Orange, Enum.Material.SmoothPlastic, {
		collide = false,
	})
	model.WorldPivot = pivot
	model.Parent = parent
	return model
end

local function buildCollision(tableRoot: Model, pivot: CFrame)
	local boxes = folder(tableRoot, "Collision")
	for _, box in BOXES do
		if box.collide then
			local cf, size = boxLocal(box)
			block(boxes, box.name, size, pivot * cf, COLORS.Graphite, Enum.Material.Metal, {
				collide = true,
				query = true,
				transparency = 1,
				shadow = false,
			})
		end
	end
end

local function buildTable(hq: Model)
	local pivot = CFrame.new(HQBuilder.CENTER + TABLE_OFFSET)
	local root = Instance.new("Model")
	root.Name = "CommandTable"
	root.Parent = hq
	local source = importedTable()
	if source then
		placeImported(source, root, pivot)
		buildCollision(root, pivot)
	else
		buildStandIn(root, pivot)
	end
	buildScreens(root, pivot)
	buildPrompts(root, pivot)
	local light = Instance.new("PointLight")
	light.Color = COLORS.Cyan
	light.Range = 16
	light.Brightness = 1.2
	light.Shadows = false
	light.Parent = block(root, "TableGlow", Vector3.new(0.2, 0.2, 0.2), pivot * CFrame.new(0, 7, -1), COLORS.Cyan, Enum.Material.SmoothPlastic, {
		collide = false,
		query = false,
		transparency = 1,
		shadow = false,
	})
	root.WorldPivot = pivot
	-- Close-up camera from the rig's CameraCenter socket, aimed at the centre screen.
	local camFrom = (pivot * CFrame.new(conv(SOCKETS.CameraCenter))).Position
	local camAt = (pivot * CFrame.new(conv(SOCKETS.CameraLookAt))).Position
	local existing = hq:FindFirstChild("TableCamera")
	if existing then
		existing:Destroy()
	end
	marker(hq, "TableCamera", CFrame.lookAt(camFrom, camAt))
end

----------------------------------------------------------------------------------------------------
-- Room
----------------------------------------------------------------------------------------------------

local function buildRoom(hq: Model)
	local c = HQBuilder.CENTER
	local shell = folder(hq, "Shell")
	local w, d, h, t = ROOM.width, ROOM.depth, ROOM.height, ROOM.wall

	block(shell, "Floor", Vector3.new(w + 2 * t, 2, d + 2 * t), CFrame.new(c - Vector3.new(0, 1, 0)), COLORS.Floor, Enum.Material.Concrete)
	block(shell, "Ceiling", Vector3.new(w + 2 * t, 2, d + 2 * t), CFrame.new(c + Vector3.new(0, h + 1, 0)), COLORS.Ceiling, Enum.Material.Metal, {
		shadow = true,
	})
	block(shell, "WallNorth", Vector3.new(w + 2 * t, h, t), CFrame.new(c + Vector3.new(0, h / 2, d / 2 + t / 2)), COLORS.Wall, Enum.Material.Concrete)
	block(shell, "WallSouth", Vector3.new(w + 2 * t, h, t), CFrame.new(c + Vector3.new(0, h / 2, -d / 2 - t / 2)), COLORS.Wall, Enum.Material.Concrete)
	block(shell, "WallEast", Vector3.new(t, h, d), CFrame.new(c + Vector3.new(w / 2 + t / 2, h / 2, 0)), COLORS.Wall, Enum.Material.Concrete)
	block(shell, "WallWest", Vector3.new(t, h, d), CFrame.new(c + Vector3.new(-w / 2 - t / 2, h / 2, 0)), COLORS.Wall, Enum.Material.Concrete)

	-- Walkway from the spawn pads to the table, and a plate under the table.
	block(shell, "Walkway", Vector3.new(10, 0.06, 36), CFrame.new(c + Vector3.new(0, 0.03, -12)), COLORS.Plate, Enum.Material.DiamondPlate, {
		collide = false,
	})
	block(shell, "TablePlate", Vector3.new(28, 0.1, 16), CFrame.new(c + Vector3.new(0, 0.05, TABLE_OFFSET.Z)), COLORS.Plate, Enum.Material.DiamondPlate)
	for _, side in { -1, 1 } do
		block(shell, "HazardEdge", Vector3.new(28, 0.12, 0.5), CFrame.new(c + Vector3.new(0, 0.06, TABLE_OFFSET.Z + side * 8.25)), COLORS.Orange, Enum.Material.SmoothPlastic, {
			collide = false,
		})
	end

	-- Pillars with an orange band, and overhead beams.
	local pillars = folder(hq, "Structure")
	for z = -32, 32, 16 do
		for _, side in { -1, 1 } do
			local x = side * (w / 2 - 1.5)
			block(pillars, "Pillar", Vector3.new(3, h, 3), CFrame.new(c + Vector3.new(x, h / 2, z)), COLORS.Steel, Enum.Material.Metal)
			block(pillars, "PillarBand", Vector3.new(3.2, 0.6, 3.2), CFrame.new(c + Vector3.new(x, 3, z)), COLORS.Orange, Enum.Material.SmoothPlastic, {
				collide = false,
			})
		end
		block(pillars, "Beam", Vector3.new(w, 1.5, 1.5), CFrame.new(c + Vector3.new(0, h - 1.5, z)), COLORS.Steel, Enum.Material.Metal, {
			collide = false,
		})
	end

	-- Warm industrial lamps.
	local lamps = folder(hq, "Lamps")
	for _, x in { -22, 0, 22 } do
		for _, z in { -20, 2, 24 } do
			local at = c + Vector3.new(x, h - 0.8, z)
			block(lamps, "LampBody", Vector3.new(6, 0.6, 2), CFrame.new(at), COLORS.Steel, Enum.Material.Metal, { collide = false })
			local glow = block(lamps, "LampGlow", Vector3.new(5.6, 0.1, 1.6), CFrame.new(at - Vector3.new(0, 0.35, 0)), COLORS.Lamp, Enum.Material.Neon, {
				collide = false,
				shadow = false,
			})
			local light = Instance.new("SpotLight")
			light.Face = Enum.NormalId.Bottom
			light.Angle = 110
			light.Range = 52
			light.Brightness = 3.2
			light.Color = COLORS.LampLight
			light.Shadows = x == 0
			light.Parent = glow
		end
	end

	-- Dressing: lockers along the side walls, crate stacks in the corners.
	local props = folder(hq, "Props")
	for z = -14, 26, 5 do
		for _, side in { -1, 1 } do
			local x = side * (w / 2 - 1.6)
			local fromPillar = z % 16
			if math.min(fromPillar, 16 - fromPillar) >= 3.6 then -- leave room for the pillars
				block(props, "Locker", Vector3.new(2.4, 8, 4), CFrame.new(c + Vector3.new(x, 4, z)), COLORS.Locker, Enum.Material.Metal)
			end
		end
	end
	for _, corner in { Vector3.new(-40, 0, -33), Vector3.new(40, 0, -33), Vector3.new(-40, 0, 33), Vector3.new(40, 0, 33) } do
		local base = c + corner
		block(props, "Crate", Vector3.new(4, 4, 4), CFrame.new(base + Vector3.new(0, 2, 0)), COLORS.Crate, Enum.Material.WoodPlanks)
		block(props, "Crate", Vector3.new(4, 4, 4), CFrame.new(base + Vector3.new(4.4, 2, 0.6)) * CFrame.Angles(0, math.rad(8), 0), COLORS.Crate, Enum.Material.WoodPlanks)
		block(props, "Crate", Vector3.new(4, 4, 4), CFrame.new(base + Vector3.new(1.8, 6, 0.2)) * CFrame.Angles(0, math.rad(-6), 0), COLORS.Crate, Enum.Material.WoodPlanks)
	end
end

local function buildWordmark(hq: Model)
	local c = HQBuilder.CENTER
	local z = ROOM.depth / 2 - 0.4
	local wall = folder(hq, "Wordmark")
	-- Identity rotation: the Front face (-Z) looks back into the room.
	local panel = block(wall, "WordmarkPanel", Vector3.new(44, 12, 0.6), CFrame.new(c + Vector3.new(0, 13, z)), COLORS.Dark, Enum.Material.SmoothPlastic)
	for _, dy in { -6.3, 6.3 } do
		block(wall, "WordmarkTrim", Vector3.new(44, 0.25, 0.4), CFrame.new(c + Vector3.new(0, 13 + dy, z - 0.2)), COLORS.Orange, Enum.Material.Neon, {
			collide = false,
			shadow = false,
		})
	end
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Wordmark"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	-- TextScaled stops at 100 px, so a low density lets the letters fill the 44 x 12 stud panel.
	gui.PixelsPerStud = 8
	gui.LightInfluence = 0.2
	gui.Brightness = 1.4
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = panel
	label(gui, "Slash", "//", UDim2.fromScale(0.05, 0.12), UDim2.fromScale(0.14, 0.56), {
		font = Enum.Font.GothamBlack,
		color = COLORS.Orange,
		alignX = Enum.TextXAlignment.Right,
	})
	label(gui, "Name", "BLACKLINE", UDim2.fromScale(0.2, 0.1), UDim2.fromScale(0.75, 0.6), {
		font = Enum.Font.GothamBlack,
	})
	label(gui, "Subtitle", "TACTICAL OPERATIONS COMMAND", UDim2.fromScale(0.21, 0.72), UDim2.fromScale(0.74, 0.16), {
		font = Enum.Font.GothamBold,
		color = COLORS.Orange,
	})
	local wash = Instance.new("SpotLight")
	wash.Face = Enum.NormalId.Front
	wash.Angle = 70
	wash.Range = 18
	wash.Brightness = 1.2
	wash.Color = COLORS.LampLight
	wash.Parent = block(wall, "WordmarkWash", Vector3.new(0.2, 0.2, 0.2), CFrame.lookAt(c + Vector3.new(0, 22, z - 8), c + Vector3.new(0, 13, z)), COLORS.Lamp, Enum.Material.SmoothPlastic, {
		collide = false,
		query = false,
		transparency = 1,
		shadow = false,
	})
end

local function buildSpawns(hq: Model)
	local c = HQBuilder.CENTER
	local pads = folder(hq, "Spawns")
	for _, x in SPAWN_XS do
		local at = c + Vector3.new(x, 0.15, SPAWN_Z)
		-- Facing +Z, toward the command table.
		local pad = block(pads, "HQSpawn", Vector3.new(6, 0.3, 6), CFrame.lookAt(at, at + Vector3.zAxis), COLORS.Graphite, Enum.Material.Metal)
		block(pads, "HQSpawnRing", Vector3.new(0.1, 4.6, 4.6), CFrame.new(at + Vector3.new(0, 0.18, 0)) * CFrame.Angles(0, 0, math.rad(90)), COLORS.Cyan, Enum.Material.Neon, {
			collide = false,
			query = false,
			shape = Enum.PartType.Cylinder,
			shadow = false,
			transparency = 0.35,
		})
		pad:SetAttribute("HQSpawn", true)
	end
end

----------------------------------------------------------------------------------------------------
-- Lighting (local lights only)
----------------------------------------------------------------------------------------------------

local LIGHT = {
	Warm = Color3.fromRGB(255, 226, 196),
	LampBrightness = 3.2,
	LampRange = 52,
	WashBrightness = 1.4,
	WashRange = 30,
	WallBrightness = 1.2,
	WallRange = 26,
	KeyBrightness = 2.4,
	KeyRange = 30,
}

local function lightAnchor(parent: Instance, name: string, cf: CFrame, size: Vector3?): Part
	return block(parent, name, size or Vector3.new(0.2, 0.2, 0.2), cf, LIGHT.Warm, Enum.Material.SmoothPlastic, {
		collide = false,
		query = false,
		transparency = 1,
		shadow = false,
	})
end

local function brightenLamps(hq: Model)
	local lamps = hq:FindFirstChild("Lamps")
	if lamps == nil then
		return
	end
	for _, d in lamps:GetDescendants() do
		if d:IsA("SpotLight") then
			d.Brightness = math.max(d.Brightness, LIGHT.LampBrightness)
			d.Range = math.max(d.Range, LIGHT.LampRange)
		end
	end
end

local function buildLighting(hq: Model)
	if hq:FindFirstChild("HQLighting") then
		return
	end
	local c = HQBuilder.CENTER
	local w, d, h = ROOM.width, ROOM.depth, ROOM.height
	local lights = folder(hq, "HQLighting")
	-- Soft fill over the whole floor from just under the ceiling.
	local wash = lightAnchor(lights, "CeilingWash", CFrame.new(c + Vector3.new(0, h - 2.6, 0)), Vector3.new(w - 6, 0.2, d - 6))
	local surface = Instance.new("SurfaceLight")
	surface.Face = Enum.NormalId.Bottom
	surface.Angle = 90
	surface.Range = LIGHT.WashRange
	surface.Brightness = LIGHT.WashBrightness
	surface.Color = LIGHT.Warm
	surface.Shadows = false
	surface.Parent = wash
	-- Wall washes so the walls, lockers and props read from the spawn pads.
	for _, x in { -30, -10, 10, 30 } do
		for _, z in { -d / 2 + 6, d / 2 - 6 } do
			local point = Instance.new("PointLight")
			point.Range = LIGHT.WallRange
			point.Brightness = LIGHT.WallBrightness
			point.Color = LIGHT.Warm
			point.Shadows = false
			point.Parent = lightAnchor(lights, "WallWash", CFrame.new(c + Vector3.new(x, 7, z)))
		end
	end
	for _, z in { -20, 0, 20 } do
		for _, x in { -w / 2 + 6, w / 2 - 6 } do
			local point = Instance.new("PointLight")
			point.Range = LIGHT.WallRange
			point.Brightness = LIGHT.WallBrightness
			point.Color = LIGHT.Warm
			point.Shadows = false
			point.Parent = lightAnchor(lights, "WallWash", CFrame.new(c + Vector3.new(x, 7, z)))
		end
	end
	-- Key light on the command table.
	local tableAt = c + TABLE_OFFSET
	local key = Instance.new("SpotLight")
	key.Face = Enum.NormalId.Front
	key.Angle = 70
	key.Range = LIGHT.KeyRange
	key.Brightness = LIGHT.KeyBrightness
	key.Color = LIGHT.Warm
	key.Shadows = false
	key.Parent = lightAnchor(lights, "TableKey", CFrame.lookAt(tableAt + Vector3.new(0, 16, -10), tableAt + Vector3.new(0, 2, 0)))
end

----------------------------------------------------------------------------------------------------
-- HQ props (imported models only)
----------------------------------------------------------------------------------------------------

type PropBox = { c: Vector3, s: Vector3, r: Vector3? }
type PropSpec = {
	id: string,
	action: string,
	actionText: string,
	objectText: string,
	boundsMin: Vector3, -- Blender space
	boundsMax: Vector3,
	prompt: Vector3, -- Blender space socket
	boxes: { PropBox },
	glow: Vector3?, -- Blender space point for a cyan PointLight
	screen: ScreenSpec?,
	at: Vector3, -- offset from HQBuilder.CENTER (pivot = bottom-centre on the floor)
	facing: Vector3, -- world direction the prop's front looks
}

-- From blackline/assets/hq/<id>/<id>.rig.json (sockets, bounds, "states"[1].collision).
local PROPS: { PropSpec } = {
	{
		id = "armory_rack",
		action = "Armory",
		actionText = "Armory",
		objectText = "Armory Rack",
		boundsMin = Vector3.new(-4.0, -0.8, 0.0),
		boundsMax = Vector3.new(4.0, 0.75, 7.0),
		prompt = Vector3.new(0.0, -3.75, 4.3),
		boxes = {
			{ c = Vector3.new(0.0, 0.65, 3.5), s = Vector3.new(8.0, 0.2, 7.0) },
			{ c = Vector3.new(0.0, 0.0, 0.6), s = Vector3.new(8.0, 1.5, 1.2) },
			{ c = Vector3.new(0.0, -0.05, 6.7), s = Vector3.new(8.0, 1.4, 0.6) },
			{ c = Vector3.new(-3.88, 0.0, 3.5), s = Vector3.new(0.24, 1.5, 7.0) },
			{ c = Vector3.new(3.88, 0.0, 3.5), s = Vector3.new(0.24, 1.5, 7.0) },
		},
		glow = Vector3.new(0.0, -0.5, 6.3),
		at = Vector3.new(-30, 0, ROOM.depth / 2 - 0.75 - 0.15),
		facing = Vector3.new(0, 0, -1),
	},
	{
		id = "locker_bank",
		action = "Locker",
		actionText = "Loadout",
		objectText = "Locker Bank",
		boundsMin = Vector3.new(-3.0, -1.19, 0.0),
		boundsMax = Vector3.new(3.0, 1.0, 7.0),
		prompt = Vector3.new(0.0, -4.0, 4.3),
		boxes = {
			{ c = Vector3.new(0.0, 0.06, 3.5), s = Vector3.new(6.0, 1.88, 7.0) },
			{ c = Vector3.new(-2.0, -1.04, 3.6), s = Vector3.new(1.86, 0.1, 6.1) },
			{ c = Vector3.new(0.0, -1.04, 3.6), s = Vector3.new(1.86, 0.1, 6.1) },
			{ c = Vector3.new(2.0, -1.04, 3.6), s = Vector3.new(1.86, 0.1, 6.1) },
		},
		glow = Vector3.new(0.0, 0.6, 6.55),
		at = Vector3.new(30, 0, ROOM.depth / 2 - 1.0 - 0.15),
		facing = Vector3.new(0, 0, -1),
	},
	{
		id = "supply_kiosk",
		action = "Shop",
		actionText = "Shop",
		objectText = "Supply Kiosk",
		boundsMin = Vector3.new(-1.5, -1.0, 0.0),
		boundsMax = Vector3.new(1.5, 1.0, 6.4681),
		prompt = Vector3.new(0.0, -4.0, 4.3),
		boxes = {
			{ c = Vector3.new(0.0, 0.0, 0.2), s = Vector3.new(3.0, 2.0, 0.4) },
			{ c = Vector3.new(0.0, 0.15, 2.0), s = Vector3.new(2.3, 1.4, 3.2) },
			{ c = Vector3.new(0.0, -0.4558, 4.506), s = Vector3.new(2.4, 0.35, 2.0), r = Vector3.new(-15, 0, 0) },
		},
		glow = Vector3.new(0.0, -0.7, 3.0),
		screen = {
			center = Vector3.new(0.0, -0.62, 4.55),
			size = Vector2.new(1.9, 1.5),
			normal = Vector3.new(0.0, -0.9659, 0.2588),
			up = Vector3.new(0.0, 0.2588, 0.9659),
			right = Vector3.new(1.0, 0.0, 0.0),
		},
		at = Vector3.new(-ROOM.width / 2 + 1.0 + 0.15, 0, -24),
		facing = Vector3.new(1, 0, 0),
	},
	{
		id = "supply_crate",
		action = "Daily",
		actionText = "Daily Supplies",
		objectText = "Supply Crate",
		boundsMin = Vector3.new(-1.6, -1.08, -0.01),
		boundsMax = Vector3.new(1.6, 1.09, 2.015),
		prompt = Vector3.new(0.0, -4.0, 2.5),
		boxes = {
			{ c = Vector3.new(0.0, 0.0, 0.79), s = Vector3.new(3.0, 2.0, 1.58) },
			{ c = Vector3.new(0.0, 0.0, 1.79), s = Vector3.new(3.04, 2.04, 0.42) },
		},
		glow = Vector3.new(0.0, 0.0, 1.7),
		at = Vector3.new(ROOM.width / 2 - 1.09 - 0.15, 0, -24),
		facing = Vector3.new(-1, 0, 0),
	},
}
-- supply_crate lid (rig "lid" block): hinge pivot, axis, angle and timings.
local CRATE_LID = {
	pivot = Vector3.new(0.0, 1.0, 1.58),
	axis = Vector3.new(-1, 0, 0),
	openAngle = 105,
	openSeconds = 0.6,
	closeSeconds = 0.4,
}

local function hqAsset(id: string): Model?
	local assets = ReplicatedStorage:FindFirstChild("BlacklineAssets")
	local hq = if assets then assets:FindFirstChild("HQ") else nil
	local source = if hq then hq:FindFirstChild(id) else nil
	if source and source:IsA("Model") then
		return source
	end
	return nil
end

-- Clones an imported model so its bottom-centre (from the rig bounds) sits on `pivot`.
local function placeAsset(source: Model, name: string, parent: Instance, pivot: CFrame, boundsMin: Vector3, boundsMax: Vector3): Model
	local model = source:Clone()
	model.Name = name
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false -- the rig's collision boxes stand in
			d.CanTouch = false
			d.CanQuery = false
		end
	end
	local measured = measuredBottomCentre(model)
	if measured then
		local a, b = conv(boundsMin), conv(boundsMax)
		local lo, hi = a:Min(b), a:Max(b)
		local expected = Vector3.new((lo.X + hi.X) / 2, lo.Y, (lo.Z + hi.Z) / 2)
		local drift = measured - expected
		if drift.Magnitude > PIVOT_TOLERANCE then
			local corrected = model:GetPivot() * CFrame.new(drift)
			local primary = model.PrimaryPart
			if primary then
				primary.PivotOffset = primary.CFrame:ToObjectSpace(corrected)
			else
				model.WorldPivot = corrected
			end
		end
	end
	model.Parent = parent
	model:PivotTo(pivot)
	return model
end

local function propBoxLocal(box: PropBox): (CFrame, Vector3)
	return boxLocal({ name = "Box", c = box.c, s = box.s, r = box.r or Vector3.zero, collide = true })
end

local function buildPropScreen(holder: Model, pivot: CFrame, spec: ScreenSpec)
	local carrier = block(holder, "Screen_Shop", Vector3.new(spec.size.X, spec.size.Y, CARRIER_THICKNESS), pivot * screenLocal(spec), COLORS.Screen, Enum.Material.SmoothPlastic, {
		collide = false,
		query = false,
		transparency = 1,
		shadow = false,
	})
	local _, root = surfaceGui(carrier, "Display", SCREEN_PIXELS_PER_STUD)
	accentBar(root, COLORS.Orange, UDim2.fromScale(0, 0), UDim2.new(1, 0, 0, 5))
	icon(root, "bullet", UDim2.fromScale(0.08, 0.14), UDim2.fromScale(0.26, 0.34))
	label(root, "Title", "SHOP", UDim2.fromScale(0.38, 0.12), UDim2.fromScale(0.58, 0.38), { font = Enum.Font.GothamBlack })
	label(root, "Status", "CREDITS ONLY", UDim2.fromScale(0.08, 0.6), UDim2.fromScale(0.86, 0.22), {
		font = Enum.Font.GothamBold,
		color = COLORS.Cyan,
	})
end

local function buildProp(propsFolder: Instance, spec: PropSpec)
	if propsFolder:FindFirstChild(spec.id) then
		return -- already placed
	end
	local source = hqAsset(spec.id)
	if source == nil then
		return -- not imported yet: skipped, no stand-in
	end
	local c = HQBuilder.CENTER
	local at = c + spec.at
	local pivot = CFrame.lookAt(at, at + spec.facing)
	local holder = Instance.new("Model")
	holder.Name = spec.id
	holder:SetAttribute("HQProp", spec.action)
	local ok, err = pcall(placeAsset, source, "Mesh", holder, pivot, spec.boundsMin, spec.boundsMax)
	if not ok then
		warn("[Blackline HQ] could not place " .. spec.id .. ": " .. tostring(err))
		holder:Destroy()
		return
	end
	local collision = folder(holder, "Collision")
	for _, box in spec.boxes do
		local cf, size = propBoxLocal(box)
		block(collision, "Box", size, pivot * cf, COLORS.Graphite, Enum.Material.Metal, {
			collide = true,
			query = true,
			transparency = 1,
			shadow = false,
		})
	end
	local glowAt = spec.glow
	if glowAt then
		local light = Instance.new("PointLight")
		light.Color = COLORS.Cyan
		light.Range = 10
		light.Brightness = 1.2
		light.Shadows = false
		light.Parent = block(holder, "Glow", Vector3.new(0.2, 0.2, 0.2), pivot * CFrame.new(conv(glowAt)), COLORS.Cyan, Enum.Material.SmoothPlastic, {
			collide = false,
			query = false,
			transparency = 1,
			shadow = false,
		})
	end
	local screen = spec.screen
	if screen then
		buildPropScreen(holder, pivot, screen)
	end
	local anchor = block(holder, "PromptAnchor", Vector3.new(0.2, 0.2, 0.2), pivot, COLORS.Orange, Enum.Material.SmoothPlastic, {
		collide = false,
		query = false,
		transparency = 1,
		shadow = false,
	})
	local attachment = Instance.new("Attachment")
	attachment.Name = "Prompt" .. spec.action
	attachment.Parent = anchor
	attachment.WorldPosition = (pivot * CFrame.new(conv(spec.prompt))).Position
	local p = Instance.new("ProximityPrompt")
	p.Name = spec.action .. "Prompt"
	p.ActionText = spec.actionText
	p.ObjectText = spec.objectText
	p.MaxActivationDistance = PROMPT_DISTANCE
	p.RequiresLineOfSight = false
	p.HoldDuration = 0
	p.KeyboardKeyCode = Enum.KeyCode.E
	p.GamepadKeyCode = Enum.KeyCode.ButtonX
	p.Style = Enum.ProximityPromptStyle.Default
	p:SetAttribute(HQBuilder.ACTION_ATTRIBUTE, spec.action)
	p.Parent = attachment
	holder.WorldPivot = pivot
	holder.Parent = propsFolder
end

local function buildProps(hq: Model)
	local existing = hq:FindFirstChild("HQProps")
	local propsFolder: Instance = if existing then existing else folder(hq, "HQProps")
	for _, spec in PROPS do
		buildProp(propsFolder, spec)
	end
end

-- Lighting, props and the shop wing, added to a fresh or a baked HQ (idempotent).
local function ensureExtras(hq: Model)
	brightenLamps(hq)
	local okLights, lightErr = pcall(buildLighting, hq)
	if not okLights then
		warn("[Blackline HQ] lighting: " .. tostring(lightErr))
	end
	local okProps, propErr = pcall(buildProps, hq)
	if not okProps then
		warn("[Blackline HQ] props: " .. tostring(propErr))
	end
	local okWing, wingErr = pcall(HQShopWing.ensure, hq, { center = HQBuilder.CENTER, room = ROOM })
	if not okWing then
		warn("[Blackline HQ] shop wing: " .. tostring(wingErr))
	end
end

-- Crate lid animation state (server-side, so everyone in HQ sees it).
local lidToken = 0
local lidOpenUntil = 0
local lidAnimating = false

local function lidParts(): ({ BasePart }, CFrame?, { [BasePart]: CFrame })
	local hq = workspace:FindFirstChild(HQBuilder.NAME)
	local props = if hq then hq:FindFirstChild("HQProps") else nil
	local crate = if props then props:FindFirstChild("supply_crate") else nil
	local mesh = if crate then crate:FindFirstChild("Mesh") else nil
	local lid = if mesh then mesh:FindFirstChild("Lid", true) else nil
	local parts: { BasePart } = {}
	local closed: { [BasePart]: CFrame } = {}
	if lid == nil or crate == nil or not crate:IsA("Model") then
		return parts, nil, closed
	end
	if lid:IsA("BasePart") then
		table.insert(parts, lid)
	end
	for _, d in lid:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end
	for _, part in parts do
		local stored = part:GetAttribute("ClosedCFrame")
		closed[part] = if typeof(stored) == "CFrame" then stored else part.CFrame
		if typeof(stored) ~= "CFrame" then
			part:SetAttribute("ClosedCFrame", part.CFrame)
		end
	end
	local hinge = (crate :: Model):GetPivot() * CFrame.new(conv(CRATE_LID.pivot))
	return parts, hinge, closed
end

local function setLid(parts: { BasePart }, hinge: CFrame, closed: { [BasePart]: CFrame }, alpha: number)
	local turn = CFrame.fromAxisAngle(conv(CRATE_LID.axis), math.rad(CRATE_LID.openAngle) * alpha)
	local rel = hinge * turn * hinge:Inverse()
	for _, part in parts do
		local base = closed[part]
		if base and part.Parent then
			part.CFrame = rel * base
		end
	end
end

-- Daily supplies prompt: the crate lid lifts, holds and closes. Repeat triggers extend the hold.
function HQBuilder.openCrateLid()
	lidOpenUntil = os.clock() + Config.SessionFlow.CrateLidHoldSeconds
	if lidAnimating then
		return
	end
	local parts, hinge, closed = lidParts()
	if hinge == nil or #parts == 0 then
		return
	end
	local h: CFrame = hinge
	lidAnimating = true
	lidToken += 1
	local token = lidToken
	task.spawn(function()
		local function sweep(from: number, to: number, seconds: number)
			local started = os.clock()
			while token == lidToken do
				local t = math.clamp((os.clock() - started) / math.max(seconds, 0.01), 0, 1)
				local eased = 1 - (1 - t) * (1 - t)
				setLid(parts, h, closed, from + (to - from) * eased)
				if t >= 1 then
					break
				end
				task.wait()
			end
		end
		sweep(0, 1, CRATE_LID.openSeconds)
		while token == lidToken and os.clock() < lidOpenUntil do
			task.wait(0.1)
		end
		sweep(1, 0, CRATE_LID.closeSeconds)
		setLid(parts, h, closed, 0)
		lidAnimating = false
	end)
end

----------------------------------------------------------------------------------------------------
-- Refs
----------------------------------------------------------------------------------------------------

local cached: Refs? = nil

local SCREEN_LABELS: { [string]: { name: ScreenName, labels: { string } } } = {
	Screen_Center = { name = "Center", labels = { "Header", "Title", "Clock", "Detail", "Footer" } },
	Screen_Deploy = { name = "Deploy", labels = { "Title", "Status", "Personal" } },
	Screen_Loadout = { name = "Loadout", labels = { "Title", "Equipped" } },
}

local function collect(hq: Model): Refs?
	local spawns: { BasePart } = {}
	for _, d in hq:GetDescendants() do
		if d:IsA("BasePart") and d.Name == "HQSpawn" then
			table.insert(spawns, d)
		end
	end
	local openingFound = hq:FindFirstChild("OpeningCamera")
	if #spawns == 0 or openingFound == nil or not openingFound:IsA("BasePart") then
		return nil
	end
	local opening = openingFound :: BasePart
	local tableCamera = hq:FindFirstChild("TableCamera")
	local prompts: { [string]: ProximityPrompt } = {}
	local allPrompts: { ProximityPrompt } = {}
	local tableModel = hq:FindFirstChild("CommandTable")
	for _, d in hq:GetDescendants() do
		if d:IsA("ProximityPrompt") then
			local action = d:GetAttribute(HQBuilder.ACTION_ATTRIBUTE)
			if typeof(action) == "string" then
				table.insert(allPrompts, d)
				if tableModel and d:IsDescendantOf(tableModel) then
					prompts[action] = d
				end
			end
		end
	end
	local labels: { [string]: { [string]: TextLabel } } = {}
	local tableRoot = hq:FindFirstChild("CommandTable")
	local carriers = if tableRoot then tableRoot:FindFirstChild("ScreenCarriers") else nil
	for carrierName, info in SCREEN_LABELS do
		local carrier = if carriers then carriers:FindFirstChild(carrierName) else nil
		local gui = if carrier then carrier:FindFirstChild("Display") else nil
		local root = if gui then gui:FindFirstChild("Root") else nil
		local found: { [string]: TextLabel } = {}
		for _, labelName in info.labels do
			local l = if root then root:FindFirstChild(labelName) else nil
			if l and l:IsA("TextLabel") then
				found[labelName] = l
			end
		end
		labels[info.name] = found
	end
	return {
		model = hq,
		spawns = spawns,
		openingCamera = opening,
		tableCamera = if tableCamera and tableCamera:IsA("BasePart") then tableCamera else nil,
		prompts = prompts,
		allPrompts = allPrompts,
		labels = labels,
	}
end

local function interfaceComplete(refs: Refs): boolean
	if refs.prompts.Deploy == nil or refs.prompts.Loadout == nil then
		return false
	end
	for _, info in SCREEN_LABELS do
		local found = refs.labels[info.name]
		for _, labelName in info.labels do
			if found == nil or found[labelName] == nil then
				return false
			end
		end
	end
	return true
end

----------------------------------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------------------------------

-- Builds the whole HQ into `parent` (Workspace normally). Never yields.
function HQBuilder.build(parent: Instance, opts: { replace: boolean? }?): Model
	local existing = parent:FindFirstChild(HQBuilder.NAME)
	if existing then
		if existing:IsA("Model") and not (opts and opts.replace) then
			return existing
		end
		existing:Destroy() -- replaced, or not a Model (a stray Folder would shadow the real HQ)
	end
	local hq = Instance.new("Model")
	hq.Name = HQBuilder.NAME
	buildRoom(hq)
	buildWordmark(hq)
	buildSpawns(hq)
	marker(hq, "OpeningCamera", CFrame.lookAt(HQBuilder.CENTER + OPENING_FROM, HQBuilder.CENTER + OPENING_AT))
	buildTable(hq)
	ensureExtras(hq)
	hq.WorldPivot = CFrame.new(HQBuilder.CENTER)
	pcall(function()
		-- Every client always has the whole HQ (opening camera, prompts) even with streaming on.
		hq.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	end)
	hq.Parent = parent
	cached = nil
	return hq
end

-- The HQ in Workspace, built if missing; a baked copy without the table interface gets one.
-- Never yields.
function HQBuilder.ensure(): Refs
	local c = cached
	if c and c.model.Parent == workspace then
		return c
	end
	local found = workspace:FindFirstChild(HQBuilder.NAME)
	local hq: Model = if found and found:IsA("Model") then found else HQBuilder.build(workspace, { replace = true })
	local refs = collect(hq)
	if refs == nil then
		hq = HQBuilder.build(workspace, { replace = true })
		refs = collect(hq)
	elseif not interfaceComplete(refs) then
		local old = hq:FindFirstChild("CommandTable")
		if old then
			old:Destroy()
		end
		buildTable(hq)
		refs = collect(hq)
	end
	-- A baked HQ gets the brighter lighting and any newly imported props.
	ensureExtras(hq)
	refs = collect(hq)
	assert(refs, "[Blackline HQ] could not build the HQ")
	cached = refs
	return refs
end

-- A spawn CFrame on a random HQ pad (HumanoidRootPart height), facing the command table.
function HQBuilder.spawnCFrame(): CFrame
	local refs = HQBuilder.ensure()
	local pad = refs.spawns[math.random(1, #refs.spawns)]
	local jitter = Vector3.new(math.random(-15, 15) / 10, 0, math.random(-15, 15) / 10)
	return pad.CFrame + Vector3.new(0, pad.Size.Y / 2 + SPAWN_HEIGHT, 0) + jitter
end

-- Sets one screen label's text (and colour) only when it changed, so the replicated GUI isn't
-- rewritten every tick.
function HQBuilder.setText(screen: ScreenName, labelName: string, text: string, color: Color3?)
	local refs = cached or HQBuilder.ensure()
	local labels = refs.labels[screen]
	local l = if labels then labels[labelName] else nil
	if l == nil or l.Parent == nil then
		return
	end
	if l.Text ~= text then
		l.Text = text
	end
	if color and l.TextColor3 ~= color then
		l.TextColor3 = color
	end
end

HQBuilder.Colors = COLORS

return HQBuilder
