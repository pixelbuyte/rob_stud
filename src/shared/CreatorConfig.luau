--!strict
-- CREATOR MODE tuning (docs/blackline/CREATOR_MODE.md). Every creator-mode number lives here.
-- Replicated: never put authorization data (UserIds) in this file.
-- Keys marked "(core +)" are additions by the core package on top of the contract's section 6.1 block;
-- nothing in the contract block was renamed or removed.

local CreatorConfig = {}

CreatorConfig.AllowPublicServers = true
CreatorConfig.GroupRankMin = 254

CreatorConfig.MasterToggle = "CreatorMode"
CreatorConfig.AllToggle = "All"
CreatorConfig.ToggleIds = { "Fly", "SuperSpeed", "SuperJump", "Dodge", "OneShot", "Goggles", "Betrayal", "Domain",
	"BuildingSlash", "HandCombat", "OverloadBurst", "NoCooldowns", "Shielded" }
CreatorConfig.ActionIds = { "Freeze", "Detonate", "Track", "DomainCast", "Slash", "Burst", "Punch", "HandShot", "Dodge",
	"EquipNow", "Restore", "QuickReset", "QuickHeal", "SpawnDummy", "ClearEffects", "Recharge", "SpawnCreature",
	"ClearCreatures", "SetSpeed", "SetFreezeSeconds" }
CreatorConfig.ActionRequires = { DomainCast = "Domain", Slash = "BuildingSlash", Burst = "OverloadBurst",
	Punch = "HandCombat", HandShot = "HandCombat", Dodge = "Dodge" }
CreatorConfig.SettingActions = { SetSpeed = true, SetFreezeSeconds = true } -- never flip a match to a test session

CreatorConfig.Remote = {
	TogglesPerSecond = 10,
	ActionsPerSecond = 30,
	MaxIdLength = 32,
	OriginToleranceStuds = 12,
	DirectionMinMagnitude = 0.5,
	DirectionMaxMagnitude = 1.5,
	DeniedLogSeconds = 5,
	NoticeMinGapSeconds = 1,
	-- (core +) Network jitter allowance on cooldowns: a use may arrive this early, but the next one is
	-- still scheduled a full cooldown after the previous slot, so the sustained rate never rises.
	CooldownSlackSeconds = 0.04,
	-- (core +) The longest CreatorSystem waits for Permissions to resolve a joining player.
	ResolveTimeoutSeconds = 15,
}

CreatorConfig.Cooldowns = { -- seconds between accepted uses (NoCooldowns multiplies by NoCooldownsScale)
	Freeze = 0.5, Detonate = 1.2, Track = 0.25, DomainCast = 10, Slash = 0.45, Burst = 4,
	Punch = 0.16, HandShot = 1 / 12, Dodge = 0.9, EquipNow = 0.3, Restore = 2,
	QuickReset = 2, QuickHeal = 0.5, SpawnDummy = 0.5, ClearEffects = 0.5, Recharge = 0.5,
	SpawnCreature = 1, ClearCreatures = 0.5, SetSpeed = 0.05, SetFreezeSeconds = 0.05,
}
CreatorConfig.NoCooldownsScale = 0.1
CreatorConfig.MinIntervalSeconds = 0.05 -- HandShot never goes below 1 / HandCombat.Shot.PerSecond

CreatorConfig.Audit = { MaxEntries = 200, Print = true }

CreatorConfig.Notices = {
	TestSession = "TEST SESSION - NO REWARDS",
	PublicCreator = "CREATOR MODE ON - YOUR REWARDS ARE OFF ON THIS SERVER",
	NotAllowedHere = "Creator mode is off on public servers",
	NeedsMode = "Turn on creator mode first",
	NeedsToggle = "Turn on %s first",
	NoTarget = "No valid target",
	OutOfRange = "Target out of range",
	NoLineOfSight = "No line of sight",
	Policy = "Creator powers only affect bots here",
	Unavailable = "Not available yet",
	-- (core +)
	Failed = "That creator power failed (see the server log)",
	NotAlive = "You need to be alive for that",
	DummyLimit = "Dummy limit reached",
	PublicTestOnly = "Not on public servers (test sessions only)",
}

-- Movement ------------------------------------------------------------------------------------
CreatorConfig.Fly = {
	HorizontalSpeed = 64,
	VerticalSpeed = 40,
	Responsiveness = 10, -- velocity blend rate (1 - exp(-dt * k))
	MaxForce = 1e6,
	AlignResponsiveness = 40,
	ActionPriorityOffset = 50, -- Enum.ContextActionPriority.High.Value + this
}
CreatorConfig.Speed = { Min = 1, Max = 4, Default = 2, Step = 0.1 }
CreatorConfig.Jump = { Multiplier = 2.5 }
CreatorConfig.Dodge = { DistanceStuds = 20, DashSeconds = 0.18, IFrameSeconds = 0.3 } -- cooldown: Cooldowns.Dodge

-- Targeting -----------------------------------------------------------------------------------
CreatorConfig.Target = { MaxRangeStuds = 600, LosToleranceStuds = 2.5, LockConeDegrees = 10 }
CreatorConfig.Freeze = { Choices = { 8, 12, 15 }, DefaultSeconds = 12, MaxSeconds = 15 }
CreatorConfig.Detonate = { ChargeSeconds = 0.8, TargetDamage = 1000, SplashRadius = 10, SplashDamage = 60,
	PropRadius = 14, PropDamage = 120 }
CreatorConfig.Track = { Seconds = 20 }
CreatorConfig.OneShot = { Damage = 1000 }
CreatorConfig.Betrayal = { AllowHumansInTestSessions = true }
CreatorConfig.Goggles = {
	Zooms = { 2, 4, 8 },
	DefaultZoomIndex = 1,
	MinFov = 6,
	Sensitivity = { 0.55, 0.32, 0.16 },
	ScanLineCount = 24,
	ScanSpeed = 0.6,
	RefreshHz = 10,
}

-- Domain / cuts / burst -----------------------------------------------------------------------
CreatorConfig.Domain = {
	Name = "SEVERANCE FIELD",
	Radius = 40,
	DurationSeconds = 6,
	TickSeconds = 0.25,
	DamagePerTick = 40,
	CutEveryTicks = 2,
	CutsPerPulse = 2,
	CutsPerCast = 10,
	ShakeIntensity = 0.5,
	ObeliskHeight = 16,
	ObeliskRiseSeconds = 0.6,
	ObeliskFloat = 3,
}
CreatorConfig.Slash = { RangeStuds = 80, WidthStuds = 5, Damage = 85, MaxCuts = 3 }
CreatorConfig.Burst = { Radius = 18, Damage = 70, Knockback = 90, KnockUp = 35, PropDamage = 150 }
CreatorConfig.Cut = {
	MinPartAxis = 1,
	MaxPartAxis = 120,
	MaxPartVolume = 60000,
	MinPieceThickness = 0.4,
	MaxDebris = 60,
	DebrisLifetimeSeconds = 25,
	SupportSearchParts = 40,
	SupportPadding = 0.15,
	SlideTiltDegrees = 10,
	SlideImpulse = 35,
	MaxCutsPerSecond = 8,
	MaxSnapshots = 400,
	FaceGlowSeconds = 1.6,
	SnapshotFolder = "CreatorCutSnapshots",
	DebrisFolder = "CreatorCutDebris",
	ExcludeNamePatterns = { "deck", "shutter", "spawn", "core", "deposit", "boundary", "barrier", "pad" },
	ExcludeAttributes = { "SwitchId", "Skin", "WarningLamp", "Indestructible", "CreatorCutPiece" },
}

-- Hand combat ---------------------------------------------------------------------------------
CreatorConfig.HandCombat = {
	Combo = {
		{ kind = "Jab", side = "Left", damage = 20, seconds = 0.22 },
		{ kind = "Jab", side = "Left", damage = 20, seconds = 0.22 },
		{ kind = "Cross", side = "Right", damage = 30, seconds = 0.3 },
		{ kind = "Uppercut", side = "Right", damage = 45, seconds = 0.42 },
	},
	ComboWindowSeconds = 0.7,
	MinStepFraction = 0.6,
	ReachStuds = 7,
	ReachSlackStuds = 1.5,
	ConeDegrees = 55,
	AimToleranceDegrees = 35,
	FinisherKnockback = 70,
	FinisherKnockUp = 32,
	CameraKick = { Jab = 0.6, Cross = 0.9, Uppercut = 1.6, Shot = 0.35 },
	Shot = { PerSecond = 12, SpeedStudsPerSecond = 600, Damage = 22, MaxRangeStuds = 500,
		MaxLivePerPlayer = 24, MaxLiveTotal = 64 },
	ArmColor = Color3.fromRGB(40, 44, 52),
	KnuckleGlow = Color3.fromRGB(0, 230, 255),
}
CreatorConfig.Assets = { -- Creator Store ids; 0 = procedural / silent
	PunchSound = 0, HandShotSound = 0, DomainSound = 0, BurstSound = 0, FreezeSound = 0, DetonateSound = 0,
	ArmsMesh = 0, PunchAnimation = 0,
}

-- Equip / creatures / eyes / tests ------------------------------------------------------------
CreatorConfig.Equip = { OutOfCombatSeconds = 3, SwapCooldownSeconds = 2, AttributeThrottleSeconds = 0.25 }
CreatorConfig.Creatures = {
	Ids = { "aerie", "buoy", "brineback", "cairn" },
	Names = { aerie = "Aerie", buoy = "Buoy", brineback = "Brineback", cairn = "Cairn" },
	Max = 4,
	SpawnDistanceStuds = 14,
	WanderRadiusStuds = 10,
	WalkSpeed = 7,
	StepHz = 15,
}
CreatorConfig.Eyes = {
	PartNames = { "Glow", "Eye", "EyeL", "EyeR", "Lens", "Scanner" },
	Colors = {
		Aerie = Color3.fromRGB(255, 196, 74),
		Buoy = Color3.fromRGB(75, 255, 220),
		Brineback = Color3.fromRGB(75, 255, 220),
		Cairn = Color3.fromRGB(188, 124, 255),
		Default = Color3.fromRGB(63, 208, 224),
	},
	LightName = "EyeRestoreLight",
	LightRange = 6,
	LightBrightness = 1.6,
}
CreatorConfig.QuickTests = { DummyDistanceStuds = 16, MaxDummies = 8 }

-- Shop stats ----------------------------------------------------------------------------------
CreatorConfig.Stats = {
	TtkHealth = 100,
	Damage = 120, -- per-shot damage (all pellets) that fills the bar
	HeadMax = 2.5, -- head multiplier that fills the bar
	FireRate = 900,
	Magazine = 100,
	Reload = 4, -- seconds at an empty bar (faster fills)
	Range = 700,
	Ttk = 2, -- seconds at an empty bar (faster fills)
	SwingRate = 150,
	Reach = 10,
}

-- UI / FX / keys ------------------------------------------------------------------------------
CreatorConfig.Ui = {
	Cyan = Color3.fromRGB(0, 240, 255),
	Magenta = Color3.fromRGB(255, 40, 200),
	Crimson = Color3.fromRGB(220, 20, 50),
	Ice = Color3.fromRGB(150, 230, 255),
	Glass = Color3.fromRGB(8, 10, 16),
	GlassTransparency = 0.18,
	Text = Color3.fromRGB(235, 245, 255),
	ConsoleSize = Vector2.new(720, 420),
	ConsoleSizeCompact = Vector2.new(600, 330),
	ConsoleDisplayOrder = 40,
	PopupDisplayOrder = 46,
	LauncherSize = 44,
	HudButton = 56,
	HudButtonMin = 44,
	HudGap = 8,
	HudColumns = 2,
	HudRightMargin = 12,
	HudClusterClearance = 300,
	HudTopClearance = 8,
	HudDisplayOrder = 7,
}
CreatorConfig.Fx = {
	MaxActiveEffects = 24,
	MaxParts = 400,
	PoolSize = 64,
	PhoneScale = 0.45,
	DomainArcs = 36,
	DomainRings = 3,
	ArcLifeSeconds = 0.35,
	TracerLifeSeconds = 0.12,
}
CreatorConfig.Keys = {
	Console = { Enum.KeyCode.Backquote },
	Ascend = { Enum.KeyCode.Space, Enum.KeyCode.ButtonA },
	Descend = { Enum.KeyCode.LeftControl, Enum.KeyCode.C, Enum.KeyCode.ButtonL2 },
	Dodge = { Enum.KeyCode.Z },
	Domain = { Enum.KeyCode.N },
	Slash = { Enum.KeyCode.K },
	Burst = { Enum.KeyCode.J },
	Goggles = { Enum.KeyCode.U },
	ZoomIn = { Enum.KeyCode.Equals },
	ZoomOut = { Enum.KeyCode.Minus },
	Freeze = { Enum.KeyCode.Five },
	Detonate = { Enum.KeyCode.Six },
	Track = { Enum.KeyCode.Seven },
	Punch = { Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2 },
	HandShot = { Enum.UserInputType.MouseButton2, Enum.KeyCode.F },
}

return CreatorConfig
