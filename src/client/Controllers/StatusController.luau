--!strict
-- Local feedback for server statuses (StatusSystem). Today: Slowed (Glacial Slam).
--   A subtle frost vignette (four soft cyan edge gradients) while the local character's
--   SlowFactor applies (SlowedUntil, server time, still in the future). It never blocks input.
--   StatusController.speedFactor() -> number   the local walk speed multiplier (slow x [Cinematic] haste, 1 when neither);
--     the walk speed code (WeaponController) multiplies by it.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local StatusController = {}

local player = Players.LocalPlayer

local FROST = Color3.fromRGB(150, 225, 255)
local EDGE = 0.16 -- fraction of the screen each edge gradient covers
local PEAK = 0.55 -- transparency at the very edge while fully shown (subtle)
local FADE_PER_SECOND = 6

local gui: ScreenGui? = nil
local edges: { Frame } = {}
local shown = 0 -- 0 hidden .. 1 fully shown

-- The slow alone (1 when not slowed).
local function slowFactor(): number
	local character = player.Character
	if character == nil then
		return 1
	end
	local factor = character:GetAttribute("SlowFactor")
	local untilAt = character:GetAttribute("SlowedUntil")
	if typeof(factor) == "number" and typeof(untilAt) == "number" and untilAt > workspace:GetServerTimeNow() then
		return math.clamp(factor, 0.1, 1)
	end
	return 1
end

-- [Cinematic] Hasted (Frostfang's Moon Howl): HasteFactor (1..1.5) while HastedUntil is in the future.
local function hasteFactor(): number
	local character = player.Character
	if character == nil then
		return 1
	end
	local factor = character:GetAttribute("HasteFactor")
	local untilAt = character:GetAttribute("HastedUntil")
	if typeof(factor) == "number" and factor == factor and typeof(untilAt) == "number" and untilAt > workspace:GetServerTimeNow() then
		return math.clamp(factor, 1, 1.5)
	end
	return 1
end

function StatusController.speedFactor(): number
	return slowFactor() * hasteFactor()
end

function StatusController.isSlowed(): boolean
	return slowFactor() < 1
end

-- One edge: a frame whose gradient goes from frost at the edge to clear toward the centre.
local function edge(parent: ScreenGui, name: string, size: UDim2, position: UDim2, rotation: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundColor3 = FROST
	frame.BorderSizePixel = 0
	frame.Size = size
	frame.Position = position
	frame.BackgroundTransparency = 0
	frame.Active = false
	frame.Parent = parent
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = rotation
	gradient.Parent = frame
	table.insert(edges, frame)
	return frame
end

local function setShown(alpha: number)
	for _, frame in edges do
		local gradient = frame:FindFirstChildOfClass("UIGradient")
		if gradient then
			local inner = 1
			local outer = 1 - (1 - PEAK) * alpha
			gradient.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, outer),
				NumberSequenceKeypoint.new(1, inner),
			})
		end
	end
	local g = gui
	if g then
		g.Enabled = alpha > 0.001
	end
end

local function build()
	local playerGui = player:WaitForChild("PlayerGui")
	local screen = Instance.new("ScreenGui")
	screen.Name = "BlacklineStatus"
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = true
	screen.DisplayOrder = -5 -- under the HUD and controls
	screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screen.Enabled = false
	-- Gradient 0 = the screen edge, 1 = toward the centre.
	edge(screen, "Top", UDim2.new(1, 0, EDGE, 0), UDim2.fromScale(0, 0), 90)
	edge(screen, "Bottom", UDim2.new(1, 0, EDGE, 0), UDim2.fromScale(0, 1 - EDGE), -90)
	edge(screen, "Left", UDim2.new(EDGE * 0.6, 0, 1, 0), UDim2.fromScale(0, 0), 0)
	edge(screen, "Right", UDim2.new(EDGE * 0.6, 0, 1, 0), UDim2.fromScale(1 - EDGE * 0.6, 0), 180)
	screen.Parent = playerGui
	gui = screen
	setShown(0)
end

function StatusController.init() end

function StatusController.start()
	build()
	RunService.Heartbeat:Connect(function(dt: number)
		local target = if StatusController.isSlowed() then 1 else 0
		if shown == target then
			return
		end
		local step = FADE_PER_SECOND * dt
		if target > shown then
			shown = math.min(target, shown + step)
		else
			shown = math.max(target, shown - step)
		end
		setShown(shown)
	end)
end

return StatusController
