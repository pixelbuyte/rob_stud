--!strict
-- Local inspection tool. Mount this only in a Studio test place containing BlacklineModels.
local function open()
	if not game:GetService("RunService"):IsStudio() or game.PlaceId ~= 0 then
		return
	end
	local ui = game.Players.LocalPlayer.PlayerGui
	if ui:FindFirstChild("Archive") then
		return
	end
	local archive = game.ReplicatedStorage:FindFirstChild("BlacklineModels")
	if not archive then
		return
	end
	local Kit = require(script.Parent.Kit)
	local gui = Kit.screen("Archive", 106)
	gui.IgnoreGuiInset = true
	local root = Kit.new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(11, 21, 40) }, gui)
	local viewport: ViewportFrame = Kit.new(
		"ViewportFrame",
		{
			BackgroundTransparency = 1,
			Position = UDim2.fromScale(0.26, 0.12),
			Size = UDim2.fromScale(0.73, 0.75),
			Ambient = Color3.fromRGB(170, 185, 215),
			LightColor = Color3.fromRGB(250, 235, 210),
			LightDirection = Vector3.new(-0.75, -1, -0.34),
		},
		root
	)
	local cam = Instance.new("Camera", viewport)
	cam.FieldOfView = 33
	viewport.CurrentCamera = cam
	local cyan = Color3.fromRGB(90, 223, 255)
	local slate = Color3.fromRGB(27, 47, 76)
	local selected = Color3.fromRGB(36, 87, 148)
	local white = Color3.fromRGB(240, 248, 255)
	local function label(x: number, y: number, w: number, h: number, title: string, size: number)
		return Kit.new(
			"TextLabel",
			{
				Position = UDim2.fromScale(x, y),
				Size = UDim2.fromScale(w, h),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBlack,
				TextSize = size,
				TextColor3 = cyan,
				Text = title,
				TextTruncate = Enum.TextTruncate.AtEnd,
			},
			root
		)
	end
	local function button(parent: Instance, title: string, pos: UDim2, size: UDim2)
		local b: TextButton = Kit.new(
			"TextButton",
			{
				Name = title,
				Text = title,
				TextSize = 14,
				Font = Enum.Font.GothamBold,
				TextColor3 = white,
				Position = pos,
				Size = size,
				BackgroundColor3 = slate,
				BorderSizePixel = 0,
				TextTruncate = Enum.TextTruncate.AtEnd,
			},
			parent
		)
		Kit.new("UICorner", { CornerRadius = UDim.new(0, 5) }, b)
		return b
	end
	local title = label(0.27, 0.032, 0.61, 0.067, "", 22)
	local list: ScrollingFrame = Kit.new(
		"ScrollingFrame",
		{
			Size = UDim2.fromScale(0.24, 0.85),
			Position = UDim2.fromScale(0.02, 0.115),
			ScrollBarThickness = 4,
			ScrollBarImageColor3 = cyan,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
		},
		root
	)
	local all: { Instance } = {}
	for _, group in { "HQ_Gadgets_Vehicles_Plants", "Creatures", "MonasteryKit" } do
		local items = archive:WaitForChild(group):GetChildren()
		table.sort(items, function(a, b)
			return a.Name < b.Name
		end)
		for _, m in items do
			if m:IsA("Model") then
				table.insert(all, m)
			end
		end
	end
	label(0.015, 0.032, 0.24, 0.067, "ARCHIVE    /    " .. #all, 17)
	list.CanvasSize = UDim2.fromOffset(0, #all * 43)
	local entries: { TextButton } = {}
	local current: Model? = nil
	local index = 1
	local angle = 0
	local spin = true
	local zoom = 1
	local radius = 10
	local focus = Vector3.zero
	local function selectAt(i: number)
		if current then
			current:Destroy()
		end
		index = (i - 1) % #all + 1
		local selectedModel = all[index]
		local m = selectedModel:Clone() :: Model
		current = m
		m:PivotTo(CFrame.identity)
		m.Parent = viewport
		local cf, size = m:GetBoundingBox()
		focus = cf.Position
		radius = size.Magnitude * 1.62
		angle = 0.47
		zoom = 1
		title.Text = string.format("%02d     /     %s", index, string.upper(selectedModel.Name:gsub("_", " ")))
		for k, b in entries do
			b.BackgroundColor3 = if k == index then selected else slate
		end
		local y = (index - 1) * 43
		if y < list.CanvasPosition.Y or y + 40 > list.CanvasPosition.Y + list.AbsoluteSize.Y then
			list.CanvasPosition = Vector2.new(0, math.max(0, y - 48))
		end
	end
	for i, m in all do
		local b = button(
			list,
			string.format("   %02d    %s", i, m.Name:gsub("_", " ")),
			UDim2.fromOffset(0, (i - 1) * 43),
			UDim2.new(1, -8, 0, 38)
		)
		b.TextXAlignment = Enum.TextXAlignment.Left
		entries[i] = b
		b.Activated:Connect(function()
			selectAt(i)
		end)
	end
	local function footer(n: number, title: string)
		return button(root, title, UDim2.fromScale(0.332 + n * 0.15, 0.89), UDim2.fromScale(0.135, 0.064))
	end
	footer(0, "PREV").Activated:Connect(function()
		selectAt(index - 1)
	end)
	local pause = footer(1, "PAUSE")
	pause.Activated:Connect(function()
		spin = not spin
		pause.Text = if spin then "PAUSE" else "ROTATE"
	end)
	footer(2, "ZOOM").Activated:Connect(function()
		zoom = if zoom == 1 then 0.67 else 1
	end)
	footer(3, "NEXT").Activated:Connect(function()
		selectAt(index + 1)
	end)
	button(root, "CLOSE", UDim2.fromScale(0.885, 0.032), UDim2.fromScale(0.1, 0.067)).Activated:Connect(function()
		gui:Destroy()
	end)
	local start = 1
	for i, m in all do
		if m.Name == "HQ_TrophyGallery" then
			start = i
		end
	end
	selectAt(start)
	local loop = game:GetService("RunService").RenderStepped:Connect(function(dt)
		if spin then
			angle += dt * 0.42
		end
		cam.CFrame = CFrame.lookAt(focus + Vector3.new(math.sin(angle), 0.31, -math.cos(angle)) * radius * zoom, focus)
	end)
	gui.Destroying:Connect(function()
		loop:Disconnect()
	end)
end
return { open = open }
