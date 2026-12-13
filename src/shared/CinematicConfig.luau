--!strict
-- Tuning for the companion unlock cinematics, the partner/rival vignettes and the cinematic companion skills.
-- Clip lengths and marked frames come from the Blender clip lists
-- (_laptop_out/blackline/assets/creatures/cinematic_clips/<id>/clip_list.json) and the baked CompanionClips
-- (tools/blackline/companion-bake-check.luau compares the frame counts with the baked clips).
-- Everything below the clips is presentation tuning for the client-only cinematic modules
-- (src/client/Cinematics, src/client/UI/RarityReveal.luau); none of it changes a gameplay result.

local CinematicConfig = {}

local V = Vector3.new

-- Config.CompanionSkills (the battlefield versions of these skills) supplies the shared ring / beam / shock
-- colours and the 5 m slam radius. Read defensively: offline tools load this module without Config.
local okConfig, sharedConfig = pcall(function(): any
	return require(script.Parent.Config) :: any
end)
local SKILLS: any = if okConfig and typeof(sharedConfig) == "table" then sharedConfig.CompanionSkills else nil
local SKILL_FX: any = if typeof(SKILLS) == "table" and typeof(SKILLS.Fx) == "table" then SKILLS.Fx else {}
local function skillColor(key: string, fallback: Color3): Color3
	local value = SKILL_FX[key]
	return if typeof(value) == "Color3" then value else fallback
end
local function skillNumber(source: any, key: string, fallback: number): number
	local value = if typeof(source) == "table" then source[key] else nil
	return if typeof(value) == "number" and value == value and math.abs(value) < math.huge then value else fallback
end

CinematicConfig.Fps = 30

export type ClipInfo = { frames: number, loop: boolean, markers: { [string]: number } } -- markers in frames

-- Per companion, by clip name. Old clips are listed too so the director can fall back to them.
-- Markers are frames from the clip start (seconds = frame / Fps). Key names differ slightly from
-- clip_list.json (roar / roarClose = roar_open / roar_close, contactA / contactB = contact_A / contact_B,
-- touch = touchdown); the frame values are the exported ones.
CinematicConfig.Clips = {
	Cairn = {
		-- Exported values (cinematic_clips/cairn/clip_list.json); markers are frames from the clip start.
		Idle = { frames = 76, loop = true, markers = {} },
		cairn_run_loop = { frames = 19, loop = true, markers = {} },
		LungeBite = { frames = 54, loop = false, markers = { contact = 31 } },
		Cairn_SkyDescend_Land = { frames = 70, loop = false, markers = { contact = 44 } },
		Cairn_UnlockRoar = { frames = 60, loop = false, markers = { roar = 20, roarClose = 41 } },
		Cairn_SprintLoop = { frames = 17, loop = true, markers = {} },
		Cairn_DoubleBite = { frames = 50, loop = false, markers = { contactA = 12, contactB = 32 } },
		Cairn_HornToss = { frames = 45, loop = false, markers = { launch = 20 } },
		Cairn_FaceOff = { frames = 61, loop = true, markers = {} },
	},
	Aerie = {
		-- Exported values (cinematic_clips/aerie/clip_list.json); markers are frames from the clip start.
		-- Ring_L/Ring_R stay at the target when Aerie_RingLaunch ends: hide or reset them after the clip.
		-- Aerie_SkyDescend has no marker in the export (it ends hovering at the root); the director lands it
		-- at Director.Aerie.TouchShare of the clip.
		idle = { frames = 73, loop = true, markers = {} },
		aerie_flight_loop = { frames = 25, loop = true, markers = {} },
		screech = { frames = 49, loop = false, markers = {} },
		Aerie_SkyDescend = { frames = 61, loop = false, markers = {} },
		Aerie_DiveGrab = { frames = 41, loop = false, markers = { grab = 19 } },
		Aerie_CarryLoop = { frames = 25, loop = true, markers = {} },
		Aerie_Throw = { frames = 37, loop = false, markers = { release = 16 } },
		Aerie_RingLaunch = { frames = 51, loop = false, markers = { detach = 21, clamp = 35 } },
		Aerie_GroundSlam = { frames = 46, loop = false, markers = { impact = 17 } },
		Aerie_PerchLand = { frames = 41, loop = false, markers = { touch = 24 } },
		Aerie_LookAt = { frames = 41, loop = false, markers = {} },
	},
	-- Buoy and Brineback have no cinematic clips; their short reveals use the shop clips (baked frame counts).
	Buoy = {
		Idle = { frames = 75, loop = true, markers = {} },
		HeadScan = { frames = 90, loop = false, markers = {} },
	},
	Brineback = {
		Idle = { frames = 76, loop = true, markers = {} },
		brineback_stomp = { frames = 41, loop = false, markers = {} },
	},
	-- [Cinematic] The wolves (new_wolves art, five clips at 30 fps, baked in CompanionClips). Their skills fire on
	-- these markers: Bite@contact, Howl@howl_start, Ability@release (Config.CompanionSkills *Seconds).
	Frostfang = {
		Idle = { frames = 61, loop = true, markers = {} },
		Run = { frames = 19, loop = true, markers = {} },
		Bite = { frames = 37, loop = false, markers = { contact = 18 } },
		Howl = { frames = 61, loop = false, markers = { howl_start = 17, howl_end = 48 } },
		Ability = { frames = 46, loop = false, markers = { windup_start = 4, release = 24 } },
	},
	Anubis = {
		Idle = { frames = 61, loop = true, markers = {} },
		Run = { frames = 19, loop = true, markers = {} },
		Bite = { frames = 37, loop = false, markers = { contact = 18 } },
		Howl = { frames = 61, loop = false, markers = { howl_start = 17, howl_end = 48 } },
		Ability = { frames = 46, loop = false, markers = { windup_start = 4, release = 24 } },
	},
} :: { [string]: { [string]: ClipInfo } }

-- Two looks per companion where both exist. The shop never calls them male or female.
-- A = the shop's default art, B = the Claude-made art (Cairn with the new jaw, Aerie with the teal leg rings).
-- The player picks the look of an owned companion like a free skin (ShopSystem CompanionLook, saved in
-- profile.equipped["look:<id>"], mirrored to the player attribute CompanionLook_<id>). When a look's art is
-- not baked, StoreArt / CreatureActor show look A.
CinematicConfig.Variants = {
	Cairn = { "A", "B" },
	Aerie = { "A", "B" },
	Buoy = { "A" },
	Brineback = { "A" },
	Frostfang = { "A" },
	Anubis = { "A" },
} :: { [string]: { string } }

-- How the shop names a look (never "male" / "female").
CinematicConfig.LookNames = {
	A = "LOOK A",
	B = "LOOK B",
} :: { [string]: string }

-- Rarity shown on the reveal banner. Companions are sold as Epic; the reveal calls them SUPER RARE.
CinematicConfig.RevealTier = {
	Cairn = "SUPER RARE",
	Aerie = "SUPER RARE",
	Buoy = "SUPER RARE",
	Brineback = "SUPER RARE",
	Frostfang = "SUPER RARE",
	Anubis = "SUPER RARE",
} :: { [string]: string }

-- The unlock cinematic plays on a client-only stage far from every map, so nothing in it touches the match.
CinematicConfig.Stage = {
	Origin = Vector3.new(0, 4000, 0),
	SkipAfterSeconds = 1.0,
	MaxSeconds = 32,
}

-- Kills from these companion skills never count: no kill, no death, no assist, no reward, no achievement.
CinematicConfig.NonCountingSkills = {
	VolcanoDrop = true,
	HornToss = true,
	SkyLightning = true, -- [Cinematic] Aerie ring trap + sky bolt: a kill, but never a counted one
}

-- When the unlock cinematic plays (client CinematicController). It plays right after the purchase when the
-- player is in the HQ; a companion bought anywhere else waits until the player is back in the HQ. A match
-- that starts while one plays cuts it, and it plays again from the start on the next return to the HQ.
CinematicConfig.Trigger = {
	PlayIn = { HQ = true, Queued = true } :: { [string]: boolean }, -- FlowState values where one may play
	SettleSeconds = 0.6, -- after the purchase (the "Unlocked" toast shows first) or after arriving in the HQ
	MaxWaiting = 4, -- unlocks remembered while away from the HQ (the oldest is dropped past this)
}

-- The partner vignette in the HQ (shown when the player owns both Cairn and Aerie). It stands on the
-- open floor between the supply kiosk (west wall, Z = -24) and the armory rack (north wall), away from
-- the spawn pads (Z = -28), the command table and every prompt; its parts never collide or take queries.
CinematicConfig.HQVignette = {
	Position = Vector3.new(-37, 606, 4), -- above the floor; snapped down onto it by a raycast
	FaceToward = Vector3.new(0, 600, -6), -- Cairn faces the middle of the room
	FloorProbe = 20,
	ClearRadius = 9, -- studs kept free around a spawn pad or a prompt; the vignette hides if one is closer
	RefreshSeconds = 1, -- how often ownership / FlowState / looks are re-checked
	BlockedRetrySeconds = 30, -- a spot found blocked (prompt / spawn pad / no floor) is re-checked this often
	DevSeconds = 45, -- a /cwvignette scene stays this long (or until the next one)
	DevDistance = 16, -- studs in front of the player
}

-- CreatureActor: heights, clip blending, procedural fallback motion, sockets.
CinematicConfig.Actor = {
	-- Standing height in the cinematic, in studs (the stand-ins are about 5.5 studs tall).
	Height = { Cairn = 6.5, Aerie = 4.5, Buoy = 4.4, Brineback = 4.0, Frostfang = 5.5, Anubis = 5.5 } :: { [string]: number },
	DefaultHeight = 4.5,
	FallbackSeconds = 1.5, -- length of a clip with no configured length
	MinClipSeconds = 0.1,
	MinSpeed = 0.05,
	MaxSpeed = 10,
	BlendSeconds = 0.15, -- cross-fade between clips
	OneShotEndGuard = 0.001, -- seconds kept before the end of a baked one-shot so it holds its last frame
	Flyers = { Aerie = true } :: { [string]: boolean },
	-- Baked clips a procedural fallback can lay underneath, first baked one wins.
	Bases = {
		ground = { "Idle", "idle" },
		run = { "Cairn_SprintLoop", "cairn_run_loop", "buoy_walk_loop", "brineback_hop", "Run" },
		fly = { "Aerie_CarryLoop", "aerie_flight_loop", "aerie_glide_loop" },
	} :: { [string]: { string } },
	-- Procedural motion. Distances are fractions of the actor height, angles are radians (pitch > 0 = nose up).
	Proc = {
		idle = { period = 2.6, bob = 0.012, pitch = 0.012, phase = 0.6 },
		run = { bob = 0.045, lean = -0.05, pitch = 0.04, phase = 0.8, minPeriod = 0.2, period = 0.55 },
		fly = { bob = 0.05, pitch = 0.04, phase = 1.0, period = 0.8 },
		descend = {
			touchdown = 0.7, -- share of the clip when no contact marker exists
			-- Height the descent starts at, matching the baked clips (Cairn ~1.5 studs at 6.5 tall, Aerie ~3 at 4.2).
			rise = 0.4,
			riseById = { Cairn = 0.24, Aerie = 0.74 } :: { [string]: number },
			drift = 0.1, -- starts behind the root (+Z) and drifts forward
			tilt = 0.12,
			brace = 0.1,
			braceShare = 0.2,
			squash = 0.1,
			squashIn = 0.08,
			squashDecay = 5,
			squashPitch = 0.08,
		},
		perch = { touchdown = 0.65, rise = 0.16, drift = 0.1, flare = 0.3, flareLead = 0.25, settle = 0.04, settleTime = 0.3 },
		bite = {
			contact = 0.55,
			windup = 0.22,
			windupWidth = 0.12,
			windupZ = 0.06,
			windupPitch = 0.06,
			rise = 0.1,
			fall = 0.3,
			lunge = 0.28,
			strikePitch = 0.14,
			dip = 0.03,
		},
		toss = { launch = 0.45, dipPitch = 0.22, dipY = 0.04, pushZ = 0.08, flickPitch = 0.35, flickY = 0.1, flickTime = 0.12 },
		throw = { release = 0.5, rearPitch = 0.15, rearZ = 0.05, rise = 0.08, lurchZ = 0.2, lurchPitch = 0.22, lurchTime = 0.08 },
		dive = { grab = 0.6, pitch = 0.45, flare = 0.2, flareTime = 0.15, settle = 0.5, drop = 0.5, climb = 0.4 },
		ring = {
			detach = 0.45,
			clamp = 0.7,
			rearPitch = 0.15,
			rearRelease = 0.2,
			thrustZ = 0.1,
			thrustPitch = 0.1,
			thrustRise = 0.08,
			thrustFall = 0.35,
			recoilZ = 0.06,
			recoilRise = 0.05,
			recoilFall = 0.3,
		},
		slam = { impact = 0.5, riseShare = 0.7, rise = 0.45, depth = 0.08, pitch = 0.15, wobble = 0.06, wobbleRate = 30, wobbleDecay = 6, recover = 0.25 },
		roar = { open = 0.3, close = 0.7, lead = 0.25, release = 0.3, pitch = 0.22, lift = 0.06, back = 0.04, tremble = 0.015, trembleRate = 55 },
		snarl = { step = 0.1, low = 0.05, pitch = 0.07, yaw = 0.05, pulse = 0.02, pulseRate = 7 },
		look = { pitch = 0.04, roll = 0.12, turnShare = 0.45 },
	},
	-- Sockets from the bind-pose mesh when the bake wrote none ("<entry>#sockets" in CompanionClips).
	Derive = {
		headDepth = 0.3, -- front share of the body length that counts as head
		headLow = 0.4, -- head vertices sit above this share of the height
		headWidth = 0.35, -- central share of the width that counts as head
		antlerDepth = 0.5,
		backSlab = 0.15,
		backBand = 0.08,
		talonBand = 0.06,
		legBand = 0.2,
		tealMaxRed = 110,
		tealMinGreenBlue = 140,
	},
	-- Sockets from the bounding box when there is no mesh data at all: fractions of (width, height, length) in
	-- root space (front is -Z).
	BoundsSockets = {
		Center = Vector3.new(0, 0.5, 0),
		Head = Vector3.new(0, 0.8, -0.35),
		Mouth = Vector3.new(0, 0.7, -0.5),
		AntlerTip = Vector3.new(0, 1, -0.3),
		Back = Vector3.new(0, 0.85, 0),
		Talons = Vector3.new(0, 0.02, 0),
		RingL = Vector3.new(-0.08, 0.15, 0),
		RingR = Vector3.new(0.08, 0.15, 0),
	} :: { [string]: Vector3 },
	-- Kind of procedural motion from words in the clip name, first match wins.
	Kinds = {
		{ "descend", "descend" },
		{ "perch", "perch" },
		{ "bite", "bite" },
		{ "lunge", "bite" },
		{ "toss", "toss" },
		{ "throw", "throw" },
		{ "dive", "dive" },
		{ "grab", "dive" },
		{ "ring", "ring" },
		{ "slam", "slam" },
		{ "stomp", "slam" },
		{ "roar", "roar" },
		{ "screech", "roar" },
		{ "faceoff", "snarl" },
		{ "snarl", "snarl" },
		{ "look", "look" },
		{ "sprint", "run" },
		{ "run", "run" },
		{ "walk", "run" },
		{ "hop", "run" },
		{ "carry", "fly" },
		{ "flight", "fly" },
		{ "glide", "fly" },
		{ "flap", "fly" },
		{ "idle", "idle" },
	} :: { { string } },
	-- Which base (TUNING.Bases) plays under each kind: before and after its touchdown / impact marker.
	KindBases = {
		idle = { "ground", "ground" },
		run = { "run", "run" },
		fly = { "fly", "fly" },
		descend = { "fly", "ground" },
		perch = { "fly", "ground" },
		bite = { "ground", "ground" },
		toss = { "ground", "ground" },
		throw = { "fly", "fly" },
		dive = { "fly", "fly" },
		ring = { "fly", "fly" },
		slam = { "fly", "ground" },
		roar = { "ground", "ground" },
		snarl = { "ground", "ground" },
		look = { "ground", "ground" },
	} :: { [string]: { string } },
	BlockColor = Color3.fromRGB(92, 96, 104),
	BlockSize = Vector3.new(2, 1.6, 3),
}

-- StandIns: player look fetch, scripted hit / launch / carry / knock-out motion, dummy colours.
CinematicConfig.StandIn = {
	PlayerTimeout = 2, -- seconds to wait for the player look before showing the dummy
	PlayerRetrySeconds = 30, -- after a failed fetch
	PlayerCacheSeconds = 120, -- refetch after this, so an outfit change shows up
	Gravity = 80, -- studs/s^2; floatier than workspace.Gravity so a toss reads on a phone
	MaxKnockback = 20,
	MaxLaunchSpeed = 400,
	MaxSpin = 40,
	HitSlideSeconds = 0.25,
	HitRecoverSeconds = 0.6,
	HitLean = 0.45, -- radians at full strength
	HitLeanFloor = 0.3, -- share of HitLean even for a flinch in place
	HitLeanStrength = 6, -- studs of knockback that give the full lean
	HitLeanRise = 0.08,
	FlinchSeconds = 0.35, -- limb flinch when hit in the air or lying down
	FlightMaxSeconds = 8,
	LieHeight = 0.5, -- body centre above the ground when lying flat
	LandUprightDot = 0.8, -- lands on its feet when this upright and barely spinning
	LandUprightSpin = 0.5,
	BounceHeight = 0.35,
	BounceSeconds = 0.45,
	BounceRate = 14,
	KnockOutFallSeconds = 0.45,
	KnockOutHoldSeconds = 1.0,
	FadeSeconds = 0.6,
	FadeSink = 1.0,
	CarrySwing = 0.12,
	CarryRoll = 0.06,
	CarrySwingRate = 2.2,
	DetachSpin = Vector3.new(1.5, 0, 0.8),
	VelocitySmoothing = 10,
	PoseResponse = 12, -- 1/s, how fast limbs move between poses
	FlailRate = 11,
	FlailArms = 0.8,
	FlailLegs = 0.5,
	DangleRate = 3,
	DangleLegs = 0.25,
	BreathRate = 1.6,
	BreathPitch = 0.012,
	ShoulderShare = 0.78, -- when a rig has no UpperTorso
	CentreShare = 0.5,
	Colors = {
		Head = Color3.fromRGB(176, 178, 182),
		Torso = Color3.fromRGB(128, 132, 138),
		Limb = Color3.fromRGB(104, 108, 114),
		End = Color3.fromRGB(84, 88, 94),
	} :: { [string]: Color3 },
}

-- CinematicStage: the floating island set, camera, letterbox, skip button, effects (positions relative to the stage origin).
CinematicConfig.StageSet = {
	Seed = 4127, -- the set looks the same every time it opens

	-- Island: a grass disc on a dirt band over a faceted rock underside.
	GroundRadius = 60,
	GroundThickness = 2,
	DirtRadius = 61.5,
	DirtTop = 0.6, -- the dirt band starts this far under the grass top
	DirtDepth = 3.2,
	UndersideSegments = 10,
	UndersideMidRadius = 40,
	UndersideMidDepth = 17,
	UndersideDepth = 46,
	Boulders = 9,
	BoulderRing = Vector2.new(47, 57), -- min, max distance from the centre
	BoulderSize = Vector2.new(3, 6.5),
	FaceThickness = 0.8,
	GrassColor = Color3.fromRGB(94, 146, 70),
	DirtColor = Color3.fromRGB(112, 86, 60),
	RockColor = Color3.fromRGB(104, 98, 94),
	RockDarkColor = Color3.fromRGB(76, 71, 69),

	-- Clouds: puffy ball clusters near and far, over a flat sea of cloud.
	CloudSeaY = -170,
	CloudSeaSize = 2048,
	CloudSeaColor = Color3.fromRGB(226, 234, 248),
	CloudColor = Color3.fromRGB(248, 250, 255),
	CloudShadeColor = Color3.fromRGB(212, 222, 240),
	CloudPuffs = 5,
	CloudPuffSize = 12,
	NearCloudBanks = 12,
	NearCloudRadius = Vector2.new(120, 380), -- a bank spreads up to ~47 studs, so this keeps puffs off the island
	NearCloudHeight = Vector2.new(-80, -10),
	NearCloudScale = Vector2.new(1, 2.4),
	NearCloudTries = 8,
	FarCloudBanks = 8,
	FarCloudRadius = Vector2.new(450, 820),
	FarCloudHeight = Vector2.new(-165, -120),
	FarCloudScale = Vector2.new(3, 5),
	CloudVolcanoClearance = 100, -- near bank centres keep this far (horizontally) from the volcano, so its camera stays clear

	-- Distant mountain ring rising out of the cloud sea.
	Mountains = 7,
	MountainRadius = Vector2.new(680, 860),
	MountainBase = Vector2.new(130, 200),
	MountainHeight = Vector2.new(230, 380),
	MountainSides = 5,
	MountainThickness = 2,
	SnowLine = 0.68, -- share of the height where the snow starts
	MountainColor = Color3.fromRGB(110, 104, 112),
	SnowColor = Color3.fromRGB(240, 244, 250),

	-- Volcano (built by stage:volcano()), about 120 studs from the centre, crater below the island.
	VolcanoOffset = Vector3.new(85, 0, -85), -- X and Z only
	VolcanoBaseY = -170,
	VolcanoTopY = -22,
	VolcanoBaseRadius = 95,
	VolcanoMidRadius = 42,
	VolcanoMidHeight = 0.55, -- share of the height
	VolcanoTopRadius = 19,
	VolcanoSegments = 10,
	VolcanoThickness = 1.2,
	CraterDepth = 7,
	LavaRadius = 13,
	VolcanoColor = Color3.fromRGB(62, 54, 52),
	VolcanoUpperColor = Color3.fromRGB(74, 60, 56),
	CraterColor = Color3.fromRGB(84, 46, 36),
	LavaColor = Color3.fromRGB(255, 112, 32),
	LavaLightBrightness = 3,
	LavaLightRange = 45,
	EmberRate = 5,
	SmokeRate = 1.2,
	VolcanoCloudBanks = 5,

	-- Key light over the island (on in the "reveal" sky).
	KeyLightOffset = Vector3.new(0, 42, 14),
	KeyLightBrightness = 2.5,
	KeyLightRange = 60,
	KeyLightAngle = 55,
	KeyLightColor = Color3.fromRGB(255, 236, 214),

	-- Camera
	RenderStepName = "CinematicStageCamera",
	RenderPriority = Enum.RenderPriority.Camera.Value + 10,
	OpenCameraOffset = Vector3.new(0, 14, 46),
	OpenLookOffset = Vector3.new(0, 4, 0),
	DefaultFov = 60,
	MinFov = 10,
	MaxFov = 110,
	DefaultEasing = Enum.EasingStyle.Sine,
	FollowDefaultOffset = Vector3.new(0, 6, 22),
	FollowPositionRate = 5, -- per second, exponential catch-up toward focus + offset
	FollowLookRate = 10,
	MaxStepSeconds = 0.1,
	MaxEffectSeconds = 60,
	ShakeMax = 3, -- intensity 1 = a heavy landing
	ShakeDegrees = 3,
	ShakeStuds = 0.5,
	ShakeFrequency = 14,
	ReducedMotionScale = 0.35,

	-- UI
	UiAttribute = "CinematicUI",
	KeepGuiAttributes = { "CinematicUI", "CinematicOverlay" }, -- ScreenGuis tagged true stay visible
	KeepGuiNames = { "RarityReveal", "BlacklineReveal" },
	AlwaysHideGuiNames = { "TouchGui" },
	UiDisplayOrder = 45, -- letterbox and flash: under toasts (50), unlock banners (55) and the reveal (70)
	SkipDisplayOrder = 80, -- over the reveal card (70), under the director's fade cover (2000)
	BarScale = 0.1, -- each bar, share of the screen height
	BarSeconds = 0.35,
	OpenFadeSeconds = 0.45,
	FlashPeakTransparency = 0,
	SkipSize = Vector2.new(124, 50),
	SkipMargin = Vector2.new(16, 12),
	SkipTextSize = 20,
	SkipSlideSeconds = 0.25,
	SkipKeys = { Enum.KeyCode.ButtonB },
	HideCoreGui = { Enum.CoreGuiType.Chat, Enum.CoreGuiType.EmotesMenu },
	SinkActionName = "CinematicStageSinkInput",
	SkipActionName = "CinematicStageSkip",
	InputSinkPriority = Enum.ContextActionPriority.High.Value + 50,
	WatchdogGraceSeconds = 6,
	WatchdogCloseSeconds = 2,

	-- Speed lines and cloud streaks around the camera ("blueCutaway" sky).
	SpeedLineCount = 14,
	SpeedLineRadius = Vector2.new(5, 12),
	SpeedLineSquash = 0.62, -- vertical squash of the ring for a wide screen
	SpeedLineNear = 4,
	SpeedLineFar = -80,
	SpeedLineSpeed = Vector2.new(180, 260),
	SpeedLineLength = Vector2.new(10, 18),
	SpeedLineWidth = 0.12,
	SpeedCloudRate = 8,
	SpeedCloudSpeed = Vector2.new(140, 180),
	SpeedCloudDistance = 55,
	SpeedCloudArea = Vector3.new(70, 45, 1),

	-- Effects
	Gravity = 70,
	LavaSplashDrops = 22,
	LavaSplashSmoke = 6,
	LavaSplashRing = 9,
	LavaSplashSeconds = 0.6,
	LavaSplashLight = 6,
	LavaSplashLife = 2.5,
	ShockRingSeconds = 0.45,
	ShockRingSides = 16,
	ShockRingWidth = 1.4,
	ShockRingLift = 0.15,
	ShockRingDust = 10,
	ShockRingMaxRadius = 200,
	ShockRingLife = 1.8,
	BeamWidth = 0.9,
	BeamCoreWidth = 0.3,
	BeamFadeSeconds = 0.2,
	BeamPulse = 0.15,
	BeamPulseSpeed = 14,
	BeamLightRange = 10,
	BeamTextureLength = 3,
	BeamTextureSpeed = 2.5,

	-- Props and cracks
	WallSize = Vector3.new(18, 11, 2.2),
	WallTrimHeight = 0.8,
	WallTrimOverhang = 0.35,
	WallColor = Color3.fromRGB(204, 186, 160),
	TrimColor = Color3.fromRGB(150, 140, 128),
	PillarShaft = Vector3.new(3.2, 13, 3.2),
	PillarFoot = Vector3.new(4.6, 1.2, 4.6),
	PillarColor = Color3.fromRGB(214, 200, 176),
	CrackLines = 7,
	CrackSegments = 3,
	CrackSegmentLength = Vector2.new(1, 2.4),
	CrackWidth = Vector2.new(0.26, 0.1), -- start, end
	CrackDepth = 0.1,
	CrackColor = Color3.fromRGB(36, 32, 30),
	CrackMaxPerProp = 3,
	ChipCount = 6,
	ChipSize = Vector2.new(0.4, 1),
	ChipSeconds = 1.4,
	CrackDust = 8,

	Textures = {
		Smoke = "rbxasset://textures/particles/smoke_main.dds",
		Fire = "rbxasset://textures/particles/fire_main.dds",
		Sparkles = "rbxasset://textures/particles/sparkles_main.dds",
	},
}

-- RarityReveal: the badge / banner / stats card overlay (presentation only).
CinematicConfig.Reveal = {
	GuiName = "BlacklineReveal",
	DisplayOrder = 70, -- over toasts (50) and unlock banners (55); the stage's skip button belongs above it
	Canvas = Vector2.new(640, 330), -- base pixels, scaled to fit the safe area
	FlashOverscan = 600, -- the light flash reaches this far past the safe area on every side
	FailsafeSeconds = CinematicConfig.Stage.MaxSeconds + 30,
	MaxStats = 5,
	MaxSkills = 4,
	MaxHideSeconds = 5,
	DefaultTier = "SUPER RARE",
	DefaultLook = "A",
	LookFormat = "LOOK %s",
	DefaultInsignia = "Epic", -- RankBadge rarity cell; the shop item's rarity wins when there is one
	NameSeparator = "  //  ",
	Labels = { Stats = "STATS", Skills = "SKILLS" },
	Ink = Color3.fromRGB(11, 19, 31),
	DefaultAccent = Color3.fromRGB(255, 122, 26),
	DefaultTierColor = Color3.fromRGB(255, 196, 40),
	TierColors = {
		["SUPER RARE"] = Color3.fromRGB(255, 196, 40),
	} :: { [string]: Color3 },
	-- The Storefront's companion accents.
	Accents = {
		Aerie = Color3.fromRGB(255, 195, 102),
		Buoy = Color3.fromRGB(87, 221, 255),
		Brineback = Color3.fromRGB(72, 237, 193),
		Cairn = Color3.fromRGB(196, 157, 255),
		Frostfang = Color3.fromRGB(150, 166, 255),
		Anubis = Color3.fromRGB(255, 205, 96),
	} :: { [string]: Color3 },
	-- Bar scales: a stat's bar is value / cap (the value itself is the real PortWildlife number).
	Caps = {
		Health = 160,
		Damage = 50,
		Speed = 40,
		Range = 80,
		Seconds = 25,
		Lift = 12,
		Climb = 6,
		Radius = 20,
	} :: { [string]: number },
	-- Stat rows per companion: PortWildlife key (a number, or a table keyed by companion id).
	Rows = {
		Cairn = {
			{ label = "HEALTH", key = "Health", unit = " HP", cap = "Health" },
			{ label = "BITE", key = "Bite", unit = " DMG", cap = "Damage" },
			{ label = "HORN STRIKE", key = "HornDamage", unit = " DMG", cap = "Damage" },
			{ label = "VIOLET GAZE", key = "GazeDamage", unit = " DMG", cap = "Damage" },
			{ label = "CHARGE SPEED", key = "ChargeSpeed", cap = "Speed" },
		},
		Aerie = {
			{ label = "HEALTH", key = "Health", unit = " HP", cap = "Health" },
			{ label = "SLAM", key = "SlamDamage", unit = " DMG", cap = "Damage" },
			{ label = "SKY SIGHT", key = "Vision", cap = "Range" },
			{ label = "FLIGHT TIME", key = "FlightSeconds", unit = "s", cap = "Seconds" },
			{ label = "LIFT HEIGHT", key = "LiftHeight", cap = "Lift" },
		},
		Buoy = {
			{ label = "HEALTH", key = "Health", unit = " HP", cap = "Health" },
			{ label = "RADAR RANGE", key = "Radius", cap = "Range" },
			{ label = "ROPE TIME", key = "RopeTime", unit = "s", cap = "Seconds" },
			{ label = "WALL CLIMB", key = "ClimbTime", unit = "s", cap = "Climb" },
		},
		Brineback = {
			{ label = "HEALTH", key = "Health", unit = " HP", cap = "Health" },
			{ label = "CRYSTAL STOMP", key = "StompDamage", unit = " DMG", cap = "Damage" },
			{ label = "DEATH CLOUD", key = "DeathDamage", unit = " DMG", cap = "Damage" },
			{ label = "VENOM", key = "PoisonDamage", unit = " DMG", cap = "Damage" },
			{ label = "STOMP RADIUS", key = "StompRadius", cap = "Radius" },
		},
		Frostfang = {
			{ label = "HEALTH", key = "Health", unit = " HP", cap = "Health" },
			{ label = "SHADOW POUNCE", key = "WolfPounce", unit = " DMG", cap = "Damage" },
			{ label = "FROST FANG", key = "WolfBite", unit = " DMG", cap = "Damage" },
			{ label = "MOON HOWL", key = "WolfCall", cap = "Range" },
		},
		Anubis = {
			{ label = "HEALTH", key = "Health", unit = " HP", cap = "Health" },
			{ label = "JUDGMENT BEAM", key = "WolfPounce", unit = " DMG", cap = "Damage" },
			{ label = "EMP BITE", key = "WolfBite", unit = " DMG", cap = "Damage" },
			{ label = "PULSE SCAN", key = "WolfCall", cap = "Range" },
		},
	} :: { [string]: { RowSpec } },
	Sounds = { Badge = "Score", Banner = "Swing", Stats = "Switch" }, -- Config.Sounds keys (shipped rbxasset ids)
	Text = { Tier = 46, Name = 26, CardName = 28, Chip = 16, Small = 14, Header = 13, Label = 15, Value = 17, Skill = 15 },
	FlashTransparency = 0.5,
	SheenTransparency = 0.4,
	Emblem = {
		Glow = {
			{ scale = 1.42, transparency = 0.9 },
			{ scale = 1.24, transparency = 0.8 },
			{ scale = 1.08, transparency = 0.62 },
		},
		Plate = 0.74, -- share of the emblem size
		PlateShade = 0.55, -- plate gradient: tier colour toward graphite
		PlateStroke = 3,
		Core = 0.56,
		CoreStroke = 1.5,
		CoreStrokeTransparency = 0.35,
		Corner = 0.14,
		Mark = 0.42,
		MarkStroke = 2,
		PulseScale = 1.07,
	},
	Badge = {
		Size = 156,
		Center = Vector2.new(320, 108),
		Area = 380, -- holder for the emblem, the sunburst and the light burst
		DropFrom = -460, -- start height (canvas y), above the top of the screen
		ContactShare = 0.36, -- Bounce easing first touches down at about this share of the drop
		PopScale = 1.16,
		Sunburst = 250,
		SunburstPoints = 2, -- overlapping squares: 2 make an eight-point star
		SunburstTransparency = 0.84,
		Rays = 4, -- centred bars: 4 make eight rays
		RayWidth = 10,
		RayLength = 330,
		RingFrom = 70,
		RingTo = 340,
		RingThickness = 4,
	},
	Banner = {
		CenterY = 238,
		Height = 90,
		Width = 3000, -- reaches past both screen edges on any phone or monitor
		Tilt = -4,
		BandTransparency = 0.06,
		BandShade = 0.55, -- band centre: accent toward graphite
		BandSpread = 0.15, -- share of the band width the accent tint covers on each side of the centre
		Edge = 4,
		Streak = 6,
		StreakGap = 10,
		StreakTransparency = 0.25,
		TextWidth = 560,
		TextTravel = 90,
		TierTop = 0.06,
		TierShare = 0.56,
		NameTop = 0.64,
		NameShare = 0.3,
		SheenTilt = 20,
		TierStroke = 2,
		NameStroke = 1.5,
	},
	Card = {
		Size = Vector2.new(584, 268),
		Center = Vector2.new(320, 165),
		Rise = 36, -- slides up this far as it appears
		Inset = 8, -- the hero column sits this far inside the plate
		Left = 196, -- hero column width
		Gap = 16, -- between the hero column and the numbers
		Pad = 12, -- numbers column top padding
		Corner = 6,
		HeroTransparency = 0.8,
		HeroFade = 0.75, -- the hero tint fades toward the bottom by this much
		Emblem = 92,
		EmblemY = 62,
		NameY = 114,
		NameH = 34,
		NameW = 184,
		ChipY = 154,
		ChipW = 150,
		ChipH = 24,
		RoleY = 186,
		LookY = 206,
		SmallH = 18,
		HeaderH = 14,
		HeaderGap = 4,
		SlashSize = 14,
		SlashGap = 4,
		SectionGap = 6,
		RowHeight = 25,
		LabelW = 118,
		ColGap = 6,
		TrackH = 10,
		ValueW = 66,
		MinBar = 0.04,
		SkillH = 25,
		SkillGap = 5,
		SkillPad = 12,
		SkillStroke = 0.35,
	},
	Seconds = {
		Drop = 0.7,
		Pop = 0.3,
		Burst = 0.5,
		Flash = 0.35,
		Sheen = 0.55,
		Spin = 14,
		Pulse = 1.1,
		Sweep = 0.42,
		Streak = 0.5,
		TextDelay = 0.1,
		TextIn = 0.3,
		CardIn = 0.35,
		Fill = 0.65,
		Stagger = 0.09,
		Hide = 0.3,
		Swap = 0.2,
	} :: { [string]: number },
	Reduced = { -- Reduce Motion replacements
		Drop = 0.25,
		Sweep = 0.22,
		TextIn = 0.2,
		CardIn = 0.2,
		Fill = 0.3,
		Stagger = 0.04,
	} :: { [string]: number },
}

-- UnlockCinematic: the timelines. Seconds, studs (stage-local offsets: +X right, +Y up, -Z forward).
CinematicConfig.Director = {
	MaxQueue = 4,
	CoverDisplayOrder = 2000, -- the fade cover sits over the stage, the letterbox and the reveal
	FadeSeconds = 0.45, -- to black at the end of a finished cinematic
	SkipFadeSeconds = 0.2, -- to black after a skip, a timeout or an error
	UnfadeSeconds = 0.4, -- back from black once the stage has closed
	CoverLinger = 1, -- failsafe: the cover is destroyed this long after the fade back even if a tween stalls
	Fov = 60,
	ReducedDust = 0.5, -- dust particle share under Reduce Motion (the stage already scales shakes and flashes)
	MinGravity = 20,
	MarkerShare = 0.5, -- where an unmarked hit lands, as a share of the clip
	DefaultClipSeconds = 1.5,
	ParkOffset = V(0, -300, 0), -- actors wait here (out of sight) until their entrance
	Sounds = { -- Config.Sounds keys (rbxasset ids shipped with the client); the reveal plays its own
		Land = "Eliminate",
		Roar = "DeckMove",
		Screech = "Swing",
		Whoosh = "Swing",
		Bite = "Hit",
		Toss = "ShutterMove",
		Splash = "Splash",
		Ring = "Switch",
		Slam = "DeckMove",
		Appear = "Equip",
	} :: { [string]: string },
	Dust = {
		Count = 8,
		Texture = "rbxasset://textures/particles/smoke_main.dds",
		Color = skillColor("DustColor", Color3.fromRGB(170, 160, 150)),
		LifeMin = 0.6,
		LifeMax = 1.1,
		SpeedMin = 6,
		SpeedMax = 12,
		Spread = 85,
		Drag = 3,
		SizeStart = 1.5,
		SizeEnd = 4.5,
		AlphaStart = 0.35,
		Spin = 60,
		Linger = 1.6,
	},
	IdleClip = { Cairn = "Idle", Aerie = "idle", Buoy = "Idle", Brineback = "Idle", Frostfang = "Idle", Anubis = "Idle" } :: { [string]: string },
	-- Skills the cinematic shows off, listed on the stats card before the shop kit (the card keeps 4).
	ShowcaseSkills = {
		Cairn = { "Double Bite", "Horn Toss" },
		Aerie = { "Sky Lightning", "Ring Trap", "Ground Slam", "Volcano Drop" },
		Frostfang = { "Moon Howl", "Shadow Pounce", "Frost Fang" },
		Anubis = { "Pulse Scan", "EMP Bite", "Judgment Beam" },
	} :: { [string]: { string } },
	Orbit = {
		StartAngle = -50, -- degrees around the hero, 0 = straight in front
		Sweep = 100,
		Segments = 4,
		Seconds = 3.6,
		RadiusPerSize = 2.4,
		MinRadius = 9,
		MaxRadius = 20,
		LookShare = 0.6, -- look at this share of the subject's height
		Rise = 1, -- camera this far above the look point
		Fov = 55,
		StatsAt = 0.8, -- the stats card comes in this long after the orbit starts
		HoldAfter = 2.5, -- the last orbit frame holds this long so the stats card can be read before the fade
	},
	Cairn = {
		EagleLook = "A",
		CarryEagleHeight = 6, -- the eagle that carries a 5.5-stud stand-in
		PerchShare = 0.45, -- the perched eagle's height as a share of Cairn's
		IntroSeconds = 2.8,
		BannerAt = 1.2,
		HideSeconds = 0.3,
		IntroCamFrom = V(12, 1.5, -24),
		IntroCamTo = V(10, 2, -21),
		IntroLookFrom = V(0, 44, 0),
		IntroLookTo = V(0, 50, 0),
		SkyHeight = 32, -- the root starts this high; the clip's own drop adds the rest (~40 studs)
		SkyLookExtra = 8,
		LandCam = V(11, 2, -18),
		LandLookShare = 0.5,
		LandRing = 14,
		LandShake = 0.8,
		LandShakeSeconds = 0.45,
		LandFlash = 0.12,
		RoarCamFrom = V(6, 4, -15),
		RoarCamTo = V(3, 4.5, -10),
		RoarLookRise = 0.5,
		RoarFov = 50,
		RoarShake = 0.35,
		RoarShakeSeconds = 0.7,
		StandInDistance = 25,
		StandInSpread = 2.6,
		TossTargetBack = 2.5,
		PlayerLookIndex = 3, -- the tossed one wears the player's look: it is on screen the longest
		AppearRing = 4,
		AppearHold = 0.9,
		AppearCamFrom = V(-4, 7.5, 9),
		AppearCamTo = V(-3.5, 7, 7.5),
		CrowdLookHeight = 2.5,
		SprintFootSpeed = 10.25, -- clip_list.json: Cairn_SprintLoop paws sweep at 10.25 studs/s at scale 1
		SprintMin = 1,
		SprintMax = 2.4,
		MinRun = 4,
		SprintCam = V(13, 4, -6),
		FollowLookShare = 0.5,
		BiteGap = 1,
		ContactAShare = 0.25, -- fallbacks when a bite has no marker
		ContactBShare = 0.65,
		BiteCamFrom = V(9, 3.5, -8),
		BiteCamTo = V(8, 3.2, -6.5),
		BiteLookHeight = 2.5,
		BiteSideways = 0.6,
		BiteStrength = 4, -- StandIn:hit strength = studs of slide (0 = flinch in place)
		KnockDelay = 0.3, -- after the hit slide (StandIns HitSlideSeconds 0.25)
		BiteShake = 0.3,
		BiteShakeSeconds = 0.2,
		TossPush = 1.5,
		TossHeight = 22,
		TossForward = 5,
		TossSpin = V(7, 3, 10),
		TossCam = V(12, 1.5, 0),
		TossLookHeight = 3,
		TossFov = 65,
		TossShake = 0.5,
		TossShakeSeconds = 0.35,
		DiveFrom = V(30, 14, -10), -- from the predicted apex
		ShoulderShare = 0.28, -- the stand-in hangs from its shoulders: this share of its height above its centre
		StandInHeight = 5.5, -- used when a stand-in does not report its height
		GrabFlash = 0.1,
		CarryRise = V(-6, 14, -16),
		CarryOutSeconds = 0.9,
		CarryCutShare = 0.8, -- cut to the cutaway after this share of the climb
		CutHeight = 220,
		CarrySpeed = 45,
		CarrySeconds = 3,
		CutCamOffset = V(12, -4, 14),
		DropHeight = 26,
		ThrowFrom = V(-26, 12, 18),
		DropSpeed = 8,
		DropDrift = 2,
		SplashFailsafe = 0.25, -- the splash fires this late if the stand-in never reports its landing
		DropSpin = V(4, 6, 2),
		FlyAway = V(20, 30, -30),
		FlyAwaySeconds = 1.5,
		VolcanoCamFrom = V(28, 26, 30),
		VolcanoCamTo = V(20, 16, 22),
		VolcanoFov = 60,
		LavaLookHeight = 4,
		VolcanoFallback = V(0, -60, -160), -- used only if the stage cannot build the volcano
		LavaHold = 1.1,
		LavaFlashColor = skillColor("LavaColor", Color3.fromRGB(255, 112, 32)),
		LavaFlash = 0.35,
		LavaShake = 0.6,
		LavaShakeSeconds = 0.5,
		PerchFrom = V(-5, 6, 6), -- the perching eagle swoops in from here (its own frame: left, up, behind)
		PerchCamFrom = V(8, 6, -10),
		PerchCamTo = V(6, 6.5, -8),
		PerchLookRise = 0.5,
		PerchFov = 50,
		PerchHold = 0.5,
	},
	Aerie = {
		-- Cameras before the ring trap stay on the -X side, so the target and the wall (+X, -Z) stay out of
		-- frame until the target "appears".
		IntroSeconds = 2.6,
		BannerAt = 1.1,
		HideSeconds = 0.3,
		IntroCamFrom = V(-12, 1.5, -18),
		IntroCamTo = V(-10, 2, -15),
		IntroLookFrom = V(0, 36, 0),
		IntroLookTo = V(0, 42, 0),
		SkyHeight = 28,
		SpiralRadius = 12,
		SpiralTurns = 1.25,
		SpiralSegments = 6,
		TouchShare = 0.7, -- Aerie_SkyDescend has no marker: touchdown at this share of the clip
		SpiralCam = V(-8, 2, -17),
		SpiralLookRise = 2,
		SpiralFov = 65,
		LandLookShare = 0.5,
		LandRing = 7,
		LandShake = 0.25,
		LandShakeSeconds = 0.25,
		ScreechClip = "screech",
		ScreechCamFrom = V(5, 3, -11),
		ScreechCamTo = V(3, 3, -7.5),
		ScreechFov = 50,
		ScreechShake = 0.2,
		ScreechShakeSeconds = 0.4,
		TargetDistance = 20,
		TargetLook = "player",
		AppearRing = 4,
		AppearHold = 0.7,
		RingCamFrom = V(-3.5, 5, 7),
		RingCamTo = V(-3, 4.6, 5.5),
		RingLookHeight = 2.5,
		MinRingTravel = 0.2,
		DetachShare = 0.45, -- fallbacks when the ring clip has no markers
		ClampShare = 0.7,
		RingSegments = 8,
		RingRadius = skillNumber(SKILL_FX, "RingRadius", 2.2),
		RingThickness = 0.3,
		RingOverlap = 1.15, -- segment length as a share of its arc, so the ring reads closed
		RingStartScale = 0.35,
		RingClampScale = 0.82,
		RingClampSeconds = 0.15,
		RingArc = 3, -- studs of arc over the flight
		RingSpin = 9, -- radians per second while flying
		RingWobble = 0.6, -- second spin axis, as a share of RingSpin
		RingIdleSpin = 2,
		RingTorsoRise = 0.5, -- clamp heights from the stand-in's centre
		RingLegDrop = -1.3,
		RingBurstSeconds = 0.3,
		RingBurstGrow = 1.2,
		RingColor = skillColor("RingColor", Color3.fromRGB(67, 235, 217)),
		BeamColor = skillColor("BeamColor", Color3.fromRGB(80, 160, 255)),
		ClampHit = 0, -- flinch in place: the rings hold it
		ClampFlash = 0.1,
		ClampShake = 0.3,
		ClampShakeSeconds = 0.25,
		TrapHold = 1,
		WallPos = V(9, 0, -24),
		SlamPoint = V(4, 0, -17),
		SlamRise = 7,
		RiseShare = 0.45, -- share of the time to impact spent rising
		SlamRadius = skillNumber(SKILLS, "SlamRadius", 18), -- 5 m
		SlamColor = skillColor("ShockColor", Color3.fromRGB(255, 214, 150)),
		SlamShake = 0.9,
		SlamShakeSeconds = 0.5,
		SlamFlash = 0.12,
		SlamKnock = 8,
		SlamCamFrom = V(-16, 6, -6),
		SlamCamTo = V(-14, 5, -8),
		SlamLook = V(4, 2, -20),
		SlamFov = 65,
		AfterSlamHold = 0.6,
		LookCamFrom = V(3, 3, -7),
		LookCamTo = V(2, 3, -5.5),
		LookFov = 45,
		KnockDelay = 0.3,
	},
	Drop = {
		IntroSeconds = 2.6,
		BannerAt = 1.1,
		HideSeconds = 0.3,
		IntroCamFrom = V(10, 1.5, -20),
		IntroCamTo = V(8, 2, -17),
		IntroLookFrom = V(0, 30, 0),
		IntroLookTo = V(0, 36, 0),
		SkyHeight = 30,
		DropSeconds = 0.9,
		Settle = 0.5,
		LandCam = V(8, 2, -12),
		LandLookShare = 0.5,
		LandRing = 10,
		LandShake = 0.6,
		LandShakeSeconds = 0.4,
		ActionCamFrom = V(5, 3, -10),
		ActionCamTo = V(3, 2.8, -7),
		ActionFov = 50,
		ActionMax = 3,
		Action = { Buoy = "HeadScan", Brineback = "brineback_stomp" } :: { [string]: string },
		Stomps = { Brineback = true } :: { [string]: boolean },
		StompAt = 0.45, -- share of the stomp clip where the foot comes down
		StompRing = 14,
		StompShake = 0.6,
		StompShakeSeconds = 0.35,
	},
	-- [Cinematic] Frostfang and Anubis (~16 s): drop in, howl (a ring at "howl_start"), a short run at the
	-- camera, a bite ("contact": hit ring) and the signature ability ("release": a big accent ring and shake).
	Wolf = {
		IntroSeconds = 2.6,
		BannerAt = 1.1,
		HideSeconds = 0.3,
		IntroCamFrom = V(10, 1.5, -20),
		IntroCamTo = V(8, 2, -17),
		IntroLookFrom = V(0, 30, 0),
		IntroLookTo = V(0, 36, 0),
		SkyHeight = 30,
		DropSeconds = 0.9,
		Settle = 0.4,
		LandCam = V(9, 2.5, -13),
		LandLookShare = 0.5,
		LandRing = 10,
		LandShake = 0.6,
		LandShakeSeconds = 0.4,
		HowlCamFrom = V(6, 3, -11),
		HowlCamTo = V(4, 3.5, -8),
		HowlFov = 48,
		HowlRing = 16,
		RunDistance = 9, -- studs toward the camera side (stage -Z)
		RunLoops = 2, -- Run cycles while it moves
		RunCam = V(-7, 3, -20),
		BiteCamFrom = V(-5, 2.5, -16),
		BiteCamTo = V(-4, 2.2, -14),
		BiteRing = 5,
		BiteShake = 0.3,
		BiteShakeSeconds = 0.2,
		AbilityCamFrom = V(8, 4, -20),
		AbilityCamTo = V(10, 5, -24),
		AbilityFov = 58,
		AbilityRing = 20,
		AbilityShake = 0.7,
		AbilityShakeSeconds = 0.45,
		ActionMax = 3, -- a clip is cut off after this many seconds
	},
}

-- CompanionVignettes: the HQ partner / rival scenes.
CinematicConfig.Vignettes = {
	Tick = 0.25, -- how often a waiting vignette checks it is still alive
	SpawnPark = V(0, -200, 0), -- actors are built out of sight, then placed
	IdleClip = { Cairn = "Idle", Aerie = "idle", Buoy = "Idle", Brineback = "Idle", Frostfang = "Idle", Anubis = "Idle" } :: { [string]: string },
	Partner = {
		CairnLook = "A",
		AerieLook = "A",
		PerchShare = 0.45, -- the perched eagle's height as a share of Cairn's
		PerchFrom = V(-4, 2, 5), -- the swoop starts here, in the perch frame (left, up, behind)
		TouchShare = 0.65, -- Aerie_PerchLand touches down here when the actor has no "touch" marker
		StartDelay = 0.6, -- Cairn idles this long before Aerie arrives
		BeatEvery = 15,
		BeatJitter = 3,
		BeatMax = 3, -- a beat clip is cut off after this many seconds
		LookClip = "Aerie_LookAt",
		EarFlickClip = "Cairn_EarFlick", -- played when baked
		EarFlickFallback = "Cairn_EarFlick_Look", -- unbaked: CreatureActor's procedural "look" (a short head tilt)
	},
	Rivals = {
		NoseGap = 1.5, -- studs between the two noses in a face-off
		MinHalfGap = 2,
		FaceOffClip = "Cairn_FaceOff",
		FaceOffPhase = 0.4, -- the second Cairn starts its loop this much later
		EagleSpacing = 1.7, -- eagles stand this many heights apart
		TurnDegrees = 40,
		TurnSeconds = 0.35,
		LookEvery = 5,
		LookJitter = 1.5,
		LookHold = 0.6,
		LookClip = "Aerie_LookAt",
		ActionEvery = 6,
		ActionJitter = 1.5,
		ActionMax = 3,
		Actions = { Buoy = "HeadScan", Brineback = "brineback_stomp", Frostfang = "Howl", Anubis = "Howl" } :: { [string]: string },
	},
}

return CinematicConfig
