--!strict
-- [RoofGnawer] Client side of the Monastery rooftop dragon (server: RoofGnawerSystem; spec:
-- docs/blackline/ENCOUNTERS.md). Everything here is presentation or prediction; the server owns the
-- fight, damage, the claim, the ride timer, Flame Burst and the landing.
--   * Every dragon (tag BlacklineRoofGnawer): procedural wingbeats / folded wings / crouch / flame
--     rear through the model's Motor6D.Transform (local only), downstroke wing sounds, a health bar
--     while it fights, the purple landing circle (fill grows until the pounce lands), the impact
--     shockwave, flame windup glow and the Flame Burst cone.
--   * Claim window: a local "Claim Dragon" ProximityPrompt at the saddle, created only for eligible
--     players (alive, on ClaimTeam, not downed / held / seated); everyone sees a countdown billboard.
--   * Riding (model RiderId = the local player): InputController "Bike" mode (weapons hidden, joystick
--     kept), camera suspended into a chase camera (the previous CameraType / subject / FOV come back
--     exactly afterwards), jumping off. WASD / stick steer, Space / pad A / ASCEND climb,
--     Ctrl / C / pad L1 / DESCEND drop, F / LMB / pad R1 / R2 / FLAME BURST breathe fire,
--     X / pad B / DISMOUNT get off. The client predicts like the server (speed, body sphere sweep,
--     AirspaceZone box) and sends DragonControl ~20 Hz; Correct + CorrectSeq snap it back. During
--     the server's autopilot (last seconds) it only follows the model.
--   * Rider HUD: a big ride timer, a "LANDING SOON" banner for the last seconds, FLAME BURST with a
--     cooldown fill (greyed with the reason when the server blocks it), large touch buttons.

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local TeamUtil = require(Shared.Util.TeamUtil)
local CameraController = require(script.Parent.CameraController)
local EffectsController = require(script.Parent.EffectsController)
local InputController = require(script.Parent.InputController)

local RoofGnawerController = {}

local CFG = Config.RoofGnawer
local TAG = "BlacklineRoofGnawer"
local RENDER_NAME = "BlacklineDragonRide"
local SEND_INTERVAL = 1 / 20
local SURFACE_GAP = 0.05
local ACTION_PRIORITY = Enum.ContextActionPriority.High.Value + 50
local FLYING = { Pounce = true, Return = true, Riding = true, Landing = true, Defeated = true, Departing = true }
local FIGHTING = { Perched = true, Crouch = true, Pounce = true, Recovery = true, Return = true }
local PANEL = Color3.fromRGB(14, 15, 18)
local WHITE = Color3.new(1, 1, 1)
local RED = Color3.fromRGB(239, 90, 90)

local player = Players.LocalPlayer

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function numberAttr(model: Instance, key: string): number?
	local value = model:GetAttribute(key)
	return if typeof(value) == "number" then value else nil
end

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(className)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function playSound(spec: { Id: string, Volume: number, Speed: number }, at: Vector3, scale: number?)
	local holder = Instance.new("Attachment")
	holder.Name = "DragonSfx"
	holder.Parent = workspace.Terrain
	holder.WorldPosition = at
	local sound = Instance.new("Sound")
	sound.SoundId = spec.Id
	sound.Volume = spec.Volume * (scale or 1)
	sound.PlaybackSpeed = spec.Speed * (0.94 + math.random() * 0.12)
	sound.RollOffMinDistance = 14
	sound.RollOffMaxDistance = 260
	sound.Parent = holder
	sound:Play()
	Debris:AddItem(holder, 4)
end

local function fxPart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	transparency: number,
	shape: Enum.PartType?
): Part
	local p = Instance.new("Part")
	p.Name = name
	if shape then
		p.Shape = shape
	end
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Transparency = transparency
	p.Material = Enum.Material.Neon
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Parent = EffectsController.folder()
	return p
end

local FLAT = CFrame.Angles(0, 0, math.rad(90)) -- a cylinder's axis is X: this lays it flat

-- Rigs (every dragon) ------------------------------------------------------------------------------------

type Rig = {
	model: Model,
	joints: { [string]: Motor6D },
	current: { [string]: CFrame },
	flapClock: number,
	lastFlap: number,
	burstUntil: number,
	circle: { Part }?,
	circleFill: Part?,
	circleCenter: Vector3?,
	prompt: ProximityPrompt?,
	claimBoard: BillboardGui?,
	healthBoard: BillboardGui?,
	connections: { RBXScriptConnection },
}

local rigs: { [Model]: Rig } = {}

local function joint(model: Model, name: string): Motor6D?
	local found = model:FindFirstChild(name, true)
	return if found and found:IsA("Motor6D") then found else nil
end

local function clearCircle(rig: Rig)
	if rig.circle then
		for _, part in rig.circle do
			part:Destroy()
		end
	end
	rig.circle = nil
	rig.circleFill = nil
	rig.circleCenter = nil
end

local function buildCircle(rig: Rig, center: Vector3, radius: number)
	clearCircle(rig)
	local color = CFG.CircleColor
	local base = CFrame.new(center + Vector3.new(0, 0.07, 0))
	local parts: { Part } = {}
	table.insert(
		parts,
		fxPart(
			"DragonCircleRing",
			Vector3.new(0.1, radius * 2, radius * 2),
			base * FLAT,
			color,
			0.35,
			Enum.PartType.Cylinder
		)
	)
	table.insert(
		parts,
		fxPart(
			"DragonCircleHole",
			Vector3.new(0.12, radius * 2 - 1.2, radius * 2 - 1.2),
			(base + Vector3.new(0, 0.01, 0)) * FLAT,
			Color3.fromRGB(30, 10, 45),
			0.55,
			Enum.PartType.Cylinder
		)
	)
	local fill = fxPart(
		"DragonCircleFill",
		Vector3.new(0.14, 0.5, 0.5),
		(base + Vector3.new(0, 0.02, 0)) * FLAT,
		color,
		0.45,
		Enum.PartType.Cylinder
	)
	table.insert(parts, fill)
	for i = 0, 1 do
		local bar = fxPart(
			"DragonCircleStar",
			Vector3.new(radius * 1.5, 0.14, 0.35),
			(base + Vector3.new(0, 0.03, 0)) * CFrame.Angles(0, math.rad(45 + i * 90), 0),
			color,
			0.2
		)
		table.insert(parts, bar)
	end
	rig.circle = parts
	rig.circleFill = fill
	rig.circleCenter = center
end

local function updateCircle(rig: Rig)
	local center = rig.model:GetAttribute("CircleCenter")
	local radius = numberAttr(rig.model, "CircleRadius") or CFG.CircleRadius
	if typeof(center) ~= "Vector3" then
		if rig.circle then
			clearCircle(rig)
		end
		return
	end
	if rig.circleCenter ~= center then
		buildCircle(rig, center, radius)
	end
	local fill = rig.circleFill
	local endsAt = numberAttr(rig.model, "CircleEndsAt")
	if fill and endsAt then
		local total = CFG.CrouchSeconds + CFG.PounceSeconds
		local a = math.clamp(1 - (endsAt - serverNow()) / total, 0.03, 1)
		local d = radius * 2 * a
		fill.Size = Vector3.new(0.14, d, d)
		fill.Transparency = 0.6 - 0.3 * a + 0.1 * math.sin(os.clock() * 18)
	end
end

local function claimEligible(model: Model): boolean
	if model:GetAttribute("Phase") ~= "Claimable" then
		return false
	end
	local team = TeamUtil.teamOf(player)
	if team == nil or team ~= model:GetAttribute("ClaimTeam") then
		return false
	end
	local flow = player:GetAttribute("FlowState")
	if flow ~= nil and flow ~= "InMatch" then
		return false
	end
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if not (character and humanoid and humanoid.Health > 0) then
		return false
	end
	if character:GetAttribute("Downed") or character:GetAttribute("BellvineHeld") or humanoid.Sit then
		return false
	end
	return true
end

local function updateClaim(rig: Rig)
	local model = rig.model
	local seat = model:FindFirstChild("Seat")
	if not (seat and seat:IsA("BasePart")) then
		return
	end
	local claimable = model:GetAttribute("Phase") == "Claimable"
	local eligible = claimEligible(model)
	-- The prompt exists only for eligible players; the server re-checks every claim.
	if eligible and rig.prompt == nil then
		local prompt = make("ProximityPrompt", {
			Name = "ClaimDragon",
			ActionText = "Claim Dragon",
			ObjectText = "Roof Gnawer",
			HoldDuration = CFG.ClaimHoldSeconds,
			MaxActivationDistance = CFG.ClaimDistance - 1,
			RequiresLineOfSight = false,
			KeyboardKeyCode = Enum.KeyCode.E,
		}, seat) :: ProximityPrompt
		prompt.Triggered:Connect(function()
			Net.event("DragonAction"):FireServer("Claim")
		end)
		rig.prompt = prompt
	elseif not eligible and rig.prompt then
		rig.prompt:Destroy()
		rig.prompt = nil
	end
	if claimable then
		local board = rig.claimBoard
		if board == nil then
			board = make("BillboardGui", {
				Name = "DragonClaimBoard",
				Size = UDim2.fromOffset(240, 46),
				StudsOffset = Vector3.new(0, 4.5, 0),
				AlwaysOnTop = true,
				MaxDistance = 300,
				LightInfluence = 0,
				ResetOnSpawn = false,
			}, seat) :: BillboardGui
			make("TextLabel", {
				Name = "Text",
				Size = UDim2.fromScale(1, 1),
				BackgroundColor3 = PANEL,
				BackgroundTransparency = 0.25,
				Font = Enum.Font.GothamBlack,
				TextSize = 20,
				TextColor3 = WHITE,
				Text = "",
			}, board)
			rig.claimBoard = board
		end
		local label = (board :: BillboardGui):FindFirstChild("Text") :: TextLabel
		local endsAt = numberAttr(model, "ClaimEndsAt") or serverNow()
		local left = math.max(0, math.ceil(endsAt - serverNow()))
		local team = model:GetAttribute("ClaimTeam")
		local teamName = if team == "Teal" or team == "Amber" then Config.Teams[team].DisplayName else "?"
		label.Text = if eligible
			then string.format("CLAIM DRAGON · %d", left)
			else string.format("%s CAN CLAIM · %d", teamName, left)
		label.TextColor3 = TeamUtil.color(if typeof(team) == "string" then team else nil)
	elseif rig.claimBoard then
		rig.claimBoard:Destroy()
		rig.claimBoard = nil
	end
end

local function updateHealth(rig: Rig)
	local model = rig.model
	local fighting = FIGHTING[model:GetAttribute("Phase") :: string] == true
	if fighting and rig.healthBoard == nil then
		local root = model.PrimaryPart
		if root == nil then
			return
		end
		local board = make("BillboardGui", {
			Name = "DragonHealth",
			Size = UDim2.fromOffset(170, 30),
			StudsOffset = Vector3.new(0, 11, 0),
			AlwaysOnTop = true,
			MaxDistance = 220,
			LightInfluence = 0,
			ResetOnSpawn = false,
		}, root) :: BillboardGui
		make("TextLabel", {
			Size = UDim2.new(1, 0, 0, 14),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBlack,
			TextSize = 12,
			TextColor3 = CFG.EyeColor,
			Text = "ROOF GNAWER",
			TextStrokeTransparency = 0.4,
		}, board)
		local track = make("Frame", {
			Name = "Track",
			Size = UDim2.new(1, 0, 0, 8),
			Position = UDim2.fromOffset(0, 18),
			BackgroundColor3 = Color3.fromRGB(30, 26, 36),
			BorderSizePixel = 0,
		}, board)
		make(
			"Frame",
			{ Name = "Fill", Size = UDim2.fromScale(1, 1), BackgroundColor3 = CFG.EyeColor, BorderSizePixel = 0 },
			track
		)
		rig.healthBoard = board
	elseif not fighting and rig.healthBoard then
		rig.healthBoard:Destroy()
		rig.healthBoard = nil
	end
	local board = rig.healthBoard
	if board then
		local hp = numberAttr(model, "Health") or 0
		local max = numberAttr(model, "MaxHealth") or CFG.MaxHealth
		local track = board:FindFirstChild("Track")
		local fill = if track then track:FindFirstChild("Fill") else nil
		if fill and fill:IsA("Frame") then
			fill.Size = UDim2.fromScale(math.clamp(hp / math.max(max, 1), 0, 1), 1)
			fill.BackgroundColor3 = if model:GetAttribute("Phase") == "Recovery"
				then Color3.fromRGB(255, 220, 90)
				else CFG.EyeColor
		end
	end
end

local function lerpJoint(rig: Rig, name: string, target: CFrame, alpha: number)
	local motor = rig.joints[name]
	if motor == nil then
		return
	end
	local current = (rig.current[name] or CFrame.identity):Lerp(target, alpha)
	rig.current[name] = current
	motor.Transform = current
end

local function animate(rig: Rig, dt: number)
	local model = rig.model
	local phase = model:GetAttribute("Phase")
	local folded = model:GetAttribute("WingsFolded") == true
	local t = os.clock()
	local flying = not folded and FLYING[phase :: string] == true
	local theta, psi = math.rad(18) + math.rad(3) * math.sin(t * 1.5), math.rad(30)
	if folded then
		theta, psi = math.rad(48), math.rad(64)
	elseif flying then
		local rate = if phase == "Riding" then 2.1 else 2.8
		rig.flapClock += dt * rate
		local s = math.sin(rig.flapClock * 2 * math.pi)
		theta, psi = math.rad(10) + math.rad(40) * s, math.rad(6)
		-- Downstroke: one wingbeat sound per cycle.
		if rig.lastFlap > 0 and s <= 0 then
			local root = model.PrimaryPart
			if root then
				playSound(CFG.Sounds.Wingbeat, root.Position, if phase == "Riding" then 0.8 else 1)
			end
		end
		rig.lastFlap = s
	elseif phase == "Crouch" then
		theta, psi = math.rad(38) + math.rad(5) * math.sin(t * 14), math.rad(4)
	end
	local alpha = 1 - math.exp(-dt * 12)
	lerpJoint(rig, "WingLJoint", CFrame.Angles(0, psi, 0) * CFrame.Angles(0, 0, -theta), if flying then 1 else alpha)
	lerpJoint(rig, "WingRJoint", CFrame.Angles(0, -psi, 0) * CFrame.Angles(0, 0, theta), if flying then 1 else alpha)
	local body = CFrame.identity
	if phase == "Crouch" then
		body = CFrame.new(0, -1.3, 0.5) * CFrame.Angles(math.rad(-14), 0, 0)
	elseif phase == "Recovery" then
		body = CFrame.new(0, -1.5, 0) * CFrame.Angles(math.rad(-6), 0, math.rad(4) * math.sin(t * 3))
	elseif folded then
		body = CFrame.new(0, -1.1, 0)
	elseif flying then
		body = CFrame.new(0, 0.35 * math.sin(rig.flapClock * 2 * math.pi + 1), 0)
	end
	lerpJoint(rig, "BodyJoint", body, alpha)
	local neck = CFrame.identity
	local windupUntil = numberAttr(model, "FlameWindupUntil")
	if windupUntil and serverNow() < windupUntil then
		neck = CFrame.Angles(math.rad(28), 0, 0)
	elseif t < rig.burstUntil then
		neck = CFrame.Angles(math.rad(-18), 0, 0)
	elseif phase == "Recovery" then
		neck = CFrame.Angles(math.rad(-22), 0, 0)
	elseif phase == "Crouch" then
		neck = CFrame.Angles(math.rad(-8), 0, 0)
	end
	lerpJoint(rig, "NeckJoint", neck, alpha)
	-- Eyes dim while it recovers.
	local head = model:FindFirstChild("Head", true)
	local glow = if head then head:FindFirstChild("EyeGlow") else nil
	if glow and glow:IsA("PointLight") then
		glow.Brightness = if phase == "Recovery" then 0.4 else 1.4
	end
end

local function removeRig(model: Model)
	local rig = rigs[model]
	if rig == nil then
		return
	end
	rigs[model] = nil
	for _, connection in rig.connections do
		connection:Disconnect()
	end
	clearCircle(rig)
	if rig.prompt then
		rig.prompt:Destroy()
	end
	if rig.claimBoard then
		rig.claimBoard:Destroy()
	end
	if rig.healthBoard then
		rig.healthBoard:Destroy()
	end
end

local function addRig(instance: Instance)
	if not instance:IsA("Model") or rigs[instance] then
		return
	end
	local model = instance
	local rig: Rig = {
		model = model,
		joints = {},
		current = {},
		flapClock = 0,
		lastFlap = 0,
		burstUntil = 0,
		circle = nil,
		circleFill = nil,
		circleCenter = nil,
		prompt = nil,
		claimBoard = nil,
		healthBoard = nil,
		connections = {},
	}
	for _, name in { "WingLJoint", "WingRJoint", "BodyJoint", "NeckJoint" } do
		local motor = joint(model, name)
		if motor then
			rig.joints[name] = motor
		end
	end
	table.insert(
		rig.connections,
		model.AncestryChanged:Connect(function(_, parent)
			if parent == nil then
				removeRig(model)
			end
		end)
	)
	rigs[model] = rig
end

-- Effects (DragonFx) -------------------------------------------------------------------------------------

local function mouthOf(model: Model): Vector3
	local mouth = model:FindFirstChild("Mouth", true)
	if mouth and mouth:IsA("Attachment") then
		return mouth.WorldPosition
	end
	return model:GetPivot():PointToWorldSpace(Vector3.new(0, 6.2, -8.6))
end

local function impactFx(center: Vector3, radius: number)
	local ring = fxPart(
		"DragonShock",
		Vector3.new(0.2, 2, 2),
		CFrame.new(center + Vector3.new(0, 0.2, 0)) * FLAT,
		CFG.CircleColor,
		0.2,
		Enum.PartType.Cylinder
	)
	TweenService:Create(
		ring,
		TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = Vector3.new(0.2, radius * 2.6, radius * 2.6), Transparency = 1 }
	):Play()
	Debris:AddItem(ring, 0.6)
	local dustHolder = fxPart("DragonDust", Vector3.new(1, 1, 1), CFrame.new(center + Vector3.new(0, 0.5, 0)), WHITE, 1)
	local dust = make("ParticleEmitter", {
		Texture = "rbxasset://textures/particles/smoke_main.dds",
		Color = ColorSequence.new(Color3.fromRGB(150, 140, 150)),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2), NumberSequenceKeypoint.new(1, 6) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 1) }),
		Lifetime = NumberRange.new(0.8, 1.4),
		Speed = NumberRange.new(10, 22),
		SpreadAngle = Vector2.new(180, 15),
		EmissionDirection = Enum.NormalId.Top,
		Rate = 0,
		Drag = 4,
	}, dustHolder) :: ParticleEmitter
	dust:Emit(36)
	Debris:AddItem(dustHolder, 2)
	playSound(CFG.Sounds.Impact, center)
end

local function windupFx(model: Model, seconds: number)
	local at = mouthOf(model)
	local orb =
		fxPart("DragonWindup", Vector3.new(0.4, 0.4, 0.4), CFrame.new(at), CFG.FlameColor, 0.1, Enum.PartType.Ball)
	local light = make("PointLight", { Color = CFG.FlameColor, Range = 4, Brightness = 2 }, orb) :: PointLight
	TweenService:Create(
		orb,
		TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ Size = Vector3.new(2.2, 2.2, 2.2) }
	):Play()
	TweenService:Create(light, TweenInfo.new(seconds), { Range = 16, Brightness = 5 }):Play()
	local start = os.clock()
	local connection: RBXScriptConnection? = nil
	connection = RunService.RenderStepped:Connect(function()
		if os.clock() - start > seconds or model.Parent == nil then
			if connection then
				connection:Disconnect()
			end
			orb:Destroy()
			return
		end
		orb.CFrame = CFrame.new(mouthOf(model))
	end)
	playSound(CFG.Sounds.Screech, at, 0.6)
end

local function burstFx(model: Model, origin: Vector3, direction: Vector3)
	local rig = rigs[model]
	if rig then
		rig.burstUntil = os.clock() + 0.5
	end
	local holder = fxPart("DragonFlame", Vector3.new(1, 1, 1), CFrame.lookAt(origin, origin + direction), WHITE, 1)
	local speed = CFG.FlameRange / 0.6
	local flame = make("ParticleEmitter", {
		Texture = "rbxasset://textures/particles/fire_main.dds",
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 230, 140)),
			ColorSequenceKeypoint.new(0.4, CFG.FlameColor),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(120, 20, 10)),
		}),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.4), NumberSequenceKeypoint.new(1, 7.5) }),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.05),
			NumberSequenceKeypoint.new(0.75, 0.4),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Lifetime = NumberRange.new(0.5, 0.65),
		Speed = NumberRange.new(speed * 0.85, speed),
		SpreadAngle = Vector2.new(CFG.FlameConeDegrees * 0.8, CFG.FlameConeDegrees * 0.8),
		EmissionDirection = Enum.NormalId.Front,
		Rate = 0,
		LightEmission = 0.85,
		Drag = 1.5,
		RotSpeed = NumberRange.new(-120, 120),
		Rotation = NumberRange.new(0, 360),
	}, holder) :: ParticleEmitter
	flame:Emit(150)
	local light = make("PointLight", { Color = CFG.FlameColor, Range = 24, Brightness = 6 }, holder) :: PointLight
	TweenService:Create(light, TweenInfo.new(0.8), { Brightness = 0 }):Play()
	Debris:AddItem(holder, 2)
	playSound(CFG.Sounds.Flame, origin)
end

local function onFx(kind: any, model: any, a: any, b: any)
	if not (typeof(model) == "Instance" and model:IsA("Model")) then
		return
	end
	if kind == "Impact" and typeof(a) == "Vector3" then
		impactFx(a, if typeof(b) == "number" then b else CFG.CircleRadius)
	elseif kind == "Screech" then
		playSound(CFG.Sounds.Screech, model:GetPivot().Position)
	elseif kind == "FlameWindup" then
		windupFx(model, if typeof(a) == "number" then math.clamp(a, 0.05, 3) else CFG.FlameWindup)
	elseif kind == "FlameBurst" and typeof(a) == "Vector3" and typeof(b) == "Vector3" then
		burstFx(model, a, b)
	end
end

-- Riding ---------------------------------------------------------------------------------------------------

local riding: Model? = nil
local leftModel: Model? = nil -- the dragon we just got off: no re-entry until the server clears RiderId
local position = Vector3.zero
local yaw = 0
local speed = 0
local lookYaw = 0
local lookPitch = math.rad(-14)
local sendClock = 0
local flameGuard = 0
local params: RaycastParams? = nil
local paramsClock = 0
local controls: any = nil
local saved: { cameraType: Enum.CameraType, subject: Instance?, fov: number }? = nil
local connections: { RBXScriptConnection } = {}
local lookTouches: { [InputObject]: boolean } = {}
local pendingLook = Vector2.zero
local padLook = Vector2.zero
local keyAscend, keyDescend = false, false
local touchAscend: InputObject? = nil
local touchDescend: InputObject? = nil
local hud: ScreenGui? = nil
local hudRefs: { [string]: any } = {}
local rideTotal = CFG.RideSeconds

local exit: (reason: string) -> ()

local function held(input: InputObject?): boolean
	return input ~= nil
		and input.UserInputState ~= Enum.UserInputState.End
		and input.UserInputState ~= Enum.UserInputState.Cancel
end

local function getControls(): any
	if controls == nil then
		local scripts = player:FindFirstChild("PlayerScripts")
		local module = if scripts then scripts:FindFirstChild("PlayerModule") else nil
		if module and module:IsA("ModuleScript") then
			local ok, result = pcall(function()
				return (require(module) :: any):GetControls()
			end)
			if ok then
				controls = result
			end
		end
	end
	return controls
end

local function moveVector(): Vector3
	local c = getControls()
	if c then
		local ok, value = pcall(function()
			return c:GetMoveVector()
		end)
		if ok and typeof(value) == "Vector3" then
			return value
		end
	end
	return Vector3.zero
end

local function humanoidOf(): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local function collisionParams(model: Model): RaycastParams
	local list: { Instance } = { model, EffectsController.folder() }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(list, other.Character)
		end
	end
	for _, name in { "BlacklineGadgets", "BlacklineVehicles", "CrosswireBots", "CrosswireDummies", "CrosswireRuntime" } do
		local found = workspace:FindFirstChild(name)
		if found then
			table.insert(list, found)
		end
	end
	local p = RaycastParams.new()
	p.FilterType = Enum.RaycastFilterType.Exclude
	p.FilterDescendantsInstances = list
	p.IgnoreWater = true
	p.RespectCanCollide = true
	return p
end

-- The server's sweep (RoofGnawerSystem): stop short of the first surface, never cross one.
local function sweep(from: Vector3, path: Vector3, p: RaycastParams): Vector3
	local length = path.Magnitude
	if length < 0.0005 then
		return from
	end
	local unit = path.Unit
	local allowed = length
	local sphere = workspace:Spherecast(from, CFG.BodyRadius, path, p)
	if sphere then
		allowed = math.max(0, sphere.Distance - SURFACE_GAP)
	end
	local ray = workspace:Raycast(from, unit * (allowed + CFG.BodyRadius + SURFACE_GAP), p)
	if ray then
		allowed = math.min(allowed, math.max(0, ray.Distance - CFG.BodyRadius - SURFACE_GAP))
	end
	local to = from + unit * allowed
	if allowed > 0.001 and workspace:Raycast(to, from - to, p) then
		return from
	end
	return to
end

local function clampAirspace(model: Model, p: Vector3): Vector3
	local cf = model:GetAttribute("AirCFrame")
	local size = model:GetAttribute("AirSize")
	local margin = numberAttr(model, "AirMargin") or CFG.AirspaceMargin
	if typeof(cf) ~= "CFrame" or typeof(size) ~= "Vector3" then
		return p
	end
	local o = cf:PointToObjectSpace(p)
	local h = (size / 2 - Vector3.one * margin):Max(Vector3.zero)
	return cf:PointToWorldSpace(
		Vector3.new(math.clamp(o.X, -h.X, h.X), math.clamp(o.Y, -h.Y, h.Y), math.clamp(o.Z, -h.Z, h.Z))
	)
end

local function requestFlame()
	local model = riding
	if model == nil or os.clock() < flameGuard then
		return
	end
	local t = serverNow()
	local blocked = model:GetAttribute("FlameBlocked")
	local readyAt = math.max(numberAttr(model, "FlameReadyAt") or 0, numberAttr(model, "FlameWindupUntil") or 0)
	local endsAt = numberAttr(model, "RideEndsAt") or 0
	if typeof(blocked) == "string" or t < readyAt or t >= endsAt then
		return
	end
	flameGuard = os.clock() + 0.35
	Net.event("DragonAction"):FireServer("Flame")
end

-- HUD -----------------------------------------------------------------------------------------------------

local function roundButton(
	gui: Instance,
	name: string,
	text: string,
	size: number,
	at: UDim2,
	color: Color3
): TextButton
	local button = make("TextButton", {
		Name = name,
		AnchorPoint = Vector2.new(1, 1),
		Position = at,
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = color,
		BackgroundTransparency = 0.15,
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = math.floor(size / 6.5),
		TextColor3 = WHITE,
		AutoButtonColor = false,
		TextWrapped = true,
	}, gui) :: TextButton
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, button)
	make(
		"UIStroke",
		{ Color = WHITE, Thickness = 2, Transparency = 0.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border },
		button
	)
	return button
end

local function buildHud()
	local gui = make(
		"ScreenGui",
		{ Name = "BlacklineDragonHud", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 7 }
	)
	local touch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	-- Ride timer, top centre.
	local timer = make("Frame", {
		Name = "Timer",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.fromOffset(230, 92),
		BackgroundColor3 = PANEL,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
	}, gui)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, timer)
	hudRefs.stroke = make("UIStroke", { Color = CFG.EyeColor, Thickness = 2, Transparency = 0.2 }, timer)
	make("TextLabel", {
		Size = UDim2.new(1, 0, 0, 18),
		Position = UDim2.fromOffset(0, 4),
		BackgroundTransparency = 1,
		Text = "DRAGON RIDE",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = CFG.EyeColor,
	}, timer)
	hudRefs.seconds = make("TextLabel", {
		Size = UDim2.new(1, 0, 0, 50),
		Position = UDim2.fromOffset(0, 20),
		BackgroundTransparency = 1,
		Text = "30",
		Font = Enum.Font.GothamBlack,
		TextSize = 48,
		TextColor3 = WHITE,
	}, timer)
	local track = make("Frame", {
		Size = UDim2.new(1, -24, 0, 8),
		Position = UDim2.new(0, 12, 1, -14),
		BackgroundColor3 = Color3.fromRGB(40, 38, 46),
		BorderSizePixel = 0,
	}, timer)
	hudRefs.bar =
		make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = CFG.EyeColor, BorderSizePixel = 0 }, track)
	hudRefs.banner = make("TextLabel", {
		Name = "LandingSoon",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 108),
		Size = UDim2.fromOffset(300, 44),
		BackgroundColor3 = Color3.fromRGB(150, 30, 30),
		BackgroundTransparency = 0.1,
		Text = "LANDING SOON",
		Visible = false,
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		TextColor3 = WHITE,
	}, gui)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, hudRefs.banner)
	hudRefs.reason = make("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 156),
		Size = UDim2.fromOffset(320, 22),
		BackgroundTransparency = 1,
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = Color3.fromRGB(220, 220, 225),
		TextStrokeTransparency = 0.4,
		Visible = false,
	}, gui)
	if touch then
		-- Large thumb buttons on the right; the BLACKLINE joystick (left) steers.
		local flame = roundButton(gui, "FlameBurst", "FLAME\nBURST", 132, UDim2.new(1, -26, 1, -30), CFG.FlameColor)
		hudRefs.flame = flame
		hudRefs.flameFill = make("Frame", {
			Name = "Cooldown",
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.fromScale(0, 1),
			Size = UDim2.fromScale(1, 0),
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.45,
			BorderSizePixel = 0,
			ZIndex = 2,
		}, flame)
		make("UICorner", { CornerRadius = UDim.new(1, 0) }, hudRefs.flameFill)
		flame.Activated:Connect(requestFlame)
		local ascend = roundButton(gui, "Ascend", "ASCEND", 100, UDim2.new(1, -40, 1, -180), PANEL)
		local descend = roundButton(gui, "Descend", "DESCEND", 100, UDim2.new(1, -176, 1, -40), PANEL)
		ascend.InputBegan:Connect(function(input: InputObject)
			if
				input.UserInputType == Enum.UserInputType.Touch
				or input.UserInputType == Enum.UserInputType.MouseButton1
			then
				touchAscend = input
			end
		end)
		descend.InputBegan:Connect(function(input: InputObject)
			if
				input.UserInputType == Enum.UserInputType.Touch
				or input.UserInputType == Enum.UserInputType.MouseButton1
			then
				touchDescend = input
			end
		end)
		local dismount = make("TextButton", {
			Name = "Dismount",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -18, 0, 14),
			Size = UDim2.fromOffset(120, 54),
			BackgroundColor3 = PANEL,
			BackgroundTransparency = 0.15,
			Text = "DISMOUNT",
			Font = Enum.Font.GothamBlack,
			TextSize = 16,
			TextColor3 = WHITE,
			AutoButtonColor = true,
		}, gui) :: TextButton
		make("UICorner", { CornerRadius = UDim.new(0, 10) }, dismount)
		make("UIStroke", { Color = WHITE, Thickness = 1.5, Transparency = 0.4 }, dismount)
		dismount.Activated:Connect(function()
			exit("dismount")
		end)
	else
		local panel = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -18),
			Size = UDim2.fromOffset(380, 58),
			BackgroundColor3 = PANEL,
			BackgroundTransparency = 0.2,
			BorderSizePixel = 0,
		}, gui)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, panel)
		local flame = make("TextLabel", {
			Name = "FlameBurst",
			Size = UDim2.new(1, -16, 0, 26),
			Position = UDim2.fromOffset(8, 4),
			BackgroundColor3 = CFG.FlameColor,
			BackgroundTransparency = 0.1,
			Text = "FLAME BURST READY  [F / LMB]",
			Font = Enum.Font.GothamBlack,
			TextSize = 14,
			TextColor3 = WHITE,
		}, panel)
		make("UICorner", { CornerRadius = UDim.new(0, 4) }, flame)
		hudRefs.flame = flame
		hudRefs.flameFill = make("Frame", {
			Name = "Cooldown",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.fromScale(0, 1),
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.45,
			BorderSizePixel = 0,
			ZIndex = 2,
		}, flame)
		make("TextLabel", {
			Size = UDim2.new(1, 0, 0, 20),
			Position = UDim2.fromOffset(0, 34),
			BackgroundTransparency = 1,
			Text = "W/S fly  A/D turn  Space up  Ctrl/C down  F/LMB flame  X dismount",
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = Color3.fromRGB(170, 174, 182),
		}, panel)
	end
	gui.Parent = player:WaitForChild("PlayerGui")
	hud = gui
end

local function updateHud(model: Model)
	if hud == nil then
		return
	end
	local t = serverNow()
	local endsAt = numberAttr(model, "RideEndsAt") or t
	local remaining = math.max(0, endsAt - t)
	local landing = model:GetAttribute("Autopilot") == true or remaining <= CFG.LandingWarnSeconds
	hudRefs.seconds.Text = tostring(math.ceil(remaining))
	hudRefs.seconds.TextColor3 = if landing then RED else WHITE
	hudRefs.bar.Size = UDim2.fromScale(math.clamp(remaining / math.max(rideTotal, 0.1), 0, 1), 1)
	hudRefs.bar.BackgroundColor3 = if landing then RED else CFG.EyeColor
	hudRefs.stroke.Color = if landing then RED else CFG.EyeColor
	hudRefs.banner.Visible = landing
	hudRefs.banner.BackgroundTransparency = if landing then 0.1 + 0.3 * (0.5 + 0.5 * math.sin(os.clock() * 8)) else 1
	-- Mark the safe landing pad while the server's autopilot flies the dragon onto it.
	local padPoint = model:GetAttribute("PadPoint")
	if landing and hudRefs.padMarker == nil and typeof(padPoint) == "Vector3" then
		local anchor = make("Attachment", { Name = "BlacklineDragonPad", Position = padPoint }, workspace.Terrain)
		local board = make("BillboardGui", {
			Name = "DragonPadMarker",
			Adornee = anchor,
			Size = UDim2.fromOffset(150, 40),
			StudsOffset = Vector3.new(0, 4, 0),
			AlwaysOnTop = true,
			LightInfluence = 0,
		}, hud)
		make("TextLabel", {
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = PANEL,
			BackgroundTransparency = 0.2,
			Text = "LANDING PAD",
			Font = Enum.Font.GothamBlack,
			TextSize = 18,
			TextColor3 = CFG.CircleColor,
		}, board)
		hudRefs.padMarker = anchor
	end
	local blocked = model:GetAttribute("FlameBlocked")
	local readyAt = math.max(numberAttr(model, "FlameReadyAt") or 0, numberAttr(model, "FlameWindupUntil") or 0)
	local cooldown = math.max(0, readyAt - t)
	local over = t >= endsAt
	local reason: string? = if typeof(blocked) == "string" then blocked elseif over then "Ride over" else nil
	hudRefs.reason.Visible = reason ~= nil
	hudRefs.reason.Text = if reason then "Flame Burst disabled: " .. reason else ""
	local flame = hudRefs.flame
	local fill = hudRefs.flameFill
	if flame and fill then
		local total = CFG.FlameWindup + CFG.FlameCooldown
		local fraction = if reason then 1 else math.clamp(cooldown / total, 0, 1)
		if fill.AnchorPoint.X == 1 then
			fill.Size = UDim2.fromScale(fraction, 1)
		else
			fill.Size = UDim2.fromScale(1, fraction)
		end
		flame.BackgroundColor3 = if reason then Color3.fromRGB(90, 90, 96) else CFG.FlameColor
		local touchButton = flame:IsA("TextButton")
		if reason then
			flame.Text = if touchButton then "FLAME\nOFF" else "FLAME BURST OFF"
		elseif cooldown > 0 then
			flame.Text = if touchButton
				then string.format("%.0f", math.ceil(cooldown))
				else string.format("FLAME BURST  %.0f s", math.ceil(cooldown))
		else
			flame.Text = if touchButton then "FLAME\nBURST" else "FLAME BURST READY  [F / LMB]"
		end
	end
end

-- Ride step ---------------------------------------------------------------------------------------------

local function step(frameDt: number)
	local dt = math.min(frameDt, 1 / 20)
	local model = riding
	if model == nil then
		return
	end
	if model.Parent == nil or model:GetAttribute("RiderId") ~= player.UserId then
		exit("server")
		return
	end
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end
	paramsClock -= dt
	if params == nil or paramsClock <= 0 then
		params = collisionParams(model)
		paramsClock = 1
	end
	local p = params :: RaycastParams

	-- Look offsets (mouse, right-side drags, right stick); they ease back behind the dragon.
	local sens = math.rad(Config.Controls.DroneLookSensitivity)
	local looked = false
	if not UserInputService.TouchEnabled or UserInputService.KeyboardEnabled then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		local mouse = UserInputService:GetMouseDelta()
		if mouse.Magnitude > 0 then
			local mouseSens = math.rad(Config.Controls.DroneMouseSensitivity)
			lookYaw -= mouse.X * mouseSens
			lookPitch -= mouse.Y * mouseSens
			looked = true
		end
	end
	if pendingLook.Magnitude > 0 then
		lookYaw -= pendingLook.X * sens
		lookPitch -= pendingLook.Y * sens
		pendingLook = Vector2.zero
		looked = true
	end
	if padLook.Magnitude > 0.15 then
		lookYaw -= padLook.X * math.rad(150) * dt
		lookPitch += padLook.Y * math.rad(90) * dt
		looked = true
	end
	if not looked then
		lookYaw *= math.exp(-dt * 1.5)
	end
	lookYaw = math.clamp(lookYaw, -2.6, 2.6)
	lookPitch = math.clamp(lookPitch, math.rad(-60), math.rad(25))

	local autopilot = model:GetAttribute("Autopilot") == true
	local bank, pitch = 0, 0
	if autopilot then
		-- The server flies to the landing pad; follow it.
		local pivot = model:GetPivot()
		position = pivot.Position
		local look = pivot.LookVector
		yaw = math.atan2(-look.X, -look.Z)
		speed = 0
	else
		local stick = InputController.stickVector()
		local move = moveVector() + Vector3.new(stick.X, 0, stick.Y)
		if move.Magnitude < 0.05 and UserInputService:GetFocusedTextBox() == nil then
			local function down(a: Enum.KeyCode, b: Enum.KeyCode): number
				return if UserInputService:IsKeyDown(a) or UserInputService:IsKeyDown(b) then 1 else 0
			end
			move = Vector3.new(
				down(Enum.KeyCode.D, Enum.KeyCode.Right) - down(Enum.KeyCode.A, Enum.KeyCode.Left),
				0,
				down(Enum.KeyCode.S, Enum.KeyCode.Down) - down(Enum.KeyCode.W, Enum.KeyCode.Up)
			)
		end
		local throttle = math.clamp(-move.Z, -1, 1)
		local steer = math.clamp(move.X, -1, 1)
		local wantSpeed = throttle * CFG.Speed * (if throttle < 0 then 0.5 else 1)
		local delta = wantSpeed - speed
		speed += math.sign(delta) * math.min(math.abs(delta), CFG.Accel * dt)
		yaw -= steer * CFG.TurnRate * dt
		local up = (if keyAscend or held(touchAscend) then 1 else 0)
			- (if keyDescend or held(touchDescend) then 1 else 0)
		local forward = CFrame.Angles(0, yaw, 0).LookVector
		local wanted = forward * speed * dt + Vector3.new(0, up * CFG.VerticalSpeed * dt, 0)
		local lift = Vector3.new(0, CFG.BodyHeight, 0)
		local swept = sweep(position + lift, wanted, p) - lift
		if wanted.Magnitude > 0.01 and (swept - position).Magnitude < wanted.Magnitude * 0.9 then
			speed *= 0.4 -- hit a wall
		end
		position = clampAirspace(model, swept)
		bank = -steer * math.clamp(math.abs(speed) / CFG.Speed, 0, 1) * 0.35
		pitch = up * 0.18 - math.clamp(speed / CFG.Speed, -1, 1) * 0.06
		model:PivotTo(CFrame.new(position) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, bank))
		sendClock -= dt
		if sendClock <= 0 then
			sendClock = SEND_INTERVAL
			Net.unreliable("DragonControl"):FireServer(position, yaw)
		end
	end

	-- Chase camera.
	local speedFraction = math.clamp(math.abs(speed) / CFG.Speed, 0, 1)
	camera.CFrame = CFrame.new(position + Vector3.new(0, 6.5, 0))
		* CFrame.Angles(0, yaw + lookYaw, 0)
		* CFrame.Angles(lookPitch, 0, 0)
		* CFrame.new(0, 3, 22 + speedFraction * 4)
	camera.FieldOfView = 70 + speedFraction * 10

	if InputController.droneFiring() then
		requestFlame()
	end
	updateHud(model)
end

local function bindActions()
	-- High priority so Space never reaches the default jump (a seated jump would unseat the rider).
	ContextActionService:BindActionAtPriority(
		"DragonAscend",
		function(_name: string, state: Enum.UserInputState, _input: InputObject)
			keyAscend = state == Enum.UserInputState.Begin or state == Enum.UserInputState.Change
			return Enum.ContextActionResult.Sink
		end,
		false,
		ACTION_PRIORITY,
		Enum.KeyCode.Space,
		Enum.KeyCode.ButtonA
	)
	ContextActionService:BindActionAtPriority(
		"DragonDescend",
		function(_name: string, state: Enum.UserInputState, _input: InputObject)
			keyDescend = state == Enum.UserInputState.Begin or state == Enum.UserInputState.Change
			return Enum.ContextActionResult.Sink
		end,
		false,
		ACTION_PRIORITY,
		Enum.KeyCode.LeftControl,
		Enum.KeyCode.C,
		Enum.KeyCode.ButtonL1
	)
	ContextActionService:BindActionAtPriority(
		"DragonFlame",
		function(_name: string, state: Enum.UserInputState, _input: InputObject)
			if state == Enum.UserInputState.Begin then
				requestFlame()
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		ACTION_PRIORITY,
		Enum.KeyCode.F,
		Enum.KeyCode.ButtonR2
	)
	ContextActionService:BindActionAtPriority(
		"DragonDismount",
		function(_name: string, state: Enum.UserInputState, _input: InputObject)
			if state == Enum.UserInputState.Begin then
				task.defer(exit, "dismount")
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		ACTION_PRIORITY,
		Enum.KeyCode.X,
		Enum.KeyCode.ButtonB
	)
end

local function unbindActions()
	for _, name in { "DragonAscend", "DragonDescend", "DragonFlame", "DragonDismount" } do
		ContextActionService:UnbindAction(name)
	end
	keyAscend, keyDescend = false, false
	touchAscend, touchDescend = nil, nil
end

local function enter(model: Model)
	if riding ~= nil then
		return
	end
	local humanoid = humanoidOf()
	local camera = workspace.CurrentCamera
	if not (humanoid and humanoid.Health > 0 and camera) then
		return
	end
	riding = model
	saved = { cameraType = camera.CameraType, subject = camera.CameraSubject, fov = camera.FieldOfView }
	local pivot = model:GetPivot()
	position = pivot.Position
	local look = pivot.LookVector
	yaw = math.atan2(-look.X, -look.Z)
	speed = 0
	lookYaw = 0
	lookPitch = math.rad(-14)
	sendClock = 0
	flameGuard = 0
	params = nil
	table.clear(lookTouches)
	pendingLook = Vector2.zero
	rideTotal = math.max(1, (numberAttr(model, "RideEndsAt") or (serverNow() + CFG.RideSeconds)) - serverNow())
	InputController.setMode("Bike")
	CameraController.setSuspended(true)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	bindActions()
	buildHud()
	table.insert(
		connections,
		model:GetAttributeChangedSignal("CorrectSeq"):Connect(function()
			local corrected = model:GetAttribute("Correct")
			if typeof(corrected) == "Vector3" then
				position = corrected
				speed *= 0.5
			end
		end)
	)
	table.insert(
		connections,
		model:GetAttributeChangedSignal("RideEndsAt"):Connect(function()
			local endsAt = numberAttr(model, "RideEndsAt")
			if endsAt then
				rideTotal = math.max(rideTotal, endsAt - serverNow())
			end
		end)
	)
	table.insert(
		connections,
		model.AncestryChanged:Connect(function(_, parent)
			if parent == nil then
				exit("server")
			end
		end)
	)
	table.insert(
		connections,
		humanoid.Died:Connect(function()
			exit("died")
		end)
	)
	RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Camera.Value + 3, step)
end

exit = function(reason: string)
	local model = riding
	if model == nil then
		return
	end
	riding = nil
	leftModel = model
	RunService:UnbindFromRenderStep(RENDER_NAME)
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
	table.clear(lookTouches)
	unbindActions()
	if hud then
		hud:Destroy()
		hud = nil
	end
	if hudRefs.padMarker then
		hudRefs.padMarker:Destroy()
	end
	table.clear(hudRefs)
	if reason == "dismount" and model.Parent and model:GetAttribute("RiderId") == player.UserId then
		Net.event("DragonAction"):FireServer("Dismount")
	end
	-- Camera back exactly as it was before the ride.
	local camera = workspace.CurrentCamera
	local before = saved
	saved = nil
	local humanoid = humanoidOf()
	if camera then
		camera.CameraType = if before then before.cameraType else Enum.CameraType.Custom
		local subject = if before then before.subject else nil
		if subject and subject.Parent ~= nil then
			camera.CameraSubject = subject
		elseif humanoid then
			camera.CameraSubject = humanoid
		end
		camera.FieldOfView = if before then before.fov else Config.Blaster.DefaultFov
	end
	CameraController.setSuspended(false)
	if humanoid then
		humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
	end
	InputController.setMode("Foot")
	if CameraController.getMode() ~= "Match" then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end
end

function RoofGnawerController.isRiding(): boolean
	return riding ~= nil
end

-- Lifecycle -----------------------------------------------------------------------------------------------

local claimClock = 0

local function frame(dt: number)
	claimClock -= dt
	local refresh = claimClock <= 0
	if refresh then
		claimClock = 0.2
	end
	for model, rig in rigs do
		if model.Parent == nil then
			removeRig(model)
			continue
		end
		animate(rig, dt)
		updateCircle(rig)
		if refresh then
			updateClaim(rig)
			updateHealth(rig)
			local mine = model:GetAttribute("RiderId") == player.UserId
			if leftModel == model and not mine then
				leftModel = nil
			end
			if riding == nil and mine and leftModel ~= model then
				enter(model)
			end
		end
	end
end

function RoofGnawerController.init()
	Net.event("DragonFx").OnClientEvent:Connect(onFx)
end

function RoofGnawerController.start()
	for _, model in CollectionService:GetTagged(TAG) do
		addRig(model)
	end
	CollectionService:GetInstanceAddedSignal(TAG):Connect(addRig)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(instance: Instance)
		if instance:IsA("Model") then
			removeRig(instance)
		end
	end)
	RunService.PreSimulation:Connect(frame)
	player.CharacterRemoving:Connect(function()
		exit("died")
	end)
	UserInputService.TouchStarted:Connect(function(input, processed)
		local camera = workspace.CurrentCamera
		if riding and not processed and camera and input.Position.X > camera.ViewportSize.X * 0.38 then
			lookTouches[input] = true
		end
	end)
	UserInputService.TouchMoved:Connect(function(input)
		if riding and lookTouches[input] then
			pendingLook += Vector2.new(input.Delta.X, input.Delta.Y)
		end
	end)
	UserInputService.TouchEnded:Connect(function(input)
		lookTouches[input] = nil
	end)
	UserInputService.InputChanged:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.Thumbstick2 then
			padLook = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
end

return RoofGnawerController
