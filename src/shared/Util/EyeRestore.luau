--!strict
-- [Creator] Eye restore (docs/blackline/CREATOR_MODE.md 4.14, D21b). Imported creature kits often
-- arrive with their eye / lens meshes in plain materials, so they stop glowing. apply() turns every
-- BasePart named in CreatorConfig.Eyes.PartNames (Glow, Eye, EyeL, EyeR, Lens, Scanner) Neon in the
-- creature's configured colour, and adds ONE small PointLight per model (on the first restored part)
-- so the light count stays low.
--
-- API
--   EyeRestore.apply(model, color?, creatureId?): number
--     model       any Instance (a creature Model, a kit copy, a showcase prop)
--     color       explicit eye colour (wins over the config)
--     creatureId  key into CreatorConfig.Eyes.Colors ("Aerie", "Cairn", ...); defaults to model.Name,
--                 then Colors.Default
--   Returns the number of parts restored. Idempotent: a second call re-tints the same parts and
--   never adds a second light.
--   EyeRestore.LightName: string   name of that light (CreatorConfig.Eyes.LightName), for callers that
--     keep their own eye light instead (RoofGnawerModel keeps the "EyeGlow" its controller dims).
--
-- Notes
--   * Neon does not glow inside a ViewportFrame; shop previews draw a 2D glow instead (ActionPreview).
--   * This does not re-implement Violet Gaze or the shop art eye restore (both already on the branch).
--   * Pure instance helper: no services, safe to call on the server or the client, and from Lune.

local CreatorConfig = require(script.Parent.Parent.CreatorConfig)

local EyeRestore = {}

local EYES = CreatorConfig.Eyes
local COLORS = (EYES.Colors :: any) :: { [string]: Color3 }

EyeRestore.LightName = EYES.LightName :: string

local PART_NAMES: { [string]: boolean } = {}
for _, name in EYES.PartNames do
	PART_NAMES[name] = true
end

-- Colour for a creature id: exact key first, then the id with a capital first letter ("cairn" ->
-- "Cairn"), then the default.
local function colorFor(key: string?): Color3
	if typeof(key) == "string" and key ~= "" then
		local exact = COLORS[key]
		if exact then
			return exact
		end
		local capital = COLORS[string.upper(string.sub(key, 1, 1)) .. string.sub(key, 2)]
		if capital then
			return capital
		end
	end
	return COLORS.Default
end

-- True when the model already carries the restore light anywhere (a previous apply()).
local function hasLight(model: Instance): boolean
	for _, d in model:GetDescendants() do
		if d.Name == EYES.LightName and d:IsA("PointLight") then
			return true
		end
	end
	return false
end

function EyeRestore.apply(model: Instance, color: Color3?, creatureId: string?): number
	if typeof(model) ~= "Instance" then
		return 0
	end
	local tint: Color3 = if typeof(color) == "Color3" then color else colorFor(creatureId or model.Name)
	local lit = hasLight(model)
	local restored = 0
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and PART_NAMES[d.Name] then
			local part = d :: BasePart
			part.Material = Enum.Material.Neon
			part.Color = tint
			restored += 1
			if not lit then
				local light = Instance.new("PointLight")
				light.Name = EYES.LightName
				light.Color = tint
				light.Range = EYES.LightRange
				light.Brightness = EYES.LightBrightness
				light.Shadows = false
				light.Parent = part
				lit = true
			end
		end
	end
	-- A re-tint keeps the existing light in step with the eyes.
	if restored > 0 then
		for _, d in model:GetDescendants() do
			if d.Name == EYES.LightName and d:IsA("PointLight") then
				(d :: PointLight).Color = tint
			end
		end
	end
	return restored
end

return EyeRestore
