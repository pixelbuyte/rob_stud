--!strict
-- First-person viewmodel: a procedural rig, so there are no animation assets to author or upload.
--
--   Weapon: RigBuilder model, shrunk by Config.Viewmodel.Scale. Its Handle sits on the Grip
--     socket, and every moving part (Mag, Bolt, Slide, Pump) hangs off a Motor6D whose C0 is the
--     part's real pivot from Blender. So reloads and actions just set motor.Transform.
--   Arms: blocky R15-style sleeve + hand per side, solved every frame from an off-screen shoulder
--     to a hand target: right hand -> Grip socket; left hand -> Support socket (or the Pump part,
--     or the falling magazine during a reload).
--   Pose: hip <-> ADS blend (ADS puts the Sight socket dead on the screen centre), then
--     sprint, walk bob, mouse sway, recoil springs, equip, reload, inspect and melee timelines.
--     Hip poses (Registry hipOffset) keep the weapon low and right, so the crosshair, the target
--     and the objective marker stay clear, with the barrel turned to meet the crosshair ray at the
--     distance the crosshair is looking at (Config.Viewmodel.HipConverge*), so the gun points where
--     the shot goes. muzzle() is where tracers and the flash start.
--   Prepared gadget (quickbar slot 4, setGadget): the gadget's rig (Gadgets.buildHeld) in the right
--     hand, posed like a melee item (no ADS, no left hand); a use plays the swing timeline.
--   A def whose mesh isn't imported yet builds its proxyAsset rig (Registry.rigAsset).
--   [Creator] Hand combat (docs/blackline/CREATOR_MODE.md 5.8): setHandsMode(true) unparents the
--     weapon and poses both arms as fists in a guard (punch / handShot timelines per arm, glowing
--     knuckle plates); handMuzzle() is the palm the hand rounds leave from. HandCombatController drives it.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Gadgets = require(Shared.Weapons.Gadgets)
local Registry = require(Shared.Weapons.Registry)
local RigBuilder = require(Shared.Weapons.RigBuilder)
local Skins = require(Shared.Skins)
local TeamUtil = require(Shared.Util.TeamUtil)
local Sfx = require(script.Parent.Parent.Util.Sfx)

local player = Players.LocalPlayer

type Def = Registry.Def

export type Context = {
	aiming: boolean,
	sprinting: boolean,
	moveSpeed: number, -- 0..1 of walk speed
	grounded: boolean,
}

type Spring = { pos: Vector3, vel: Vector3, k: number, d: number }

type Timeline = { start: number, duration: number }

type Arm = { sleeve: Part, cuff: Part, hand: Part }

local ViewmodelController = {}

local root: Model? = nil
local def: Def? = nil
local built: RigBuilder.Built? = nil
local scale = Config.Viewmodel.Scale
local supportOnPump: CFrame? = nil
local rightArm: Arm? = nil
local leftArm: Arm? = nil
local visible = false

local aimAlpha = 0
local sprintAlpha = 0
-- Hip convergence: 1 / distance (studs) of what the crosshair looks at, smoothed in that space so
-- near and far changes take the same time. The barrel at hip points at that spot.
local convergeInverse = 1 / Config.Viewmodel.HipConvergeMax
local convergeParams = RaycastParams.new()
convergeParams.FilterType = Enum.RaycastFilterType.Exclude
convergeParams.IgnoreWater = true
local convergeCharacter: Model? = nil
-- The handle's frame this frame before a scoped weapon is parked out of view (muzzle() reads it).
local poseHandle: CFrame? = nil
local bobClock = 0
local lastCamera: CFrame? = nil

local recoilPos: Spring = { pos = Vector3.zero, vel = Vector3.zero, k = 260, d = 33 }
local recoilRot: Spring = { pos = Vector3.zero, vel = Vector3.zero, k = 210, d = 29 }
local sway: Spring = { pos = Vector3.zero, vel = Vector3.zero, k = 140, d = 24 }

local equipLine: Timeline? = nil
local reloadLine: Timeline? = nil
local inspectLine: Timeline? = nil
local swingLine: Timeline? = nil
local actionLine: Timeline? = nil -- bolt / slide / pump after a shot
local reloadSounds = { out = false, inn = false, rack = false }
local swingSide = 1
-- Melee power clip (PowerAnimPlayer): the Grip in camera space (before Config.Viewmodel.Scale) and
-- its blend weight; the handle is lerped toward it on top of every other pose layer.
local powerPose: CFrame? = nil
local powerWeight = 0

-- [Creator] Hand combat state (setHandsMode / punch / handShot / handMuzzle). Pose numbers below are
-- camera-space studs at viewmodel size, like the other poses in this file.
export type HandSide = "Left" | "Right"
export type PunchKind = "Jab" | "Cross" | "Uppercut"
export type HandsStyle = { arm: Color3?, glow: Color3? }
local HAND_SIDES: { HandSide } = { "Left", "Right" }
local HANDS_REACH = 1.5 -- fist to the (off-screen) shoulder; long enough that a full punch never shows the arm's end
local HAND_SHOT_SECONDS = 0.11 -- palm push and recoil of one hand round
local HAND_FLASH_SECONDS = 0.09 -- knuckle flash after a hand round
local handsMode = false
local handsStyle: HandsStyle = {}
local handLines: { [string]: Timeline } = {} -- per side
local handKinds: { [string]: string } = {} -- per side: a PunchKind or "Shot"
local handFlashAt: { [string]: number } = {}
local handMuzzles: { [string]: CFrame } = {}
local knuckles: { [string]: Part } = {}
local knuckleLight: PointLight? = nil

local function now(): number
	return os.clock()
end

local function progress(line: Timeline?): number?
	if line == nil then
		return nil
	end
	local t = (now() - line.start) / line.duration
	if t >= 1 then
		return nil
	end
	return math.max(0, t)
end

local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

-- 0 -> 1 across [a, b]
local function ramp(t: number, a: number, b: number): number
	return smooth((t - a) / (b - a))
end

-- Rises over [a, b], holds, falls over [c, d].
local function plateau(t: number, a: number, b: number, c: number, d: number): number
	if t < a or t > d then
		return 0
	end
	if t < b then
		return ramp(t, a, b)
	end
	if t > c then
		return 1 - ramp(t, c, d)
	end
	return 1
end

local function easeOutBack(x: number): number
	local c1, c3 = 1.4, 2.4
	return 1 + c3 * (x - 1) ^ 3 + c1 * (x - 1) ^ 2
end

local function stepSpring(s: Spring, dt: number)
	local steps = math.max(1, math.ceil(dt / (1 / 120)))
	local h = dt / steps
	for _ = 1, steps do
		local accel = -s.pos * s.k - s.vel * s.d
		s.vel += accel * h
		s.pos += s.vel * h
	end
end

local function cosmetic(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
end

local function skinColor(): Color3
	local character = player.Character
	local hand = if character then character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm") else nil
	if hand and hand:IsA("BasePart") then
		return hand.Color
	end
	return Color3.fromRGB(234, 184, 146)
end

local function newArm(parent: Instance, side: string): Arm
	local function block(name: string): Part
		local p = Instance.new("Part")
		p.Name = side .. name
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Material = Enum.Material.SmoothPlastic
		p.Size = Vector3.one
		cosmetic(p)
		p.Parent = parent
		return p
	end
	local arm = { sleeve = block("Sleeve"), cuff = block("Cuff"), hand = block("Hand") }
	arm.sleeve.Color = Config.Viewmodel.SleeveColor
	arm.cuff.Material = Enum.Material.Neon
	return arm
end

-- [Creator] Hand combat colours: dark sleeves and gloves, glowing cuffs and knuckles.
local function applyHandsColors()
	local arm = handsStyle.arm or Config.Viewmodel.SleeveColor
	local glow = handsStyle.glow or TeamUtil.color(TeamUtil.teamOf(player))
	for _, a in { rightArm, leftArm } do
		if a then
			a.sleeve.Color = arm
			a.hand.Color = arm:Lerp(Color3.new(1, 1, 1), 0.12)
			a.cuff.Color = glow
		end
	end
	for _, knuckle in knuckles do
		knuckle.Color = glow
	end
	local light = knuckleLight
	if light then
		light.Color = glow
	end
end

local function recolorArms()
	if handsMode then
		applyHandsColors() -- [Creator] hand combat keeps its own colours
		return
	end
	local skin = skinColor()
	local team = TeamUtil.color(TeamUtil.teamOf(player))
	for _, arm in { rightArm, leftArm } do
		if arm then
			arm.hand.Color = skin
			arm.cuff.Color = team
		end
	end
end

local function setArmVisible(arm: Arm?, on: boolean)
	if arm then
		local t = if on then 0 else 1
		arm.sleeve.Transparency = t
		arm.cuff.Transparency = t
		arm.hand.Transparency = t
	end
end

-- Forearm from an elbow below the screen edge to the hand; hand block centred on the target.
-- `reach` ([Creator] hand combat) overrides the forearm length, in studs at viewmodel size.
local function placeArm(arm: Arm, camera: CFrame, forearmDir: Vector3, target: Vector3, reach: number?)
	local thick = Config.Viewmodel.ArmThickness * scale
	local handSize = Config.Viewmodel.HandSize * scale
	local shoulder = target + camera:VectorToWorldSpace(forearmDir.Unit) * (reach or Config.Viewmodel.ForearmLength * scale)
	local offset = target - shoulder
	local length = offset.Magnitude
	if length < 0.01 then
		return
	end
	local frame = CFrame.lookAt(shoulder, target, camera.UpVector)
	local sleeveLength = math.max(0.05, length - handSize * 0.5)
	arm.sleeve.Size = Vector3.new(thick, thick, sleeveLength)
	arm.sleeve.CFrame = frame * CFrame.new(0, 0, -sleeveLength / 2)
	arm.cuff.Size = Vector3.new(thick * 1.06, thick * 1.06, 0.14 * scale)
	arm.cuff.CFrame = frame * CFrame.new(0, 0, -(sleeveLength - 0.09 * scale))
	arm.hand.Size = Vector3.new(handSize, handSize, handSize)
	arm.hand.CFrame = frame * CFrame.new(0, 0, -length)
end

local function clearWeapon()
	if built then
		built.model:Destroy()
	end
	built = nil
	supportOnPump = nil
	poseHandle = nil
end

local function hasRig(asset: string): boolean
	return RigBuilder.rigFor(asset) ~= nil
end

-- Puts a built model in hand with the pose numbers of `newDef`.
local function mount(newDef: Def, b: RigBuilder.Built)
	def = newDef
	Skins.apply(b.parts, Skins.equippedBy(player, newDef.id)) -- cosmetic weapon skin
	b.model.Name = "Weapon"
	b.model:ScaleTo(scale * (newDef.displayScale or 1))
	b.handle.Anchored = true
	for _, part in b.model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CastShadow = false
		end
	end
	local rootModel = root
	if rootModel and not handsMode then -- [Creator] hand combat keeps the weapon out of view
		b.model.Parent = rootModel
	end
	built = b
	local pump = b.parts.Pump
	local support = b.sockets.Support
	if pump and support then
		supportOnPump = pump.CFrame:ToObjectSpace(support.WorldCFrame)
	end
	-- The draw lasts as long as the server's equip delay (Config.CombatCore.EquipDelay), so a gun never fires mid-draw.
	local delay = Config.CombatCore.EquipDelay[newDef.category] or Config.CombatCore.EquipDelayDefault
	equipLine = { start = now(), duration = math.max(0.15, math.min(newDef.equipSeconds, delay)) }
	reloadLine = nil
	inspectLine = nil
	swingLine = nil
	actionLine = nil
	recolorArms()
end

function ViewmodelController.setWeapon(newDef: Def)
	clearWeapon()
	def = newDef
	if root == nil then
		return
	end
	local ok, result = pcall(RigBuilder.build, Registry.rigAsset(newDef, hasRig))
	if not ok then
		warn("[Blackline] viewmodel rig failed for " .. newDef.id .. ": " .. tostring(result))
		return
	end
	mount(newDef, result)
end

-- Pose numbers for a gadget in hand: a one-handed item like a knife (no ADS, no left hand).
local function gadgetPose(id: string, fit: number): Def
	local gadget = Gadgets.get(id)
	return {
		id = id,
		displayName = if gadget then gadget.displayName else id,
		category = "Gadget",
		slot = "Melee",
		fireMode = "Melee",
		asset = if gadget then gadget.asset else id,
		damage = 0,
		headMultiplier = 1,
		falloffStart = 0,
		falloffEnd = 1,
		falloffMin = 1,
		rpm = 0,
		magazine = 0,
		reloadSeconds = 0,
		pellets = 0,
		spreadHip = 0,
		spreadAds = 0,
		spreadMove = 0,
		range = 0,
		recoil = { pitch = 0, yaw = 0, kickBack = 0, recover = 10, adsFactor = 1 },
		adsFov = 70,
		adsSeconds = 0.2,
		adsSensitivity = 1,
		moveSpeed = 1,
		equipSeconds = Gadgets.HeldEquipSeconds,
		displayScale = fit,
		hipOffset = Gadgets.HeldHipOffset,
		adsDistance = 1.2,
		sound = "Equip",
	}
end

-- Quickbar slot 4 prepared: the gadget in the right hand.
function ViewmodelController.setGadget(id: string)
	clearWeapon()
	local held = Gadgets.buildHeld(id)
	local b: RigBuilder.Built = {
		model = held.model,
		handle = held.handle,
		parts = {},
		motors = {},
		sockets = if held.grip then { Grip = held.grip } else {},
		rig = { parts = {}, sockets = {} } :: any,
		usingMesh = false,
	}
	mount(gadgetPose(id, held.fit), b)
	if root == nil then
		held.model:Destroy()
		built = nil
	end
end

function ViewmodelController.setVisible(on: boolean)
	visible = on
	local rootModel = root
	local camera = workspace.CurrentCamera
	if rootModel then
		rootModel.Parent = if on and camera then camera else nil
	end
	if on then
		lastCamera = nil
		poseHandle = nil -- posed again by the next step()
		recolorArms()
	end
end

-- 0..1: how far into aim-down-sights the viewmodel is (drives the scope overlay).
function ViewmodelController.aimAmount(): number
	return aimAlpha
end

-- The tip of the barrel in hand (LookVector along the bore), as posed this frame. Nil while the
-- viewmodel is hidden (its model keeps a stale pose then). A scoped weapon at full ADS is parked
-- out of view, so this gives where its muzzle would be (just under the scope), not the parking spot.
function ViewmodelController.muzzle(): CFrame?
	local b = built
	local socket = if b then b.sockets.Muzzle else nil
	local handleCF = poseHandle
	if not visible or handsMode or socket == nil or handleCF == nil then -- [Creator] no weapon in hand combat
		return nil
	end
	return handleCF * socket.CFrame
end

-- Distance to what the crosshair looks at (own character excluded; viewmodel, effects and world
-- weapons are CanQuery off), clamped to the hip convergence range.
local function crosshairDistance(camCF: CFrame): number
	local character = player.Character
	if character ~= convergeCharacter then
		convergeCharacter = character
		local exclude: { Instance } = {}
		if character then
			table.insert(exclude, character)
		end
		convergeParams.FilterDescendantsInstances = exclude
	end
	local cfg = Config.Viewmodel
	local result = workspace:Raycast(camCF.Position, camCF.LookVector * cfg.HipConvergeMax, convergeParams)
	return if result then math.max(cfg.HipConvergeMin, result.Distance) else cfg.HipConvergeMax
end

-- Hip frame of the handle in camera space: the Grip at `hipPos`, the barrel turned so the bore
-- line through the Muzzle socket meets the crosshair ray `distance` studs out (so the gun points
-- where the shot goes). Two passes, since turning the gun moves the muzzle a little.
local function hipAimed(hipPos: Vector3, muzzleLocal: Vector3, distance: number): CFrame
	local target = Vector3.new(0, 0, -distance)
	local rotation = CFrame.identity
	for _ = 1, 2 do
		local dir = target - (hipPos + rotation:VectorToWorldSpace(muzzleLocal))
		if dir.Magnitude < 0.01 then
			break
		end
		rotation = CFrame.lookAt(Vector3.zero, dir)
	end
	return CFrame.new(hipPos) * rotation
end

function ViewmodelController.fired(isAiming: boolean)
	local d = def
	if d == nil then
		return
	end
	local factor = if isAiming then d.recoil.adsFactor else 1
	local kick = d.recoil.kickBack * scale * factor
	recoilPos.vel += Vector3.new((math.random() - 0.5) * 0.6 * kick, 0.25 * kick, kick) * 24
	recoilRot.vel += Vector3.new(d.recoil.pitch * 34 * factor, (math.random() - 0.5) * d.recoil.yaw * 60, (math.random() - 0.5) * 30 * factor)
	inspectLine = nil
	if d.fireMode == "Pump" then
		actionLine = { start = now() + 0.1, duration = 0.42 }
		task.delay(0.12, Sfx.play, "Pump")
	elseif d.fireMode == "Semi" and d.rpm > 0 and d.rpm <= 60 then
		-- Bolt action: the bolt works back and forward over most of the cycle.
		local cycle = 60 / d.rpm
		actionLine = { start = now() + 0.15, duration = math.min(0.7, cycle * 0.6) }
		task.delay(0.2, Sfx.play, "Equip")
	else
		actionLine = { start = now(), duration = if d.category == "Sidearm" then 0.09 else 0.075 }
	end
end

function ViewmodelController.reload(duration: number)
	reloadLine = { start = now(), duration = math.max(0.3, duration) }
	reloadSounds.out = false
	reloadSounds.inn = false
	reloadSounds.rack = false
	inspectLine = nil
end

function ViewmodelController.cancelReload()
	reloadLine = nil
end

function ViewmodelController.inspect()
	if handsMode then
		return -- [Creator] F is the hand shot in hand combat, never an inspect
	end
	if reloadLine == nil and swingLine == nil and progress(equipLine) == nil then
		inspectLine = { start = now(), duration = 2.4 }
	end
end

-- PowerAnimPlayer: the power clip's first-person grip (camera space, unscaled) and weight (0 = off).
function ViewmodelController.setPowerPose(pose: CFrame?, weight: number)
	powerPose = pose
	powerWeight = if pose then math.clamp(weight, 0, 1) else 0
end

-- The weapon model in hand, its def and the scale its parts are drawn at (for weapon motion).
function ViewmodelController.weaponModel(): (Model?, Def?, number)
	local b = built
	local d = def
	if not visible or handsMode or b == nil or d == nil then -- [Creator] the weapon is put away in hand combat
		return nil, nil, scale
	end
	return b.model, d, scale * (d.displayScale or 1)
end

function ViewmodelController.swing(duration: number)
	if handsMode then
		return -- [Creator] the fists punch instead (ViewmodelController.punch)
	end
	swingLine = { start = now(), duration = math.max(0.25, duration * 0.8) }
	swingSide = -swingSide
	inspectLine = nil
end

local function reloadPose(t: number): CFrame
	local w = plateau(t, 0, 0.15, 0.8, 1)
	return CFrame.new(-0.05 * scale * w, -0.14 * scale * w, 0.05 * scale * w)
		* CFrame.Angles(math.rad(10 * w), math.rad(-12 * w), math.rad(-30 * w))
end

local function inspectPose(t: number): CFrame
	local w = plateau(t, 0, 0.25, 0.75, 1)
	local turn = math.sin(t * math.pi) -- one smooth turn out and back
	return CFrame.new(-0.42 * scale * w, 0.1 * scale * w, 0.12 * scale * w)
		* CFrame.Angles(math.rad(12 * w), math.rad(-65 * turn), math.rad(-38 * w))
end

local function swingPose(t: number): CFrame
	local side = swingSide
	local wind = ramp(t, 0, 0.25)
	local slash = ramp(t, 0.22, 0.55)
	local back = ramp(t, 0.6, 1)
	local yaw = (35 * wind - 95 * slash) * (1 - back) * side
	local pitch = (18 * wind - 40 * slash) * (1 - back)
	local roll = (-20 * wind + 55 * slash) * (1 - back) * side
	return CFrame.new(-0.35 * scale * slash * (1 - back) * side, 0.1 * scale * wind * (1 - back), -0.25 * scale * slash * (1 - back))
		* CFrame.Angles(math.rad(pitch), math.rad(yaw), math.rad(roll))
end

local function setMotor(name: string, transform: CFrame)
	local b = built
	local motor = if b then b.motors[name] else nil
	if motor then
		motor.Transform = transform
	end
end

-- Animates Mag / Bolt / Slide / Pump. Returns where the left hand should go instead of Support.
local function animateParts(): Vector3?
	local b = built
	local d = def
	if b == nil or d == nil then
		return nil
	end
	local leftOverride: Vector3? = nil
	local mag = b.parts.Mag
	-- Reload: mag out, swap, mag in, then rack.
	local rt = progress(reloadLine)
	if rt and mag then
		local out = ramp(rt, 0.16, 0.34)
		local back = ramp(rt, 0.48, 0.68)
		local drop = out * (1 - back)
		setMotor("Mag", CFrame.new(0, -1.05 * scale * drop, 0.12 * scale * drop) * CFrame.Angles(math.rad(-22 * drop), 0, 0))
		local hidden = rt > 0.34 and rt < 0.48
		mag.LocalTransparencyModifier = if hidden then 1 else 0
		for _, piece in mag:GetChildren() do
			if piece:IsA("BasePart") then
				piece.LocalTransparencyModifier = mag.LocalTransparencyModifier
			end
		end
		local handOnMag = plateau(rt, 0.08, 0.17, 0.66, 0.78)
		if handOnMag > 0 then
			local magBottom = (mag.CFrame * CFrame.new(0, -mag.Size.Y * 0.3, 0)).Position
			local support = if b.sockets.Support then b.sockets.Support.WorldPosition else magBottom
			-- While the mag is out of sight the hand dips below frame to "fetch" the new one.
			local fetch = plateau(rt, 0.3, 0.38, 0.44, 0.52)
			local camera = workspace.CurrentCamera
			local down = if camera then -camera.CFrame.UpVector else Vector3.yAxis * -1
			local target = magBottom + down * (0.9 * scale * fetch)
			leftOverride = support:Lerp(target, handOnMag)
		end
		local rack = plateau(rt, 0.76, 0.8, 0.84, 0.9)
		setMotor("Bolt", CFrame.new(0, 0, 0.26 * scale * rack))
		setMotor("Slide", CFrame.new(0, 0, 0.22 * scale * rack))
		setMotor("Pump", CFrame.new(0, 0, 0.32 * scale * rack))
		if rt > 0.2 and not reloadSounds.out then
			reloadSounds.out = true
			Sfx.play("MagOut")
		end
		if rt > 0.62 and not reloadSounds.inn then
			reloadSounds.inn = true
			Sfx.play("MagIn")
		end
		if rt > 0.78 and not reloadSounds.rack then
			reloadSounds.rack = true
			Sfx.play("Equip")
		end
		return leftOverride
	end
	if mag then
		mag.LocalTransparencyModifier = 0
		for _, piece in mag:GetChildren() do
			if piece:IsA("BasePart") then
				piece.LocalTransparencyModifier = 0
			end
		end
	end
	setMotor("Mag", CFrame.identity)
	-- Firing: bolt or slide kicks back, the pump cycles.
	local at = progress(actionLine)
	local kick = if at then math.sin(at * math.pi) else 0
	if d.fireMode == "Pump" then
		setMotor("Pump", CFrame.new(0, 0, 0.34 * scale * kick))
		setMotor("Bolt", CFrame.identity)
	else
		setMotor("Bolt", CFrame.new(0, 0, 0.24 * scale * kick))
		setMotor("Slide", CFrame.new(0, 0, 0.2 * scale * kick))
		setMotor("Pump", CFrame.identity)
	end
	return nil
end

-- [Creator] Hand combat --------------------------------------------------------------------------

-- Glowing plate on the front of each fist; the right one carries the hand-round flash light.
local function ensureKnuckles()
	local rootModel = root
	if rootModel == nil then
		return
	end
	for _, side in HAND_SIDES do
		local knuckle = knuckles[side]
		if knuckle == nil or knuckle.Parent ~= rootModel then
			knuckle = Instance.new("Part")
			knuckle.Name = side .. "Knuckle"
			knuckle.Material = Enum.Material.Neon
			knuckle.Size = Vector3.one * 0.05
			knuckle.Transparency = 1
			cosmetic(knuckle)
			knuckle.Parent = rootModel
			knuckles[side] = knuckle
			if side == "Right" then
				local light = Instance.new("PointLight")
				light.Range = 6
				light.Shadows = false
				light.Enabled = false
				light.Parent = knuckle
				knuckleLight = light
			end
		end
	end
end

-- Hides the weapon and shows both fists (on), or puts the weapon back with a short draw (off).
-- `style` colours the arms (HandCombatController passes CreatorConfig.HandCombat colours).
function ViewmodelController.setHandsMode(on: boolean, style: HandsStyle?)
	if style then
		handsStyle = style
	end
	if on == handsMode then
		if on then
			applyHandsColors()
		end
		return
	end
	handsMode = on
	table.clear(handLines)
	table.clear(handKinds)
	table.clear(handFlashAt)
	table.clear(handMuzzles)
	lastCamera = nil
	local b = built
	if on then
		ensureKnuckles()
		aimAlpha = 0
		inspectLine = nil
		swingLine = nil
		if b then
			b.model.Parent = nil
		end
		applyHandsColors()
		return
	end
	for _, knuckle in knuckles do
		knuckle.Transparency = 1
	end
	local light = knuckleLight
	if light then
		light.Enabled = false
	end
	for _, a in { rightArm, leftArm } do
		if a then
			a.sleeve.Color = Config.Viewmodel.SleeveColor
		end
	end
	recolorArms()
	local rootModel = root
	local d = def
	if b and rootModel then
		b.model.Parent = rootModel
		if d then
			-- The weapon comes back up like a fresh draw.
			local delay = Config.CombatCore.EquipDelay[d.category] or Config.CombatCore.EquipDelayDefault
			equipLine = { start = now(), duration = math.max(0.15, math.min(d.equipSeconds, delay)) }
		end
	else
		setArmVisible(rightArm, false)
		setArmVisible(leftArm, false)
	end
end

function ViewmodelController.handsMode(): boolean
	return handsMode
end

-- One punch on one arm (jab, cross or uppercut) over `duration` seconds.
function ViewmodelController.punch(side: HandSide, kind: PunchKind, duration: number)
	if not handsMode then
		return
	end
	handLines[side] = { start = now(), duration = math.max(0.08, duration) }
	handKinds[side] = kind
end

-- A hand round: a palm push and recoil plus a knuckle flash. A punch already playing on that arm keeps
-- its pose (only the flash shows).
function ViewmodelController.handShot(side: HandSide)
	if not handsMode then
		return
	end
	local t = now()
	handFlashAt[side] = t
	if handKinds[side] ~= "Shot" and progress(handLines[side]) ~= nil then
		return
	end
	handLines[side] = { start = t, duration = HAND_SHOT_SECONDS }
	handKinds[side] = "Shot"
end

-- World CFrame of a palm as posed this frame (LookVector along the view), or nil when the fists
-- are not shown. Right palm by default.
function ViewmodelController.handMuzzle(side: HandSide?): CFrame?
	if not handsMode or not visible then
		return nil
	end
	return handMuzzles[side or "Right"]
end

-- Camera-space fist position, forearm direction and knuckle glow (0..1) for one arm this frame.
local function handPose(side: HandSide): (Vector3, Vector3, number)
	local sign = if side == "Left" then -1 else 1
	local guard = Vector3.new(0.38 * sign, -0.41, -0.97)
	local guardDir = Vector3.new(0.5 * sign, -0.85, 0.55)
	local flash = 0
	local flashAt = handFlashAt[side]
	if flashAt then
		flash = math.max(0, 1 - (now() - flashAt) / HAND_FLASH_SECONDS)
		if flash <= 0 then
			handFlashAt[side] = nil
		end
	end
	local t = progress(handLines[side])
	if t == nil then
		handLines[side] = nil
		handKinds[side] = nil
		return guard, guardDir, flash
	end
	local kind = handKinds[side]
	local strikePos: Vector3
	local strikeDir: Vector3
	local dipPos = guard
	local strike = 0
	local dip = 0
	if kind == "Uppercut" then
		-- Drops low, then drives up through the centre.
		dipPos = Vector3.new(0.32 * sign, -0.66, -0.92)
		strikePos = Vector3.new(0.05 * sign, -0.02, -1.35)
		strikeDir = Vector3.new(0.2 * sign, -1, 0.35)
		dip = plateau(t, 0, 0.2, 0.28, 0.45)
		strike = ramp(t, 0.28, 0.55) * (1 - ramp(t, 0.68, 1))
	elseif kind == "Cross" then
		strikePos = Vector3.new(0.04 * sign, -0.2, -1.8)
		strikeDir = Vector3.new(0.3 * sign, -0.45, 1)
		strike = ramp(t, 0.05, 0.38) * (1 - ramp(t, 0.5, 1))
	elseif kind == "Jab" then
		strikePos = Vector3.new(0.07 * sign, -0.22, -1.7)
		strikeDir = Vector3.new(0.3 * sign, -0.45, 1)
		strike = ramp(t, 0, 0.3) * (1 - ramp(t, 0.45, 1))
	else
		-- Hand round: the open palm pushes forward and kicks back.
		strikePos = Vector3.new(0.3 * sign, -0.3, -1.25)
		strikeDir = Vector3.new(0.4 * sign, -0.6, 1)
		strike = ramp(t, 0, 0.18) * (1 - ramp(t, 0.18, 1))
	end
	local pos = guard:Lerp(dipPos, dip):Lerp(strikePos, strike)
	local dir = guardDir:Lerp(strikeDir, math.max(strike, dip * 0.5))
	return pos, dir, math.max(strike, flash)
end

-- Fists in place of the weapon: guard pose with sway, walk bob and a sprint drop, punch timelines per
-- arm, glowing knuckles, and the palm frames handMuzzle() returns. No recoil springs, no ADS.
local function stepHands(dt: number, ctx: Context, camCF: CFrame)
	aimAlpha = 0
	sprintAlpha += ((if ctx.sprinting then 1 else 0) - sprintAlpha) * (1 - math.exp(-dt * 10))
	if lastCamera then
		local delta = lastCamera:ToObjectSpace(camCF)
		local rx, ry = delta:ToEulerAnglesYXZ()
		sway.vel += Vector3.new(-rx, -ry, 0) * 130 * Config.Viewmodel.SwayAmount
	end
	lastCamera = camCF
	stepSpring(sway, dt)
	local moving = if ctx.grounded then ctx.moveSpeed else 0
	bobClock += dt * (3 + 4.5 * moving * (1 + sprintAlpha * 0.35))
	local bobAmount = Config.Viewmodel.BobAmount * moving * scale
	local breathe = math.sin(os.clock() * 1.6) * 0.012 * scale
	local bob = CFrame.new(math.cos(bobClock) * 0.03 * bobAmount, math.sin(bobClock * 2) * 0.025 * bobAmount + breathe, 0)
	local sprint = CFrame.identity:Lerp(CFrame.new(0, -0.22, 0.08) * CFrame.Angles(math.rad(-22), 0, 0), smooth(sprintAlpha))
	local swayCF = CFrame.new(sway.pos.Y * 0.08 * scale, -sway.pos.X * 0.06 * scale, 0)
		* CFrame.Angles(sway.pos.X * 0.35, sway.pos.Y * 0.35, sway.pos.Y * 0.15)
	local frame = camCF * sprint * bob * swayCF
	local handSize = Config.Viewmodel.HandSize * scale
	local strongest = 0
	for _, side in HAND_SIDES do
		local arm = if side == "Left" then leftArm else rightArm
		if arm then
			local localPos, dir, glow = handPose(side)
			setArmVisible(arm, true)
			placeArm(arm, frame, dir, frame:PointToWorldSpace(localPos), HANDS_REACH)
			local palm = arm.hand.CFrame * CFrame.new(0, 0, -handSize * 0.5)
			handMuzzles[side] = CFrame.new(palm.Position) * camCF.Rotation
			local knuckle = knuckles[side]
			if knuckle then
				knuckle.Size = Vector3.new(handSize * 0.92, handSize * 0.42, 0.03 * scale)
				knuckle.CFrame = palm * CFrame.new(0, 0, -knuckle.Size.Z * 0.5)
				knuckle.Transparency = 0.55 * (1 - glow)
			end
		end
	end
	local rightFlashAt = handFlashAt.Right
	if rightFlashAt then
		strongest = math.max(0, 1 - (now() - rightFlashAt) / HAND_FLASH_SECONDS)
	end
	local light = knuckleLight
	if light then
		light.Enabled = strongest > 0.05
		light.Brightness = 3 * strongest
	end
end

function ViewmodelController.step(dt: number, ctx: Context)
	local camera = workspace.CurrentCamera
	-- [Creator] Hand combat: fists instead of the weapon (setHandsMode unparented the weapon model).
	if handsMode then
		if visible and camera then
			stepHands(math.min(dt, 1 / 20), ctx, camera.CFrame)
		end
		return
	end
	local b = built
	local d = def
	if not visible or camera == nil or b == nil or d == nil then
		return
	end
	dt = math.min(dt, 1 / 20)
	local camCF = camera.CFrame
	local melee = d.fireMode == "Melee"

	-- Blends
	local aimTarget = if ctx.aiming and not melee and reloadLine == nil then 1 else 0
	aimAlpha += (aimTarget - aimAlpha) * (1 - math.exp(-dt * 4 / math.max(0.05, d.adsSeconds)))
	local sprintTarget = if ctx.sprinting then 1 else 0
	sprintAlpha += (sprintTarget - sprintAlpha) * (1 - math.exp(-dt * 10))

	-- Mouse sway: the weapon lags behind camera turns.
	if lastCamera then
		local delta = lastCamera:ToObjectSpace(camCF)
		local rx, ry = delta:ToEulerAnglesYXZ()
		local amount = Config.Viewmodel.SwayAmount * (1 - aimAlpha * 0.85)
		sway.vel += Vector3.new(-rx, -ry, 0) * 130 * amount
	end
	lastCamera = camCF
	stepSpring(sway, dt)
	stepSpring(recoilPos, dt)
	stepSpring(recoilRot, dt)

	-- Hip and ADS. Hip points the barrel at what the crosshair is on; ADS lines the Sight socket up
	-- with the screen centre, the barrel parallel to the view (identity rotation).
	local nudge: Vector3 = if melee then Config.Viewmodel.MeleeNudge else Config.Viewmodel.HipNudge
	local hipPos = d.hipOffset * scale + nudge
	local muzzleSocket = b.sockets.Muzzle
	local hip: CFrame
	if melee then
		hip = CFrame.new(hipPos)
	elseif muzzleSocket then
		convergeInverse += (1 / crosshairDistance(camCF) - convergeInverse) * (1 - math.exp(-dt * 10))
		hip = hipAimed(hipPos, muzzleSocket.Position, 1 / convergeInverse)
	else
		hip = CFrame.new(hipPos) * CFrame.Angles(0, math.rad(Config.Viewmodel.HipYawDegrees), 0)
	end
	local pose = hip
	local sight = b.sockets.Sight
	if sight and not melee then
		local s = sight.Position
		local ads = CFrame.new(-s.X, -s.Y, -d.adsDistance * scale - s.Z)
		pose = hip:Lerp(ads, smooth(aimAlpha))
	end

	-- Walk bob and idle breathing.
	local moving = if ctx.grounded then ctx.moveSpeed else 0
	bobClock += dt * (3 + 4.5 * moving * (1 + sprintAlpha * 0.35))
	local bobAmount = Config.Viewmodel.BobAmount * moving * (1 - aimAlpha * 0.85) * scale
	local breathe = math.sin(os.clock() * 1.6) * 0.012 * scale * (1 - aimAlpha * 0.7)
	local bob = CFrame.new(math.cos(bobClock) * 0.03 * bobAmount, math.sin(bobClock * 2) * 0.025 * bobAmount + breathe, 0)

	-- Sprint: weapon rolls across the chest.
	local sprintPose = CFrame.new(-0.25 * scale, -0.3 * scale, 0.2 * scale) * CFrame.Angles(math.rad(-18), math.rad(38), math.rad(18))
	if melee then
		sprintPose = CFrame.new(0, -0.25 * scale, 0.1 * scale) * CFrame.Angles(math.rad(-25), 0, 0)
	end
	local sprint = CFrame.identity:Lerp(sprintPose, smooth(sprintAlpha))

	-- Equip: rises from below.
	local equip = CFrame.identity
	local et = progress(equipLine)
	if et then
		local e = easeOutBack(math.clamp(et, 0, 1))
		local k = 1 - e
		equip = CFrame.new(0.1 * scale * k, -1.2 * scale * k, 0.35 * scale * k) * CFrame.Angles(math.rad(-60 * k), math.rad(10 * k), math.rad(20 * k))
	end

	local actionPose = CFrame.identity
	local rt = progress(reloadLine)
	if rt then
		actionPose = reloadPose(rt)
	end
	local it = progress(inspectLine)
	if it then
		actionPose = actionPose * inspectPose(it)
	end
	local st = progress(swingLine)
	if st then
		actionPose = actionPose * swingPose(st)
	end

	local swayCF = CFrame.new(sway.pos.Y * 0.08 * scale, -sway.pos.X * 0.06 * scale, 0) * CFrame.Angles(sway.pos.X * 0.35, sway.pos.Y * 0.35, sway.pos.Y * 0.15)
	local recoil = CFrame.new(recoilPos.pos) * CFrame.Angles(math.rad(recoilRot.pos.X), math.rad(recoilRot.pos.Y), math.rad(recoilRot.pos.Z))

	local handleCF = camCF * pose * sprint * bob * equip * swayCF * actionPose * recoil
	local clipPose = powerPose
	if clipPose and powerWeight > 0 then
		handleCF = handleCF:Lerp(camCF * CFrame.new(clipPose.Position * scale) * clipPose.Rotation, powerWeight)
	end
	poseHandle = handleCF
	-- Scoped weapons: at full ADS the scope overlay takes over, so park the model out of view.
	if d.scope and aimAlpha > 0.92 then
		handleCF = camCF * CFrame.new(0, -50, 0)
	end
	b.handle.CFrame = handleCF

	local leftOverride = animateParts()

	-- Arms
	local right = rightArm
	local left = leftArm
	local grip = b.sockets.Grip
	if right and grip then
		setArmVisible(right, true)
		placeArm(right, camCF, Config.Viewmodel.RightForearm, grip.WorldPosition)
	end
	if left then
		local target: Vector3? = leftOverride
		if target == nil then
			local pump = b.parts.Pump
			local offset = supportOnPump
			if pump and offset then
				target = (pump.CFrame * offset).Position
			elseif b.sockets.Support then
				-- Support is a point on the handguard's underside (contract), so the hand sits just below it.
				target = b.sockets.Support.WorldPosition - b.handle.CFrame.UpVector * (Config.Viewmodel.HandSize * scale * 0.5)
			end
		end
		local useLeft = target ~= nil and not melee and (sprintAlpha < 0.6 or leftOverride ~= nil)
		setArmVisible(left, useLeft)
		if useLeft and target then
			placeArm(left, camCF, Config.Viewmodel.LeftForearm, target)
		end
	end
end

function ViewmodelController.init()
	local model = Instance.new("Model")
	model.Name = "BlacklineViewmodel"
	root = model
	rightArm = newArm(model, "Right")
	leftArm = newArm(model, "Left")
end

function ViewmodelController.start()
	player:GetPropertyChangedSignal("Team"):Connect(recolorArms)
	player.CharacterAdded:Connect(function()
		task.delay(0.5, recolorArms)
	end)
	UserInputService.WindowFocused:Connect(function()
		lastCamera = nil
	end)
end

return ViewmodelController
