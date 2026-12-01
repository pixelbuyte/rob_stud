--!strict
-- BLACKLINE first-frame client script (ReplicatedFirst.BlacklineFirst). Runs before anything else loads:
--   1. Locks phones and tablets to landscape (the game is designed for 16:9; portrait is never used).
--   2. Replaces Roblox's default loading screen with the BLACKLINE one (icon, title, progress bar, tip)
--      and fades it out once the game has loaded and the client has had a moment to build its UI.

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")

local ICON = "rbxassetid://118260957270217" -- docs/blackline/marketing/icon_512.png
local ORANGE = Color3.fromRGB(255, 122, 26)
local GRAPHITE = Color3.fromRGB(18, 20, 25)
local TEXT = Color3.fromRGB(236, 233, 227)
local MUTED = Color3.fromRGB(154, 160, 171)
local MIN_SECONDS = 2.5 -- keep the screen up at least this long so it doesn't flash
local MAX_SECONDS = 30 -- never block the game longer than this, even if assets are slow

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

-- 1. Landscape lock. LandscapeSensor lets the phone flip between the two landscape sides but never portrait.
StarterGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor
playerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor

-- 2. Loading screen.
local gui = Instance.new("ScreenGui")
gui.Name = "BlacklineLoading"
gui.IgnoreGuiInset = true
gui.ResetOnSpawn = false
gui.DisplayOrder = 1000
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local bg = Instance.new("Frame")
bg.Size = UDim2.fromScale(1, 1)
bg.BackgroundColor3 = GRAPHITE
bg.BorderSizePixel = 0
bg.Parent = gui
local grad = Instance.new("UIGradient")
grad.Rotation = 90
grad.Color = ColorSequence.new(Color3.fromRGB(30, 33, 41), GRAPHITE)
grad.Parent = bg

local center = Instance.new("Frame")
center.AnchorPoint = Vector2.new(0.5, 0.5)
center.Position = UDim2.fromScale(0.5, 0.46)
center.Size = UDim2.fromOffset(420, 300)
center.BackgroundTransparency = 1
center.Parent = bg
local scale = Instance.new("UIScale")
scale.Parent = center
local function fit()
	local cam = workspace.CurrentCamera
	local view = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	scale.Scale = math.clamp(math.min(view.X / 640, view.Y / 400), 0.6, 1.6)
end
fit()
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fit)
end

local icon = Instance.new("ImageLabel")
icon.AnchorPoint = Vector2.new(0.5, 0)
icon.Position = UDim2.new(0.5, 0, 0, 0)
icon.Size = UDim2.fromOffset(132, 132)
icon.BackgroundTransparency = 1
icon.Image = ICON
icon.ScaleType = Enum.ScaleType.Fit
icon.Parent = center
local iconCorner = Instance.new("UICorner")
iconCorner.CornerRadius = UDim.new(0, 18)
iconCorner.Parent = icon

local title = Instance.new("TextLabel")
title.AnchorPoint = Vector2.new(0.5, 0)
title.Position = UDim2.new(0.5, 0, 0, 146)
title.Size = UDim2.fromOffset(420, 52)
title.BackgroundTransparency = 1
title.Font = Enum.Font.GothamBlack
title.RichText = true
title.Text = 'BLACKLINE <font color="#FF7A1A">///</font>'
title.TextColor3 = TEXT
title.TextSize = 44
title.Parent = center

local sub = Instance.new("TextLabel")
sub.AnchorPoint = Vector2.new(0.5, 0)
sub.Position = UDim2.new(0.5, 0, 0, 196)
sub.Size = UDim2.fromOffset(420, 20)
sub.BackgroundTransparency = 1
sub.Font = Enum.Font.GothamBold
sub.Text = "COMPETITIVE 4V4 TACTICAL SHOOTER"
sub.TextColor3 = MUTED
sub.TextSize = 13
sub.Parent = center

local barBack = Instance.new("Frame")
barBack.AnchorPoint = Vector2.new(0.5, 0)
barBack.Position = UDim2.new(0.5, 0, 0, 238)
barBack.Size = UDim2.fromOffset(300, 6)
barBack.BackgroundColor3 = Color3.fromRGB(47, 52, 64)
barBack.BorderSizePixel = 0
barBack.Parent = center
local barFill = Instance.new("Frame")
barFill.Size = UDim2.fromScale(0, 1)
barFill.BackgroundColor3 = ORANGE
barFill.BorderSizePixel = 0
barFill.Parent = barBack

local status = Instance.new("TextLabel")
status.AnchorPoint = Vector2.new(0.5, 0)
status.Position = UDim2.new(0.5, 0, 0, 254)
status.Size = UDim2.fromOffset(420, 18)
status.BackgroundTransparency = 1
status.Font = Enum.Font.GothamMedium
status.Text = "LOADING"
status.TextColor3 = MUTED
status.TextSize = 12
status.Parent = center

local tips = {
	"Every hit restarts your health recovery. Break line of sight to heal.",
	"Shoot an explosive barrel to clear a room.",
	"Hold the podium button to see the live scoreboard.",
	"Melee powers keep cooling down while you switch weapons.",
	"Spend Credits in the Armory. Nothing is sold for Robux.",
}
local tip = Instance.new("TextLabel")
tip.AnchorPoint = Vector2.new(0.5, 1)
tip.Position = UDim2.new(0.5, 0, 1, -28)
tip.Size = UDim2.new(1, -40, 0, 20)
tip.BackgroundTransparency = 1
tip.Font = Enum.Font.Gotham
tip.Text = "TIP  " .. tips[math.random(1, #tips)]
tip.TextColor3 = MUTED
tip.TextSize = 14
tip.TextWrapped = true
tip.Parent = bg

gui.Parent = playerGui
ReplicatedFirst:RemoveDefaultLoadingScreen()

local started = os.clock()
local function setProgress(p: number)
	barFill.Size = UDim2.fromScale(math.clamp(p, 0, 1), 1)
end

-- Progress: game load counts for most of the bar; the request queue shrinking fills the rest.
local loaded = game:IsLoaded()
if not loaded then
	game.Loaded:Connect(function()
		loaded = true
	end)
end
local peakQueue = 1
while os.clock() - started < MAX_SECONDS do
	local queue = ContentProvider.RequestQueueSize
	peakQueue = math.max(peakQueue, queue)
	local assetShare = 1 - queue / peakQueue
	local p = if loaded then 0.7 + 0.3 * assetShare else 0.7 * math.min(1, (os.clock() - started) / 6)
	setProgress(p)
	status.Text = if loaded then "PREPARING HQ" else "LOADING"
	if loaded and queue == 0 and os.clock() - started >= MIN_SECONDS then
		break
	end
	task.wait(0.1)
end
setProgress(1)
status.Text = "READY"
task.wait(0.35)

-- Fade out.
local info = TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
TweenService:Create(bg, info, { BackgroundTransparency = 1 }):Play()
for _, d in gui:GetDescendants() do
	if d:IsA("TextLabel") then
		TweenService:Create(d, info, { TextTransparency = 1 }):Play()
	elseif d:IsA("ImageLabel") then
		TweenService:Create(d, info, { ImageTransparency = 1 }):Play()
	elseif d:IsA("Frame") and d ~= bg and d.BackgroundTransparency < 1 then
		TweenService:Create(d, info, { BackgroundTransparency = 1 }):Play()
	end
end
task.wait(0.55)
gui:Destroy()
