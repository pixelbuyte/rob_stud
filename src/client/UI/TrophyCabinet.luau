--!strict
local Kit = require(script.Parent.Kit)
local Cups = require(game.ReplicatedStorage.CrosswireShared.CareerCups)
local player = game:GetService("Players").LocalPlayer
local input = game:GetService("UserInputService")
local run = game:GetService("RunService")
local Cabinet = {}
local rgb = Color3.fromRGB
local v, cf, rot = Vector3.new, CFrame.new, CFrame.Angles
local ink = rgb(9, 18, 35)
local steel = rgb(31, 51, 78)
local ice = rgb(103, 222, 255)
local white = rgb(240, 247, 255)
local muted = rgb(164, 188, 216)
local function wins(): number
	return player:GetAttribute("Career_Wins") or 0
end
local function makeCup(view: ViewportFrame, index: number)
	local color = Cups.tiers[index].metal
	local shadow = color:Lerp(ink, 0.52)
	local edge = color:Lerp(white, 0.35)
	local function part(name: string, size: Vector3, pose: CFrame, tint: Color3)
		local p = Instance.new("Part")
		p.Name = name
		p.Anchored = true
		p.CanCollide = false
		p.Color = tint
		p.Size = size
		p.Material = Enum.Material.Metal
		p.CFrame = pose
		p.Parent = view
		return p
	end
	local function disc(y: number, r: number, h: number, c: Color3)
		part("Ring", v(h, 2 * r, 2 * r), cf(0, y, 0) * rot(0, 0, math.pi / 2), c).Shape = Enum.PartType.Cylinder
	end
	disc(0.08, 0.91, 0.16, ink)
	disc(0.18, 0.86, 0.05, color)
	disc(0.35, 0.79, 0.3, steel)
	disc(0.52, 0.81, 0.07, edge)
	disc(0.65, 0.55, 0.19, shadow)
	disc(0.96, 0.22, 0.58, color)
	disc(1.23, 0.39, 0.12, edge)
	for i = 0, 15 do
		local axis = rot(0, i * math.pi / 8, 0)
		part(
			"Flute",
			v(0.29, 1.32, 0.12),
			axis * cf(0, 1.88, 0.67) * rot(0.42, 0, 0),
			if i % 2 == 0 then color else shadow
		)
		part("Crown", v(0.39, 0.52, 0.1), axis * cf(0, 2.69, 0.94), if i % 4 == 0 then edge else color)
	end
	disc(2.47, 1, 0.1, shadow)
	disc(2.98, 1.08, 0.11, edge)
	disc(3.04, 0.96, 0.035, shadow)
	disc(3.065, 0.79, 0.02, ink)
	for _, side in { -1, 1 } do
		for j = 0, 8 do
			local a = j * math.pi / 8
			part(
				"Handle",
				v(0.13, 0.32, 0.15),
				cf(side * (0.87 + 0.63 * math.sin(a)), 2.28 + 0.55 * math.cos(a), 0) * rot(0, 0, side * (1.57 - a)),
				if j % 2 == 0 then color else edge
			)
		end
		part("Tail", v(0.57, 0.12, 0.15), cf(side * 0.67, 1.66, 0) * rot(0, 0, side * 0.35), color)
	end
	for _, side in { -1, 1 } do
		part("Crest", v(0.52, 0.52, 0.1), cf(0, 2.3, side * 0.93) * rot(0, 0, 0.785), ink)
		part("Crystal", v(0.32, 0.32, 0.13), cf(0, 2.3, side * 0.97) * rot(0, 0, 0.785), edge)
		for j = 1, index do
			part(
				"Stripe",
				v(0.066, 0.18, 0.05),
				cf((j - (index + 1) / 2) * 0.135, 0.35, 0.795 * side) * rot(0, 0, -0.27),
				color
			)
		end
	end
	if index >= 3 then
		for i = 0, 7 do
			local a = rot(0, i * math.pi / 4, 0)
			part("Finial", v(0.255, 0.255, 0.1), a * cf(0, 3.05, 0.99) * rot(0, 0, 0.785), color)
		end
	end
	if index == 4 then
		for i = 0, 3 do
			part("Spire", v(0.37, 0.37, 0.37), cf(0, 3.5, 0) * rot(0.785, i * 0.39, 0.785), color)
		end
	end
	local cam = Instance.new("Camera")
	cam.FieldOfView = 36
	cam.Parent = view
	view.CurrentCamera = cam
	return function(a: number)
		cam.CFrame = CFrame.lookAt(v(math.sin(a) * 6.75, 3.13, math.cos(a) * 6.75), v(0, 1.69, 0))
	end
end
local modal: any = nil
local consumed: InputObject? = nil
local function build()
	local m = Kit.modal(
		"CareerCups",
		{ title = "CAREER   /   CUPS", size = Vector2.new(784, 432), exclusive = false, displayOrder = 48 }
	)
	modal = m
	local body = m.body
	m.panel.BackgroundColor3 = ink
	m.panel.BackgroundTransparency = 0
	local function label(parent: Instance, key: string, y: number, h: number, size: number, color: Color3)
		local l: TextLabel = Kit.new("TextLabel", {
			Name = key,
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.new(1, 0, 0, h),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = size,
			TextColor3 = color,
			Text = "",
		}, parent)
		return l
	end
	local headline = label(body, "Summary", 0, 42, 16, white)
	local info = label(body, "Next", 328, 36, 14, ice)
	local updates: { (number) -> () } = {}
	local cameras: { (number) -> () } = {}
	for i, tier in Cups.tiers do
		local color = tier.metal
		local card: Frame = Kit.new("Frame", {
			Name = tier.finish,
			BackgroundColor3 = white,
			Size = UDim2.fromOffset(183, 274),
			Position = UDim2.fromOffset(191 * (i - 1), 48),
			BorderSizePixel = 0,
		}, body)
		Kit.new("UIGradient", { Rotation = 82, Color = ColorSequence.new(color:Lerp(ink, 0.68), ink) }, card)
		Kit.new("UICorner", { CornerRadius = UDim.new(0, 9) }, card)
		local outline = Kit.new("UIStroke", { Color = color, Transparency = 0.5 }, card)
		label(card, "Finish", 9, 20, 12, color).Text = tier.finish
		local view: ViewportFrame = Kit.new("ViewportFrame", {
			Name = "Cup",
			Position = UDim2.fromOffset(0, 27),
			Size = UDim2.fromOffset(183, 157),
			BackgroundTransparency = 1,
			Ambient = rgb(144, 171, 214),
			LightColor = rgb(254, 232, 202),
			LightDirection = v(-0.55, -0.85, -0.88),
		}, card)
		cameras[i] = makeCup(view, i)
		cameras[i](0.24)
		label(card, "Title", 180, 26, 18, white).Text = tier.name
		local status = label(card, "Status", 208, 26, 12, muted)
		local rail = Kit.new(
			"Frame",
			{
				BackgroundColor3 = steel,
				BorderSizePixel = 0,
				Size = UDim2.fromOffset(147, 5),
				Position = UDim2.fromOffset(18, 243),
			},
			card
		)
		local fill = Kit.new("Frame", { Name = "Wins", BorderSizePixel = 0, BackgroundColor3 = color }, rail)
		updates[i] = function(total)
			local earned = total >= tier.wins
			status.Text = if earned
				then "EARNED    /    " .. tier.wins .. (if tier.wins == 1 then " WIN" else " WINS")
				else string.format("%d  /  %d %s", total, tier.wins, if tier.wins == 1 then "WIN" else "WINS")
			status.TextColor3 = if earned then color else muted
			view.ImageColor3 = if earned then white else rgb(166, 181, 202)
			outline.Transparency = if earned then 0.08 else 0.65
			fill.Size = UDim2.fromScale(math.clamp(total / tier.wins, 0, 1), 1)
		end
	end
	local function refresh()
		local total = wins()
		local count = Cups.count(total)
		headline.Text = string.format(
			"%d CAREER %s      /      %d OF %d CUPS EARNED",
			total,
			if total == 1 then "WIN" else "WINS",
			count,
			#Cups.tiers
		)
		local nextTier = Cups.tiers[count + 1]
		if nextTier then
			local remaining = nextTier.wins - total
			info.Text = string.format(
				"%d MORE %s TO UNLOCK %s",
				remaining,
				if remaining == 1 then "WIN" else "WINS",
				nextTier.name
			)
		else
			info.Text = "COMPLETE COLLECTION"
		end
		for _, update in updates do
			update(total)
		end
	end
	local loop: RBXScriptConnection? = nil
	m.Opened:Connect(function()
		refresh()
		if loop then
			loop:Disconnect()
		end
		local elapsed = 0
		loop = run.RenderStepped:Connect(function(dt)
			elapsed += dt
			local angle = if player:GetAttribute("Setting_reduceMotion") == true
				then 0.24
				else 0.53 * math.sin(elapsed * 0.89)
			for _, draw in cameras do
				draw(angle)
			end
		end)
	end)
	m.Closed:Connect(function()
		if loop then
			loop:Disconnect()
			loop = nil
		end
	end)
	player:GetAttributeChangedSignal("Career_Wins"):Connect(refresh)
	input.InputBegan:Connect(function(key)
		if not m:isOpen() or input:GetFocusedTextBox() then
			return
		end
		if
			key.KeyCode == Enum.KeyCode.B
			or key.KeyCode == Enum.KeyCode.ButtonB
			or key.KeyCode == Enum.KeyCode.Escape
		then
			consumed = key
			m:close()
		end
	end)
end
function Cabinet.open()
	if not modal then
		build()
	end
	modal:open()
end
function Cabinet.handled(key: InputObject): boolean
	return consumed == key or Cabinet.isOpen()
end
function Cabinet.isOpen(): boolean
	return modal ~= nil and modal:isOpen()
end
function Cabinet.close()
	if modal then
		modal:close()
	end
end
function Cabinet.start()
	local prior = Cups.count(wins())
	player:GetAttributeChangedSignal("Career_Wins"):Connect(function()
		local count = Cups.count(wins())
		if player:GetAttribute("ProfileLoaded") == true and count > prior then
			Kit.toast("CUP EARNED    /    " .. Cups.tiers[count].name)
		end
		prior = count
	end)
end
return Cabinet
