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
--   Ghost Module (character attributes GhostStart / GhostUntil / GhostBroken): the bodies, the
--     local viewmodel hologram, ripples and quieter footsteps are CloakFx (started from here). This
--     module draws the local player's cyan screen edge and CLOAKED timer.
--   Marked enemies (SpottedUntil / SpottedTeam == my team) get a red outline.
--   Field Medkit (character HealStart / HealUntil, HealthSystem): the worn pouch's Flap (and the
--     Glow cross riding on it) opens about its hinge while the heal runs, with a green ring rising
--     round the healer when it starts. The HP readout lives in ControlsController.
--   Recon Pulse (character ReconPulseAt / ReconPulseDir): three widening sonar discs ride the cone.
--   Kinetic Barrier (tag BlacklineBarrier): a Beam honeycomb on the Shield, hit flashes, a low-health
--     flicker, a scan bar while it forms, a fade on timeout and flying shards when it shatters.
--   EMP Overcharge (tag BlacklineEmp): blink + crackle after LandedAt, a dome and bolts on BurstedAt.
--     The local victim (EmpStart / EmpUntil) gets a blue tint, static bars and a short camera blur
--     over the HUD, with a SYSTEMS OFFLINE timer; gadget use is refused meanwhile.
--   Warp Grapple (character Grapple* attributes): a purple tether Beam for everyone; the owner's
--     client zips its own body along From -> Via -> To before each physics step.
--   REVEALED shows on the local screen while an enemy scan marks the local player.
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
local CloakFx = require(script.Parent.CloakFx)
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
local RECON_DEF = Gadgets.get("recon_pulse")
local BARRIER_DEF = Gadgets.get("kinetic_barrier")
local EMP_DEF = Gadgets.get("emp_overcharge")
local SONAR_ORANGE = Color3.fromRGB(255, 140, 40)
local EMP_BLUE = Color3.fromRGB(90, 170, 255)
local TETHER_PURPLE = Color3.fromRGB(170, 90, 255)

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
	if Gadgets.empActive(character, serverNow()) then
		Sfx.play("Empty") -- an enemy EMP has shut gadgets off (the server refuses too)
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
	elseif id == "warp_grapple" then
		local character = player.Character
		local untilAt = if character then character:GetAttribute(Gadgets.GRAPPLE_UNTIL) else nil
		return typeof(untilAt) == "number" and untilAt > serverNow()
	elseif id == "recon_pulse" then
		-- While the wave travels.
		local character = player.Character
		local at = if character then character:GetAttribute(Gadgets.RECON_AT) else nil
		local travel = if RECON_DEF and RECON_DEF.range and RECON_DEF.waveSpeed then RECON_DEF.range / RECON_DEF.waveSpeed else 0.8
		return typeof(at) == "number" and at + travel > serverNow()
	elseif id == "kinetic_barrier" or id == "emp_overcharge" then
		local tag = if id == "kinetic_barrier" then Gadgets.BARRIER_TAG else Gadgets.EMP_TAG
		local doneAttribute = if id == "kinetic_barrier" then "EndedAt" else "BurstedAt"
		for _, model in CollectionService:GetTagged(tag) do
			if model:GetAttribute("OwnerId") == player.UserId and model:GetAttribute(doneAttribute) == nil then
				return true
			end
		end
		return false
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
-- The 3D look (other players' bodies, the local viewmodel, ripples, footsteps) lives in CloakFx.
-- This module keeps the HUD part: a screen edge and the CLOAKED timer.

-- 0..1: how cloaked a character is now (ramps in over activateSeconds, out over decloakSeconds).
local function cloakAmount(character: Model, now: number): number
	local start = character:GetAttribute(Gadgets.GHOST_START)
	local untilAt = character:GetAttribute(Gadgets.GHOST_UNTIL)
	if typeof(start) ~= "number" or typeof(untilAt) ~= "number" then
		return 0
	end
	local activate = if GHOST_DEF and GHOST_DEF.activateSeconds then GHOST_DEF.activateSeconds else 0.35
	local fadeOut = if GHOST_DEF and GHOST_DEF.decloakSeconds then GHOST_DEF.decloakSeconds else 0.35
	if now < start then
		return 0
	end
	if now >= untilAt then
		return 1 - math.clamp((now - untilAt) / fadeOut, 0, 1)
	end
	return math.clamp((now - start) / math.max(activate, 0.01), 0, 1)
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

-- Recon Pulse -------------------------------------------------------------------------------------
-- Every client draws the wave of anyone who pulses (ReconPulseAt / ReconPulseDir): three
-- see-through discs that ride forward along the cone and widen with it. Revealed enemies get the
-- red Spotted outline (updateMarks).

local seenRecon: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

local function sonarWave(origin: Vector3, dir: Vector3)
	local def = RECON_DEF
	local range = if def and def.range then def.range else 40
	local speed = math.max(if def and def.waveSpeed then def.waveSpeed else 55, 1)
	local spread = math.tan(math.rad(math.min(if def and def.coneDegrees then def.coneDegrees else 50, 75)))
	local seconds = range / speed
	local folder = EffectsController.folder()
	local rings: { BasePart } = {}
	for i = 1, 3 do
		local ring = fxPart("SonarWave", Vector3.new(0.1, 1, 1), SONAR_ORANGE, 1)
		ring.Shape = Enum.PartType.Cylinder
		ring.Material = Enum.Material.ForceField
		ring.Parent = folder
		rings[i] = ring
	end
	-- The disc's axis (local X) along the look.
	local up = if math.abs(dir.Y) > 0.99 then Vector3.zAxis else Vector3.yAxis
	local facing = CFrame.lookAt(Vector3.zero, dir, up) * CFrame.Angles(0, math.pi / 2, 0)
	local start = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local elapsed = os.clock() - start
		local done = true
		for i, ring in rings do
			local k = (elapsed - (i - 1) * 0.12) / seconds
			if k < 1 then
				done = false
			end
			if k <= 0 or k >= 1 then
				ring.Transparency = 1
			else
				local d = range * k
				local size = math.max(1, 2 * d * spread)
				ring.Size = Vector3.new(0.1, size, size)
				ring.CFrame = facing + (origin + dir * d)
				ring.Transparency = 0.15 + 0.85 * k
			end
		end
		if done then
			connection:Disconnect()
			for _, ring in rings do
				ring:Destroy()
			end
		end
	end)
end

local function updateRecon()
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local at = if character then character:GetAttribute(Gadgets.RECON_AT) else nil
		if character and typeof(at) == "number" and seenRecon[character] ~= at then
			seenRecon[character] = at
			local dir = character:GetAttribute(Gadgets.RECON_DIR)
			local head = character:FindFirstChild("Head")
			if typeof(dir) == "Vector3" and dir.Magnitude > 0.5 and head and head:IsA("BasePart") and serverNow() - at < 1 then
				sonarWave(head.Position, dir.Unit)
				Sfx.play("WarningBeep", head.Position, 0.35)
			end
		end
	end
end

-- Kinetic Barrier ---------------------------------------------------------------------------------
-- A honeycomb of Beams drawn on the server's Shield part (local only; ~40 beams, built once), a
-- bright flash on each hit, a flicker below 30% health, a rising scan bar when it forms, a fade
-- when it times out and flying shards when it shatters.

type BarrierView = {
	shield: BasePart,
	beams: { Beam },
	beamAlpha: number, -- last transparency written to the beams
	lastHealth: number,
	flashUntil: number,
	flashing: boolean,
	baseColor: Color3,
	endSeen: boolean,
}
local barrierViews: { [Model]: BarrierView } = {}
local liveBarriers: { [Model]: boolean } = {}
local HEX_RADIUS = 1.25

local function setBeamAlpha(view: BarrierView, alpha: number)
	-- 0.05 steps, so NumberSequences are only built when the look really changes.
	local stepped = math.clamp(math.floor(alpha * 20 + 0.5) / 20, 0, 1)
	if stepped == view.beamAlpha then
		return
	end
	view.beamAlpha = stepped
	local sequence = NumberSequence.new(stepped)
	for _, beam in view.beams do
		beam.Transparency = sequence
	end
end

-- Pointy-top hexagons over the shield's face, clipped to it, plus the outer frame.
local function honeycomb(shield: BasePart, color: Color3): { Beam }
	local half = shield.Size / 2
	local r = HEX_RADIUS
	local w = math.sqrt(3) * r
	local rowStep = 1.5 * r
	local verts: { [string]: Attachment } = {}
	local edges: { [string]: boolean } = {}
	local beams: { Beam } = {}
	local colorSequence = ColorSequence.new(color)
	local function key(x: number, y: number): string
		return math.floor(x * 100 + 0.5) .. ":" .. math.floor(y * 100 + 0.5)
	end
	local function vertex(x: number, y: number): Attachment
		local k = key(x, y)
		local existing = verts[k]
		if existing then
			return existing
		end
		local created = Instance.new("Attachment")
		created.Name = "Hex"
		created.Position = Vector3.new(x, y, 0)
		created.Parent = shield
		verts[k] = created
		return created
	end
	local function edge(x1: number, y1: number, x2: number, y2: number)
		local ex, ey = half.X + 0.01, half.Y + 0.01
		if math.abs(x1) > ex or math.abs(x2) > ex or math.abs(y1) > ey or math.abs(y2) > ey then
			return
		end
		local k1, k2 = key(x1, y1), key(x2, y2)
		local id = if k1 < k2 then k1 .. "|" .. k2 else k2 .. "|" .. k1
		if edges[id] then
			return
		end
		edges[id] = true
		local beam = Instance.new("Beam")
		beam.Attachment0 = vertex(x1, y1)
		beam.Attachment1 = vertex(x2, y2)
		beam.Color = colorSequence
		beam.Width0 = 0.07
		beam.Width1 = 0.07
		beam.FaceCamera = true
		beam.LightEmission = 1
		beam.LightInfluence = 0
		beam.Segments = 1
		beam.Transparency = NumberSequence.new(1)
		beam.Parent = shield
		table.insert(beams, beam)
	end
	local rows = math.ceil(half.Y / rowStep) + 1
	local cols = math.ceil(half.X / w) + 1
	for row = -rows, rows do
		for col = -cols, cols do
			local cx = col * w + (if row % 2 == 0 then 0 else w / 2)
			local cy = row * rowStep
			if math.abs(cx) <= half.X and math.abs(cy) <= half.Y then
				for k = 0, 5 do
					local a1 = math.rad(60 * k + 30)
					local a2 = math.rad(60 * k + 90)
					edge(cx + r * math.cos(a1), cy + r * math.sin(a1), cx + r * math.cos(a2), cy + r * math.sin(a2))
				end
			end
		end
	end
	edge(-half.X, -half.Y, half.X, -half.Y)
	edge(-half.X, half.Y, half.X, half.Y)
	edge(-half.X, -half.Y, -half.X, half.Y)
	edge(half.X, -half.Y, half.X, half.Y)
	return beams
end

-- A bright bar that climbs the wall as it forms.
local function formBar(frame: CFrame, size: Vector3, color: Color3, seconds: number)
	local bar = fxPart("BarrierForm", Vector3.new(size.X, 0.1, size.Z + 0.1), color, 0.2)
	bar.Parent = EffectsController.folder()
	local start = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local k = math.clamp((os.clock() - start) / seconds, 0, 1)
		bar.CFrame = frame * CFrame.new(0, -size.Y / 2 + size.Y * k, 0)
		bar.Transparency = 0.2 + 0.8 * k * k
		if k >= 1 then
			connection:Disconnect()
			bar:Destroy()
		end
	end)
end

local function shatterBarrier(view: BarrierView)
	local frame, size = view.shield.CFrame, view.shield.Size
	local folder = EffectsController.folder()
	local shards: { { part: BasePart, from: Vector3, drift: Vector3, spin: number } } = {}
	for _ = 1, 12 do
		local x = (math.random() - 0.5) * size.X * 0.9
		local y = (math.random() - 0.5) * size.Y * 0.9
		local from = frame * CFrame.new(x, y, 0)
		local shard = fxPart("BarrierShard", Vector3.new(0.5 + math.random() * 0.7, 0.5 + math.random() * 0.7, 0.08), view.baseColor, 0.15)
		shard.CFrame = from
		shard.Parent = folder
		local drift = frame.LookVector * ((math.random() - 0.5) * 6) + frame.RightVector * (x * 0.6) + Vector3.new(0, math.random() * 2, 0)
		table.insert(shards, { part = shard, from = from.Position, drift = drift, spin = (math.random() - 0.5) * 12 })
	end
	local start = os.clock()
	local seconds = 0.6
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local k = math.clamp((os.clock() - start) / seconds, 0, 1)
		for _, s in shards do
			local at = s.from + s.drift * k + Vector3.new(0, -5 * k * k, 0)
			s.part.CFrame = CFrame.new(at) * frame.Rotation * CFrame.Angles(s.spin * k, s.spin * 0.7 * k, 0)
			s.part.Transparency = 0.15 + 0.85 * k
		end
		if k >= 1 then
			connection:Disconnect()
			for _, s in shards do
				s.part:Destroy()
			end
		end
	end)
	EffectsController.impact(frame.Position, view.baseColor)
	Sfx.play("Eliminate", frame.Position, 0.5)
end

local function animateBarrier(model: Model, t: number)
	local view = barrierViews[model]
	if view == nil then
		local shield = model:FindFirstChild("Shield")
		if not (shield and shield:IsA("BasePart")) then
			return -- not streamed in yet
		end
		local color = if BARRIER_DEF and BARRIER_DEF.glowColor then BARRIER_DEF.glowColor else SONAR_ORANGE
		local health = model:GetAttribute("Health")
		local created: BarrierView = {
			shield = shield,
			beams = honeycomb(shield, color),
			beamAlpha = -1,
			lastHealth = if typeof(health) == "number" then health else 0,
			flashUntil = 0,
			flashing = false,
			baseColor = shield.Color,
			endSeen = false,
		}
		barrierViews[model] = created
		view = created
		local bornAt = model:GetAttribute("BornAt")
		if typeof(bornAt) == "number" and serverNow() - bornAt < 0.5 then
			formBar(shield.CFrame, shield.Size, color, if BARRIER_DEF and BARRIER_DEF.formSeconds then BARRIER_DEF.formSeconds else 0.35)
			Sfx.play("Switch", shield.Position, 0.6)
		end
	end
	local v = view :: BarrierView
	local def = BARRIER_DEF
	local form = math.max(if def and def.formSeconds then def.formSeconds else 0.35, 0.01)
	local fadeSeconds = math.max(if def and def.fadeSeconds then def.fadeSeconds else 0.5, 0.01)
	local now = serverNow()
	local bornAt = model:GetAttribute("BornAt")
	local formK = if typeof(bornAt) == "number" then math.clamp((now - bornAt) / form, 0, 1) else 1
	local endedAt = model:GetAttribute("EndedAt")
	local shattered = model:GetAttribute("Shattered") == true
	if typeof(endedAt) == "number" and not v.endSeen then
		v.endSeen = true
		if shattered then
			shatterBarrier(v)
		else
			Sfx.play("Switch", v.shield.Position, 0.3)
		end
	end
	local fade = 0
	if typeof(endedAt) == "number" then
		fade = if shattered then 1 else math.clamp((now - endedAt) / fadeSeconds, 0, 1)
	end
	local health = model:GetAttribute("Health")
	local maxHealth = model:GetAttribute("MaxHealth")
	if typeof(health) == "number" then
		if health < v.lastHealth - 0.01 then
			v.flashUntil = t + 0.08
		end
		v.lastHealth = health
	end
	local frac = if typeof(health) == "number" and typeof(maxHealth) == "number" and maxHealth > 0 then health / maxHealth else 1
	local flashing = t < v.flashUntil
	if flashing ~= v.flashing then
		v.flashing = flashing
		v.shield.Color = if flashing then Color3.fromRGB(255, 235, 200) else v.baseColor
	end
	local flicker = frac < 0.3 and math.sin(t * 40) > 0.6
	local visible = formK * (1 - fade) * (if flicker then 0.5 else 1)
	v.shield.LocalTransparencyModifier = 1 - visible
	setBeamAlpha(v, 1 - visible * (if flashing then 1 else 0.35 + 0.45 * frac))
end

-- EMP Overcharge ----------------------------------------------------------------------------------
-- The server flies the charge; clients blink and crackle it while it winds up, then draw the dome
-- and a few bolts on BurstedAt.

type EmpView = { landed: boolean, bursted: boolean, nextCrackle: number }
local empViews: { [Model]: EmpView } = {}
local liveEmps: { [Model]: boolean } = {}

local function empDome(at: Vector3, radius: number)
	local folder = EffectsController.folder()
	local dome = fxPart("EmpDome", Vector3.one, EMP_BLUE, 0.1)
	dome.Shape = Enum.PartType.Ball
	dome.Material = Enum.Material.ForceField
	dome.CFrame = CFrame.new(at)
	dome.Parent = folder
	local bolts: { BasePart } = {}
	for _ = 1, 6 do
		local dir = Vector3.new(math.random() - 0.5, math.random() * 0.8, math.random() - 0.5)
		dir = if dir.Magnitude > 0.05 then dir.Unit else Vector3.yAxis
		local p0 = at
		for seg = 1, 3 do
			local jitter = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 2
			local p1 = at + dir * radius * (seg / 3) + (if seg < 3 then jitter else Vector3.zero)
			local bolt = fxPart("EmpBolt", Vector3.one, Color3.fromRGB(200, 230, 255), 0)
			placeLine(bolt, p0, p1)
			bolt.Size = Vector3.new(0.12, 0.12, bolt.Size.Z)
			bolt.Parent = folder
			table.insert(bolts, bolt)
			p0 = p1
		end
	end
	local start = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local e = os.clock() - start
		local grow = math.clamp(e / 0.25, 0, 1)
		dome.Size = Vector3.one * (1 + (radius * 2 - 1) * (1 - (1 - grow) * (1 - grow)))
		dome.Transparency = 0.1 + 0.9 * math.clamp((e - 0.25) / 0.6, 0, 1)
		for _, bolt in bolts do
			bolt.Transparency = if e < 0.3 then (if math.random() < 0.3 then 0.7 else 0) else 1
		end
		if e >= 0.85 then
			connection:Disconnect()
			dome:Destroy()
			for _, bolt in bolts do
				bolt:Destroy()
			end
		end
	end)
end

local function animateEmp(model: Model, t: number)
	local view = empViews[model]
	if view == nil then
		local created: EmpView = { landed = false, bursted = false, nextCrackle = 0 }
		empViews[model] = created
		view = created
	end
	local v = view :: EmpView
	local core = model:FindFirstChild("Core")
	if not (core and core:IsA("BasePart")) then
		return
	end
	if typeof(model:GetAttribute("BurstedAt")) == "number" then
		if not v.bursted then
			v.bursted = true
			local radius = model:GetAttribute("Radius")
			empDome(core.Position, if typeof(radius) == "number" then radius else 14)
			EffectsController.impact(core.Position, EMP_BLUE)
			Sfx.play("Eliminate", core.Position, 0.7)
		end
		core.LocalTransparencyModifier = 1
		return
	end
	if typeof(model:GetAttribute("LandedAt")) == "number" then
		if not v.landed then
			v.landed = true
			Sfx.play("WarningBeep", core.Position, 0.5)
		end
		-- Overcharging: blinks faster toward the burst and crackles.
		local burstAt = model:GetAttribute("BurstAt")
		local windup = math.max(if EMP_DEF and EMP_DEF.windupSeconds then EMP_DEF.windupSeconds else 0.8, 0.01)
		local left = if typeof(burstAt) == "number" then math.max(0, burstAt - serverNow()) else 0
		local rate = 6 + 18 * (1 - math.clamp(left / windup, 0, 1))
		core.LocalTransparencyModifier = if math.sin(t * rate) > 0 then 0 else 0.5
		if t >= v.nextCrackle then
			v.nextCrackle = t + 0.22
			pulse(core.Position, EMP_BLUE, 2.2, 0.25)
		end
	end
end

-- Warp Grapple ------------------------------------------------------------------------------------
-- Every client draws the tether (a purple Beam from the grappler's hand to GrappleAnchor). The
-- owner's client also zips its own body From -> Via -> To (it owns the character's physics).

type TetherView = { a0: Attachment, a1: Attachment, endsAt: number }
local tethers: { [Model]: TetherView } = {}
local seenGrapple: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

type Zip = {
	character: Model,
	root: BasePart,
	humanoid: Humanoid,
	from: Vector3,
	via: Vector3,
	to: Vector3,
	l1: number,
	l2: number,
	started: number,
	seconds: number,
}
local zip: Zip? = nil

local function dropTether(character: Model)
	local view = tethers[character]
	if view then
		view.a0:Destroy() -- the Beam lives under a0
		view.a1:Destroy()
		tethers[character] = nil
	end
end

local function startTether(character: Model, anchor: Vector3, seconds: number)
	local hand = character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm") or character:FindFirstChild("HumanoidRootPart")
	if not (hand and hand:IsA("BasePart")) then
		return
	end
	dropTether(character)
	local a0 = Instance.new("Attachment")
	a0.Name = "BlacklineTether"
	a0.Parent = hand
	local a1 = Instance.new("Attachment")
	a1.Name = "BlacklineTetherAnchor"
	a1.Parent = workspace.Terrain
	a1.WorldPosition = anchor
	local beam = Instance.new("Beam")
	beam.Attachment0 = a0
	beam.Attachment1 = a1
	beam.Color = ColorSequence.new(TETHER_PURPLE)
	beam.Width0 = 0.18
	beam.Width1 = 0.1
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Segments = 1
	beam.Transparency = NumberSequence.new(0.1)
	beam.Parent = a0
	tethers[character] = { a0 = a0, a1 = a1, endsAt = os.clock() + seconds + 0.15 }
	pulse(anchor, TETHER_PURPLE, 1.6, 0.35)
	Sfx.play("Swing", hand.Position, 0.8)
end

local function beginZip(character: Model, seconds: number)
	local root = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local via = character:GetAttribute(Gadgets.GRAPPLE_VIA)
	local to = character:GetAttribute(Gadgets.GRAPPLE_TO)
	if not (root and root:IsA("BasePart") and humanoid and typeof(via) == "Vector3" and typeof(to) == "Vector3") then
		return
	end
	-- From wherever the body is now (it may have moved while the request travelled).
	local from = root.Position
	zip = {
		character = character,
		root = root,
		humanoid = humanoid,
		from = from,
		via = via,
		to = to,
		l1 = (via - from).Magnitude,
		l2 = (to - via).Magnitude,
		started = os.clock(),
		seconds = math.max(seconds, 0.05),
	}
end

-- Before each physics step: the zip owns the root's position (ease-out along the two legs).
local function stepZip()
	local z = zip
	if z == nil then
		return
	end
	if z.character.Parent == nil or z.root.Parent == nil or z.humanoid.Health <= 0 then
		zip = nil
		return
	end
	local k = math.clamp((os.clock() - z.started) / z.seconds, 0, 1)
	local eased = 1 - (1 - k) * (1 - k)
	local d = (z.l1 + z.l2) * eased
	local position: Vector3
	if d <= z.l1 then
		position = z.from:Lerp(z.via, if z.l1 > 0.001 then d / z.l1 else 1)
	else
		position = z.via:Lerp(z.to, if z.l2 > 0.001 then (d - z.l1) / z.l2 else 1)
	end
	z.root.CFrame = CFrame.new(position) * z.root.CFrame.Rotation
	z.root.AssemblyLinearVelocity = Vector3.zero
	if k >= 1 then
		zip = nil
	end
end

local function updateGrapples(t: number)
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local start = if character then character:GetAttribute(Gadgets.GRAPPLE_START) else nil
		if character and typeof(start) == "number" and seenGrapple[character] ~= start then
			seenGrapple[character] = start
			local untilAt = character:GetAttribute(Gadgets.GRAPPLE_UNTIL)
			local anchor = character:GetAttribute(Gadgets.GRAPPLE_ANCHOR)
			if typeof(untilAt) == "number" and untilAt > serverNow() - 0.3 and typeof(anchor) == "Vector3" then
				local seconds = math.max(0.1, untilAt - start)
				startTether(character, anchor, seconds)
				if other == player then
					beginZip(character, seconds)
				end
			end
		end
	end
	for character, view in tethers do
		if t >= view.endsAt or character.Parent == nil then
			dropTether(character)
		end
	end
end

-- EMP / revealed status (local player) ------------------------------------------------------------

type StatusUi = {
	label: TextLabel, -- REVEALED, under the cloak timer
	empGui: ScreenGui, -- over the HUD (5) and the controls (6)
	tint: Frame,
	bars: { Frame },
	empLabel: TextLabel,
	blur: BlurEffect,
}
local statusUi: StatusUi? = nil

local function buildStatus()
	local gui = Kit.screen("BlacklineGadgetStatus", 4)
	local label = Kit.text(gui, "REVEALED", UDim2.fromOffset(240, 18), UDim2.new(0.5, 0, 0, 106), Vector2.new(0.5, 0), {
		name = "GadgetStatus",
		color = SONAR_ORANGE,
		font = Kit.Fonts.Heavy,
		maxTextSize = 16,
	})
	label.Visible = false
	local empGui = Kit.screen("BlacklineEmpFx", 7)
	empGui.Enabled = false
	local tint = Kit.new("Frame", {
		Name = "EmpTint",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = EMP_BLUE,
		BackgroundTransparency = 0.9,
		BorderSizePixel = 0,
		Active = false,
	}, empGui) :: Frame
	local bars: { Frame } = {}
	for i = 1, 5 do
		bars[i] = Kit.new("Frame", {
			Name = "Static",
			Size = UDim2.fromScale(1, 0.025),
			BackgroundColor3 = Color3.fromRGB(200, 230, 255),
			BackgroundTransparency = 0.6,
			BorderSizePixel = 0,
			Active = false,
		}, tint) :: Frame
	end
	local empLabel = Kit.text(tint, "SYSTEMS OFFLINE", UDim2.fromOffset(280, 20), UDim2.new(0.5, 0, 0, 106), Vector2.new(0.5, 0), {
		name = "EmpTimer",
		color = EMP_BLUE,
		font = Kit.Fonts.Heavy,
		maxTextSize = 18,
	})
	local blur = Instance.new("BlurEffect")
	blur.Name = "BlacklineEmpBlur"
	blur.Size = 0
	blur.Enabled = false
	statusUi = { label = label, empGui = empGui, tint = tint, bars = bars, empLabel = empLabel, blur = blur }
end

local function updateStatus()
	local ui = statusUi
	if ui == nil then
		return
	end
	local character = player.Character
	local now = serverNow()
	-- Revealed by an enemy scan (Recon Pulse or a drone).
	local spottedUntil = if character then character:GetAttribute("SpottedUntil") else nil
	local spottedTeam = if character then character:GetAttribute("SpottedTeam") else nil
	local revealed = typeof(spottedUntil) == "number" and spottedUntil > now and spottedTeam ~= nil and spottedTeam ~= TeamUtil.teamOf(player)
	ui.label.Visible = revealed
	-- EMP: tint, static and a short camera blur, plus the lockout timer.
	local empUntil = if character then character:GetAttribute(Gadgets.EMP_UNTIL) else nil
	local empStart = if character then character:GetAttribute(Gadgets.EMP_START) else nil
	if typeof(empUntil) == "number" and empUntil > now then
		ui.empGui.Enabled = true
		local blurSeconds = math.max(if EMP_DEF and EMP_DEF.blurSeconds then EMP_DEF.blurSeconds else 1.5, 0.01)
		local since = if typeof(empStart) == "number" then now - empStart else blurSeconds
		local k = 1 - math.clamp(since / blurSeconds, 0, 1)
		local camera = workspace.CurrentCamera
		if camera and ui.blur.Parent ~= camera then
			ui.blur.Parent = camera
		end
		ui.blur.Enabled = k > 0
		ui.blur.Size = 14 * k
		ui.tint.BackgroundTransparency = 0.9 - 0.3 * k
		for _, bar in ui.bars do
			bar.Visible = k > 0
			if k > 0 then
				bar.Position = UDim2.fromScale(0, math.random())
				bar.BackgroundTransparency = 1 - 0.5 * k
			end
		end
		ui.empLabel.Text = string.format("SYSTEMS OFFLINE  %.1f", empUntil - now)
	elseif ui.empGui.Enabled then
		ui.empGui.Enabled = false
		ui.blur.Enabled = false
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
	-- Live barriers / EMP charges, kept by tag signals (no GetTagged table every frame).
	local function track(tag: string, set: { [Model]: boolean }, views: { [Model]: any })
		local function add(instance: Instance)
			if instance:IsA("Model") then
				set[instance] = true
			end
		end
		CollectionService:GetInstanceAddedSignal(tag):Connect(add)
		for _, instance in CollectionService:GetTagged(tag) do
			add(instance)
		end
		CollectionService:GetInstanceRemovedSignal(tag):Connect(function(instance)
			if instance:IsA("Model") then
				set[instance] = nil
				views[instance] = nil
			end
		end)
	end
	track(Gadgets.BARRIER_TAG, liveBarriers, barrierViews)
	track(Gadgets.EMP_TAG, liveEmps, empViews)
	buildOverlay()
	buildStatus()
	CloakFx.start()
	-- The Warp Grapple zip moves the local body before each physics step.
	RunService.PreSimulation:Connect(stepZip)
	local markClock = 0
	RunService.RenderStepped:Connect(function(dt)
		local t = os.clock()
		for barrier in liveBarriers do
			animateBarrier(barrier, t)
		end
		for emp in liveEmps do
			animateEmp(emp, t)
		end
		updateRecon()
		updateGrapples(t)
		updateStatus()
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
