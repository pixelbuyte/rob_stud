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
	Pool = { "Blacksite", "District09", "Frostline", "Ashwater", "EmberIsle" },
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
	Ashwater = { DisplayName = "ASHWATER CALDERA", Description = "Flooded caldera harbour with enterable sheds and piers.", Objective = "Team deathmatch. First team to the kill target wins.", Thumbnail = "rbxassetid://106048173199649" },
	EmberIsle = { DisplayName = "EMBER ISLE", Description = "Volcanic island: two bases, a town, a port and a smoking crater.", Objective = "Team deathmatch. First team to the kill target wins.", Thumbnail = "" },
} :: { [string]: { DisplayName: string, Description: string, Objective: string, Thumbnail: string } }

-- Shop (Credits only; never Robux) and daily supplies.
-- Starter Pack (PurchaseSystem). ProductId 0 = not on sale yet: the owner creates the developer product
-- in Creator Hub, confirms the price, and puts its id here. DisplayRobux is only what the shop shows
-- until the real price loads from MarketplaceService.
-- NIGHTSHIFT bike: off the current maps (owner, 2026-12-05: the maps are too small for it). The code,
-- the Blender model and /cwbike stay; set true again for bigger maps.
Config.Vehicles = {
	SpawnOnMaps = false,
}

Config.StarterPack = {
	ProductId = 0,
	DisplayRobux = 99,
	Credits = 2500,
	Items = { "tracer_gold", "tracer_violet", "charm_starter_crest" },
}

Config.Shop = {
	DailyCredits = 150,
	DailyCooldownHours = 20,
	StartingCredits = 250,
}

-- Map rotation. "Floodline" is the Core map in Workspace; the others are Models in
-- ServerStorage.CrosswireArenas (team deathmatch). Missing arenas are skipped.
Config.Arenas = {
	Rotate = true, -- false keeps every match on Floodline
	Rotation = { "Floodline", "Blacksite", "Frostline", "District09", "CanalWard", "Ashwater", "EmberIsle" },
}

-- Shared combat rules. Per-weapon numbers (damage, rpm, magazine, spread, recoil, ADS) live in
-- Weapons/Registry.luau. Bots still pace their fire with ShotsPerSecond / MagazineSize /
-- ReloadSeconds below, which mirror their weapon (Registry.BotWeapon, the AR-47 Vandal).
-- Owner rule (2026-12-03): every firearm holds MagazineSize rounds and reloads never run out; the
-- reload bar under the ammo counter shows the wait. Set UnlimitedReserve = false / MagazineSize = nil
-- to return to the per-weapon magazines and carried reserves in Weapons/Registry.
-- Revival (ReviveSystem): a lethal hit downs a player while a teammate is up; a teammate holds E to
-- revive them, another hit or the bleed-out finishes them. Bots die as before.
Config.Revive = {
	Enabled = true,
	BleedOutSeconds = 15,
	ReviveHoldSeconds = 3,
	ReviveHealth = 35,
	CrawlSpeedFactor = 0.3,
}

Config.Ammo = {
	MagazineSize = 64 :: number?,
	UnlimitedReserve = true,
}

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
	-- Look sensitivity (owner feel feedback "sensitive too much"). The player's settings sliders
	-- still multiply these and can raise them again.
	AimSensitivity = 0.45, -- ADS sensitivity with no weapon def (was 0.65)
	AdsSensitivityScale = 0.7, -- multiplies each weapon's Registry adsSensitivity (AR-47 0.62 -> 0.43, DMR 0.42 -> 0.29)
	HipMouseSensitivity = 0.8, -- hip-fire mouse in a match, via MouseDeltaSensitivity (on top of the Roblox mouse setting)
	RecoilKickDegrees = 0.7,
	RecoilRecoverPerSecond = 10,
	TracerSeconds = 0.09,
}

-- First-person viewmodel and movement feel (client-side, cosmetic).
Config.Viewmodel = {
	Scale = 0.38, -- weapons are modelled at character scale; the first-person copy is shrunk to sit in view (was 0.45; owner: "too large")
	HipYawDegrees = 3, -- barrel angled slightly in toward the crosshair at hip
	-- Extra camera-space push at hip (X right, Y up, Z back), on top of each weapon's Registry hipOffset, so the
	-- held item sits lower and further right and the middle of the screen stays clear. ADS ignores it.
	HipNudge = Vector3.new(0.1, -0.12, 0.02),
	MeleeNudge = Vector3.new(0.16, -0.2, 0.06),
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

-- Combat core (EQUIPMENT_SPEC.md sections 2 and 8): crouch pose and recoil climb.
Config.CombatCore = {
	CrouchHipDrop = 0.9, -- studs the body lowers (local HipHeight); the camera adds the rest of CrouchCameraDrop
	CrouchWaistLean = 12, -- degrees the upper body leans forward while crouched
	CrouchBlendRate = 12, -- pose blend speed (1/s)
	CrouchMaxPerSecond = 8, -- server rate limit on CrouchState
	-- Recoil feel (owner feedback "the recoil it goes up too much"); per-weapon numbers are in Registry.
	RecoilRecoverDelay = 0.08, -- seconds after the last kick before the camera starts to come back (was 0.13)
	RecoilRecoverProportional = 3, -- extra recovery, degrees per second per degree still kicked (big kicks return faster)
	RecoilYawCapFraction = 0.4, -- horizontal kick is held within this fraction of the weapon's climb cap
	RecoilSwayStep = 0.37, -- step along the per-weapon sway pattern per shot (smaller = smoother drift)
	RecoilPatternReset = 0.35, -- seconds without a shot before the sway pattern starts again from shot 1
	RecoilPatternCycles = 1.6, -- ... or this many of the weapon's fire cycles, if longer (pumps, bolts)
	-- Weapon switching: the only wait after a swap is this delay before the new item can fire,
	-- per Registry category (client and server use the same numbers).
	EquipDelay = {
		Rifle = 0.3,
		Shotgun = 0.35,
		Marksman = 0.35,
		Sidearm = 0.25,
		Melee = 0.25,
	} :: { [string]: number },
	EquipDelayDefault = 0.3,
	-- Switching away from the melee during its power windup: the server applies the switch this long
	-- after the windup ends (the power resolves first), and the client waits this much longer again
	-- before the new item fires, so its first shot never reaches the server while the melee is still held.
	PowerSwitchSlack = 0.05,
	PowerSwitchClientMargin = 0.06,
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
	DisplayName: string, -- what players see (BLUE / RED)
	PickName: string, -- TeamPick remote argument (Blue / Red)
	BrickColor: string,
	Color: Color3,
	Dim: Color3,
	Symbol: string,
	Letter: string,
}

-- World scale for anything specified in metres (melee power radii, dash lengths): a stud is 0.28 m.
Config.Scale = {
	StudsPerMeter = 3.57,
}

-- Internal team ids stay Teal / Amber (spawn pads match on BrickColor). Players see BLUE and RED.
Config.Teams = {
	Teal = {
		Name = "Teal",
		DisplayName = "BLUE",
		PickName = "Blue", -- TeamPick remote argument
		BrickColor = "Teal",
		Color = Color3.fromRGB(52, 138, 255),
		Dim = Color3.fromRGB(18, 52, 110),
		Symbol = "▲",
		Letter = "T",
	},
	Amber = {
		Name = "Amber",
		DisplayName = "RED",
		PickName = "Red",
		BrickColor = "Deep orange",
		Color = Color3.fromRGB(236, 62, 58),
		Dim = Color3.fromRGB(104, 26, 24),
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
	-- Touch look (owner feedback "sensitive too much"); Setting_touchSensitivity multiplies both.
	FireLookSensitivity = 0.72, -- multiplier on the default touch-camera rate for drags that start on FIRE (was 1)
	TouchLookSensitivity = 0.72, -- multiplier on the default touch camera's free look (open-screen drags) in a match
	DroneLookSensitivity = 0.26, -- degrees per touch pixel (was 0.3)
	DroneMouseSensitivity = 0.19, -- degrees per mouse pixel (was 0.22)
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
		SlotCardActive = "rbxassetid://110743416534482",
		-- Equipment flow sprites (EQUIPMENT_SPEC.md). Empty until uploaded; the UI falls back to shapes/text.
		RoundButton = "rbxassetid://125083482436781",
		RoundButtonRing = "rbxassetid://90941968580890",
		PowerDiamond = "rbxassetid://99327968669860",
		PowerDiamondGlow = "rbxassetid://118365634976947",
		PowerRing = "rbxassetid://108010236290130", -- power_ring.png: the WINDUP / COOLDOWN sweep ring; empty = the bottom-to-top fill
		CreditChip = "rbxassetid://127774156722183",
		SlotCard = "rbxassetid://131973920588792",
		TeamCard = "rbxassetid://131839520678740",
		-- Per-item inventory icons rendered from the real models, keyed by item id.
		ItemIcons = {
			ar47_vandal = "rbxassetid://77688430707721",
			dmr14_hunter = "rbxassetid://83876955626825",
			m45_enforcer = "rbxassetid://71101491767100",
			p9_sidekick = "rbxassetid://123212533848925",
			r90_striker = "rbxassetid://136155862431247",
			sg12_breaker = "rbxassetid://123823324199840",
			sr7_longshot = "rbxassetid://117584607188273",
			titan12 = "rbxassetid://93499080516815",
			vx9_specter = "rbxassetid://79716702374137",
			shadow_tanto = "rbxassetid://92038937514968",
			phantom_karambit = "rbxassetid://116138048791890",
			raven_blade = "rbxassetid://111808262613208",
			frost_axe = "rbxassetid://130411259733167",
			tactical_baton = "rbxassetid://82919136889626",
			obsidian_blade = "rbxassetid://122263873223838",
			crimson_fang = "rbxassetid://125606199368023",
			recon_drone = "rbxassetid://125896114978528",
			breach_charge = "rbxassetid://139407416958536",
			decoy_projector = "rbxassetid://121350469528306",
			ghost_module = "rbxassetid://109293927846916",
			smoke_grenade = "rbxassetid://78169222868928",
			flashbang = "rbxassetid://117332909662920",
			field_medkit = "rbxassetid://75533607734676",
		} :: { [string]: string },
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
			power_dash = "rbxassetid://84888016859781",
			power_erupt = "rbxassetid://86996850771039",
			power_pulse = "rbxassetid://71393411803349",
			power_slam = "rbxassetid://77531864335290",
			cart = "rbxassetid://135062520534044",
			check = "rbxassetid://134480528812057",
			fire_bolt = "rbxassetid://120310107456488",
			gadget = "rbxassetid://130855096258569",
			lock = "rbxassetid://85635706333500",
			melee = "rbxassetid://104035822473302",
			plus = "rbxassetid://113990359887093",
			podium = "rbxassetid://83971513434578",
			reset = "rbxassetid://105048937038565",
			rotate = "rbxassetid://113651495235304",
			wallet = "rbxassetid://90469507291045",
			zoom = "rbxassetid://138884049853518",
		} :: { [string]: string },
	},
}

-- Team picker, match earnings and leaderboards (EQUIPMENT_SPEC.md sections 6 and 7; session builder's block).
Config.SessionFlow = {
	AssistWindowSeconds = 6, -- damage this recent counts as an assist when someone else gets the kill
	JoinPickSeconds = 15, -- a player joining a running match picks a team within this, else the smaller team
	PickCooldown = 0.25, -- seconds between accepted TeamPick requests per player
	PickBlurSize = 12, -- local BlurEffect behind the team picker
	PanelFillDesktop = 0.86, -- vote and results panels: share of the screen width on desktop
	PanelFillPhone = 0.92, -- and on a phone
	LeaderboardTop = 10,
	LeaderboardScan = 100, -- entries read to find your own rank
	LeaderboardCacheSeconds = 60,
	LeaderboardRequestCooldown = 0.5,
	CrateLidHoldSeconds = 2.5, -- the daily-supplies crate lid stays open this long
}

-- Solo start and the bot marker (SessionSystem, BotSystem, shared/BotNames; HQScreen, scoreboard, kill feed).
-- Config.Match.MinPlayers still starts a multi-human session at once; these only cover a short queue.
Config.Session = {
	SoloStart = true, -- false: a short queue waits for Config.Match.MinPlayers humans (the old behaviour)
	SoloStartSeconds = 8, -- a queue below MinPlayers starts with bots after this; at once when every human is queued
	BotTag = "BOT", -- the small marker in front of a bot's name in the scoreboard and kill feed ("" hides it)
	BotTagColor = Color3.fromRGB(150, 156, 168), -- grey
	BotTagScale = 0.75, -- tag text size relative to the name, where the name has a fixed size
}

-- HUD and controls (EQUIPMENT_SPEC.md sections 2 and 4; ControlsController / HudController).
Config.Hud = {
	-- Melee power diamond: colour and short label per power id (ui_button_icons.png).
	PowerColors = {
		kinetic_pulse = Color3.fromRGB(255, 184, 48), -- Pulse amber
		glacial_slam = Color3.fromRGB(80, 214, 255), -- Slam cyan
		shadow_dash = Color3.fromRGB(176, 112, 255), -- Dash violet
		magma_eruption = Color3.fromRGB(255, 104, 36), -- Erupt orange
	} :: { [string]: Color3 },
	PowerLabels = {
		kinetic_pulse = "PULSE",
		glacial_slam = "SLAM",
		shadow_dash = "DASH",
		magma_eruption = "ERUPT",
	} :: { [string]: string },
	PowerDefaultColor = Color3.fromRGB(255, 122, 26),
	PowerSize = 60, -- diamond holder, base pixels
	SlotCard = Vector2.new(56, 46), -- quickbar slot card, base pixels
	SlotChip = 46, -- the smaller Gadget2 quick-use chip
	SprintSize = 48, -- the small SPRINT button right of the joystick
	CrouchSize = 54,
	LowHealthShare = 0.25, -- the health bar turns red at or below this share
}

-- Melee POWER diamond ready pulse and the MELEE quick-strike button (ITEM_BUILD_GUIDE.md 3.4 and 4;
-- ControlsController / InputController).
Config.MeleeButtons = {
	ReadyPulseSeconds = 0.25, -- a cooldown ends: the diamond scales 1 -> ReadyPulseScale -> 1 over this
	ReadyPulseScale = 1.08,
	ReadyFlashSeconds = 0.15, -- ... and the glow layer flashes, fading out over this
	MeleeSize = 60, -- MELEE round button (touch cluster), base pixels
	-- Quick strike (V / MELEE): fire reads as held for the melee's equip time plus this share of one
	-- swing, so exactly one swing lands (the next could only start a full swing later).
	StrikeSwingShare = 0.5,
	StrikeWindowFallback = 0.6, -- seconds, when the melee's timings can't be read
}

-- [HazardDamageSystem] Player damage from environment explosions (Environment.Exploded) and barrel fires.
Config.Hazards = {
	MinFalloff = 0.25, -- linear falloff: damage * max(MinFalloff, 1 - distance / radius)
	SelfDamageScale = 0.5, -- the player who set the barrel off always takes this share (friendly fire or not)
	MaxRadius = 60, -- sanity clamps on Exploded arguments (studs / damage)
	MaxDamage = 400,
	BurnDamage = 5, -- per tick while a combatant's HumanoidRootPart is within BurnRadius of a burning barrel
	BurnTick = 0.5, -- seconds
	BurnRadius = 4, -- studs
	KillerNames = { -- kill feed name when nobody gets the credit
		barrel_explosive = "Explosive barrel",
		barrel_fire = "Fire",
		bike_explosion = "NIGHTSHIFT wreck",
		lava = "Lava", -- Ember Isle volcano (EmberIsle.Volcano.LavaDamage)
	} :: { [string]: string },
	DefaultKillerName = "Hazard",
	DevBoomDistance = 10, -- /cwboom: studs in front of the player (radius 14, so about 20 damage at the root)
	DevBoomDamage = 1000, -- environment damage that ruptures the barrel outright
	DevBoomCleanup = 8, -- seconds before the dev barrel is removed (its fire burns 6)
}

Config.Dev = {
	-- Studio-only chat commands (/cwsolo, /cwend, /cwbridge, ...). Never active in live servers.
	EnableStudioCommands = true,
}

-- Health recovery (docs/blackline/HEALTH_PROGRESSION_SPEC.md section 1; HealthSystem). Players and
-- bots alike. The Field Medkit's own numbers (25 HP over 2 s, 1 charge) are in its Gadgets def.
Config.Health = {
	RegenDelay = 5, -- seconds with no damage before recovery starts; every hit restarts it
	RegenPerSecond = 5, -- HP per second while recovering, up to MaxHealth
	TickSeconds = 0.1, -- server step for recovery and medkit healing
	FullEpsilon = 0.5, -- HP this close to MaxHealth counts as full (medkit refused, label hidden)
	DamageTrailSeconds = 0.6, -- HUD: the trailing "damage taken" segment fades over this
	HealLingerSeconds = 0.8, -- HUD: "+N HP" stays this long after a heal ends
}

return Config
