--!strict
local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local Config = require(Shared.Config)
local Progression = require(Shared.Progression)
local Kit = require(script.Parent.Kit)
local Banner = {}
local maps: { [string]: string } = { banner_district09 = "District09" }
for _, set in Config.FeaturedSets do
	maps[set.banner] = set.map
end

-- Reuse the actual arena photographs. The gradient keeps text readable as thumbnails stream in.
function Banner.new(parent: Instance, size: UDim2, position: UDim2, z: number)
	local root: ImageLabel = Kit.new("ImageLabel", {
		Name = "PlayerBanner", Size = size, Position = position, ZIndex = z,
		BackgroundColor3 = Kit.Colors.GraphiteRaised, BorderSizePixel = 0,
		ScaleType = Enum.ScaleType.Crop, Visible = false,
	}, parent)
	local shade: Frame = Kit.new("Frame", {
		Name = "Shade", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(9, 13, 21),
		BorderSizePixel = 0, ZIndex = z,
	}, root)
	for _, object in { root, shade } do
		Kit.new("UICorner", { CornerRadius = UDim.new(0, 6) }, object)
	end
	Kit.new("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, .03), NumberSequenceKeypoint.new(.46, .16), NumberSequenceKeypoint.new(1, .76),
		}),
	}, shade)
	local edge: Frame = Kit.new("Frame", {
		Size = UDim2.new(0, 4, 1, 0), BorderSizePixel = 0, ZIndex = z + 1,
	}, root)
	local function show(id: string?)
		local map = if id then maps[id] else nil
		local item = if id then Progression.shopItem(id) else nil
		root.Visible = map ~= nil and item ~= nil
		if map and item then
			root.Image = Config.Maps[map].Thumbnail
			local accent = item.color or Kit.Colors.Orange
			root.ImageColor3 = accent:Lerp(Color3.new(1, 1, 1), .38)
			edge.BackgroundColor3 = accent
		end
	end
	return { root = root, show = show }
end

function Banner.equipped(parent: Instance, size: UDim2, position: UDim2, z: number)
	local player = game:GetService("Players").LocalPlayer
	local view = Banner.new(parent, size, position, z)
	local function update()
		view.show(player:GetAttribute("Banner"))
	end
	local conn = player:GetAttributeChangedSignal("Banner"):Connect(update)
	view.root.Destroying:Once(function() conn:Disconnect() end)
	update()
end

return Banner
