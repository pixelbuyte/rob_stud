--!strict
-- Canal Ward weather: shared tuning. Put this ModuleScript in ReplicatedStorage as "WeatherConfig".
-- WeatherServer (ServerScriptService) drives the storm state; WeatherClient (StarterPlayerScripts) draws it.
--
-- Asset ids: upload exports/roblox/textures/*.png as Decals/Images (Asset Manager -> Import) and paste the
-- rbxassetid:// ids below. Sounds: pick rain / thunder / drip loops from the Creator Store that you have rights to
-- and paste their ids. Empty strings are fine: the matching effect is skipped.

local WeatherConfig = {
	Textures = {
		RainStreak = "", -- exports/roblox/textures/rain_streak.png
		Splash = "", -- splash.png
		Ripple = "", -- ripple.png
		Drip = "", -- drip.png
		Mist = "", -- mist.png
	},
	Sounds = {
		RainLoop = "", -- steady rain bed (looped)
		RainOnRoof = "", -- played instead of RainLoop when the camera is under cover (looped)
		Thunder = { "", "" }, -- one is picked per strike
	},

	-- storm state (server)
	Rain = {
		Min = 0.45, -- 0..1 intensity range of the slow random walk
		Max = 1.0,
		DriftSeconds = 40, -- how long one intensity target is held
		BurstChance = 0.25, -- chance that a new target is a downpour burst (Max)
	},
	Wind = {
		Base = Vector3.new(6, 0, -2), -- studs/s, Roblox axes (Blender wind (0.22, 0.08) -> x, -y)
		GustAmplitude = 7,
		GustPeriod = 9,
	},
	Lightning = {
		Enabled = true,
		MinGap = 18, -- seconds between strikes
		MaxGap = 55,
		MinRain = 0.6, -- only when the rain is at least this heavy
		Radius = { 350, 900 }, -- strike distance from the map centre, studs
		SpeedOfSound = 1200, -- studs/s (1 stud ~ 0.28 m): a strike 900 studs away rumbles ~0.75 s later
	},

	-- client effects
	Particles = {
		RainRate = 900, -- streaks/s at intensity 1 (high-end); scaled by quality level
		RainNearRate = 260, -- dense near layer around the camera
		RainSpeed = 95,
		SplashesPerSecond = 140, -- splash / ripple sprites around the camera at intensity 1
		SplashRadius = 38,
		DripRange = 90, -- drip edges further than this from the camera are switched off
		SteamRate = 5,
	},
	Lighting = {
		Apply = true, -- WeatherServer sets the look below once at start
		ClockTime = 19.15,
		Brightness = 1.1,
		Ambient = Color3.fromRGB(38, 44, 54),
		OutdoorAmbient = Color3.fromRGB(70, 78, 92),
		EnvironmentDiffuseScale = 0.6,
		EnvironmentSpecularScale = 1, -- strong reflections: wet look on Glass / reflective parts
		ExposureCompensation = 0.25,
		Atmosphere = {
			Density = 0.42,
			Offset = 0.08,
			Color = Color3.fromRGB(110, 118, 128),
			Decay = Color3.fromRGB(92, 84, 76), -- sodium glow at the horizon
			Glare = 0.15,
			Haze = 2.4,
		},
		Clouds = { Cover = 0.93, Density = 0.85, Color = Color3.fromRGB(60, 66, 76) },
		ColorCorrection = { Saturation = -0.12, Contrast = 0.08, TintColor = Color3.fromRGB(235, 240, 255) },
		Bloom = { Intensity = 0.55, Size = 30, Threshold = 1.15 }, -- makes the neon bleed
		Flash = { Brightness = 6, Exposure = 1.6, Duration = 0.12, Flickers = 2 },
	},
	-- CollectionService tags written by CWPlace and read by WeatherClient
	Tags = { Puddle = "CW_Puddle", Water = "CW_Water", DripEdge = "CW_DripEdge", Steam = "CW_Steam", NoRain = "CW_NoRain" },
}

return WeatherConfig
