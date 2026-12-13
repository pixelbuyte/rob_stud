--!strict
-- [Creator] Shop "IN ACTION" preview (D18, docs/blackline/CREATOR_MODE.md 4.11). One small modal
-- that loops what an item does:
--   * Creature (pets / creature names): the in-match PortFauna rig, a slow turn plus
--     PortMotion.animate (wing flaps, leg strides) and one short loop per ability, captioned with
--     the exact PortWildlife numbers (ItemStats). Eyes get a 2D glow overlay (Neon does not glow in a
--     ViewportFrame), coloured from CreatorConfig.Eyes.Colors.
--   * Melee (with a power) and Gadget: the Armory's own Preview view (Screens.Armory.Preview) in
--     MODEL mode, which already loops the power / drone / charge / decoy / ghost demos. Gadgets
--     without a Preview demo get a small procedural effect in the same viewport.
--   * Creator entries: a procedural loop per CreatorCatalog previewKind on a six-box mannequin
--     (flight, overdrive, spring legs, phase step, null round, scan goggles, cryo lock, overload
--     mark, trace tag, turncoat signal, severance field, building slash, iron hands, overload burst,
--     zero wait, aegis shell).
--
-- API
--   ActionPreview.specFor(itemId): PreviewSpec?   nil for guns, cosmetics and unknown ids
--   ActionPreview.open(spec)                      closes any previous preview first
--   ActionPreview.close()
--   ActionPreview.isOpen(): boolean
--   ActionPreview.Changed: Signal                 (open: boolean) fired when a preview opens / closes
--                                                 (ShopExtras pauses the shop's own animated viewport)
--
-- Budget: exactly one ViewportFrame (with one WorldModel) exists while a preview is open, and one
-- RenderStepped connection drives it; both are destroyed / disconnected on close. Every effect part
-- is created once per preview (no per-frame Instance churn) and capped.
-- Art rules: original shapes only, energy bursts instead of explosives, geometric rings and squares
-- for markers (no letters or symbols), no crosses or plus shapes (the medkit heals with rising rings).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local CreatorCatalog = require(Shared.CreatorCatalog)
local ItemStats = require(Shared.ItemStats)
local PortFauna = require(Shared.PortFauna)
local PortMotion = require(Shared.PortMotion)
-- The tuning PortMotion animates with (flap rate, stride) and the ability radii the loops scale.
local WILD = require(Shared.PortWildlife)
local PlaneSplit = require(Shared.Util.PlaneSplit)
local Signal = require(Shared.Util.Signal)
local Kit = require(script.Parent.Kit)
local Preview = require(script.Parent.Parent.Screens.Armory.Preview)

type Modal = Kit.Modal

export type PreviewSpec =
	{ kind: "Creature", name: string }
	| { kind: "Melee", itemId: string }
	| { kind: "Gadget", itemId: string }
	| { kind: "Creator", entryId: string }

local ActionPreview = {}
ActionPreview.Changed = Signal.new()

local UI = CreatorConfig.Ui
local EYES = CreatorConfig.Eyes
local EYE_COLORS = (EYES.Colors :: any) :: { [string]: Color3 }
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

-- Presentation (base pixels / studs inside the preview world; not gameplay tuning).
local SIZE = Vector2.new(600, 380)
local SIZE_COMPACT = Vector2.new(540, 320)
local CAPTION_H = 46
local CAPTION_H_COMPACT = 50
local BACKDROP_TOP = Color3.fromRGB(14, 18, 28)
local BACKDROP_BOTTOM = Color3.fromRGB(40, 46, 60)
local GROUND = Color3.fromRGB(26, 30, 40)
local BODY = Color3.fromRGB(70, 78, 94)
local DUMMY = Color3.fromRGB(104, 110, 124)
local WHITE = Color3.new(1, 1, 1)
local GOOD = COLORS.Good
local FOV = 40
local CREATURE_PHASE_SECONDS = 3.2
local MAX_CREATURE_PHASES = 4
local MAX_EYES = 6
local MAX_ARCS = 10
local MAX_SCAN_LINES = 12
local CREATURE_FX_MIN = 1.5 -- studs: creature effect radii are scaled into this range
local CREATURE_FX_MAX = 7
local CREATURE_FX_SCALE = 0.4

-- Gadgets whose demo the Armory Preview already loops (Preview.demoFor).
local PREVIEW_DEMO_GADGETS: { [string]: boolean } = {
	recon_drone = true,
	breach_charge = true,
	decoy_projector = true,
	ghost_module = true,
}

----------------------------------------------------------------------------------------------------
-- Small helpers

local function clamp01(x: number): number
	return math.clamp(x, 0, 1)
end

local function smooth(x: number): number
	local t = clamp01(x)
	return t * t * (3 - 2 * t)
end

-- Progress of t through [a, b], clamped 0..1.
local function window(t: number, a: number, b: number): number
	if b <= a then
		return if t >= b then 1 else 0
	end
	return clamp01((t - a) / (b - a))
end

-- 0 -> 1 -> 0 over u in 0..1.
local function bump(u: number): number
	return math.sin(clamp01(u) * math.pi)
end

-- Deterministic 0..1 noise for effect placement (no math.random state to keep in sync).
local function hash(n: number): number
	local v = math.sin(n * 12.9898 + 78.233) * 43758.5453
	return v - math.floor(v)
end

local function scaled(studs: number): number
	return math.clamp(studs * CREATURE_FX_SCALE, CREATURE_FX_MIN, CREATURE_FX_MAX)
end

local function hasSection(stats: ItemStats.Stats, title: string): boolean
	for _, section in stats.sections do
		if section.title == title then
			return true
		end
	end
	return false
end

local function sectionLines(stats: ItemStats.Stats?, title: string): { ItemStats.Line }
	if stats then
		for _, section in stats.sections do
			if section.title == title then
				return section.lines
			end
		end
	end
	return {}
end

local function lineText(lines: { ItemStats.Line }, count: number): string
	local parts: { string } = {}
	for i, line in lines do
		if i > count then
			break
		end
		table.insert(parts, line.label .. "  " .. line.value)
	end
	return table.concat(parts, "   /   ")
end

-- A ModuleScript that may or may not be on this branch (CompanionClips / CompanionRig).
local function optionalModule(container: Instance?, name: string): any
	if container == nil then
		return nil
	end
	local found = container:FindFirstChild(name)
	if found == nil or not found:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, found)
	if ok and typeof(result) == "table" then
		return result
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Stage: one ViewportFrame + WorldModel + Camera, a 2D overlay above it, and a part factory.

type Stage = {
	viewport: ViewportFrame,
	world: WorldModel,
	camera: Camera,
	overlay: Frame,
	part: (name: string, size: Vector3, color: Color3, transparency: number?, material: Enum.Material?, shape: Enum.PartType?) -> Part,
}

local function newStage(parent: Frame): Stage
	local viewport = Instance.new("ViewportFrame")
	viewport.Name = "Viewport"
	viewport.Size = UDim2.fromScale(1, 1)
	viewport.BackgroundTransparency = 1
	viewport.Ambient = Color3.fromRGB(150, 156, 170)
	viewport.LightColor = Color3.fromRGB(255, 248, 238)
	viewport.LightDirection = Vector3.new(-0.5, -1, -0.4)
	viewport.ZIndex = 2
	viewport.Parent = parent
	local world = Instance.new("WorldModel")
	world.Name = "World"
	world.Parent = viewport
	local camera = Instance.new("Camera")
	camera.Name = "PreviewCamera"
	camera.FieldOfView = FOV
	camera.Parent = viewport
	viewport.CurrentCamera = camera
	local overlay = Instance.new("Frame")
	overlay.Name = "Overlay"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.BackgroundTransparency = 1
	overlay.ZIndex = 3
	overlay.Parent = parent
	local function part(name: string, size: Vector3, color: Color3, transparency: number?, material: Enum.Material?, shape: Enum.PartType?): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		if shape then
			p.Shape = shape
		end
		p.Size = size
		p.Color = color
		p.Material = material or Enum.Material.SmoothPlastic
		p.Transparency = transparency or 0
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = world
		return p
	end
	return { viewport = viewport, world = world, camera = camera, overlay = overlay, part = part }
end

-- World point -> (0..1 position in the viewport, depth); nil when behind the camera. The same
-- maths as Camera:WorldToViewportPoint, but against the ViewportFrame's own size and aspect.
local function project(stage: Stage, point: Vector3): (Vector2?, number)
	local size = stage.viewport.AbsoluteSize
	if size.X < 1 or size.Y < 1 then
		return nil, 0
	end
	local camera = stage.camera
	local rel = camera.CFrame:PointToObjectSpace(point)
	local depth = -rel.Z
	if depth < 0.05 then
		return nil, 0
	end
	local tanY = math.tan(math.rad(camera.FieldOfView) / 2)
	local tanX = tanY * size.X / size.Y
	return Vector2.new(0.5 + (rel.X / depth) / tanX * 0.5, 0.5 - (rel.Y / depth) / tanY * 0.5), depth
end

-- A flat disc (cylinder lying down); radius in studs, centred at `at`.
local function placeDisc(disc: Part, at: Vector3, radius: number, thickness: number?)
	local r = math.max(radius, 0.01)
	disc.Size = Vector3.new(thickness or 0.08, r * 2, r * 2)
	disc.CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.pi / 2)
end

local function placeBall(ball: Part, at: Vector3, radius: number)
	local r = math.max(radius, 0.01)
	ball.Size = Vector3.new(r * 2, r * 2, r * 2)
	ball.CFrame = CFrame.new(at)
end

-- A thin bar from a to b.
local function placeBeam(beam: Part, a: Vector3, b: Vector3, width: number)
	local length = (b - a).Magnitude
	if length < 1e-3 then
		beam.Transparency = 1
		return
	end
	beam.Size = Vector3.new(width, width, length)
	beam.CFrame = CFrame.lookAt((a + b) / 2, b)
end

local function disc(stage: Stage, name: string, color: Color3): Part
	return stage.part(name, Vector3.new(0.08, 1, 1), color, 1, Enum.Material.Neon, Enum.PartType.Cylinder)
end

local function ball(stage: Stage, name: string, color: Color3, material: Enum.Material?): Part
	return stage.part(name, Vector3.one, color, 1, material or Enum.Material.Neon, Enum.PartType.Ball)
end

----------------------------------------------------------------------------------------------------
-- Mannequin (six boxes) and dummy

type Pose = {
	armL: number?, -- pitch (radians, + raises forward)
	armR: number?,
	rollL: number?, -- roll (radians, + swings toward the model's +X)
	rollR: number?,
	legL: number?,
	legR: number?,
}

type Mannequin = {
	parts: { Part },
	torso: Part,
	head: Part,
	armL: Part,
	armR: Part,
	legL: Part,
	legR: Part,
	pose: (root: CFrame, p: Pose) -> (),
	handR: (root: CFrame, p: Pose) -> Vector3,
	handL: (root: CFrame, p: Pose) -> Vector3,
	setTransparency: (t: number) -> (),
}

local function newMannequin(stage: Stage, color: Color3?): Mannequin
	local tint = color or BODY
	local torso = stage.part("Torso", Vector3.new(2, 2, 1), tint)
	local head = stage.part("Head", Vector3.new(1.1, 1.1, 1.1), tint:Lerp(WHITE, 0.15))
	local armL = stage.part("ArmL", Vector3.new(0.9, 2, 0.9), tint)
	local armR = stage.part("ArmR", Vector3.new(0.9, 2, 0.9), tint)
	local legL = stage.part("LegL", Vector3.new(0.95, 2, 0.95), tint:Lerp(Color3.new(), 0.25))
	local legR = stage.part("LegR", Vector3.new(0.95, 2, 0.95), tint:Lerp(Color3.new(), 0.25))
	local parts = { torso, head, armL, armR, legL, legR }
	local function armFrame(root: CFrame, side: number, pitch: number, roll: number): CFrame
		return root * CFrame.new(side * 1.45, 4, 0) * CFrame.Angles(pitch, 0, roll)
	end
	local function pose(root: CFrame, p: Pose)
		torso.CFrame = root * CFrame.new(0, 3, 0)
		head.CFrame = root * CFrame.new(0, 4.6, 0)
		armL.CFrame = armFrame(root, -1, p.armL or 0, p.rollL or 0) * CFrame.new(0, -1, 0)
		armR.CFrame = armFrame(root, 1, p.armR or 0, p.rollR or 0) * CFrame.new(0, -1, 0)
		legL.CFrame = root * CFrame.new(-0.5, 2, 0) * CFrame.Angles(p.legL or 0, 0, 0) * CFrame.new(0, -1, 0)
		legR.CFrame = root * CFrame.new(0.5, 2, 0) * CFrame.Angles(p.legR or 0, 0, 0) * CFrame.new(0, -1, 0)
	end
	local function handR(root: CFrame, p: Pose): Vector3
		return (armFrame(root, 1, p.armR or 0, p.rollR or 0) * CFrame.new(0, -2.1, 0)).Position
	end
	local function handL(root: CFrame, p: Pose): Vector3
		return (armFrame(root, -1, p.armL or 0, p.rollL or 0) * CFrame.new(0, -2.1, 0)).Position
	end
	local function setTransparency(t: number)
		for _, part in parts do
			part.Transparency = t
		end
	end
	return {
		parts = parts,
		torso = torso,
		head = head,
		armL = armL,
		armR = armR,
		legL = legL,
		legR = legR,
		pose = pose,
		handR = handR,
		handL = handL,
		setTransparency = setTransparency,
	}
end

type Dummy = {
	body: Part,
	head: Part,
	stripe: Part,
	place: (root: CFrame) -> (),
	setColor: (c: Color3) -> (),
	setTransparency: (t: number) -> (),
}

-- A test dummy: body, head and a team stripe (crimson = opposing side).
local function newDummy(stage: Stage, stripeColor: Color3?): Dummy
	local body = stage.part("DummyBody", Vector3.new(1.7, 3.2, 0.9), DUMMY)
	local head = stage.part("DummyHead", Vector3.new(1, 1, 1), DUMMY:Lerp(WHITE, 0.1))
	local stripe = stage.part("DummyStripe", Vector3.new(1.74, 0.35, 0.94), stripeColor or UI.Crimson, 0, Enum.Material.Neon)
	local function place(root: CFrame)
		body.CFrame = root * CFrame.new(0, 1.6, 0)
		head.CFrame = root * CFrame.new(0, 3.75, 0)
		stripe.CFrame = root * CFrame.new(0, 2.5, 0)
	end
	local function setColor(c: Color3)
		body.Color = c
		head.Color = c:Lerp(WHITE, 0.1)
	end
	local function setTransparency(t: number)
		body.Transparency = t
		head.Transparency = t
		stripe.Transparency = t
	end
	return { body = body, head = head, stripe = stripe, place = place, setColor = setColor, setTransparency = setTransparency }
end

-- The side camera most creator loops use: both the mannequin (z -3) and the dummy (z +3) in frame.
local SIDE_CAMERA = CFrame.lookAt(Vector3.new(11, 5, -2.5), Vector3.new(0, 2.2, 0.5))
local HERO = CFrame.lookAt(Vector3.new(0, 0, -3), Vector3.new(0, 0, 3)) -- mannequin, facing +Z
local TARGET = CFrame.lookAt(Vector3.new(0, 0, 3), Vector3.new(0, 0, -3)) -- dummy, facing the mannequin

----------------------------------------------------------------------------------------------------
-- Loops

type Loop = {
	period: number,
	camera: CFrame?,
	step: (t: number, clock: number) -> (), -- t = time within the period, clock = time since open
}

type LoopBuilder = (stage: Stage) -> Loop

local creatorLoops: { [string]: LoopBuilder } = {}

local function idlePose(clock: number): Pose
	local breathe = math.sin(clock * 2) * 0.05
	return { armL = breathe, armR = breathe, rollL = -0.08, rollR = 0.08 }
end

creatorLoops.Fly = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local trail: { Part } = {}
	for i = 1, 3 do
		trail[i] = disc(stage, "Trail" .. i, UI.Cyan)
	end
	local base = CFrame.lookAt(Vector3.zero, Vector3.new(0.6, 0, 1))
	return {
		period = 4.4,
		camera = CFrame.lookAt(Vector3.new(9, 6, -7), Vector3.new(0, 4.2, 0)),
		step = function(t: number, clock: number)
			local rise = smooth(window(t, 0.2, 1.4)) * (1 - smooth(window(t, 3.4, 4.3)))
			local height = rise * 4 + math.sin(clock * 2.6) * 0.25 * rise
			local bank = math.sin(clock * 2.2) * 0.35 * rise
			local root = base * CFrame.new(0, height, 0) * CFrame.Angles(-0.3 * rise, 0, bank)
			hero.pose(root, { rollL = -1.2 * rise - 0.08, rollR = 1.2 * rise + 0.08, legL = -0.25 * rise, legR = -0.15 * rise })
			for i, ring in trail do
				local y = height - 0.35 * i
				if rise > 0.2 and y > 0.05 then
					placeDisc(ring, Vector3.new(0, y, 0), 1.2 - 0.25 * i)
					ring.Transparency = 0.45 + 0.15 * i + 0.1 * math.sin(clock * 10 + i)
				else
					ring.Transparency = 1
				end
			end
		end,
	}
end

creatorLoops.Speed = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local streaks: { Part } = {}
	for i = 1, 6 do
		streaks[i] = stage.part("Streak" .. i, Vector3.new(0.08, 0.08, 2.4), UI.Cyan, 0.3, Enum.Material.Neon)
	end
	local stripes: { Part } = {}
	for i = 1, 5 do
		stripes[i] = stage.part("Stripe" .. i, Vector3.new(2.6, 0.04, 0.35), UI.Cyan, 0.6, Enum.Material.Neon)
	end
	local stride = 14
	return {
		period = 2.4,
		camera = CFrame.lookAt(Vector3.new(10, 4.5, -4), Vector3.new(0, 2.2, -1)),
		step = function(_t: number, clock: number)
			local swing = math.sin(clock * stride)
			local root = HERO * CFrame.new(0, math.abs(math.sin(clock * stride)) * 0.25, 0) * CFrame.Angles(-0.25, 0, 0)
			hero.pose(root, { legL = swing * 0.9, legR = -swing * 0.9, armL = -swing * 0.8, armR = swing * 0.8 })
			for i, streak in streaks do
				local z = 6 - ((clock * 18 + i * 2.3) % 16)
				streak.CFrame = CFrame.new((hash(i) - 0.5) * 4, 1 + hash(i + 10) * 4, z - 3)
			end
			for i, stripe in stripes do
				local z = 6 - ((clock * 12 + i * 3) % 15)
				stripe.CFrame = CFrame.new(0, 0.03, z - 3)
			end
		end,
	}
end

creatorLoops.Jump = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local ring = disc(stage, "Landing", UI.Cyan)
	local peak = 1.2 * CreatorConfig.Jump.Multiplier
	return {
		period = 2.8,
		camera = CFrame.lookAt(Vector3.new(10, 5, -6), Vector3.new(0, 3.2, -2)),
		step = function(t: number, clock: number)
			local crouch = bump(window(t, 0, 0.5)) + bump(window(t, 1.6, 2.0)) * 0.6
			local air = window(t, 0.4, 1.7)
			local height = if air > 0 and air < 1 then 4 * peak * air * (1 - air) else 0
			local root = HERO * CFrame.new(0, height - crouch * 0.45, 0)
			local up = if air > 0 and air < 1 then 2.6 * bump(air) else 0
			local pose = idlePose(clock)
			pose.armL = up - crouch * 0.6
			pose.armR = up - crouch * 0.6
			pose.legL = crouch * 0.6
			pose.legR = crouch * 0.6
			hero.pose(root, pose)
			local land = window(t, 1.7, 2.3)
			if land > 0 and land < 1 then
				placeDisc(ring, HERO.Position + Vector3.new(0, 0.05, 0), 0.6 + land * 3)
				ring.Transparency = 0.3 + 0.7 * land
			else
				ring.Transparency = 1
			end
		end,
	}
end

creatorLoops.Dodge = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local ghosts: { Part } = {}
	for i = 1, 2 do
		ghosts[i] = stage.part("Afterimage" .. i, Vector3.new(2, 5, 1), UI.Cyan, 1, Enum.Material.Neon)
	end
	local distance = math.min(CreatorConfig.Dodge.DistanceStuds * 0.2, 5)
	local function offset(t: number): number
		return distance * (smooth(window(t, 0.3, 0.55)) - smooth(window(t, 1.3, 1.7)))
	end
	return {
		period = 2.2,
		camera = CFrame.lookAt(Vector3.new(4, 5, -13), Vector3.new(2, 2.4, -3)),
		step = function(t: number, clock: number)
			local x = offset(t)
			local dashing = (t > 0.3 and t < 0.6) or (t > 1.3 and t < 1.75)
			local root = HERO * CFrame.new(-x, 0, 0) * CFrame.Angles(0, 0, if dashing then 0.25 else 0)
			hero.pose(root, idlePose(clock))
			for i, ghost in ghosts do
				local lagX = offset(t - 0.06 * i)
				ghost.CFrame = HERO * CFrame.new(-lagX, 2.5, 0)
				ghost.Transparency = if dashing then 0.55 + 0.2 * i else 1
			end
		end,
	}
end

creatorLoops.OneShot = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local dummy = newDummy(stage)
	local tracer = stage.part("Tracer", Vector3.new(0.12, 0.12, 1), UI.Magenta, 1, Enum.Material.Neon)
	return {
		period = 2.8,
		camera = SIDE_CAMERA,
		step = function(t: number, clock: number)
			local aim = smooth(window(t, 0, 0.4)) * (1 - smooth(window(t, 2.2, 2.6)))
			local pose = idlePose(clock)
			pose.armR = aim * math.pi / 2
			hero.pose(HERO, pose)
			local shot = window(t, 0.5, 0.62)
			if shot > 0 and shot < 1 then
				placeBeam(tracer, hero.handR(HERO, pose), TARGET.Position + Vector3.new(0, 2.2, 0), 0.12)
				tracer.Transparency = 0.1 + 0.8 * shot
			else
				tracer.Transparency = 1
			end
			local fall = smooth(window(t, 0.6, 1.1)) * (1 - smooth(window(t, 2.0, 2.6)))
			dummy.place(TARGET * CFrame.Angles(fall * 1.45, 0, 0)) -- + tips it backwards (away from the shooter)
			local flash = bump(window(t, 0.55, 0.85))
			dummy.setColor(DUMMY:Lerp(UI.Magenta, flash))
		end,
	}
end

creatorLoops.Goggles = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	hero.setTransparency(1) -- first person: the camera is the mannequin's eyes
	local dummy = newDummy(stage)
	local overlay = stage.overlay
	local tint = Instance.new("Frame")
	tint.Name = "GogglesTint"
	tint.Size = UDim2.fromScale(1, 1)
	tint.BackgroundColor3 = UI.Cyan
	tint.BackgroundTransparency = 0.9
	tint.BorderSizePixel = 0
	tint.ZIndex = 3
	tint.Parent = overlay
	local lines: { Frame } = {}
	local count = math.min(CreatorConfig.Goggles.ScanLineCount, MAX_SCAN_LINES)
	for i = 1, count do
		local line = Instance.new("Frame")
		line.Name = "ScanLine" .. i
		line.Size = UDim2.new(1, 0, 0, 1)
		line.BackgroundColor3 = UI.Cyan
		line.BackgroundTransparency = 0.75
		line.BorderSizePixel = 0
		line.ZIndex = 4
		line.Parent = overlay
		lines[i] = line
	end
	-- Lock box: four corner brackets that close in on the target.
	local lock = Instance.new("Frame")
	lock.Name = "Lock"
	lock.AnchorPoint = Vector2.new(0.5, 0.5)
	lock.SizeConstraint = Enum.SizeConstraint.RelativeYY
	lock.BackgroundTransparency = 1
	lock.ZIndex = 5
	lock.Parent = overlay
	for _, corner in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(1, 1) } do
		for _, horizontal in { true, false } do
			local bar = Instance.new("Frame")
			bar.AnchorPoint = corner
			bar.Position = UDim2.fromScale(corner.X, corner.Y)
			bar.Size = if horizontal then UDim2.new(0.3, 0, 0, 2) else UDim2.new(0, 2, 0.3, 0)
			bar.BackgroundColor3 = UI.Magenta
			bar.BorderSizePixel = 0
			bar.ZIndex = 5
			bar.Parent = lock
		end
	end
	local zoomLabel = Kit.text(overlay, "", UDim2.fromOffset(80, 22), UDim2.new(1, -10, 0, 8), Vector2.new(1, 0), {
		name = "Zoom",
		font = FONTS.Heavy,
		textSize = 16,
		color = UI.Cyan,
		alignX = Enum.TextXAlignment.Right,
		zIndex = 6,
	})
	local zooms = CreatorConfig.Goggles.Zooms
	local eye = HERO * CFrame.new(0, 4.6, 0)
	return {
		period = 3.6 * #zooms,
		step = function(t: number, clock: number)
			hero.pose(HERO, idlePose(clock))
			local spot = TARGET * CFrame.new(math.sin(clock * 0.8) * 2.5, 0, -6)
			dummy.place(spot)
			local index = math.clamp(math.floor(t / 3.6) + 1, 1, #zooms)
			local zoom = zooms[index]
			local chest = spot.Position + Vector3.new(0, 2.2, 0)
			local camera = stage.camera
			camera.FieldOfView = math.max(70 / zoom, CreatorConfig.Goggles.MinFov)
			camera.CFrame = CFrame.lookAt(eye.Position, chest)
			zoomLabel.Text = string.format("%dX", zoom)
			local speed = CreatorConfig.Goggles.ScanSpeed
			for i, line in lines do
				local y = ((i - 1) / #lines + clock * speed * 0.25) % 1
				line.Position = UDim2.fromScale(0, y)
			end
			local at = project(stage, chest)
			if at then
				local close = smooth(window(t % 3.6, 0.2, 1.2))
				local size = 0.6 - 0.35 * close
				lock.Visible = true
				lock.Position = UDim2.fromScale(at.X, at.Y)
				lock.Size = UDim2.fromScale(size, size)
			else
				lock.Visible = false
			end
		end,
	}
end

creatorLoops.Freeze = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local dummy = newDummy(stage)
	local shell = stage.part("IceShell", Vector3.new(2.2, 4.8, 1.6), UI.Ice, 1, Enum.Material.Ice)
	local beam = stage.part("Lock", Vector3.new(0.1, 0.1, 1), UI.Ice, 1, Enum.Material.Neon)
	return {
		period = 3.4,
		camera = SIDE_CAMERA,
		step = function(t: number, clock: number)
			local aim = smooth(window(t, 0, 0.3)) * (1 - smooth(window(t, 1.2, 1.5)))
			local pose = idlePose(clock)
			pose.armR = aim * math.pi / 2
			hero.pose(HERO, pose)
			local grow = smooth(window(t, 0.4, 0.9))
			local thaw = smooth(window(t, 2.6, 3.1))
			local frozen = grow * (1 - thaw)
			local sway = math.sin(clock * 3) * 0.12 * (1 - frozen)
			dummy.place(TARGET * CFrame.Angles(0, 0, sway))
			if frozen > 0.01 then
				local s = 0.3 + 0.7 * grow
				shell.Size = Vector3.new(2.2, 4.8, 1.6) * s
				shell.CFrame = TARGET * CFrame.new(0, 2.4 * s, 0)
				shell.Transparency = 1 - 0.55 * frozen
			else
				shell.Transparency = 1
			end
			local ray = window(t, 0.3, 0.6)
			if ray > 0 and ray < 1 then
				placeBeam(beam, hero.handR(HERO, pose), TARGET.Position + Vector3.new(0, 2.2, 0), 0.1)
				beam.Transparency = 0.2 + 0.8 * ray
			else
				beam.Transparency = 1
			end
		end,
	}
end

creatorLoops.Detonate = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local dummy = newDummy(stage)
	local ring = disc(stage, "MarkRing", UI.Magenta)
	local cubes: { Part } = {}
	for i = 1, 4 do
		cubes[i] = stage.part("MarkCube" .. i, Vector3.new(0.35, 0.35, 0.35), UI.Magenta, 1, Enum.Material.Neon)
	end
	local burst = ball(stage, "Burst", UI.Magenta)
	local core = ball(stage, "BurstCore", UI.Cyan)
	local charge = CreatorConfig.Detonate.ChargeSeconds
	local splash = math.min(CreatorConfig.Detonate.SplashRadius * 0.4, 5)
	local start = 0.3
	local fire = start + charge
	return {
		period = fire + 2.4,
		camera = SIDE_CAMERA,
		step = function(t: number, clock: number)
			local pose = idlePose(clock)
			pose.armR = smooth(window(t, 0, 0.3)) * (1 - smooth(window(t, fire, fire + 0.3))) * math.pi / 2
			hero.pose(HERO, pose)
			local marking = window(t, start, fire)
			local center = TARGET.Position
			if marking > 0 and marking < 1 then
				placeDisc(ring, center + Vector3.new(0, 0.06, 0), 1.6)
				ring.Transparency = 0.35 + 0.25 * math.sin(clock * 20)
				for i, cube in cubes do
					local a = clock * (3 + marking * 9) + i * math.pi / 2
					cube.CFrame = CFrame.new(center + Vector3.new(math.cos(a) * 1.6, 0.6 + marking * 1.4, math.sin(a) * 1.6))
						* CFrame.Angles(a, a, 0)
					cube.Transparency = 0.1
				end
			else
				ring.Transparency = 1
				for _, cube in cubes do
					cube.Transparency = 1
				end
			end
			local blast = window(t, fire, fire + 0.5)
			if blast > 0 and blast < 1 then
				placeBall(burst, center + Vector3.new(0, 2, 0), 0.5 + splash * smooth(blast))
				burst.Transparency = 0.25 + 0.75 * blast
				placeBall(core, center + Vector3.new(0, 2, 0), 0.3 + 1.2 * bump(blast))
				core.Transparency = 0.1 + 0.9 * blast
			else
				burst.Transparency = 1
				core.Transparency = 1
			end
			local knock = smooth(window(t, fire, fire + 0.5)) * (1 - smooth(window(t, fire + 1.6, fire + 2.2)))
			dummy.place(TARGET * CFrame.new(0, 0, knock * 2.5) * CFrame.Angles(knock * 1.4, 0, 0))
			dummy.setColor(DUMMY:Lerp(UI.Magenta, bump(window(t, start, fire + 0.3)) * 0.6))
		end,
	}
end

creatorLoops.Track = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local dummy = newDummy(stage)
	local marker = stage.part("Marker", Vector3.new(0.6, 0.6, 0.15), UI.Cyan, 0, Enum.Material.Neon)
	local pillar = stage.part("Pillar", Vector3.new(0.06, 6, 0.06), UI.Cyan, 0.5, Enum.Material.Neon)
	local dots: { Part } = {}
	for i = 1, 5 do
		dots[i] = disc(stage, "Trail" .. i, UI.Cyan)
	end
	local function spot(clock: number): CFrame
		return TARGET * CFrame.new(math.sin(clock * 1.1) * 3.5, 0, -1 + math.cos(clock * 0.7))
	end
	return {
		period = 3,
		camera = CFrame.lookAt(Vector3.new(10, 7, -3), Vector3.new(0, 2, 1.5)),
		step = function(_t: number, clock: number)
			local pose = idlePose(clock)
			pose.armR = math.pi / 2 * 0.8
			hero.pose(HERO, pose)
			local here = spot(clock)
			dummy.place(here)
			local top = here.Position + Vector3.new(0, 5 + math.sin(clock * 4) * 0.2, 0)
			marker.CFrame = CFrame.new(top) * CFrame.Angles(0, clock * 3, math.pi / 4)
			pillar.CFrame = CFrame.new(top + Vector3.new(0, 3, 0))
			for i, dot in dots do
				local past = spot(clock - i * 0.25).Position
				placeDisc(dot, past + Vector3.new(0, 0.05, 0), 0.35)
				dot.Transparency = 0.3 + i * 0.12
			end
		end,
	}
end

creatorLoops.Betrayal = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local left = newDummy(stage)
	local right = newDummy(stage)
	local ring = disc(stage, "Signal", UI.Cyan)
	local bolt = stage.part("Bolt", Vector3.new(0.12, 0.12, 1), UI.Cyan, 1, Enum.Material.Neon)
	local leftSpot = TARGET * CFrame.new(2.2, 0, 0.5)
	local rightSpot = TARGET * CFrame.new(-2.2, 0, 0.5)
	return {
		period = 3.6,
		camera = CFrame.lookAt(Vector3.new(9, 6, -6), Vector3.new(0, 2, 1.5)),
		step = function(t: number, clock: number)
			local pose = idlePose(clock)
			pose.armR = smooth(window(t, 0, 0.3)) * (1 - smooth(window(t, 1.0, 1.3))) * math.pi / 2
			hero.pose(HERO, pose)
			local pulse = window(t, 0.4, 1.0)
			if pulse > 0 and pulse < 1 then
				placeDisc(ring, leftSpot.Position + Vector3.new(0, 0.06, 0), 0.4 + 2 * pulse)
				ring.Transparency = 0.2 + 0.8 * pulse
			else
				ring.Transparency = 1
			end
			local turned = smooth(window(t, 0.7, 1.0)) * (1 - smooth(window(t, 3.1, 3.5)))
			left.stripe.Color = UI.Crimson:Lerp(UI.Cyan, turned)
			local face = smooth(window(t, 1.1, 1.6)) * (1 - smooth(window(t, 3.1, 3.5)))
			left.place(leftSpot * CFrame.Angles(0, face * math.pi / 2, 0))
			local shot = window(t, 1.8, 2.0)
			if shot > 0 and shot < 1 then
				placeBeam(bolt, leftSpot.Position + Vector3.new(0, 2.2, 0), rightSpot.Position + Vector3.new(0, 2.2, 0), 0.12)
				bolt.Transparency = 0.1 + 0.8 * shot
			else
				bolt.Transparency = 1
			end
			local hit = smooth(window(t, 1.95, 2.3)) * (1 - smooth(window(t, 3.0, 3.5)))
			right.place(rightSpot * CFrame.Angles(0, 0, hit * 0.5))
			right.setColor(DUMMY:Lerp(UI.Crimson, bump(window(t, 1.95, 2.4))))
		end,
	}
end

creatorLoops.Domain = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local dummy = newDummy(stage)
	local D = CreatorConfig.Domain
	local radius = math.min(D.Radius * 0.15, 6.5)
	local height = math.min(D.ObeliskHeight * 0.3, 5.5)
	local float = math.min(D.ObeliskFloat * 0.3, 1.2)
	local obelisk = stage.part("Obelisk", Vector3.new(1.1, height, 1.1), UI.Glass, 0, Enum.Material.Glass)
	obelisk.Reflectance = 0.25
	local cap = stage.part("ObeliskCap", Vector3.new(0.8, 0.8, 0.8), UI.Glass, 0, Enum.Material.Glass)
	cap.Reflectance = 0.25
	local edge = disc(stage, "FieldEdge", UI.Crimson)
	local shield = ball(stage, "AllyShell", UI.Cyan)
	local arcs: { Part } = {}
	for i = 1, MAX_ARCS do
		arcs[i] = stage.part("Arc" .. i, Vector3.new(0.08, 0.08, 1.5), UI.Crimson, 1, Enum.Material.Neon)
	end
	local center = Vector3.new(0, 0, 1)
	local rise = D.ObeliskRiseSeconds
	return {
		period = 5.2,
		camera = CFrame.lookAt(Vector3.new(11, 8, -9), Vector3.new(0, 2.2, 1)),
		step = function(t: number, clock: number)
			local up = smooth(window(t, 0, rise)) * (1 - smooth(window(t, 4.4, 5.0)))
			local baseY = -height / 2 + (height / 2 + float) * up
			local bob = math.sin(clock * 2) * 0.15 * up
			obelisk.CFrame = CFrame.new(center + Vector3.new(0, baseY + bob, 0)) * CFrame.Angles(0, clock * 0.4, 0)
			cap.CFrame = obelisk.CFrame * CFrame.new(0, height / 2 + 0.3, 0) * CFrame.Angles(math.pi / 4, 0, math.pi / 4)
			obelisk.Transparency = 1 - up
			cap.Transparency = 1 - up
			local active = window(t, rise, 4.4) > 0 and window(t, rise, 4.4) < 1
			placeDisc(edge, center + Vector3.new(0, 0.05, 0), radius * (0.3 + 0.7 * up))
			edge.Transparency = 1 - 0.25 * up
			-- Crimson cuts flicker through the field (re-placed every 0.15 s).
			local tick = math.floor(clock / 0.15)
			for i, arc in arcs do
				if active then
					local n = tick * MAX_ARCS + i
					local a = hash(n) * math.pi * 2
					local r = math.sqrt(hash(n + 0.5)) * radius
					local at = center + Vector3.new(math.cos(a) * r, 0.4 + hash(n + 0.25) * 3.5, math.sin(a) * r)
					arc.Size = Vector3.new(0.08, 0.08, 1 + hash(n + 0.75) * 2.5)
					arc.CFrame = CFrame.new(at) * CFrame.Angles(hash(n + 1) * math.pi, hash(n + 2) * math.pi, 0)
					arc.Transparency = 0.1 + 0.6 * ((clock / 0.15) % 1)
				else
					arc.Transparency = 1
				end
			end
			local fallen = smooth(window(t, 2.6, 3.2)) * (1 - smooth(window(t, 4.6, 5.1)))
			dummy.place(TARGET * CFrame.Angles(fallen * 1.45, 0, 0))
			dummy.setColor(DUMMY:Lerp(UI.Crimson, if active then 0.3 + 0.3 * math.sin(clock * 18) else 0))
			hero.pose(HERO, idlePose(clock))
			placeBall(shield, HERO.Position + Vector3.new(0, 2.6, 0), 2.9)
			shield.Transparency = if active then 0.82 else 1
		end,
	}
end

creatorLoops.Slash = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local wallCFrame = CFrame.new(0, 2.25, 3)
	local wallSize = Vector3.new(3.2, 4.5, 1)
	local wall = stage.part("Block", wallSize, Color3.fromRGB(150, 146, 138), 0, Enum.Material.Concrete)
	wall.CFrame = wallCFrame
	local normal = Vector3.new(0.3, 1, 0.1).Unit
	local planePoint = wallCFrame.Position + Vector3.new(0, 0.4, 0)
	local split = PlaneSplit.split(wallCFrame, wallSize, planePoint, normal, CreatorConfig.Cut.MinPieceThickness)
	local upperBox: PlaneSplit.Box
	local lowerBox: PlaneSplit.Box
	local slide = Vector3.zero
	local faceCFrame = wallCFrame
	local faceSize = Vector2.new(wallSize.X, wallSize.Z)
	if split then
		local upperIsA = PlaneSplit.upperIndex(split) == "a"
		upperBox = if upperIsA then split.a else split.b
		lowerBox = if upperIsA then split.b else split.a
		slide = PlaneSplit.slideDirection(normal, split.worldNormal)
		faceCFrame, faceSize = PlaneSplit.faceCFrame(split)
	else
		-- PlaneSplit refused (never with these sizes): a plain horizontal halving.
		local half = Vector3.new(wallSize.X, wallSize.Y / 2, wallSize.Z)
		upperBox = { cframe = wallCFrame * CFrame.new(0, wallSize.Y / 4, 0), size = half }
		lowerBox = { cframe = wallCFrame * CFrame.new(0, -wallSize.Y / 4, 0), size = half }
	end
	if slide.Magnitude < 1e-3 then
		slide = Vector3.new(1, -0.2, 0).Unit
	end
	local upper = stage.part("Upper", upperBox.size, wall.Color, 1, Enum.Material.Concrete)
	local lower = stage.part("Lower", lowerBox.size, wall.Color, 1, Enum.Material.Concrete)
	lower.CFrame = lowerBox.cframe
	local face = stage.part("CutFace", Vector3.new(faceSize.X, faceSize.Y, 0.05), UI.Cyan, 1, Enum.Material.Neon)
	-- The blade is a thin sheet lying in the true (tilted) cut plane, sweeping across the block.
	local blade = stage.part("Blade", Vector3.new(1.2, 0.06, 2.2), UI.Cyan, 1, Enum.Material.Neon)
	local bladeRoll = -math.atan2(normal.X, normal.Y)
	local function planeY(x: number, z: number): number
		return planePoint.Y - (normal.X * (x - planePoint.X) + normal.Z * (z - planePoint.Z)) / normal.Y
	end
	local glow = CreatorConfig.Cut.FaceGlowSeconds
	return {
		period = 3.4,
		camera = CFrame.lookAt(Vector3.new(9, 5.5, -5), Vector3.new(0, 2.4, 1)),
		step = function(t: number, clock: number)
			local wind = smooth(window(t, 0, 0.35))
			local swing = smooth(window(t, 0.35, 0.55))
			local pose = idlePose(clock)
			pose.armR = wind * 2.4 - swing * 2.2
			pose.rollR = wind * 0.4
			hero.pose(HERO, pose)
			local sweep = window(t, 0.4, 0.6)
			if sweep > 0 and sweep < 1 then
				local x = -3 + 6 * sweep
				blade.CFrame = CFrame.new(x, planeY(x, wallCFrame.Position.Z), wallCFrame.Position.Z) * CFrame.Angles(0, 0, bladeRoll)
				blade.Transparency = 0.1
			else
				blade.Transparency = 1
			end
			local cut = t >= 0.55 and t < 3.0
			wall.Transparency = if cut then 1 else 0
			upper.Transparency = if cut then 0 else 1
			lower.Transparency = if cut then 0 else 1
			if cut then
				local s = smooth(window(t, 0.7, 2.0))
				local drop = window(t, 1.6, 2.4)
				local tip = smooth(drop) * 0.6
				upper.CFrame = (upperBox.cframe + slide * s * 1.6 + Vector3.new(0, -drop * drop * 1.2, 0)) * CFrame.Angles(0, 0, -tip)
				local g = window(t, 0.55, 0.55 + glow)
				face.CFrame = faceCFrame
				face.Transparency = if g < 1 then 0.15 + 0.85 * g else 1
			else
				face.Transparency = 1
			end
		end,
	}
end

creatorLoops.HandCombat = function(stage: Stage): Loop
	local H = CreatorConfig.HandCombat
	local hero = newMannequin(stage, H.ArmColor:Lerp(BODY, 0.5))
	hero.armL.Color = H.ArmColor
	hero.armR.Color = H.ArmColor
	local knuckleL = stage.part("KnuckleL", Vector3.new(0.5, 0.35, 0.5), H.KnuckleGlow, 0, Enum.Material.Neon)
	local knuckleR = stage.part("KnuckleR", Vector3.new(0.5, 0.35, 0.5), H.KnuckleGlow, 0, Enum.Material.Neon)
	local spark = ball(stage, "Impact", H.KnuckleGlow)
	local dummy = newDummy(stage)
	local heroRoot = CFrame.lookAt(Vector3.new(0, 0, 0.5), Vector3.new(0, 0, 3))
	-- Combo timeline at 1.5x slow motion so each hit reads.
	local slow = 1.5
	local starts: { number } = {}
	local at = 0.3
	for i, step in H.Combo do
		starts[i] = at
		at += step.seconds * slow
	end
	local finish = at
	return {
		period = finish + 1.4,
		camera = CFrame.lookAt(Vector3.new(8, 4.5, -2.5), Vector3.new(0, 2.6, 1.8)),
		step = function(t: number, clock: number)
			local pose = idlePose(clock)
			pose.armL = 0.9
			pose.armR = 0.9
			local recoil = 0
			local lift = 0
			local impact: Vector3? = nil
			for i, step in H.Combo do
				local s = window(t, starts[i], starts[i] + step.seconds * slow)
				if s > 0 and s < 1 then
					local reach = bump(s)
					local angle: number
					if step.kind == "Uppercut" then
						angle = -0.3 + 2.4 * smooth(s)
					else
						angle = 0.9 + (math.pi / 2 - 0.9) * reach
					end
					if step.side == "Left" then
						pose.armL = angle
					else
						pose.armR = angle
					end
					if s > 0.35 and s < 0.65 then
						impact = if step.side == "Left" then hero.handL(heroRoot, pose) else hero.handR(heroRoot, pose)
					end
				end
				local hitAge = t - (starts[i] + step.seconds * slow * 0.5)
				if hitAge > 0 then
					recoil = math.max(recoil, math.exp(-hitAge * 6) * step.damage / 45)
				end
			end
			if t > finish - 0.3 then
				lift = bump(window(t, finish - 0.3, finish + 0.9))
			end
			hero.pose(heroRoot, pose)
			knuckleL.CFrame = CFrame.new(hero.handL(heroRoot, pose)) * hero.armL.CFrame.Rotation
			knuckleR.CFrame = CFrame.new(hero.handR(heroRoot, pose)) * hero.armR.CFrame.Rotation
			local hit = impact
			if hit then
				placeBall(spark, hit, 0.45)
				spark.Transparency = 0.25
			else
				spark.Transparency = 1
			end
			dummy.place(TARGET * CFrame.new(0, lift * 1.6, lift * 0.8) * CFrame.Angles(recoil * 0.35 + lift * 0.9, 0, 0))
		end,
	}
end

creatorLoops.Burst = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local left = newDummy(stage)
	local right = newDummy(stage)
	local shell = ball(stage, "Burst", UI.Cyan)
	local core = ball(stage, "Core", UI.Magenta)
	local B = CreatorConfig.Burst
	local radius = math.min(B.Radius * 0.33, 6.5)
	local origin = Vector3.new(0, 0, 0)
	local heroRoot = CFrame.lookAt(origin, Vector3.new(0, 0, 3))
	local leftHome = CFrame.lookAt(Vector3.new(-3, 0, 2.5), origin)
	local rightHome = CFrame.lookAt(Vector3.new(3, 0, 2.5), origin)
	return {
		period = 3,
		camera = CFrame.lookAt(Vector3.new(0, 8, -12), Vector3.new(0, 2, 1)),
		step = function(t: number, clock: number)
			local charge = smooth(window(t, 0, 0.6)) * (1 - smooth(window(t, 0.6, 0.75)))
			local pose = idlePose(clock)
			pose.armL = 0.5 * charge
			pose.armR = 0.5 * charge
			pose.rollL = -0.08 - 1.3 * window(t, 0.6, 0.75) * (1 - window(t, 1.4, 1.8))
			pose.rollR = 0.08 + 1.3 * window(t, 0.6, 0.75) * (1 - window(t, 1.4, 1.8))
			pose.legL = 0.4 * charge
			pose.legR = 0.4 * charge
			hero.pose(heroRoot * CFrame.new(0, -0.3 * charge, 0), pose)
			local blast = window(t, 0.6, 1.2)
			if blast > 0 and blast < 1 then
				placeBall(shell, origin + Vector3.new(0, 2.5, 0), 0.5 + radius * smooth(blast))
				shell.Transparency = 0.35 + 0.65 * blast
				placeBall(core, origin + Vector3.new(0, 2.5, 0), 0.4 + 1.4 * bump(blast))
				core.Transparency = 0.15 + 0.85 * blast
			else
				shell.Transparency = 1
				core.Transparency = 1
			end
			local push = smooth(window(t, 0.65, 1.3)) * (1 - smooth(window(t, 2.3, 2.9)))
			local up = bump(window(t, 0.65, 1.5)) * 1.4
			left.place(leftHome * CFrame.new(0, up, push * 3) * CFrame.Angles(push * 0.8, 0, 0))
			right.place(rightHome * CFrame.new(0, up, push * 3) * CFrame.Angles(push * 0.8, 0, 0))
		end,
	}
end

creatorLoops.NoCooldowns = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local segments: { Part } = {}
	local count = 12
	for i = 1, count do
		segments[i] = stage.part("Segment" .. i, Vector3.new(0.5, 0.18, 0.18), UI.Cyan, 0.7, Enum.Material.Neon)
	end
	local bolts: { Part } = {}
	for i = 1, 4 do
		bolts[i] = stage.part("Bolt" .. i, Vector3.new(0.14, 0.14, 0.9), UI.Magenta, 1, Enum.Material.Neon)
	end
	local gap = 0.15
	return {
		period = 2.4,
		camera = SIDE_CAMERA,
		step = function(_t: number, clock: number)
			local pose = idlePose(clock)
			pose.armR = math.pi / 2
			hero.pose(HERO, pose)
			local lit = math.floor((clock / gap) % count)
			for i, seg in segments do
				local a = (i - 1) / count * math.pi * 2
				seg.CFrame = HERO * CFrame.new(math.cos(a) * 1.8, 3, math.sin(a) * 1.8) * CFrame.Angles(0, -a, 0)
				seg.Transparency = if (i - 1) <= lit then 0.05 else 0.7
			end
			local hand = hero.handR(HERO, pose)
			for i, bolt in bolts do
				local age = ((clock - (i - 1) * gap) % (gap * #bolts)) / (gap * #bolts)
				local from = hand + Vector3.new(0, 0, age * 7)
				bolt.CFrame = CFrame.lookAt(from, from + Vector3.new(0, 0, 1))
				bolt.Transparency = 0.1 + 0.8 * age
			end
		end,
	}
end

creatorLoops.Shield = function(stage: Stage): Loop
	local hero = newMannequin(stage)
	local dummy = newDummy(stage)
	local shell = ball(stage, "Aegis", UI.Cyan)
	local bandA = disc(stage, "BandA", UI.Cyan)
	local bandB = disc(stage, "BandB", UI.Cyan)
	local flash = disc(stage, "Impact", WHITE)
	local bolts: { Part } = {}
	for i = 1, 3 do
		bolts[i] = stage.part("Bolt" .. i, Vector3.new(0.14, 0.14, 0.8), UI.Crimson, 1, Enum.Material.Neon)
	end
	local center = HERO.Position + Vector3.new(0, 2.6, 0)
	local radius = 3
	local shooter = TARGET * CFrame.new(0, 0, -2)
	return {
		period = 3,
		camera = SIDE_CAMERA,
		step = function(t: number, clock: number)
			hero.pose(HERO, idlePose(clock))
			dummy.place(shooter)
			placeBall(shell, center, radius)
			local hitPulse = 0
			local from = shooter.Position + Vector3.new(0, 2.2, 0)
			local surface = center + (from - center).Unit * radius
			for i, bolt in bolts do
				local u = window(t, (i - 1) * 0.8, (i - 1) * 0.8 + 0.4)
				if u > 0 and u < 1 then
					local p = from:Lerp(surface, u)
					bolt.CFrame = CFrame.lookAt(p, surface)
					bolt.Transparency = 0.1
				else
					bolt.Transparency = 1
				end
				hitPulse = math.max(hitPulse, bump(window(t, (i - 1) * 0.8 + 0.4, (i - 1) * 0.8 + 0.7)))
			end
			shell.Transparency = 0.82 - 0.3 * hitPulse
			bandA.Size = Vector3.new(0.06, radius * 2.02, radius * 2.02)
			bandA.CFrame = CFrame.new(center) * CFrame.Angles(clock * 0.6, 0, math.pi / 2)
			bandA.Transparency = 0.7
			bandB.Size = Vector3.new(0.06, radius * 2.02, radius * 2.02)
			bandB.CFrame = CFrame.new(center) * CFrame.Angles(0, clock * 0.5, 0)
			bandB.Transparency = 0.7
			if hitPulse > 0.01 then
				flash.Size = Vector3.new(0.05, 0.6 + hitPulse, 0.6 + hitPulse)
				flash.CFrame = CFrame.lookAt(surface, center) * CFrame.Angles(0, math.pi / 2, 0)
				flash.Transparency = 1 - 0.8 * hitPulse
			else
				flash.Transparency = 1
			end
		end,
	}
end

----------------------------------------------------------------------------------------------------
-- Creature loops

type CreatureFx = {
	ring: Part,
	ring2: Part,
	sphere: Part,
	beam: Part,
	prop: Part,
	hideAll: () -> (),
}

-- (root offset, gait multiplier) for one phase; also drives the shared effect parts.
type PhaseFn = (u: number, clock: number, base: CFrame, fx: CreatureFx, model: Model) -> (CFrame, number)

local function noneFx(fx: CreatureFx)
	fx.hideAll()
end

local creaturePhases: { [string]: PhaseFn } = {
	["SLAM"] = function(u, _clock, base, fx)
		noneFx(fx)
		local lift = math.min(WILD.LiftHeight * 0.4, 4)
		local up = smooth(window(u, 0, 0.45)) * (1 - smooth(window(u, 0.5, 0.62)))
		local land = window(u, 0.6, 1)
		if land > 0 and land < 1 then
			placeDisc(fx.ring, base.Position + Vector3.new(0, 0.06, 0), 0.5 + scaled(WILD.CatchRadius) * land)
			fx.ring.Transparency = 0.25 + 0.75 * land
		end
		return CFrame.new(0, 1 + lift * up, 0), 1.6
	end,
	["SKY SIGHT"] = function(u, _clock, base, fx)
		noneFx(fx)
		local sweep = (u * 2) % 1
		placeDisc(fx.ring, base.Position + Vector3.new(0, 0.06, 0), 0.5 + scaled(WILD.Vision) * sweep)
		fx.ring.Transparency = 0.4 + 0.6 * sweep
		return CFrame.new(0, 2.2, 0), 1
	end,
	["FLIGHT"] = function(u, _clock, _base, fx)
		noneFx(fx)
		local a = u * math.pi * 2
		local p = Vector3.new(math.sin(a) * 2.5, 2 + math.sin(a * 2) * 0.4, math.cos(a) * 2.5 - 2.5)
		return CFrame.new(p) * CFrame.Angles(0, a + math.pi / 2, math.sin(a) * 0.3), 1.2
	end,
	["RADAR"] = function(u, _clock, base, fx)
		noneFx(fx)
		for i, ring in { fx.ring, fx.ring2 } do
			local s = (u * 2 + (i - 1) * 0.5) % 1
			placeDisc(ring, base.Position + Vector3.new(0, 0.06, 0), 0.5 + scaled(WILD.Radius) * s)
			ring.Transparency = 0.35 + 0.65 * s
		end
		return CFrame.new(), 0.6
	end,
	["WALL CLIMB"] = function(u, _clock, base, fx)
		noneFx(fx)
		fx.prop.Size = Vector3.new(4, 5, 0.4)
		fx.prop.CFrame = base * CFrame.new(0, 2.5, -2.4)
		fx.prop.Transparency = 0.1
		local tilt = smooth(window(u, 0.05, 0.25)) * (1 - smooth(window(u, 0.8, 0.95)))
		local climb = smooth(window(u, 0.2, 0.7)) * (1 - smooth(window(u, 0.8, 0.95)))
		return CFrame.new(0, 1 + climb * 2.5, -1.2 * tilt) * CFrame.Angles(tilt * math.pi / 2, 0, 0), 1.4
	end,
	["ROPE"] = function(u, _clock, base, fx)
		noneFx(fx)
		local climb = smooth(window(u, 0.15, 0.8)) * (1 - smooth(window(u, 0.85, 1)))
		placeBeam(fx.beam, base.Position + Vector3.new(0, 0.2, -1.6), base.Position + Vector3.new(0, 7, -1.6), 0.12)
		fx.beam.Color = Color3.fromRGB(214, 196, 150)
		fx.beam.Transparency = 0.05
		return CFrame.new(0, climb * 3.5, 0), 0.8
	end,
	["VENOM"] = function(u, clock, base, fx)
		noneFx(fx)
		placeBall(fx.sphere, base.Position + Vector3.new(0, 0.6, 0), scaled(WILD.PoisonRadius) * (0.85 + 0.15 * math.sin(clock * 3)))
		fx.sphere.Color = Color3.fromRGB(120, 230, 120)
		fx.sphere.Transparency = 0.72 + 0.1 * math.sin(u * math.pi * 6)
		return CFrame.new(), 0.5
	end,
	["CRYSTAL STOMP"] = function(u, _clock, base, fx)
		noneFx(fx)
		local hop = math.min(WILD.Hop * 0.6, 2)
		local air = window(u, 0.1, 0.45)
		local land = window(u, 0.45, 0.95)
		if land > 0 and land < 1 then
			placeDisc(fx.ring, base.Position + Vector3.new(0, 0.06, 0), 0.5 + scaled(WILD.StompRadius) * land)
			fx.ring.Color = UI.Cyan
			fx.ring.Transparency = 0.2 + 0.8 * land
		end
		return CFrame.new(0, 4 * hop * air * (1 - air), 0), 1.2
	end,
	["DEATH CLOUD"] = function(u, _clock, base, fx)
		noneFx(fx)
		local s = smooth(window(u, 0.1, 0.7))
		placeBall(fx.sphere, base.Position + Vector3.new(0, 0.8, 0), 0.3 + scaled(WILD.DeathRadius) * s)
		fx.sphere.Color = Color3.fromRGB(150, 90, 200)
		fx.sphere.Transparency = 0.55 + 0.45 * window(u, 0.6, 1)
		return CFrame.new(), 0.3
	end,
	["CHARGE"] = function(u, _clock, _base, fx)
		noneFx(fx)
		local out = smooth(window(u, 0.1, 0.45)) * (1 - smooth(window(u, 0.6, 0.95)))
		return CFrame.new(0, 0, -3.5 * out), 2.4
	end,
	["BITE"] = function(u, _clock, base, fx)
		noneFx(fx)
		local lunge = bump(window(u, 0.15, 0.4)) + bump(window(u, 0.5, 0.75))
		local snap = bump(window(u, 0.25, 0.32)) + bump(window(u, 0.6, 0.67))
		if snap > 0.01 then
			placeBall(fx.sphere, (base * CFrame.new(0, 1.2, -3.6 - lunge)).Position, 0.25 + 0.35 * snap)
			fx.sphere.Color = EYE_COLORS.Cairn or UI.Magenta
			fx.sphere.Transparency = 0.2 + 0.6 * (1 - snap)
		end
		return CFrame.new(0, 0, -lunge * 0.9), 1.2
	end,
	["HORN STRIKE"] = function(u, _clock, base, fx)
		noneFx(fx)
		local toss = bump(window(u, 0.2, 0.55))
		local flash = bump(window(u, 0.35, 0.6))
		if flash > 0.01 then
			placeDisc(fx.ring, (base * CFrame.new(0, 3.2, -1.4)).Position, 0.4 + 1.4 * flash)
			fx.ring.Color = WHITE
			fx.ring.Transparency = 1 - 0.7 * flash
		end
		return CFrame.new(0, 0, -0.4 * toss) * CFrame.Angles(-0.35 * toss, 0, 0), 0.6
	end,
	["VIOLET GAZE"] = function(u, clock, base, fx, model)
		noneFx(fx)
		local on = window(u, 0.15, 0.25) * (1 - window(u, 0.85, 0.95))
		if on > 0.01 then
			local head = model:FindFirstChild("Head")
			local from = if head and head:IsA("BasePart") then (head.CFrame * CFrame.new(0, 0.2, -0.9)).Position else base.Position
			local reach = math.min(WILD.GazeRange * 0.2, 9)
			local forward = (base * CFrame.new(0, 0, -1)).Position - base.Position
			placeBeam(fx.beam, from, from + forward.Unit * reach, 0.12 + 0.05 * math.sin(clock * 20))
			fx.beam.Color = EYE_COLORS.Cairn or UI.Magenta
			fx.beam.Transparency = 0.15 + 0.6 * (1 - on)
		end
		return CFrame.new(), 0.2
	end,
}

----------------------------------------------------------------------------------------------------
-- Gadget extras (gadgets the Armory Preview has no demo for)

type GadgetFx = (stage: { world: Instance, part: (name: string, size: Vector3, color: Color3, transparency: number?, material: Enum.Material?, shape: Enum.PartType?) -> Part }, center: Vector3, span: number) -> (clock: number) -> ()

local gadgetFx: { [string]: GadgetFx } = {
	field_medkit = function(stage, center, span)
		local rings: { Part } = {}
		for i = 1, 3 do
			rings[i] = stage.part("HealRing" .. i, Vector3.new(0.05, 1, 1), GOOD, 1, Enum.Material.Neon, Enum.PartType.Cylinder)
		end
		return function(clock: number)
			for i, ring in rings do
				local u = (clock * 0.6 + (i - 1) / #rings) % 1
				placeDisc(ring, center + Vector3.new(0, -span * 0.4 + u * span * 1.4, 0), span * (0.55 + 0.35 * u), 0.04)
				ring.Transparency = 0.3 + 0.7 * u
			end
		end
	end,
	recon_pulse = function(stage, center, span)
		local ring = stage.part("Pulse", Vector3.new(0.05, 1, 1), UI.Cyan, 1, Enum.Material.Neon, Enum.PartType.Cylinder)
		return function(clock: number)
			local u = (clock * 0.7) % 1
			placeDisc(ring, center, span * (0.3 + 2 * u), 0.04)
			ring.Transparency = 0.25 + 0.75 * u
		end
	end,
	kinetic_barrier = function(stage, center, span)
		local wall = stage.part("Barrier", Vector3.new(span * 2, span * 1.4, 0.06), UI.Cyan, 1, Enum.Material.Neon)
		return function(clock: number)
			local u = (clock / 3) % 1
			local up = smooth(window(u, 0, 0.25)) * (1 - smooth(window(u, 0.8, 1)))
			wall.Size = Vector3.new(span * 2, math.max(span * 1.4 * up, 0.02), 0.06)
			wall.CFrame = CFrame.new(center + Vector3.new(0, -span * 0.4 + span * 0.7 * up, -span * 1.2))
			wall.Transparency = 1 - 0.55 * up
		end
	end,
	emp_overcharge = function(stage, center, span)
		local shell = stage.part("Pulse", Vector3.one, UI.Ice, 1, Enum.Material.Neon, Enum.PartType.Ball)
		return function(clock: number)
			local u = (clock * 0.6) % 1
			placeBall(shell, center, span * (0.2 + 1.6 * smooth(u)))
			shell.Transparency = 0.45 + 0.55 * u + (if math.sin(clock * 40) > 0.6 then 0.1 else 0)
		end
	end,
	warp_grapple = function(stage, center, span)
		local line = stage.part("Line", Vector3.new(0.05, 0.05, 1), UI.Cyan, 1, Enum.Material.Neon)
		local hook = stage.part("Hook", Vector3.new(0.25, 0.25, 0.25) * span, UI.Cyan, 1, Enum.Material.Neon)
		return function(clock: number)
			local u = (clock / 2) % 1
			local out = smooth(window(u, 0, 0.4)) * (1 - smooth(window(u, 0.6, 1)))
			local tip = center + Vector3.new(0, span * 0.3, span * 3 * out)
			placeBeam(line, center, tip, 0.05)
			line.Transparency = if out > 0.02 then 0.1 else 1
			hook.CFrame = CFrame.new(tip) * CFrame.Angles(clock * 4, clock * 3, 0)
			hook.Transparency = if out > 0.02 then 0 else 1
		end
	end,
}

local function defaultGadgetFx(stage: any, center: Vector3, span: number): (clock: number) -> ()
	local ring = stage.part("Pulse", Vector3.new(0.05, 1, 1), UI.Cyan, 1, Enum.Material.Neon, Enum.PartType.Cylinder)
	return function(clock: number)
		local u = (clock * 0.7) % 1
		placeDisc(ring, center, span * (0.3 + 1.2 * u), 0.04)
		ring.Transparency = 0.35 + 0.65 * u
	end
end

----------------------------------------------------------------------------------------------------
-- Session (one open preview)

type Session = {
	modal: Modal,
	stage: Frame,
	captionTitle: TextLabel,
	captionText: TextLabel,
	connections: { RBXScriptConnection },
	view: Preview.View?,
	step: ((clock: number, dt: number) -> ())?,
	finished: boolean,
}

local session: Session? = nil

local function finish(s: Session)
	if s.finished then
		return
	end
	s.finished = true
	if session == s then
		session = nil
	end
	for _, conn in s.connections do
		conn:Disconnect()
	end
	table.clear(s.connections)
	local view = s.view
	s.view = nil
	if view then
		view:destroy()
	end
	s.step = nil
	s.modal:destroy()
	ActionPreview.Changed:Fire(false)
end

function ActionPreview.close()
	local s = session
	if s then
		finish(s)
	end
end

function ActionPreview.isOpen(): boolean
	return session ~= nil
end

local function setCaption(s: Session, title: string, text: string)
	if s.captionTitle.Text ~= title then
		s.captionTitle.Text = title
	end
	if s.captionText.Text ~= text then
		s.captionText.Text = text
	end
end

-- Creature: the in-match rig (or CompanionRig / CompanionClips when this branch has them).
local function buildCreature(s: Session, name: string)
	local stage = newStage(s.stage)
	local client = script.Parent.Parent
	local rigModule = optionalModule(script.Parent, "CompanionRig")
	local clipsModule = optionalModule(client:FindFirstChild("Controllers"), "CompanionClips")
	local model: Model? = nil
	if rigModule and typeof(rigModule.create) == "function" then
		local ok, result = pcall(rigModule.create, name)
		if ok and typeof(result) == "Instance" and result:IsA("Model") then
			model = result
		end
	end
	local rig: Model = model or PortFauna.create(name, nil)
	for _, d in rig:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		elseif d:IsA("LuaSourceContainer") then
			d:Destroy()
		end
	end
	rig.Parent = stage.world
	rig:PivotTo(CFrame.identity)
	local _, extent = rig:GetBoundingBox()
	local radius = math.max(extent.Magnitude / 2, 1.5)
	local distance = radius * 2.2 + 7
	stage.camera.CFrame = CFrame.lookAt(Vector3.new(0.55, 0.42, -1).Unit * distance, Vector3.new(0, extent.Y * 0.25, -0.8))

	local ground = stage.part("Ground", Vector3.new(0.2, 18, 18), GROUND, 0.2, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
	local box = rig:GetBoundingBox()
	-- The flyer hovers over the floor; walkers stand on it (their lowest point).
	local floorY = if name == "Aerie" then -1.6 else box.Position.Y - extent.Y / 2
	ground.CFrame = CFrame.new(0, floorY - 0.1, 0) * CFrame.Angles(0, 0, math.pi / 2)

	local fxParts = {
		ring = disc(stage, "FxRing", EYE_COLORS[name] or UI.Cyan),
		ring2 = disc(stage, "FxRing2", EYE_COLORS[name] or UI.Cyan),
		sphere = ball(stage, "FxSphere", UI.Cyan),
		beam = stage.part("FxBeam", Vector3.new(0.1, 0.1, 1), UI.Cyan, 1, Enum.Material.Neon),
		prop = stage.part("FxProp", Vector3.new(4, 5, 0.4), Color3.fromRGB(86, 92, 104), 1),
	}
	local ringColor = fxParts.ring.Color
	local fx: CreatureFx = {
		ring = fxParts.ring,
		ring2 = fxParts.ring2,
		sphere = fxParts.sphere,
		beam = fxParts.beam,
		prop = fxParts.prop,
		hideAll = function()
			fxParts.ring.Transparency = 1
			fxParts.ring.Color = ringColor
			fxParts.ring2.Transparency = 1
			fxParts.sphere.Transparency = 1
			fxParts.beam.Transparency = 1
			fxParts.prop.Transparency = 1
		end,
	}
	fx.hideAll()

	-- Eye glow overlay (2D): one soft dot per eye part.
	local eyeNames: { [string]: boolean } = {}
	for _, n in EYES.PartNames do
		eyeNames[n] = true
	end
	local eyeColor = EYE_COLORS[name] or EYE_COLORS.Default
	type Eye = { part: BasePart, glow: Frame }
	local eyes: { Eye } = {}
	for _, d in rig:GetDescendants() do
		if #eyes >= MAX_EYES then
			break
		end
		if d:IsA("BasePart") and eyeNames[d.Name] then
			local glow = Instance.new("Frame")
			glow.Name = "EyeGlow"
			glow.AnchorPoint = Vector2.new(0.5, 0.5)
			glow.SizeConstraint = Enum.SizeConstraint.RelativeYY
			glow.BackgroundColor3 = eyeColor
			glow.BackgroundTransparency = 0.35
			glow.BorderSizePixel = 0
			glow.ZIndex = 4
			glow.Visible = false
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0.5, 0)
			corner.Parent = glow
			local gradient = Instance.new("UIGradient")
			gradient.Rotation = 90
			gradient.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.75),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(1, 0.75),
			})
			gradient.Parent = glow
			local core = Instance.new("Frame")
			core.Name = "Core"
			core.AnchorPoint = Vector2.new(0.5, 0.5)
			core.Position = UDim2.fromScale(0.5, 0.5)
			core.Size = UDim2.fromScale(0.4, 0.4)
			core.BackgroundColor3 = eyeColor:Lerp(WHITE, 0.6)
			core.BorderSizePixel = 0
			core.ZIndex = 5
			local coreCorner = Instance.new("UICorner")
			coreCorner.CornerRadius = UDim.new(0.5, 0)
			coreCorner.Parent = core
			core.Parent = glow
			glow.Parent = stage.overlay
			table.insert(eyes, { part = d, glow = glow })
		end
	end

	-- Phases: one per ability line ItemStats prints for this creature.
	local stats = ItemStats.companion(name)
	local abilities = sectionLines(stats, "ABILITIES")
	type Phase = { line: ItemStats.Line, fn: PhaseFn }
	local phases: { Phase } = {}
	for _, line in abilities do
		local fn = creaturePhases[line.label]
		if fn and #phases < MAX_CREATURE_PHASES then
			table.insert(phases, { line = line, fn = fn })
		end
	end
	local flap = name == "Aerie"
	local baseY = if flap then 0.4 else 0
	local lastPhase = -1

	s.step = function(clock: number, _dt: number)
		local yaw = clock * 0.3
		local base = CFrame.new(0, baseY, 0) * CFrame.Angles(0, yaw, 0)
		local offset = CFrame.new()
		local gait = 1
		local count = #phases
		if count > 0 then
			local index = math.floor(clock / CREATURE_PHASE_SECONDS) % count + 1
			local u = (clock % CREATURE_PHASE_SECONDS) / CREATURE_PHASE_SECONDS
			local phase = phases[index]
			offset, gait = phase.fn(u, clock, base, fx, rig)
			if index ~= lastPhase then
				lastPhase = index
				setCaption(s, string.upper(name) .. "  /  " .. phase.line.label, phase.line.value)
			end
		else
			fx.hideAll()
		end
		local cf = base * offset
		local angle = if flap
			then math.sin(clock * WILD.FlapRate) * WILD.FlapAngle
			else math.sin(clock * WILD.FlapRate * 0.6 * gait) * WILD.Stride * math.min(gait, 1.5)
		local clips = clipsModule
		local animated = false
		if clips and typeof(clips.animate) == "function" then
			animated = pcall(clips.animate, rig, cf, clock)
		end
		if not animated then
			PortMotion.animate(rig, cf, angle)
		end
		local cameraPos = stage.camera.CFrame.Position
		for _, eye in eyes do
			local partCFrame = eye.part.CFrame
			local at, depth = project(stage, partCFrame.Position)
			local facing = partCFrame.LookVector:Dot((cameraPos - partCFrame.Position).Unit)
			if at and facing > -0.15 and at.X > -0.05 and at.X < 1.05 and at.Y > -0.05 and at.Y < 1.05 then
				local size = math.clamp(0.9 / depth, 0.025, 0.12)
				eye.glow.Visible = true
				eye.glow.Position = UDim2.fromScale(at.X, at.Y)
				eye.glow.Size = UDim2.fromScale(size, size)
				eye.glow.BackgroundTransparency = 0.3 + 0.12 * math.sin(clock * 5)
			else
				eye.glow.Visible = false
			end
		end
	end
	if #phases == 0 then
		setCaption(s, string.upper(name), "")
	end
end

-- Melee / gadget: the Armory's Preview view, plus a small effect for demo-less gadgets.
local function buildItem(s: Session, itemId: string, gadget: boolean)
	local view = Preview.new(s.stage, UDim2.fromScale(1, 1), UDim2.new(), { hideModeToggle = true })
	s.view = view
	view:show(itemId)
	view:setActive(true)
	local stats = ItemStats.forId(itemId)
	local name = if stats then string.upper(stats.name) else string.upper(itemId)
	if gadget then
		setCaption(s, name, lineText(sectionLines(stats, "GADGET"), 3))
	else
		local power = sectionLines(stats, "POWER")
		local title = if power[1] then string.upper(power[1].value) else name
		local rest: { ItemStats.Line } = {}
		for i = 2, #power do
			table.insert(rest, power[i])
		end
		setCaption(s, name .. "  /  " .. title, lineText(rest, 3))
	end
	if not gadget or PREVIEW_DEMO_GADGETS[itemId] then
		return
	end
	local viewport = view.root:FindFirstChild("Viewport")
	local world = if viewport then viewport:FindFirstChild("World") else nil
	if world == nil then
		return
	end
	local holder = Instance.new("Folder")
	holder.Name = "CreatorDemo"
	holder.Parent = world
	local center = Vector3.zero
	local span = 1
	local model: Model? = nil
	for _, child in world:GetChildren() do
		if child:IsA("Model") then
			model = child
			break
		end
	end
	if model then
		local box, extent = model:GetBoundingBox()
		center = box.Position
		span = math.max(extent.X, extent.Y, extent.Z, 0.5)
	end
	local function part(n: string, size: Vector3, color: Color3, transparency: number?, material: Enum.Material?, shape: Enum.PartType?): Part
		local p = Instance.new("Part")
		p.Name = n
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		if shape then
			p.Shape = shape
		end
		p.Size = size
		p.Color = color
		p.Material = material or Enum.Material.SmoothPlastic
		p.Transparency = transparency or 0
		p.Parent = holder
		return p
	end
	if model == nil then
		-- Not in the shop catalogue (the Preview shows nothing): a plain gadget puck stands in.
		local puck = part("Puck", Vector3.new(0.35, 1, 1), Color3.fromRGB(58, 64, 78), 0, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
		puck.CFrame = CFrame.Angles(0, 0, math.pi / 2)
		local lamp = part("Lamp", Vector3.new(0.38, 0.4, 0.4), UI.Cyan, 0, Enum.Material.Neon, Enum.PartType.Cylinder)
		lamp.CFrame = CFrame.Angles(0, 0, math.pi / 2)
	end
	local build = gadgetFx[itemId]
	local fxStage = { world = holder, part = part }
	local stepFx = if build then build(fxStage, center, span) else defaultGadgetFx(fxStage, center, span)
	s.step = function(clock: number, _dt: number)
		stepFx(clock)
	end
end

local function buildCreator(s: Session, entryId: string)
	local entry = CreatorCatalog.get(entryId)
	if entry == nil then
		setCaption(s, "IN ACTION", "Unknown creator item")
		return
	end
	local stage = newStage(s.stage)
	local ground = stage.part("Ground", Vector3.new(0.2, 30, 30), GROUND, 0.1, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
	ground.CFrame = CFrame.new(0, -0.1, 0) * CFrame.Angles(0, 0, math.pi / 2)
	local builder = creatorLoops[entry.previewKind]
	local summary: { ItemStats.Line } = {}
	for i, stat in entry.stats do
		if i > 3 then
			break
		end
		table.insert(summary, { label = stat.label, value = stat.value })
	end
	setCaption(s, string.upper(entry.name), lineText(summary, 3))
	if builder == nil then
		return
	end
	local loop = builder(stage)
	local camera = loop.camera
	if camera then
		stage.camera.CFrame = camera
	else
		stage.camera.CFrame = SIDE_CAMERA
	end
	local period = math.max(loop.period, 0.1)
	s.step = function(clock: number, _dt: number)
		loop.step(clock % period, clock)
	end
end

--- ActionPreview.specFor(itemId): what IN ACTION shows for a shop item, creature or creator id.
--- nil for guns, cosmetics, melee without a power and unknown ids.
function ActionPreview.specFor(itemId: string): PreviewSpec?
	if typeof(itemId) ~= "string" then
		return nil
	end
	local stats = ItemStats.forId(itemId)
	if stats == nil then
		return nil
	end
	if stats.kind == "Companion" then
		return { kind = "Creature", name = stats.name }
	elseif stats.kind == "Melee" then
		if hasSection(stats, "POWER") then
			return { kind = "Melee", itemId = stats.id }
		end
	elseif stats.kind == "Gadget" then
		return { kind = "Gadget", itemId = stats.id }
	elseif stats.kind == "Creator" then
		return { kind = "Creator", entryId = stats.id }
	end
	return nil
end

--- ActionPreview.open(spec): opens the IN ACTION modal (closing any open preview first).
function ActionPreview.open(spec: PreviewSpec)
	if typeof(spec) ~= "table" then
		return
	end
	local raw = spec :: any
	local kind = raw.kind
	ActionPreview.close()
	local compact = Kit.isTouch()
	local modal = Kit.modal("CreatorPreview", {
		title = "IN ACTION",
		exclusive = false,
		displayOrder = UI.PopupDisplayOrder,
		size = if compact then SIZE_COMPACT else SIZE,
	})
	local captionH = if compact then CAPTION_H_COMPACT else CAPTION_H

	local stageFrame = Instance.new("Frame")
	stageFrame.Name = "Stage"
	stageFrame.Size = UDim2.new(1, 0, 1, -(captionH + 6))
	stageFrame.BackgroundColor3 = WHITE
	stageFrame.BorderSizePixel = 0
	stageFrame.ClipsDescendants = true
	stageFrame.Parent = modal.body
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new(BACKDROP_TOP, BACKDROP_BOTTOM)
	gradient.Parent = stageFrame
	local stageCorner = Instance.new("UICorner")
	stageCorner.CornerRadius = UDim.new(0, 6)
	stageCorner.Parent = stageFrame

	local caption = Instance.new("Frame")
	caption.Name = "Caption"
	caption.Size = UDim2.new(1, 0, 0, captionH)
	caption.Position = UDim2.new(0, 0, 1, 0)
	caption.AnchorPoint = Vector2.new(0, 1)
	caption.BackgroundColor3 = UI.Glass
	caption.BackgroundTransparency = UI.GlassTransparency
	caption.BorderSizePixel = 0
	caption.Parent = modal.body
	local accent = Instance.new("Frame")
	accent.Name = "Accent"
	accent.Size = UDim2.new(0, 4, 1, -12)
	accent.Position = UDim2.fromOffset(6, 6)
	accent.BackgroundColor3 = UI.Magenta
	accent.BorderSizePixel = 0
	accent.Parent = caption
	local captionTitle = Kit.text(caption, "", UDim2.new(1, -24, 0, 18), UDim2.fromOffset(18, 4), nil, {
		name = "Title",
		font = FONTS.Heavy,
		textSize = if compact then 15 else 14,
		color = UI.Cyan,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local captionText = Kit.text(caption, "", UDim2.new(1, -24, 1, -24), UDim2.fromOffset(18, 22), nil, {
		name = "Detail",
		font = FONTS.Bold,
		maxTextSize = if compact then 14 else 13,
		color = UI.Text,
		alignX = Enum.TextXAlignment.Left,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})

	local s: Session = {
		modal = modal,
		stage = stageFrame,
		captionTitle = captionTitle,
		captionText = captionText,
		connections = {},
		view = nil,
		step = nil,
		finished = false,
	}
	session = s

	local ok, err = pcall(function()
		if kind == "Creature" and typeof(raw.name) == "string" then
			local stats = ItemStats.companion(raw.name)
			buildCreature(s, if stats then stats.name else raw.name)
		elseif (kind == "Melee" or kind == "Gadget") and typeof(raw.itemId) == "string" then
			buildItem(s, raw.itemId, kind == "Gadget")
		elseif kind == "Creator" and typeof(raw.entryId) == "string" then
			buildCreator(s, raw.entryId)
		else
			setCaption(s, "IN ACTION", "Nothing to show for this item")
		end
	end)
	if not ok then
		warn("[Creator] IN ACTION preview failed: " .. tostring(err))
		setCaption(s, "IN ACTION", "Preview unavailable")
		s.step = nil
	end

	local started = os.clock()
	table.insert(s.connections, RunService.RenderStepped:Connect(function(dt: number)
		local step = s.step
		if step == nil or session ~= s then
			return
		end
		local stepOk, stepErr = pcall(step, os.clock() - started, dt)
		if not stepOk then
			s.step = nil -- one warning, then the loop stops instead of erroring every frame
			warn("[Creator] IN ACTION loop stopped: " .. tostring(stepErr))
		end
	end))
	-- However it closes (close button, backdrop, Kit.closeAll, code), everything is torn down.
	modal.Closed:Connect(function()
		finish(s)
	end)
	-- A respawn or a removed PlayerGui takes the ScreenGui with it: tear down too.
	table.insert(s.connections, modal.gui.AncestryChanged:Connect(function()
		if modal.gui.Parent == nil and session == s then
			finish(s)
		end
	end))
	modal:open()
	ActionPreview.Changed:Fire(true)
end

return ActionPreview
