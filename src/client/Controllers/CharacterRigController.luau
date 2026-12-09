--!strict
-- Third-person pose for every character (players and bots), on every client.
--
-- Held weapon: the server builds the world weapon on a Motor6D ("BlacklineHold") off the
-- UpperTorso, with IKControls pulling the hands onto its Grip / Support sockets (WorldWeapon.luau).
-- Here each client tilts that hold to the character's aim: the camera pitch for the local player,
-- the replicated "AimPitch" attribute (smoothed) for everyone else. A prepared gadget (model
-- attribute "GadgetId") uses Gadgets.worldHoldC0. The local player's own world weapon is hidden,
-- because they see the first-person viewmodel instead.
--
-- Crouch (EQUIPMENT_SPEC.md section 8): every character with the "Crouching" attribute (the
-- server's, set from CrouchState; for the local player the predicted state from WeaponController)
-- goes down for everyone:
--   * the local player's own Humanoid.HipHeight drops by Config.CombatCore.CrouchHipDrop, so the
--     body really lowers (we own its physics, and its position replicates to everyone);
--   * on every client the legs fold so the feet stay on the floor (hip forward, knee back, ankle
--     level) and the waist leans forward; a crouched bot (server-owned) is also lowered at its Root
--     joint. These are Motor6D.Transform offsets applied after the animator each frame
--     (PreSimulation) and removed again when the character stands up.
--
-- Melee (docs/blackline/SKILLS_V2.md): other characters' normal melee swings play from the
-- server's "MeleeSwingAt" attribute, and melee power clips (PowerAnimPlayer) blend the hold and,
-- around the crouch pass, the body joints.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Gadgets = require(Shared.Weapons.Gadgets)
local Registry = require(Shared.Weapons.Registry)
local RigBuilder = require(Shared.Weapons.RigBuilder)
local Powers = require(Shared.Weapons.Powers)
local CameraController = require(script.Parent.CameraController)
local InputController = require(script.Parent.InputController)
local PowerAnimPlayer = require(script.Parent.PowerAnimPlayer)
local WeaponController = require(script.Parent.WeaponController)

local player = Players.LocalPlayer

local CharacterRigController = {}

local TAG = "BlacklineArmed"
local SEND_INTERVAL = 0.1
local MAX_DISTANCE = 350
local DEFAULT_LIMB = 1.2 -- studs hip -> knee and knee -> ankle when the rig attachments are missing

local smoothed: { [Model]: number } = {}
local lastSent = 0
local lastSentPitch = 0
local lastFootPitch = 0

type CrouchView = {
	blend: number, -- 0 standing .. 1 crouched
	humanoid: Humanoid?,
	baseHip: number?, -- the local player's standing HipHeight
	applied: { [Motor6D]: CFrame }, -- the offset this module last put on each joint
	written: { [Motor6D]: CFrame }, -- the Transform it wrote (to tell whether the animator ran since)
}

local crouchViews: { [Model]: CrouchView } = {}

-- The crouch pose leans the UpperTorso forward (Config.CombatCore.CrouchWaistLean), and the hold
-- hangs off the UpperTorso: add the lean back to the hold's pitch so the gun still faces the aim.
local function leanOf(character: Model): number
	local view = crouchViews[character]
	return if view then math.rad(Config.CombatCore.CrouchWaistLean) * view.blend else 0
end

-- Third-person melee swing (other players and bots): the server stamps the character attribute
-- "MeleeSwingAt" (server time) on every accepted swing; the hold swings about the right shoulder
-- (wind up and right, slash down and across, recover), alternating sides, and the IK arm follows.
-- Melee powers: PowerAnimPlayer blends the hold toward its clip and moves the weapon's parts.
local SWING_SHOULDER = CFrame.new(0.9, 0.5, 0)
local swingSeen: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
local swingSide: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

local function smoothStep(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

local function swingHold(character: Model, base: CFrame): CFrame
	local at = character:GetAttribute("MeleeSwingAt")
	if typeof(at) ~= "number" then
		return base
	end
	if swingSeen[character] ~= at then
		swingSeen[character] = at
		swingSide[character] = -(swingSide[character] or -1)
	end
	local u = (workspace:GetServerTimeNow() - at) / math.max(Powers.Anim.SwingSeconds, 0.05)
	if u < 0 or u >= 1 then
		return base
	end
	local side = swingSide[character] or 1
	local wind = smoothStep(u / 0.25)
	local slash = smoothStep((u - 0.2) / 0.3)
	local back = 1 - smoothStep((u - 0.55) / 0.45)
	local yaw = math.rad((-40 * wind + 110 * slash) * back * side)
	local pitch = math.rad((35 * wind - 70 * slash) * back)
	local roll = math.rad((20 * wind - 45 * slash) * back * side)
	return SWING_SHOULDER * CFrame.Angles(pitch, yaw, roll) * SWING_SHOULDER:Inverse() * base
end

local function hideLocal(weapon: Instance)
	for _, part in weapon:GetDescendants() do
		if part:IsA("BasePart") then
			part.LocalTransparencyModifier = 1
		end
	end
end

local function step(dt: number)
	local camera = workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else Vector3.zero
	local mine = player.Character
	local blend = 1 - math.exp(-dt * 12)
	-- While piloting the drone the camera is the drone's: hold the body's gun at the last on-foot
	-- pitch, so other players don't see it follow (and give away) where the drone looks.
	if InputController.mode() == "Foot" then
		lastFootPitch = CameraController.pitch()
	end
	local aimPitch = lastFootPitch
	for _, instance in CollectionService:GetTagged(TAG) do
		if not instance:IsA("Model") then
			continue
		end
		local character = instance
		local weapon = character:FindFirstChild("BlacklineWorldWeapon")
		local handle = if weapon then weapon:FindFirstChild("Handle") else nil
		local hold = if handle then handle:FindFirstChild("BlacklineHold") else nil
		if not (weapon and hold and hold:IsA("Motor6D")) then
			continue
		end
		local id = weapon:GetAttribute("WeaponId")
		local def = if typeof(id) == "string" then Registry.get(id) else nil
		local gadgetId = weapon:GetAttribute("GadgetId")
		local isGadget = def == nil and typeof(gadgetId) == "string"
		if def == nil and not isGadget then
			continue
		end
		local pitch: number
		if character == mine then
			pitch = aimPitch
			hideLocal(weapon)
		else
			local root = character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") and (root.Position - eye).Magnitude > MAX_DISTANCE then
				continue
			end
			local target = character:GetAttribute("AimPitch")
			local goal = if typeof(target) == "number" then target else 0
			local current = smoothed[character] or goal
			current += (goal - current) * blend
			smoothed[character] = current
			pitch = current
		end
		pitch += leanOf(character)
		if def then
			local c0 = PowerAnimPlayer.holdC0(character, RigBuilder.worldHoldC0(def, pitch))
			if def.slot == "Melee" and character ~= mine then
				c0 = swingHold(character, c0)
				PowerAnimPlayer.weaponMotion(character, weapon :: Model, def.id, def.displayScale or 1)
			end
			hold.C0 = c0
		else
			hold.C0 = Gadgets.worldHoldC0(pitch)
		end
	end

	-- Tell the server where we look, so other clients can pose our weapon.
	local t = os.clock()
	if mine and t - lastSent >= SEND_INTERVAL then
		local pitch = aimPitch
		if math.abs(pitch - lastSentPitch) > 0.02 then
			lastSent = t
			lastSentPitch = pitch
			Net.unreliable("AimPitch"):FireServer(pitch)
		end
	end
end

-- Crouch pose -------------------------------------------------------------------------------------

local function near(a: CFrame, b: CFrame): boolean
	return (a.Position - b.Position).Magnitude < 1e-4
		and (a.LookVector - b.LookVector).Magnitude < 1e-4
		and (a.UpVector - b.UpVector).Magnitude < 1e-4
end

-- Puts `offset` on top of whatever pose the joint has this frame (the animator's, or the
-- untouched pose when no animation drives it, after taking our own previous offset back off).
local function setOffset(view: CrouchView, motor: Motor6D, offset: CFrame)
	local currentTransform = motor.Transform
	local written = view.written[motor]
	local previous = view.applied[motor]
	local base = currentTransform
	if written and previous and near(currentTransform, written) then
		base = currentTransform * previous:Inverse()
	end
	local value = base * offset
	motor.Transform = value
	view.written[motor] = value
	view.applied[motor] = offset
end

local function motorIn(character: Model, partName: string, motorName: string): Motor6D?
	local part = character:FindFirstChild(partName)
	local motor = if part then part:FindFirstChild(motorName) else nil
	return if motor and motor:IsA("Motor6D") then motor else nil
end

-- Distance between two rig attachments in one part (a limb's length), or the default.
local function limbLength(character: Model, partName: string, fromName: string, toName: string): number
	local part = character:FindFirstChild(partName)
	local from = if part then part:FindFirstChild(fromName) else nil
	local to = if part then part:FindFirstChild(toName) else nil
	if from and to and from:IsA("Attachment") and to:IsA("Attachment") then
		local length = (from.Position - to.Position).Magnitude
		if length > 0.2 then
			return length
		end
	end
	return DEFAULT_LIMB
end

local function poseCrouch(character: Model, view: CrouchView, isMine: boolean)
	local drop = Config.CombatCore.CrouchHipDrop * view.blend
	local humanoid = view.humanoid
	if isMine and humanoid and humanoid.RigType == Enum.HumanoidRigType.R15 then
		-- Our own body: really lower it (and the first-person camera with it). R15 only: on R6 the
		-- HipHeight is a relative offset, and lowering it would sink the legs into the floor.
		local base = view.baseHip
		if base == nil then
			base = humanoid.HipHeight
			view.baseHip = base
		end
		local target = (base :: number) - drop
		if math.abs(humanoid.HipHeight - target) > 0.001 then
			humanoid.HipHeight = target
		end
	elseif character:GetAttribute("CrosswireBot") then
		-- A server-owned bot can't be lowered from here: drop it at the Root joint instead.
		local root = motorIn(character, "LowerTorso", "Root")
		if root then
			setOffset(view, root, CFrame.new(0, -drop, 0))
		end
	end
	for _, side in { "Right", "Left" } do
		local thigh = limbLength(character, side .. "UpperLeg", side .. "HipRigAttachment", side .. "KneeRigAttachment")
		local shin = limbLength(character, side .. "LowerLeg", side .. "KneeRigAttachment", side .. "AnkleRigAttachment")
		-- Folding both segments by `a` from vertical lowers the hip by (thigh + shin)(1 - cos a).
		local a = math.acos(math.clamp(1 - drop / (thigh + shin), -1, 1))
		local hip = motorIn(character, side .. "UpperLeg", side .. "Hip")
		local knee = motorIn(character, side .. "LowerLeg", side .. "Knee")
		local ankle = motorIn(character, side .. "Foot", side .. "Ankle")
		if hip then
			setOffset(view, hip, CFrame.Angles(a, 0, 0)) -- knee comes forward
		end
		if knee then
			setOffset(view, knee, CFrame.Angles(-2 * a, 0, 0)) -- shin back down to the floor
		end
		if ankle then
			setOffset(view, ankle, CFrame.Angles(a, 0, 0)) -- foot flat
		end
	end
	local waist = motorIn(character, "UpperTorso", "Waist")
	if waist then
		setOffset(view, waist, CFrame.Angles(-math.rad(Config.CombatCore.CrouchWaistLean) * view.blend, 0, 0))
	end
end

-- Stands a character back up: our offsets come off the joints, the hip height goes back.
local function releaseCrouch(character: Model, view: CrouchView)
	for motor, offset in view.applied do
		local written = view.written[motor]
		if motor.Parent and written and near(motor.Transform, written) then
			motor.Transform = motor.Transform * offset:Inverse()
		end
	end
	local humanoid = view.humanoid
	local base = view.baseHip
	if humanoid and base and humanoid.Parent then
		humanoid.HipHeight = base
	end
	crouchViews[character] = nil
end

local function crouchCandidates(): { Model }
	local out: { Model } = {}
	for _, other in Players:GetPlayers() do
		local character = other.Character
		if character then
			table.insert(out, character)
		end
	end
	local bots = workspace:FindFirstChild("CrosswireBots")
	if bots then
		for _, bot in bots:GetChildren() do
			if bot:IsA("Model") then
				table.insert(out, bot)
			end
		end
	end
	return out
end

local function crouchBlendOf(character: Model): number
	local view = crouchViews[character]
	return if view then view.blend else 0
end

local function stepCrouchPose(dt: number)
	local mine = player.Character
	local camera = workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else Vector3.zero
	local rate = 1 - math.exp(-dt * Config.CombatCore.CrouchBlendRate)
	local seen: { [Model]: boolean } = {}
	for _, character in crouchCandidates() do
		seen[character] = true
		local isMine = character == mine
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local aliveNow = humanoid ~= nil and humanoid.Health > 0
		local want = aliveNow
			and (if isMine then WeaponController.isCrouching() else character:GetAttribute("Crouching") == true)
		local view = crouchViews[character]
		if view == nil then
			if not want then
				continue
			end
			view = { blend = 0, humanoid = humanoid, baseHip = nil, applied = {}, written = {} }
			crouchViews[character] = view
		end
		local v = view :: CrouchView
		if not isMine then
			local root = character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") and (root.Position - eye).Magnitude > MAX_DISTANCE and not want then
				releaseCrouch(character, v)
				continue
			end
		end
		v.blend += ((if want then 1 else 0) - v.blend) * rate
		if not want and v.blend < 0.01 then
			releaseCrouch(character, v)
			continue
		end
		poseCrouch(character, v, isMine)
	end
	-- Characters that left (respawned, removed): forget them.
	for character, view in crouchViews do
		if not seen[character] then
			releaseCrouch(character, view)
		end
	end
end

local function stepCrouch(dt: number)
	-- Melee power clips sit on top of the crouch: off before it, back on after it (PowerAnimPlayer).
	PowerAnimPlayer.undo()
	stepCrouchPose(dt)
	PowerAnimPlayer.apply(crouchBlendOf)
end

function CharacterRigController.start()
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(instance)
		if instance:IsA("Model") then
			smoothed[instance] = nil
		end
	end)
	RunService:BindToRenderStep("BlacklineCharacterRig", Enum.RenderPriority.Character.Value + 1, step)
	-- After the animator has written this frame's pose, before physics and the render.
	RunService.PreSimulation:Connect(stepCrouch)
end

return CharacterRigController
