--!strict
-- Unlock banner (Part 2 step 5): the bigger card for progress moments outside a match: a profile
-- level up, a season tier, a weapon mastery reward, an achievement. FlowController sends the server's
-- Mastery / Achievement / Season notices here instead of a toast when the player is not in a match
-- (in a match they stay small toasts), and pushes "LevelUp" when the Level attribute goes up.
-- Banners queue and show one at a time at the top centre: slide in, hold, fade.
--   UnlockBanner.push(kind, text)  -- text: first line = headline, the rest = detail lines

local TweenService = game:GetService("TweenService")

local Kit = require(script.Parent.Kit)

local UnlockBanner = {}

local COLORS = Kit.Colors
local FONTS = Kit.Fonts
local GOLD = Color3.fromRGB(255, 196, 40)

local SIZE = Vector2.new(440, 128)
local HOLD_SECONDS = 3.4
local SLIDE_SECONDS = 0.28
local MAX_QUEUE = 6
local MAX_DETAILS = 3
local DISPLAY_ORDER = 55 -- over toasts (50), under nothing that matters more

local KICKERS: { [string]: string } = {
	LevelUp = "LEVEL UP",
	Season = "SEASON PASS",
	Mastery = "WEAPON MASTERY",
	Achievement = "ACHIEVEMENT UNLOCKED",
}
local ACCENTS: { [string]: Color3 } = {
	LevelUp = COLORS.Orange,
	Season = GOLD,
	Mastery = COLORS.Cyan,
	Achievement = COLORS.Good,
}

type Entry = { kind: string, headline: string, details: { string } }

local queue: { Entry } = {}
local showing = false
local gui: ScreenGui? = nil
local holder: Frame? = nil

local function ensureHolder(): Frame
	local existing = holder
	if existing and existing.Parent and gui and gui.Parent then
		return existing
	end
	local screen = Kit.screen("BlacklineUnlock", DISPLAY_ORDER)
	local frame = Instance.new("Frame")
	frame.Name = "Holder"
	frame.Size = UDim2.fromOffset(SIZE.X, SIZE.Y)
	frame.Position = UDim2.new(0.5, 0, 0, 8)
	frame.AnchorPoint = Vector2.new(0.5, 0)
	frame.BackgroundTransparency = 1
	frame.Parent = screen
	Kit.scale(frame)
	gui, holder = screen, frame
	return frame
end

-- Splits a notice into a headline and detail lines (blank lines dropped).
local function parse(kind: string, text: string): Entry
	local lines: { string } = {}
	for line in string.gmatch(text, "[^\n]+") do
		local trimmed = string.match(line, "^%s*(.-)%s*$") or ""
		if trimmed ~= "" then
			table.insert(lines, trimmed)
		end
	end
	if kind == "Achievement" and lines[1] then
		lines[1] = string.gsub(lines[1], "^Achievement unlocked:%s*", "")
	end
	local headline = table.remove(lines, 1) or ""
	if #lines > MAX_DETAILS then
		local extra = #lines - (MAX_DETAILS - 1)
		local kept = { table.unpack(lines, 1, MAX_DETAILS - 1) }
		table.insert(kept, string.format("+%d more", extra))
		lines = kept
	end
	return { kind = kind, headline = headline, details = lines }
end

local function build(entry: Entry): CanvasGroup
	local accent = ACCENTS[entry.kind] or COLORS.Orange
	local group = Instance.new("CanvasGroup")
	group.Name = "Banner_" .. entry.kind
	group.Size = UDim2.fromScale(1, 1)
	group.Position = UDim2.fromOffset(0, -24)
	group.BackgroundTransparency = 1
	group.GroupTransparency = 1
	Kit.panel(group, UDim2.fromScale(1, 1), UDim2.fromScale(0, 0), nil, { name = "Card", outline = accent })
	local stripe = Instance.new("Frame")
	stripe.Name = "Stripe"
	stripe.Size = UDim2.new(0, 6, 1, -20)
	stripe.Position = UDim2.fromOffset(12, 10)
	stripe.BackgroundColor3 = accent
	stripe.BorderSizePixel = 0
	stripe.Parent = group
	Kit.text(group, KICKERS[entry.kind] or string.upper(entry.kind), UDim2.new(1, -44, 0, 16), UDim2.fromOffset(28, 10), nil, {
		name = "Kicker",
		font = FONTS.Heavy,
		textSize = 13,
		color = accent,
		alignX = Enum.TextXAlignment.Left,
	})
	Kit.text(group, string.upper(entry.headline), UDim2.new(1, -44, 0, 30), UDim2.fromOffset(28, 28), nil, {
		name = "Headline",
		font = FONTS.Heavy,
		textSize = 24,
		maxTextSize = 24,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	for i, line in entry.details do
		Kit.text(group, line, UDim2.new(1, -44, 0, 18), UDim2.fromOffset(28, 60 + (i - 1) * 20), nil, {
			name = "Detail" .. i,
			font = FONTS.Bold,
			textSize = 14,
			color = if string.find(line, "unlocked") or string.find(line, "skin") or string.find(line, "Tracer") then GOLD else COLORS.Text,
			alignX = Enum.TextXAlignment.Left,
			truncate = true,
		})
	end
	return group
end

local function showNext()
	if showing then
		return
	end
	local entry = table.remove(queue, 1)
	if entry == nil then
		return
	end
	showing = true
	local parent = ensureHolder()
	local group = build(entry)
	group.Parent = parent
	local slide = TweenInfo.new(SLIDE_SECONDS, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	TweenService:Create(group, slide, { GroupTransparency = 0, Position = UDim2.fromOffset(0, 0) }):Play()
	task.delay(SLIDE_SECONDS + HOLD_SECONDS, function()
		local fade = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		local tween = TweenService:Create(group, fade, { GroupTransparency = 1, Position = UDim2.fromOffset(0, -16) })
		tween.Completed:Connect(function()
			group:Destroy()
			showing = false
			showNext()
		end)
		tween:Play()
	end)
end

--- Queues a banner. kind: "LevelUp" | "Season" | "Mastery" | "Achievement" (others get their own name
--- as the kicker). Returns false when the text is empty.
function UnlockBanner.push(kind: string, text: string): boolean
	if typeof(kind) ~= "string" or typeof(text) ~= "string" or text == "" then
		return false
	end
	local entry = parse(kind, text)
	if entry.headline == "" then
		return false
	end
	-- Same headline already waiting: merge instead of repeating it.
	for _, waiting in queue do
		if waiting.kind == entry.kind and waiting.headline == entry.headline then
			return true
		end
	end
	if #queue >= MAX_QUEUE then
		table.remove(queue, 1)
	end
	table.insert(queue, entry)
	showNext()
	return true
end

--- Kinds that get a banner instead of a toast outside a match.
function UnlockBanner.handles(kind: string): boolean
	return KICKERS[kind] ~= nil
end

--- Pending banners (for tests).
function UnlockBanner.pending(): number
	return #queue + (if showing then 1 else 0)
end

return UnlockBanner
