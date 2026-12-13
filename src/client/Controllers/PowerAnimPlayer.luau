--!strict
-- Plays the authored melee power clips (docs/blackline/SKILLS_V2.md) on every client, for every
-- caster (players and bots). Clips: ReplicatedStorage.CrosswireShared.Weapons.AnimData.<powerId>,
-- generated from blackline/assets/anim/<id>/<id>.anim.json by tools/blackline/anim2luau.mjs. A power
-- with no clip plays no body animation (the effects and the camera still play).
--
-- Timing: the clip starts when the windup does (PowerFx "windup"; the local caster predicts it on the
-- press and is re-timed when the server answers) and is time-warped so its Impact cue lands exactly
-- at the server's impact time (PowerFx carries it in server time):
--   clip time = segC + (t - segT) * (Impact - segC) / (impactT - segT)   before the impact
--             = Impact + (t - impactT)                                  after it (authored speed)
-- (segT, segC) is where the last re-time happened (0, 0 at the start), so a re-time never jumps.
-- Hit-stop (hitStop) freezes the clip clock for a few frames.
--
-- Layers, per character, blended in and out over Powers.Anim.BlendSeconds (and on a cancel):
--   * body: Motor6D.Transform of the 15 R15 joints, lerped from this frame's pose (animator +
--     crouch) toward the clip by the weight. CharacterRigController calls undo() before its crouch
--     pass and apply() after it (PreSimulation), so the crouch offsets and these never fight: undo()
--     puts back exactly what was there before our write when nothing rewrote the joint since. A
--     crouched player (HipHeight really lowered) gets the clip's LowerTorso lifted by the crouch
--     drop, so the clip's feet stay on the floor; a crouched bot (lowered at its Root joint) is
--     simply replaced by the clip pose.
--   * weapon: CharacterRigController.step blends BlacklineHold.C0 toward the clip's weapon track
--     (holdC0). The IK hands follow the weapon.
--   * first person: the local caster's viewmodel follows the clip's fp.grip track
--     (ViewmodelController.setPowerPose).
--   * stagger (stagger): a hit character leans away from the impact and pops up a little, additive.
-- Weapon motion (weaponMotion, Powers.WeaponMotion): the baton's Shaft_Inner and Coil slide out on
-- equip (world weapon and viewmodel) and follow the clip's part track; a weapon's glow part flares
-- through its power's windup and fades after the impact.
-- Cleanup: a layer ends on death, when the character leaves the tree, when the caster puts the melee
-- away mid-clip (fade out), and when the clip ends.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Powers = require(Shared.Weapons.Powers)
local ViewmodelController = require(script.Parent.ViewmodelController)

type PowerDef = Powers.PowerDef

type Clip = {
	id: string,
	duration: number,
	impact: number,
	times: { number },
	joints: { [string]: { CFrame } },
	weapon: { CFrame }?,
	parts: { [string]: { Vector3 } }?,
	fpGrip: { CFrame }?,
}

type Layer = {
	character: Model,
	humanoid: Humanoid?,
	root: BasePart?,
	isMine: boolean,
	isBot: boolean,
	motors: { [string]: Motor6D | false },
	base: { [Motor6D]: CFrame },
	written: { [Motor6D]: CFrame },
	-- clip
	power: PowerDef?,
	clip: Clip?,
	started: number,
	paused: number,
	pauseUntil: number,
	segT: number,
	segC: number,
	impactT: number,
	cancelAt: number?,
	predictedUntil: number?, -- a predicted clip the server has not confirmed by then is cancelled
	weaponId: any,
	weight: number,
	index: number,
	frac: number,
	clipTime: number,
	-- stagger
	staggerAt: number?,
	staggerAxis: Vector3,
	staggerUp: number,
}

type MotionState = { equipAt: number, last: { [string]: Vector3 }, glow: number }

local PowerAnimPlayer = {}

local player = Players.LocalPlayer
local Anim = Powers.Anim
local Feel = Powers.Feel

local JOINT_PART: { [string]: string } = {
	Root = "LowerTorso",
	Waist = "UpperTorso",
	Neck = "Head",
	RightShoulder = "RightUpperArm",
	RightElbow = "RightLowerArm",
	RightWrist = "RightHand",
	LeftShoulder = "LeftUpperArm",
	LeftElbow = "LeftLowerArm",
	LeftWrist = "LeftHand",
	RightHip = "RightUpperLeg",
	RightKnee = "RightLowerLeg",
	RightAnkle = "RightFoot",
	LeftHip = "LeftUpperLeg",
	LeftKnee = "LeftLowerLeg",
	LeftAnkle = "LeftFoot",
}

local layers: { [Model]: Layer } = {}
local clips: { [string]: Clip | false } = {}
local motionStates: { [Instance]: MotionState } = setmetatable({}, { __mode = "k" }) :: any
local baseColors: { [BasePart]: Color3 } = setmetatable({}, { __mode = "k" }) :: any

----------------------------------------------------------------------------------------------
-- Clips
----------------------------------------------------------------------------------------------

local function cframes(values: any, count: number): { CFrame }?
	if typeof(values) ~= "table" or #values < count * 7 then
		return nil
	end
	local out: { CFrame } = table.create(count)
	for i = 0, count - 1 do
		local k = i * 7
		out[i + 1] = CFrame.new(values[k + 1], values[k + 2], values[k + 3], values[k + 4], values[k + 5], values[k + 6], values[k + 7])
	end
	return out
end

local function vectors(values: any, count: number): { Vector3 }?
	if typeof(values) ~= "table" or #values < count * 3 then
		return nil
	end
	local out: { Vector3 } = table.create(count)
	for i = 0, count - 1 do
		local k = i * 3
		out[i + 1] = Vector3.new(values[k + 1], values[k + 2], values[k + 3])
	end
	return out
end

-- The clip for a power (cached), or nil when there is none / it is malformed.
local function clipFor(powerId: string): Clip?
	local cached = clips[powerId]
	if cached ~= nil then
		return if cached then cached else nil
	end
	clips[powerId] = false
	local folder = Shared.Weapons:FindFirstChild("AnimData")
	local module = if folder then folder:FindFirstChild(powerId) else nil
	if module == nil or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, data = pcall(require, module)
	if not ok or typeof(data) ~= "table" or typeof(data.times) ~= "table" or #data.times < 2 then
		warn("[Blackline] power clip unreadable:", powerId, if ok then "" else data)
		return nil
	end
	local count = #data.times
	local joints: { [string]: { CFrame } } = {}
	if typeof(data.joints) == "table" then
		for name, values in data.joints do
			if typeof(name) == "string" and JOINT_PART[name] then
				local track = cframes(values, count)
				if track then
					joints[name] = track
				end
			end
		end
	end
	local parts: { [string]: { Vector3 } }? = nil
	if typeof(data.parts) == "table" then
		local found: { [string]: { Vector3 } } = {}
		for name, values in data.parts do
			local track = vectors(values, count)
			if typeof(name) == "string" and track then
				found[name] = track
			end
		end
		parts = found
	end
	local cues = if typeof(data.cues) == "table" then data.cues else {}
	local duration = if typeof(data.duration) == "number" and data.duration > 0 then data.duration else data.times[count]
	local impact = if typeof(cues.Impact) == "number" then cues.Impact else duration * 0.3
	local clip: Clip = {
		id = powerId,
		duration = duration,
		impact = math.clamp(impact, 0.01, duration),
		times = data.times,
		joints = joints,
		weapon = cframes(data.weapon, count),
		parts = parts,
		fpGrip = if typeof(data.fp) == "table" then cframes(data.fp.grip, count) else nil,
	}
	clips[powerId] = clip
	return clip
end

-- Sample index (1-based) and blend fraction for clip time `c`.
local function locate(times: { number }, c: number): (number, number)
	local n = #times
	if c <= times[1] then
		return 1, 0
	end
	if c >= times[n] then
		return n - 1, 1
	end
	local lo, hi = 1, n
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if times[mid] <= c then
			lo = mid
		else
			hi = mid
		end
	end
	local span = times[lo + 1] - times[lo]
	return lo, if span > 1e-6 then (c - times[lo]) / span else 0
end

local function sampleCF(track: { CFrame }, index: number, frac: number): CFrame
	return track[index]:Lerp(track[index + 1], frac)
end

local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

----------------------------------------------------------------------------------------------
-- Layers
----------------------------------------------------------------------------------------------

local function near(a: CFrame, b: CFrame): boolean
	return (a.Position - b.Position).Magnitude < 1e-4 and (a.LookVector - b.LookVector).Magnitude < 1e-4 and (a.UpVector - b.UpVector).Magnitude < 1e-4
end

local function layerOf(character: Model): Layer
	local layer = layers[character]
	if layer == nil then
		local root = character:FindFirstChild("HumanoidRootPart")
		layer = {
			character = character,
			humanoid = character:FindFirstChildOfClass("Humanoid"),
			root = if root and root:IsA("BasePart") then root else nil,
			isMine = character == player.Character,
			isBot = character:GetAttribute("CrosswireBot") ~= nil,
			motors = {},
			base = {},
			written = {},
			power = nil,
			clip = nil,
			started = 0,
			paused = 0,
			pauseUntil = 0,
			segT = 0,
			segC = 0,
			impactT = 0,
			cancelAt = nil,
			predictedUntil = nil,
			weaponId = nil,
			weight = 0,
			index = 1,
			frac = 0,
			clipTime = 0,
			staggerAt = nil,
			staggerAxis = Vector3.xAxis,
			staggerUp = 0,
		}
		layers[character] = layer
	end
	return layer :: Layer
end

local function motorOf(layer: Layer, name: string): Motor6D?
	local cached = layer.motors[name]
	if cached ~= nil then
		return if cached and cached.Parent then cached else nil
	end
	local part = layer.character:FindFirstChild(JOINT_PART[name] or "")
	local motor = if part then part:FindFirstChild(name) else nil
	if motor and motor:IsA("Motor6D") then
		layer.motors[name] = motor
		return motor
	end
	layer.motors[name] = false
	return nil
end

-- Puts back what each joint had before our write (only when nothing rewrote it since).
local function restore(layer: Layer)
	for motor, written in layer.written do
		local base = layer.base[motor]
		if base and motor.Parent and near(motor.Transform, written) then
			motor.Transform = base
		end
	end
	table.clear(layer.written)
	table.clear(layer.base)
end

local function weaponIdOf(character: Model): any
	local weapon = character:FindFirstChild("BlacklineWorldWeapon")
	return if weapon then weapon:GetAttribute("WeaponId") else nil
end

local function elapsed(layer: Layer): number
	return os.clock() - layer.started - layer.paused
end

local function clipTimeAt(layer: Layer, clip: Clip, t: number): number
	if t < layer.impactT then
		local span = math.max(layer.impactT - layer.segT, 1e-3)
		return layer.segC + (t - layer.segT) * (clip.impact - layer.segC) / span
	end
	return clip.impact + (t - layer.impactT)
end

-- Starts (or re-times) the clip of `powerId` on `character`. `impactIn` = seconds from now to the
-- server's impact. `predicted` marks the local caster's press before the server answered.
local function begin(character: Model, power: PowerDef, impactIn: number, predicted: boolean)
	local clip = clipFor(power.id)
	if clip == nil then
		return
	end
	local layer = layerOf(character)
	local now = os.clock()
	impactIn = math.clamp(impactIn, 0.05, math.max(power.windup, 0.05) + 0.25)
	local current = layer.clip
	if current and layer.power == power and layer.cancelAt == nil and not predicted and layer.predictedUntil ~= nil then
		-- The server confirmed our predicted press: land the impact on its time, from here on. A
		-- confirmation that arrives after the predicted impact (high ping) keeps the clip as it is
		-- (restarting it would play the strike twice).
		local t = elapsed(layer)
		local c = clipTimeAt(layer, current, t)
		if c < current.impact - 1e-3 then
			layer.segT = t
			layer.segC = c
			layer.impactT = t + impactIn
		end
		layer.predictedUntil = nil
		return
	end
	layer.power = power
	layer.clip = clip
	layer.started = now
	layer.paused = 0
	layer.pauseUntil = 0
	layer.segT = 0
	layer.segC = 0
	layer.impactT = impactIn
	layer.cancelAt = nil
	layer.predictedUntil = if predicted then now + impactIn + 0.5 else nil
	layer.weaponId = weaponIdOf(character)
	layer.weight = 0
	layer.index = 1
	layer.frac = 0
	layer.clipTime = 0
end

-- PowerFx "windup" for any caster (players and bots).
function PowerAnimPlayer.play(character: Model, powerId: string, impactIn: number)
	local power = Powers.get(powerId)
	if power and character.Parent then
		begin(character, power, impactIn, false)
	end
end

-- The local caster's press, before the server answers (re-timed by play, cancelled if it never does).
function PowerAnimPlayer.predict(powerId: string)
	local power = Powers.get(powerId)
	local character = player.Character
	if power and character then
		begin(character, power, power.windup, true)
	end
end

-- Clips that are not melee powers (the creator Building Slash swing, CreatorConfig.Slash.SwingClip):
-- a stand-in PowerDef per clip id, with the clip's own Impact cue as its windup.
local looseDefs: { [string]: PowerDef } = {}

local function looseDef(clipId: string): PowerDef?
	local def = looseDefs[clipId]
	if def then
		return def
	end
	local clip = clipFor(clipId)
	if clip == nil then
		return nil
	end
	local made = ({ id = clipId, windup = clip.impact } :: any) :: PowerDef
	looseDefs[clipId] = made
	return made
end

-- Seconds from the start of `clipId` to its Impact cue (nil: no such clip).
function PowerAnimPlayer.clipImpact(clipId: string): number?
	local clip = clipFor(clipId)
	return if clip then clip.impact else nil
end

-- Plays a non-power clip on `character` with the same layers, re-timing and hit-stop as a power.
-- `predicted`: the local player's own press before the server answered (cancelled if it never does).
function PowerAnimPlayer.playClip(character: Model, clipId: string, impactIn: number, predicted: boolean?)
	local def = looseDef(clipId)
	if def and character.Parent then
		begin(character, def, impactIn, predicted == true)
	end
end

-- Fades the clip out (the windup was called off, the melee was put away).
function PowerAnimPlayer.cancel(character: Model)
	local layer = layers[character]
	if layer and layer.clip and layer.cancelAt == nil then
		layer.cancelAt = os.clock()
	end
end

-- Freezes the clip for `seconds` (hit-stop on the caster).
function PowerAnimPlayer.hitStop(character: Model, seconds: number)
	local layer = layers[character]
	if layer and layer.clip then
		layer.pauseUntil = math.max(layer.pauseUntil, os.clock() + seconds)
	end
end

-- 0..1 weight of the clip on `character` (0 = none).
function PowerAnimPlayer.weight(character: Model): number
	local layer = layers[character]
	return if layer and layer.clip then layer.weight else 0
end

-- A hit character leans away from `from` and pops up (bigger for powers that knock up).
function PowerAnimPlayer.stagger(character: Model, from: Vector3, knockUp: boolean)
	if character == player.Character then
		return -- your own body is hidden in first person; PowerCinematics moves your camera
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return
	end
	local away = root.Position - from
	away = Vector3.new(away.X, 0, away.Z)
	if away.Magnitude < 0.05 then
		away = -root.CFrame.LookVector
	end
	local localAway = root.CFrame:VectorToObjectSpace(away.Unit)
	localAway = Vector3.new(localAway.X, 0, localAway.Z)
	if localAway.Magnitude < 0.05 then
		return
	end
	local layer = layerOf(character)
	layer.staggerAt = os.clock()
	-- Rotating about up x away tips the top of the body toward `away`.
	layer.staggerAxis = Vector3.new(0, 1, 0):Cross(localAway.Unit)
	layer.staggerUp = if knockUp then Feel.KnockUpVisualStuds else Feel.KnockUpVisualStuds * 0.3
end

-- The weapon hold for `character` this frame: `base` blended toward the clip's weapon track.
function PowerAnimPlayer.holdC0(character: Model, base: CFrame): CFrame
	local layer = layers[character]
	local clip = if layer then layer.clip else nil
	if layer == nil or clip == nil or layer.weight <= 0 then
		return base
	end
	local track = clip.weapon
	if track == nil then
		return base
	end
	return base:Lerp(sampleCF(track, layer.index, layer.frac), layer.weight)
end

-- 0..1 glow of `character`'s weapon for its power `powerId`: rises through the windup to the
-- impact, fades over the next 0.35 s of clip time.
local function glowAmount(character: Model, powerId: string?): number
	local layer = layers[character]
	local clip = if layer then layer.clip else nil
	if layer == nil or clip == nil or powerId == nil or layer.power == nil or (layer.power :: PowerDef).id ~= powerId then
		return 0
	end
	local c = layer.clipTime
	local amount = if c < clip.impact then smooth(c / clip.impact) else 1 - smooth((c - clip.impact) / 0.35)
	return amount * layer.weight
end

-- The clip's part offset (weapon space) on `character` this frame, or nil.
local function clipPart(character: Model, name: string): Vector3?
	local layer = layers[character]
	local clip = if layer then layer.clip else nil
	local parts = if clip then clip.parts else nil
	local track = if parts then parts[name] else nil
	if layer == nil or track == nil or layer.weight <= 0 then
		return nil
	end
	return track[layer.index]:Lerp(track[layer.index + 1], layer.frac) * layer.weight
end

local function further(a: number, b: number): number
	return if math.abs(b) > math.abs(a) then b else a
end

-- Weapon motion on a weapon model (world weapon or viewmodel): equip slide + clip parts, glow.
-- `scale` = displayScale (world) or Config.Viewmodel.Scale * displayScale (viewmodel).
function PowerAnimPlayer.weaponMotion(character: Model?, weapon: Model, weaponId: string, scale: number)
	local motion = Powers.WeaponMotion[weaponId]
	if motion == nil then
		return
	end
	local now = os.clock()
	local state = motionStates[weapon]
	if state == nil then
		state = { equipAt = now, last = {}, glow = -1 }
		motionStates[weapon] = state
	end
	local st = state :: MotionState
	local handle = weapon:FindFirstChild("Handle")
	local slideParts = motion.slideParts
	local slide = motion.slide
	if handle and slideParts and slide then
		local k = smooth((now - st.equipAt) / math.max(motion.slideSeconds or 0.15, 0.01))
		for _, name in slideParts do
			local motor = handle:FindFirstChild(name)
			if motor and motor:IsA("Motor6D") then
				local offset = slide * k
				local fromClip = if character then clipPart(character, name) else nil
				if fromClip then
					-- Never pulls a slid-out part back in: the further of the two per axis.
					offset = Vector3.new(further(offset.X, fromClip.X), further(offset.Y, fromClip.Y), further(offset.Z, fromClip.Z))
				end
				local last = st.last[name]
				if last == nil or (last - offset).Magnitude > 1e-4 then
					st.last[name] = offset
					motor.Transform = CFrame.new(offset * scale)
				end
			end
		end
	end
	local glowName = motion.glowPart
	local glowColor = motion.glowColor
	if glowName and glowColor then
		local part = weapon:FindFirstChild(glowName)
		if part and part:IsA("BasePart") then
			local amount = if character then glowAmount(character, motion.glowPower) else 0
			if math.abs(amount - st.glow) > 0.01 then
				st.glow = amount
				local base = baseColors[part]
				if base == nil then
					base = part.Color
					baseColors[part] = base
				end
				part.Color = (base :: Color3):Lerp(glowColor, amount)
			end
		end
	end
end

----------------------------------------------------------------------------------------------
-- Per frame
----------------------------------------------------------------------------------------------

local function finishLayer(character: Model, layer: Layer)
	restore(layer)
	layers[character] = nil
end

-- RenderStep, before the camera and the viewmodel: clocks, weights, sample positions.
local function update(dt: number)
	local now = os.clock()
	local mine = player.Character
	local myPose: CFrame? = nil
	local myWeight = 0
	for character, layer in layers do
		local humanoid = layer.humanoid
		if character.Parent == nil or humanoid == nil or humanoid.Health <= 0 then
			finishLayer(character, layer)
			continue
		end
		local clip = layer.clip
		if clip then
			if now < layer.pauseUntil then
				layer.paused += dt
			end
			local predictedUntil = layer.predictedUntil
			if predictedUntil and now > predictedUntil and layer.cancelAt == nil then
				layer.cancelAt = now -- the server never confirmed the press
			end
			-- Put away mid-clip: the weapon in hand changed to one without this power.
			local id = weaponIdOf(character)
			if id ~= nil and id ~= layer.weaponId and layer.cancelAt == nil then
				local held = Powers.forWeapon(id)
				if held == nil or held ~= layer.power then
					layer.cancelAt = now
				end
			end
			local t = elapsed(layer)
			local c = clipTimeAt(layer, clip, t)
			local finishAt = layer.impactT + (clip.duration - clip.impact)
			local blend = math.max(Anim.BlendSeconds, 1e-3)
			local w = math.min(math.clamp(t / blend, 0, 1), math.clamp((finishAt - t) / blend, 0, 1))
			local cancelAt = layer.cancelAt
			if cancelAt then
				w *= math.clamp(1 - (now - cancelAt) / blend, 0, 1)
			end
			if t >= finishAt or (cancelAt and now - cancelAt >= blend) then
				layer.clip = nil
				layer.power = nil
				layer.weight = 0
			else
				layer.weight = w
				layer.clipTime = math.clamp(c, 0, clip.duration)
				layer.index, layer.frac = locate(clip.times, layer.clipTime)
				if character == mine and clip.fpGrip then
					myPose = sampleCF(clip.fpGrip :: { CFrame }, layer.index, layer.frac)
					myWeight = w
				end
			end
		end
		local staggerAt = layer.staggerAt
		if staggerAt and now - staggerAt > Feel.StaggerSeconds then
			layer.staggerAt = nil
		end
		if layer.clip == nil and layer.staggerAt == nil then
			finishLayer(character, layer)
		end
	end
	ViewmodelController.setPowerPose(myPose, myWeight)
	-- The viewmodel's weapon motion (equip slide, power glow).
	local model, def, scale = ViewmodelController.weaponModel()
	if model and def then
		PowerAnimPlayer.weaponMotion(mine, model, def.id, scale)
	end
end

-- PreSimulation, before CharacterRigController's crouch pass.
function PowerAnimPlayer.undo()
	for _, layer in layers do
		restore(layer)
	end
end

local function staggerOffset(layer: Layer, now: number): (CFrame?, CFrame?)
	local at = layer.staggerAt
	if at == nil then
		return nil, nil
	end
	local u = math.clamp((now - at) / math.max(Feel.StaggerSeconds, 1e-3), 0, 1)
	local e = if u < 0.2 then smooth(u / 0.2) else 1 - smooth((u - 0.2) / 0.8)
	local waist = CFrame.fromAxisAngle(layer.staggerAxis, math.rad(Feel.StaggerDegrees) * e)
	local root = CFrame.new(0, layer.staggerUp * e, 0) * CFrame.fromAxisAngle(layer.staggerAxis, math.rad(Feel.StaggerDegrees * 0.35) * e)
	return waist, root
end

local function write(layer: Layer, motor: Motor6D, base: CFrame, value: CFrame)
	layer.base[motor] = base
	layer.written[motor] = value
	motor.Transform = value
end

-- PreSimulation, after CharacterRigController's crouch pass. `crouchBlend(character)` is that
-- character's crouch blend (0..1).
function PowerAnimPlayer.apply(crouchBlend: (Model) -> number)
	local now = os.clock()
	local camera = workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else Vector3.zero
	for character, layer in layers do
		local root = layer.root
		if not layer.isMine and root and (root.Position - eye).Magnitude > Anim.MaxDistance then
			continue
		end
		local waistOffset, rootOffset = staggerOffset(layer, now)
		local clip = layer.clip
		local w = layer.weight
		if clip and w > 0 then
			local lift = 0
			if not layer.isBot then
				lift = Config.CombatCore.CrouchHipDrop * crouchBlend(character) * w
			end
			for name, track in clip.joints do
				local motor = motorOf(layer, name)
				if motor then
					local base = motor.Transform
					local pose = sampleCF(track, layer.index, layer.frac)
					if name == "Root" and lift > 0 then
						pose = CFrame.new(0, lift, 0) * pose
					end
					local value = base:Lerp(pose, w)
					if name == "Waist" and waistOffset then
						value *= waistOffset
					elseif name == "Root" and rootOffset then
						value *= rootOffset
					end
					write(layer, motor, base, value)
				end
			end
		elseif waistOffset and rootOffset then
			local waist = motorOf(layer, "Waist")
			if waist then
				local base = waist.Transform
				write(layer, waist, base, base * waistOffset)
			end
			local rootMotor = motorOf(layer, "Root")
			if rootMotor then
				local base = rootMotor.Transform
				write(layer, rootMotor, base, base * rootOffset)
			end
		end
	end
end

function PowerAnimPlayer.start()
	RunService:BindToRenderStep("BlacklinePowerAnim", Enum.RenderPriority.Camera.Value - 1, update)
end

return PowerAnimPlayer
