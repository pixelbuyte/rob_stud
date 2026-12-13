--!strict
local Badge = {}
local tiers = { "Bronze", "Silver", "Gold", "Emerald" }
local rarity: { [string]: number } = { Standard = 1, Common = 2, Rare = 5, Epic = 6, Legendary = 3 }
function Badge.level(level: number): (number, string)
	local index = math.clamp(1 + math.floor(level / 10), 1, #tiers)
	return index, tiers[index]
end
local cache: { [string]: EditableImage } = {}
local attempted: { [string]: boolean } = {}
function Badge.draw(
	parent: GuiObject,
	key: number | string,
	x: number,
	y: number,
	size: number,
	skills: boolean?
): ImageLabel?
	local id = if skills then "Skills" else "Ranks"
	local atlas = cache[id]
	if not attempted[id] then
		attempted[id] = true
		local ok, result = pcall(function()
			local codec = game:GetService("EncodingService")
			local data = codec:DecompressBuffer(
				codec:Base64Decode(
					buffer.fromstring(
						if skills then require(script.Parent.SkillTexture) else require(script.Parent.RankTexture)
					)
				),
				Enum.CompressionAlgorithm.Zstd
			)
			local dims = Vector2.new(192, 192)
			assert(buffer.len(data) == 192 * 192 * 4)
			local image = game:GetService("AssetService"):CreateEditableImage({ Size = dims })
			assert(image)
			image:WritePixelsBuffer(Vector2.zero, dims, data)
			return image
		end)
		if ok then
			atlas = result
			cache[id] = result
		end
	end
	if not atlas then
		return nil
	end
	local cell = if type(key) == "string" then rarity[key] else key
	if not cell then
		return nil
	end
	local icon = Instance.new("ImageLabel")
	icon.Name = "Insignia"
	icon.Size = UDim2.fromOffset(size, size)
	icon.Position = UDim2.fromOffset(x, y)
	icon.BackgroundTransparency = 1
	icon.ImageContent = Content.fromObject(atlas)
	icon.ImageRectOffset = Vector2.new((cell - 1) % 3 * 64, math.floor((cell - 1) / 3) * 64)
	icon.ImageRectSize = Vector2.new(64, if not skills and cell == 6 then 56 else 64)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ZIndex = parent.ZIndex + 1
	icon.Parent = parent
	return icon
end
return Badge
