--!strict
-- [Creator] Client side of creator-mode movement and the creator entry points
-- (docs/blackline/CREATOR_MODE.md 4.2, owner decisions D15, D19, D20).
--
--   Launcher / console  while CreatorClient.isAuthorized(): CreatorScreen.mountLauncher() and the
--                       console key (CreatorConfig.Keys.Console, Backquote) -> CreatorScreen.toggle().
--                       CreatorClient.ConsoleRequested(open?) opens / closes / toggles it too.
--   Ability bar         while CreatorClient.isEnabled(): CreatorHud.mount(); unmount when it goes off.
--   Fly (D15)           while isOn("Fly"), alive, on foot, not frozen, downed, held, riding or seated: an
--                       Attachment + LinearVelocity (Vector) + AlignOrientation (OneAttachment) on the
--                       HumanoidRootPart. Horizontal = MoveDirection on the camera's flat basis x
--                       Fly.HorizontalSpeed (x the SPEED multiplier while SuperSpeed is on); vertical =
--                       (ascend - descend) x Fly.VerticalSpeed; blended by 1 - exp(-dt x Responsiveness).
--                       The body faces the camera yaw (AutoRotate off while flying). The humanoid keeps
--                       its default states (no Physics state, no PlatformStand).
--                       Ascend / Descend: Keys.Ascend / Keys.Descend through ContextActionService at
--                       High + Fly.ActionPriorityOffset (sunk only while flying, so Space still jumps
--                       otherwise), and the HUD ASCEND / DESCEND hold buttons (CreatorClient.press).
--   Dodge               Keys.Dodge or the HUD DODGE button: a dash along MoveDirection, or straight back
--                       from the camera when standing still (D15), covering Dodge.DistanceStuds in
--                       Dodge.DashSeconds, a small FOV kick, and CreatorAction "Dodge" (the server grants
--                       the i-frames). Refused while the local cooldown hint runs.
--   Domain/Burst        one-shot CreatorActions (DomainCast, Burst) from Keys.Domain / Keys.Burst or the HUD.
--   Slash               hold Keys.Slash (or the HUD SLASH button) to aim: after Slash.PreviewAfterSeconds
--                       CreatorFx.preview draws the blade sheet; release (or Slash.MaxHoldSeconds) swings.
--                       The swing clip (Slash.SwingClip, PowerAnimPlayer.playClip) starts at once; at its
--                       Impact cue the blade leaves: CreatorFx.predictSlash draws it and CreatorAction
--                       "Slash" sends the eye position, LookVector and the blade roll. Keys.SlashAngle (or
--                       the HUD angle button) cycles Slash.Angles (level, diagonal, vertical, diagonal) and
--                       flashes the preview at the new angle. TRUE_SLASH.md 5.
-- Everything per character (constraints, dash mover, held inputs) is torn down on CharacterRemoving;
-- everything else (key bindings, the per-frame step, the HUD) when CreatorMode goes off.
-- The server re-checks every action; nothing here is trusted.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local Client = script.Parent.Parent
local CreatorClient = require(Client.UI.CreatorClient)
local CameraController = require(script.Parent.CameraController)
local InputController = require(script.Parent.InputController)
local CreatorFx = require(script.Parent.CreatorFx)
local PowerAnimPlayer = require(script.Parent.PowerAnimPlayer)
local ConvexSlice = require(Shared.Util.ConvexSlice)

local player = Players.LocalPlayer

local FLY = CreatorConfig.Fly
local DODGE = CreatorConfig.Dodge
local SLASH = CreatorConfig.Slash
local KEYS = CreatorConfig.Keys
local PRIORITY = Enum.ContextActionPriority.High.Value + FLY.ActionPriorityOffset

-- Presentation only (CREATOR_MODE.md section 0 allows local look-and-feel constants).
local DODGE_FOV_KICK = 7 -- degrees added at the peak of the dash
local DODGE_FOV_SECONDS = 0.32 -- the kick rises and falls over this long
local DODGE_END_KEEP = 0.25 -- share of the dash speed kept when the dash ends (no long slide)
local ORIGIN_SHARE = 0.75 -- Slash: send the camera position while it is this close (x tolerance) to the head
local SWING_FALLBACK_WINDUP = 0.1 -- seconds from the release to the blade when the swing clip is missing
local SWING_MAX_WINDUP = 0.35
local ANGLE_FLASH_SECONDS = 0.6 -- the preview shows the new blade angle this long after a change

local ACTION_CONSOLE = "CreatorConsole"
-- Ability key bindings: CAS action name -> ability id.
local ABILITY_ACTIONS: { [string]: string } = {
	CreatorAscend = "Ascend",
	CreatorDescend = "Descend",
	CreatorDodge = "Dodge",
	CreatorDomain = "Domain",
	CreatorSlash = "Slash",
	CreatorSlashAngle = "SlashAngle",
	CreatorBurst = "Burst",
}
local ABILITY_KEYS: { [string]: { any } } = {
	Ascend = KEYS.Ascend,
	Descend = KEYS.Descend,
	Dodge = KEYS.Dodge,
	Domain = KEYS.Domain,
	Slash = KEYS.Slash,
	SlashAngle = KEYS.SlashAngle,
	Burst = KEYS.Burst,
}

type FlyRig = {
	root: BasePart,
	humanoid: Humanoid,
	attachment: Attachment,
	mover: LinearVelocity,
	align: AlignOrientation,
	autoRotate: boolean,
}

type DashState = {
	root: BasePart,
	velocity: Vector3, -- horizontal dash velocity (studs/s)
	endsAt: number, -- os.clock()
	attachment: Attachment?, -- on-foot dash mover (nil while flying: the fly rig carries the dash)
	mover: LinearVelocity?,
}

local CreatorController = {}

local fly: FlyRig? = nil
local flyVelocity = Vector3.zero
local dash: DashState? = nil
local removeDodgeKick: (() -> ())? = nil
-- Held vertical inputs, per source, so a key release never cancels a held HUD button (and back).
type Held = { key: boolean, button: boolean }
local held: { [string]: Held } = {
	Ascend = { key = false, button = false },
	Descend = { key = false, button = false },
}

-- Building Slash aim (hold to aim, release to swing).
local aimStarted: number? = nil
local swingPending = false
local angleFlashUntil = 0

local launcherMounted = false
local consoleBound = false
local active = false -- CreatorMode on: HUD mounted, ability keys bound, per-frame step running
local stepConnection: RBXScriptConnection? = nil

-- Lazily loaded UI modules (Screens/ and UI/ are never in the controller ORDER). A module that is not
-- there yet is looked up again next time; one that fails to load is reported once and skipped.
local modules: { [string]: any } = {}

local function lazyModule(folderName: string, name: string): any
	local cached = modules[name]
	if cached ~= nil then
		return if cached == false then nil else cached
	end
	local folder = Client:FindFirstChild(folderName)
	local module = if folder then folder:FindFirstChild(name) else nil
	if module == nil or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok and typeof(result) == "table" then
		modules[name] = result
		return result
	end
	modules[name] = false
	warn("[Creator] could not load " .. name .. ": " .. tostring(result))
	return nil
end

-- Calls module[fnName](...) when it exists, shielded so a UI error never breaks movement.
local function callUi(folderName: string, name: string, fnName: string, ...: any)
	local module = lazyModule(folderName, name)
	local fn = if module then module[fnName] else nil
	if typeof(fn) == "function" then
		local ok, err = pcall(fn, ...)
		if not ok then
			warn("[Creator] " .. name .. "." .. fnName .. " failed: " .. tostring(err))
		end
	end
end

local function screenIsOpen(): boolean
	local module = lazyModule("Screens", "CreatorScreen")
	if module and typeof(module.isOpen) == "function" then
		local ok, open = pcall(module.isOpen)
		return ok and open == true
	end
	return false
end

-- Body ------------------------------------------------------------------------------------------

local function body(): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if character == nil then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return character, humanoid, root
	end
	return nil, nil, nil
end

local function isFrozen(character: Model): boolean
	local untilAt = character:GetAttribute("FrozenUntil")
	return typeof(untilAt) == "number" and untilAt > workspace:GetServerTimeNow()
end

local function flagged(character: Model, name: string): boolean
	local value = character:GetAttribute(name)
	return value ~= nil and value ~= false
end

-- Something else holds the body: frozen, downed, Bellvine's cage, the Roof Gnawer saddle, a seat, or
-- the drone / bike input mode.
local function bodyBusy(character: Model, humanoid: Humanoid): boolean
	return isFrozen(character)
		or flagged(character, "Downed")
		or flagged(character, "BellvineHeld")
		or flagged(character, "DragonRider")
		or humanoid.SeatPart ~= nil
		or InputController.mode() ~= "Foot"
end

local function flatCameraLook(fallback: BasePart?): Vector3
	local camera = workspace.CurrentCamera
	local look = if camera then camera.CFrame.LookVector else Vector3.zero
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 1e-3 and fallback then
		local facing = fallback.CFrame.LookVector
		flat = Vector3.new(facing.X, 0, facing.Z)
	end
	if flat.Magnitude < 1e-3 then
		return Vector3.new(0, 0, -1)
	end
	return flat.Unit
end

local function speedMul(): number
	if CreatorClient.isOn("SuperSpeed") then
		local value = CreatorClient.speedMul()
		if value == value then
			return math.clamp(value, CreatorConfig.Speed.Min, CreatorConfig.Speed.Max)
		end
	end
	return 1
end

local function releaseHeld()
	for _, sources in held do
		sources.key = false
		sources.button = false
	end
end

local function verticalInput(): number
	local up = if held.Ascend.key or held.Ascend.button then 1 else 0
	local down = if held.Descend.key or held.Descend.button then 1 else 0
	return up - down
end

-- Fly -------------------------------------------------------------------------------------------

local function stopFly()
	local rig = fly
	if rig == nil then
		return
	end
	fly = nil
	rig.align:Destroy()
	rig.mover:Destroy()
	rig.attachment:Destroy()
	if rig.humanoid.Parent then
		rig.humanoid.AutoRotate = rig.autoRotate
	end
	flyVelocity = Vector3.zero
	releaseHeld()
	CreatorClient.setFlying(false)
end

local function yawOf(flatLook: Vector3): CFrame
	return CFrame.Angles(0, math.atan2(-flatLook.X, -flatLook.Z), 0)
end

local function startFly(humanoid: Humanoid, root: BasePart)
	stopFly()
	local attachment = Instance.new("Attachment")
	attachment.Name = "CreatorFlyAttachment"
	attachment.Parent = root

	local mover = Instance.new("LinearVelocity")
	mover.Name = "CreatorFlyVelocity"
	mover.Attachment0 = attachment
	mover.RelativeTo = Enum.ActuatorRelativeTo.World
	mover.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	mover.MaxForce = FLY.MaxForce
	flyVelocity = root.AssemblyLinearVelocity
	mover.VectorVelocity = flyVelocity
	mover.Parent = root

	local align = Instance.new("AlignOrientation")
	align.Name = "CreatorFlyAlign"
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.Responsiveness = FLY.AlignResponsiveness
	align.MaxTorque = FLY.MaxForce
	align.RigidityEnabled = false
	align.CFrame = yawOf(flatCameraLook(root))
	align.Parent = root

	fly = {
		root = root,
		humanoid = humanoid,
		attachment = attachment,
		mover = mover,
		align = align,
		autoRotate = humanoid.AutoRotate,
	}
	humanoid.AutoRotate = false
	CreatorClient.setFlying(true)
end

local function flyStep(rig: FlyRig, dt: number)
	local forward = flatCameraLook(rig.root)
	local right = Vector3.new(-forward.Z, 0, forward.X)
	local move = rig.humanoid.MoveDirection
	local horizontal = forward * move:Dot(forward) + right * move:Dot(right)
	if horizontal.Magnitude > 1 then
		horizontal = horizontal.Unit
	end
	local vertical = verticalInput() * FLY.VerticalSpeed
	if vertical < 0 and rig.humanoid.FloorMaterial ~= Enum.Material.Air then
		vertical = 0 -- standing on something: don't grind into the floor
	end
	local target = horizontal * (FLY.HorizontalSpeed * speedMul()) + Vector3.new(0, vertical, 0)
	local current = dash
	if current and current.root == rig.root then
		-- Dodging in the air: the dash carries the horizontal move at once (no blend on X / Z).
		target = Vector3.new(current.velocity.X, vertical, current.velocity.Z)
		flyVelocity = Vector3.new(target.X, flyVelocity.Y, target.Z)
	end
	local alpha = 1 - math.exp(-dt * FLY.Responsiveness)
	flyVelocity = flyVelocity:Lerp(target, alpha)
	rig.mover.VectorVelocity = flyVelocity
	rig.align.CFrame = yawOf(forward)
end

-- Dodge -----------------------------------------------------------------------------------------

local function endDash()
	local current = dash
	if current == nil then
		return
	end
	dash = nil
	if current.mover then
		current.mover:Destroy()
	end
	if current.attachment then
		current.attachment:Destroy()
	end
	local root = current.root
	if root.Parent and fly == nil then
		-- Keep a little of the dash, not a long slide.
		local v = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = Vector3.new(v.X * DODGE_END_KEEP, v.Y, v.Z * DODGE_END_KEEP)
	end
end

local function dodgeKick()
	if player:GetAttribute("Setting_reduceMotion") == true then
		return
	end
	local add = (CameraController :: any).addCinematicSource
	if typeof(add) ~= "function" then
		return -- CameraController without the multiplexed cinematic layer: no kick
	end
	if removeDodgeKick then
		removeDodgeKick()
		removeDodgeKick = nil
	end
	local startedAt = os.clock()
	local function source(_dt: number, _camera: Camera): (CFrame?, number)
		local t = (os.clock() - startedAt) / DODGE_FOV_SECONDS
		if t >= 1 or t < 0 then
			return nil, 0
		end
		return nil, DODGE_FOV_KICK * math.sin(math.pi * t)
	end
	local ok, remover = pcall(add, "CreatorDodge", source)
	if ok and typeof(remover) == "function" then
		local thisRemover = remover :: () -> ()
		removeDodgeKick = thisRemover
		task.delay(DODGE_FOV_SECONDS + 0.05, function()
			if removeDodgeKick == thisRemover then
				removeDodgeKick = nil
				pcall(thisRemover)
			end
		end)
	end
end

local function startDash(root: BasePart, direction: Vector3)
	endDash()
	local speed = DODGE.DistanceStuds / math.max(DODGE.DashSeconds, 0.01)
	local velocity = direction * speed
	local state: DashState = {
		root = root,
		velocity = velocity,
		endsAt = os.clock() + DODGE.DashSeconds,
		attachment = nil,
		mover = nil,
	}
	if fly == nil then
		-- On foot the humanoid fights a velocity write within a frame, so a planar LinearVelocity
		-- carries the dash (gravity stays free on Y).
		local attachment = Instance.new("Attachment")
		attachment.Name = "CreatorDodgeAttachment"
		attachment.Parent = root
		local mover = Instance.new("LinearVelocity")
		mover.Name = "CreatorDodgeVelocity"
		mover.Attachment0 = attachment
		mover.RelativeTo = Enum.ActuatorRelativeTo.World
		mover.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
		mover.PrimaryTangentAxis = Vector3.xAxis
		mover.SecondaryTangentAxis = Vector3.zAxis
		mover.PlaneVelocity = Vector2.new(velocity.X, velocity.Z)
		mover.MaxForce = FLY.MaxForce
		mover.Parent = root
		state.attachment = attachment
		state.mover = mover
		local v = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = Vector3.new(velocity.X, v.Y, velocity.Z)
	end
	dash = state
	dodgeKick()
end

local function tryDodge()
	if not CreatorClient.isOn("Dodge") or CreatorClient.cooldownLeft("Dodge") > 0 or dash ~= nil then
		return
	end
	local character, humanoid, root = body()
	if character == nil or humanoid == nil or root == nil or bodyBusy(character, humanoid) then
		return
	end
	local move = humanoid.MoveDirection
	local direction = Vector3.new(move.X, 0, move.Z)
	if direction.Magnitude < 0.1 then
		direction = -flatCameraLook(root) -- standing still: hop straight back (D15)
	end
	direction = direction.Unit
	CreatorClient.action("Dodge", direction)
	startDash(root, direction)
end

-- One-shot abilities ----------------------------------------------------------------------------

local function canAct(): boolean
	local character, humanoid = body()
	return character ~= nil and humanoid ~= nil and not isFrozen(character)
end

local function castDomain()
	if CreatorClient.isOn("Domain") and CreatorClient.cooldownLeft("DomainCast") <= 0 and canAct() then
		CreatorClient.action("DomainCast")
	end
end

local function castBurst()
	if CreatorClient.isOn("OverloadBurst") and CreatorClient.cooldownLeft("Burst") <= 0 and canAct() then
		CreatorClient.action("Burst")
	end
end

local function slashAllowed(): boolean
	return CreatorClient.isOn("BuildingSlash") and CreatorClient.cooldownLeft("Slash") <= 0 and canAct()
end

local function slashOrigin(camera: Camera): Vector3
	local origin = camera.CFrame.Position
	-- Outside the first-person match camera (HQ third person) the camera sits far behind the head:
	-- send the head then, so the server's origin tolerance still passes.
	local character = player.Character
	local head = if character then character:FindFirstChild("Head") else nil
	if head and head:IsA("BasePart") then
		local tolerance = CreatorConfig.Remote.OriginToleranceStuds * ORIGIN_SHARE
		if (origin - head.Position).Magnitude > tolerance then
			origin = head.Position
		end
	end
	return origin
end

local function showSlashPreview()
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local look = camera.CFrame.LookVector
	local _, roll = CreatorClient.slashAngle()
	CreatorFx.preview(slashOrigin(camera), look, ConvexSlice.blade(look, roll), SLASH.RangeStuds)
end

-- The swing: the body clip starts now (predicted); the blade leaves at the clip's Impact cue.
local function swingSlash()
	if swingPending or not slashAllowed() then
		return
	end
	local windup = math.clamp(PowerAnimPlayer.clipImpact(SLASH.SwingClip) or SWING_FALLBACK_WINDUP, 0, SWING_MAX_WINDUP)
	local character = player.Character
	if character then
		PowerAnimPlayer.playClip(character, SLASH.SwingClip, windup, true)
	end
	swingPending = true
	task.delay(windup, function()
		swingPending = false
		local camera = workspace.CurrentCamera
		if camera == nil or not slashAllowed() then
			return
		end
		local origin = slashOrigin(camera)
		local look = camera.CFrame.LookVector
		local _, roll = CreatorClient.slashAngle()
		if CreatorClient.action("Slash", origin, look, roll) then
			CreatorFx.predictSlash(origin, look, ConvexSlice.blade(look, roll))
		end
	end)
end

local function beginSlashAim()
	if slashAllowed() then
		aimStarted = os.clock()
	end
end

local function releaseSlashAim()
	local started = aimStarted
	aimStarted = nil
	CreatorFx.hidePreview()
	if started then
		swingSlash()
	end
end

local function cancelSlashAim()
	aimStarted = nil
	angleFlashUntil = 0
	CreatorFx.hidePreview()
end

local function cycleSlashAngle()
	if CreatorClient.isOn("BuildingSlash") then
		CreatorClient.cycleSlashAngle()
		angleFlashUntil = os.clock() + ANGLE_FLASH_SECONDS
	end
end

-- Per frame while active: the aim preview, the hold limit, the angle flash.
local function updateSlashAim()
	local now = os.clock()
	local started = aimStarted
	if started and not CreatorClient.isOn("BuildingSlash") then
		cancelSlashAim()
		return
	end
	if started and now - started >= SLASH.MaxHoldSeconds then
		releaseSlashAim()
		return
	end
	if (started and now - started >= SLASH.PreviewAfterSeconds) or now < angleFlashUntil then
		showSlashPreview()
	end
end

-- Is an ability key worth sinking right now (its toggle on / flying)?
local function abilityLive(id: string): boolean
	if id == "Ascend" or id == "Descend" then
		return fly ~= nil
	elseif id == "Dodge" then
		return CreatorClient.isOn("Dodge")
	elseif id == "Domain" then
		return CreatorClient.isOn("Domain")
	elseif id == "Slash" or id == "SlashAngle" then
		return CreatorClient.isOn("BuildingSlash")
	elseif id == "Burst" then
		return CreatorClient.isOn("OverloadBurst")
	end
	return false
end

-- Keys -> CreatorClient.press, like the HUD buttons. Begin / Change are sunk only while the ability is
-- live; End / Cancel always pass on (a default binding that saw the Begin also sees the release).
local function onAbilityKey(actionName: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	local id = ABILITY_ACTIONS[actionName]
	if id == nil then
		return Enum.ContextActionResult.Pass
	end
	local pressed = state == Enum.UserInputState.Begin or state == Enum.UserInputState.Change
	if not pressed then
		CreatorClient.press(id :: any, false, input)
		return Enum.ContextActionResult.Pass
	end
	if not abilityLive(id) then
		return Enum.ContextActionResult.Pass
	end
	CreatorClient.press(id :: any, true, input)
	return Enum.ContextActionResult.Sink
end

local function bindAbilityKeys()
	for actionName, id in ABILITY_ACTIONS do
		local keys = ABILITY_KEYS[id]
		if keys and #keys > 0 then
			ContextActionService:BindActionAtPriority(actionName, onAbilityKey, false, PRIORITY, table.unpack(keys))
		end
	end
end

local function unbindAbilityKeys()
	for actionName in ABILITY_ACTIONS do
		ContextActionService:UnbindAction(actionName)
	end
end

local function onConsoleKey(_actionName: string, state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	if not CreatorClient.isAuthorized() then
		return Enum.ContextActionResult.Pass
	end
	callUi("Screens", "CreatorScreen", "toggle")
	return Enum.ContextActionResult.Sink
end

-- Ability handlers ------------------------------------------------------------------------------

-- A key (keyboard / gamepad button) or a HUD button (touch, mouse click, or no input object). Touch
-- and mouse inputs carry the empty KeyCode (value 0; compared by value, the item's name differs
-- between API versions).
local function isKeyInput(input: InputObject?): boolean
	return input ~= nil and input.KeyCode.Value ~= 0
end

local function holdHandler(id: string): (boolean, InputObject?) -> ()
	return function(pressed: boolean, input: InputObject?)
		local sources = held[id]
		if sources == nil then
			return
		end
		local wanted = pressed and fly ~= nil
		if isKeyInput(input) then
			sources.key = wanted
		else
			sources.button = wanted
		end
	end
end

-- Registered once for the session (this controller owns these ids for good, so the returned
-- unregister functions are not needed).
local function registerAbilities()
	local function register(id: string, handler: (boolean, InputObject?) -> ())
		CreatorClient.registerAbility(id :: any, handler)
	end
	register("Ascend", holdHandler("Ascend"))
	register("Descend", holdHandler("Descend"))
	register("Dodge", function(pressed: boolean, _input: InputObject?)
		if pressed then
			tryDodge()
		end
	end)
	register("Domain", function(pressed: boolean, _input: InputObject?)
		if pressed then
			castDomain()
		end
	end)
	register("Slash", function(pressed: boolean, _input: InputObject?)
		if pressed then
			beginSlashAim()
		else
			releaseSlashAim()
		end
	end)
	register("SlashAngle", function(pressed: boolean, _input: InputObject?)
		if pressed then
			cycleSlashAngle()
		end
	end)
	register("Burst", function(pressed: boolean, _input: InputObject?)
		if pressed then
			castBurst()
		end
	end)
end

-- Per frame -------------------------------------------------------------------------------------

local function step(dt: number)
	updateSlashAim()
	local current = dash
	if current and (os.clock() >= current.endsAt or current.root.Parent == nil) then
		endDash()
	end
	local character, humanoid, root = body()
	local want = character ~= nil
		and humanoid ~= nil
		and root ~= nil
		and CreatorClient.isOn("Fly")
		and not bodyBusy(character, humanoid)
	local rig = fly
	if want and humanoid and root then
		if rig == nil or rig.root ~= root or rig.mover.Parent == nil or rig.align.Parent == nil then
			startFly(humanoid, root)
			rig = fly
		end
		if rig then
			flyStep(rig, dt)
		end
	elseif rig then
		stopFly()
	end
end

-- Lifecycle -------------------------------------------------------------------------------------

local function clearCharacterState()
	cancelSlashAim()
	endDash()
	stopFly()
	releaseHeld()
	if removeDodgeKick then
		local remover = removeDodgeKick
		removeDodgeKick = nil
		pcall(remover)
	end
end

local function activate()
	if active then
		return
	end
	active = true
	bindAbilityKeys()
	stepConnection = RunService.Heartbeat:Connect(step)
	callUi("UI", "CreatorHud", "mount")
end

local function deactivate()
	if not active then
		return
	end
	active = false
	unbindAbilityKeys()
	local connection = stepConnection
	stepConnection = nil
	if connection then
		connection:Disconnect()
	end
	clearCharacterState()
	callUi("UI", "CreatorHud", "unmount")
end

local function refresh()
	local authorized = CreatorClient.isAuthorized()
	if authorized and not launcherMounted then
		launcherMounted = true
		callUi("Screens", "CreatorScreen", "mountLauncher")
	elseif not authorized and launcherMounted then
		launcherMounted = false
		callUi("Screens", "CreatorScreen", "close")
		callUi("Screens", "CreatorScreen", "unmountLauncher")
	end
	if authorized and not consoleBound then
		consoleBound = true
		ContextActionService:BindActionAtPriority(ACTION_CONSOLE, onConsoleKey, false, PRIORITY, table.unpack(KEYS.Console))
	elseif not authorized and consoleBound then
		consoleBound = false
		ContextActionService:UnbindAction(ACTION_CONSOLE)
	end
	if authorized and CreatorClient.isEnabled() then
		activate()
	else
		deactivate()
	end
end

local function onConsoleRequested(open: boolean?)
	if not CreatorClient.isAuthorized() then
		return
	end
	if open == nil then
		callUi("Screens", "CreatorScreen", "toggle")
	elseif open == true then
		if not screenIsOpen() then
			callUi("Screens", "CreatorScreen", "open")
		end
	else
		callUi("Screens", "CreatorScreen", "close")
	end
end

function CreatorController.isFlying(): boolean
	return fly ~= nil
end

function CreatorController.init()
	CreatorClient.ensure()
end

function CreatorController.start()
	registerAbilities()
	CreatorClient.Changed:Connect(function(key: string, _value: any)
		if key == "CreatorMode" or key == "Authorized" then
			refresh()
		elseif key == "Fly" and not CreatorClient.isOn("Fly") then
			stopFly() -- at once, not on the next frame
		end
	end)
	CreatorClient.ConsoleRequested:Connect(onConsoleRequested)
	player.CharacterRemoving:Connect(function(_character: Model)
		clearCharacterState()
	end)
	refresh()
end

return CreatorController
