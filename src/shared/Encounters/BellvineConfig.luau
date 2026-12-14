--!strict
-- [BellvineV2] Bellvine tuning on top of Config.Bellvine: awareness, shot reaction, fury, the lunge, the reverse
-- sweep, root eruption under players who stand still, and the "volcanic" variant (Ashwater Ash Greenhouse).
-- Read by Systems/BellvineSystem (server) and Controllers/BellvineController (client).
-- Spec and test steps: docs/blackline/maps/ashwater/ENCOUNTERS.md (Bellvine v2 section).
--
-- resolve(variant) = Config.Bellvine, then Defaults, then Variants[variant]. Variants never touch the trap
-- rules (HoldSeconds, ImmunitySeconds, CutHoldSeconds, GrabWarnSeconds, the two rings before a grab).
-- The encounter folder picks the variant with its attribute Variant (e.g. "volcanic").

local Config = require(script.Parent.Parent.Config)

local Base = Config.Bellvine

local BellvineConfig = {}

-- New keys (every variant has them). Seconds and studs.
local Defaults = {
	VisualKit = "bellvine",
	CageVisualKit = "bellvine_roots",
	RootMaterial = Enum.Material.Wood,
	Embers = false, -- ember particles + scorched look (volcanic)
	-- Awareness: the head (and stems) turn toward the focus: whoever shot it last, else the nearest
	-- living combatant inside the zone. Replicated as ObjectValue "Focus" under the plant.
	FocusTick = 0.2, -- server re-pick interval (also the eruption / fury tick)
	AlertSeconds = 0.45, -- "Alert" state (one ring + head snap) when the zone goes from empty to occupied
	-- Shot reaction: a CanQuery hitbox round the trunk (never in the runtime folder, so shots reach it).
	HitboxSize = Vector3.new(3.6, 10, 3.6),
	ShotRateLimit = 0.15, -- per shooter: shots closer together than this are ignored
	FlinchMinGap = 0.1, -- at most 10 flinches a second on clients
	ProvokeSeconds = 6, -- the shooter stays the focus this long
	ProvokeIdleCut = 0.6, -- a provoked plant ends its idle pause after this many seconds
	StaggerSeconds = 1, -- shooting the exposed plant keeps it exposed this much longer
	StaggerMaxPerWindow = 2, -- ... at most this much extra per exposed window
	-- Fury: rises while someone stays in the zone and when it is shot, falls while the zone is empty.
	-- Each level shortens the idle pause and raises the double-sweep and lunge chances.
	FuryMax = 2,
	FuryPerOccupiedSeconds = 8,
	FuryShotCooldown = 2.5, -- at most one fury level from shots per this many seconds
	FuryDecaySeconds = 6,
	FuryIdleScale = 0.18, -- idle x (1 - FuryIdleScale * fury)
	FuryChanceBonus = 0.1, -- added to DoubleSweepChance and LungeChance per level
	-- Second sweep: right after a sweep, one red ring (ReverseChimeSeconds) and the arc comes back the other way.
	DoubleSweepChance = 0.2,
	ReverseChimeSeconds = 0.45,
	-- Lunge: the head locks a straight lane toward the focus (painted, filling in), then whips down it.
	LungeChance = 0.35, -- when the focus is inside the sweep radius
	LungeOutsideChance = 0.75, -- when the focus is outside the sweep radius but inside LungeRange
	LungeRange = 22,
	LungeWidth = 3.5,
	LungeHitHeight = 5,
	LungeWindupSeconds = 0.65,
	LungeStrikeSeconds = 0.18,
	LungeDamage = 25,
	LungeRecoverSeconds = 1.0,
	-- Root eruption: a combatant who stays within StillRadius for StillSeconds gets a filling root warning
	-- under their feet (EruptWarnSeconds) and then a root burst. Never under the held player, a spawn-shielded
	-- player, or anyone near the cage (so rescuers can kneel at a knot).
	EruptEnabled = true,
	StillSeconds = 2.5,
	StillRadius = 1.5,
	EruptWarnSeconds = 0.9,
	EruptRadius = 4,
	EruptMaxHeight = 5,
	EruptDamage = 20,
	EruptCooldown = 3, -- seconds after a burst before the next warning anywhere in the zone
	EruptColor = Color3.fromRGB(255, 70, 30),
	ReverseColor = Color3.fromRGB(255, 60, 60),
	LungeColor = Color3.fromRGB(255, 90, 40),
}

export type Tuning = typeof(Base) & typeof(Defaults)

-- Overrides per variant. Keys must exist in Config.Bellvine or Defaults.
BellvineConfig.Variants = {
	volcanic = {
		VisualKit = "bellvine_volcanic",
		CageVisualKit = "bellvine_roots_volcanic",
		RootMaterial = Enum.Material.CrackedLava,
		Embers = true,
		-- faster, still readable cadence
		IdleSeconds = 1.5,
		HoldingIdleSeconds = 3.5,
		FirstAttackDelay = 0.8,
		ChimeSeconds = 0.8,
		SweepSeconds = 0.5,
		SweepRecoverSeconds = 1.1,
		ReverseChimeSeconds = 0.4,
		-- bigger, harder sweep
		SweepRadius = 18,
		SweepDamage = 35,
		GrabChance = 0.55,
		DoubleSweepChance = 0.45,
		LungeChance = 0.45,
		LungeRange = 28,
		LungeDamage = 30,
		StillSeconds = 2.0,
		EruptRadius = 5,
		EruptDamage = 25,
		EruptCooldown = 2.5,
		FuryMax = 3,
		-- scorched look (knots stay green so rescue reads the same everywhere)
		TrunkColor = Color3.fromRGB(42, 36, 34),
		LeafColor = Color3.fromRGB(150, 62, 40),
		RootColor = Color3.fromRGB(56, 32, 24),
		BronzeColor = Color3.fromRGB(78, 56, 42),
		ClapperColor = Color3.fromRGB(255, 110, 30),
		SweepColor = Color3.fromRGB(255, 110, 40),
	},
} :: { [string]: { [string]: any } }

-- Merged tuning for `variant` (nil / unknown = base). Returns a fresh table each call.
function BellvineConfig.resolve(variant: string?): Tuning
	local t = table.clone(Base) :: any
	for k, v in Defaults do
		t[k] = v
	end
	local overrides = if variant then BellvineConfig.Variants[variant] else nil
	if overrides then
		for k, v in overrides do
			t[k] = v
		end
	end
	return t :: Tuning
end

return BellvineConfig
