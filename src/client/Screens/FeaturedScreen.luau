--!strict
-- Map photography, an orbiting charm and a live nameplate share one stage.
local player = game:GetService("Players").LocalPlayer
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local Config = require(Shared.Config)
local Progression = require(Shared.Progression)
local Kit = require(script.Parent.Parent.UI.Kit)
local Banner = require(script.Parent.Parent.UI.PlayerBanner)
local Charm = require(script.Parent.Parent.UI.LandmarkCharm)
local Common = require(script.Parent.Armory.Common)
local Shop = require(script.Parent.ShopScreen)
local colors = Kit.Colors
local sets = Config.FeaturedSets
local Featured = {}
local openView: (() -> ())? = nil

local function build(): () -> ()
	local m = Kit.modal("Featured", { title = "SHOP   /   LANDMARKS", size = Vector2.new(684, 392) })
	game:GetService("UserInputService").InputBegan:Connect(function(input, processed)
		if not m:isOpen() or game:GetService("UserInputService"):GetFocusedTextBox() then return end
		if input.KeyCode == Enum.KeyCode.Escape or (not processed and (input.KeyCode == Enum.KeyCode.B or input.KeyCode == Enum.KeyCode.ButtonB)) then
			m:close()
		end
	end)
	local body = m.body
	local function label(parent: Instance, x: number, y: number, w: number, h: number, size: number)
		return Kit.text(parent, "", UDim2.fromOffset(w, h), UDim2.fromOffset(x, y), nil, {
			maxTextSize = size, font = Kit.Fonts.Heavy, alignX = Enum.TextXAlignment.Left, zIndex = 5,
		})
	end
	local stage: ImageLabel = Kit.new("ImageLabel", {
		Name = "Location", Size = UDim2.fromOffset(404, 218), Position = UDim2.fromOffset(0, 52),
		BackgroundColor3 = colors.GraphiteRaised, BorderSizePixel = 0, ScaleType = Enum.ScaleType.Crop,
	}, body)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 8) }, stage)
	local shadow: Frame = Kit.new("Frame", {
		Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(8, 12, 19), BorderSizePixel = 0,
	}, stage)
	Kit.new("UIGradient", {
		Rotation = -20, Transparency = NumberSequence.new(.02, .68),
	}, shadow)
	local viewport: ViewportFrame = Kit.new("ViewportFrame", {
		Name = "Inspect", Size = UDim2.fromOffset(200, 214), Position = UDim2.fromOffset(201, 2),
		Ambient = Color3.fromRGB(190, 195, 213), LightColor = Color3.fromRGB(255, 242, 221),
		LightDirection = Vector3.new(-.5, -.7, -1), BackgroundTransparency = 1, ZIndex = 3,
	}, stage)
	local camera: Camera = Kit.new("Camera", { FieldOfView = 32 }, viewport)
	viewport.CurrentCamera = camera
	local series = label(stage, 16, 18, 180, 20, 12)
	local title = label(stage, 14, 48, 195, 44, 33)
	local location = label(stage, 16, 94, 168, 22, 15)
	local banner = Banner.new(stage, UDim2.fromOffset(184, 62), UDim2.fromOffset(14, 140), 4)
	label(banner.root, 11, 8, 160, 23, 17).Text = player.DisplayName
	label(banner.root, 11, 33, 160, 17, 12).Text = "@" .. player.Name
	local wallet = label(body, 420, 53, 235, 23, 14)
	wallet.TextColor3 = colors.Muted
	local note = label(body, 420, 190, 235, 24, 13)
	local index = 1
	local current: Model? = nil
	local tabs: { Kit.Button } = {}
	local rows: { Kit.Button } = {}
	local review: Kit.Button
	local connection: RBXScriptConnection? = nil
	local start = 0
	local function cameraStep()
		local elapsed = os.clock() - start
		local reduced = player:GetAttribute("Setting_reduceMotion") == true
		local yaw = if reduced then .16 else .42 * math.sin(elapsed * 1.25) + .9 * math.exp(-elapsed * 5)
		local distance = if reduced then 3.25 else 3.25 + .65 * math.exp(-elapsed * 4)
		camera.CFrame = CFrame.new(0, .14, 0) * CFrame.Angles(-.08, yaw, 0) * CFrame.new(0, 0, distance)
	end
	local function ids(): { string }
		local set = sets[index]
		return { Config.LandmarkCharms[set.map], set.banner }
	end
	local function refresh()
		local total, count = 0, 0
		for i, id in ids() do
			local item = assert(Progression.shopItem(id))
			local owned = Common.owns(id)
			rows[i]:setLabel(string.upper(item.displayName) .. "   /   " .. (if owned then "OWNED" else Common.cr(item.price)))
			if not owned then
				total += item.price
				count += 1
			end
		end
		wallet.Text = "BALANCE    " .. Common.cr(Common.credits())
		note.Text = if count == 0 then "COLLECTION COMPLETE" else string.format("%d / 2 OWNED    •    SET TOTAL  %s", 2 - count, Common.cr(total))
		review:setLabel(if count == 0 then "VIEW COLLECTION" else "REVIEW IN CART")
		review:setEnabled(player:GetAttribute("Owned") ~= nil)
	end
	local function selectSet(i: number)
		index = i
		local set = sets[i]
		local info = Config.Maps[set.map]
		for n, tab in tabs do tab:setSelected(n == i) end
		if current then current:Destroy() end
		local model = Charm.build(Config.LandmarkCharms[set.map])
		if model then model.Parent = viewport end
		current = model
		stage.Image = info.Thumbnail
		series.Text = string.format("COLLECTION   /   %02d", i)
		series.TextColor3 = assert(Progression.shopItem(set.banner)).color or colors.Orange
		title.Text = set.title
		location.Text = info.DisplayName
		banner.show(set.banner)
		start = os.clock()
		cameraStep()
		refresh()
	end
	for i, set in sets do
		tabs[i] = Kit.button(body, Config.Maps[set.map].DisplayName, {
			position = UDim2.fromOffset((i - 1) * 221, 0), size = UDim2.fromOffset(214, 44),
			textSize = 14, onActivated = function() selectSet(i) end,
		})
	end
	for i = 1, 2 do
		rows[i] = Kit.button(body, "", {
			position = UDim2.fromOffset(416, 84 + (i - 1) * 52), size = UDim2.fromOffset(240, 46), textSize = 13,
			onActivated = function()
				local id = ids()[i]
				m:close()
				Shop.open("Cosmetics", { item = id })
			end,
		})
	end
	review = Kit.button(body, "REVIEW IN CART", {
		position = UDim2.fromOffset(416, 221), size = UDim2.fromOffset(240, 49), variant = "primary",
		onActivated = function()
			local items = ids()
			m:close()
			if Common.owns(items[1]) and Common.owns(items[2]) then
				require(script.Parent.Armory.MyItemsPanel).open("Collections")
			else
				Shop.reviewSet(items)
			end
		end,
	})
	for i, name in { "FULL ARMORY", "MY ITEMS", "DAILY SUPPLIES", "COMPANIONS" } do
		Kit.button(body, name, {
			position = UDim2.fromOffset((i - 1) * 165, 281), size = UDim2.fromOffset(159, 44), textSize = 14,
			onActivated = function()
				m:close()
				if i == 4 then
					Shop.open("Cosmetics", {item = "pet_Aerie"})
				elseif i == 2 then
					require(script.Parent.Armory.MyItemsPanel).open()
				else
					Shop.open(if i == 1 then "Armory" else "Daily")
				end
			end,
		})
	end
	for _, key in { "Credits", "Owned" } do
		player:GetAttributeChangedSignal(key):Connect(function()
			if m:isOpen() then refresh() end
		end)
	end
	m.Closed:Connect(function()
		if m:isOpen() then return end
		if connection then connection:Disconnect() end
		connection = nil
		if current then current:Destroy() end
		current = nil
	end)
	return function()
		selectSet(index)
		m:open()
		if not connection then connection = RunService.RenderStepped:Connect(cameraStep) end
	end
end

function Featured.open()
	local show = openView or build()
	openView = show
	show()
end

return Featured
