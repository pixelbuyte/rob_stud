--!strict
-- The Armory's large preview (EQUIPMENT_SPEC.md section 5): the REAL model, built with RigBuilder
-- (the imported Blender mesh when it is in ReplicatedStorage.BlacklineAssets, else its proxy rig,
-- else boxes from the rig's part bounds) inside a ViewportFrame + WorldModel.
--   * Auto-framed from the model's bounding box; an orbit camera turns around it.
--   * Rotate: drag (mouse or finger); the ROTATE button toggles a slow turntable. ZOOM steps in
--     (the mouse wheel also zooms). RESET returns to the default view.
--   * MODEL / EQUIPPED: the item alone, or a copy of the player's own avatar holding it. Guns use a
--     display low-ready across the body (shop mockups): right hand on the Grip socket by the right
--     hip, barrel forward-left, left hand on the Support socket, both elbows bent by two-bone IK
--     (reachArm). Melee keeps RigBuilder.worldHoldC0; gadgets sit on their mount part or in the
--     right hand. Preview.new(..., { hideModeToggle = true }) hides the MODEL / EQUIPPED buttons
--     when the screen draws its own toggle and calls setMode.
--   * Dark warehouse backdrop with an orange floor line (shop mockup "Forge").
--   * Gadgets and powered melee loop a small demo of what they do (drone rotors and hover, the
--     charge's clamps closing and blinking, a decoy hologram forming, the ghost cloak fading, the
--     melee power's windup, impact ring, dash afterimages or eruptions) and a numbered usage
--     step under the model, from Progression.ShopCatalog[id].steps.
-- Every model part is anchored, non-colliding and non-query; animated parts are posed directly
-- (part.CFrame = handle * C0 * Transform * C1:Inverse()), so nothing depends on joint solving in
-- a ViewportFrame. Showing another item, clear() and destroy() destroy the old models (no leaks).
-- The render loop only runs while setActive(true).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Progression = require(Shared.Progression)
local Registry = require(Shared.Weapons.Registry)
local Gadgets = require(Shared.Weapons.Gadgets)
local RigBuilder = require(Shared.Weapons.RigBuilder)
local Skins = require(Shared.Skins)
local ProxyRigs = require(Shared.Weapons.ProxyRigs)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)

type ShopItem = Progression.ShopItem
type Button = Kit.Button

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local Preview = {}

export type Mode = "Model" | "Equipped"

export type View = {
	root: Frame,
	show: (self: View, id: string?) -> (),
	setMode: (self: View, mode: Mode) -> (),
	getMode: (self: View) -> Mode,
	setActive: (self: View, active: boolean) -> (),
	clear: (self: View) -> (),
	destroy: (self: View) -> (),
}

-- Look and feel (presentation only, not gameplay tuning).
local FOV = 30
local FIT = 0.92 -- < 1 frames a little tighter than the bounding sphere
local ZOOM_STEPS = { 1, 0.72, 0.52 }
local ZOOM_MIN, ZOOM_MAX = 0.4, 1.6
local SPIN_SPEED = 0.45 -- radians per second on the turntable
local DRAG_YAW = 0.012 -- radians per pixel
local DRAG_PITCH = 0.008
local PITCH_MIN, PITCH_MAX = -1.25, 0.7
local STEP_SECONDS = 2.4 -- each usage step shows this long
local BACKDROP_TOP = Color3.fromRGB(40, 42, 49) -- dark warehouse (shop mockup "Forge")
local BACKDROP_BOTTOM = Color3.fromRGB(13, 14, 17)
local FLOOR_GLOW = Color3.fromRGB(255, 122, 26)
local HOLO = Color3.fromRGB(70, 210, 255)

type Rig = {
	model: Model,
	handle: BasePart,
	parts: { [string]: BasePart },
	motors: { [string]: Motor6D },
	sockets: { [string]: Attachment },
}

type Demo = "drone" | "charge" | "decoy" | "ghost" | "power" | "tracer" | "charm" | "none"
type Piece = { name: string, size: Vector3, at: Vector3 }

-- Model building -----------------------------------------------------------------------------------

local function anchorAll(model: Instance)
	for _, item in model:GetDescendants() do
		if item:IsA("BasePart") then
			item.Anchored = true
			item.CanCollide = false
			item.CanQuery = false
			item.CanTouch = false
			item.CastShadow = false
		end
	end
end

local function assetOf(item: ShopItem): string
	local def = Registry.get(if item.kind == "Skin" and item.weapon then item.weapon else item.id)
	if def then
		return def.asset
	end
	local gadget = Gadgets.get(item.id)
	if gadget then
		return gadget.asset
	end
	return item.id
end

local function fromRigBuilder(asset: string): Rig?
	local ok, result = pcall(RigBuilder.build, asset)
	if not ok or typeof(result) ~= "table" then
		return nil
	end
	local built = result :: RigBuilder.Built
	return { model = built.model, handle = built.handle, parts = built.parts, motors = built.motors, sockets = built.sockets }
end

local function vecColor(v: ProxyRigs.Vec?, fallback: Color3): Color3
	if v == nil then
		return fallback
	end
	return Color3.fromRGB(v[1], v[2], v[3])
end

-- Boxes from the exported rig's part bounds: the real proportions while neither the mesh nor a
-- proxy rig exists yet.
local function fromBounds(asset: string): Rig?
	local rig = RigBuilder.meshRig(asset)
	if rig == nil then
		return nil
	end
	local model = Instance.new("Model")
	model.Name = asset
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.2, 0.2, 0.2)
	handle.Transparency = 1
	handle.CFrame = CFrame.identity
	handle.Parent = model
	model.PrimaryPart = handle
	local parts: { [string]: BasePart } = {}
	local motors: { [string]: Motor6D } = {}
	for name, info in rig.parts do
		local lo, hi = info.bboxMin, info.bboxMax
		local size = Vector3.new(math.abs(hi[1] - lo[1]), math.abs(hi[3] - lo[3]), math.abs(hi[2] - lo[2]))
		local center = RigBuilder.toRoblox({ (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2, (lo[3] + hi[3]) / 2 })
		local part = Instance.new("Part")
		part.Name = name
		part.Size = Vector3.new(math.max(size.X, 0.05), math.max(size.Y, 0.05), math.max(size.Z, 0.05))
		part.CFrame = CFrame.new(center)
		local glow = name == "Glow" or name == "Screen" or name == "Lens" or name == "EmitterLens"
		part.Material = if glow then Enum.Material.Neon else Enum.Material.SmoothPlastic
		part.Color = if glow then vecColor(info.glowColor, COLORS.Orange) else Color3.fromRGB(43, 45, 49)
		part.Transparency = if glow then 0.35 else 0
		part.Parent = model
		parts[name] = part
		local pivot = CFrame.new(RigBuilder.toRoblox(info.pivot))
		local motor = Instance.new("Motor6D")
		motor.Name = name
		motor.Part0 = handle
		motor.Part1 = part
		motor.C0 = pivot
		motor.C1 = part.CFrame:Inverse() * pivot
		motor.Parent = handle
		motors[name] = motor
	end
	local sockets: { [string]: Attachment } = {}
	for name, v in rig.sockets do
		local attachment = Instance.new("Attachment")
		attachment.Name = name
		attachment.Position = RigBuilder.toRoblox(v)
		attachment.Parent = handle
		sockets[name] = attachment
	end
	return { model = model, handle = handle, parts = parts, motors = motors, sockets = sockets }
end

local function neon(name: string, size: Vector3, color: Color3, transparency: number, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Transparency = transparency
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

-- The Signal Tag charm from parts (no mesh exists for it yet).
local function charmModel(): Rig
	local model = Instance.new("Model")
	model.Name = "charm_signal_tag"
	local handle = neon("Handle", Vector3.new(0.2, 0.2, 0.2), COLORS.Text, 1, model)
	model.PrimaryPart = handle
	local tag = neon("Tag", Vector3.new(0.9, 1.3, 0.1), Color3.fromRGB(34, 37, 44), 0, model)
	tag.Material = Enum.Material.SmoothPlastic
	tag.CFrame = CFrame.new(0, -0.75, 0)
	local stripeA = neon("StripeA", Vector3.new(0.12, 0.6, 0.12), COLORS.Cyan, 0, model)
	stripeA.CFrame = CFrame.new(-0.12, -0.75, 0) * CFrame.Angles(0, 0, math.rad(-20))
	local stripeB = neon("StripeB", Vector3.new(0.12, 0.6, 0.12), COLORS.Cyan, 0, model)
	stripeB.CFrame = CFrame.new(0.14, -0.75, 0) * CFrame.Angles(0, 0, math.rad(-20))
	local ring = neon("Ring", Vector3.new(0.06, 0.32, 0.32), Color3.fromRGB(170, 176, 186), 0, model)
	ring.Material = Enum.Material.Metal
	ring.Shape = Enum.PartType.Cylinder
	ring.CFrame = CFrame.new(0, 0.02, 0)
	return { model = model, handle = handle, parts = { Tag = tag }, motors = {}, sockets = {} }
end

-- Avatar ------------------------------------------------------------------------------------------

local function cloneAvatar(): Model?
	local character = player.Character
	if character == nil or character:FindFirstChild("HumanoidRootPart") == nil then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return nil
	end
	local was = character.Archivable
	character.Archivable = true
	local ok, copy = pcall(function(): Model?
		return character:Clone() :: Model?
	end)
	character.Archivable = was
	if not ok or copy == nil then
		return nil
	end
	local avatar = copy :: Model
	avatar.Name = "Operator"
	for _, item in avatar:GetDescendants() do
		if item:IsA("LuaSourceContainer") or item:IsA("ForceField") or item:IsA("Tool") or item:IsA("IKControl")
			or item:IsA("Sound") or item:IsA("ParticleEmitter") or item:IsA("BillboardGui") then
			item:Destroy()
		elseif item:IsA("Model") and (item.Name == "BlacklineWorldWeapon" or string.sub(item.Name, 1, 16) == "BlacklineGadget_") then
			item:Destroy()
		end
	end
	for _, item in avatar:GetDescendants() do
		if item:IsA("BasePart") then
			item.LocalTransparencyModifier = 0
		elseif item:IsA("Decal") then
			item.LocalTransparencyModifier = 0
		end
	end
	anchorAll(avatar)
	local avatarHumanoid = avatar:FindFirstChildOfClass("Humanoid")
	if avatarHumanoid then
		avatarHumanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		avatarHumanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end
	avatar:PivotTo(CFrame.new())
	return avatar
end

-- Turns an R15 arm (upper arm, lower arm, hand) about its shoulder so the hand points at `target`.
local function aimArm(avatar: Model, side: string, target: Vector3)
	local upperFound = avatar:FindFirstChild(side .. "UpperArm")
	local lowerFound = avatar:FindFirstChild(side .. "LowerArm")
	local handFound = avatar:FindFirstChild(side .. "Hand")
	if not (upperFound and upperFound:IsA("BasePart") and lowerFound and lowerFound:IsA("BasePart") and handFound and handFound:IsA("BasePart")) then
		return
	end
	local upper = upperFound :: BasePart
	local lower = lowerFound :: BasePart
	local hand = handFound :: BasePart
	local rig = upper:FindFirstChild(side .. "ShoulderRigAttachment")
	local shoulder = if rig and rig:IsA("Attachment") then rig.WorldPosition else upper.Position + upper.CFrame.UpVector * upper.Size.Y / 2
	local current = hand.Position - shoulder
	local wanted = target - shoulder
	if current.Magnitude < 1e-3 or wanted.Magnitude < 1e-3 then
		return
	end
	local turn = CFrame.fromRotationBetweenVectors(current.Unit, wanted.Unit)
	local around = CFrame.new(shoulder) * turn * CFrame.new(-shoulder)
	local arm: { BasePart } = { upper, lower, hand }
	for _, part in arm do
		part.CFrame = around * part.CFrame
	end
end

local function attachmentAt(part: BasePart, name: string): Vector3?
	local found = part:FindFirstChild(name)
	if found and found:IsA("Attachment") then
		return found.WorldPosition
	end
	return nil
end

-- Two-bone IK for an R15 arm: the elbow bends so the hand's grip point lands on `target`, the elbow
-- pointing toward `pole` (a world direction). Upper arm turns about the shoulder, then the lower arm
-- and hand (kept rigid together) turn about the new elbow. Returns false for a non-R15 arm.
local function reachArm(avatar: Model, side: string, target: Vector3, pole: Vector3): boolean
	local upperFound = avatar:FindFirstChild(side .. "UpperArm")
	local lowerFound = avatar:FindFirstChild(side .. "LowerArm")
	local handFound = avatar:FindFirstChild(side .. "Hand")
	if not (upperFound and upperFound:IsA("BasePart") and lowerFound and lowerFound:IsA("BasePart") and handFound and handFound:IsA("BasePart")) then
		return false
	end
	local upper = upperFound :: BasePart
	local lower = lowerFound :: BasePart
	local hand = handFound :: BasePart
	local shoulder = attachmentAt(upper, side .. "ShoulderRigAttachment")
	local elbow = attachmentAt(upper, side .. "ElbowRigAttachment")
	if shoulder == nil or elbow == nil then
		return false
	end
	local s = shoulder :: Vector3
	local e = elbow :: Vector3
	local g = attachmentAt(hand, side .. "GripAttachment") or hand.Position
	local a = (e - s).Magnitude
	local b = (g - e).Magnitude
	local toTarget = target - s
	if a < 1e-3 or b < 1e-3 or toTarget.Magnitude < 1e-3 then
		return false
	end
	local d = math.clamp(toTarget.Magnitude, math.abs(a - b) + 1e-3, a + b - 1e-3)
	local u = toTarget.Unit
	local p = pole - u * pole:Dot(u)
	if p.Magnitude < 1e-3 then
		p = Vector3.new(0, -1, 0) - u * -u.Y
	end
	p = p.Unit
	local cosA = math.clamp((a * a + d * d - b * b) / (2 * a * d), -1, 1)
	local sinA = math.sqrt(1 - cosA * cosA)
	local newElbow = s + u * (a * cosA) + p * (a * sinA)
	local reach = s + u * d
	-- Upper arm (and, rigidly with it for now, the lower arm and hand) about the shoulder.
	local turnUpper = CFrame.new(s) * CFrame.fromRotationBetweenVectors((e - s).Unit, (newElbow - s).Unit) * CFrame.new(-s)
	upper.CFrame = turnUpper * upper.CFrame
	lower.CFrame = turnUpper * lower.CFrame
	hand.CFrame = turnUpper * hand.CFrame
	-- Lower arm and hand about the new elbow onto the target.
	local movedGrip = turnUpper * g
	local fromDir = movedGrip - newElbow
	local toDir = reach - newElbow
	if fromDir.Magnitude > 1e-3 and toDir.Magnitude > 1e-3 then
		local turnLower = CFrame.new(newElbow) * CFrame.fromRotationBetweenVectors(fromDir.Unit, toDir.Unit) * CFrame.new(-newElbow)
		lower.CFrame = turnLower * lower.CFrame
		hand.CFrame = turnLower * hand.CFrame
	end
	return true
end

-- Display hold for the Armory (not the in-match hold): a relaxed low-ready across the body, as on
-- the shop mockups. Right hand on the grip near the right hip, the stock tucked by the right side,
-- the barrel pointing forward-left and a little down, so the gun shows broadside to the default
-- front three-quarter camera; the left hand on the handguard with the elbow bent under it.
-- Offsets are for a 1.6-stud-tall UpperTorso and scale with the avatar.
local DISPLAY_GRIP_RIFLE = Vector3.new(0.62, -0.5, -0.62)
local DISPLAY_DIR_RIFLE = Vector3.new(-0.72, -0.2, -0.66)
local DISPLAY_GRIP_SIDEARM = Vector3.new(0.3, -0.55, -0.95)
local DISPLAY_DIR_SIDEARM = Vector3.new(-0.45, -0.3, -0.84)
local POLE_RIGHT = Vector3.new(0.7, -1, 0.45) -- elbows hang down and out, torso space
local POLE_LEFT = Vector3.new(-0.8, -1, 0.05)

local function gripPoint(rig: Rig): Vector3
	local grip = rig.sockets.Grip
	return if grip then grip.WorldPosition else rig.handle.Position
end

-- Puts the item rig in the avatar's hands (or on its mount for worn gadgets).
local function holdOn(avatar: Model, item: ShopItem, rig: Rig)
	local def = Registry.get(item.id)
	local torso = avatar:FindFirstChild("UpperTorso") or avatar:FindFirstChild("Torso")
	if def and torso and torso:IsA("BasePart") then
		local torsoCF = torso.CFrame
		local scale = torso.Size.Y / 1.6
		if def.slot == "Melee" then
			rig.model:PivotTo(torsoCF * RigBuilder.worldHoldC0(def, 0))
			if not reachArm(avatar, "Right", gripPoint(rig), torsoCF:VectorToWorldSpace(POLE_RIGHT)) then
				aimArm(avatar, "Right", gripPoint(rig))
			end
			return
		end
		local sidearm = def.category == "Sidearm"
		local gripLocal = (if sidearm then DISPLAY_GRIP_SIDEARM else DISPLAY_GRIP_RIFLE) * scale
		local dir = torsoCF:VectorToWorldSpace((if sidearm then DISPLAY_DIR_SIDEARM else DISPLAY_DIR_RIFLE).Unit)
		local gripWorld = torsoCF:PointToWorldSpace(gripLocal)
		-- Point the rig along `dir`, upright (slight cant comes from the downward pitch), then slide it
		-- so its Grip socket sits exactly on the hand spot.
		local facing = CFrame.lookAt(gripWorld, gripWorld + dir, Vector3.yAxis)
		local pivotToGrip = rig.model:GetPivot():ToObjectSpace(CFrame.new(gripPoint(rig)))
		rig.model:PivotTo(facing * CFrame.new(-pivotToGrip.Position))
		rig.model:PivotTo(rig.model:GetPivot() + (gripWorld - gripPoint(rig)))
		local grip = gripPoint(rig)
		if not reachArm(avatar, "Right", grip, torsoCF:VectorToWorldSpace(POLE_RIGHT)) then
			aimArm(avatar, "Right", grip)
		end
		local support = rig.sockets.Support
		local supportAt = if support then support.WorldPosition else grip + facing:VectorToWorldSpace(Vector3.new(-0.12, -0.12, 0.05))
		if not reachArm(avatar, "Left", supportAt, torsoCF:VectorToWorldSpace(POLE_LEFT)) then
			aimArm(avatar, "Left", supportAt)
		end
		return
	end
	local gadget = Gadgets.get(item.id)
	local mountName = if gadget then gadget.mountPart else nil
	local mount = if mountName then avatar:FindFirstChild(mountName) else nil
	if gadget and mount and mount:IsA("BasePart") then
		rig.model:PivotTo(mount.CFrame * (gadget.mountOffset or CFrame.identity))
		return
	end
	local hand = avatar:FindFirstChild("RightHand") or avatar:FindFirstChild("Right Arm")
	if hand and hand:IsA("BasePart") then
		aimArm(avatar, "Right", avatar:GetPivot() * Vector3.new(0.9, 0.3, -1.6))
		rig.model:PivotTo(hand.CFrame * CFrame.new(0, -hand.Size.Y / 2 - 0.15, 0))
	end
end

-- Demos -------------------------------------------------------------------------------------------

local function demoFor(item: ShopItem): Demo
	if item.id == "recon_drone" then
		return "drone"
	elseif item.id == "breach_charge" then
		return "charge"
	elseif item.id == "decoy_projector" then
		return "decoy"
	elseif item.id == "ghost_module" then
		return "ghost"
	elseif item.power ~= nil then
		return "power"
	elseif item.kind == "Tracer" then
		return "tracer"
	elseif item.kind == "Charm" then
		return "charm"
	end
	return "none"
end

local function smooth(x: number): number
	local t = math.clamp(x, 0, 1)
	return t * t * (3 - 2 * t)
end

-- Poses one rig part about its hinge: the joint formula, applied directly.
local function solve(rig: Rig, name: string, transform: CFrame)
	local motor = rig.motors[name]
	local part = rig.parts[name]
	if motor == nil or part == nil then
		return
	end
	motor.Transform = transform
	local before = part.CFrame
	part.CFrame = rig.handle.CFrame * motor.C0 * transform * motor.C1:Inverse()
	-- Proxy rigs weld extra boxes ("<name>Piece") to the part; anchored welds don't follow, so
	-- carry them along by the same move.
	local delta = part.CFrame * before:Inverse()
	local pieceName = name .. "Piece"
	for _, child in rig.model:GetChildren() do
		if child.Name == pieceName and child:IsA("BasePart") then
			child.CFrame = delta * child.CFrame
		end
	end
end

-- View --------------------------------------------------------------------------------------------

export type Options = {
	hideModeToggle: boolean?, -- the screen draws its own "On My Avatar | Model Only" toggle and calls setMode
}

function Preview.new(parent: Instance, size: UDim2, position: UDim2, opts: Options?): View
	local hideModeToggle = opts ~= nil and opts.hideModeToggle == true
	local root: Frame = Kit.new("Frame", {
		Name = "Preview",
		Size = size,
		Position = position,
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		ZIndex = 1,
	}, parent)
	-- A dark warehouse backdrop (its own frame, so the gradient never tints the 3D view).
	local backdrop: Frame = Kit.new("Frame", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		ZIndex = 1,
	}, root)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 6) }, backdrop)
	Kit.new("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(BACKDROP_TOP, BACKDROP_BOTTOM),
	}, backdrop)
	-- A soft orange floor line under the avatar's feet, like the warehouse light strips on the mockup.
	local floorGlow: Frame = Kit.new("Frame", {
		Name = "FloorGlow",
		Size = UDim2.new(0.8, 0, 0, 3),
		Position = UDim2.fromScale(0.5, 0.88),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = COLORS.Orange,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, backdrop)
	Kit.new("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0.4),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, floorGlow)
	local viewport: ViewportFrame = Kit.new("ViewportFrame", {
		Name = "Viewport",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Active = true,
		Ambient = Color3.fromRGB(150, 152, 162),
		LightColor = Color3.fromRGB(255, 248, 238),
		LightDirection = Vector3.new(-0.45, -1, -0.55),
		ZIndex = 2,
	}, root)
	local world: WorldModel = Kit.new("WorldModel", { Name = "World" }, viewport)
	local camera: Camera = Kit.new("Camera", { Name = "PreviewCamera", FieldOfView = FOV }, viewport)
	viewport.CurrentCamera = camera

	local empty = Kit.text(root, "", UDim2.new(1, -24, 0, 40), UDim2.fromScale(0.5, 0.45), Vector2.new(0.5, 0.5), {
		name = "Empty",
		font = FONTS.Heavy,
		textSize = 13,
		color = COLORS.Muted,
		wrap = true,
		zIndex = 3,
	})

	-- Controls: ROTATE / ZOOM / RESET (top right), MODEL / EQUIPPED (bottom centre).
	local tools: Frame = Kit.new("Frame", {
		Name = "Tools",
		Size = UDim2.fromOffset(192, 44),
		Position = UDim2.new(1, -4, 0, 4),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, root)
	Kit.list(tools, Enum.FillDirection.Horizontal, 4, Enum.HorizontalAlignment.Right)
	local rotateButton = Kit.button(tools, "ROTATE", { name = "Rotate", size = UDim2.fromOffset(66, 44), textSize = 10, layoutOrder = 1, zIndex = 3 })
	local zoomButton = Kit.button(tools, "ZOOM", { name = "Zoom", size = UDim2.fromOffset(56, 44), textSize = 10, layoutOrder = 2, zIndex = 3 })
	local resetButton = Kit.button(tools, "RESET", { name = "Reset", size = UDim2.fromOffset(60, 44), textSize = 10, layoutOrder = 3, zIndex = 3 })

	local toggle: Frame = Kit.new("Frame", {
		Name = "ModeToggle",
		Size = UDim2.fromOffset(176, 44),
		Position = UDim2.new(0.5, 0, 1, -4),
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, root)
	Kit.list(toggle, Enum.FillDirection.Horizontal, 4, Enum.HorizontalAlignment.Center)
	local modelButton = Kit.button(toggle, "MODEL", { name = "Model", size = UDim2.fromOffset(84, 44), textSize = 12, layoutOrder = 1, zIndex = 3 })
	local equippedButton = Kit.button(toggle, "EQUIPPED", { name = "Equipped", size = UDim2.fromOffset(88, 44), textSize = 12, layoutOrder = 2, zIndex = 3 })

	local stepChip = Kit.panel(root, UDim2.new(1, -12, 0, 32), UDim2.new(0, 6, 1, -54), Vector2.new(0, 1), {
		name = "Step",
		style = "fill",
		color = COLORS.Graphite,
		transparency = 0.12,
		sliceScale = 0.5,
		zIndex = 3,
	})
	stepChip.Visible = false
	local stepNumber = Kit.text(stepChip, "1", UDim2.fromOffset(22, 22), UDim2.new(0, 6, 0.5, 0), Vector2.new(0, 0.5), {
		name = "Number",
		font = FONTS.Heavy,
		textSize = 13,
		color = COLORS.Orange,
		zIndex = 4,
	})
	local stepText = Kit.text(stepChip, "", UDim2.new(1, -36, 1, -4), UDim2.new(0, 30, 0.5, 0), Vector2.new(0, 0.5), {
		name = "Text",
		font = FONTS.Bold,
		textSize = 10,
		alignX = Enum.TextXAlignment.Left,
		wrap = true,
		zIndex = 4,
	})

	-- State ---------------------------------------------------------------------------------------
	local currentItem: ShopItem? = nil
	local mode: Mode = "Model"
	local rig: Rig? = nil
	local avatar: Model? = nil
	local fx: Folder = Kit.new("Folder", { Name = "Fx" }, world)
	local demo: Demo = "none"
	local base = CFrame.identity -- the item's rest pivot
	local restExtent = Vector3.one -- the item's bounding box size at rest
	local span = 1 -- its largest side
	local focus = Vector3.zero
	local radius = 2
	local defaultYaw, defaultPitch = math.pi / 2 + 0.25, -0.12
	local yaw, pitch, zoom = defaultYaw, defaultPitch, 1
	local zoomIndex = 1
	local spinning = false
	local startedAt = os.clock()
	local active = false
	local stepConn: RBXScriptConnection? = nil
	local dragInput: InputObject? = nil
	local dragLast = Vector2.zero
	-- Demo pieces (rebuilt per item, children of fx or of the rig model).
	local ring: Part? = nil
	local ghosts: { Model } = {}
	local rocks: { Part } = {}
	local holo: { { part: Part, offset: CFrame, height: number } } = {}
	local beam: Part? = nil
	local rounds: { Part } = {}
	local fadeParts: { { part: BasePart, base: number } } = {}
	local fadeDecals: { { decal: Decal, base: number } } = {}
	local screenPart: BasePart? = nil
	local screenBase = 0
	local partRest: { [BasePart]: CFrame } = {}

	local function clearDemo()
		fx:ClearAllChildren()
		ring = nil
		table.clear(ghosts)
		table.clear(rocks)
		table.clear(holo)
		beam = nil
		table.clear(rounds)
		table.clear(fadeParts)
		table.clear(fadeDecals)
		screenPart = nil
		table.clear(partRest)
	end

	local function clearModels()
		clearDemo()
		local r = rig
		rig = nil
		if r then
			r.model:Destroy()
		end
		local a = avatar
		avatar = nil
		if a then
			a:Destroy()
		end
	end

	local function updateCamera()
		local dist = radius / math.sin(math.rad(FOV / 2)) * FIT * zoom
		camera.FieldOfView = FOV
		camera.CFrame = CFrame.new(focus) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0) * CFrame.new(0, 0, dist)
	end

	local function frameOn(model: Model)
		local box, extent = model:GetBoundingBox()
		focus = box.Position
		radius = math.max(extent.Magnitude / 2, 0.4)
	end

	local function paintControls()
		local item = currentItem
		local canEquip = item ~= nil and (item.kind == "Weapon" or item.kind == "Melee" or item.kind == "Gadget")
		modelButton:setPrimary(mode == "Model")
		equippedButton:setPrimary(mode == "Equipped")
		equippedButton:setEnabled(canEquip)
		modelButton:setEnabled(item ~= nil)
		rotateButton:setSelected(spinning)
		toggle.Visible = item ~= nil and not hideModeToggle
		tools.Visible = item ~= nil
	end

	local function setupDemo(item: ShopItem, r: Rig)
		clearDemo()
		demo = demoFor(item)
		for _, part in r.parts do
			partRest[part] = part.CFrame
		end
		local _, extent = r.model:GetBoundingBox()
		restExtent = extent
		span = math.max(extent.X, extent.Y, extent.Z, 0.5)
		if demo == "power" then
			local power = item.power
			local color = if power then power.color else COLORS.Orange
			local ringPart = neon("Ring", Vector3.new(0.06, 1, 1), color, 1, fx)
			ringPart.Shape = Enum.PartType.Cylinder
			ring = ringPart
			if power and power.shape == "dash" then
				for index = 1, 2 do
					local copy = r.model:Clone()
					copy.Name = "Afterimage" .. index
					for _, part in copy:GetDescendants() do
						if part:IsA("BasePart") then
							part.Material = Enum.Material.Neon
							part.Color = color
							part.Transparency = 1
							if part:IsA("MeshPart") then
								part.TextureID = ""
							end
						elseif part:IsA("SurfaceAppearance") or part:IsA("Decal") or part:IsA("Texture") then
							part:Destroy()
						end
					end
					copy.Parent = fx
					table.insert(ghosts, copy)
				end
			elseif power and power.shape == "line" then
				for index = 1, 3 do
					local rock = neon("Rocks" .. index, Vector3.new(0.4, 0.5, 0.4) * span * 0.35, color, 1, fx)
					rock.Material = Enum.Material.Basalt
					rock.Color = Color3.fromRGB(58, 40, 34)
					table.insert(rocks, rock)
				end
			end
		elseif demo == "decoy" then
			local height = math.max(span * 2.4, 1.6)
			local pieces: { Piece } = {
				{ name = "Head", size = Vector3.new(0.22, 0.22, 0.22), at = Vector3.new(0, 0.89, 0) },
				{ name = "Torso", size = Vector3.new(0.32, 0.3, 0.14), at = Vector3.new(0, 0.62, 0) },
				{ name = "ArmL", size = Vector3.new(0.1, 0.3, 0.1), at = Vector3.new(-0.22, 0.6, 0) },
				{ name = "ArmR", size = Vector3.new(0.1, 0.3, 0.1), at = Vector3.new(0.22, 0.6, 0) },
				{ name = "LegL", size = Vector3.new(0.12, 0.42, 0.12), at = Vector3.new(-0.08, 0.23, 0) },
				{ name = "LegR", size = Vector3.new(0.12, 0.42, 0.12), at = Vector3.new(0.08, 0.23, 0) },
			}
			-- Stands on the device's floor line, beside it (screen right in the default view).
			local box, ext = r.model:GetBoundingBox()
			local center = r.model:GetPivot():PointToObjectSpace(box.Position)
			local anchorAt = Vector3.new(center.X, center.Y - ext.Y / 2, center.Z - span * 1.6)
			for _, spec in pieces do
				local part = neon(spec.name, spec.size * height, HOLO, 1, fx)
				if spec.name == "Head" then
					part.Shape = Enum.PartType.Ball
				end
				table.insert(holo, { part = part, offset = CFrame.new(anchorAt + spec.at * height), height = spec.at.Y })
			end
			beam = neon("Beam", Vector3.new(0.04, 0.04, 1), HOLO, 1, fx)
		elseif demo == "ghost" then
			local function collect(model: Instance)
				for _, part in model:GetDescendants() do
					if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" and part.Name ~= "Handle" then
						table.insert(fadeParts, { part = part, base = part.Transparency })
					elseif part:IsA("Decal") then
						table.insert(fadeDecals, { decal = part, base = part.Transparency })
					end
				end
			end
			collect(r.model)
			local a = avatar
			if a then
				collect(a)
			end
		elseif demo == "charge" then
			local screen = r.parts.Screen
			if screen then
				screenPart = screen
				screenBase = screen.Transparency
			end
		elseif demo == "tracer" then
			local color = item.color or COLORS.Text
			for index = 1, 3 do
				table.insert(rounds, neon("Round" .. index, Vector3.new(0.12, 0.12, 1.8), color, 1, fx))
			end
		end
	end

	-- Runs every frame while active.
	local function animate(dt: number)
		local r = rig
		local item = currentItem
		if r == nil or item == nil then
			updateCamera()
			return
		end
		if dragInput == nil and spinning then
			yaw += SPIN_SPEED * dt
		end
		local t = os.clock() - startedAt
		local extent = restExtent

		if demo == "drone" then
			if avatar == nil then
				r.model:PivotTo(base * CFrame.new(0, math.sin(t * 2.2) * 0.12 * span, 0))
			end
			for name in r.motors do
				if string.sub(name, 1, 6) == "Rotor_" then
					local dir = if name == "Rotor_FL" or name == "Rotor_BR" then 1 else -1
					solve(r, name, CFrame.Angles(0, t * 38 * dir, 0))
				end
			end
		elseif demo == "charge" then
			local cycle = t % 2.6
			local open = math.rad(30) * (1 - smooth((cycle - 0.3) / 0.35))
			if cycle > 2.3 then
				open = math.rad(30) * smooth((cycle - 2.3) / 0.3)
			end
			solve(r, "Clamp_L", CFrame.Angles(0, open, 0))
			solve(r, "Clamp_R", CFrame.Angles(0, -open, 0))
			local screen = screenPart
			if screen then
				local armed = cycle > 0.65 and cycle < 2.3
				local rate = 2 + 10 * math.clamp((cycle - 0.65) / 1.6, 0, 1)
				screen.Transparency = if armed and math.sin(t * rate * math.pi) < 0 then 0.75 else screenBase
			end
		elseif demo == "decoy" then
			local cycle = t % 3.6
			local form = smooth(cycle / 0.7)
			local fade = smooth((cycle - 2.6) / 0.5)
			local pivot = r.model:GetPivot()
			for _, piece in holo do
				local visible = piece.height <= form + 0.05
				local flicker = 0.08 * math.sin(t * 23 + piece.height * 9)
				piece.part.CFrame = pivot * piece.offset
				piece.part.Transparency = if visible and cycle < 3.1 then math.clamp(0.4 + flicker + fade * 0.6, 0, 1) else 1
			end
			local b = beam
			local lens = r.parts.EmitterLens or r.parts.Screen or r.handle
			if b and #holo > 0 then
				local from = lens.Position
				local to = (pivot * holo[2].offset).Position
				local length = (to - from).Magnitude
				b.Size = Vector3.new(0.04, 0.04, math.max(length, 0.05))
				b.CFrame = CFrame.lookAt(from, to) * CFrame.new(0, 0, -length / 2)
				b.Transparency = if cycle < 0.8 then 0.3 else 1
			end
		elseif demo == "ghost" then
			local cycle = t % 3.6
			local f = smooth((cycle - 0.8) / 0.4) * (1 - smooth((cycle - 2.6) / 0.4))
			for _, entry in fadeParts do
				entry.part.Transparency = entry.base + (1 - entry.base) * 0.85 * f
			end
			for _, entry in fadeDecals do
				entry.decal.Transparency = entry.base + (1 - entry.base) * 0.85 * f
			end
		elseif demo == "power" and avatar == nil then
			local power = item.power
			local cycle = t % 2.8
			local tilt = math.rad(-28) * smooth(cycle / 0.45) + math.rad(60) * smooth((cycle - 0.45) / 0.12)
			tilt -= math.rad(32) * smooth((cycle - 1.3) / 0.5)
			local forward = 0
			local shape = if power then power.shape else "circle"
			local reach = span * 1.8
			if shape == "dash" then
				forward = reach * smooth((cycle - 0.45) / 0.15) * (1 - smooth((cycle - 1.5) / 0.6))
				tilt = math.rad(-15) * smooth(cycle / 0.45) * (1 - smooth((cycle - 0.45) / 0.1))
			end
			local box = base * CFrame.new(0, 0, -forward)
			r.model:PivotTo(box * CFrame.Angles(tilt, 0, 0))
			local floor = focus.Y - extent.Y / 2 - 0.05
			local rg = ring
			if rg then
				local k = math.clamp((cycle - 0.57) / 0.45, 0, 1)
				local size = 0.2 + (span * 1.3) * 2 * k
				local center = if shape == "dash" then focus - Vector3.new(0, 0, forward) else focus
				rg.Size = Vector3.new(0.06, size, size)
				rg.CFrame = CFrame.new(center.X, floor, center.Z) * CFrame.Angles(0, 0, math.pi / 2)
				rg.Transparency = if cycle < 0.57 then (if cycle > 0.1 then 0.75 else 1) else math.clamp(0.15 + k * 0.85, 0, 1)
				if cycle < 0.57 then
					rg.Size = Vector3.new(0.04, span * 2.6, span * 2.6) -- the thin warning ring at the gameplay radius
				end
			end
			for index, ghost in ghosts do
				local lag = reach * (index / 3)
				local show = forward > lag
				ghost:PivotTo(base * CFrame.new(0, 0, -(forward - lag)) * CFrame.Angles(tilt, 0, 0))
				for _, part in ghost:GetDescendants() do
					if part:IsA("BasePart") then
						part.Transparency = if show and part.Name ~= "Handle" then 0.55 + 0.15 * index else 1
					end
				end
			end
			for index, rock in ipairs(rocks) do
				local at = 0.6 + (index - 1) * 0.15
				local k = math.clamp((cycle - at) / 0.25, 0, 1)
				local gone = smooth((cycle - 1.9) / 0.4)
				local z = -reach * (index / 3) * 1.4
				rock.CFrame = CFrame.new(focus.X, floor + rock.Size.Y * (k - 0.5), focus.Z + z) * CFrame.Angles(0, index * 1.3, math.rad(12))
				rock.Transparency = if cycle >= at then math.clamp(gone, 0, 1) else 1
			end
		elseif demo == "tracer" then
			for index, round in ipairs(rounds) do
				local k = ((t + index * 0.23) % 0.7) / 0.7
				round.CFrame = CFrame.new(0, (index - 2) * 0.35, 3.2 - 6.4 * k)
				round.Transparency = if k < 0.92 then 0 else 1
			end
		end
		updateCamera()

		-- Usage steps.
		local steps = item.steps
		if steps and #steps > 0 then
			local index = math.floor(t / STEP_SECONDS) % #steps + 1
			stepNumber.Text = tostring(index)
			stepText.Text = steps[index]
		end
	end

	local function stopLoop()
		local conn = stepConn
		stepConn = nil
		if conn then
			conn:Disconnect()
		end
	end

	local function startLoop()
		if stepConn then
			return
		end
		stepConn = RunService.RenderStepped:Connect(animate)
	end

	local function rebuild()
		clearModels()
		local item = currentItem
		empty.Text = ""
		stepChip.Visible = false
		if item == nil then
			paintControls()
			return
		end
		local r: Rig?
		if item.kind == "Tracer" then
			r = nil
		elseif item.kind == "Charm" then
			r = charmModel()
		else
			local asset = assetOf(item)
			r = fromRigBuilder(asset) or fromBounds(asset)
			-- A skin shows itself; a weapon shows the skin the player has on it.
			if r and r.parts then
				Skins.apply(r.parts, if item.kind == "Skin" then item.id else Skins.equippedBy(player, item.id))
			end
		end
		if mode == "Equipped" and (item.kind == "Weapon" or item.kind == "Melee" or item.kind == "Gadget") then
			local a = cloneAvatar()
			if a then
				avatar = a
				a.Parent = world
			else
				mode = "Model"
				empty.Text = "YOUR AVATAR ISN'T AVAILABLE RIGHT NOW"
			end
		end
		if item.kind == "Tracer" then
			-- No model: rounds streak across the frame in the tracer's colour.
			local holder = Instance.new("Model")
			holder.Name = "Tracer"
			local anchor = neon("Handle", Vector3.new(0.2, 0.2, 0.2), COLORS.Text, 1, holder)
			holder.PrimaryPart = anchor
			holder.Parent = world
			r = { model = holder, handle = anchor, parts = {}, motors = {}, sockets = {} }
		end
		if r == nil then
			empty.Text = "NO PREVIEW YET"
			paintControls()
			return
		end
		local built = r :: Rig
		anchorAll(built.model)
		built.model.Parent = world
		rig = built
		local a = avatar
		if a then
			holdOn(a, item, built)
			base = built.model:GetPivot()
			local box, extent = a:GetBoundingBox()
			focus = box.Position
			radius = math.max(extent.Magnitude / 2, 1)
			defaultYaw, defaultPitch = math.pi - 0.6, -0.08
		else
			built.model:PivotTo(CFrame.identity)
			base = CFrame.identity
			if item.kind == "Tracer" then
				focus = Vector3.zero
				radius = 3
			else
				frameOn(built.model)
			end
			if item.kind == "Gadget" then
				defaultYaw, defaultPitch = math.pi / 2 + 0.6, -0.45
			else
				defaultYaw, defaultPitch = math.pi / 2 + 0.25, -0.12
			end
		end
		yaw, pitch, zoom, zoomIndex = defaultYaw, defaultPitch, 1, 1
		spinning = item.kind == "Charm"
		startedAt = os.clock()
		setupDemo(item, built)
		local steps = item.steps
		stepChip.Visible = steps ~= nil and #steps > 0
		paintControls()
		updateCamera()
	end

	-- Input -----------------------------------------------------------------------------------------
	local connections: { RBXScriptConnection } = {}
	table.insert(connections, viewport.InputBegan:Connect(function(input: InputObject)
		local kind = input.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
			dragInput = input
			dragLast = Vector2.new(input.Position.X, input.Position.Y)
		end
	end))
	table.insert(connections, viewport.InputChanged:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseWheel then
			zoom = math.clamp(zoom * (1 - 0.1 * input.Position.Z), ZOOM_MIN, ZOOM_MAX)
		end
	end))
	table.insert(connections, UserInputService.InputChanged:Connect(function(input: InputObject)
		local drag = dragInput
		if drag == nil then
			return
		end
		local moved = input == drag or (drag.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement)
		if not moved then
			return
		end
		local at = Vector2.new(input.Position.X, input.Position.Y)
		local delta = at - dragLast
		dragLast = at
		yaw -= delta.X * DRAG_YAW
		pitch = math.clamp(pitch - delta.Y * DRAG_PITCH, PITCH_MIN, PITCH_MAX)
	end))
	table.insert(connections, UserInputService.InputEnded:Connect(function(input: InputObject)
		local drag = dragInput
		if drag and (input == drag or input.UserInputType == drag.UserInputType) then
			dragInput = nil
		end
	end))

	local view: View
	rotateButton.Activated:Connect(function()
		spinning = not spinning
		paintControls()
	end)
	zoomButton.Activated:Connect(function()
		zoomIndex = zoomIndex % #ZOOM_STEPS + 1
		zoom = ZOOM_STEPS[zoomIndex]
	end)
	resetButton.Activated:Connect(function()
		yaw, pitch, zoom, zoomIndex = defaultYaw, defaultPitch, 1, 1
		spinning = false
		startedAt = os.clock()
		paintControls()
	end)
	modelButton.Activated:Connect(function()
		view:setMode("Model")
	end)
	equippedButton.Activated:Connect(function()
		view:setMode("Equipped")
	end)

	view = {
		root = root,
		show = function(_self: View, id: string?)
			local item = if id then Progression.shopItem(id) else nil
			currentItem = item
			if item and not (item.kind == "Weapon" or item.kind == "Melee" or item.kind == "Gadget") then
				mode = "Model"
			end
			rebuild()
		end,
		setMode = function(_self: View, newMode: Mode)
			if newMode == mode then
				return
			end
			mode = newMode
			rebuild()
		end,
		getMode = function(_self: View): Mode
			return mode
		end,
		setActive = function(_self: View, value: boolean)
			active = value == true
			if active then
				startLoop()
			else
				stopLoop()
				dragInput = nil
			end
		end,
		clear = function(_self: View)
			currentItem = nil
			stopLoop()
			clearModels()
			stepChip.Visible = false
			empty.Text = ""
			paintControls()
			if active then
				startLoop()
			end
		end,
		destroy = function(_self: View)
			stopLoop()
			clearModels()
			for _, conn in connections do
				conn:Disconnect()
			end
			table.clear(connections)
			root:Destroy()
		end,
	}
	paintControls()
	return view
end

return Preview
