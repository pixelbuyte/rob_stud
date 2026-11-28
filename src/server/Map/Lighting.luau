--!strict
-- Neon-subway lighting preset: dark ambient, cool haze, bloom on neon.
-- Applied when the graybox is built. Lighting.Technology cannot be set from scripts;
-- set it to Future by hand in Studio for the best neon falloff (see README).

local Lighting = game:GetService("Lighting")

local LightingPreset = {}

local function ensure(className: string, name: string): Instance
	local existing = Lighting:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	local created = Instance.new(className)
	created.Name = name
	created.Parent = Lighting
	return created
end

function LightingPreset.apply()
	-- Open-air late light on cream stone. The sun comes from the side (north, ~40° up):
	-- the teams face along X, so neither spawn looks into it. Lamps and neon carry the warmth.
	Lighting.Ambient = Color3.fromRGB(70, 64, 72)
	Lighting.OutdoorAmbient = Color3.fromRGB(110, 104, 120)
	Lighting.Brightness = 2
	Lighting.ClockTime = 12.2
	Lighting.GeographicLatitude = 70
	Lighting.GlobalShadows = true
	Lighting.EnvironmentDiffuseScale = 0.5
	Lighting.EnvironmentSpecularScale = 0.6
	Lighting.ExposureCompensation = 0.1
	Lighting.ColorShift_Top = Color3.fromRGB(0, 0, 0)
	Lighting.ColorShift_Bottom = Color3.fromRGB(0, 0, 0)

	-- Effects that hurt readability in a shooter
	for _, child in Lighting:GetChildren() do
		if child:IsA("DepthOfFieldEffect") or child:IsA("SunRaysEffect") or child:IsA("BlurEffect") then
			child.Enabled = false
		end
	end

	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere") or ensure("Atmosphere", "Atmosphere")
	local atmo = atmosphere :: Atmosphere
	atmo.Density = 0.28
	atmo.Offset = 0.15
	atmo.Color = Color3.fromRGB(214, 190, 170)
	atmo.Decay = Color3.fromRGB(120, 110, 140)
	atmo.Glare = 0
	atmo.Haze = 1.2

	local bloom = (Lighting:FindFirstChildOfClass("BloomEffect") or ensure("BloomEffect", "Bloom")) :: BloomEffect
	bloom.Enabled = true
	bloom.Intensity = 0.7
	bloom.Size = 24
	bloom.Threshold = 1.4

	local grade = ensure("ColorCorrectionEffect", "CrosswireGrade") :: ColorCorrectionEffect
	grade.Enabled = true
	grade.Brightness = 0.02
	grade.Contrast = 0.1
	grade.Saturation = 0.1
	grade.TintColor = Color3.fromRGB(255, 246, 236)
end

return LightingPreset
