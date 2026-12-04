--!strict
-- BLACKLINE environment tuning (interaction + destruction). Every number the Environment services use lives here.
-- Durability itself comes from each kit's rig data (src/shared/Environment/Kit/*); this file scales it.

local EnvConfig = {}

-- --------------------------------------------------------------------------------------------- damage
EnvConfig.Damage = {
	-- multiplier applied to incoming damage by material category (bullets chip concrete, shred glass)
	MaterialMultiplier = {
		concrete = 0.45,
		brick = 0.55,
		plaster = 0.9,
		wood = 1.0,
		glass = 1.0,
		metal = 0.35,
		plastic = 1.2,
	} :: { [string]: number },
	-- per-kit override of the material multiplier: hazards should react to a few rifle hits, not a magazine
	KitMultiplier = {
		barrel_explosive = 1.0, -- 80 HP: about 4 hits of 25 to rupture
		security_camera = 1.0, -- 25 HP: one rifle hit on the head breaks it (metal alone would need 3)
		gas_cylinder = 1.0, -- body only; the valve has its own 15 HP (any solid hit)
		fuse_box = 0.8,
		metal_shelving = 0.6,
	} :: { [string]: number },
	-- hits at or above this amount count as explosive (breaching charge 1000 / 500): no material reduction,
	-- and they may skip straight through states. A charge must always fully open a wall.
	ExplosiveThreshold = 300,
	ExplosiveMultiplier = 1.0,
	-- melee hits arrive through the same hook; anything below this is ignored (bumps, 0-damage traces)
	MinimumDamage = 1,
	-- per destructible, at most this many accepted hits per second (shotgun pellets are batched by time)
	MaxHitsPerSecond = 60,
}

-- --------------------------------------------------------------------------------------------- interaction
EnvConfig.Interaction = {
	MaxDistance = 9, -- studs, also the ProximityPrompt MaxActivationDistance
	HoldSeconds = 0, -- 0 = tap
	RequireLineOfSight = true,
	Cooldown = 0.5, -- per object
	PlayerCooldown = 0.25, -- per player, across all objects
	KeyboardKey = Enum.KeyCode.E,
	GamepadKey = Enum.KeyCode.ButtonX,
	OnlyDuringMatch = false, -- set true to lock doors/switches outside an active round
	DoorCloseBlockedRetry = 0.4, -- re-check interval when a character stands in a closing door
	DoorCloseMaxWait = 3, -- after this, the door stays open (never crushes or traps a player)
	AlarmSeconds = 12,
}

-- --------------------------------------------------------------------------------------------- physics props
EnvConfig.Props = {
	MaxAwake = 20, -- simulated loose props per server (brief ENV 12)
	MaxLinearSpeed = 40, -- studs/s clamp on every awake prop (anti-launch)
	MaxAngularSpeed = 20, -- rad/s
	SleepAnchorSeconds = 3, -- re-anchor after resting this long
	MaxAwakeSeconds = 15, -- re-anchor even if still jittering
	RestSpeed = 0.35,
	ImpulsePerDamage = 0.6, -- bullet push, studs/s per damage point per unit mass, clamped below
	MaxImpulseSpeed = 18,
	WakeOnTouch = true,
	CollisionGroup = "EnvProps",
	DebrisCollisionGroup = "EnvDebris",
}

-- --------------------------------------------------------------------------------------------- electrical
EnvConfig.Electrical = {
	LampBrightness = 2.2,
	LampRange = 24,
	LampColor = Color3.fromRGB(235, 242, 255),
	LampDurability = 30,
	FlickerBelow = 0.6, -- fraction of durability: lamps flicker once damaged past this
	EmergencyColor = Color3.fromRGB(255, 50, 40),
	EmergencyBrightness = 1.6,
	EmergencyRange = 30,
}

-- --------------------------------------------------------------------------------------------- industrial hazards
EnvConfig.Hazards = {
	ChainDelay = { 0.15, 0.35 }, -- seconds before a barrel caught in another's blast goes off (random in range)
	ChainRadiusFraction = 0.6, -- explosives within this fraction of the radius are set off outright (chainReaction)
	MinFalloff = 0.25, -- explosion damage never drops below this fraction inside the radius
	LooseFolder = "EnvLoose", -- Workspace folder for props released from shelves (removed on reset)
	ReleaseImpulse = 6, -- studs/s nudge given to shelf boxes when the shelf collapses
	MinPropDensity = 0.08,
}

-- --------------------------------------------------------------------------------------------- client budgets / quality
export type QualityPreset = {
	debrisMax: number, -- cosmetic debris chunks alive at once
	debrisLifetime: number,
	marksMax: number, -- persistent surface marks
	markLifetime: number,
	particleScale: number, -- multiplier on Emit counts
	effectDistance: number, -- impacts / debris beyond this are skipped
	debrisCollide: boolean, -- cosmetic debris collides with the world (never with characters)
	lowFx: boolean?, -- Low / mobile: hazard fires and vent jets are culled beyond the effect distance, no fire lights
}

EnvConfig.Quality = {
	Low = { debrisMax = 15, debrisLifetime = 4, marksMax = 40, markLifetime = 30, particleScale = 0.4,
		effectDistance = 90, debrisCollide = false, lowFx = true } :: QualityPreset,
	Medium = { debrisMax = 35, debrisLifetime = 6, marksMax = 80, markLifetime = 60, particleScale = 0.7,
		effectDistance = 140, debrisCollide = true } :: QualityPreset,
	High = { debrisMax = 60, debrisLifetime = 8, marksMax = 150, markLifetime = 120, particleScale = 1,
		effectDistance = 200, debrisCollide = true } :: QualityPreset,
	Ultra = { debrisMax = 90, debrisLifetime = 10, marksMax = 220, markLifetime = 240, particleScale = 1.3,
		effectDistance = 260, debrisCollide = true } :: QualityPreset,
}
EnvConfig.DefaultQuality = "High"
EnvConfig.MobileQuality = "Low"

-- --------------------------------------------------------------------------------------------- surface impacts
export type SurfaceStyle = {
	dust: Color3, -- puff colour
	chips: Color3?, -- chip particles (nil = none)
	sparks: boolean,
	mark: Color3, -- impact mark colour
	markSize: number,
	sound: string, -- asset id ("" = silent until the owner adds original audio)
	volume: number,
}

EnvConfig.Surfaces = {
	concrete = { dust = Color3.fromRGB(170, 166, 158), chips = Color3.fromRGB(140, 137, 130), sparks = false,
		mark = Color3.fromRGB(45, 44, 42), markSize = 0.35, sound = "", volume = 0.6 },
	brick = { dust = Color3.fromRGB(176, 120, 96), chips = Color3.fromRGB(150, 82, 60), sparks = false,
		mark = Color3.fromRGB(60, 36, 28), markSize = 0.35, sound = "", volume = 0.6 },
	plaster = { dust = Color3.fromRGB(220, 216, 206), chips = Color3.fromRGB(230, 226, 216), sparks = false,
		mark = Color3.fromRGB(80, 78, 72), markSize = 0.3, sound = "", volume = 0.5 },
	metal = { dust = Color3.fromRGB(120, 120, 120), chips = nil, sparks = true,
		mark = Color3.fromRGB(35, 35, 38), markSize = 0.22, sound = "", volume = 0.7 },
	wood = { dust = Color3.fromRGB(150, 118, 84), chips = Color3.fromRGB(184, 140, 92), sparks = false,
		mark = Color3.fromRGB(40, 28, 18), markSize = 0.28, sound = "", volume = 0.6 },
	glass = { dust = Color3.fromRGB(210, 230, 240), chips = Color3.fromRGB(200, 225, 235), sparks = false,
		mark = Color3.fromRGB(230, 240, 245), markSize = 0.4, sound = "", volume = 0.7 },
	dirt = { dust = Color3.fromRGB(110, 92, 70), chips = Color3.fromRGB(90, 72, 52), sparks = false,
		mark = Color3.fromRGB(40, 32, 24), markSize = 0.4, sound = "", volume = 0.5 },
	-- ice (Frostline): bright, sharp chips and a pale frosted mark instead of the soft snow puff
	ice = { dust = Color3.fromRGB(214, 236, 248), chips = Color3.fromRGB(190, 225, 245), sparks = false,
		mark = Color3.fromRGB(235, 246, 252), markSize = 0.32, sound = "", volume = 0.6 },
	snow = { dust = Color3.fromRGB(240, 244, 250), chips = Color3.fromRGB(250, 252, 255), sparks = false,
		mark = Color3.fromRGB(170, 180, 195), markSize = 0.45, sound = "", volume = 0.4 },
	water = { dust = Color3.fromRGB(190, 210, 220), chips = nil, sparks = false,
		mark = Color3.fromRGB(0, 0, 0), markSize = 0, sound = "", volume = 0.5 },
	plastic = { dust = Color3.fromRGB(80, 80, 84), chips = Color3.fromRGB(60, 60, 64), sparks = false,
		mark = Color3.fromRGB(30, 30, 32), markSize = 0.2, sound = "", volume = 0.5 },
} :: { [string]: SurfaceStyle }

-- What a kit's rig.json "exposed" key adds to impacts once the face is broken (state >= fromState, 1-based):
-- a second, smaller puff of that surface's chips or sparks. Plaster shows wooden lath; concrete shows rebar.
EnvConfig.Exposed = {
	lath = { surface = "wood", fromState = 2, scale = 0.6 },
	rebar = { surface = "metal", fromState = 3, scale = 0.5 },
} :: { [string]: { surface: string, fromState: number, scale: number } }

-- Roblox Material -> surface category (for map geometry that is not a kit module)
EnvConfig.MaterialToSurface = {
	[Enum.Material.Concrete] = "concrete",
	[Enum.Material.Pavement] = "concrete",
	[Enum.Material.Slate] = "concrete",
	[Enum.Material.Cobblestone] = "concrete",
	[Enum.Material.Brick] = "brick",
	[Enum.Material.Plaster] = "plaster",
	[Enum.Material.Marble] = "plaster",
	[Enum.Material.Metal] = "metal",
	[Enum.Material.DiamondPlate] = "metal",
	[Enum.Material.CorrodedMetal] = "metal",
	[Enum.Material.Foil] = "metal",
	[Enum.Material.Wood] = "wood",
	[Enum.Material.WoodPlanks] = "wood",
	[Enum.Material.Glass] = "glass",
	[Enum.Material.Ice] = "ice",
	[Enum.Material.Ground] = "dirt",
	[Enum.Material.Grass] = "dirt",
	[Enum.Material.Mud] = "dirt",
	[Enum.Material.Sand] = "dirt",
	[Enum.Material.Snow] = "snow",
	[Enum.Material.Glacier] = "ice",
	[Enum.Material.Water] = "water",
	[Enum.Material.Plastic] = "plastic",
	[Enum.Material.SmoothPlastic] = "plastic",
} :: { [Enum.Material]: string }

-- Roblox Material used for proxy parts / collision boxes per kit material category
EnvConfig.CategoryMaterial = {
	concrete = Enum.Material.Concrete,
	brick = Enum.Material.Brick,
	plaster = Enum.Material.Plaster,
	wood = Enum.Material.WoodPlanks,
	glass = Enum.Material.Glass,
	metal = Enum.Material.Metal,
	plastic = Enum.Material.SmoothPlastic,
} :: { [string]: Enum.Material }

EnvConfig.CategoryColor = {
	concrete = Color3.fromRGB(138, 137, 134),
	brick = Color3.fromRGB(140, 74, 54),
	plaster = Color3.fromRGB(214, 210, 200),
	wood = Color3.fromRGB(110, 72, 44),
	glass = Color3.fromRGB(170, 200, 210),
	metal = Color3.fromRGB(60, 62, 66),
	plastic = Color3.fromRGB(40, 41, 44),
} :: { [string]: Color3 }

-- --------------------------------------------------------------------------------------------- tags / names
EnvConfig.Tags = {
	Destructible = "EnvDestructible", -- Model with kit state parts + collision boxes
	Door = "EnvDoor",
	Switch = "EnvSwitch",
	Lamp = "EnvLamp",
	Alarm = "EnvAlarm",
	Drawer = "EnvDrawer",
	Prop = "EnvProp", -- unanchored physics prop (chair, crate, ...)
	Protected = "EnvProtected", -- Part volume: spawns / objectives / boundaries; walls touching it never breach
	Hazard = "EnvHazard", -- kit with an explosion / valve / electrical / props block (HazardService)
	Camera = "EnvCamera", -- security camera: the head pans (CameraService / CameraFx) until broken
	Prompt = "EnvPrompt", -- every ProximityPrompt the environment creates (the client re-keys these)
	Cover = "EnvCover", -- low cover (jersey barrier): attribute CoverHeight, for bots and the HUD
}

-- Where imported kit meshes are looked up (the main session imports each <id>.glb as a Folder/Model of MeshParts).
-- Missing meshes fall back to box proxies built from the rig data, so everything works before any import.
EnvConfig.AssetRoot = "BlacklineAssets" -- ReplicatedStorage.BlacklineAssets.Destruction.<kitId> (main session import)
EnvConfig.AssetCategory = "Destruction"
EnvConfig.MeshFolderName = "EnvKitMeshes" -- legacy fallback: ReplicatedStorage.EnvKitMeshes.<kitId>.<PartName>
EnvConfig.FxFolderName = "EnvFx" -- workspace folder for client cosmetic debris / marks

return EnvConfig
