--!strict
-- [DragonV2] Dragon body animation (local only). Two drivers, picked per model:
--   * Procedural (the Studio-parts placeholder): Motor6D.Transform on BodyJoint / NeckJoint / WingLJoint /
--     WingRJoint (+ optional JawJoint, TailJoint / Tail1Joint..Tail3Joint). Locomotion (idle breathing,
--     wingbeats with a sound per downstroke, folded perch, hover) blended with a pose per move phase
--     (windup / active / recover) for every wild move and rider skill.
--   * Clips: when the model carries an Animator (AnimationController or Humanoid) and Animation children
--     (any depth) named Idle / Fly / Roar / Attack / Bite / Snatch / Breath / Dive / Tail / Wing, they play
--     instead (the rigged Tripo kits). Missing clips fall back along a chain, e.g. snatch -> Snatch, Bite,
--     Attack.
--   * Bones: when the imported Tripo mesh (ServerStorage.CrosswireCreatures.<VisualKit>) has Bones and
--     CreatureAnim has data for the kit (ash_dragon, roof_gnawer), BoneClipPlayer drives them: idle / walk
--     (speed matched to ground speed) / fly as the base loop, move clips on top, death while Defeated,
--     and a short hurt flinch when the Health attribute drops while idle (kits with a hurt clip).
--     This wins over the other two drivers.
-- Eye glow (any PointLight named EyeGlow under the model) dims on recovery and flares on windups for
-- every driver.
-- The server owns where the dragon is; this only moves joints relative to the pivot.

local DragonKit = require(script.Parent.DragonKit)
local BoneClipPlayer = require(script.Parent.BoneClipPlayer)

-- Kits with bone clip data (src/shared/CreatureAnim).
local BONE_KITS = { ash_dragon = true, roof_gnawer = true }
-- Move id -> bone clips to try in order (the first the kit has wins). One-shots unless the clip loops;
-- breath loops through the active phase. roof_gnawer has no breath or snatch clip, so it falls back to
-- roar and bite.
local BONE_MOVES: { [string]: { string } } = {
	roar = { "roar" },
	sight = { "roar" },
	spit = { "roar" },
	bomb = { "roar" },
	shove = { "roar" },
	burst = { "roar" },
	pounce = { "bite" },
	bite = { "bite" },
	tail = { "bite" },
	snatch = { "snatch", "bite" },
	breath = { "breath", "roar" },
}

local function boneMoveClip(kit: string, moveId: string): (string?, any)
	local chain = BONE_MOVES[moveId]
	if chain == nil then
		return nil, nil
	end
	for _, clip in chain do
		local info = BoneClipPlayer.clipInfo(kit, clip)
		if info then
			return clip, info
		end
	end
	return nil, nil
end
local WALK_MIN_SPEED = 1.5 -- studs/s of pivot travel before the walk loop takes over from idle

local DragonAnimator = {}

local K = DragonKit
local rad = math.rad

local JOINTS = {
	"BodyJoint",
	"NeckJoint",
	"WingLJoint",
	"WingRJoint",
	"JawJoint",
	"TailJoint",
	"Tail1Joint",
	"Tail2Joint",
	"Tail3Joint",
}
local FLYING_PHASES = {
	Pounce = true,
	Return = true,
	Riding = true,
	Landing = true,
	Defeated = true,
	Departing = true,
	Flying = true,
	Arriving = true,
	Hover = true,
	Dive = true,
	Snatch = true,
}
local CLIP_CHAIN: { [string]: { string } } = {
	idle = { "Idle" },
	fly = { "Fly", "Idle" },
	roar = { "Roar", "Attack" },
	pounce = { "Pounce", "Attack", "Bite" },
	tail = { "Tail", "TailSweep", "Attack" },
	spit = { "Spit", "Roar", "Attack" },
	shove = { "Wing", "Shove", "Attack" },
	snatch = { "Snatch", "Bite", "Attack" },
	breath = { "Breath", "Roar", "Attack" },
	bomb = { "Spit", "Roar", "Attack" },
	dive = { "Dive", "Fly" },
	dash = { "Dash", "Fly" },
	burst = { "Wing", "Burst", "Attack" },
	sight = { "Roar", "Idle" },
}

type Pose = { body: CFrame, neck: CFrame, theta: number, psi: number, tail: CFrame, jaw: CFrame, flap: boolean? }

type Rig = {
	model: Model,
	joints: { [string]: Motor6D },
	current: { [string]: CFrame },
	flapClock: number,
	lastFlap: number,
	airborne: boolean,
	airClock: number,
	moveId: string?,
	movePhase: string?,
	moveStart: number,
	moveEnds: number,
	roarUntil: number,
	animator: Animator?,
	clips: { [string]: Animation },
	tracks: { [string]: AnimationTrack },
	loop: string?,
	oneShot: AnimationTrack?,
	bones: any?, -- BoneClipPlayer
	boneKit: string?,
	boneVisual: Model?,
	boneCheckAt: number,
	boneBase: string?,
	boneMove: string?,
	lastPivot: Vector3?,
	groundSpeed: number,
	lastHealth: number?,
	hurtAt: number,
	eyeGlow: PointLight?,
	eyeCheckAt: number,
}

local rigs: { [Model]: Rig } = {}

local function findAnimator(model: Model): Animator?
	local found = model:FindFirstChildWhichIsA("Animator", true)
	return if found and found:IsA("Animator") then found else nil
end

local function collectClips(model: Model): { [string]: Animation }
	local clips: { [string]: Animation } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("Animation") and d.AnimationId ~= "" then
			clips[d.Name] = d
		end
	end
	return clips
end

function DragonAnimator.add(model: Model)
	if rigs[model] then
		return
	end
	local rig: Rig = {
		model = model,
		joints = {},
		current = {},
		flapClock = math.random(),
		lastFlap = 0,
		airborne = false,
		airClock = 0,
		moveId = nil,
		movePhase = nil,
		moveStart = 0,
		moveEnds = 0,
		roarUntil = 0,
		animator = nil,
		clips = {},
		tracks = {},
		loop = nil,
		oneShot = nil,
		bones = nil,
		boneKit = nil,
		boneVisual = nil,
		boneCheckAt = 0,
		boneBase = nil,
		boneMove = nil,
		lastPivot = nil,
		groundSpeed = 0,
		lastHealth = nil,
		hurtAt = 0,
		eyeGlow = nil,
		eyeCheckAt = 0,
	}
	for _, name in JOINTS do
		local found = model:FindFirstChild(name, true)
		if found and found:IsA("Motor6D") then
			rig.joints[name] = found
		end
	end
	rig.animator = findAnimator(model)
	if rig.animator then
		rig.clips = collectClips(model)
	end
	rigs[model] = rig
end

function DragonAnimator.remove(model: Model)
	local rig = rigs[model]
	if rig == nil then
		return
	end
	rigs[model] = nil
	if rig.bones then
		pcall(function()
			rig.bones:destroy()
		end)
		rig.bones = nil
	end
	for _, track in rig.tracks do
		pcall(function()
			track:Stop(0.1)
		end)
	end
	for name, motor in rig.joints do
		if motor.Parent then
			motor.Transform = CFrame.identity
		end
		rig.joints[name] = nil
	end
end

local function track(rig: Rig, key: string): AnimationTrack?
	local chain = CLIP_CHAIN[key] or { key }
	for _, name in chain do
		local existing = rig.tracks[name]
		if existing then
			return existing
		end
		local clip = rig.clips[name]
		if clip and rig.animator then
			local ok, loaded = pcall(function()
				return (rig.animator :: Animator):LoadAnimation(clip)
			end)
			if ok and loaded then
				rig.tracks[name] = loaded
				return loaded
			end
		end
	end
	return nil
end

local function playOneShot(rig: Rig, key: string, seconds: number?)
	if rig.animator == nil then
		return
	end
	local t = track(rig, key)
	if t == nil then
		return
	end
	if rig.oneShot and rig.oneShot ~= t then
		pcall(function()
			(rig.oneShot :: AnimationTrack):Stop(0.15)
		end)
	end
	rig.oneShot = t
	pcall(function()
		t.Looped = false
		t.Priority = Enum.AnimationPriority.Action
		t:Play(0.12)
		if seconds and seconds > 0.05 and t.Length > 0 then
			t:AdjustSpeed(math.clamp(t.Length / seconds, 0.4, 3))
		end
	end)
end

--- DragonFx "Move": moveId, phase "windup" | "active" | "recover", endsAt (server time).
function DragonAnimator.setMove(model: Model, moveId: string, phase: string, endsAt: number)
	local rig = rigs[model]
	if rig == nil then
		return
	end
	local now = K.serverNow()
	rig.moveId = moveId
	rig.movePhase = phase
	rig.moveStart = now
	rig.moveEnds = math.clamp(endsAt, now + 0.05, now + 10)
	if rig.bones then
		local clip, info = boneMoveClip(rig.boneKit :: string, moveId)
		if clip and info then
			-- Breath is held through windup + active and dropped at recover. A looping breath clip plays as
			-- it is (both kits now have a neck/head-only breath clip, so the wings keep flapping); a kit
			-- without one falls back to roar, looped at a speed that spreads one pass over the whole
			-- windup + active. Replaying it at the active phase keeps its place (a loop is not restarted).
			if info.loop or moveId == "breath" then
				if phase == "recover" then
					rig.bones:stop(clip, 0.3)
				elseif info.loop then
					rig.bones:play(clip, { fade = 0.15 })
				else
					local spec = K.skill("breath")
					local held = (tonumber(spec.windup) or 0.7) + (tonumber(spec.active) or 1.8)
					rig.bones:play(clip, {
						fade = 0.15,
						loop = true,
						speed = math.clamp(info.length / math.max(held, 0.2), 0.6, 2.5),
					})
				end
			elseif phase == "windup" or (phase == "active" and rig.boneMove ~= clip) then
				local seconds = rig.moveEnds - now + (if phase == "windup" then 0.4 else 0)
				rig.bones:play(clip, { fade = 0.12, speed = math.clamp(info.length / math.max(seconds, 0.2), 0.6, 2.5) })
			end
			rig.boneMove = if phase == "recover" then nil else clip
		end
		return
	end
	if phase == "windup" or (phase == "active" and (moveId == "dive" or moveId == "dash")) then
		playOneShot(rig, moveId, rig.moveEnds - now + (if phase == "windup" then 0.4 else 0))
	end
end

function DragonAnimator.clearMove(model: Model)
	local rig = rigs[model]
	if rig then
		rig.moveId = nil
		rig.movePhase = nil
		if rig.bones and rig.boneMove then
			rig.bones:stop(rig.boneMove, 0.3)
			rig.boneMove = nil
		end
	end
end

function DragonAnimator.roar(model: Model)
	local rig = rigs[model]
	if rig then
		rig.roarUntil = os.clock() + 1.1
		if rig.bones then
			rig.bones:play("roar", { fade = 0.12 })
			return
		end
		playOneShot(rig, "roar", 1.1)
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

local function basePose(rig: Rig, dt: number): Pose
	local model = rig.model
	local t = os.clock()
	local folded = model:GetAttribute("WingsFolded") == true
	local pose: Pose = {
		body = CFrame.new(0, 0.15 * math.sin(t * 1.6), 0),
		neck = CFrame.Angles(rad(3) * math.sin(t * 1.1), rad(6) * math.sin(t * 0.7), 0),
		theta = rad(18) + rad(3) * math.sin(t * 1.5),
		psi = rad(30),
		tail = CFrame.Angles(0, rad(10) * math.sin(t * 1.3), 0),
		jaw = CFrame.identity,
		flap = false,
	}
	if folded then
		pose.theta, pose.psi = rad(48), rad(64)
		pose.body = CFrame.new(0, -1.1, 0)
	elseif rig.airborne then
		local ridden = model:GetAttribute("Mounted") == true or model:GetAttribute("RiderId") ~= nil
		rig.flapClock += dt * (if ridden then 2.1 else 2.6)
		local s = math.sin(rig.flapClock * 2 * math.pi)
		pose.theta, pose.psi = rad(10) + rad(40) * s, rad(6)
		pose.body = CFrame.new(0, 0.35 * math.sin(rig.flapClock * 2 * math.pi + 1), 0)
		pose.flap = true
		if rig.lastFlap > 0 and s <= 0 then
			K.playSound("Wingbeat", model:GetPivot().Position, if ridden then 0.8 else 1)
		end
		rig.lastFlap = s
	end
	local phase = model:GetAttribute("Phase")
	if phase == "Recovery" or phase == "Defeated" or phase == "Claimable" then
		pose.body = CFrame.new(0, -1.5, 0) * CFrame.Angles(rad(-6), 0, rad(4) * math.sin(t * 3))
		pose.neck = CFrame.Angles(rad(-22), 0, 0)
		pose.theta, pose.psi = rad(-6), rad(40)
		pose.flap = false
	end
	-- Exposed throat: head thrown up, panting.
	local exposed = K.numberAttr(model, "ExposedUntil")
	if exposed and K.serverNow() < exposed then
		pose.neck = CFrame.Angles(rad(24) + rad(4) * math.sin(t * 9), 0, 0)
		pose.jaw = CFrame.Angles(rad(-18), 0, 0)
	end
	return pose
end

-- Pose per move phase. u = 0..1 through the phase.
local function movePose(_rig: Rig, pose: Pose, id: string, phase: string, u: number)
	local t = os.clock()
	local jitter = math.sin(t * 30) * rad(2)
	if phase == "windup" then
		if id == "pounce" or id == "snatch" then
			pose.body = CFrame.new(0, -1.3 * u, 0.5 * u) * CFrame.Angles(rad(-14) * u, 0, 0)
			pose.theta, pose.psi = rad(38) + jitter * 2, rad(4)
			pose.neck = CFrame.Angles(rad(-8), 0, 0)
		elseif id == "tail" then
			pose.body = CFrame.Angles(0, rad(28) * u, rad(-4) * u)
			pose.tail = CFrame.Angles(0, rad(40) * u, 0)
			pose.neck = CFrame.Angles(0, rad(-20) * u, 0)
		elseif id == "spit" or id == "bomb" or id == "breath" then
			pose.neck = CFrame.Angles(rad(30) * u + jitter, 0, 0)
			pose.body = CFrame.new(0, 0.6 * u, 0) * CFrame.Angles(rad(8) * u, 0, 0)
			pose.jaw = CFrame.Angles(rad(-10) * u, 0, 0)
		elseif id == "shove" or id == "burst" then
			pose.theta, pose.psi = rad(62) + jitter, rad(-8)
			pose.body = CFrame.new(0, 0.5 * u, 0) * CFrame.Angles(rad(6) * u, 0, 0)
			pose.flap = false
		elseif id == "dive" then
			pose.theta, pose.psi = rad(55), rad(10)
			pose.neck = CFrame.Angles(rad(-18) * u, 0, 0)
			pose.flap = false
		elseif id == "sight" then
			pose.neck = CFrame.Angles(rad(18) * u, math.sin(t * 2) * rad(25), 0)
		end
	elseif phase == "active" then
		if id == "pounce" then
			pose.body = CFrame.Angles(rad(-20), 0, 0)
			pose.theta, pose.psi = rad(50), rad(20)
			pose.flap = false
		elseif id == "tail" then
			pose.body = CFrame.Angles(0, rad(28) - rad(70) * math.min(u * 1.4, 1), 0)
			pose.tail = CFrame.Angles(0, rad(40) - rad(100) * math.min(u * 1.4, 1), 0)
		elseif id == "spit" or id == "bomb" then
			pose.neck = CFrame.Angles(rad(-18) + rad(10) * math.sin(u * math.pi * 3), 0, 0)
			pose.jaw = CFrame.Angles(rad(-25), 0, 0)
		elseif id == "breath" then
			pose.neck = CFrame.Angles(rad(-12) + jitter, 0, 0)
			pose.jaw = CFrame.Angles(rad(-28) + jitter, 0, 0)
		elseif id == "shove" or id == "burst" then
			local slam = math.min(u * 3, 1)
			pose.theta, pose.psi = rad(62) - rad(90) * slam, rad(-8) - rad(14) * slam
			pose.flap = false
		elseif id == "snatch" then
			pose.body = CFrame.Angles(rad(-25), 0, 0)
			pose.theta, pose.psi = rad(30), rad(60)
			pose.flap = false
		elseif id == "dive" then
			pose.body = CFrame.Angles(rad(-32), 0, 0)
			pose.theta, pose.psi = rad(20), rad(70)
			pose.flap = false
		elseif id == "dash" then
			pose.body = CFrame.Angles(rad(-10), 0, 0)
			pose.theta, pose.psi = rad(15), rad(62)
			pose.flap = false
		elseif id == "sight" then
			pose.neck = CFrame.Angles(rad(14), math.sin(t * 1.4) * rad(35), 0)
		end
	elseif phase == "recover" then
		local fade = 1 - u
		if id == "pounce" or id == "snatch" or id == "dive" then
			pose.body = CFrame.new(0, -1.4 * fade, 0) * CFrame.Angles(rad(-8) * fade, 0, rad(3) * math.sin(t * 3))
			pose.neck = CFrame.Angles(rad(-20) * fade, 0, 0)
		elseif id == "tail" then
			pose.body = CFrame.Angles(0, rad(-42) * fade, 0)
			pose.tail = CFrame.Angles(0, rad(-60) * fade, 0)
		end
	end
end

local function stepClips(rig: Rig)
	local want = if rig.airborne then "fly" else "idle"
	if rig.loop == want then
		return
	end
	if rig.loop then
		local old = track(rig, rig.loop)
		if old then
			pcall(function()
				old:Stop(0.25)
			end)
		end
	end
	rig.loop = want
	local t = track(rig, want)
	if t then
		pcall(function()
			t.Looped = true
			t.Priority = Enum.AnimationPriority.Idle
			t:Play(0.25)
		end)
	end
end

local function updateAirborne(rig: Rig, dt: number)
	rig.airClock -= dt
	if rig.airClock > 0 then
		return
	end
	rig.airClock = 0.25
	local phase = rig.model:GetAttribute("Phase")
	if FLYING_PHASES[phase :: any] then
		rig.airborne = true
		return
	end
	local pivot = rig.model:GetPivot().Position
	local below = K.ground(pivot + Vector3.new(0, 1, 0), 12)
	rig.airborne = below == nil or (pivot.Y - below.Y) > 3
end

-- Bones may stream in after the model, so look again every second until they show up.
local function tryBones(rig: Rig)
	if rig.bones or os.clock() < rig.boneCheckAt then
		return
	end
	rig.boneCheckAt = os.clock() + 1
	local kit = rig.model:GetAttribute("VisualKit")
	if type(kit) ~= "string" or not BONE_KITS[kit] then
		return
	end
	local bone = rig.model:FindFirstChildWhichIsA("Bone", true)
	if bone == nil then
		return
	end
	-- The imported kit is its own Model (scaled to the hitbox), inside the dragon model.
	local visual = bone:FindFirstAncestorWhichIsA("Model") or rig.model
	rig.boneKit = kit
	rig.boneVisual = visual
	rig.bones = BoneClipPlayer.new(visual, kit)
	rig.boneBase = nil
end

local function stepBones(rig: Rig, dt: number)
	local pivot = rig.model:GetPivot().Position
	if rig.lastPivot and dt > 0 then
		local flat = Vector3.new(pivot.X - rig.lastPivot.X, 0, pivot.Z - rig.lastPivot.Z).Magnitude / dt
		rig.groundSpeed += (math.min(flat, 200) - rig.groundSpeed) * (1 - math.exp(-dt * 6))
	end
	rig.lastPivot = pivot
	local phase = rig.model:GetAttribute("Phase")
	local want = if phase == "Defeated"
		then "death"
		elseif rig.airborne then "fly"
		elseif rig.groundSpeed > WALK_MIN_SPEED then "walk"
		else "idle"
	local bones = rig.bones
	if want ~= rig.boneBase then
		-- Always fade the outgoing base out (death included): idle / walk / fly must never stack.
		if rig.boneBase then
			bones:stop(rig.boneBase, 0.3)
		end
		-- The hurt clip plants the legs and rests the wings; cut a flinch short once the base leaves idle.
		if want ~= "idle" and bones:isPlaying("hurt") then
			bones:stop("hurt", 0.15)
		end
		bones:play(want, { fade = if want == "death" then 0.2 else 0.3 })
		rig.boneBase = want
	end
	if want == "walk" then
		local info = BoneClipPlayer.clipInfo(rig.boneKit :: string, "walk")
		local scale = (rig.boneVisual or rig.model):GetScale()
		if info and info.rootSpeed > 0 and scale > 0 then
			bones:setSpeed("walk", math.clamp(rig.groundSpeed / (info.rootSpeed * scale), 0.4, 2.5))
		end
	end
end

-- Flinch when the server-owned Health attribute drops (wild or mounted). Only kits with a hurt clip; a
-- short one-shot on its own priority between the base loops (0) and the move clips (1), so it never
-- cross-fades a move out and a move laid on top wins. Only on the idle base: the clip has tracks for
-- the wing shoulders and planted front legs, and BoneClipPlayer replaces lower layers per bone, so on
-- fly or walk it would fold the wings and freeze the forefeet. Skipped while a move clip or roar plays,
-- while Defeated, and at most once per HURT_INTERVAL.
local HURT_INTERVAL = 0.6
local HURT_PRIORITY = 0.5
local function stepHurt(rig: Rig)
	local health = rig.model:GetAttribute("Health")
	if type(health) ~= "number" then
		rig.lastHealth = nil
		return
	end
	local last = rig.lastHealth
	rig.lastHealth = health
	if last == nil or health >= last - 0.5 or health <= 0 then
		return
	end
	local now = os.clock()
	if now - rig.hurtAt < HURT_INTERVAL then
		return
	end
	if rig.boneMove ~= nil or now < rig.roarUntil or rig.boneBase ~= "idle" then
		return
	end
	if rig.model:GetAttribute("Phase") == "Defeated" then
		return
	end
	if BoneClipPlayer.clipInfo(rig.boneKit :: string, "hurt") == nil then
		return
	end
	rig.hurtAt = now
	rig.bones:play("hurt", { fade = 0.08, priority = HURT_PRIORITY })
end

-- The EyeGlow PointLight anywhere under the model: the placeholder's Head, or the Head part the server
-- welds onto an imported kit. Cached; looked up again at most once a second while missing.
local function findEyeGlow(rig: Rig): PointLight?
	local glow = rig.eyeGlow
	if glow and glow.Parent ~= nil and glow:IsDescendantOf(rig.model) then
		return glow
	end
	rig.eyeGlow = nil
	local now = os.clock()
	if now < rig.eyeCheckAt then
		return nil
	end
	rig.eyeCheckAt = now + 1
	local found = rig.model:FindFirstChild("EyeGlow", true)
	if found and found:IsA("PointLight") then
		rig.eyeGlow = found
		return found
	end
	return nil
end

-- Eyes: dim while recovering, flare on windups (left alone while a roar flares them).
local function stepEyes(rig: Rig)
	local glow = findEyeGlow(rig)
	if glow == nil or os.clock() < rig.roarUntil then
		return
	end
	local phase = rig.model:GetAttribute("Phase")
	glow.Brightness = if phase == "Recovery" or phase == "Defeated"
		then 0.4
		elseif rig.movePhase == "windup" then 3
		else 1.4
end

function DragonAnimator.step(dt: number)
	local now = K.serverNow()
	for model, rig in rigs do
		if model.Parent == nil then
			DragonAnimator.remove(model)
			continue
		end
		updateAirborne(rig, dt)
		tryBones(rig)
		-- A move whose end message never came times out on every driver (the eyes read movePhase).
		if rig.moveId and rig.movePhase and now > rig.moveEnds + 0.6 then
			rig.moveId, rig.movePhase = nil, nil
			-- A held clip (breath) whose recover never arrived must not loop on.
			if rig.bones and rig.boneMove then
				rig.bones:stop(rig.boneMove, 0.3)
				rig.boneMove = nil
			end
		end
		stepEyes(rig)
		if rig.bones then
			stepBones(rig, dt)
			stepHurt(rig)
			continue
		end
		if rig.animator and next(rig.joints) == nil then
			stepClips(rig)
			continue
		end
		local pose = basePose(rig, dt)
		if rig.moveId and rig.movePhase then
			local u = math.clamp((now - rig.moveStart) / math.max(rig.moveEnds - rig.moveStart, 0.05), 0, 1)
			movePose(rig, pose, rig.moveId :: string, rig.movePhase :: string, u)
		end
		if os.clock() < rig.roarUntil then
			pose.neck = CFrame.Angles(rad(32) + math.sin(os.clock() * 40) * rad(3), 0, 0)
			pose.jaw = CFrame.Angles(rad(-30), 0, 0)
			pose.theta = math.max(pose.theta, rad(45))
		end
		local alpha = 1 - math.exp(-dt * 12)
		local wingAlpha = if pose.flap then 1 else 1 - math.exp(-dt * 16)
		lerpJoint(rig, "WingLJoint", CFrame.Angles(0, pose.psi, 0) * CFrame.Angles(0, 0, -pose.theta), wingAlpha)
		lerpJoint(rig, "WingRJoint", CFrame.Angles(0, -pose.psi, 0) * CFrame.Angles(0, 0, pose.theta), wingAlpha)
		lerpJoint(rig, "BodyJoint", pose.body, alpha)
		lerpJoint(rig, "NeckJoint", pose.neck, alpha)
		lerpJoint(rig, "JawJoint", pose.jaw, alpha)
		lerpJoint(rig, "TailJoint", pose.tail, alpha)
		lerpJoint(rig, "Tail1Joint", pose.tail, alpha)
		lerpJoint(rig, "Tail2Joint", pose.tail, alpha * 0.8)
		lerpJoint(rig, "Tail3Joint", pose.tail, alpha * 0.6)
	end
end

return DragonAnimator
