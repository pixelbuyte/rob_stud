--!strict
-- Pilots the local player's Recon Drone. When the server spawns a drone owned by this player
-- (tag BlacklineDrone, attribute OwnerId), the client switches to drone mode:
--   * InputController goes to "Drone", which clears every held input; the weapon model hides and
--     the body stands still (WeaponController), and jumping is switched off;
--   * the camera becomes Scriptable at the drone's CameraEye; a right-side touch drag, the mouse or
--     the right stick looks around;
--   * [GadgetsV2] WASD / the arrow keys fly horizontally, read straight from the keyboard
--     (UserInputService:IsKeyDown), as do the gamepad left stick (Thumbstick1) and the BLACKLINE
--     touch joystick; the default controls' move vector is only an extra source. Up: Space / E /
--     the touch UP button / R2. Down: Ctrl / C / Q (Q only when the drone isn't in Gadget2, where Q
--     recalls it) / the touch DOWN button / L2.
--     Root cause of "WASD does nothing on laptops": horizontal flight used only
--     PlayerModule ControlModule:GetMoveVector() plus the touch stick, and InputController never
--     reads WASD in drone mode. GetMoveVector is zero whenever the active ControlModule controller
--     isn't an enabled keyboard controller: on touch-screen laptops the touch controller is picked
--     (last input = touch) and then disabled (ControlsController / FlowController turn
--     GuiService.TouchControlsEnabled off for the BLACKLINE touch HUD), and the switch back to the
--     keyboard controller only happens on LastInputTypeChanged, which loses a key already held; the
--     ClickToMove movement setting and controls started without a keyboard do the same.
--     BikeController and RoofGnawerController already read the keys directly for the same reason.
--   * the predicted pose goes to the server on DroneControl at ~20 Hz; the server validates it and
--     writes Correct + CorrectSeq when it had to clamp, and the client snaps there. Prediction
--     uses the radius and map bounds the server publishes on the drone, and the same sweep rule,
--     so an honest pilot rarely gets corrected.
--   * it fights: mouse 1 / pad R1 / the touch FIRE button shoots its gun (held = automatic);
--     mouse 2 / F / pad L1 / the touch NADE button drops a grenade where it looks.
-- EXIT (button, G, pad B), an empty battery, the drone being shot down, or the pilot dying all
-- restore the on-foot camera and controls. Dying goes through the normal respawn.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Gadgets = require(Shared.Weapons.Gadgets)
local CameraController = require(script.Parent.CameraController)
local InputController = require(script.Parent.InputController)
local EffectsController = require(script.Parent.EffectsController)
local TeamUtil = require(Shared.Util.TeamUtil)
local Sfx = require(script.Parent.Parent.Util.Sfx)

local player = Players.LocalPlayer

local DroneController = {}

local RENDER_NAME = "BlacklineDronePilot"
-- Collision radius until the drone's "Radius" attribute arrives (GadgetSystem.DRONE_RADIUS). It must
-- not be larger than the server's: the server stops the drone that close to walls, and a bigger
-- client sphere would start inside them, where shapecasts don't see them.
local DEFAULT_RADIUS = 0.6
local SURFACE_GAP = 0.05 -- same as the server: a blocked move stops this far short of the surface
local SEND_INTERVAL = 1 / 20
local MAX_PITCH = math.rad(60)
local MIN_PITCH = math.rad(-80)

local drone: Model? = nil
local def = Gadgets.get("recon_drone")
local position = Vector3.zero
local velocity = Vector3.zero
local yaw = 0
local pitch = 0
local launchY = 0
local eyeOffset = Vector3.new(0, -0.3, -0.4)
local lookTouches: { [InputObject]: boolean } = {}
local pendingLook = Vector2.zero
local padLook = Vector2.zero
local padMove = Vector2.zero -- [GadgetsV2] gamepad left stick, read directly
local sendClock = 0
local connections: { RBXScriptConnection } = {}
local hidden: { BasePart } = {}
local controls: any = nil
local params: RaycastParams? = nil
local paramsClock = 0
local radius = DEFAULT_RADIUS
local boundsMin: Vector3? = nil
local boundsMax: Vector3? = nil

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

function DroneController.isPiloting(): boolean
	return drone ~= nil
end

-- Battery left, 0..1 (1 when not piloting).
function DroneController.battery(): number
	local model = drone
	if model == nil then
		return 1
	end
	local endsAt = model:GetAttribute("EndsAt")
	local duration = model:GetAttribute("Duration")
	if typeof(endsAt) == "number" and typeof(duration) == "number" and duration > 0 then
		return math.clamp((endsAt - serverNow()) / duration, 0, 1)
	end
	return 1
end

function DroneController.health(): number
	local model = drone
	local value = if model then model:GetAttribute("Health") else nil
	local maxHealth = if def and def.health then def.health else 40
	return if typeof(value) == "number" then math.clamp(value / maxHealth, 0, 1) else 1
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

-- [GadgetsV2] Keyboard and gamepad flight read directly (see the header for why GetMoveVector
-- alone fails on laptops). X = right, Z = back, like GetMoveVector.
local PAD_DEADZONE = 0.2

local function keyAxis(positive: { Enum.KeyCode }, negative: { Enum.KeyCode }): number
	local value = 0
	for _, key in positive do
		if UserInputService:IsKeyDown(key) then
			value += 1
			break
		end
	end
	for _, key in negative do
		if UserInputService:IsKeyDown(key) then
			value -= 1
			break
		end
	end
	return value
end

local function typing(): boolean
	return UserInputService:GetFocusedTextBox() ~= nil
end

local function keyboardMove(): Vector3
	if typing() then
		return Vector3.zero
	end
	return Vector3.new(
		keyAxis({ Enum.KeyCode.D, Enum.KeyCode.Right }, { Enum.KeyCode.A, Enum.KeyCode.Left }),
		0,
		keyAxis({ Enum.KeyCode.S, Enum.KeyCode.Down }, { Enum.KeyCode.W, Enum.KeyCode.Up })
	)
end

local function padMoveVector(): Vector3
	if padMove.Magnitude < PAD_DEADZONE then
		return Vector3.zero
	end
	return Vector3.new(padMove.X, 0, -padMove.Y)
end

-- E always climbs; Q descends unless Q is this drone's recall key (drone equipped in Gadget2).
-- Space / Ctrl / C, the touch buttons and the triggers come from InputController.droneVertical().
local function keyboardVertical(): number
	if typing() then
		return 0
	end
	local up = if UserInputService:IsKeyDown(Enum.KeyCode.E) then 1 else 0
	local down = 0
	if UserInputService:IsKeyDown(Enum.KeyCode.Q) and Gadgets.equippedId(player, "Gadget2") ~= "recon_drone" then
		down = 1
	end
	return up - down
end

local function humanoidOf(): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local function collisionParams(model: Model): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local list: { Instance } = { model, EffectsController.folder() }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(list, other.Character)
		end
	end
	local gadgets = workspace:FindFirstChild("BlacklineGadgets")
	if gadgets then
		table.insert(list, gadgets)
	end
	local bots = workspace:FindFirstChild("CrosswireBots")
	if bots then
		table.insert(list, bots)
	end
	-- [GadgetsV2] The server's drone sweep (MapSystem.geometryParams) also leaves these out.
	for _, name in { "CrosswireRuntime", "CrosswireDummies" } do
		local extra = workspace:FindFirstChild(name)
		if extra then
			table.insert(list, extra)
		end
	end
	params.FilterDescendantsInstances = list
	params.IgnoreWater = true
	params.RespectCanCollide = true
	return params
end

-- The server's sweep rule (GadgetSystem sweep): a spherecast skips parts the sphere already
-- touches at its start, so a centre ray backs it up; a surface seen only from the end point means
-- the drone starts inside a part, and then it doesn't move (the server destroys an embedded
-- drone). Returns the new position and the blocking hit, for sliding.
local function sweep(from: Vector3, path: Vector3, rayParams: RaycastParams): (Vector3, RaycastResult?)
	local length = path.Magnitude
	if length < 0.0005 then
		return from, nil
	end
	local unit = path.Unit
	local allowed = length
	local blocker: RaycastResult? = nil
	local sphere = workspace:Spherecast(from, radius, path, rayParams)
	if sphere then
		allowed = math.max(0, sphere.Distance - SURFACE_GAP)
		blocker = sphere
	end
	local ray = workspace:Raycast(from, unit * (allowed + radius + SURFACE_GAP), rayParams)
	if ray then
		allowed = math.min(allowed, math.max(0, ray.Distance - radius - SURFACE_GAP))
		blocker = ray
	end
	local to = from + unit * allowed
	if allowed > 0.001 and workspace:Raycast(to, from - to, rayParams) then
		return from, nil
	end
	return to, blocker
end

local exit: (reason: string) -> ()

-- Drone weapons. The server owns ammo, timing and hits (GadgetSystem DroneFire); the pilot draws
-- their own tracer straight away and everyone else gets it from the server.
local gunClock = 0
local grenadeClock = 0

function DroneController.ammo(): (number, number)
	local model = drone
	if model == nil then
		return 0, 0
	end
	local bullets = model:GetAttribute("Ammo")
	local grenades = model:GetAttribute("Grenades")
	return (if typeof(bullets) == "number" then bullets else 0), (if typeof(grenades) == "number" then grenades else 0)
end

local function aimRay(model: Model): (Vector3, Vector3)
	local camera = workspace.CurrentCamera
	local look = if camera then camera.CFrame.LookVector else model:GetPivot().LookVector
	return position, look
end

local function fireGun(model: Model)
	local bullets = DroneController.ammo()
	if bullets <= 0 then
		return
	end
	local origin, look = aimRay(model)
	Net.event("DroneFire"):FireServer("gun", look)
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	local list: { Instance } = { model, EffectsController.folder() }
	if player.Character then
		table.insert(list, player.Character)
	end
	rayParams.FilterDescendantsInstances = list
	local range = if def and def.gunRange then def.gunRange else 220
	local result = workspace:Raycast(origin, look * range, rayParams)
	local hitPos = if result then result.Position else origin + look * range
	local color = TeamUtil.color(model:GetAttribute("Team") :: string?)
	EffectsController.tracer(origin + look * 0.8 - Vector3.new(0, 0.25, 0), hitPos, color)
	if result then
		EffectsController.impact(hitPos, color)
	end
	Sfx.play("Fire", origin, 0.45)
end

local function fireGrenade()
	local model = drone
	if model == nil then
		return
	end
	local _, grenades = DroneController.ammo()
	local interval = if def and def.grenadeInterval then def.grenadeInterval else 1
	if grenades <= 0 or os.clock() - grenadeClock < interval then
		return
	end
	grenadeClock = os.clock()
	local _, look = aimRay(model)
	Net.event("DroneFire"):FireServer("grenade", look)
end

local function step(dt: number)
	local model = drone
	if model == nil then
		return
	end
	if model.Parent == nil or model:GetAttribute("Destroyed") then
		exit("destroyed")
		return
	end
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end

	-- Look: mouse (locked to the centre on desktop), right-side touch drags, right stick.
	local sens = math.rad(Config.Controls.DroneLookSensitivity)
	if not UserInputService.TouchEnabled or UserInputService.KeyboardEnabled then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		local mouse = UserInputService:GetMouseDelta()
		local mouseSens = math.rad(Config.Controls.DroneMouseSensitivity)
		yaw -= mouse.X * mouseSens
		pitch -= mouse.Y * mouseSens
	end
	yaw -= pendingLook.X * sens
	pitch -= pendingLook.Y * sens
	pendingLook = Vector2.zero
	if padLook.Magnitude > 0.15 then
		yaw -= padLook.X * math.rad(150) * dt
		pitch += padLook.Y * math.rad(110) * dt
	end
	pitch = math.clamp(pitch, MIN_PITCH, MAX_PITCH)

	-- Fly: stick / WASD relative to where the drone faces, plus climb.
	-- [GadgetsV2] Keyboard (WASD / arrows) and the gamepad left stick read directly, plus the
	-- BLACKLINE touch joystick (ControlsController switches the Roblox thumbstick off on phones).
	-- The default controls' move vector only fills in when none of those is in use, so a working
	-- keyboard controller never doubles the speed.
	local stick = InputController.stickVector()
	local move = keyboardMove() + padMoveVector() + Vector3.new(stick.X, 0, stick.Y)
	if move.Magnitude < 0.05 then
		move = moveVector()
	end
	local flat = CFrame.Angles(0, yaw, 0):VectorToWorldSpace(Vector3.new(move.X, 0, move.Z))
	if flat.Magnitude > 1 then
		flat = flat.Unit
	end
	local speed = if def and def.speed then def.speed else 18
	local climb = if def and def.climb then def.climb else 10
	local vertical = math.clamp(InputController.droneVertical() + keyboardVertical(), -1, 1)
	local target = flat * speed + Vector3.yAxis * vertical * climb
	velocity += (target - velocity) * (1 - math.exp(-dt * 7))
	-- Same order as the server: clamp the goal (ceiling, leash, map bounds), then sweep to it, so
	-- the clamps can never carry the drone through a wall.
	local goal = position + velocity * dt
	local ceiling = launchY + (if def and def.ceiling then def.ceiling else 40)
	if goal.Y > ceiling then
		goal = Vector3.new(goal.X, ceiling, goal.Z)
		velocity = Vector3.new(velocity.X, math.min(0, velocity.Y), velocity.Z)
	end
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		local leash = goal - root.Position
		local range = (if def and def.range then def.range else 160) - 1
		if leash.Magnitude > range then
			goal = root.Position + leash.Unit * range
		end
	end
	local lo, hi = boundsMin, boundsMax
	if lo and hi then
		goal = Vector3.new(
			math.max(lo.X, math.min(hi.X, goal.X)),
			math.max(lo.Y, math.min(hi.Y, goal.Y)),
			math.max(lo.Z, math.min(hi.Z, goal.Z))
		)
	end
	local path = goal - position
	if path.Magnitude > 0.0005 then
		paramsClock -= dt
		if params == nil or paramsClock <= 0 then
			params = collisionParams(model)
			paramsClock = 1
		end
		local moved, hit = sweep(position, path, params :: RaycastParams)
		position = moved
		if hit then
			velocity -= hit.Normal * math.min(0, velocity:Dot(hit.Normal)) -- slide along the surface
		end
	end

	local pose = CFrame.new(position) * CFrame.Angles(0, yaw, 0)
	model:PivotTo(pose)
	camera.CFrame = pose * CFrame.new(eyeOffset) * CFrame.Angles(pitch, 0, 0)
	camera.FieldOfView = Config.Controls.DroneFov

	gunClock -= dt
	if InputController.droneFiring() and gunClock <= 0 then
		gunClock = 1 / (if def and def.gunRate then def.gunRate else 7)
		fireGun(model)
	end

	sendClock += dt
	if sendClock >= SEND_INTERVAL then
		sendClock = 0
		Net.unreliable("DroneControl"):FireServer(position, yaw, pitch)
	end
end

local function setHidden(model: Model, on: boolean)
	if on then
		table.clear(hidden)
		for _, part in model:GetDescendants() do
			if part:IsA("BasePart") then
				part.LocalTransparencyModifier = 1
				table.insert(hidden, part)
			end
		end
	else
		for _, part in hidden do
			if part.Parent then
				part.LocalTransparencyModifier = 0
			end
		end
		table.clear(hidden)
	end
end

local function enter(model: Model)
	if drone ~= nil then
		return
	end
	local humanoid = humanoidOf()
	if not (humanoid and humanoid.Health > 0) then
		return
	end
	drone = model
	local pivot = model:GetPivot()
	position = pivot.Position
	launchY = position.Y
	velocity = Vector3.zero
	local look = pivot.LookVector
	yaw = math.atan2(-look.X, -look.Z)
	pitch = math.rad(-12)
	local eye = model:FindFirstChild("CameraEye", true)
	if eye and eye:IsA("Attachment") then
		eyeOffset = pivot:PointToObjectSpace(eye.WorldPosition)
	end
	table.clear(lookTouches)
	pendingLook = Vector2.zero
	padLook = Vector2.zero
	padMove = Vector2.zero
	sendClock = 0
	params = nil
	-- Attributes replicate with the instance, so these are already here.
	local publishedRadius = model:GetAttribute("Radius")
	radius = if typeof(publishedRadius) == "number" and publishedRadius > 0 then publishedRadius else DEFAULT_RADIUS
	local lo = model:GetAttribute("BoundsMin")
	local hi = model:GetAttribute("BoundsMax")
	boundsMin = if typeof(lo) == "Vector3" then lo else nil
	boundsMax = if typeof(hi) == "Vector3" then hi else nil

	InputController.setMode("Drone")
	CameraController.setSuspended(true)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	setHidden(model, true) -- the pilot looks out of the lens, not at the hull
	local camera = workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Scriptable
	end

	-- Listen on the sequence, not on Correct itself: a repeated correction to the same point
	-- doesn't change Correct (and isn't replicated), but CorrectSeq changes every time.
	table.insert(connections, model:GetAttributeChangedSignal("CorrectSeq"):Connect(function()
		local corrected = model:GetAttribute("Correct")
		if typeof(corrected) == "Vector3" then
			position = corrected
			velocity = Vector3.zero
		end
	end))
	table.insert(connections, model.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			exit("destroyed")
		end
	end))
	table.insert(connections, humanoid.Died:Connect(function()
		exit("died")
	end))
	RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Camera.Value + 3, step)
end

exit = function(reason: string)
	local model = drone
	if model == nil then
		return
	end
	drone = nil
	RunService:UnbindFromRenderStep(RENDER_NAME)
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
	table.clear(lookTouches)
	setHidden(model, false)
	if reason == "exit" and model.Parent then
		-- Ask the server to call the drone back (GadgetUse while it flies recalls it).
		local camera = workspace.CurrentCamera
		Net.event("GadgetUse"):FireServer("recon_drone", if camera then camera.CFrame.LookVector else Vector3.new(0, 0, -1))
	end
	local camera = workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Custom
		camera.FieldOfView = Config.Blaster.DefaultFov
	end
	CameraController.setSuspended(false)
	local humanoid = humanoidOf()
	if humanoid then
		humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
	end
	InputController.setMode("Foot")
	-- The flight locked the mouse every frame. Back in the match the first-person camera locks it
	-- again; anywhere else (the session ended mid-flight) the cursor must come back.
	if CameraController.getMode() ~= "Match" then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end
end

function DroneController.exit()
	exit("exit")
end

-- Deployed (FlowState InMatch; a Studio test that never set a FlowState counts too).
local function inMatch(): boolean
	local flow = player:GetAttribute("FlowState")
	return flow == "InMatch" or (flow == nil and RunService:IsStudio())
end

local function consider(instance: Instance)
	if not (instance:IsA("Model") and instance.Parent ~= nil) then
		return
	end
	if instance:GetAttribute("OwnerId") == player.UserId and not instance:GetAttribute("Destroyed") and inMatch() then
		enter(instance)
	end
end

function DroneController.start()
	CollectionService:GetInstanceAddedSignal("BlacklineDrone"):Connect(function(instance)
		-- Attributes replicate with the instance; give the model a frame to finish arriving.
		task.defer(consider, instance)
	end)
	for _, instance in CollectionService:GetTagged("BlacklineDrone") do
		consider(instance)
	end
	InputController.DroneExitRequested:Connect(function()
		exit("exit")
	end)
	InputController.DroneGrenadeRequested:Connect(fireGrenade)

	-- Touch look: drags that start on the right of the screen and aren't on a button.
	UserInputService.TouchStarted:Connect(function(input, processed)
		local camera = workspace.CurrentCamera
		if drone and not processed and camera and input.Position.X > camera.ViewportSize.X * 0.38 then
			lookTouches[input] = true
		end
	end)
	UserInputService.TouchMoved:Connect(function(input)
		if drone and lookTouches[input] then
			pendingLook += Vector2.new(input.Delta.X, input.Delta.Y)
		end
	end)
	UserInputService.TouchEnded:Connect(function(input)
		lookTouches[input] = nil
	end)
	UserInputService.InputChanged:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.Thumbstick2 then
			padLook = Vector2.new(input.Position.X, input.Position.Y)
		elseif input.KeyCode == Enum.KeyCode.Thumbstick1 then -- [GadgetsV2] left stick flies directly
			padMove = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
	-- Losing the character any other way (reset, map change) also ends the flight.
	player.CharacterRemoving:Connect(function()
		exit("died")
	end)
	-- Leaving the match mid-flight (session end, results) ends it too; the server removes the
	-- drone as well (GadgetSystem), this just doesn't wait for that to replicate.
	player:GetAttributeChangedSignal("FlowState"):Connect(function()
		if drone ~= nil and not inMatch() then
			exit("left")
		end
	end)
end

return DroneController
