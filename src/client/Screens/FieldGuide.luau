--!strict
-- A browsable guide to the configured rotation. Availability is decided separately by the server.
local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local Config = require(Shared.Config)
local Progression = require(Shared.Progression)
local Kit = require(script.Parent.Parent.UI.Kit)
local colors = Kit.Colors
local FieldGuide = {}
local modal: Kit.Modal? = nil

local function build(): Kit.Modal
	local m = Kit.modal("FieldGuide", { title = "FIELD GUIDE", size = Vector2.new(620, 372) })
	local body = m.body
	local maps = Config.Arenas.Rotation
	local index = table.find(maps,"EmberIsle") or 1
	local image: ImageLabel = Kit.new("ImageLabel", {
		Name = "Landmark", Size = UDim2.fromOffset(320, 180), BackgroundColor3 = colors.GraphiteRaised,
		ScaleType = Enum.ScaleType.Crop, BorderSizePixel = 0,
	}, body)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 8) }, image)
	local function label(parent: Instance, name: string, x: number, y: number, w: number, h: number, size: number, color: Color3)
		return Kit.text(parent, "", UDim2.fromOffset(w, h), UDim2.fromOffset(x, y), nil, {
			name = name, color = color, maxTextSize = size, alignX = Enum.TextXAlignment.Left,
			wrap = true, font = if size >= 18 then Kit.Fonts.Heavy else Kit.Fonts.Bold,
		})
	end
	local count = label(body, "MapIndex", 336, 0, 256, 18, 12, colors.Cyan)
	local title = label(body, "MapTitle", 336, 21, 256, 32, 23, colors.Text)
	local description = label(body, "Summary", 336, 53, 256, 48, 14, colors.Muted)
	label(body, "ObjectiveHeading", 336, 110, 256, 16, 12, colors.Orange).Text = "OBJECTIVE"
	local objective = label(body, "Objective", 336, 128, 256, 52, 14, colors.Text)
	local tips = Kit.panel(body, UDim2.new(1, 0, 0, 62), UDim2.fromOffset(0, 190), nil, { name = "FirstMatch" })
	for i, step in { { "01   FIND MATCH", "Join the queue from HQ." }, { "02   VOTE", "Pick a map if voting opens." }, { "03   BRIEFING", "Choose a team and get ready." } } do
		local x = (i - 1) * 196 + 12
		label(tips, "Step" .. i, x, 8, 178, 20, 13, colors.Text).Text = step[1]
		label(tips, "Help" .. i, x, 28, 178, 24, 12, colors.Muted).Text = step[2]
	end
	local back = Kit.button(body, "PREVIOUS", { size = UDim2.fromOffset(120, 44), position = UDim2.fromOffset(0, 262), textSize = 13 })
	local nextMap = Kit.button(body, "NEXT MAP", { size = UDim2.fromOffset(120, 44), position = UDim2.fromOffset(128, 262), textSize = 13 })
	local action = Kit.button(body, "", { variant = "primary", size = UDim2.fromOffset(332, 44), position = UDim2.fromOffset(260, 262), textSize = 13 })
	local function render(delta: number)
		index = (index - 1 + delta) % #maps + 1
		local id = maps[index]
		local info = Config.Maps[id]
		image.Image = info.Thumbnail
		title.Text = info.DisplayName
		description.Text = info.Description
		objective.Text = info.Objective
		local group = if table.find(Config.Vote.Pool, id) then "VOTE POOL" else "ROTATION"
		count.Text = string.format("MAP %02d / %02d     %s", index, #maps, group)
		local item = Progression.shopItem((Config.LandmarkCharms or {})[id] or "")
		action:setLabel(if item then "VIEW " .. string.upper(item.displayName) .. " IN SHOP" else "BACK TO HQ")
	end
	back.Activated:Connect(function() render(-1) end)
	nextMap.Activated:Connect(function() render(1) end)
	action.Activated:Connect(function()
		local charm = (Config.LandmarkCharms or {})[maps[index]]
		m:close()
		if charm then
			require(script.Parent.ShopScreen).open("Cosmetics", { item = charm })
		end
	end)
	render(0)
	return m
end

function FieldGuide.open()
	local guide = modal or build()
	modal = guide
	guide:open()
end

return FieldGuide
