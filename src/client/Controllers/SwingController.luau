--!strict
-- Swing bars: jump into a horizontal pipe or rail tagged Config.Swing.Tag ("SwingBar") to grab it and
-- swing under it like a gymnast's bar; jump again to let go and fly off with the swing's speed.
-- A grab needs a jump in the last 1.5 s (or the jump held, or a launch off another bar): walking off
-- a ledge under a pipe doesn't catch it. Not while downed, held (Claw Cage, dragon) or vaulting out
-- of water.
--
-- A bar is any BasePart with the tag. Its long axis is the bar (a Cylinder part: always X), and it
-- should be roughly horizontal. Maps add bars by tagging an invisible cylinder along a pipe
-- (/cwswingbar drops a test bar in Studio).
--
-- While swinging (own character only, on foot, alive, not downed):
--   * The body hangs Radius studs under the bar and swings in the plane across it: a pendulum
--     (Gravity), slowly losing speed (Damping). Holding move along the swing pumps it higher
--     (PumpAccel); it never goes past MaxAngle (no full loops). Holding move along the bar shimmies.
--   * The root is placed on the arc every physics step (Humanoid.PlatformStand on, so the Humanoid
--     doesn't fight it) and given the swing's velocity, so other clients see a smooth swing and a
--     release carries the speed. The body keeps facing the camera's heading (first person stays
--     natural); R15 arms are raised to the bar locally.
--   * Letting go: Space / pad A / the touch JUMP button. Also on death, being downed, leaving Foot
--     mode (drone, bike, dragon), the bar going away, hitting a wall mid-swing, or MaxHangSeconds.
-- No server part: the client owns its character's physics, as for every other movement.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local InputController = require(script.Parent.InputController)
local SwimController = require(script.Parent.SwimController)

local W = Config.Swing
local player = Players.LocalPlayer

local SwingController = {}

local UP = Vector3.yAxis
local GRAB_GUARD = 0.3 -- seconds after a grab in which a jump press doesn't let go (the press that got you there)
local GRAB_AFTER_JUMP = 1.5 -- seconds after a jump press (or a launch off a bar) in which a bar can be grabbed
local MOVED_AWAY = 6 -- studs: the body moved this far from where the swing put it (teleport, grab): let go
local SETTLE_RATE = 8 -- 1/s, how fast the hang radius eases from the grab distance to Config.Swing.Radius
local BOTS_FOLDER = "CrosswireBots"
local AIRBORNE: { [Enum.HumanoidStateType]: boolean } = {
	[Enum.HumanoidStateType.Freefall] = true,
	[Enum.HumanoidStateType.Jumping] = true,
}

type Bar = { part: BasePart, centre: Vector3, axis: Vector3, half: number }

local bars: { [BasePart]: boolean } = {}

-- Own character
local character: Model? = nil
local humanoid: Humanoid? = nil
local root: BasePart? = nil
local charConnections: { RBXScriptConnection } = {}

-- Swing state
local swinging = false
local bar: BasePart? = nil
local across = Vector3.xAxis -- horizontal, perpendicular to the bar: the swing's forward
local along = 0 -- position along the bar's axis from its centre
local theta = 0 -- radians from hanging straight down, positive toward `across`
local omega = 0 -- radians/s
local radius = 0
local grabbedAt = 0
local lastVelocity = Vector3.zero
local regrabBar: BasePart? = nil
local regrabUntil = 0
local shoulders: { Motor6D } = {}
local lastPlaced = Vector3.zero -- where the swing last put the root
local lastJumpAt = -math.huge
local lastReleaseAt = -math.huge -- last launch off a bar (chaining onto the next one)
local cachedParams: RaycastParams? = nil
local paramsRefreshAt = 0

local function barOf(part: BasePart): Bar?
	local size = part.Size
	local cf = part.CFrame
	local axis: Vector3
	local half: number
	if part:IsA("Part") and part.Shape == Enum.PartType.Cylinder then
		axis, half = cf.RightVector, size.X / 2
	elseif size.X >= size.Y and size.X >= size.Z then
		axis, half = cf.RightVector, size.X / 2
	elseif size.Z >= size.Y then
		axis, half = cf.LookVector, size.Z / 2
	else
		axis, half = cf.UpVector, size.Y / 2
	end
	if math.abs(axis.Y) > 0.5 or half < 1 then
		return nil -- not a horizontal bar
	end
	return { part = part, centre = cf.Position, axis = axis, half = half }
end

local function obstacleParams(): RaycastParams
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
	for part in bars do
		table.insert(list, part)
	end
	params.FilterDescendantsInstances = list
	params.IgnoreWater = true
	params.RespectCanCollide = true
	return params
end

local function setArms(raised: boolean)
	for _, motor in shoulders do
		if motor.Parent then
			motor.Transform = if raised then CFrame.Angles(math.rad(170), 0, 0) else CFrame.identity
		end
	end
end

local function release(launch: boolean)
	if not swinging then
		return
	end
	swinging = false
	regrabBar = bar
	regrabUntil = os.clock() + W.RegrabSeconds
	if launch then
		lastReleaseAt = os.clock()
	end
	bar = nil
	setArms(false)
	local h, r = humanoid, root
	if h and h.Parent then
		h.PlatformStand = false
		if h.Health > 0 then
			pcall(function()
				h:ChangeState(Enum.HumanoidStateType.Freefall)
			end)
		end
	end
	if r and r.Parent then
		r.AssemblyLinearVelocity = if launch then lastVelocity * W.ReleaseBoost + UP * W.ReleaseUp else lastVelocity
	end
end

local function canSwing(h: Humanoid, c: Model, r: BasePart): boolean
	-- Not while the server holds the body (Claw Cage / Bellvine, a dragon's grab or saddle) or the swim
	-- controller is vaulting out of the water.
	return h.Health > 0
		and InputController.mode() == "Foot"
		and not r.Anchored
		and c:GetAttribute("Downed") ~= true
		and not c:GetAttribute("BellvineHeld")
		and not c:GetAttribute("DragonSnatched")
		and not c:GetAttribute("DragonRider")
		and not SwimController.isClimbing()
end

local function tryGrab(h: Humanoid, r: BasePart, now: number)
	if not AIRBORNE[h:GetState()] then
		return
	end
	-- Only a grab the player asked for: a jump, a jump still held, or just after letting go of a bar
	-- (chaining). Walking off a ledge under a pipe never snaps you onto it.
	local wanted = h:GetState() == Enum.HumanoidStateType.Jumping
		or now - lastJumpAt <= GRAB_AFTER_JUMP
		or now - lastReleaseAt <= GRAB_AFTER_JUMP
		or UserInputService:IsKeyDown(Enum.KeyCode.Space)
		or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonA)
	if not wanted then
		return
	end
	local hands = r.Position + UP * W.HandHeight
	for part in bars do
		if part.Parent == nil or (part == regrabBar and now < regrabUntil) then
			continue
		end
		-- Cheap reject before the bar maths: hands far beyond the part's own reach.
		if (part.Position - hands).Magnitude > part.Size.Magnitude / 2 + W.GrabRadius then
			continue
		end
		local b = barOf(part)
		if b == nil then
			continue
		end
		local s = math.clamp((hands - b.centre):Dot(b.axis), -b.half + 0.5, b.half - 0.5)
		local onAxis = b.centre + b.axis * s
		local offset = hands - onAxis
		local dy = offset.Y
		if offset.Magnitude > W.GrabRadius or dy < -W.GrabBelow or dy > W.GrabAbove then
			continue
		end
		-- Swing plane: across the bar, forward = the way the player is moving (or looking).
		local side = b.axis:Cross(UP)
		if side.Magnitude < 0.1 then
			continue
		end
		side = side.Unit
		local velocity = r.AssemblyLinearVelocity
		local flat = velocity * Vector3.new(1, 0, 1)
		local heading = if flat.Magnitude > 2 then flat else r.CFrame.LookVector
		if heading:Dot(side) < 0 then
			side = -side
		end
		local rel = r.Position - onAxis
		bar = part
		across = side
		along = s
		radius = math.clamp(rel.Magnitude, 1.5, W.Radius + 2)
		theta = math.clamp(math.atan2(rel:Dot(side), -rel.Y), -math.rad(W.MaxAngle), math.rad(W.MaxAngle))
		local tangent = side * math.cos(theta) + UP * math.sin(theta)
		omega = velocity:Dot(tangent) * W.EntrySpeedShare / math.max(radius, 1)
		grabbedAt = now
		lastVelocity = velocity
		lastPlaced = r.Position
		swinging = true
		h.PlatformStand = true
		h.Jump = false -- so the next touch JUMP (which sets Jump = true) is a real change
		return
	end
end

local function swingStep(dt: number, now: number)
	local h, r, c, part = humanoid, root, character, bar
	if h == nil or r == nil or c == nil or part == nil or part.Parent == nil or r.Parent == nil or not bars[part] then
		release(false)
		return
	end
	if not canSwing(h, c, r) or now - grabbedAt > W.MaxHangSeconds then
		release(false)
		return
	end
	-- Something else moved the body (a server teleport, a grab): let go instead of snapping back.
	if (r.Position - lastPlaced).Magnitude > MOVED_AWAY then
		release(false)
		return
	end
	local b = barOf(part)
	if b == nil then
		release(false)
		return
	end
	dt = math.min(dt, 1 / 20)
	local maxTheta = math.rad(W.MaxAngle)
	-- The hang length eases to Radius; keep the linear speed (omega * radius) while it does.
	local settled = radius + (W.Radius - radius) * (1 - math.exp(-dt * SETTLE_RATE))
	omega *= radius / settled
	radius = settled
	local input = h.MoveDirection
	local gravity = Workspace.Gravity * W.Gravity
	-- Pumping: holding move along the swing always pushes the way the body is already going (a fixed
	-- push would only tilt the rest point). From rest, it starts the swing toward the stick.
	local pumpIn = input:Dot(across)
	local pumpDir = if math.abs(omega) > 0.05 then math.sign(omega) else math.sign(pumpIn)
	local alpha = -(gravity / radius) * math.sin(theta) + pumpDir * math.abs(pumpIn) * W.PumpAccel / radius
	omega += alpha * dt
	omega *= math.exp(-W.Damping * dt)
	local newTheta = theta + omega * dt
	if math.abs(newTheta) > maxTheta then
		newTheta = math.sign(newTheta) * maxTheta
		omega = 0
	end
	local shimmy = input:Dot(b.axis) * W.ShimmySpeed
	local newAlong = math.clamp(along + shimmy * dt, -b.half + 0.5, b.half - 0.5)
	local onAxis = b.centre + b.axis * newAlong
	local position = onAxis + (across * math.sin(newTheta) - UP * math.cos(newTheta)) * radius
	-- Mid-swing into a wall: stop there and drop.
	local from = r.Position
	local step = position - from
	if step.Magnitude > 0.05 then
		if now >= paramsRefreshAt or cachedParams == nil then
			cachedParams = obstacleParams()
			paramsRefreshAt = now + 0.5
		end
		local hit = Workspace:Raycast(from, step + step.Unit * 1, cachedParams)
		if hit then
			release(false)
			return
		end
	end
	local alongSpeed = (newAlong - along) / dt -- 0 at the bar's ends
	theta, along = newTheta, newAlong
	local tangent = across * math.cos(theta) + UP * math.sin(theta)
	local velocity = tangent * (omega * radius) + b.axis * alongSpeed
	lastVelocity = velocity
	-- Upright, facing the camera's heading.
	local camera = Workspace.CurrentCamera
	local look = (if camera then camera.CFrame.LookVector else r.CFrame.LookVector) * Vector3.new(1, 0, 1)
	if look.Magnitude < 0.01 then
		look = across
	end
	r.CFrame = CFrame.lookAt(position, position + look.Unit)
	lastPlaced = position
	r.AssemblyLinearVelocity = velocity
	r.AssemblyAngularVelocity = Vector3.zero
	setArms(true)
end

local function onJump()
	if not swinging then
		lastJumpAt = os.clock()
	elseif os.clock() - grabbedAt >= GRAB_GUARD then
		release(true)
	end
end

local function step(dt: number)
	local now = os.clock()
	if swinging then
		swingStep(dt, now)
		return
	end
	local h, r, c = humanoid, root, character
	if h and r and c and r.Parent and next(bars) ~= nil and canSwing(h, c, r) then
		tryGrab(h, r, now)
	end
end

-- Character ------------------------------------------------------------------------------------------

local function unbindCharacter()
	if swinging then
		release(false)
	end
	for _, connection in charConnections do
		connection:Disconnect()
	end
	table.clear(charConnections)
	table.clear(shoulders)
	character, humanoid, root = nil, nil, nil
end

local function bindCharacter(model: Model)
	unbindCharacter()
	local h = model:WaitForChild("Humanoid", 10)
	local r = model:WaitForChild("HumanoidRootPart", 10)
	if player.Character ~= model or h == nil or r == nil or not h:IsA("Humanoid") or not r:IsA("BasePart") then
		return
	end
	character, humanoid, root = model, h, r
	for _, name in { "RightUpperArm", "LeftUpperArm" } do
		local arm = model:FindFirstChild(name)
		local motor = if arm then arm:FindFirstChild(if name == "RightUpperArm" then "RightShoulder" else "LeftShoulder") else nil
		if motor and motor:IsA("Motor6D") then
			table.insert(shoulders, motor)
		end
	end
	table.insert(charConnections, h.Died:Connect(function()
		release(false)
	end))
	-- The touch JUMP button (and some pads) set Humanoid.Jump rather than firing JumpRequest.
	table.insert(charConnections, h:GetPropertyChangedSignal("Jump"):Connect(function()
		if h.Jump then
			onJump()
		end
	end))
end

-- Lifecycle ------------------------------------------------------------------------------------------

local function track(instance: Instance)
	if instance:IsA("BasePart") then
		bars[instance] = true
	end
end

function SwingController.init()
	for _, instance in CollectionService:GetTagged(W.Tag) do
		track(instance)
	end
	CollectionService:GetInstanceAddedSignal(W.Tag):Connect(track)
	CollectionService:GetInstanceRemovedSignal(W.Tag):Connect(function(instance)
		if instance:IsA("BasePart") then
			bars[instance] = nil
		end
	end)
end

function SwingController.start()
	player.CharacterAdded:Connect(bindCharacter)
	player.CharacterRemoving:Connect(unbindCharacter)
	if player.Character then
		task.spawn(bindCharacter, player.Character)
	end
	-- A fresh press lets go (JumpRequest repeats while Space is held, which would drop you right after
	-- grabbing with the jump still held).
	UserInputService.InputBegan:Connect(function(input)
		if (input.KeyCode == Enum.KeyCode.Space or input.KeyCode == Enum.KeyCode.ButtonA) and UserInputService:GetFocusedTextBox() == nil then
			onJump()
		end
	end)
	-- Any jump (keyboard, pad, mobile) opens the grab window; it never lets go (see onJump above).
	UserInputService.JumpRequest:Connect(SwingController.noteJump)
	-- Before each physics step: the swing places the root, then physics carries its velocity.
	RunService.PreSimulation:Connect(step)
end

function SwingController.isSwinging(): boolean
	return swinging
end

--- The touch JUMP button while swinging (ControlsController): let go and launch.
function SwingController.requestRelease()
	onJump()
end

--- The touch JUMP button on the ground: a bar may be grabbed for the next GRAB_AFTER_JUMP seconds.
function SwingController.noteJump()
	if not swinging then
		lastJumpAt = os.clock()
	end
end

return SwingController
