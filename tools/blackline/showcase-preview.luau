if not game:GetService("RunService"):IsStudio() then
	return
end
local p = game.Players.LocalPlayer
local ui = p:WaitForChild("PlayerGui")
local cl = script
task.wait(2)
local store = require(cl.Screens.Storefront)
local up = require(cl.UI.LevelCelebration)
if ui:FindFirstChild("LocalPreview") then
	ui.LocalPreview:Destroy()
end
local screen = Instance.new("ScreenGui")
screen.Name = "LocalPreview"
screen.IgnoreGuiInset = true
screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screen.DisplayOrder = 99
screen.ResetOnSpawn = false
screen.Parent = ui
local h = Instance.new("Frame")
h.BackgroundTransparency = 1
h.AnchorPoint = Vector2.new(0.5, 0)
h.Position = UDim2.fromScale(0.5, 0)
h.Size = UDim2.fromOffset(640, 68)
h.Parent = screen
local scale = Instance.new("UIScale")
local function resize()
	local w = screen.AbsoluteSize.X
	scale.Scale = if w > 1 then math.min(1.35, w / 660) else 1
end
resize()
screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
scale.Parent = h
local function btn(name, off, width, act)
	local b = Instance.new("TextButton")
	b.Size = UDim2.fromOffset(width, 30)
	b.Position = UDim2.new(1, -off, 1, -35)
	b.BackgroundColor3 = Color3.fromRGB(16, 27, 41)
	b.TextColor3 = Color3.fromRGB(255, 186, 90)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 12
	b.Text = name
	b.Parent = screen
	Instance.new("UICorner", b)
	b.Activated:Connect(act)
end
local count = 0
store.open()
local function demo()
	count += 1
	local lv = if count<=4 then ({ 5, 10, 20, 30 })[count] else 2+(count-5)%29
	local need = require(game.ReplicatedStorage.CrosswireShared.Progression).xpToNext(lv)
	up.show(
		h,
		"demo-" .. os.clock(),
		lv - 1,
		lv,
		math.floor(need * 0.42) + 125,
		"PREVIEW    /    MATCH XP",
		p:GetAttribute("Setting_reduceMotion") == true,
		math.floor(need * 0.42),
		need
	)
end
if game.ReplicatedStorage:FindFirstChild("BlacklineModels") then
	btn("MODELS",342,91,function() require(cl.UI.StudioGallery).open() end)
end
btn("SHOP", 246, 65, store.open)
btn("LEVEL UP", 176, 125, demo)
btn("×", 46, 38, function()
	screen:Destroy()
end)
task.delay(1, demo)
