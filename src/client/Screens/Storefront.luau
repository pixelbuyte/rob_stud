--!strict
-- HQ storefront. All transactions go through the existing Armory checkout.
local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local player = game:GetService("Players").LocalPlayer
local Run = game:GetService("RunService")
local Input = game:GetService("UserInputService")
local Progression = require(Shared.Progression)
local Rules = require(Shared.PortWildlife)
local Fauna = require(Shared.PortFauna)
local Motion = require(Shared.PortMotion)
local Kit = require(script.Parent.Parent.UI.Kit)
local Common = require(script.Parent.Armory.Common)
local Preview = require(script.Parent.Armory.Preview)
local Shop = require(script.Parent.ShopScreen)
local Store = {}
local orange, white, muted = Color3.fromRGB(255, 132, 45), Color3.fromRGB(243, 246, 248), Color3.fromRGB(169, 184, 197)
local ink, slate = Color3.fromRGB(14, 19, 26), Color3.fromRGB(32, 41, 52)
local show: (() -> ())? = nil
local function build()
	local m = Kit.modal("Storefront", { title = "BLACKLINE    /    SHOP", size = Vector2.new(784, 432) })
	local body = m.body
	local function box(parent: Instance, name: string, x: number, y: number, w: number, h: number, color: Color3): Frame
		return Kit.new(
			"Frame",
			{
				Name = name,
				Position = UDim2.fromOffset(x, y),
				Size = UDim2.fromOffset(w, h),
				BackgroundColor3 = color,
				BorderSizePixel = 0,
			},
			parent
		)
	end
	local function label(
		parent: Instance,
		name: string,
		x: number,
		y: number,
		w: number,
		h: number,
		size: number,
		color: Color3
	): TextLabel
		return Kit.new(
			"TextLabel",
			{
				Name = name,
				Position = UDim2.fromOffset(x, y),
				Size = UDim2.fromOffset(w, h),
				Text = "",
				Font = Enum.Font.GothamBold,
				TextSize = size,
				TextColor3 = color,
				BackgroundTransparency = 1,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				ZIndex = 6,
			},
			parent
		)
	end
	local function button(
		parent: Instance,
		name: string,
		title: string,
		x: number,
		y: number,
		w: number,
		h: number
	): TextButton
		return Kit.new(
			"TextButton",
			{
				Name = name,
				Position = UDim2.fromOffset(x, y),
				Size = UDim2.fromOffset(w, h),
				Text = title,
				TextSize = 13,
				Font = Enum.Font.GothamBold,
				TextColor3 = white,
				BackgroundColor3 = slate,
				BorderSizePixel = 0,
				ZIndex = 4,
			},
			parent
		)
	end
	local tabs = { "Companions", "Gadgets", "Melee", "Cosmetics" }
	local tabButtons: { TextButton } = {}
	local page, index = 1, 1
	local items: { any } = {}
	local cards: { TextButton } = {}
	local stage = box(body, "Showroom", 0, 50, 488, 226, ink)
	stage.ClipsDescendants = true
	Kit.new("UIGradient", { Rotation = 36, Color = ColorSequence.new(Color3.fromRGB(57, 76, 90), ink) }, stage)
	stage.BackgroundColor3 = Color3.new(1, 1, 1)
	for i = 0, 14 do
		box(stage, "Grid", i * 35, 0, 1, 226, white).BackgroundTransparency = 0.96
	end
	for i = 0, 6 do
		box(stage, "Grid", 0, i * 35, 488, 1, white).BackgroundTransparency = 0.96
	end
	local view = Preview.new(stage, UDim2.fromScale(1, 1), UDim2.new(), { hideModeToggle = true })
	local vp: ViewportFrame = Kit.new(
		"ViewportFrame",
		{
			Name = "CompanionStage",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			Ambient = Color3.fromRGB(185, 194, 211),
			LightColor = Color3.fromRGB(255, 232, 201),
			LightDirection = Vector3.new(-0.65, -1, -0.55),
			ZIndex = 3,
		},
		stage
	)
	local camera: Camera = Kit.new("Camera", { FieldOfView = 31 }, vp)
	vp.CurrentCamera = camera
	local model: Model? = nil
	local code = label(stage, "Series", 14, 9, 300, 18, 11, orange)
	local prev = button(stage, "Previous", "<", 6, 92, 40, 44)
	local nextItem = button(stage, "Next", ">", 442, 92, 40, 44)
	prev.ZIndex = 9
	nextItem.ZIndex = 9
	local count = label(stage, "Index", 15, 195, 100, 21, 13, white)
	local panel = box(body, "Details", 496, 50, 260, 226, ink)
	box(panel, "Stripe", 0, 0, 4, 226, orange)
	local tag = label(panel, "Rarity", 17, 10, 224, 18, 12, orange)
	local title = label(panel, "ItemName", 16, 30, 232, 34, 25, white)
	title.TextScaled = true
	Kit.new("UITextSizeConstraint", { MaxTextSize = 25 }, title)
	local desc = label(panel, "Description", 17, 69, 228, 51, 13, muted)
	desc.TextWrapped = true
	desc.TextTruncate = Enum.TextTruncate.None
	desc.TextYAlignment = Enum.TextYAlignment.Top
	local price = label(panel, "Price", 17, 123, 224, 28, 19, white)
	local action = button(panel, "Inspect", "", 16, 164, 230, 48)
	action.BackgroundColor3 = orange
	action.TextColor3 = ink
	action.TextSize = 15
	local wallet = label(body, "Wallet", 556, 0, 198, 42, 16, orange)
	wallet.TextXAlignment = Enum.TextXAlignment.Right
	local strip: ScrollingFrame = Kit.new(
		"ScrollingFrame",
		{
			Name = "Catalog",
			Position = UDim2.fromOffset(0, 283),
			Size = UDim2.fromOffset(756, 85),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollingDirection = Enum.ScrollingDirection.X,
			ScrollBarThickness = 4,
			ScrollBarImageColor3 = orange,
		},
		body
	)
	local function refresh()
		wallet.Text = Common.cr(Common.credits())
		local item = items[index]
		if not item then
			return
		end
		local owned = Common.owns(item.id)
		price.Text = if owned then "OWNED" elseif Progression.isForSale(item.id) then Common.cr(item.price) else "REWARD"
		action.Text = if owned then "VIEW IN ARMORY   >" else "REVIEW ITEM   >"
		for i, b in cards do
			b.BackgroundColor3 = if i == index then orange else slate
			b.TextColor3 = if i == index then ink else white
		end
	end
	local function clear()
		if model then
			model:Destroy()
			model = nil
		end
		view:clear()
	end
	local function selectAt(i: number)
		if #items == 0 then
			return
		end
		clear()
		index = (i - 1) % #items + 1
		local item = items[index]
		local pet = item.collection == "Companions"
		vp.Visible = pet
		view.root.Visible = not pet
		view:setActive(not pet)
		code.Text = if pet then "BREAKWATER    /    COMPANIONS" else "BLACKLINE    /    " .. string.upper(tabs[page])
		count.Text = string.format("%02d   /   %02d", index, #items)
		title.Text = string.upper(item.displayName)
		tag.Text = string.upper(item.rarity .. "   /   " .. item.role)
		desc.Text = item.description
		if pet then
			local id = item.id:sub(5)
			local rig = Fauna.create(id, nil)
			rig.Parent = vp
			model = rig
			local xp = player:GetAttribute("PetXP_" .. id) or 0
			tag.Text = string.format("LV %d    /    %d XP    /    %d LIVES", Rules.level(xp), xp, Rules.Lives)
			desc.Text = item.description .. "\nBreakwater companion preview."
			local center, size = rig:GetBoundingBox()
			local focus = center.Position
			local distance = math.max(size.Y, size.X / 1.55, size.Z) * 2.35
			camera.CFrame = CFrame.lookAt(focus + Vector3.new(0.45, 0.24, -1).Unit * distance, focus)
		else
			view:setMode("Equipped")
			view:show(item.id)
		end
		strip.CanvasPosition = Vector2.new(math.clamp((index - 1) * 191 - 286, 0, math.max(0, #items * 191 - 759)), 0)
		refresh()
	end
	local function category(n: number, selected: number?)
		page = n
		for i, b in tabButtons do
			b.TextColor3 = if i == n then ink else muted
			b.BackgroundColor3 = if i == n then orange else slate
		end
		for _, b in cards do
			b:Destroy()
		end
		table.clear(cards)
		table.clear(items)
		for _, item in Progression.itemsForTab(if n == 1 then "Cosmetics" else tabs[n]) do
			if (item.collection == "Companions") == (n == 1) and item.kind ~= "Banner" then
				table.insert(items, item)
			end
		end
		strip.CanvasSize = UDim2.fromOffset(math.max(0, #items * 191 - 8), 0)
		for i, item in items do
			local b = button(strip, item.id, string.upper(item.displayName), (i - 1) * 191, 0, 183, 76)
			b.TextSize = 11
			b.TextXAlignment = Enum.TextXAlignment.Right
			b.TextTruncate = Enum.TextTruncate.AtEnd
			Kit.new("UIPadding", { PaddingRight = UDim.new(0, 9), PaddingLeft = UDim.new(0, 69) }, b)
			if n == 1 then
				local thumb: ViewportFrame = Kit.new(
					"ViewportFrame",
					{
						Name = "Portrait",
						Size = UDim2.fromOffset(66, 66),
						Position = UDim2.fromOffset(-67, 5),
						BackgroundTransparency = 1,
						Ambient = Color3.fromRGB(207, 216, 230),
						ZIndex = 5,
					},
					b
				)
				local pet = Fauna.create(item.id:sub(5), nil)
				pet.Parent = thumb
				local cf, size = pet:GetBoundingBox()
				local pos = cf.Position
				thumb.CurrentCamera = Kit.new(
					"Camera",
					{
						FieldOfView = 36,
						CFrame = CFrame.lookAt(
							pos + Vector3.new(0.65, 0.28, -1).Unit * math.max(size.X * 0.87, size.Y, size.Z) * 1.96,
							pos
						),
					},
					thumb
				)
			else
				Common.itemIcon(b, item, 58, UDim2.new(0, -36, 0.5, 0), Vector2.new(0.5, 0.5))
			end
			b.Activated:Connect(function()
				selectAt(i)
			end)
			cards[i] = b
		end
		selectAt(selected or 1)
	end
	for i, name in tabs do
		local b = button(body, "Tab" .. i, string.upper(name), (i - 1) * 136, 0, 131, 42)
		tabButtons[i] = b
		b.Activated:Connect(function()
			category(i)
		end)
	end
	local nav = box(m.body, "Navigation", 223, -48, 463, 43, ink)
	nav.BackgroundTransparency = 1
	local function leave(f: () -> ())
		m:close()
		f()
	end
	local featured = script.Parent:FindFirstChild("FeaturedScreen")
	local links = if featured then { "ARMORY", "DAILY", "MY ITEMS", "SETS" } else { "ARMORY", "DAILY", "MY ITEMS" }
	for i, name in links do
		local b = button(nav, name, name, (i - 1) * 112, 0, 108, 41)
		b.Activated:Connect(function()
			leave(function()
				if i == 3 then
					require(script.Parent.Armory.MyItemsPanel).open()
				elseif i == 4 and featured and featured:IsA("ModuleScript") then
					require(featured).open()
				else
					Shop.open(if i == 1 then "Armory" else "Daily")
				end
			end)
		end)
	end
	action.Activated:Connect(function()
		local item = items[index]
		if item then
			leave(function()
				Shop.open(if page == 1 then "Cosmetics" else tabs[page], {
					item = item.id,
					onClosed = function(reason: string)
						if reason == "user" then
							task.defer(Store.open)
						end
					end,
				})
			end)
		end
	end)
	prev.Activated:Connect(function()
		selectAt(index - 1)
	end)
	nextItem.Activated:Connect(function()
		selectAt(index + 1)
	end)
	Input.InputBegan:Connect(function(input, processed)
		if not m:isOpen() or Input:GetFocusedTextBox() then
			return
		end
		local key = input.KeyCode
		if key == Enum.KeyCode.Escape or (not processed and (key == Enum.KeyCode.B or key == Enum.KeyCode.ButtonB)) then
			m:close()
		elseif not processed and key == Enum.KeyCode.Left then
			selectAt(index - 1)
		elseif not processed and key == Enum.KeyCode.Right then
			selectAt(index + 1)
		end
	end)
	for _, attr in { "Credits", "Owned" } do
		player:GetAttributeChangedSignal(attr):Connect(function()
			if m:isOpen() then
				refresh()
			end
		end)
	end
	local connection: RBXScriptConnection? = nil
	m.Closed:Connect(function()
		if connection then
			connection:Disconnect()
			connection = nil
		end
		view:setActive(false)
		clear()
	end)
	return function()
		m:open()
		category(page, index)
		if connection then
			return
		end
		connection = Run.RenderStepped:Connect(function()
			local rig = model
			if not rig or player:GetAttribute("Setting_reduceMotion") == true then
				return
			end
			local t = os.clock()
			Motion.animate(rig, CFrame.Angles(0, math.sin(t * 0.64) * 0.48, 0), math.sin(t * 2) * 0.12)
		end)
	end
end
function Store.open()
	local open = show or build()
	show = open
	open()
end
return Store
