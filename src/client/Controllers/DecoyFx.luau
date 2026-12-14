--!strict
-- [GadgetsV2] Decoy Projector v2, client side (docs/blackline/GADGETS_V2.md "Owner feedback pass").
-- Started from GadgetController. The server (GadgetSystem) owns the decoy: placement, its movement
-- plan, health, fake fire (ShotFx, drawn by EffectsController) and the pop. This module only draws:
--   * the body: the server's anchored copies (Model "Body") are posed locally every frame from the
--     shared plan (shared/Weapons/DecoyMotion) at the same server time as the server's hitbox: it
--     runs (stride, bob, lean) and strafes (side steps), stops between legs, then stands and sways;
--     while it has a target (AimAt) it turns to face it;
--   * formation: a beam fans from the owner's projector while the copy builds up from the feet;
--   * hits (Hits / HitAt): a flinch, a short flicker and a crackle;
--   * the end: on DissipatedAt it breaks into drifting strips; on Popped also a ring burst;
--   * the owner's team sees a subtle blue tint (a local Highlight, def.teamTint) so it reads as a
--     decoy to them; enemies see no tint;
--   * a local "BlacklineWorldWeapon" with a "Muzzle" attachment rides the copy's gun position, so
--     EffectsController's muzzle flash and tracer start at the barrel;
--   * DecoyFlashAt / DecoyFlashUntil on the local character (the server sets them on players who
--     shot a decoy down): a full-screen white-cyan flash with DECOY! that fades (readable with the
--     sound off).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local TeamUtil = require(Shared.Util.TeamUtil)
local Gadgets = require(Shared.Weapons.Gadgets)
local DecoyMotion = require(Shared.Weapons.DecoyMotion)
local EffectsController = require(script.Parent.EffectsController)
local Sfx = require(script.Parent.Parent.Util.Sfx)

local player = Players.LocalPlayer

local DecoyFx = {}

local DEF = Gadgets.get("decoy_projector")
local HOLO = if DEF and DEF.hologramColor then DEF.hologramColor else Color3.fromRGB(63, 208, 224)
local TINT = if DEF and DEF.teamTint then DEF.teamTint else Color3.fromRGB(70, 150, 255)
local FORM_SECONDS = if DEF and DEF.formSeconds then DEF.formSeconds else 0.5
local FADE_SECONDS = if DEF and DEF.fadeSeconds then DEF.fadeSeconds else 0.6
local LOOK_DEGREES = if DEF and DEF.lookDegrees then DEF.lookDegrees else 40
local LOOK_PERIOD = if DEF and DEF.lookPeriod then DEF.lookPeriod else 4.5
local MUZZLE_OFFSET = CFrame.new(0.35, 0.55, -1.6) -- matches the server's fake-shot origin
local FLINCH_SECONDS = 0.2
local TURN_RATE = 10 -- facing smoothing (1/s)

local LEG_PARTS: { [string]: { side: number, lower: boolean } } = {
	LeftUpperLeg = { side = -1, lower = false },
	LeftLowerLeg = { side = -1, lower = true },
	LeftFoot = { side = -1, lower = true },
	RightUpperLeg = { side = 1, lower = false },
	RightLowerLeg = { side = 1, lower = true },
	RightFoot = { side = 1, lower = true },
	["Left Leg"] = { side = -1, lower = false },
	["Right Leg"] = { side = 1, lower = false },
}

type View = {
	origin: CFrame,
	parts: { BasePart },
	rel: { [BasePart]: CFrame },
	leg: { [BasePart]: { side: number, lower: boolean } },
	hip: { [number]: Vector3 }, -- per side, relative to the origin
	knee: { [number]: Vector3 },
	head: { [BasePart]: boolean },
	neck: Vector3,
	bottom: number, -- lowest / highest part extents, relative to the origin
	top: number,
	partCount: number,
	plan: DecoyMotion.Plan?,
	yaw: number?, -- smoothed facing angle
	phase: number,
	lastHits: number,
	flinchUntil: number,
	nextGlitch: number,
	glitchUntil: number,
	beam: { BasePart },
	scan: BasePart?,
	highlight: Highlight?,
	muzzle: Model?,
	dissolved: boolean,
}

local views: { [Model]: View } = {}
local live: { [Model]: boolean } = {}

local function serverNow(): number
	return workspace:GetServerTimeNow()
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

local function ring(at: Vector3, color: Color3, radius: number, seconds: number)
	local part = fxPart("DecoyRing", Vector3.new(0.15, 1, 1), color, 0.3)
	part.Shape = Enum.PartType.Cylinder
	part.CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90))
	part.Parent = EffectsController.folder()
	local start = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local k = math.clamp((os.clock() - start) / seconds, 0, 1)
		local size = 1 + radius * 2 * k
		part.Size = Vector3.new(0.15, size, size)
		part.Transparency = 0.3 + 0.7 * k
		if k >= 1 then
			connection:Disconnect()
			part:Destroy()
		end
	end)
end

local function placeLine(part: BasePart, from: Vector3, to: Vector3)
	local length = (to - from).Magnitude
	part.Size = Vector3.new(0.05, 0.05, math.max(0.05, length))
	part.CFrame = CFrame.lookAt((from + to) / 2, to)
end

local function clearFx(view: View)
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

local function dropView(model: Model)
	local view = views[model]
	if view then
		clearFx(view)
		if view.highlight then
			view.highlight:Destroy()
		end
		if view.muzzle then
			view.muzzle:Destroy()
		end
		views[model] = nil
	end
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

local function bodyParts(model: Model): { BasePart }
	local list: { BasePart } = {}
	local body = model:FindFirstChild("Body")
	if body then
		for _, child in body:GetChildren() do
			if child:IsA("BasePart") then
				table.insert(list, child)
			end
		end
	end
	return list
end

-- (Re)reads the copies. Parts this view already knows keep their recorded pose: this client has
-- moved them since, and re-reading their CFrame would bake the animation in.
local function buildView(model: Model, previous: View?): View?
	local origin = model:GetAttribute("Origin")
	if typeof(origin) ~= "CFrame" then
		return nil
	end
	local parts = bodyParts(model)
	if #parts == 0 then
		return nil
	end
	local rel: { [BasePart]: CFrame } = {}
	local leg: { [BasePart]: { side: number, lower: boolean } } = {}
	local hip: { [number]: Vector3 } = {}
	local knee: { [number]: Vector3 } = {}
	local bottom, top = math.huge, -math.huge
	for _, part in parts do
		local r = (if previous then previous.rel[part] else nil) or origin:ToObjectSpace(part.CFrame)
		rel[part] = r
		bottom = math.min(bottom, r.Position.Y - part.Size.Y / 2)
		top = math.max(top, r.Position.Y + part.Size.Y / 2)
		local info = LEG_PARTS[part.Name]
		if info then
			leg[part] = info
			local joint = r.Position + r.UpVector * (part.Size.Y / 2)
			if part.Name == "LeftUpperLeg" or part.Name == "RightUpperLeg" or part.Name == "Left Leg" or part.Name == "Right Leg" then
				hip[info.side] = joint
			elseif part.Name == "LeftLowerLeg" or part.Name == "RightLowerLeg" then
				knee[info.side] = joint
			end
		end
	end
	-- The head and whatever sits on it (hair, hats, visor) turn together about the neck.
	local head: { [BasePart]: boolean } = {}
	local neck = Vector3.new(0, 1.5, 0)
	local body = model:FindFirstChild("Body")
	local headPart = if body then body:FindFirstChild("Head") else nil
	if headPart and headPart:IsA("BasePart") and rel[headPart] then
		local headAt = rel[headPart].Position
		neck = headAt - Vector3.new(0, headPart.Size.Y / 2, 0)
		for _, part in parts do
			local at = rel[part].Position
			local offset = at - headAt
			if at.Y >= neck.Y - 0.05 and Vector3.new(offset.X, 0, offset.Z).Magnitude <= 1.6 then
				head[part] = true
			end
		end
	end
	local view: View = {
		origin = origin,
		parts = parts,
		rel = rel,
		leg = leg,
		hip = hip,
		knee = knee,
		head = head,
		neck = neck,
		bottom = bottom,
		top = top,
		partCount = #parts,
		plan = if previous then previous.plan else nil,
		yaw = if previous then previous.yaw else nil,
		phase = if previous then previous.phase else math.random() * math.pi * 2,
		lastHits = if previous then previous.lastHits else 0,
		flinchUntil = 0,
		nextGlitch = os.clock() + 1.5 + math.random() * 2,
		glitchUntil = 0,
		beam = {},
		scan = nil,
		highlight = if previous then previous.highlight else nil,
		muzzle = if previous then previous.muzzle else nil,
		dissolved = false,
	}
	return view
end

local function dissolveBits(view: View, color: Color3, count: number)
	local folder = EffectsController.folder()
	local bits: { { part: BasePart, from: Vector3, drift: Vector3 } } = {}
	for i = 1, count do
		local source = view.parts[math.random(1, #view.parts)]
		local at = source.Position + Vector3.new((math.random() - 0.5) * 1.2, (math.random() - 0.5) * 0.8, (math.random() - 0.5) * 0.6)
		local bit = fxPart("DecoyBit", Vector3.new(0.3 + math.random() * 0.7, 0.07, 0.07), color, 0.2)
		bit.CFrame = CFrame.new(at)
		bit.Parent = folder
		local side = if i % 2 == 0 then 1 else -1
		table.insert(bits, { part = bit, from = at, drift = Vector3.new(side * (0.4 + math.random() * 1.2), 1 + math.random() * 1.6, (math.random() - 0.5) * 0.8) })
	end
	local start = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local k = math.clamp((os.clock() - start) / 0.8, 0, 1)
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

local function myTeam(): string?
	return TeamUtil.teamOf(player)
end

local function ensureTint(model: Model, view: View)
	local friendly = model:GetAttribute("Team") ~= nil and model:GetAttribute("Team") == myTeam()
	if friendly and view.highlight == nil then
		local highlight = Instance.new("Highlight")
		highlight.Name = "BlacklineDecoyTint"
		highlight.FillColor = TINT
		highlight.FillTransparency = 0.72
		highlight.OutlineColor = TINT
		highlight.OutlineTransparency = 0.35
		highlight.DepthMode = Enum.HighlightDepthMode.Occluded
		highlight.Adornee = model:FindFirstChild("Body")
		highlight.Parent = model
		view.highlight = highlight
	elseif not friendly and view.highlight then
		view.highlight:Destroy()
		view.highlight = nil
	end
end

local function ensureMuzzle(model: Model, view: View): BasePart?
	local holder = view.muzzle
	if holder == nil or holder.Parent ~= model then
		local created = Instance.new("Model")
		created.Name = "BlacklineWorldWeapon" -- EffectsController.muzzleOf looks for this
		local part = fxPart("Barrel", Vector3.new(0.1, 0.1, 0.1), HOLO, 1)
		part.Parent = created
		local attachment = Instance.new("Attachment")
		attachment.Name = "Muzzle"
		attachment.Parent = part
		created.Parent = model
		view.muzzle = created
		holder = created
	end
	local barrel = (holder :: Model):FindFirstChild("Barrel")
	return if barrel and barrel:IsA("BasePart") then barrel else nil
end

local function lerpAngle(a: number, b: number, k: number): number
	local d = (b - a + math.pi) % (2 * math.pi) - math.pi
	return a + d * k
end

local function animate(model: Model, t: number, dt: number)
	local view = views[model]
	local parts = bodyParts(model)
	if view == nil or (#parts ~= view.partCount and not view.dissolved) then
		if view then
			clearFx(view)
		end
		view = buildView(model, view)
		if view == nil then
			return
		end
		views[model] = view
	end
	local v = view :: View
	if v.plan == nil then
		v.plan = DecoyMotion.decode(model)
	end
	ensureTint(model, v)
	local now = serverNow()
	local bornAt = model:GetAttribute("BornAt")
	local age = if typeof(bornAt) == "number" then now - bornAt else FORM_SECONDS
	local dissipatedAt = model:GetAttribute("DissipatedAt")
	local fade = if typeof(dissipatedAt) == "number" then math.clamp((now - dissipatedAt) / FADE_SECONDS, 0, 1) else 0

	-- Where it is and which way it faces.
	local plan = v.plan
	local position = v.origin.Position
	local facing = v.origin.LookVector
	local mode = "I"
	local legT = 0
	local speed = 0
	if plan then
		local s = DecoyMotion.sample(plan, now)
		position, facing, mode, legT, speed = s.position, s.facing, s.mode, s.legT, s.velocity.Magnitude
	end
	local aimAt = model:GetAttribute("AimAt")
	if mode ~= "R" and typeof(aimAt) == "Vector3" then
		local flat = Vector3.new(aimAt.X - position.X, 0, aimAt.Z - position.Z)
		if flat.Magnitude > 0.5 then
			facing = flat.Unit
		end
	end
	local targetYaw = math.atan2(-facing.X, -facing.Z)
	v.yaw = if v.yaw == nil then targetYaw else lerpAngle(v.yaw :: number, targetYaw, math.clamp(dt * TURN_RATE, 0, 1))
	local base = CFrame.new(position) * CFrame.Angles(0, v.yaw :: number, 0)

	-- Hits: flinch and flicker.
	local hits = model:GetAttribute("Hits")
	if typeof(hits) == "number" and hits > v.lastHits then
		v.lastHits = hits
		v.flinchUntil = t + FLINCH_SECONDS
		v.glitchUntil = t + 0.12
		Sfx.play("Hit", position, 0.6)
	end
	local flinch = math.max(0, (v.flinchUntil - t) / FLINCH_SECONDS)

	-- Body motion: stride, bob and lean while moving; a slow sway and look-around while standing.
	local stride = 0
	local bob = 0
	local lean = CFrame.identity
	local strafing = mode == "S"
	if mode == "R" or mode == "S" then
		local cadence = if mode == "R" then 9.5 else 11
		stride = math.sin(legT * cadence + v.phase)
		bob = math.abs(math.cos(legT * cadence + v.phase)) * (if mode == "R" then 0.22 else 0.1)
		if mode == "R" then
			lean = CFrame.Angles(math.rad(-9), 0, 0)
		else
			lean = CFrame.Angles(0, 0, math.rad(4) * stride)
		end
	end
	local cycle = t * 2 * math.pi / LOOK_PERIOD + v.phase
	local idle = mode == "I" or mode == "P" or mode == "F"
	local swayYaw = if idle then math.sin(cycle * 0.6) * math.rad(6) else 0
	local headYaw = if idle and typeof(aimAt) ~= "Vector3" then math.clamp(math.sin(cycle) * 1.35, -1, 1) * math.rad(LOOK_DEGREES) else 0
	local flinchTilt = CFrame.Angles(math.rad(12) * flinch, 0, math.rad(6) * flinch * (if v.lastHits % 2 == 0 then 1 else -1))
	local root = base * CFrame.new(0, bob, 0) * lean * flinchTilt * CFrame.Angles(0, swayYaw, 0)
	local headTurn = CFrame.new(v.neck) * CFrame.Angles(0, headYaw, 0) * CFrame.new(-v.neck)
	local swing = math.rad(if mode == "R" then 38 elseif strafing then 16 else 0) * stride

	-- Formation: beam + build-up sweep from the feet.
	local forming = math.clamp(age / FORM_SECONDS, 0, 1)
	if forming < 1 and fade == 0 then
		local emitter = emitterOf(model)
		if emitter then
			local targets = {
				Vector3.new(0, v.top, 0),
				Vector3.new(-0.9, 0.2, 0),
				Vector3.new(0.9, 0.2, 0),
				Vector3.new(-0.5, v.bottom, 0),
				Vector3.new(0.5, v.bottom, 0),
			}
			for index, offset in targets do
				local line = v.beam[index]
				if line == nil then
					line = fxPart("DecoyBeam", Vector3.new(0.05, 0.05, 1), HOLO, 0.25)
					line.Parent = EffectsController.folder()
					v.beam[index] = line
				end
				placeLine(line, emitter, base:PointToWorldSpace(offset))
				line.Transparency = 0.25 + 0.6 * forming
			end
		end
		local scan = v.scan
		if scan == nil then
			local created = fxPart("DecoyScan", Vector3.new(2.6, 0.06, 1.6), HOLO, 0.3)
			created.Parent = EffectsController.folder()
			v.scan = created
			scan = created
			Sfx.play("Switch", position, 0.5)
		end
		if scan then
			scan.CFrame = base * CFrame.new(0, v.bottom + (v.top - v.bottom) * forming, 0)
		end
	elseif #v.beam > 0 or v.scan then
		clearFx(v)
	end

	-- Glitch: now and then (and on every hit) it flickers for a moment.
	if t >= v.nextGlitch then
		v.glitchUntil = math.max(v.glitchUntil, t + 0.07)
		v.nextGlitch = t + 2 + math.random() * 2.5
	end
	local glitch = t < v.glitchUntil

	if fade > 0 and not v.dissolved then
		v.dissolved = true
		clearFx(v)
		local popped = model:GetAttribute("Popped") ~= nil
		dissolveBits(v, HOLO, if popped then 28 else 16)
		if popped then
			ring(position, HOLO, 9, 0.5)
			Sfx.play("Eliminate", position, 0.6)
		else
			Sfx.play("Eliminate", position, 0.3)
		end
	end

	for index, part in v.parts do
		if part.Parent == nil then
			continue
		end
		local rel = v.rel[part]
		local frame: CFrame
		local info = v.leg[part]
		if info and swing ~= 0 then
			local hipAt = v.hip[info.side] or Vector3.new(0.5 * info.side, -1, 0)
			local angle = swing * info.side
			local legTurn = if strafing
				then CFrame.new(hipAt) * CFrame.Angles(0, 0, angle) * CFrame.new(-hipAt)
				else CFrame.new(hipAt) * CFrame.Angles(angle, 0, 0) * CFrame.new(-hipAt)
			local kneeTurn = CFrame.identity
			local kneeAt = v.knee[info.side]
			if info.lower and kneeAt and not strafing then
				-- The knee bends on the back swing.
				local bend = math.max(0, -angle) * 1.4 + math.rad(8)
				kneeTurn = CFrame.new(kneeAt) * CFrame.Angles(-bend, 0, 0) * CFrame.new(-kneeAt)
			end
			frame = root * legTurn * kneeTurn * rel
		elseif v.head[part] then
			frame = root * headTurn * rel
		else
			frame = root * rel
		end
		if fade > 0 then
			local side = if index % 2 == 0 then 1 else -1
			frame = frame + Vector3.new(0, fade * 0.5, 0) + root.RightVector * side * fade * 0.6
		end
		part.CFrame = frame
		local hidden = forming < 1 and rel.Position.Y > v.bottom + (v.top - v.bottom) * forming
		local ltm = if hidden then 1 elseif glitch then 0.6 else 0
		part.LocalTransparencyModifier = math.max(ltm, fade)
	end

	local barrel = ensureMuzzle(model, v)
	if barrel then
		barrel.CFrame = base * MUZZLE_OFFSET
	end
	local highlight = v.highlight
	if highlight then
		highlight.FillTransparency = if glitch then 0.4 else 0.72
		highlight.Enabled = fade < 1
	end
end

-- Local flash when this player's shots popped a decoy -------------------------------------------

local flashGui: ScreenGui? = nil
local flashFrame: Frame? = nil
local flashLabel: TextLabel? = nil
local flashFrom = 0
local flashUntil = 0

local function buildFlash()
	if flashGui then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "BlacklineDecoyFlash"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 60
	gui.Enabled = false
	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundColor3 = Color3.fromRGB(220, 250, 255)
	frame.BorderSizePixel = 0
	frame.Parent = gui
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.42)
	label.Size = UDim2.fromScale(0.8, 0.16)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.Text = "DECOY!"
	label.TextColor3 = Color3.fromRGB(20, 120, 160)
	label.TextStrokeTransparency = 0.4
	label.Parent = frame
	gui.Parent = player:WaitForChild("PlayerGui")
	flashGui, flashFrame, flashLabel = gui, frame, label
end

local function onFlashAttribute(character: Model)
	local at = character:GetAttribute("DecoyFlashAt")
	local untilAt = character:GetAttribute("DecoyFlashUntil")
	if typeof(at) ~= "number" or typeof(untilAt) ~= "number" or untilAt <= serverNow() then
		return
	end
	buildFlash()
	flashFrom = os.clock()
	flashUntil = flashFrom + math.max(0.2, untilAt - serverNow())
	Sfx.play("Switch", nil, 0.6)
end

local function watchCharacter(character: Model)
	character:GetAttributeChangedSignal("DecoyFlashAt"):Connect(function()
		onFlashAttribute(character)
	end)
end

local function updateFlash()
	local gui, frame, label = flashGui, flashFrame, flashLabel
	if gui == nil or frame == nil or label == nil then
		return
	end
	local t = os.clock()
	if t >= flashUntil then
		gui.Enabled = false
		return
	end
	gui.Enabled = true
	local k = math.clamp((t - flashFrom) / math.max(0.01, flashUntil - flashFrom), 0, 1)
	frame.BackgroundTransparency = 0.05 + 0.95 * k * k
	label.TextTransparency = math.max(0, k * 1.2 - 0.2)
	label.TextStrokeTransparency = math.max(0.4, k)
end

-- Lifecycle ---------------------------------------------------------------------------------------

function DecoyFx.start()
	local function add(instance: Instance)
		if instance:IsA("Model") then
			live[instance] = true
		end
	end
	CollectionService:GetInstanceAddedSignal(Gadgets.DECOY_TAG):Connect(add)
	for _, instance in CollectionService:GetTagged(Gadgets.DECOY_TAG) do
		add(instance)
	end
	CollectionService:GetInstanceRemovedSignal(Gadgets.DECOY_TAG):Connect(function(instance)
		if instance:IsA("Model") then
			live[instance] = nil
			dropView(instance)
		end
	end)
	player.CharacterAdded:Connect(watchCharacter)
	if player.Character then
		watchCharacter(player.Character)
	end
	RunService.RenderStepped:Connect(function(dt: number)
		local t = os.clock()
		for model in live do
			if model.Parent == nil then
				live[model] = nil
				dropView(model)
			else
				animate(model, t, dt)
			end
		end
		updateFlash()
	end)
end

return DecoyFx
