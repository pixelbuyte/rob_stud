--!strict
-- Canal Ward weather: authoritative storm state. Script in ServerScriptService.
-- Writes attributes on ReplicatedStorage.CW_Weather so every client draws the same rain level, wind and lightning:
--   Rain (0..1), Wind (Vector3), Strike (counter), StrikePos (Vector3), StrikeSeed (number), StrikeAt (server time)

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("WeatherConfig")) :: any

local state = ReplicatedStorage:FindFirstChild("CW_Weather") or Instance.new("Folder")
state.Name = "CW_Weather"
state.Parent = ReplicatedStorage

local rng = Random.new()

-- ------------------------------------------------------------------ look
local function ensure(className: string, name: string, parent: Instance): Instance
	local inst = parent:FindFirstChild(name)
	if inst == nil or not inst:IsA(className) then
		inst = Instance.new(className)
		inst.Name = name
		inst.Parent = parent
	end
	return inst :: Instance
end

local function applyLighting()
	local L = Config.Lighting
	if not L.Apply then
		return
	end
	Lighting.ClockTime = L.ClockTime
	Lighting.Brightness = L.Brightness
	Lighting.Ambient = L.Ambient
	Lighting.OutdoorAmbient = L.OutdoorAmbient
	Lighting.EnvironmentDiffuseScale = L.EnvironmentDiffuseScale
	Lighting.EnvironmentSpecularScale = L.EnvironmentSpecularScale
	Lighting.ExposureCompensation = L.ExposureCompensation
	Lighting.GlobalShadows = true
	local atm = ensure("Atmosphere", "CW_Atmosphere", Lighting) :: Atmosphere
	for k, v in L.Atmosphere do
		(atm :: any)[k] = v
	end
	local cc = ensure("ColorCorrectionEffect", "CW_Grade", Lighting) :: ColorCorrectionEffect
	for k, v in L.ColorCorrection do
		(cc :: any)[k] = v
	end
	local bloom = ensure("BloomEffect", "CW_Bloom", Lighting) :: BloomEffect
	for k, v in L.Bloom do
		(bloom :: any)[k] = v
	end
	local terrain = Workspace:FindFirstChildOfClass("Terrain")
	if terrain then
		local clouds = ensure("Clouds", "CW_Clouds", terrain) :: Clouds
		clouds.Cover = L.Clouds.Cover
		clouds.Density = L.Clouds.Density
		clouds.Color = L.Clouds.Color
		terrain.WaterWaveSize = 0.08
		terrain.WaterWaveSpeed = 6
		terrain.WaterReflectance = 0.6
		terrain.WaterTransparency = 0.25
		terrain.WaterColor = Color3.fromRGB(28, 40, 42)
	end
end

-- ------------------------------------------------------------------ rain + wind
local rain = Config.Rain.Min
local target = Config.Rain.Max
local holdLeft = 0

local function stepRain(dt: number)
	holdLeft -= dt
	if holdLeft <= 0 then
		holdLeft = Config.Rain.DriftSeconds * rng:NextNumber(0.6, 1.4)
		if rng:NextNumber() < Config.Rain.BurstChance then
			target = Config.Rain.Max
		else
			target = rng:NextNumber(Config.Rain.Min, Config.Rain.Max)
		end
	end
	-- ease toward the target over ~10 s
	rain += (target - rain) * math.min(1, dt / 10)
	state:SetAttribute("Rain", math.floor(rain * 1000 + 0.5) / 1000)
end

local function stepWind(t: number)
	local W = Config.Wind
	local gust = math.sin(t * 2 * math.pi / W.GustPeriod) * 0.6 + math.sin(t * 2 * math.pi / (W.GustPeriod * 2.7)) * 0.4
	local dir = W.Base.Unit
	state:SetAttribute("Wind", W.Base + dir * gust * W.GustAmplitude)
end

-- ------------------------------------------------------------------ lightning
local strikes = 0
local nextStrike = os.clock() + rng:NextNumber(Config.Lightning.MinGap, Config.Lightning.MaxGap)

local function stepLightning()
	local LC = Config.Lightning
	if not LC.Enabled or os.clock() < nextStrike then
		return
	end
	nextStrike = os.clock() + rng:NextNumber(LC.MinGap, LC.MaxGap)
	if rain < LC.MinRain then
		return
	end
	local a = rng:NextNumber(0, 2 * math.pi)
	local r = rng:NextNumber(LC.Radius[1], LC.Radius[2])
	strikes += 1
	state:SetAttribute("StrikePos", Vector3.new(math.cos(a) * r, 0, math.sin(a) * r))
	state:SetAttribute("StrikeSeed", rng:NextInteger(1, 1e6))
	state:SetAttribute("StrikeAt", Workspace:GetServerTimeNow())
	state:SetAttribute("Strike", strikes) -- last: clients react to this one
end

applyLighting()
state:SetAttribute("Rain", rain)
state:SetAttribute("Wind", Config.Wind.Base)
state:SetAttribute("Strike", 0)

local t0 = os.clock()
while true do
	local dt = task.wait(0.25)
	stepRain(dt)
	stepWind(os.clock() - t0)
	stepLightning()
end
