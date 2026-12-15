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
local Art = require(script.Parent.Parent.UI.StoreArt)
local Rig = require(script.Parent.Parent.UI.CompanionRig)
local ItemStats = require(script.Parent.Parent.UI.ItemStats)
local Styles = require(Shared.CompanionStyles)
local Net = require(Shared.Net)
local Reveal = require(script.Parent.Parent.UI.CompanionReveal)
local Cups = require(script.Parent.Parent.UI.TrophyCabinet)
local Store = {}
local accents = {
	Color3.fromRGB(255, 195, 102),
	Color3.fromRGB(87, 221, 255),
	Color3.fromRGB(72, 237, 193),
	Color3.fromRGB(196, 157, 255),
}
local roles = { "SKY SCOUT", "RECON", "AREA CONTROL", "PURSUIT" }
local skills = {
	"Ride    /    Eagle eye    /    Manual dive",
	"Scan    /    Climb    /    Rope",
	"Venom    /    Stomp    /    Death Cloud",
	"Charge    /    Horns    /    Violet Gaze",
}
local orange, white, muted = Color3.fromRGB(103, 222, 255), Color3.fromRGB(243, 246, 248), Color3.fromRGB(169, 184, 197)
local ink, slate = Color3.fromRGB(8, 17, 36), Color3.fromRGB(24, 43, 73)
local show: (() -> ())? = nil
local function build()
	local m =
		Kit.modal("Storefront", { dismissOnDim = false, title = "BLACKLINE  /  SHOP", size = Vector2.new(784, 432) })
	local body = m.body
	local function box(parent: Instance, name: string, x: number, y: number, w: number, h: number, color: Color3): Frame
		return Kit.new("Frame", {
			Name = name,
			Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(w, h),
			BackgroundColor3 = color,
			BorderSizePixel = 0,
		}, parent)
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
		return Kit.new("TextLabel", {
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
		}, parent)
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
		local b: TextButton = Kit.new("TextButton", {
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
		}, parent)
		if name ~= "Rotate" then
			Kit.new("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
			local rim = Kit.new("UIStroke", {
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
				Thickness = 1,
				Color = Color3.fromRGB(137, 197, 255),
				Transparency = 0.77,
			}, b)
			Kit.new("UIGradient", { Color = ColorSequence.new(white, Color3.fromRGB(192, 213, 242)), Rotation = 85 }, b)
			b.MouseEnter:Connect(function()
				rim.Transparency = 0.12
			end)
			b.MouseLeave:Connect(function()
				rim.Transparency = 0.77
			end)
		end
		return b
	end
	local tabs = { "Companions", "Gadgets", "Melee", "Cosmetics" }
	local tabButtons: { TextButton } = {}
	local page, index = 1, if Run:IsStudio() and script:GetAttribute("PreviewCairn") == true then 4 else 1
	local items: { any } = {}
	local cards: { TextButton } = {}
	local stage = box(body, "Showroom", 0, 50, 488, 226, ink)
	stage.ClipsDescendants = true
	local gradient =
		Kit.new("UIGradient", { Rotation = 64, Color = ColorSequence.new(Color3.fromRGB(57, 76, 90), ink) }, stage)
	stage.BackgroundColor3 = Color3.new(1, 1, 1)
	for i = 0, 14 do
		box(stage, "Grid", i * 35, 0, 1, 226, white).BackgroundTransparency = 0.96
	end
	for i = 0, 6 do
		box(stage, "Grid", 0, i * 35, 488, 1, white).BackgroundTransparency = 0.96
	end
	local view = Preview.new(stage, UDim2.fromScale(1, 1), UDim2.new(), { hideModeToggle = true, toolsRight = 87 })
	local vp: ViewportFrame = Kit.new("ViewportFrame", {
		Name = "CompanionStage",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Ambient = Color3.fromRGB(142, 155, 173),
		LightColor = Color3.fromRGB(227, 210, 194),
		LightDirection = Vector3.new(-0.65, -1, -0.55),
		ZIndex = 3,
	}, stage)
	local hero: ImageLabel = Kit.new("ImageLabel", {
		Name = "Hero",
		Size = UDim2.fromOffset(312, 226),
		Position = UDim2.fromOffset(88, 0),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = 4,
		Visible = false,
	}, stage)
	local mode = button(stage, "Mode", "3D VIEW", 384, 187, 92, 32)
	mode.ZIndex = 8
	local camera: Camera = Kit.new("Camera", { FieldOfView = 31 }, vp)
	vp.CurrentCamera = camera
	local model: Model? = nil
	local clips: { { string } } = {}
	local current, started = 1, 0
	local cycle = button(stage, "Clip", "", 104, 187, 143, 32)
	cycle.ZIndex = 8
	cycle.Visible = false
	local zoom = button(stage, "Zoom", "ZOOM +", 9, 187, 88, 32)
	zoom.ZIndex = 8
	local closeView = false
	local function setZoom(on: boolean)
		closeView = on
		camera.FieldOfView = if on then 19 else 31
		zoom.Text = if on then "ZOOM -" else "ZOOM +"
	end
	zoom.Activated:Connect(function()
		setZoom(not closeView)
	end)
	local function updateClip()
		cycle.Visible = vp.Visible
			and model ~= nil
			and model.PrimaryPart ~= nil
			and model.PrimaryPart:IsA("MeshPart")
			and #clips > 0
		zoom.Visible = cycle.Visible
		if not zoom.Visible then
			setZoom(false)
		end
		if cycle.Visible then
			cycle.Text = string.format("%s   %d/%d   >", clips[current][1], current, #clips)
		end
		started = os.clock()
	end
	cycle.Activated:Connect(function()
		if #clips > 0 then
			current = current % #clips + 1
			updateClip()
		end
	end)
	local yaw = 0
	local drag: InputObject? = nil
	local lastX = 0
	local rotate = button(vp, "Rotate", "", 0, 0, 488, 226)
	rotate.BackgroundTransparency = 1
	rotate.AutoButtonColor = false
	rotate.Selectable = false
	rotate.InputBegan:Connect(function(input)
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			drag = input
			lastX = input.Position.X
		end
	end)
	Input.InputEnded:Connect(function(input)
		if input == drag then
			drag = nil
		end
	end)
	Input.InputChanged:Connect(function(input)
		if
			drag
			and (input == drag or input.UserInputType == Enum.UserInputType.MouseMovement)
			and model
			and model.PrimaryPart
			and model.PrimaryPart:IsA("MeshPart")
		then
			yaw += (input.Position.X - lastX) * 0.012
			lastX = input.Position.X
			model:PivotTo(CFrame.Angles(0, yaw, 0))
		end
	end)
	local lookButton = button(stage, "Style", "", 12, 54, 111, 30)
	lookButton.ZIndex = 10
	local film = button(stage, "Reveal", "PLAY INTRO", 279, 9, 111, 36)
	film.TextColor3 = orange
	film.ZIndex = 10
	local chosen: { [string]: string } = {}
	local code = label(stage, "Series", 14, 9, 300, 18, 11, orange)
	local prev = button(stage, "Previous", "", 6, 92, 40, 44)
	local nextItem = button(stage, "Next", "", 442, 92, 40, 44)
	prev.ZIndex = 9
	nextItem.ZIndex = 9
	Art.icon(prev, "Left", 8, 10, white)
	Art.icon(nextItem, "Right", 8, 10, white)
	mode.Activated:Connect(function()
		hero.Visible = not hero.Visible
		vp.Visible = not hero.Visible
		updateClip()
		mode.Text = if hero.Visible then "3D VIEW" else "ARTWORK"
	end)
	local trial = button(stage, "Try", "TRY IN HQ", 252, 187, 123, 32)
	trial.ZIndex = 8
	trial.Activated:Connect(function()
		local item = items[index]
		if
			item
			and page == 1
			and require(script.Parent.Parent.Controllers.CompanionController).preview(
				item.id:sub(5),
				chosen[item.id:sub(5)]
			)
		then
			m:close()
			Kit.toast("HQ PREVIEW   /   " .. string.upper(item.displayName) .. "   /   " .. Rules.TrialSeconds .. "s")
		end
	end)
	ItemStats.button(stage, UDim2.fromOffset(401, 9), function()
		return items[index]
	end)
	local count = label(stage, "Index", 14, 32, 90, 17, 11, muted)
	local panel = box(body, "Details", 496, 50, 260, 226, ink)
	local stripe = box(panel, "Stripe", 0, 0, 4, 226, orange)
	local badge = require(script.Parent.Parent.UI.RankBadge)
	local emblem: ImageLabel? = nil
	local tag = label(panel, "Rarity", 42, 10, 205, 18, 12, orange)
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
	Art.icon(action, "Arrow", 195, 12, ink)
	local nextLevel = label(panel, "NextBond", 17, 107, 225, 15, 10, muted)
	local track = box(panel, "Progress", 17, 103, 225, 4, slate)
	local fill = box(track, "Fill", 0, 0, 0, 4, orange)
	local lookText = label(panel, "Look", 134, 131, 107, 19, 11, muted)
	lookText.TextXAlignment = Enum.TextXAlignment.Right
	local wallet = label(body, "Wallet", 556, 0, 198, 42, 16, orange)
	wallet.TextXAlignment = Enum.TextXAlignment.Right
	local strip: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Catalog",
		Position = UDim2.fromOffset(0, 283),
		Size = UDim2.fromOffset(756, 85),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = orange,
	}, body)
	local function refresh()
		wallet.Text = Common.cr(Common.credits())
		local item = items[index]
		if not item then
			return
		end
		local owned = Common.owns(item.id)
		price.Text = if owned then "OWNED" elseif Progression.isForSale(item.id) then Common.cr(item.price) else "REWARD"
		local species = item.id:sub(5)
		local selected = chosen[species] or species
		local wearing = player:GetAttribute("Charm") == item.id
			and Styles.resolve(species, player:GetAttribute("CompanionLook")) == selected
		action.Text = if owned and page == 1
			then (if wearing then "EQUIPPED" else "EQUIP")
			elseif owned then "VIEW IN ARMORY"
			else "REVIEW ITEM"
		for i, b in cards do
			b.BackgroundColor3 = if i == index then (if page == 1 then accents[i] else orange) else slate
			b.TextColor3 = if i == index then ink else white
		end
	end
	local function clear()
		drag = nil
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
		film.Visible = pet
		lookButton.Visible = pet and Styles.partner[item.id:sub(5)] ~= nil
		lookText.Visible = lookButton.Visible
		hero.Visible = false
		mode.Visible = false
		trial.Visible = pet and player:GetAttribute("FlowState") == "HQ" and not Common.owns(item.id)
		cycle.Visible = false
		zoom.Visible = false
		setZoom(false)
		current = 1
		clips = {}
		track.Visible = pet
		nextLevel.Visible = pet
		local accent = if pet then accents[index] else orange
		gradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(10, 27, 58)),
			ColorSequenceKeypoint.new(0.48, accent:Lerp(Color3.fromRGB(21, 64, 109), 0.65)),
			ColorSequenceKeypoint.new(1, ink),
		})
		stripe.BackgroundColor3 = accent
		action.BackgroundColor3 = accent
		code.TextColor3 = accent
		tag.TextColor3 = accent
		vp.Visible = pet
		view.root.Visible = not pet
		view:setActive(not pet)
		code.Text = if pet then "BREAKWATER    /    COMPANIONS" else "BLACKLINE    /    " .. string.upper(tabs[page])
		count.Text = string.format("%02d   /   %02d", index, #items)
		title.Text = string.upper(item.displayName)
		if emblem then
			emblem:Destroy()
		end
		emblem = badge.draw(panel, item.rarity, 14, 6, 24)
		tag.Text = string.upper(item.rarity .. "   /   " .. item.role)
		desc.Text = item.description
		if pet then
			local id = item.id:sub(5)
			local selected = chosen[id] or Styles.resolve(id, player:GetAttribute("CompanionLook"))
			chosen[id] = selected
			local alternate = selected ~= id
			lookText.Text = string.upper(Styles.names[selected] or "")
			lookButton.Text = Styles.counter(id,selected)
			clips = Rig.actions[id] or {}
			if alternate and not Styles.skills[selected] then
				clips = table.clone(clips)
				for _, actionName in
					(if id == "Cairn"
						then { "DoubleBite", "HornToss", "UnlockRoar", "FaceOff", "SprintLoop", "SkyDescend_Land" }
						else {
							"RingLaunch",
							"GroundSlam",
							"DiveGrab",
							"PerchLand",
							"SkyDescend",
							"LookAt",
							"CarryLoop",
							"Throw",
						})
				do
					table.insert(clips, { string.upper(actionName), id .. "_" .. actionName })
				end
			end
			local img = if alternate then nil else Art.portrait(id)
			if img then
				hero.ImageContent = Content.fromObject(img)
				hero.Visible = true
				mode.Visible = true
				mode.Text = "3D VIEW"
				vp.Visible = false
			end
			local rig = Fauna.create(id, nil)
			yaw = 0
			drag = nil
			rig.Parent = vp
			model = rig
			task.defer(function()
				local detailed = Art.model(selected)
				if not detailed then
					return
				end
				if model ~= rig then
					detailed:Destroy()
					return
				end
				rig:Destroy()
				model = detailed
				if player:GetAttribute("Setting_reduceMotion") ~= true then
					vp.Visible = true
					hero.Visible = false
					mode.Text = "ARTWORK"
					if id == "Cairn" then
						current = if selected=="CairnDusk" then 5 else 3
						yaw = 0.48
					end
				end
				updateClip()
				detailed:PivotTo(CFrame.identity)
				detailed.Parent = vp
				local cf, dimensions = detailed:GetBoundingBox()
				local radius = math.max(dimensions.Y, dimensions.X / 1.55, dimensions.Z * 0.9) * 2.35
				camera.CFrame = CFrame.lookAt(cf.Position + Vector3.new(0.52, 0.18, -1).Unit * radius, cf.Position)
			end)
			local xp = player:GetAttribute("PetXP_" .. id) or 0
			code.Text = "BREAKWATER   /   " .. roles[index]
			desc.Text = Styles.summary(selected) or skills[index]
			local cap = if xp < Rules.Level2 then Rules.Level2 else Rules.Level3
			local start = if xp < Rules.Level2 then 0 else Rules.Level2
			fill.Size = UDim2.fromScale(math.clamp((xp - start) / (cap - start), 0, 1), 1)
			fill.BackgroundColor3 = accent
			nextLevel.Text = if xp >= Rules.Level3
				then "MAX BOND"
				else string.format("%d XP TO BOND LEVEL %d", cap - xp, Rules.level(xp) + 1)
			tag.Text = string.format(
				"LV %d    /    %s    /    %d LIVES",
				Rules.level(xp),
				string.upper(item.rarity),
				Rules.Lives
			)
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
	lookButton.Activated:Connect(function()
		local id = items[index].id:sub(5)
		if Styles.partner[id] then
			chosen[id] = Styles.nextLook(id,chosen[id])
			selectAt(index)
		end
	end)
	film.Activated:Connect(function()
		local id = items[index].id:sub(5)
		Reveal.preview(id, chosen[id])
	end)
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
				local thumb: ViewportFrame = Kit.new("ViewportFrame", {
					Name = "Portrait",
					Size = UDim2.fromOffset(66, 66),
					Position = UDim2.fromOffset(-67, 5),
					BackgroundTransparency = 1,
					Ambient = Color3.fromRGB(207, 216, 230),
					ZIndex = 5,
				}, b)
				local artwork = Art.portrait(item.id:sub(5))
				if artwork then
					thumb.Visible = false
					Kit.new("ImageLabel", {
						Name = "Art",
						ImageContent = Content.fromObject(artwork),
						BackgroundTransparency = 1,
						Position = UDim2.fromOffset(-81, 0),
						Size = UDim2.fromOffset(100, 76),
						ScaleType = Enum.ScaleType.Fit,
						ZIndex = 6,
					}, b)
				else
					local pet = Fauna.create(item.id:sub(5), nil)
					pet.Parent = thumb
					local cf, size = pet:GetBoundingBox()
					local pos = cf.Position
					thumb.CurrentCamera = Kit.new("Camera", {
						FieldOfView = 36,
						CFrame = CFrame.lookAt(
							pos + Vector3.new(0.65, 0.28, -1).Unit * math.max(size.X * 0.87, size.Y, size.Z) * 1.96,
							pos
						),
					}, thumb)
				end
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
	table.insert(links, "CUPS")
	local width = math.floor(450 / #links)
	for i, name in links do
		local b = button(nav, name, name, (i - 1) * width, 0, width - 4, 41)
		b.Activated:Connect(function()
			if name == "CUPS" then
				Cups.open()
				return
			end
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
		if item and page == 1 and Common.owns(item.id) then
			Net.event("ShopEquip"):FireServer(item.id, chosen[item.id:sub(5)])
			return
		end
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
		if Cups.handled(input) or not m:isOpen() or Input:GetFocusedTextBox() then
			return
		end
		local key = input.KeyCode
		if ItemStats.isOpen() then
			if key == Enum.KeyCode.B or key == Enum.KeyCode.ButtonB or key == Enum.KeyCode.Escape then
				ItemStats.close()
			end
			return
		end
		if key == Enum.KeyCode.Escape or (not processed and (key == Enum.KeyCode.B or key == Enum.KeyCode.ButtonB)) then
			m:close()
		elseif not processed and key == Enum.KeyCode.Left then
			selectAt(index - 1)
		elseif not processed and key == Enum.KeyCode.Right then
			selectAt(index + 1)
		end
	end)
	for _, attr in { "Credits", "Owned", "CompanionLook", "Charm" } do
		player:GetAttributeChangedSignal(attr):Connect(function()
			if m:isOpen() then
				refresh()
			end
		end)
	end
	local connection: RBXScriptConnection? = nil
	m.Closed:Connect(function()
		Cups.close()
		ItemStats.close()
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
			if player.PlayerGui:FindFirstChild("Skyfall") then
				return
			end
			if not rig or hero.Visible or player:GetAttribute("Setting_reduceMotion") == true then
				return
			end
			local t = os.clock()
			if rig.PrimaryPart and rig.PrimaryPart:IsA("MeshPart") then
				if clips[current] then
					Rig.pose(rig, clips[current][2], t - started)
				end
				if not drag then
					rig:PivotTo(CFrame.Angles(0, yaw + math.sin(t * 0.65) * 0.18, 0))
				end
				return
			end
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
