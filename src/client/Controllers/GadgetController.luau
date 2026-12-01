--!strict
-- BLACKLINE gadgets, client side: use requests, and rig animation / effects. The hotbar and the
-- touch GADGET button live in ControlsController; piloting the drone lives in DroneController.
--   Recon Drone (tag BlacklineDrone): rotors spin on their hub pivots (Motor6D.Transform about
--     local Y, i.e. Blender Z), the gimbal follows the pilot's look pitch (LookPitch) about its
--     axle, and the lens rides with the gimbal. A scan ring pulses on each LastScan, and the drone sparks out when destroyed.
--   Breaching Charge (tag BlacklineCharge): the clamps swing shut about their hinges, the screen
--     blinks faster until ArmedAt, then a breach flash on DetonatedAt.
--   Decoy Projector (tag BlacklineDecoy): an activation beam fans from the owner's projector while
--     the hologram builds up from the feet (formSeconds), then it idles and slowly looks around,
--     with an occasional glitch. On DissipatedAt it breaks into drifting strips and fades.
--     The pose changes are local CFrames on the anchored server parts; the server never moves them.
--   Ghost Module (character attributes GhostStart / GhostUntil): other players' cloaked characters
--     fade to enemyTransparency (with a shimmer) or friendlyTransparency for teammates, through
--     LocalTransparencyModifier, with a scan ring on activation and a faint edge. Enemy name tags
--     hide while cloaked. The local player sees a cyan screen edge and a CLOAKED timer instead.
--   Marked enemies (SpottedUntil / SpottedTeam == my team) get a red outline.
--   Field Medkit (character HealStart / HealUntil, HealthSystem): the worn pouch's Flap (and the
--     Glow cross riding on it) opens about its hinge while the heal runs, with a green ring rising
--     round the healer when it starts. The HP readout lives in ControlsController.
-- The server owns use, cooldown, flight, marking, decoys and cloaks (GadgetSystem). This module
-- only reads them.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local TeamUtil = require(Shared.Util.TeamUtil)
local Gadgets = require(Shared.Weapons.Gadgets)
local EffectsController = require(script.Parent.EffectsController)
local InputController = require(script.Parent.InputController)
local Sfx = require(script.Parent.Parent.Util.Sfx)
local Kit = require(script.Parent.Parent.UI.Kit)

local player = Players.LocalPlayer

local GadgetController = {}

local ORANGE = Color3.fromRGB(255, 122, 26)
local SCAN_BLUE = Color3.fromRGB(70, 190, 255)
local MARK_RED = Color3.fromRGB(255, 60, 60)
local HOLO = Color3.fromRGB(63, 208, 224)

local DECOY_DEF = Gadgets.get("decoy_projector")
local GHOST_DEF = Gadgets.get("ghost_module")
local PART_REFRESH = 0.5 -- seconds between re-reading a cloaked character's parts (weapon swaps)

local lastScan: { [Model]: number } = {}
local highlights: { [Model]: Highlight } = {}
local seenDetonation: { [Model]: boolean } = {}
local chargeBorn: { [Model]: number } = {}

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

-- Seconds until a gadget is ready again (0 when ready).
function GadgetController.cooldownLeft(id: string): number
	local readyAt = player:GetAttribute(Gadgets.readyAttribute(id))
	if typeof(readyAt) == "number" then
		return math.max(0, readyAt - serverNow())
	end
	return 0
end

-- Asks the server to use a gadget (G / Q quick use, the touch GADGET button, and FIRE with
-- quickbar slot 4 prepared, through WeaponController). Returns true when the request was sent.
local function use(id: string): boolean
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local camera = workspace.CurrentCamera
	if not (humanoid and humanoid.Health > 0 and camera) then
		return false
	end
	-- HQ, menus and results: gadgets are for deployed players only (the server refuses the rest).
	local flow = player:GetAttribute("FlowState")
	if flow ~= nil and flow ~= "InMatch" then
		return false
	end
	-- Piloting: the drone's own controls handle exit; nothing else is used from the drone view.
	if InputController.mode() ~= "Foot" then
		return false
	end
	if Gadgets.get(id) == nil or Gadgets.slotOf(player, id) == nil then
		return false -- not equipped (the server would refuse it anyway)
	end
	local readyAt = player:GetAttribute(Gadgets.readyAttribute(id))
	if typeof(readyAt) == "number" and serverNow() < readyAt then
		Sfx.play("Empty")
		return false
	end
	if id == Gadgets.MEDKIT_ID then
		-- No charge, full health or a heal already running: the server would refuse it (and keep
		-- the charge), so just click.
		local healUntil = if character then character:GetAttribute(Gadgets.HEAL_UNTIL) else nil
		local healing = typeof(healUntil) == "number" and healUntil > serverNow()
		if Gadgets.medkitCharges(player) < 1 or healing or humanoid.Health >= humanoid.MaxHealth - Config.Health.FullEpsilon then
			Sfx.play("Empty")
			return false
		end
	end
	Net.event("GadgetUse"):FireServer(id, camera.CFrame.LookVector)
	return true
end

GadgetController.use = use

-- Uses whatever is equipped in a slot ("Gadget1" / "Gadget2").
function GadgetController.useSlot(slot: Gadgets.Slot)
	local id = Gadgets.equippedId(player, slot)
	if id then
		use(id)
	end
end

-- True while the local player's gadget is running: the drone flies, the decoy stands, the cloak runs.
function GadgetController.isActive(id: string): boolean
	if id == "ghost_module" then
		local character = player.Character
		local untilAt = if character then character:GetAttribute(Gadgets.GHOST_UNTIL) else nil
		return typeof(untilAt) == "number" and untilAt > serverNow()
	elseif id == "decoy_projector" then
		for _, decoy in CollectionService:GetTagged(Gadgets.DECOY_TAG) do
			if decoy:GetAttribute("OwnerId") == player.UserId and decoy:GetAttribute("DissipatedAt") == nil then
				return true
			end
		end
		return false
	elseif id == "recon_drone" then
		return InputController.mode() == "Drone"
	elseif id == Gadgets.MEDKIT_ID then
		local character = player.Character
		local untilAt = if character then character:GetAttribute(Gadgets.HEAL_UNTIL) else nil
		return typeof(untilAt) == "number" and untilAt > serverNow()
	end
	return false
end

local function motorsOf(model: Model): { [string]: Motor6D }
	local out: { [string]: Motor6D } = {}
	local handle = model:FindFirstChild("Handle")
	if handle then
		for _, child in handle:GetChildren() do
			if child:IsA("Motor6D") then
				out[child.Name] = child
			end
		end
	end
	return out
end

local function fxPart(name: string, size: Vector3, color: Color3, transparency: number): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Transparency = transparency
	part.Size = size
	return part
end

local function pulse(at: Vector3, color: Color3, radius: number, seconds: number)
	local ring = fxPart("Pulse", Vector3.new(0.15, 1, 1), color, 0.35)
	ring.Shape = Enum.PartType.Cylinder
	ring.CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90))
	ring.Parent = EffectsController.folder()
	local start = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local k = math.clamp((os.clock() - start) / seconds, 0, 1)
		local size = 1 + radius * 2 * k
		ring.Size = Vector3.new(0.15, size, size)
		ring.Transparency = 0.35 + 0.65 * k
		if k >= 1 then
			connection:Disconnect()
			ring:Destroy()
		end
	end)
end

-- A horizontal ring that climbs from `fromY` to `toY` around a point (activation scans).
local function sweepRing(center: Vector3, fromY: number, toY: number, radius: number, color: Color3, seconds: number)
	local ring = fxPart("Sweep", Vector3.new(0.08, radius * 2, radius * 2), color, 0.3)
	ring.Shape = Enum.PartType.Cylinder
	ring.Parent = EffectsController.folder()
	local start = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local k = math.clamp((os.clock() - start) / seconds, 0, 1)
		local y = fromY + (toY - fromY) * k
		ring.CFrame = CFrame.new(center.X, y, center.Z) * CFrame.Angles(0, 0, math.rad(90))
		ring.Transparency = 0.3 + 0.7 * k * k
		if k >= 1 then
			connection:Disconnect()
			ring:Destroy()
		end
	end)
end

local function animateDrone(model: Model, t: number)
	local motors = motorsOf(model)
	local spin = t * 38 -- radians per second
	for name, motor in motors do
		if string.sub(name, 1, 6) == "Rotor_" then
			-- Opposite pairs spin opposite ways, like a real quadcopter.
			local dir = if name == "Rotor_FL" or name == "Rotor_BR" then 1 else -1
			motor.Transform = CFrame.Angles(0, spin * dir, 0)
		end
	end
	-- Gimbal looks down and sweeps a little; the lens turns about the same axle.
	local gimbal = motors.Gimbal
	if gimbal then
		local look = model:GetAttribute("LookPitch")
		local pitch = if typeof(look) == "number" then math.clamp(look, math.rad(-80), math.rad(20)) else math.rad(-32 + math.sin(t * 0.9) * 8)
		local turn = CFrame.Angles(pitch, 0, 0)
		gimbal.Transform = turn
		local lens = motors.Lens
		if lens then
			local axle = gimbal.C0.Position
			local lensPivot = lens.C0
			local around = CFrame.new(axle) * turn * CFrame.new(-axle)
			lens.Transform = lensPivot:Inverse() * around * lensPivot
		end
	end
	local scanAt = model:GetAttribute("LastScan")
	if typeof(scanAt) == "number" and scanAt ~= lastScan[model] then
		lastScan[model] = scanAt
		local def = Gadgets.get("recon_drone")
		local pivot = model:GetPivot().Position
		pulse(pivot - Vector3.new(0, 1.5, 0), SCAN_BLUE, if def and def.scanRadius then math.min(def.scanRadius, 40) else 30, 0.9)
	end
	if model:GetAttribute("Destroyed") and not seenDetonation[model] then
		seenDetonation[model] = true
		EffectsController.impact(model:GetPivot().Position, ORANGE)
		Sfx.play("Eliminate", model:GetPivot().Position, 0.6)
	end
end

local function animateCharge(model: Model, t: number)
	local motors = motorsOf(model)
	local born = chargeBorn[model]
	if born == nil then
		born = t
		chargeBorn[model] = born
		Sfx.play("MagIn", model:GetPivot().Position)
	end
	-- Clamps swing shut over 0.35 s about their hinges.
	local close = math.clamp((t - born) / 0.35, 0, 1)
	local open = math.rad(30) * (1 - close) -- hinge travel from the lane: L +30, R -30 about local Z
	if motors.Clamp_L then
		motors.Clamp_L.Transform = CFrame.Angles(0, open, 0)
	end
	if motors.Clamp_R then
		motors.Clamp_R.Transform = CFrame.Angles(0, -open, 0)
	end
	local screen = model:FindFirstChild("Screen", true)
	local armedAt = model:GetAttribute("ArmedAt")
	if screen and screen:IsA("BasePart") and typeof(armedAt) == "number" then
		local left = math.max(0, armedAt - serverNow())
		local rate = 2 + 10 * (1 - math.clamp(left / 2.5, 0, 1))
		screen.LocalTransparencyModifier = if math.sin(t * rate * math.pi) > 0 then 0 else 0.6
	end
	local detonated = model:GetAttribute("DetonatedAt")
	if detonated and not seenDetonation[model] then
		seenDetonation[model] = true
		local at = model:GetPivot().Position
		pulse(at, ORANGE, 7, 0.45)
		EffectsController.impact(at, ORANGE)
		Sfx.play("Eliminate", at, 1)
	end
end

-- Decoy hologram ----------------------------------------------------------------------------------

type DecoyView = {
	parts: { BasePart },
	rel: { [BasePart]: CFrame }, -- each part relative to the anchor, as the server placed it
	head: { [BasePart]: boolean },
	root: CFrame, -- the anchor (HumanoidRootPart) as the server placed it
	neck: Vector3, -- head-turn pivot, relative to the anchor
	bottom: number, -- world Y of the lowest and highest part centres (forming sweep)
	top: number,
	childCount: number,
	phase: number,
	nextGlitch: number,
	glitchUntil: number,
	beam: { BasePart },
	scan: BasePart?,
	dissolved: boolean,
}
local decoyViews: { [Model]: DecoyView } = {}

local function clearDecoyFx(view: DecoyView)
	for _, part in view.beam do
		part:Destroy()
	end
	table.clear(view.beam)
	local scan = view.scan
	if scan then
		scan:Destroy()
		view.scan = nil
	end
end

-- `previous` is the view being rebuilt (more parts streamed in): parts it already knows keep
-- their recorded server pose, because this client has since moved them (sway, head turn) and
-- re-reading their CFrame would bake that offset in.
local function buildDecoyView(model: Model, previous: DecoyView?): DecoyView?
	local anchor = model:FindFirstChild("HumanoidRootPart")
	if not (anchor and anchor:IsA("BasePart")) then
		return nil
	end
	local root = anchor.CFrame -- the anchor is never moved on the client
	local parts: { BasePart } = {}
	local rel: { [BasePart]: CFrame } = {}
	local placedAt: { [BasePart]: CFrame } = {} -- each part's server-placed world CFrame
	local bottom, top = math.huge, -math.huge
	for _, child in model:GetChildren() do
		if child:IsA("BasePart") and child ~= anchor then
			table.insert(parts, child)
			local known = if previous then previous.rel[child] else nil
			local r = known or root:ToObjectSpace(child.CFrame)
			rel[child] = r
			local world = root * r
			placedAt[child] = world
			bottom = math.min(bottom, world.Position.Y - child.Size.Y / 2)
			top = math.max(top, world.Position.Y + child.Size.Y / 2)
		end
	end
	if #parts == 0 then
		return nil
	end
	-- The head and whatever sits on it (hair, hats, visor) turn together about the neck.
	local head: { [BasePart]: boolean } = {}
	local neck = Vector3.new(0, 1.5, 0)
	local headPart = model:FindFirstChild("Head")
	if headPart and headPart:IsA("BasePart") then
		local headAt = (placedAt[headPart] or headPart.CFrame).Position
		local neckWorld = headAt - Vector3.new(0, headPart.Size.Y / 2, 0)
		neck = root:PointToObjectSpace(neckWorld)
		for _, part in parts do
			local at = placedAt[part].Position
			local offset = at - headAt
			if at.Y >= neckWorld.Y - 0.05 and Vector3.new(offset.X, 0, offset.Z).Magnitude <= 1.6 then
				head[part] = true
			end
		end
	end
	return {
		parts = parts,
		rel = rel,
		head = head,
		root = root,
		neck = neck,
		bottom = bottom,
		top = top,
		childCount = #model:GetChildren(),
		phase = if previous then previous.phase else math.random() * math.pi * 2,
		nextGlitch = os.clock() + 1 + math.random() * 1.5,
		glitchUntil = 0,
		beam = {},
		scan = nil,
		dissolved = false,
	}
end

-- Where the owner's projector emits from: its Emitter socket, else the owner's hip.
local function emitterOf(model: Model): Vector3?
	local ownerId = model:GetAttribute("OwnerId")
	local owner = if typeof(ownerId) == "number" then Players:GetPlayerByUserId(ownerId) else nil
	local character = if owner then owner.Character else nil
	if character == nil then
		return nil
	end
	local device = character:FindFirstChild(Gadgets.DEVICE_PREFIX .. "decoy_projector")
	local handle = if device then device:FindFirstChild("Handle") else nil
	local emitter = if handle then handle:FindFirstChild("Emitter") else nil
	if emitter and emitter:IsA("Attachment") then
		return emitter.WorldPosition
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position - Vector3.new(0, 0.6, 0)
	end
	return nil
end

local function placeLine(part: BasePart, from: Vector3, to: Vector3)
	local length = (to - from).Magnitude
	part.Size = Vector3.new(0.05, 0.05, math.max(0.05, length))
	part.CFrame = CFrame.lookAt((from + to) / 2, to)
end

-- Breaks the hologram into strips that drift up and sideways as it fades.
local function dissolveBits(view: DecoyView, color: Color3)
	local folder = EffectsController.folder()
	local bits: { { part: BasePart, from: Vector3, drift: Vector3 } } = {}
	for i = 1, 16 do
		local source = view.parts[math.random(1, #view.parts)]
		local at = source.Position + Vector3.new((math.random() - 0.5) * 1.2, (math.random() - 0.5) * 0.8, (math.random() - 0.5) * 0.6)
		local bit = fxPart("DecoyBit", Vector3.new(0.3 + math.random() * 0.7, 0.07, 0.07), color, 0.2)
		bit.CFrame = CFrame.new(at)
		bit.Parent = folder
		local side = if i % 2 == 0 then 1 else -1
		table.insert(bits, { part = bit, from = at, drift = Vector3.new(side * (0.4 + math.random() * 1.2), 1 + math.random() * 1.6, (math.random() - 0.5) * 0.8) })
	end
	local start = os.clock()
	local seconds = 0.8
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local k = math.clamp((os.clock() - start) / seconds, 0, 1)
		for _, bit in bits do
			bit.part.CFrame = CFrame.new(bit.from + bit.drift * k)
			bit.part.Transparency = 0.2 + 0.8 * k
		end
		if k >= 1 then
			connection:Disconnect()
			for _, bit in bits do
				bit.part:Destroy()
			end
		end
	end)
end

local function animateDecoy(model: Model, t: number)
	local current = decoyViews[model]
	local childCount = #model:GetChildren()
	if current == nil or (childCount ~= current.childCount and not current.dissolved) then
		-- First sight, or more parts streamed in: (re)read the pose the server placed.
		if current then
			clearDecoyFx(current)
		end
		current = buildDecoyView(model, current)
		if current == nil then
			return
		end
		decoyViews[model] = current
	end
	local v = current :: DecoyView
	local def = DECOY_DEF
	local formSeconds = if def and def.formSeconds then def.formSeconds else 0.5
	local fadeSeconds = if def and def.fadeSeconds then def.fadeSeconds else 0.6
	local lookDegrees = if def and def.lookDegrees then def.lookDegrees else 40
	local lookPeriod = if def and def.lookPeriod then def.lookPeriod else 4.5
	local color = if def and def.hologramColor then def.hologramColor else HOLO
	local now = serverNow()
	local bornAt = model:GetAttribute("BornAt")
	local age = if typeof(bornAt) == "number" then now - bornAt else formSeconds
	local dissipatedAt = model:GetAttribute("DissipatedAt")
	local fade = if typeof(dissipatedAt) == "number" then math.clamp((now - dissipatedAt) / fadeSeconds, 0, 1) else 0

	-- Activation: a beam fans from the projector while the hologram builds up from the feet.
	local forming = math.clamp(age / formSeconds, 0, 1)
	if forming < 1 and fade == 0 then
		local emitter = emitterOf(model)
		if emitter then
			local targets = {
				Vector3.new(0, v.top - v.root.Position.Y, 0),
				Vector3.new(-0.9, 0.2, 0),
				Vector3.new(0.9, 0.2, 0),
				Vector3.new(-0.5, v.bottom - v.root.Position.Y, 0),
				Vector3.new(0.5, v.bottom - v.root.Position.Y, 0),
			}
			for index, offset in targets do
				local line = v.beam[index]
				if line == nil then
					line = fxPart("DecoyBeam", Vector3.new(0.05, 0.05, 1), color, 0.25)
					line.Parent = EffectsController.folder()
					v.beam[index] = line
				end
				placeLine(line, emitter, v.root:PointToWorldSpace(offset))
				line.Transparency = 0.25 + 0.6 * forming
			end
		end
		local scanY = v.bottom + (v.top - v.bottom) * forming
		local scan = v.scan
		if scan == nil then
			local created = fxPart("DecoyScan", Vector3.new(2.6, 0.06, 1.6), color, 0.3)
			created.Parent = EffectsController.folder()
			v.scan = created
			scan = created
			Sfx.play("Switch", v.root.Position, 0.5)
		end
		if scan then
			scan.CFrame = CFrame.new(v.root.Position.X, scanY, v.root.Position.Z) * v.root.Rotation
		end
	elseif #v.beam > 0 or v.scan then
		clearDecoyFx(v)
	end

	-- Idle: the body sways a little, the head looks around and holds at each side.
	local cycle = t * 2 * math.pi / lookPeriod + v.phase
	local bodyYaw = math.sin(cycle * 0.6) * math.rad(8)
	local headYaw = math.clamp(math.sin(cycle) * 1.35, -1, 1) * math.rad(lookDegrees)
	local root = v.root * CFrame.Angles(0, bodyYaw, 0)
	local headTurn = CFrame.new(v.neck) * CFrame.Angles(0, headYaw, 0) * CFrame.new(-v.neck)

	-- Glitch: now and then the hologram flickers for a moment.
	if t >= v.nextGlitch then
		v.glitchUntil = t + 0.08
		v.nextGlitch = t + 1.2 + math.random() * 1.6
	end
	local glitch = t < v.glitchUntil

	if fade > 0 and not v.dissolved then
		v.dissolved = true
		clearDecoyFx(v)
		dissolveBits(v, color)
		Sfx.play("Eliminate", v.root.Position, 0.3)
	end

	for index, part in v.parts do
		if part.Parent == nil then
			continue
		end
		local rel = v.rel[part]
		local frame = if v.head[part] then root * headTurn * rel else root * rel
		if fade > 0 then
			-- Strips slide apart sideways and up as they fade.
			local side = if index % 2 == 0 then 1 else -1
			frame = frame + Vector3.new(0, fade * 0.5, 0) + v.root.RightVector * side * fade * 0.6
		end
		part.CFrame = frame
		local centreY = v.rel[part].Position.Y + v.root.Position.Y
		local hidden = forming < 1 and centreY > v.bottom + (v.top - v.bottom) * forming
		local shimmer = 0.08 + 0.07 * math.sin(t * 9 + index)
		local ltm = if hidden then 1 elseif glitch then 0.55 else shimmer
		part.LocalTransparencyModifier = math.max(ltm, fade)
	end
end

-- Ghost cloak --------------------------------------------------------------------------------------

type CloakView = {
	targets: { Instance }, -- BaseParts and Decals of the character
	refreshAt: number,
	highlight: Highlight?, -- teammates only (enemies may carry the red "spotted" highlight)
	humanoid: Humanoid?,
	nameMode: Enum.HumanoidDisplayDistanceType?,
	start: number,
}
local cloakViews: { [Model]: CloakView } = {}

local function cloakTargets(character: Model): { Instance }
	local out: { Instance } = {}
	for _, item in character:GetDescendants() do
		if item:IsA("BasePart") or item:IsA("Decal") then
			table.insert(out, item)
		end
	end
	return out
end

local function setModifier(item: Instance, value: number)
	if item:IsA("BasePart") then
		item.LocalTransparencyModifier = value
	elseif item:IsA("Decal") then
		item.LocalTransparencyModifier = value
	end
end

local function releaseCloak(character: Model, view: CloakView)
	for _, item in view.targets do
		if item.Parent then
			setModifier(item, 0)
		end
	end
	local highlight = view.highlight
	if highlight then
		highlight:Destroy()
	end
	local humanoid = view.humanoid
	local nameMode = view.nameMode
	if humanoid and nameMode and humanoid.Parent then
		humanoid.DisplayDistanceType = nameMode
	end
	cloakViews[character] = nil
end

-- 0..1: how cloaked a character is now (ramps in over activateSeconds, out over fadeSeconds).
local function cloakAmount(character: Model, now: number): (number, number?)
	local start = character:GetAttribute(Gadgets.GHOST_START)
	local untilAt = character:GetAttribute(Gadgets.GHOST_UNTIL)
	if typeof(start) ~= "number" or typeof(untilAt) ~= "number" then
		return 0, nil
	end
	local activate = if GHOST_DEF and GHOST_DEF.activateSeconds then GHOST_DEF.activateSeconds else 0.5
	local fadeOut = if GHOST_DEF and GHOST_DEF.fadeSeconds then GHOST_DEF.fadeSeconds else 0.3
	if now < start then
		return 0, start
	end
	if now >= untilAt then
		return 1 - math.clamp((now - untilAt) / fadeOut, 0, 1), start
	end
	return math.clamp((now - start) / math.max(activate, 0.01), 0, 1), start
end

local function updateCloaks(t: number)
	local now = serverNow()
	local myTeam = TeamUtil.teamOf(player)
	local live: { [Model]: boolean } = {}
	for _, other in Players:GetPlayers() do
		local character = other.Character
		if other == player or character == nil then
			continue
		end
		local amount, startAt = cloakAmount(character, now)
		if amount <= 0 or startAt == nil then
			continue
		end
		local start = startAt :: number
		live[character] = true
		local friendly = myTeam ~= nil and TeamUtil.teamOf(other) == myTeam
		local view = cloakViews[character]
		if view == nil or view.start ~= start then
			if view then
				releaseCloak(character, view)
			end
			local highlight: Highlight? = nil
			if friendly then
				local created = Instance.new("Highlight")
				created.Name = "BlacklineCloak"
				created.FillTransparency = 1
				created.OutlineColor = HOLO
				created.OutlineTransparency = 1
				created.DepthMode = Enum.HighlightDepthMode.Occluded
				created.Parent = character
				highlight = created
			end
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			view = {
				targets = cloakTargets(character),
				refreshAt = t + PART_REFRESH,
				highlight = highlight,
				humanoid = humanoid,
				nameMode = if humanoid then humanoid.DisplayDistanceType else nil,
				start = start,
			}
			cloakViews[character] = view
			-- Activation: a scan ring climbs the body.
			local root = character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") and now - start < 0.6 then
				local activate = if GHOST_DEF and GHOST_DEF.activateSeconds then GHOST_DEF.activateSeconds else 0.5
				sweepRing(root.Position, root.Position.Y - 3, root.Position.Y + 2.4, 1.8, HOLO, activate)
				Sfx.play("Switch", root.Position, 0.35)
			end
		end
		local v = view :: CloakView
		if t >= v.refreshAt then
			v.refreshAt = t + PART_REFRESH
			v.targets = cloakTargets(character)
		end
		local target = if friendly
			then (if GHOST_DEF and GHOST_DEF.friendlyTransparency then GHOST_DEF.friendlyTransparency else 0.5)
			else (if GHOST_DEF and GHOST_DEF.enemyTransparency then GHOST_DEF.enemyTransparency else 0.85)
		for index, item in v.targets do
			if item.Parent then
				local shimmer = if friendly then 0 else math.sin(t * 13 + index * 1.7) * 0.05
				setModifier(item, math.clamp((target + shimmer) * amount, 0, 0.97))
			end
		end
		-- Teammates get a faint cyan edge so they know where their cloaked friend is.
		local highlight = v.highlight
		if highlight then
			highlight.OutlineTransparency = 1 - 0.55 * amount
		end
		local humanoid = v.humanoid
		if humanoid and v.nameMode and not friendly then
			humanoid.DisplayDistanceType = if amount > 0.4 then Enum.HumanoidDisplayDistanceType.None else v.nameMode
		end
	end
	for character, view in cloakViews do
		if not live[character] then
			local broken = character:GetAttribute("GhostBroken")
			local root = character:FindFirstChild("HumanoidRootPart")
			if typeof(broken) == "number" and now - broken < 1 and root and root:IsA("BasePart") then
				pulse(root.Position - Vector3.new(0, 2.5, 0), HOLO, 2.5, 0.35) -- re-materialize
			end
			releaseCloak(character, view)
		end
	end
end

-- The local player's own cloak: a cyan screen edge and a timer (their body is out of view anyway).
local overlay: { edge: UIStroke, label: TextLabel, frame: Frame }? = nil

local function buildOverlay()
	local gui = Kit.screen("BlacklineGadgetFx", 4)
	local frame = Kit.new("Frame", {
		Name = "CloakEdge",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
	}, gui) :: Frame
	local edge = Kit.new("UIStroke", {
		Color = HOLO,
		Thickness = 6,
		Transparency = 0.5,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, frame) :: UIStroke
	local label = Kit.text(frame, "CLOAKED", UDim2.fromOffset(200, 18), UDim2.new(0.5, 0, 0, 84), Vector2.new(0.5, 0), {
		name = "CloakTimer",
		color = HOLO,
		font = Kit.Fonts.Heavy,
		maxTextSize = 16,
	})
	overlay = { edge = edge, label = label, frame = frame }
end

local function updateOverlay(t: number)
	local o = overlay
	if o == nil then
		return
	end
	local character = player.Character
	local amount = 0
	local left = 0
	if character then
		amount = cloakAmount(character, serverNow())
		local untilAt = character:GetAttribute(Gadgets.GHOST_UNTIL)
		if typeof(untilAt) == "number" then
			left = math.max(0, untilAt - serverNow())
		end
	end
	o.frame.Visible = amount > 0 and InputController.mode() == "Foot"
	if amount > 0 then
		o.edge.Transparency = 1 - (0.45 + 0.1 * math.sin(t * 6)) * amount
		o.label.Text = if left > 0 then string.format("CLOAKED  %.1f", left) else "CLOAK ENDED"
		o.label.TextTransparency = 1 - amount
	end
end

-- Field medkit ------------------------------------------------------------------------------------

local HEAL_GREEN = Color3.fromRGB(80, 230, 150)
local FLAP_OPEN = math.rad(110) -- rig.json openAngle -110 about Blender X = +110 about Roblox X
local FLAP_SECONDS = 0.25 -- open at the start of a heal, close after it
local seenHeal: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

local function updateMedkits()
	local now = serverNow()
	for _, other in Players:GetPlayers() do
		local character = other.Character
		if character == nil then
			continue
		end
		local start = character:GetAttribute(Gadgets.HEAL_START)
		local untilAt = character:GetAttribute(Gadgets.HEAL_UNTIL)
		if typeof(start) ~= "number" or typeof(untilAt) ~= "number" then
			continue
		end
		-- A green ring climbs the healer once per heal.
		if seenHeal[character] ~= start then
			seenHeal[character] = start
			local root = character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") and now - start < 0.5 then
				sweepRing(root.Position, root.Position.Y - 2.6, root.Position.Y + 1.8, 1.7, HEAL_GREEN, 0.6)
				Sfx.play("Switch", root.Position, 0.3)
			end
		end
		local device = character:FindFirstChild(Gadgets.DEVICE_PREFIX .. Gadgets.MEDKIT_ID)
		if device == nil or not device:IsA("Model") then
			continue
		end
		local open = math.clamp((now - start) / FLAP_SECONDS, 0, 1)
		if now > untilAt then
			open = math.min(open, 1 - math.clamp((now - untilAt) / FLAP_SECONDS, 0, 1))
		end
		local motors = motorsOf(device)
		local turn = CFrame.Angles(FLAP_OPEN * open, 0, 0)
		if motors.Flap then
			motors.Flap.Transform = turn
		end
		if motors.Glow then
			motors.Glow.Transform = turn -- the cross rides on the flap (same hinge pivot)
		end
	end
end

-- Spotted marks ----------------------------------------------------------------------------------

local function updateMarks()
	local myTeam = TeamUtil.teamOf(player)
	local t = serverNow()
	local live: { [Model]: boolean } = {}
	local candidates: { Instance } = {}
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(candidates, other.Character)
		end
	end
	local bots = workspace:FindFirstChild("CrosswireBots")
	if bots then
		for _, bot in bots:GetChildren() do
			table.insert(candidates, bot)
		end
	end
	for _, instance in candidates do
		if instance:IsA("Model") then
			local untilAt = instance:GetAttribute("SpottedUntil")
			local team = instance:GetAttribute("SpottedTeam")
			if typeof(untilAt) == "number" and untilAt > t and team == myTeam then
				live[instance] = true
				if highlights[instance] == nil then
					local h = Instance.new("Highlight")
					h.Name = "BlacklineSpotted"
					h.FillTransparency = 0.85
					h.FillColor = MARK_RED
					h.OutlineColor = MARK_RED
					h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
					h.Parent = instance
					highlights[instance] = h
				end
			end
		end
	end
	for model, h in highlights do
		if not live[model] then
			h:Destroy()
			highlights[model] = nil
		end
	end
end

function GadgetController.start()
	InputController.GadgetRequested:Connect(function(id: any)
		if typeof(id) == "string" then
			use(id)
		end
	end)
	Net.event("GadgetResult").OnClientEvent:Connect(function(_id: any, ok: any)
		if ok ~= true then
			Sfx.play("Empty") -- e.g. no wall in reach for the charge, no room for the decoy
		end
	end)
	CollectionService:GetInstanceRemovedSignal("BlacklineDrone"):Connect(function(instance)
		if instance:IsA("Model") then
			lastScan[instance] = nil
			seenDetonation[instance] = nil
		end
	end)
	CollectionService:GetInstanceRemovedSignal("BlacklineCharge"):Connect(function(instance)
		if instance:IsA("Model") then
			chargeBorn[instance] = nil
			seenDetonation[instance] = nil
		end
	end)
	CollectionService:GetInstanceRemovedSignal(Gadgets.DECOY_TAG):Connect(function(instance)
		if instance:IsA("Model") then
			local view = decoyViews[instance]
			if view then
				clearDecoyFx(view)
				decoyViews[instance] = nil
			end
		end
	end)
	buildOverlay()
	local markClock = 0
	RunService.RenderStepped:Connect(function(dt)
		local t = os.clock()
		for _, drone in CollectionService:GetTagged("BlacklineDrone") do
			if drone:IsA("Model") then
				animateDrone(drone, t)
			end
		end
		for _, charge in CollectionService:GetTagged("BlacklineCharge") do
			if charge:IsA("Model") then
				animateCharge(charge, t)
			end
		end
		for _, decoy in CollectionService:GetTagged(Gadgets.DECOY_TAG) do
			if decoy:IsA("Model") then
				animateDecoy(decoy, t)
			end
		end
		updateCloaks(t)
		updateOverlay(t)
		updateMedkits()
		markClock += dt
		if markClock >= 0.2 then
			markClock = 0
			updateMarks()
		end
	end)
end

return GadgetController
