--!strict
-- CROSSWIRE tuning values. Everything here is a starting point for playtesting.
-- The client can read this module (it lives in ReplicatedStorage); the server
-- re-checks every rule it enforces, so editing a client copy changes nothing.

local Config = {}

Config.Match = {
	MinPlayers = 2, -- configurable minimum for local tests (Studio "Server & Clients" with 2 clients)
	MaxPlayers = 8, -- intended 4v4
	MatchSeconds = 240,
	SuddenDeathSeconds = 30,
	ScoreToWin = 3, -- Core captures (Floodline)
	TdmKillsToWin = 30, -- team deathmatch kill target (gem 1.0 arenas)
	PreMatchSeconds = 6,
	PostMatchSeconds = 8,
	RespawnSeconds = 5,
	SpawnShieldSeconds = 2, -- ForceField on spawn; removed early when the player fires
	DisableHealthRegen = true, -- 4 hits always kills; no passive regen between fights
	WalkSpeed = 16,
	JumpPower = 50,
}

-- Post-match map vote (VoteSystem / VoteController). Replaces the plain PostMatch wait.
Config.Vote = {
	Seconds = 20,
	Options = 3, -- maps offered each time (the map just played is left out when there are enough)
	-- The session vote (docs/blackline/FLOW_SPEC.md) offers these, filtered to arenas that exist.
	Pool = { "Blacksite", "District09", "Frostline" },
	CastCooldown = 0.25, -- seconds between accepted VoteCast requests per player
	RevealSeconds = 3.5, -- how long the winner reveal stays up
}

-- Player flow: opening -> HQ -> queue -> vote -> briefing -> match -> results (FLOW_SPEC.md).
Config.Flow = {
	BriefingSeconds = 15,
	ResultsSeconds = 25,
	OpeningMinSeconds = 1.5,
}

-- Per-map presentation for the vote cards and the briefing. Thumbnails are in-game captures of
-- each map's landmark (uploaded by the main session); an empty id shows a styled placeholder.
Config.Maps = {
	Floodline = { DisplayName = "FLOODLINE STATION", Description = "Flooded metro plaza split by a canal.", Objective = "Carry the Core to your deposit pad. First to 3 captures wins.", Thumbnail = "rbxassetid://82756406522436" },
	Blacksite = { DisplayName = "BLACKSITE", Description = "Fenced research compound with a central yard.", Objective = "Team deathmatch. First team to the kill target wins.", Thumbnail = "rbxassetid://101435659707827" },
	District09 = { DisplayName = "DISTRICT 09", Description = "Brick warehouse district with tight alleys and a sky bridge.", Objective = "Team deathmatch. First team to the kill target wins.", Thumbnail = "rbxassetid://118202104054380" },
	Frostline = { DisplayName = "FROSTLINE", Description = "Snowbound mountain outpost with long sightlines.", Objective = "Team deathmatch. First team to the kill target wins.", Thumbnail = "rbxassetid://90620878671060" },
	CanalWard = { DisplayName = "CANAL WARD", Description = "Old town canals, bridges and courtyards.", Objective = "Team deathmatch. First team to the kill target wins.", Thumbnail = "rbxassetid://82089019530137" },
} :: { [string]: { DisplayName: string, Description: string, Objective: string, Thumbnail: string } }

-- Shop (Credits only; never Robux) and daily supplies.
Config.Shop = {
	DailyCredits = 150,
	DailyCooldownHours = 20,
	StartingCredits = 250,
}

-- Map rotation. "Floodline" is the Core map in Workspace; the others are Models in
-- ServerStorage.CrosswireArenas (team deathmatch). Missing arenas are skipped.
Config.Arenas = {
	Rotate = true, -- false keeps every match on Floodline
	Rotation = { "Floodline", "Blacksite", "Frostline", "District09", "CanalWard" },
}

-- Shared combat rules. Per-weapon numbers (damage, rpm, magazine, spread, recoil, ADS) live in
-- Weapons/Registry.luau. Bots still pace their fire with ShotsPerSecond / MagazineSize /
-- ReloadSeconds below, which mirror their weapon (Registry.BotWeapon, the AR-47 Vandal).
Config.Blaster = {
	MaxHealth = 100,
	Damage = 21,
	ShotsPerSecond = 10,
	MagazineSize = 30,
	ReloadSeconds = 2.1,
	Range = 420,
	-- Server fire-rate token bucket. Allows up to this many shots to arrive bunched
	-- by network jitter without raising the sustained rate above ShotsPerSecond.
	BurstTolerance = 4,
	-- Long-run cap on top of the bucket: at most ShotsPerSecond * (window + slack) shots per window.
	RateWindowSeconds = 2,
	RateWindowSlack = 0.25,
	-- Hard cap on raw FireShot events per second (junk included) before the server stops replying.
	MaxEventsPerSecond = 30,
	-- Max studs between the reported shot origin and the shooter's head on the server;
	-- the head -> origin segment must also be clear of geometry.
	MaxOriginOffset = 6,
	-- Lag tolerance: a client-claimed character hit is accepted when the claimed point lies
	-- on the shot ray with nothing solid in front of it, nothing solid between it and the
	-- target, and the target moved no further than speed * ping + LagHitBase from it.
	LagHitBase = 2,
	LagHitMax = 6,
	ClaimRayTolerance = 2.5,
	FriendlyFire = false,
	-- Client feel (cosmetic only)
	DefaultFov = 72,
	AimFov = 55,
	AimSensitivity = 0.65,
	RecoilKickDegrees = 0.7,
	RecoilRecoverPerSecond = 10,
	TracerSeconds = 0.09,
}

-- First-person viewmodel and movement feel (client-side, cosmetic).
Config.Viewmodel = {
	Scale = 0.45, -- weapons are modelled at character scale; the first-person copy is shrunk to sit in view
	HipYawDegrees = 3, -- barrel angled slightly in toward the crosshair at hip
	ArmThickness = 0.6, -- blocky R15-style sleeve, before Scale
	HandSize = 0.5,
	-- Forearms run from the hand back toward an elbow below the screen edge (camera space directions).
	RightForearm = Vector3.new(0.45, -0.8, 0.55),
	LeftForearm = Vector3.new(-0.55, -0.85, 0.3),
	ForearmLength = 1.8, -- before Scale
	SleeveColor = Color3.fromRGB(38, 40, 44),
	SwayAmount = 0.7,
	BobAmount = 0.6,
}
Config.Movement = {
	SprintMultiplier = 1.32,
	AimMultiplier = 0.75,
	CrouchMultiplier = 0.55,
	CrouchCameraDrop = 1.3, -- studs the first-person camera lowers while crouched
}

Config.Core = {
	PickupRadius = 5,
	DepositRadius = 6,
	DepositHeight = 7,
	UnattendedReturnSeconds = 10,
	CarrierWalkSpeed = 16, -- same as everyone for the first playtest
	HoverHeight = 2.5,
	DropSearchDepth = 60,
	OutOfBoundsY = -12,
	-- Carrier movement checks (the client owns its character physics, so the server
	-- verifies the Core could really have travelled that far).
	SpeedSampleSeconds = 0.25,
	SpeedTolerance = 1.7, -- multiplier on WalkSpeed (sprint x weapon move speed reaches ~1.48)
	SpeedSlackStuds = 4, -- extra studs per sample for jitter, knockback, ramps
	MinCarrySpeedFactor = 1.5, -- a score needs at least distance / (speed * factor) seconds of carry
}

Config.Switches = {
	Bridge = {
		WarningSeconds = 1,
		RetractedSeconds = 6,
		CooldownSeconds = 12, -- measured from activation, includes warning and retracted time
		MoveSeconds = 0.35,
	},
	Shutter = {
		WarningSeconds = 1,
		CooldownSeconds = 12,
		MoveSeconds = 0.35,
	},
	-- Occupancy checks before the deck returns or a shutter closes.
	OccupancyRetrySeconds = 0.25,
	ShutterMaxDeferSeconds = 1.5, -- shutter swap is skipped if the doorway stays blocked
	DeckMaxDeferSeconds = 3, -- after this the deck returns and lifts anyone inside its volume
}

export type TeamInfo = {
	Name: string,
	BrickColor: string,
	Color: Color3,
	Dim: Color3,
	Symbol: string,
	Letter: string,
}

Config.Teams = {
	Teal = {
		Name = "Teal",
		BrickColor = "Teal",
		Color = Color3.fromRGB(32, 230, 210),
		Dim = Color3.fromRGB(12, 92, 86),
		Symbol = "▲",
		Letter = "T",
	},
	Amber = {
		Name = "Amber",
		BrickColor = "Deep orange",
		Color = Color3.fromRGB(255, 132, 36),
		Dim = Color3.fromRGB(112, 54, 16),
		Symbol = "◆",
		Letter = "A",
	},
} :: { [string]: TeamInfo }
Config.TeamOrder = { "Teal", "Amber" }

Config.Colors = {
	Switch = Color3.fromRGB(255, 206, 48), -- warning amber + black stripes = shootable / switch-controlled
	SwitchCooldown = Color3.fromRGB(78, 64, 26),
	Warning = Color3.fromRGB(255, 72, 72),
	Core = Color3.fromRGB(220, 245, 255),
	Neutral = Color3.fromRGB(230, 236, 245),
	Hit = Color3.fromRGB(255, 255, 255),
	Kill = Color3.fromRGB(255, 70, 70),
}

-- Placeholder sounds that ship with the Roblox client (rbxasset://), so the game
-- has audio without uploading anything. Swap Ids for Creator Store audio later.
export type SoundSpec = { Id: string, Volume: number, Speed: number }
Config.Sounds = {
	Fire = { Id = "rbxasset://sounds/volume_slider.ogg", Volume = 0.35, Speed = 1.9 },
	Hit = { Id = "rbxasset://sounds/volume_slider.ogg", Volume = 0.7, Speed = 2.8 },
	Eliminate = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.25, Speed = 1.7 },
	Empty = { Id = "rbxasset://sounds/volume_slider.ogg", Volume = 0.45, Speed = 0.6 },
	Reload = { Id = "rbxasset://sounds/action_footsteps_plastic.mp3", Volume = 0.5, Speed = 1.5 },
	Switch = { Id = "rbxasset://sounds/volume_slider.ogg", Volume = 0.8, Speed = 1.5 },
	WarningBeep = { Id = "rbxasset://sounds/volume_slider.ogg", Volume = 1, Speed = 1.15 },
	DeckMove = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.45, Speed = 0.55 },
	ShutterMove = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.35, Speed = 0.8 },
	Splash = { Id = "rbxasset://sounds/impact_water.mp3", Volume = 0.6, Speed = 1 },
	Score = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.3, Speed = 1.3 },
	-- BLACKLINE weapons (placeholders until the audio pass)
	FireRifle = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.16, Speed = 2.6 },
	FireSmg = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.13, Speed = 3.1 },
	FireShotgun = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.32, Speed = 1.35 },
	FireMarksman = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.3, Speed = 1.8 },
	FirePistol = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.15, Speed = 2.9 },
	Swing = { Id = "rbxasset://sounds/swoosh.wav", Volume = 0.5, Speed = 1.2 },
	Equip = { Id = "rbxasset://sounds/action_footsteps_plastic.mp3", Volume = 0.35, Speed = 1.9 },
	MagOut = { Id = "rbxasset://sounds/action_footsteps_plastic.mp3", Volume = 0.45, Speed = 1.2 },
	MagIn = { Id = "rbxasset://sounds/action_footsteps_plastic.mp3", Volume = 0.55, Speed = 1.7 },
	Pump = { Id = "rbxasset://sounds/action_footsteps_plastic.mp3", Volume = 0.55, Speed = 0.9 },
} :: { [string]: SoundSpec }

-- Blender kit contract (see tools/blender/build_station_kit.py and assets/kit/kit_manifest.json).
-- Sizes are W x H x D in studs; SkinBinder scales meshes to the gameplay part anyway,
-- so these are used to sanity-check imports (KitCheck) and to detect axis mix-ups.
Config.Kit = {
	FolderName = "CrosswireKit", -- ServerStorage.CrosswireKit (or ReplicatedStorage.CrosswireKit)
	HideGrayboxWhenSkinned = true,
	Modules = {
		WallPanel = { Size = Vector3.new(8, 12, 1), Mode = "Tile" },
		FloorTrim = { Size = Vector3.new(8, 0.5, 2), Mode = "Tile" },
		Railing = { Size = Vector3.new(8, 3.5, 0.5), Mode = "Tile" },
		PipeBank = { Size = Vector3.new(8, 3, 1.5), Mode = "Tile" },
		BridgeDeckSkin = { Size = Vector3.new(12, 1.6, 16), Mode = "Fit" },
		ShutterSkin = { Size = Vector3.new(6, 10, 0.8), Mode = "Fit" },
		SignalLamp = { Size = Vector3.new(2, 4, 1.5), Mode = "Fit" },
		SubwayCarShell = { Size = Vector3.new(30, 10, 10), Mode = "Fit" },
		-- Outdoor plaza art pass
		StoneArch = { Size = Vector3.new(8, 10, 2), Mode = "Tile" },
		StonePanel = { Size = Vector3.new(8, 12, 1), Mode = "Tile" },
		PavingTile = { Size = Vector3.new(16, 0.3, 16), Mode = "Grid" },
		SignalBooth = { Size = Vector3.new(6, 8, 6), Mode = "Fit" },
		WarningLamp = { Size = Vector3.new(1.2, 1.6, 1.2), Mode = "Fit" },
		Planter = { Size = Vector3.new(8, 3, 3), Mode = "Fit" },
		TicketKiosk = { Size = Vector3.new(3, 7, 3), Mode = "Fit" },
		Awning = { Size = Vector3.new(10, 1.5, 5), Mode = "Fit" },
	} :: { [string]: { Size: Vector3, Mode: string } },
	-- Roblox look for each Blender material role (object name suffix "<Module>_<Role>").
	Roles = {
		Concrete = { Material = Enum.Material.Concrete, Color = Color3.fromRGB(120, 124, 130) },
		Enamel = { Material = Enum.Material.SmoothPlastic, Color = Color3.fromRGB(232, 226, 210) },
		Sign = { Material = Enum.Material.SmoothPlastic, Color = Color3.fromRGB(24, 54, 96) },
		Metal = { Material = Enum.Material.Metal, Color = Color3.fromRGB(70, 76, 84) },
		Grate = { Material = Enum.Material.DiamondPlate, Color = Color3.fromRGB(90, 96, 104) },
		Dark = { Material = Enum.Material.SmoothPlastic, Color = Color3.fromRGB(28, 30, 34) },
		Neon = { Material = Enum.Material.Neon, Color = Color3.fromRGB(230, 236, 245) },
		Glass = { Material = Enum.Material.Glass, Color = Color3.fromRGB(120, 170, 190), Transparency = 0.4 },
		Water = { Material = Enum.Material.Glass, Color = Color3.fromRGB(40, 120, 130), Transparency = 0.35 },
		Paint = { Material = Enum.Material.SmoothPlastic, Color = Color3.fromRGB(70, 110, 120) },
		Rust = { Material = Enum.Material.CorrodedMetal, Color = Color3.fromRGB(120, 70, 40) },
		Stone = { Material = Enum.Material.Limestone, Color = Color3.fromRGB(226, 214, 186) },
		Terracotta = { Material = Enum.Material.Brick, Color = Color3.fromRGB(186, 98, 64) },
		Blue = { Material = Enum.Material.Metal, Color = Color3.fromRGB(44, 92, 168) },
		Hazard = { Material = Enum.Material.SmoothPlastic, Color = Color3.fromRGB(250, 186, 30) },
		Foliage = { Material = Enum.Material.Grass, Color = Color3.fromRGB(74, 128, 64) },
	} :: { [string]: { Material: Enum.Material, Color: Color3, Transparency: number? } },
}

-- Server AI players that top teams up so the game is playable solo or in small servers.
-- They use the same blaster rules (rate, magazine, reload, damage) as humans.
export type BotSkill = {
	ReactionSeconds: number, -- delay before shooting a newly seen enemy
	AimErrorDegrees: number, -- random cone around the aim point
	SightRange: number,
	EngageRange: number, -- inside this they stop and strafe-fight; beyond it they keep moving
	SwitchUse: number, -- multiplier on how eagerly they shoot the switches
}
Config.Bots = {
	Enabled = true,
	FillToTeamSize = 4, -- humans + bots per team; 0 turns bots off
	MinHumans = 1, -- bots never play a match on their own
	DefaultSkill = "Normal",
	Skills = {
		Easy = { ReactionSeconds = 0.7, AimErrorDegrees = 6.5, SightRange = 110, EngageRange = 55, SwitchUse = 0.5 },
		Normal = { ReactionSeconds = 0.45, AimErrorDegrees = 4, SightRange = 140, EngageRange = 70, SwitchUse = 1 },
		Hard = { ReactionSeconds = 0.25, AimErrorDegrees = 2.4, SightRange = 170, EngageRange = 85, SwitchUse = 1.4 },
	} :: { [string]: BotSkill },
}

Config.Input = {
	-- One FIRE pad on touch by default. The optional left button lets players fire
	-- with the left thumb while the right thumb drags to aim; off until playtests ask for it.
	LeftFireButton = false,
}

-- Player controls UI (ControlsController). Sizes are base pixels on a 390-pixel-tall phone
-- screen; everything scales with the screen's short side between MinScale and MaxScale.
Config.Controls = {
	BaseShortSide = 390,
	MinScale = 0.78,
	MaxScale = 1.3,
	DesktopScale = 1.05,
	FireSize = 108,
	ButtonSize = 60,
	JoystickSize = 100,
	AutoSprintSeconds = 0.35, -- holding the stick straight ahead this long starts a sprint
	JoystickDeadzone = 0.12,
	DroneButtonSize = 62,
	ButtonTransparency = 0.18,
	DisabledTransparency = 0.6,
	FireLookSensitivity = 1, -- multiplier on the default touch-camera rate for drags that start on FIRE
	DroneLookSensitivity = 0.3, -- degrees per touch pixel
	DroneMouseSensitivity = 0.22, -- degrees per mouse pixel
	DroneFov = 80,
	DesktopHintSeconds = 30,
	-- Sprites uploaded from assets/ui/blackline (tools/ui/make_blackline_sprites.py). An empty id
	-- falls back to plain rounded shapes, so the controls still work before an upload.
	Images = {
		HexButton = "rbxassetid://97832454928906",
		HexFill = "rbxassetid://101854662227225",
		HexBorder = "rbxassetid://73705617449692",
		FireButton = "rbxassetid://127182706871758",
		CircleFill = "rbxassetid://102355454152192",
		CircleBorder = "rbxassetid://118575542371620",
		Panel = "rbxassetid://104048470088386", -- 96x48, SliceCenter 16,16,80,32
		PanelFill = "rbxassetid://128775272102929",
		ScorePlate = "rbxassetid://117999107664674", -- 160x64, SliceCenter 18,6,142,46
		Slash = "rbxassetid://90242749461665",
		BarFill = "rbxassetid://105483759284616",
		JoystickBase = "rbxassetid://83284388975654",
		JoystickKnob = "rbxassetid://90229266763903",
		EmblemAmber = "rbxassetid://99515449575991",
		EmblemTeal = "rbxassetid://117577331695092",
		Diamond = "rbxassetid://75679543466118",
		Icons = {
			bullet = "rbxassetid://79969251792184",
			crosshair = "rbxassetid://111372941180286",
			reload = "rbxassetid://99705789414922",
			grenade = "rbxassetid://90621783836077",
			drone = "rbxassetid://77728288780085",
			charge = "rbxassetid://98891659325539",
			sprint = "rbxassetid://97419323382623",
			jump = "rbxassetid://118217746100118",
			crouch = "rbxassetid://97838563114499",
			scope = "rbxassetid://123999500994680",
			knife = "rbxassetid://136799772621458",
			up = "rbxassetid://73046591532409",
			down = "rbxassetid://109078230890993",
			exit = "rbxassetid://103494158302764",
			rifle = "rbxassetid://72852216748533",
			pistol = "rbxassetid://96391397352014",
		} :: { [string]: string },
	},
}

Config.Dev = {
	-- Studio-only chat commands (/cwsolo, /cwend, /cwbridge, ...). Never active in live servers.
	EnableStudioCommands = true,
}

return Config
