--!strict
-- Swimming in Terrain water (docs/blackline/SWIMMING.md): vertical swim controls, the underwater
-- look and sound, bubbles and splashes. Every number lives in Config.Swim. The oxygen meter and the
-- touch UP / DOWN buttons are SwimHud; oxygen itself is server-owned (OxygenSystem).
--
-- Controls (only while the own character swims: Humanoid state Swimming, or the head under water)
--   Up    Space / pad A / touch UP       Down  Left Ctrl or C / pad B / touch DOWN
--   Bound with ContextActionService only while swimming (returning Pass, so the default jump and
--   InputController still see them); crouch is switched off in water (C and B would toggle it).
--   A LinearVelocity in Line mode on the HumanoidRootPart drives vertical speed only, smoothed
--   (Response); the Humanoid keeps its normal horizontal swim. Nothing held: a swimmer under water
--   drifts up at FloatSpeed and floats at the surface with the head just out (SurfaceHeadHeight, a
--   gentle bob). Moving while looking well up / down also climbs / dives (LookPitchFactor).
--   UP at the surface while facing a wall at most LedgeClimbMaxHeight above the water climbs out
--   onto it (quays, docks); in open water UP just holds you at the surface. Jumping is disabled while
--   swimming in Foot mode (re-enabled on leaving the water), so Space never fights the controls.
--   Drone mode: the body only floats (Space / Ctrl belong to the drone). Riding the NIGHTSHIFT: off.
-- Look (camera under the surface only): our own ColorCorrectionEffect + BlurEffect on the camera, a
--   denser Atmosphere (or closer fog when Lighting has none) and SoundService.AmbientReverb UnderWater.
--   Leaving the water restores every value we changed, unless the server changed it meanwhile (a new
--   arena's lighting wins).
-- Bubbles from the own head while it is under water, and from every other character whose server
--   attribute Underwater is set (players and bots, within BubbleDistance). A splash (particles +
--   Config.Sounds.Splash) when the own character falls into water at SplashMinSpeed or faster.
-- Firing: InputController.setFireBlocked(true) while the own head is under water
--   (BlockFireUnderwater). The viewmodel is not lowered (that would need ViewmodelController).

local ContextActionService = game:GetService("ContextActionService")
local Debris = game:GetService("Debris")
local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Water = require(Shared.Util.Water)
local Sfx = require(script.Parent.Parent.Util.Sfx)
local InputController = require(script.Parent.InputController)
local SwimHud = require(script.Parent.SwimHud)
local OxygenProgress = require(script.Parent.Parent.UI.OxygenProgress)

local S = Config.Swim
local player = Players.LocalPlayer

local SwimController = {}

local ACTION_UP = "BlacklineSwimUp"
local ACTION_DOWN = "BlacklineSwimDown"
local BOTS_FOLDER = "CrosswireBots"
local OTHERS_EVERY = 0.25 -- seconds between bubble checks on other characters
local CLIMB_TIME = 0.5 -- climbing out: seconds the vault takes
local CLIMB_ON = 1.5 -- climbing out: studs past the wall face the vault ends at
local CLIMB_RISE = 0.6 -- climbing out: share of the vault spent rising before moving onto the ledge
local WADE_SLACK = 1.2 -- wading: studs of play below standing height in which ground counts as "under the feet"
local WADE_MIN_NORMAL_Y = 0.6 -- wading: floors and ramps up to about 53 deg count as ground
local WADE_JUMP_LATCH = 0.4 -- wading: seconds a touch JUMP tap still counts as a climb request
local wadeJumpAt = -math.huge
local SWIMMING = Enum.HumanoidStateType.Swimming
local JUMPING = Enum.HumanoidStateType.Jumping
-- States where the engine (or another controller) owns the body.
local HANDS_OFF: { [Enum.HumanoidStateType]: boolean } = {
	[Enum.HumanoidStateType.Dead] = true,
	[Enum.HumanoidStateType.Seated] = true,
	[Enum.HumanoidStateType.Climbing] = true,
	[Enum.HumanoidStateType.Physics] = true,
	[Enum.HumanoidStateType.PlatformStanding] = true,
	[Enum.HumanoidStateType.Ragdoll] = true,
	[Enum.HumanoidStateType.FallingDown] = true,
	[Enum.HumanoidStateType.GettingUp] = true,
}

-- States that end a vault in progress. Not GettingUp / FallingDown / Climbing: the Humanoid passes
-- through those on its own as the CFramed body leaves the water.
local VAULT_STOPS: { [Enum.HumanoidStateType]: boolean } = {
	[Enum.HumanoidStateType.Seated] = true,
	[Enum.HumanoidStateType.Physics] = true,
	[Enum.HumanoidStateType.PlatformStanding] = true,
	[Enum.HumanoidStateType.Ragdoll] = true,
}

-- Own character
local character: Model? = nil
local humanoid: Humanoid? = nil
local root: BasePart? = nil
local head: BasePart? = nil
local mover: LinearVelocity? = nil
local bubbles: ParticleEmitter? = nil
local charConnections: { RBXScriptConnection } = {}

-- Swim control
local active = false
local vy = 0 -- smoothed vertical speed handed to the mover
local jumpDisabledByUs = false
local keysBound = false
local keyUp = false
local keyDown = false
local rising = false
local diving = false
local surfacedSince: number? = nil
-- Climbing out is a short scripted vault: the root is placed along a path (up, then onto the ledge)
-- each frame from climbStart until climbUntil. A physics lift lost to the Humanoid: it switched to
-- GettingUp as the torso cleared the water, and the swimmer fell back in.
local climbUntil = 0
local climbStart = 0
local climbFrom = Vector3.zero
local climbTo = Vector3.zero
local climbDir = Vector3.zAxis
local climbReadyAt = 0
local fireBlocked = false

-- Water samples for the own body (every S.ClientSampleSeconds)
local sampleClock = math.huge
local headUnder = false
local surfaceY: number? = nil
local lastVelY = 0
local splashReadyAt = 0

-- Underwater look
local fxOn = false
local colorFx: ColorCorrectionEffect? = nil
local blurFx: BlurEffect? = nil
type AtmoSave = {
	atmosphere: Atmosphere,
	density: number,
	haze: number,
	color: Color3,
	setDensity: number,
	setHaze: number,
	setColor: Color3,
}
type FogSave = { fogStart: number, fogEnd: number, fogColor: Color3, setStart: number, setEnd: number, setColor: Color3 }
local atmoSave: AtmoSave? = nil
local fogSave: FogSave? = nil
local reverbSave: Enum.ReverbType? = nil

-- Other characters' bubbles
local otherBubbles: { [Model]: ParticleEmitter } = {}
local othersClock = 0

local view: SwimHud.View = { alive = false, swimming = false, headUnder = false, rising = false, diving = false }

local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-3
end

local function sameColor(a: Color3, b: Color3): boolean
	return near(a.R, b.R) and near(a.G, b.G) and near(a.B, b.B)
end

-- Bubbles and splash ----------------------------------------------------------------------------

local function makeBubbles(target: BasePart): ParticleEmitter
	local holder = Instance.new("Attachment")
	holder.Name = "SwimBubbles"
	holder.Position = Vector3.new(0, 0, -0.6) -- in front of the face
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "Bubbles"
	emitter.Texture = S.Texture
	emitter.Color = ColorSequence.new(S.BubbleColor)
	emitter.LightEmission = 0.4
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 0.24) })
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(0.75, 0.4),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(1, 1.6)
	emitter.Rate = S.BubbleRate
	emitter.Speed = NumberRange.new(1.5, 3)
	emitter.SpreadAngle = Vector2.new(25, 25)
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Acceleration = Vector3.new(0, 3, 0)
	emitter.Drag = 1
	emitter.RotSpeed = NumberRange.new(-60, 60)
	emitter.Enabled = false
	emitter.Parent = holder
	holder.Parent = target
	return emitter
end

local function splash(at: Vector3, speed: number)
	local holder = Instance.new("Attachment")
	holder.Name = "SwimSplash"
	holder.Parent = Workspace.Terrain
	holder.WorldPosition = at
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = S.Texture
	emitter.Color = ColorSequence.new(S.SplashColor)
	emitter.LightEmission = 0.2
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0.7) })
	emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	emitter.Lifetime = NumberRange.new(0.45, 0.9)
	emitter.Speed = NumberRange.new(8, 16)
	emitter.SpreadAngle = Vector2.new(35, 35)
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Acceleration = Vector3.new(0, -Workspace.Gravity * 0.3, 0)
	emitter.Rate = 0
	emitter.Enabled = false
	emitter.Parent = holder
	emitter:Emit(S.SplashParticles)
	Debris:AddItem(holder, 2)
	Sfx.play("Splash", at, math.clamp(speed / 60, 0.5, 1.5))
end

-- Water samples ---------------------------------------------------------------------------------

local function sampleBody()
	local r = root
	if r == nil then
		return
	end
	local under, surf = Water.sample(r.Position)
	if surf == nil then
		-- The root just above the water (bobbing): read the surface a little lower.
		local _, lower = Water.sample(r.Position - Vector3.new(0, 2, 0))
		surf = lower
	end
	surfaceY = surf
	local h = head
	headUnder = if h then Water.isSubmerged(h.Position) else under
end

-- Keys (ContextActionService, only while swimming) ------------------------------------------------

local function onAction(actionName: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
	local held = state == Enum.UserInputState.Begin or state == Enum.UserInputState.Change
	if actionName == ACTION_UP then
		keyUp = held
	elseif actionName == ACTION_DOWN then
		keyDown = held
		if held then
			-- C (keyboard) and B (pad) also toggle crouch in InputController; crouch is off in water.
			task.defer(InputController.setCrouch, false)
		end
	end
	return Enum.ContextActionResult.Pass
end

local function padDown(key: Enum.KeyCode): boolean
	return UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, key)
end

local function bindKeys()
	if keysBound then
		return
	end
	keysBound = true
	local priority = Enum.ContextActionPriority.High.Value
	ContextActionService:BindActionAtPriority(
		ACTION_UP,
		onAction,
		false,
		priority,
		Enum.KeyCode.Space,
		Enum.KeyCode.ButtonA
	)
	ContextActionService:BindActionAtPriority(
		ACTION_DOWN,
		onAction,
		false,
		priority,
		Enum.KeyCode.LeftControl,
		Enum.KeyCode.C,
		Enum.KeyCode.ButtonB
	)
	-- A key already held when we hit the water counts at once (its Begin happened before the bind).
	local typing = UserInputService:GetFocusedTextBox() ~= nil
	keyUp = not typing and (UserInputService:IsKeyDown(Enum.KeyCode.Space) or padDown(Enum.KeyCode.ButtonA))
	keyDown = not typing
		and (
			UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
			or UserInputService:IsKeyDown(Enum.KeyCode.C)
			or padDown(Enum.KeyCode.ButtonB)
		)
end

local function unbindKeys()
	if keysBound then
		keysBound = false
		ContextActionService:UnbindAction(ACTION_UP)
		ContextActionService:UnbindAction(ACTION_DOWN)
	end
	keyUp = false
	keyDown = false
end

local function clearKeys()
	keyUp = false
	keyDown = false
end

-- Swim control ----------------------------------------------------------------------------------

local function setJumpEnabled(h: Humanoid, on: boolean)
	pcall(function()
		h:SetStateEnabled(JUMPING, on)
	end)
end

local function deactivate()
	local lv = mover
	if lv then
		lv.Enabled = false
	end
	if jumpDisabledByUs then
		jumpDisabledByUs = false
		local h = humanoid
		-- In Drone / Bike mode that controller owns the jump state now: leave it alone.
		if h and h.Parent and InputController.mode() == "Foot" then
			setJumpEnabled(h, true)
		end
	end
	active = false
	unbindKeys()
	rising = false
	diving = false
	surfacedSince = nil
	climbUntil = 0
	climbStart = 0
end

local cachedClimbParams: RaycastParams? = nil
local climbParamsAt = -math.huge

local function buildClimbParams(): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local list: { Instance } = {}
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(list, other.Character)
		end
	end
	local bots = Workspace:FindFirstChild(BOTS_FOLDER)
	if bots then
		table.insert(list, bots)
	end
	params.FilterDescendantsInstances = list
	params.IgnoreWater = true
	params.RespectCanCollide = true -- decor you can walk through is neither a ledge nor a floor
	return params
end

-- Rebuilt at most every 0.5 s (characters come and go; this runs every frame while floating).
local function climbParams(): RaycastParams
	local now = os.clock()
	local params = cachedClimbParams
	if params == nil or now - climbParamsAt > 0.5 then
		params = buildClimbParams()
		cachedClimbParams = params
		climbParamsAt = now
	end
	return params :: RaycastParams
end

-- Root centre to the soles of the feet. R15: HipHeight is the leg length below the root's bottom;
-- R6: HipHeight is 0 and the legs are 2 studs below the torso, which the root sits in.
local function feetDrop(h: Humanoid, r: BasePart): number
	if h.RigType == Enum.HumanoidRigType.R6 then
		return r.Size.Y / 2 + 2 + h.HipHeight
	end
	return h.HipHeight + r.Size.Y / 2
end

-- Body states and server holds in which nobody may vault (the server or another controller owns the body).
local function heldBody(c: Model?, r: BasePart): boolean
	return r.Anchored
		or (c ~= nil and (c:GetAttribute("Downed") == true or c:GetAttribute("BellvineHeld") ~= nil
			or c:GetAttribute("DragonRider") ~= nil or c:GetAttribute("DragonSnatched") ~= nil))
end

-- The vault moves the root by CFrame, so collision never stops it: sweep the body along both legs of
-- the path (straight up, then across onto the ledge) and refuse a climb through a deck, roof, railing
-- or bollard.
local VAULT_BALL = 0.75 -- radius of the sphere swept up the swimmer's column
local function vaultPathClear(from: Vector3, standY: number, to: Vector3, drop: number, dir: Vector3, params: RaycastParams): boolean
	local headRoom = 2 -- the head sits above the root centre
	local riseTop = Vector3.new(from.X, standY + headRoom - VAULT_BALL, from.Z)
	local rise = riseTop - from
	if rise.Magnitude > 0.05 and Workspace:Spherecast(from, VAULT_BALL, rise, params) then
		return false
	end
	-- Across at standing height: a box from just above the soles (LedgeClearance under them) to the head.
	local bottom = standY - drop + 0.2
	local top = standY + headRoom
	local size = Vector3.new(1.4, top - bottom, 1)
	local startPos = Vector3.new(from.X, (bottom + top) / 2, from.Z)
	local across = Vector3.new(to.X, startPos.Y, to.Z) - startPos
	if across.Magnitude > 0.05 and Workspace:Blockcast(CFrame.lookAt(startPos, startPos + dir), size, across, params) then
		return false
	end
	return true
end

-- How high a normal jump lifts the feet (UseJumpPower characters: JumpPower^2 / 2g).
local function jumpReach(h: Humanoid): number
	if h.UseJumpPower then
		return h.JumpPower * h.JumpPower / (2 * Workspace.Gravity)
	end
	return h.JumpHeight
end

-- UP at the surface: a wall in front whose top is within reach lifts the swimmer onto it.
-- `minAboveFeet` (wading): only ledges at least that far above the feet (lower ones are a normal jump).
local function tryClimbOut(h: Humanoid, r: BasePart, minAboveFeet: number?): boolean
	local surf = surfaceY
	if surf == nil or heldBody(character, r) then
		return false
	end
	local dir = h.MoveDirection * Vector3.new(1, 0, 1)
	if dir.Magnitude < 0.2 then
		local camera = Workspace.CurrentCamera
		local look = if camera then camera.CFrame.LookVector else r.CFrame.LookVector
		dir = look * Vector3.new(1, 0, 1)
	end
	if dir.Magnitude < 0.01 then
		return false
	end
	dir = dir.Unit
	local params = climbParams()
	local wall = Workspace:Raycast(Vector3.new(r.Position.X, surf + 0.5, r.Position.Z), dir * S.LedgeReach, params)
	if wall == nil or math.abs(wall.Normal.Y) > 0.5 then
		return false -- nothing ahead, or a ramp / beach (walk up it) rather than a wall
	end
	local maxHeight = S.LedgeClimbMaxHeight
	-- Look down onto the wall top from above the highest ledge we accept (a taller wall: the ray
	-- starts inside it and finds nothing).
	local probe = Vector3.new(wall.Position.X, surf + maxHeight + 1, wall.Position.Z) + dir
	local top = Workspace:Raycast(probe, Vector3.new(0, -(maxHeight + 1.5), 0), params)
	if top == nil or top.Normal.Y < 0.7 then
		return false
	end
	local ledgeY = top.Position.Y
	if ledgeY <= surf + 0.3 or ledgeY > surf + maxHeight then
		return false
	end
	-- Room to stand on it.
	if Workspace:Raycast(top.Position + Vector3.new(0, 0.2, 0), Vector3.new(0, 5, 0), params) then
		return false
	end
	-- Vault: rise to standing height (plus LedgeClearance), then move onto the ledge, CLIMB_ON studs past
	-- the wall face.
	local drop = feetDrop(h, r)
	if minAboveFeet and ledgeY - (r.Position.Y - drop) < minAboveFeet then
		return false
	end
	local standY = ledgeY + drop + S.LedgeClearance
	local onto = Vector3.new(wall.Position.X, 0, wall.Position.Z) + dir * CLIMB_ON
	if not vaultPathClear(r.Position, standY, Vector3.new(onto.X, standY, onto.Z), drop, dir, params) then
		return false
	end
	local now = os.clock()
	climbFrom = r.Position
	climbTo = Vector3.new(onto.X, standY, onto.Z)
	climbDir = dir
	climbStart = now
	climbUntil = now + CLIMB_TIME
	climbReadyAt = now + CLIMB_TIME + S.LedgeCooldown
	return true
end

-- Walkable ground (a slipway, beach or shallow floor) within standing reach under the feet, shallow
-- enough that standing on it keeps the head out of the water (deeper floors would drop the swimmer
-- under, turn the float back on and bob them in and out).
local function groundUnderFeet(h: Humanoid, r: BasePart): boolean
	local drop = feetDrop(h, r)
	local hit = Workspace:Raycast(r.Position, Vector3.new(0, -(drop + WADE_SLACK), 0), climbParams())
	if hit == nil or hit.Normal.Y < WADE_MIN_NORMAL_Y then
		return false
	end
	local surf, hd = surfaceY, head
	if surf and hd then
		local headAboveFeet = hd.Position.Y - r.Position.Y + drop
		return hit.Position.Y + headAboveFeet > surf + S.SurfaceHeadHeight * 0.5
	end
	return true
end

-- A jump asked for while wading (the swim keys are unbound then: Space and the touch JUMP are the
-- Humanoid's again).
local function wadeJumpHeld(h: Humanoid): boolean
	if UserInputService:GetFocusedTextBox() ~= nil then
		return false
	end
	local touchUp = SwimHud.touchHeld()
	-- The touch JUMP tap is latched (noteJump): the Humanoid may use up h.Jump before this runs.
	return h.Jump or touchUp or os.clock() - wadeJumpAt <= WADE_JUMP_LATCH or UserInputService:IsKeyDown(Enum.KeyCode.Space)
		or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonA)
end

local function controlStep(dt: number, now: number)
	local h, r, lv = humanoid, root, mover
	if h == nil or r == nil or lv == nil or r.Parent == nil or h.Parent == nil then
		deactivate()
		return
	end
	sampleClock += dt
	if sampleClock >= S.ClientSampleSeconds or climbUntil > now then
		sampleClock = 0
		sampleBody()
	end
	local state = h:GetState()
	local alive = h.Health > 0
	local mode = InputController.mode()
	if mode ~= "Foot" and jumpDisabledByUs then
		jumpDisabledByUs = false -- the drone / bike controller owns the jump state now
	end

	-- Climbing out: place the root along the vault path (rise first, then onto the ledge), then hand the
	-- body back to the Humanoid in Freefall so it lands on the ledge.
	-- A vault ends early if something else takes the body (seated, ragdolled, downed, grabbed).
	if climbStart > 0 and (VAULT_STOPS[state] or heldBody(character, r)) then
		climbStart, climbUntil = 0, 0
	end
	if climbStart > 0 and alive then
		lv.Enabled = false
		local alpha = math.clamp((now - climbStart) / CLIMB_TIME, 0, 1)
		local up = math.min(alpha / CLIMB_RISE, 1)
		up = 1 - (1 - up) * (1 - up) -- ease out
		local across = math.clamp((alpha - CLIMB_RISE * 0.9) / (1 - CLIMB_RISE * 0.9), 0, 1)
		across = across * across * (3 - 2 * across) -- smoothstep
		local flatFrom = Vector3.new(climbFrom.X, 0, climbFrom.Z)
		local flat = flatFrom:Lerp(Vector3.new(climbTo.X, 0, climbTo.Z), across)
		local pos = Vector3.new(flat.X, climbFrom.Y + (climbTo.Y - climbFrom.Y) * up, flat.Z)
		r.CFrame = CFrame.lookAt(pos, pos + climbDir)
		r.AssemblyLinearVelocity = Vector3.zero
		if alpha >= 1 then
			climbStart, climbUntil = 0, 0
			pcall(function()
				h:ChangeState(Enum.HumanoidStateType.Freefall)
			end)
		end
		return
	end
	if climbStart > 0 then
		climbStart, climbUntil = 0, 0 -- died mid-vault
	end

	local inWater = state == SWIMMING or headUnder
	local wanted = alive and mode ~= "Bike" and inWater and not HANDS_OFF[state] and (surfaceY ~= nil or headUnder)
	-- Wading out: with the head above water and walkable ground under the feet, let the Humanoid walk.
	-- The surface float holds the head at the waterline, so on a slipway it pulled the swimmer back down
	-- each time the ramp lifted them, and they could stall where the ramp meets the water.
	local wading = false
	if wanted and not headUnder and groundUnderFeet(h, r) then
		wanted = false
		wading = true
	end
	if not wanted then
		if active or lv.Enabled then
			deactivate()
		end
		-- Wading next to a quay too tall to jump: jump at it to climb out, as when swimming. Also right
		-- after a touch JUMP tap took the body out of Swimming (the latch), while the surface is still known.
		local justJumped = os.clock() - wadeJumpAt <= WADE_JUMP_LATCH and alive and surfaceY ~= nil and not headUnder
		if (wading or justJumped) and mode == "Foot" and now >= climbReadyAt and wadeJumpHeld(h)
			and tryClimbOut(h, r, jumpReach(h) * 0.9) then
			wadeJumpAt = -math.huge
			return -- the vault runs from the next frame
		end
		return
	end
	if not active then
		active = true
		vy = r.AssemblyLinearVelocity.Y -- carry the entry speed in; the brake below slows it
	end
	local foot = mode == "Foot"
	-- Our keys only on foot: piloting the drone, Space / Ctrl belong to it.
	if foot then
		bindKeys()
	else
		unbindKeys()
	end
	if foot and not jumpDisabledByUs and h:GetStateEnabled(JUMPING) then
		jumpDisabledByUs = true
		setJumpEnabled(h, false)
	end
	if InputController.isCrouching() then
		InputController.setCrouch(false)
	end

	local touchUp, touchDown = SwimHud.touchHeld()
	local wantUp = foot and (keyUp or touchUp)
	local wantDown = foot and (keyDown or touchDown)
	if wantUp and wantDown then
		wantUp, wantDown = false, false
	end
	rising, diving = wantUp, wantDown

	if headUnder then
		surfacedSince = nil
	else
		surfacedSince = surfacedSince or now
	end
	-- Floating at the surface: hold the head just out of the water, with a gentle bob.
	local hold = 0
	local surf = surfaceY
	local hd = head
	if surf and hd then
		local gap = surf + S.SurfaceHeadHeight - hd.Position.Y
		hold = math.clamp(gap * S.SurfaceSpring, -S.FloatSpeed, S.FloatSpeed)
			+ math.sin(now * S.SurfaceBobRate) * S.SurfaceBob
	end

	local target: number
	if wantDown then
		target = -S.DiveSpeed
	elseif wantUp then
		if headUnder then
			target = S.RiseSpeed
		else
			target = hold
			local since = surfacedSince
			if since and now - since >= S.SurfaceSettleSeconds and now >= climbReadyAt and tryClimbOut(h, r) then
				return -- the climb drives the mover from the next frame
			end
		end
	else
		target = if headUnder then S.FloatSpeed else hold
		-- Swim where you look: moving while looking well down dives, well up climbs (never out of
		-- the water: at the surface only diving counts).
		if S.LookPitchFactor > 0 then
			local pitch = h.MoveDirection.Y
			if math.abs(pitch) > S.LookPitchDeadzone and (headUnder or pitch < 0) then
				target += pitch * h.WalkSpeed * S.LookPitchFactor
			end
		end
	end

	-- A hard entry (falling in) brakes faster than normal steering.
	local rate = if vy < -S.DiveSpeed * 1.2 then S.Response * 3 else S.Response
	vy += (target - vy) * (1 - math.exp(-dt * rate))
	lv.MaxForce = r.AssemblyMass * Workspace.Gravity * S.ForceScale
	lv.LineVelocity = vy
	lv.Enabled = true
end

local function onStateChanged(_old: Enum.HumanoidStateType, new: Enum.HumanoidStateType)
	if new ~= SWIMMING then
		return
	end
	local r = root
	if r == nil then
		return
	end
	local fall = -math.min(lastVelY, r.AssemblyLinearVelocity.Y)
	local now = os.clock()
	if fall < S.SplashMinSpeed or now < splashReadyAt then
		return
	end
	splashReadyAt = now + S.SplashCooldown
	local _, surf = Water.sample(r.Position)
	if surf == nil then
		local _, lower = Water.sample(r.Position - Vector3.new(0, 3, 0))
		surf = lower
	end
	splash(Vector3.new(r.Position.X, surf or r.Position.Y, r.Position.Z), fall)
end

-- Character -------------------------------------------------------------------------------------

local function unbindCharacter()
	deactivate()
	for _, connection in charConnections do
		connection:Disconnect()
	end
	table.clear(charConnections)
	local lv = mover
	if lv then
		local attachment = lv.Attachment0
		lv:Destroy()
		if attachment then
			attachment:Destroy()
		end
	end
	local emitter = bubbles
	if emitter and emitter.Parent then
		emitter.Parent:Destroy()
	end
	character, humanoid, root, head, mover, bubbles = nil, nil, nil, nil, nil, nil
	headUnder, surfaceY = false, nil
	vy, lastVelY = 0, 0
	sampleClock = math.huge
end

local function bindCharacter(model: Model)
	unbindCharacter()
	model:WaitForChild("Humanoid", 10)
	model:WaitForChild("HumanoidRootPart", 10)
	model:WaitForChild("Head", 5)
	if player.Character ~= model then
		return -- replaced while we waited
	end
	local h = model:FindFirstChildOfClass("Humanoid")
	local rootPart = model:FindFirstChild("HumanoidRootPart")
	if h == nil or rootPart == nil or not rootPart:IsA("BasePart") then
		return
	end
	local headPart = model:FindFirstChild("Head")
	character, humanoid, root = model, h, rootPart :: BasePart
	head = if headPart and headPart:IsA("BasePart") then headPart else nil

	local attachment = Instance.new("Attachment")
	attachment.Name = "SwimAttachment"
	attachment.Parent = rootPart
	local lv = Instance.new("LinearVelocity")
	lv.Name = "SwimLift"
	lv.Attachment0 = attachment
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Line
	lv.LineDirection = Vector3.yAxis
	lv.LineVelocity = 0
	lv.MaxForce = 0
	lv.Enabled = false
	lv.Parent = rootPart
	mover = lv
	local headNow = head
	if headNow then
		bubbles = makeBubbles(headNow)
	end
	table.insert(charConnections, h.StateChanged:Connect(onStateChanged))
	table.insert(charConnections, h.Died:Connect(deactivate))
end

-- Underwater look -------------------------------------------------------------------------------

local function enterFx()
	local camera = Workspace.CurrentCamera
	local cc = colorFx
	if cc == nil then
		cc = Instance.new("ColorCorrectionEffect")
		cc.Name = "SwimUnderwaterColor"
		colorFx = cc
	end
	local blur = blurFx
	if blur == nil then
		blur = Instance.new("BlurEffect")
		blur.Name = "SwimUnderwaterBlur"
		blurFx = blur
	end
	if cc then
		cc.TintColor = S.UnderwaterTint
		cc.Brightness = S.UnderwaterBrightness
		cc.Contrast = S.UnderwaterContrast
		cc.Saturation = S.UnderwaterSaturation
		cc.Enabled = true
		cc.Parent = camera
	end
	if blur then
		blur.Size = S.UnderwaterBlur
		blur.Enabled = true
		blur.Parent = camera
	end
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmosphere then
		local density = math.max(atmosphere.Density, S.UnderwaterAtmosphereDensity)
		atmoSave = {
			atmosphere = atmosphere,
			density = atmosphere.Density,
			haze = atmosphere.Haze,
			color = atmosphere.Color,
			setDensity = density,
			setHaze = S.UnderwaterAtmosphereHaze,
			setColor = S.UnderwaterAtmosphereColor,
		}
		atmosphere.Density = density
		atmosphere.Haze = S.UnderwaterAtmosphereHaze
		atmosphere.Color = S.UnderwaterAtmosphereColor
	else
		local fogEnd = math.min(Lighting.FogEnd, S.UnderwaterFogEnd)
		fogSave = {
			fogStart = Lighting.FogStart,
			fogEnd = Lighting.FogEnd,
			fogColor = Lighting.FogColor,
			setStart = 0,
			setEnd = fogEnd,
			setColor = S.UnderwaterFogColor,
		}
		Lighting.FogStart = 0
		Lighting.FogEnd = fogEnd
		Lighting.FogColor = S.UnderwaterFogColor
	end
	if S.MuffleSound then
		reverbSave = SoundService.AmbientReverb
		SoundService.AmbientReverb = Enum.ReverbType.UnderWater
	end
end

-- Puts back exactly what enterFx changed, unless something else changed it since.
local function exitFx()
	if colorFx then
		colorFx.Enabled = false
	end
	if blurFx then
		blurFx.Enabled = false
	end
	local atmo = atmoSave
	atmoSave = nil
	if atmo and atmo.atmosphere.Parent ~= nil then
		local atmosphere = atmo.atmosphere
		if near(atmosphere.Density, atmo.setDensity) then
			atmosphere.Density = atmo.density
		end
		if near(atmosphere.Haze, atmo.setHaze) then
			atmosphere.Haze = atmo.haze
		end
		if sameColor(atmosphere.Color, atmo.setColor) then
			atmosphere.Color = atmo.color
		end
	end
	local fog = fogSave
	fogSave = nil
	if fog then
		if near(Lighting.FogStart, fog.setStart) then
			Lighting.FogStart = fog.fogStart
		end
		if near(Lighting.FogEnd, fog.setEnd) then
			Lighting.FogEnd = fog.fogEnd
		end
		if sameColor(Lighting.FogColor, fog.setColor) then
			Lighting.FogColor = fog.fogColor
		end
	end
	local reverb = reverbSave
	reverbSave = nil
	if reverb and SoundService.AmbientReverb == Enum.ReverbType.UnderWater then
		SoundService.AmbientReverb = reverb
	end
end

local function fxStep()
	local camera = Workspace.CurrentCamera
	local under = camera ~= nil and Water.isSubmerged(camera.CFrame.Position)
	if under ~= fxOn then
		fxOn = under
		if under then
			enterFx()
		else
			exitFx()
		end
	elseif under and camera then
		-- The camera can be replaced (respawn, cutscene): keep our effects on the current one.
		if colorFx and colorFx.Parent ~= camera then
			colorFx.Parent = camera
		end
		if blurFx and blurFx.Parent ~= camera then
			blurFx.Parent = camera
		end
	end
end

-- Other characters' bubbles (server attribute Underwater) ----------------------------------------

local function othersStep()
	local camera = Workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else nil
	local seen: { [Model]: boolean } = {}
	local function consider(model: Model)
		if model == character or model:GetAttribute("Underwater") ~= true then
			return
		end
		local found = model:FindFirstChild("Head")
		if found == nil or not found:IsA("BasePart") then
			return
		end
		local hd = found :: BasePart
		if eye and (hd.Position - eye).Magnitude > S.BubbleDistance then
			return
		end
		seen[model] = true
		local emitter = otherBubbles[model]
		local holder = if emitter then emitter.Parent else nil
		if emitter == nil or holder == nil or holder.Parent ~= hd then
			emitter = makeBubbles(hd)
			otherBubbles[model] = emitter
		end
		if emitter then
			emitter.Enabled = true
		end
	end
	for _, other in Players:GetPlayers() do
		local model = other.Character
		if model then
			consider(model)
		end
	end
	local bots = Workspace:FindFirstChild(BOTS_FOLDER)
	if bots then
		for _, bot in bots:GetChildren() do
			if bot:IsA("Model") then
				consider(bot)
			end
		end
	end
	for model, emitter in otherBubbles do
		if not seen[model] then
			emitter.Enabled = false
			if model.Parent == nil or emitter.Parent == nil then
				otherBubbles[model] = nil
				local holder = emitter.Parent
				if holder then
					holder:Destroy()
				end
			end
		end
	end
end

-- Lifecycle -------------------------------------------------------------------------------------

local function step(dt: number)
	local now = os.clock()
	controlStep(dt, now)
	local h = humanoid
	local r = root
	local alive = h ~= nil and h.Health > 0
	if r then
		lastVelY = r.AssemblyLinearVelocity.Y -- read by the splash check when the state turns Swimming
	end
	local emitter = bubbles
	if emitter then
		emitter.Enabled = alive and headUnder
	end
	local block = S.BlockFireUnderwater and alive and headUnder and InputController.mode() == "Foot"
	if block ~= fireBlocked then
		fireBlocked = block
		InputController.setFireBlocked(block)
	end
	othersClock += dt
	if othersClock >= OTHERS_EVERY then
		othersClock = 0
		othersStep()
	end
	view.alive = alive
	view.swimming = active
	view.headUnder = alive and headUnder
	view.rising = rising
	view.diving = diving
	SwimHud.update(dt, view)
end

-- True while the own character swims (for other controllers).
function SwimController.isSwimming(): boolean
	return active
end

-- True while the own head is under water.
function SwimController.isHeadUnderwater(): boolean
	return headUnder
end

-- The touch JUMP button (ControlsController): latch it so wading next to a tall quay can climb out.
function SwimController.noteJump()
	wadeJumpAt = os.clock()
end

-- True during the climb-out vault (SwingController doesn't grab a bar then).
function SwimController.isClimbing(): boolean
	return climbStart > 0
end

function SwimController.init()
	-- Nothing to wire before start(): the HUD needs PlayerGui and the character comes later.
end

function SwimController.start()
	SwimHud.build()
	OxygenProgress.watch() -- OXYGEN UPGRADED banner when a level-up crosses an air tier
	player.CharacterAdded:Connect(function(model: Model)
		task.spawn(bindCharacter, model)
	end)
	player.CharacterRemoving:Connect(function(model: Model)
		if model == character then
			unbindCharacter()
		end
	end)
	local current = player.Character
	if current then
		task.spawn(bindCharacter, current)
	end
	-- Losing focus or opening the Roblox menu must not leave UP / DOWN held.
	UserInputService.WindowFocusReleased:Connect(clearKeys)
	GuiService.MenuOpened:Connect(clearKeys)
	RunService.Heartbeat:Connect(step)
	-- After the camera scripts, so the check uses this frame's camera position.
	RunService:BindToRenderStep("BlacklineSwimFx", Enum.RenderPriority.Camera.Value + 2, fxStep)
end

return SwimController
