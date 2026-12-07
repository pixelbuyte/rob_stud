--!strict
-- MapBuilder: builds Workspace.TideliftRuntime (the whole Milestone 2 graybox) from MapSpec.
-- Owns runtime geometry, prompt anchors, gates, water, the crane rig parts, the pod models, spawn and lighting.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local RigPose = require(Shared:WaitForChild("RigPose"))
local Theme = require(Shared:WaitForChild("Theme"))

type ColorKey = MapSpec.ColorKey

export type CraneRigParts = { root: Model, bridge: BasePart, trolley: BasePart, cable: BasePart, hook: BasePart }

export type GateParts = {
	panel: BasePart, -- "<id>Panel": visible, never collides; the server snaps it at Closed / Open only
	collider: BasePart, -- "<id>Collider": invisible, CanCollide true at build (gates start Closed), never moves
	closedCFrame: CFrame, -- CFrame.new(spec.closedCenter)
	openCFrame: CFrame, -- closedCFrame - Vector3.new(0, spec.travel, 0)
}

export type MapHandles = {
	root: Folder, -- Workspace.TideliftRuntime
	spawn: SpawnLocation,
	prompts: { [string]: ProximityPrompt }, -- keyed by PromptSpec.id
	promptAnchors: { [string]: BasePart }, -- keyed by PromptSpec.id
	targets: { [string]: MapSpec.TargetSpec }, -- keyed by TargetSpec.id
	pods: { [string]: Model }, -- one per MapSpec.PodIds, named by id, PrimaryPart "Base", pivot = bottom centre
	gates: { [string]: GateParts }, -- keyed by GateSpec.id, under folder "Gates"
	water: BasePart, -- Structure/Water (the server never moves it; clients pose it from Snapshot.tide)
	craneRig: CraneRigParts,
}

-- Build detail only. Gameplay tuning lives in GameConfig; layout lives in MapSpec.
local EPSILON = 1e-3
local RAMP_OVERLAP = 0.5 -- extra ramp length so both ends tuck into the floors they join
local RAMP_SIDE_INSET = 0.05 -- side faces sit inside a flush slab's faces (no coplanar z-fight)
local POST_SPACING = 8 -- max studs between rail posts
local POST_WIDTH = 0.5
local BAR_THICKNESS = 0.4
local BAR_TOP_INSET = 0.05 -- top bar sits just under the post tops so no faces coincide
local BAR_END_TUCK = 0.2 -- bars run this far past each end post centre (inside the 0.25 half-width)
local DISC_THICKNESS = 0.1
local DISC_LIFT = 0.05 -- disc centre above the floor
local SIGN_THICKNESS = 0.4
local SIGN_LIFT = 1 -- gap between the floor and the bottom of a sign board
local SIGN_LEG_WIDTH = 0.3
local SIGN_LEG_INSET = 0.6
local SIGN_PIXELS_PER_STUD = 40
local SIGN_TEXT_PADDING = UDim.new(0.08, 0)
local GAUGE_WIDTH = 2
local PROMPT_ANCHOR_SIZE = Vector3.one
local POD_BASE_HEIGHT = 0.6
local POD_LUG_HEIGHT = 0.4
local POD_LUG_WIDTH = 1.6

-- Scene lighting. Colours come from Theme; the rest are named constants.
local LIGHT_CLOCK_TIME = 14.5 -- was 17.8; the first Studio pass looked very dark (tuning log)
local LIGHT_BRIGHTNESS = 2
local LIGHT_ENVIRONMENT_DIFFUSE = 0.5
local ATMOSPHERE_DENSITY = 0.3
local COLOR_CONTRAST = 0.08
local COLOR_SATURATION = -0.1

local MapBuilder = {}

local warnedColorKeys: { [string]: boolean } = {}

local function themeColor(key: ColorKey): Color3
	local value = (Theme :: any)[key]
	if typeof(value) == "Color3" then
		return value
	end
	if not warnedColorKeys[key] then
		warnedColorKeys[key] = true
		warn(string.format("[Tidelift] MapBuilder: Theme has no colour %q; using SurfaceLight", key))
	end
	return Theme.SurfaceLight
end

local function newFolder(name: string, parent: Instance): Folder
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

-- Every map part is anchored. Non-collidable parts are also skipped by raycasts and touch events.
local function newPart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	colorKey: ColorKey,
	material: Enum.Material,
	collide: boolean,
	parent: Instance,
	shape: Enum.PartType?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	if shape then
		part.Shape = shape
	end
	part.Size = size
	part.CFrame = cframe
	part.CanCollide = collide
	part.CanQuery = collide
	part.CanTouch = collide
	part.Color = themeColor(colorKey)
	part.Material = material
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

-- Horizontal unit vector of `vector`, or `fallback` when it has no horizontal component.
local function flatUnit(vector: Vector3, fallback: Vector3): Vector3
	local flat = Vector3.new(vector.X, 0, vector.Z)
	if flat.Magnitude < EPSILON then
		return fallback
	end
	return flat.Unit
end

-- CFrame at the midpoint of a->b. LookVector runs along the line; UpVector leans toward world up.
-- Callers guarantee a and b are more than EPSILON apart.
local function lineFrame(a: Vector3, b: Vector3): CFrame
	local direction = (b - a).Unit
	local up = if math.abs(direction.Y) > 0.99 then Vector3.xAxis else Vector3.yAxis
	local mid = (a + b) / 2
	return CFrame.lookAt(mid, mid + direction, up)
end

-- Snaps the moving crane parts to the pose for `hookPoint` (bottom centre of the hook).
function MapBuilder.placeRig(rig: CraneRigParts, hookPoint: Vector3)
	local pose = RigPose.compute(hookPoint)
	local thickness = MapSpec.CraneRig.cableThickness
	rig.bridge.CFrame = pose.bridge
	rig.trolley.CFrame = pose.trolley
	rig.hook.CFrame = pose.hook
	-- Size before CFrame so the final CFrame is exactly the computed one.
	rig.cable.Size = Vector3.new(thickness, pose.cableLength, thickness)
	rig.cable.CFrame = pose.cable
end

local function buildSlab(spec: MapSpec.SlabSpec, parent: Instance): Part
	local size = Vector3.new(spec.sizeX, spec.depth, spec.sizeZ)
	local center = spec.topCenter - Vector3.new(0, spec.depth / 2, 0)
	local part = newPart(spec.name, size, CFrame.new(center), spec.color, spec.material, spec.collide, parent)
	local transparency = spec.transparency or 0
	part.Transparency = transparency
	if transparency > 0 then
		part.CastShadow = false
	end
	return part
end

-- The top surface contains the from->to line: the part is centred on that line, then moved down by
-- half its thickness along its own UpVector (the ramp's surface normal, which has a positive Y).
local function buildRamp(spec: MapSpec.RampSpec, parent: Instance)
	local length = (spec.to - spec.from).Magnitude
	if length < EPSILON then
		warn(string.format("[Tidelift] MapBuilder: ramp %s has zero length; skipped", spec.name))
		return
	end
	local cframe = lineFrame(spec.from, spec.to) * CFrame.new(0, -spec.thickness / 2, 0)
	newPart(
		spec.name,
		Vector3.new(spec.width - 2 * RAMP_SIDE_INSET, spec.thickness, length + RAMP_OVERLAP),
		cframe,
		spec.color,
		spec.material,
		true,
		parent
	)
end

-- Posts stand upright on the floor line; the top and mid bars follow the line (sloped lines too).
-- `placedPosts` dedupes the shared corner posts of neighbouring rails.
local function buildRail(spec: MapSpec.RailSpec, index: number, parent: Instance, placedPosts: { [string]: boolean })
	local length = (spec.to - spec.from).Magnitude
	if length < EPSILON then
		return
	end
	local prefix = string.format("Rail%02d", index)
	local postSize = Vector3.new(POST_WIDTH, spec.height, POST_WIDTH)
	local segments = math.max(1, math.ceil(length / POST_SPACING))
	for step = 0, segments do
		local point = spec.from:Lerp(spec.to, step / segments)
		local key = string.format("%.2f,%.2f,%.2f", point.X, point.Y, point.Z)
		if not placedPosts[key] then
			placedPosts[key] = true
			newPart(
				prefix .. "Post" .. step,
				postSize,
				CFrame.new(point + Vector3.new(0, spec.height / 2, 0)),
				spec.color,
				Enum.Material.Metal,
				true,
				parent
			)
		end
	end

	local barSize = Vector3.new(BAR_THICKNESS, BAR_THICKNESS, length + 2 * BAR_END_TUCK)
	local bars = {
		{ name = "Top", height = spec.height - BAR_THICKNESS / 2 - BAR_TOP_INSET },
		{ name = "Mid", height = spec.height / 2 },
	}
	for _, bar in bars do
		local lift = Vector3.new(0, bar.height, 0)
		newPart(
			prefix .. bar.name,
			barSize,
			lineFrame(spec.from + lift, spec.to + lift),
			spec.color,
			Enum.Material.Metal,
			true,
			parent
		)
	end
end

-- A cylinder's axis is its local X. Rolling 90 degrees about Z stands the axis up so the disc lies flat.
local function buildDisc(spec: MapSpec.DiscSpec, parent: Instance): Part
	local center = spec.center + Vector3.new(0, DISC_LIFT, 0)
	return newPart(
		spec.name,
		Vector3.new(DISC_THICKNESS, spec.diameter, spec.diameter),
		CFrame.new(center) * CFrame.Angles(0, 0, math.rad(90)),
		spec.color,
		Enum.Material.SmoothPlastic,
		false,
		parent,
		Enum.PartType.Cylinder
	)
end

-- Danger stripes from the seabed up: SignalBad and Text alternate, read without colour as stripes.
local function buildGauge(spec: MapSpec.GaugeSpec, parent: Instance)
	if spec.stripe <= EPSILON or spec.height <= EPSILON then
		warn(string.format("[Tidelift] MapBuilder: gauge %s has no height or stripe; skipped", spec.name))
		return
	end
	local model = Instance.new("Model")
	model.Name = spec.name
	local bottom = 0
	local index = 0
	while bottom < spec.height - EPSILON do
		local stripeHeight = math.min(spec.stripe, spec.height - bottom)
		local colorKey: ColorKey = if index % 2 == 0 then "SignalBad" else "Text"
		newPart(
			string.format("Stripe%02d", index + 1),
			Vector3.new(GAUGE_WIDTH, stripeHeight, GAUGE_WIDTH),
			CFrame.new(spec.base + Vector3.new(0, bottom + stripeHeight / 2, 0)),
			colorKey,
			Enum.Material.SmoothPlastic,
			true,
			model
		)
		bottom += stripeHeight
		index += 1
	end
	model.Parent = parent
end

local function buildBlock(spec: MapSpec.BlockSpec, parent: Instance): Part
	return newPart(spec.name, spec.size, CFrame.new(spec.center), spec.color, spec.material, spec.collide, parent)
end

local function buildCraneRig(parent: Instance): CraneRigParts
	local spec = MapSpec.CraneRig
	local model = Instance.new("Model")
	model.Name = "CraneRig"
	-- CraneView copies these parts on every client, so they must never stream out.
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent

	local function rigPart(name: string, size: Vector3, colorKey: ColorKey): Part
		return newPart(name, size, CFrame.identity, colorKey, Enum.Material.Metal, false, model)
	end

	local bridge = rigPart("Bridge", spec.bridgeSize, "CraneYellow")
	local trolley = rigPart("Trolley", spec.trolleySize, "CraneYellow")
	local cable = rigPart("Cable", Vector3.new(spec.cableThickness, 1, spec.cableThickness), "BaseDark")
	local hook = rigPart("Hook", spec.hookSize, "CraneYellow")

	local hookSocket = Instance.new("Attachment")
	hookSocket.Name = "HookSocket"
	hookSocket.Position = Vector3.new(0, -spec.hookSize.Y / 2, 0)
	hookSocket.Parent = hook

	model.Parent = parent

	local rig: CraneRigParts = { root = model, bridge = bridge, trolley = trolley, cable = cable, hook = hook }
	MapBuilder.placeRig(rig, spec.hookHome)
	return rig
end

-- The pod is built around a bottom-centre pivot at the origin. In pod space -Z is the face side;
-- `facing` turns pod space so the face looks along MapSpec.Pod.faceDirection while the pivot itself
-- stays unrotated (RigPose pivots carry no rotation). The lug top is exactly MapSpec.Pod.size.Y above
-- the pivot, which is where the hook latches.
local function buildPod(parent: Instance, podId: string, socket: Vector3): Model
	local spec = MapSpec.Pod
	local width, height, depth = spec.size.X, spec.size.Y, spec.size.Z
	local shellHeight = math.max(height - POD_BASE_HEIGHT - POD_LUG_HEIGHT, 0.5)

	local model = Instance.new("Model")
	model.Name = podId
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	model:SetAttribute("PodId", podId)

	local facing = CFrame.lookAt(Vector3.zero, flatUnit(spec.faceDirection, -Vector3.zAxis))

	local function podPart(
		name: string,
		size: Vector3,
		offset: CFrame,
		colorKey: ColorKey,
		material: Enum.Material,
		shape: Enum.PartType?
	): Part
		return newPart(name, size, facing * offset, colorKey, material, false, model, shape)
	end

	local base = podPart(
		"Base",
		Vector3.new(width, POD_BASE_HEIGHT, depth),
		CFrame.new(0, POD_BASE_HEIGHT / 2, 0),
		"BaseDark",
		Enum.Material.Metal
	)
	podPart(
		"Shell",
		Vector3.new(width, shellHeight, depth),
		CFrame.new(0, POD_BASE_HEIGHT + shellHeight / 2, 0),
		"PodShell",
		Enum.Material.SmoothPlastic
	)

	-- Face panel stands proud of the shell's -Z side; eyes and mouth stand proud of the panel.
	local panelDepth = 0.2
	local panelHeight = shellHeight * 0.66
	local panelY = POD_BASE_HEIGHT + shellHeight * 0.55
	local panelZ = -depth / 2 - panelDepth / 2 + 0.05 -- sunk 0.05 into the shell
	podPart(
		"Face",
		Vector3.new(width * 0.72, panelHeight, panelDepth),
		CFrame.new(0, panelY, panelZ),
		"PodFace",
		Enum.Material.SmoothPlastic
	)

	local featureDepth = 0.1
	local featureZ = panelZ - panelDepth / 2 - featureDepth / 2 + 0.02 -- sunk 0.02 into the panel
	local eyeDiameter = panelHeight * 0.35
	local eyeTurn = CFrame.Angles(0, math.rad(90), 0) -- cylinder axis (local X) now points out of the face
	for _, side in { -1, 1 } do
		podPart(
			if side > 0 then "EyeRight" else "EyeLeft",
			Vector3.new(featureDepth, eyeDiameter, eyeDiameter),
			CFrame.new(side * width * 0.16, panelY + panelHeight * 0.15, featureZ) * eyeTurn,
			"Accent",
			Enum.Material.SmoothPlastic,
			Enum.PartType.Cylinder
		)
	end
	podPart(
		"Mouth",
		Vector3.new(width * 0.28, 0.2, featureDepth),
		CFrame.new(0, panelY - panelHeight * 0.22, featureZ),
		"Accent",
		Enum.Material.SmoothPlastic
	)

	local lug = podPart(
		"Lug",
		Vector3.new(POD_LUG_WIDTH, POD_LUG_HEIGHT, POD_LUG_WIDTH),
		CFrame.new(0, height - POD_LUG_HEIGHT / 2, 0),
		"CraneYellow",
		Enum.Material.Metal
	)
	local carrySocket = Instance.new("Attachment")
	carrySocket.Name = "CarrySocket"
	carrySocket.Position = Vector3.new(0, POD_LUG_HEIGHT / 2, 0)
	carrySocket.Parent = lug

	-- Pivot = bottom centre, unrotated. With a PrimaryPart the model pivot comes from the PrimaryPart's
	-- PivotOffset, so set that as well as WorldPivot; both describe the same CFrame.
	base.PivotOffset = base.CFrame:ToObjectSpace(CFrame.identity)
	model.PrimaryPart = base
	model.WorldPivot = CFrame.identity
	model.Parent = parent
	model:PivotTo(RigPose.restingPodPivot(socket))
	return model
end

-- A sliding gate: a visible panel that never collides (clients animate it from Snapshot.gates) and an
-- invisible collider that never moves. GateService flips the collider's CanCollide at Closed / Open only.
local function buildGate(spec: MapSpec.GateSpec, parent: Instance): GateParts
	local closedCFrame = CFrame.new(spec.closedCenter)
	local panel =
		newPart(spec.id .. "Panel", spec.panelSize, closedCFrame, spec.color, Enum.Material.Metal, false, parent)
	local collider = newPart(
		spec.id .. "Collider",
		spec.colliderSize,
		closedCFrame,
		"BaseDark",
		Enum.Material.SmoothPlastic,
		true,
		parent
	)
	collider.Transparency = 1
	collider.CastShadow = false
	collider.CanTouch = false
	collider:SetAttribute("GateId", spec.id)
	panel:SetAttribute("GateId", spec.id)
	return {
		panel = panel,
		collider = collider,
		closedCFrame = closedCFrame,
		openCFrame = closedCFrame - Vector3.new(0, spec.travel, 0),
	}
end

local function buildPrompt(spec: MapSpec.PromptSpec, parent: Instance): (BasePart, ProximityPrompt)
	local blockSize = spec.visibleBlock
	local cframe = CFrame.new(spec.position)
	local anchor = if blockSize
		then newPart(spec.id, blockSize, cframe, "CraneYellow", Enum.Material.Metal, true, parent)
		else newPart(
			spec.id,
			PROMPT_ANCHOR_SIZE,
			cframe,
			"CraneYellow",
			Enum.Material.SmoothPlastic,
			false,
			parent
		)
	if not blockSize then
		anchor.Transparency = 1
		anchor.CastShadow = false
	end

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = spec.id
	prompt.ActionText = spec.actionText
	prompt.ObjectText = spec.objectText
	prompt.HoldDuration = spec.holdSeconds
	prompt.MaxActivationDistance = spec.maxDistance
	if spec.keyboardKey then
		prompt.KeyboardKeyCode = spec.keyboardKey
	end
	if spec.gamepadKey then
		prompt.GamepadKeyCode = spec.gamepadKey
	end
	prompt.RequiresLineOfSight = false
	prompt.Parent = anchor
	return anchor, prompt
end

-- A board whose Front face (LookVector) points along `facing`, on two short legs, text on the front.
local function buildSign(spec: MapSpec.SignSpec, parent: Instance)
	local facing = flatUnit(spec.facing, Vector3.zAxis)
	local center = spec.base + Vector3.new(0, SIGN_LIFT + spec.height / 2, 0)
	local board = newPart(
		spec.name,
		Vector3.new(spec.width, spec.height, SIGN_THICKNESS),
		CFrame.lookAt(center, center + facing),
		spec.color,
		Enum.Material.SmoothPlastic,
		true,
		parent
	)

	local legHeight = SIGN_LIFT + 0.1 -- 0.1 tucked into the board
	local legSpread = math.max(spec.width / 2 - SIGN_LEG_INSET, 0)
	local right = board.CFrame.RightVector
	for _, side in { -1, 1 } do
		local legCenter = spec.base + right * (side * legSpread) + Vector3.new(0, legHeight / 2, 0)
		newPart(
			spec.name .. (if side > 0 then "LegRight" else "LegLeft"),
			Vector3.new(SIGN_LEG_WIDTH, legHeight, SIGN_LEG_WIDTH),
			CFrame.lookAt(legCenter, legCenter + facing),
			"BaseDark",
			Enum.Material.Metal,
			true,
			parent
		)
	end

	local gui = Instance.new("SurfaceGui")
	gui.Name = "SignGui"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = SIGN_PIXELS_PER_STUD
	gui.Parent = board

	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Theme.FontHeading
	label.Text = spec.text
	label.TextScaled = true
	label.TextColor3 = themeColor(spec.textColor)
	label.Parent = gui

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = SIGN_TEXT_PADDING
	padding.PaddingBottom = SIGN_TEXT_PADDING
	padding.PaddingLeft = SIGN_TEXT_PADDING
	padding.PaddingRight = SIGN_TEXT_PADDING
	padding.Parent = label
end

-- Spawn pad resting on the floor point (top surface = floor + its height), front facing MapSpec.Spawn.facing.
local function buildSpawn(parent: Instance): SpawnLocation
	local spec = MapSpec.Spawn
	local center = spec.position + Vector3.new(0, spec.size.Y / 2, 0)
	local facing = flatUnit(spec.facing, Vector3.zAxis)

	local spawnLocation = Instance.new("SpawnLocation")
	spawnLocation.Name = "TideliftSpawn"
	spawnLocation.Anchored = true
	spawnLocation.Size = spec.size
	spawnLocation.CFrame = CFrame.lookAt(center, center + facing)
	spawnLocation.Color = Theme.SurfaceLight
	spawnLocation.Material = Enum.Material.Concrete
	spawnLocation.TopSurface = Enum.SurfaceType.Smooth
	spawnLocation.BottomSurface = Enum.SurfaceType.Smooth
	spawnLocation.CanCollide = true
	spawnLocation.Neutral = true
	spawnLocation.Duration = 0
	spawnLocation.Enabled = true
	spawnLocation.Parent = parent
	return spawnLocation
end

-- The default Baseplate template has a SpawnLocation at the origin, which is inside the dock block.
local function disableForeignSpawns(root: Instance, keep: SpawnLocation)
	local disabled: { string } = {}
	for _, descendant in Workspace:GetDescendants() do
		if descendant:IsA("SpawnLocation") and descendant ~= keep and not descendant:IsDescendantOf(root) then
			if descendant.Enabled then
				descendant.Enabled = false
				table.insert(disabled, descendant:GetFullName())
			end
		end
	end
	if #disabled > 0 then
		warn(
			string.format(
				"[Tidelift] MapBuilder disabled SpawnLocation(s) outside %s: %s",
				root.Name,
				table.concat(disabled, ", ")
			)
		)
	end
end

local function warnAboutTemplateBaseplate()
	local baseplate = Workspace:FindFirstChild("Baseplate")
	if baseplate and baseplate:IsA("BasePart") and baseplate.CanCollide then
		warn("[Tidelift] Workspace.Baseplate is still in the place; it can catch fallen players above the seabed")
	end
end

-- Scriptable Lighting properties only (Technology cannot be set from a script).
local function applyLighting()
	Lighting.ClockTime = LIGHT_CLOCK_TIME
	Lighting.Brightness = LIGHT_BRIGHTNESS
	Lighting.Ambient = Theme.LightAmbient
	Lighting.OutdoorAmbient = Theme.LightOutdoorAmbient
	Lighting.EnvironmentDiffuseScale = LIGHT_ENVIRONMENT_DIFFUSE

	if not Lighting:FindFirstChildOfClass("Atmosphere") then
		local atmosphere = Instance.new("Atmosphere")
		atmosphere.Name = "TideliftAtmosphere"
		atmosphere.Density = ATMOSPHERE_DENSITY
		atmosphere.Parent = Lighting
	end
	if not Lighting:FindFirstChildOfClass("ColorCorrectionEffect") then
		local colorCorrection = Instance.new("ColorCorrectionEffect")
		colorCorrection.Name = "TideliftColor"
		colorCorrection.Contrast = COLOR_CONTRAST
		colorCorrection.Saturation = COLOR_SATURATION
		colorCorrection.Parent = Lighting
	end
end

-- Map data errors that would break a run are caught before anything is built.
local function validateSpec(targets: { [string]: MapSpec.TargetSpec }, promptIds: { [string]: boolean })
	if #MapSpec.Layouts == 0 then
		error("[Tidelift] MapBuilder: MapSpec.Layouts is empty")
	end
	for _, layout in MapSpec.Layouts do
		for _, podId in MapSpec.PodIds do
			local targetId = layout.starts[podId]
			if targetId == nil then
				error(string.format("[Tidelift] MapBuilder: layout %s has no start for %s", layout.id, podId))
			end
			local target = targets[targetId]
			if target == nil then
				error(string.format("[Tidelift] MapBuilder: layout %s start target %q missing", layout.id, targetId))
			end
			if target.kind ~= "Pickup" then
				error(string.format("[Tidelift] MapBuilder: layout %s start %q is not a Pickup", layout.id, targetId))
			end
		end
	end
	for _, gate in MapSpec.Gates do
		if not promptIds[gate.promptId] then
			error(string.format("[Tidelift] MapBuilder: gate %s prompt %q has no PromptSpec", gate.id, gate.promptId))
		end
	end
end

-- Destroys any old runtime folder, builds everything from MapSpec and returns the handles.
-- Builds into an unparented folder and parents it once at the end (one replication burst, no yields).
function MapBuilder.build(): MapHandles
	local targets: { [string]: MapSpec.TargetSpec } = {}
	for _, target in MapSpec.Targets do
		targets[target.id] = target
	end
	local promptIds: { [string]: boolean } = {}
	for _, spec in MapSpec.Prompts do
		promptIds[spec.id] = true
	end
	validateSpec(targets, promptIds)

	for _, child in Workspace:GetChildren() do
		if child.Name == MapSpec.RuntimeFolderName then
			child:Destroy()
		end
	end

	local root = Instance.new("Folder")
	root.Name = MapSpec.RuntimeFolderName
	root:SetAttribute("TideliftOwned", true)
	root:SetAttribute("LayoutVersion", MapSpec.LayoutVersion)

	local structureFolder = newFolder("Structure", root)
	local blocksFolder = newFolder("Blocks", root)
	local gatesFolder = newFolder("Gates", root)
	local railsFolder = newFolder("Rails", root)
	local markersFolder = newFolder("Markers", root)
	local craneFolder = newFolder("Crane", root)
	local signsFolder = newFolder("Signs", root)
	local promptsFolder = newFolder("Prompts", root)
	local podsFolder = newFolder("Pods", root)

	local water: BasePart? = nil
	for _, slab in MapSpec.Slabs do
		local part = buildSlab(slab, structureFolder)
		if slab.name == "Water" then
			water = part
		end
	end
	if water == nil then
		error("[Tidelift] MapBuilder: MapSpec.Slabs has no Water slab")
	end
	for _, ramp in MapSpec.Ramps do
		buildRamp(ramp, structureFolder)
	end
	for _, block in MapSpec.Blocks do
		buildBlock(block, blocksFolder)
	end
	local gates: { [string]: GateParts } = {}
	for _, gate in MapSpec.Gates do
		gates[gate.id] = buildGate(gate, gatesFolder)
	end

	local placedPosts: { [string]: boolean } = {}
	for index, rail in MapSpec.Rails do
		buildRail(rail, index, railsFolder, placedPosts)
	end

	for _, disc in MapSpec.Discs do
		buildDisc(disc, markersFolder)
	end
	for _, gauge in MapSpec.Gauges do
		buildGauge(gauge, markersFolder)
	end

	for _, block in MapSpec.CraneFrame do
		buildBlock(block, craneFolder)
	end
	local craneRig = buildCraneRig(craneFolder)

	for _, sign in MapSpec.Signs do
		buildSign(sign, signsFolder)
	end

	local prompts: { [string]: ProximityPrompt } = {}
	local promptAnchors: { [string]: BasePart } = {}
	for _, spec in MapSpec.Prompts do
		if prompts[spec.id] then
			warn(string.format("[Tidelift] MapBuilder: duplicate prompt id %q; skipped", spec.id))
			continue
		end
		local anchor, prompt = buildPrompt(spec, promptsFolder)
		prompts[spec.id] = prompt
		promptAnchors[spec.id] = anchor
	end

	-- Pods start on the first layout's sockets; RoundService moves them to each run's layout.
	local firstLayout = MapSpec.Layouts[1]
	local pods: { [string]: Model } = {}
	for _, podId in MapSpec.PodIds do
		local target = targets[firstLayout.starts[podId]]
		pods[podId] = buildPod(podsFolder, podId, target.socket)
	end

	local spawnLocation = buildSpawn(root)

	root.Parent = Workspace
	disableForeignSpawns(root, spawnLocation)
	warnAboutTemplateBaseplate()
	applyLighting()

	return {
		root = root,
		spawn = spawnLocation,
		prompts = prompts,
		promptAnchors = promptAnchors,
		targets = targets,
		pods = pods,
		gates = gates,
		water = water,
		craneRig = craneRig,
	}
end

return MapBuilder
