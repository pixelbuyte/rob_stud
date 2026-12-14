--!strict
-- Oxygen tier progress (docs/blackline/SWIMMING.md; Config.Swim.OxygenTiers, shared/Util/OxygenTiers).
--   * OxygenProgress.mount(parent, layoutOrder): a small line + bar for the HQ overlay (HQScreen puts
--     it under its menu buttons): "OXYGEN 14s → 24s AT LVL 10", the bar filling with levels toward
--     the next tier; "OXYGEN 28s · MAX" at the top tier. Follows the Player attribute Level.
--   * OxygenProgress.watch(): when the Level attribute rises across a tier (after a match or any
--     time), queues the unlock banner (UI/UnlockBanner) "OXYGEN UPGRADED" / "24 s underwater". During a
--     match (FlowState "InMatch") the banner waits until the player leaves it. FlowController raises
--     the LEVEL UP banner from the same attribute; the oxygen banner queues behind it.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local OxygenTiers = require(ReplicatedStorage.CrosswireShared.Util.OxygenTiers)
local Kit = require(script.Parent.Kit)
local UnlockBanner = require(script.Parent.UnlockBanner)

local OxygenProgress = {}

local player = Players.LocalPlayer
local Colors = Kit.Colors
local Fonts = Kit.Fonts
local AIR = Color3.fromRGB(96, 206, 255)
local SIZE = Vector2.new(232, 30) -- HQScreen's COLUMN_WIDTH
local BANNER_KIND = "Oxygen" -- UnlockBanner kicker "OXYGEN"

local watching = false
local pendingSeconds: number? = nil -- an upgrade waiting for the player to leave the match

local function levelNumber(): number?
	local value = player:GetAttribute("Level")
	if typeof(value) == "number" and value == value then
		return math.floor(value)
	end
	return nil
end

local function describe(level: number?): (string, number)
	local current, nextTier = OxygenTiers.tiersAround(level or 1)
	local seconds = if current then current.seconds else OxygenTiers.baseSeconds()
	if nextTier == nil then
		return string.format("OXYGEN %ds \u{00B7} MAX", seconds), 1
	end
	local from = if current then current.level else 1
	local span = math.max(nextTier.level - from, 1)
	local share = math.clamp(((level or 1) - from) / span, 0, 1)
	return string.format("OXYGEN %ds \u{2192} %ds AT LVL %d", seconds, nextTier.seconds, nextTier.level), share
end

-- The HQ line: returns its Frame (LayoutOrder `layoutOrder` for a UIListLayout parent).
function OxygenProgress.mount(parent: Instance, layoutOrder: number?): Frame
	local frame: Frame = Kit.new("Frame", {
		Name = "OxygenProgress",
		Size = UDim2.fromOffset(SIZE.X, SIZE.Y),
		BackgroundTransparency = 1,
		LayoutOrder = layoutOrder or 0,
	}, parent)
	local label = Kit.text(frame, "", UDim2.new(1, 0, 0, 16), UDim2.fromOffset(0, 0), nil, {
		name = "Label",
		font = Fonts.Heavy,
		textSize = 13,
		color = Colors.Text,
		alignX = Enum.TextXAlignment.Right,
		truncate = true,
	})
	label.TextStrokeTransparency = 0.6
	local track: Frame = Kit.new("Frame", {
		Name = "Track",
		Size = UDim2.new(1, 0, 0, 6),
		Position = UDim2.fromOffset(0, 20),
		BackgroundColor3 = Color3.fromRGB(16, 28, 36),
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
	}, frame)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 3) }, track)
	local fill: Frame = Kit.new("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = AIR,
		BorderSizePixel = 0,
	}, track)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 3) }, fill)
	local function refresh()
		local text, share = describe(levelNumber())
		label.Text = text
		fill.Size = UDim2.fromScale(share, 1)
	end
	refresh()
	local connection = player:GetAttributeChangedSignal("Level"):Connect(refresh)
	frame.Destroying:Connect(function()
		connection:Disconnect()
	end)
	return frame
end

local function showBanner(seconds: number)
	UnlockBanner.push(BANNER_KIND, string.format("OXYGEN UPGRADED\n%d s underwater", seconds))
end

local function flush()
	local seconds = pendingSeconds
	if seconds and player:GetAttribute("FlowState") ~= "InMatch" then
		pendingSeconds = nil
		showBanner(seconds)
	end
end

-- Watches the Level attribute for tier upgrades (call once).
function OxygenProgress.watch()
	if watching then
		return
	end
	watching = true
	local last = levelNumber()
	player:GetAttributeChangedSignal("Level"):Connect(function()
		local level = levelNumber()
		local before = last
		last = level
		-- The first value after the profile loads is not an upgrade.
		if level == nil or before == nil or level <= before then
			return
		end
		local was, now = OxygenTiers.secondsFor(before), OxygenTiers.secondsFor(level)
		if now > was then
			pendingSeconds = now
			flush()
		end
	end)
	player:GetAttributeChangedSignal("FlowState"):Connect(flush)
end

return OxygenProgress
