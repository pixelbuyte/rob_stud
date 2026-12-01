--!strict
-- BLACKLINE HQ -> Career (docs/blackline/HEALTH_PROGRESSION_SPEC.md section 3). A Kit modal that fits
-- a 667x375 landscape phone:
--   * left: a level hexagon badge, "LEVEL N", the orange XP bar and "420 / 1,000 XP"; the level
--     rewards list (unlocked ones bright with an orange marker, the next one outlined) and the XP still
--     needed for the next reward;
--   * right: career tiles: matches, wins, win rate, eliminations, deaths, assists, captures and
--     lifetime medkit healing.
-- Data: the server's player attributes only (DataService mirrors the profile): XP, Level, Unlocks
-- and Career_<Matches|Wins|Eliminations|Deaths|Assists|Captures|MedkitHealed>. Nothing here talks
-- to the server; the screen redraws while open whenever one of those attributes changes.
--   CareerScreen.open() / close() / isOpen()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Progression = require(Shared.Progression)
local Kit = require(script.Parent.Parent.UI.Kit)

type Modal = Kit.Modal

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local CareerScreen = {}

-- Layout (base pixels; Kit.modal's body is MODAL_SIZE - (28, 64)).
local MODAL_SIZE = Vector2.new(600, 320)
local BODY = Vector2.new(MODAL_SIZE.X - 28, MODAL_SIZE.Y - 64)
local LEFT_W = 236
local GAP = 12
local RIGHT_X = LEFT_W + GAP
local RIGHT_W = BODY.X - RIGHT_X
local BADGE_R = 29
local LEVEL_H = 62
local REWARDS_TITLE_Y = LEVEL_H + 6
local REWARD_ROW_H = 24
local REWARDS_Y = REWARDS_TITLE_Y + 18
local TILE_COLS = 2
local TILE_GAP = 8

-- Career tiles: value key (see render), label.
type TileSpec = { key: string, label: string }
local TILES: { TileSpec } = {
	{ key = "matches", label = "MATCHES" },
	{ key = "wins", label = "WINS" },
	{ key = "winRate", label = "WIN RATE" },
	{ key = "eliminations", label = "ELIMINATIONS" },
	{ key = "deaths", label = "DEATHS" },
	{ key = "assists", label = "ASSISTS" },
	{ key = "captures", label = "CAPTURES" },
	{ key = "healed", label = "MEDKIT HEALING" },
}

-- Player attributes that redraw the screen.
local WATCHED: { [string]: boolean } = {
	XP = true,
	Level = true,
	Unlocks = true,
	Career_Matches = true,
	Career_Wins = true,
	Career_Eliminations = true,
	Career_Deaths = true,
	Career_Assists = true,
	Career_Captures = true,
	Career_MedkitHealed = true,
}

type RewardRow = { frame: Frame, marker: Frame, level: TextLabel, name: TextLabel }

type Refs = {
	modal: Modal,
	badgeNumber: TextLabel,
	levelLabel: TextLabel,
	barFill: Frame,
	xpText: TextLabel,
	rewardRows: { RewardRow },
	nextLine: TextLabel,
	tiles: { [string]: TextLabel },
}

local refs: Refs? = nil

----------------------------------------------------------------------------------------------------
-- Helpers

local function attrNumber(name: string): number
	local value = player:GetAttribute(name)
	if typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return math.max(0, math.floor(value))
	end
	return 0
end

local function commas(value: number): string
	local digits = tostring(math.floor(math.max(0, value)))
	local grouped = string.reverse((string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")))
	if string.sub(grouped, 1, 1) == "," then
		grouped = string.sub(grouped, 2)
	end
	return grouped
end

local function unlockedSet(): { [string]: boolean }
	local set: { [string]: boolean } = {}
	local value = player:GetAttribute("Unlocks")
	if typeof(value) == "string" then
		for id in string.gmatch(value, "[^,]+") do
			set[id] = true
		end
	end
	return set
end

-- A pointy-top hexagon of circumradius `radius` centred in `parent` (three rotated rectangles).
local function hexagon(parent: Instance, name: string, radius: number, color: Color3, zIndex: number)
	local holder: Frame = Kit.new("Frame", {
		Name = name,
		Size = UDim2.fromOffset(radius * 2, radius * 2),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		ZIndex = zIndex,
	}, parent)
	for index, angle in { 30, 90, 150 } do
		Kit.new("Frame", {
			Name = "Band" .. index,
			Size = UDim2.fromOffset(radius, radius * math.sqrt(3)),
			Position = UDim2.fromScale(0.5, 0.5),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Rotation = angle,
			BackgroundColor3 = color,
			BorderSizePixel = 0,
			ZIndex = zIndex,
		}, holder)
	end
end

local function sectionTitle(parent: Instance, text: string, position: UDim2, width: number)
	Kit.text(parent, string.format('<font color="#%s">/</font>  %s', COLORS.Orange:ToHex(), text), UDim2.fromOffset(width, 16), position, nil, {
		name = "Title_" .. (string.gsub(text, "[^%w]", "")),
		font = FONTS.Heavy,
		textSize = 12,
		alignX = Enum.TextXAlignment.Left,
		rich = true,
	})
end

----------------------------------------------------------------------------------------------------
-- Render

local function render(r: Refs)
	local xp = attrNumber("XP")
	-- The level comes from the XP total with the shared curve (the Level attribute is the same
	-- number; XP is the finer one).
	local level, into, need = Progression.levelProgress(xp)
	r.badgeNumber.Text = tostring(level)
	r.levelLabel.Text = "LEVEL " .. level
	if need > 0 then
		r.barFill.Size = UDim2.fromScale(math.clamp(into / need, 0, 1), 1)
		r.xpText.Text = string.format("%s / %s XP", commas(into), commas(need))
	else
		r.barFill.Size = UDim2.fromScale(1, 1)
		r.xpText.Text = "MAX LEVEL"
	end

	-- Rewards list: unlocked (bright, orange marker), next (outlined), later (muted).
	local unlocked = unlockedSet()
	local nextReward = Progression.nextReward(level)
	for index, reward in Progression.LevelRewards do
		local row = r.rewardRows[index]
		if row == nil then
			continue
		end
		local have = unlocked[reward.id] == true or reward.level <= level
		local isNext = nextReward ~= nil and nextReward.id == reward.id
		row.marker.Visible = have
		row.level.TextColor3 = if have then COLORS.Orange elseif isNext then COLORS.Text else COLORS.Muted
		row.name.TextColor3 = if have or isNext then COLORS.Text else COLORS.Muted
		Kit.setOutline(row.frame, if isNext then COLORS.Orange else nil)
	end
	if nextReward then
		local toGo = math.max(0, Progression.xpForLevel(nextReward.level) - xp)
		r.nextLine.Text = string.format("%s XP TO LEVEL %d  ·  %s", commas(toGo), nextReward.level, string.upper(nextReward.name))
	else
		r.nextLine.Text = "EVERY LEVEL REWARD UNLOCKED"
	end

	-- Career tiles.
	local matches = attrNumber("Career_Matches")
	local wins = math.min(attrNumber("Career_Wins"), matches)
	local values: { [string]: string } = {
		matches = commas(matches),
		wins = commas(wins),
		winRate = if matches > 0 then string.format("%d%%", math.floor(wins / matches * 100 + 0.5)) else "-",
		eliminations = commas(attrNumber("Career_Eliminations")),
		deaths = commas(attrNumber("Career_Deaths")),
		assists = commas(attrNumber("Career_Assists")),
		captures = commas(attrNumber("Career_Captures")),
		healed = commas(attrNumber("Career_MedkitHealed")) .. " HP",
	}
	for key, label in r.tiles do
		label.Text = values[key] or "-"
	end
end

----------------------------------------------------------------------------------------------------
-- Build

local function build(): Refs
	local modal = Kit.modal("Career", { title = "CAREER", size = MODAL_SIZE })
	local body = modal.body

	-- Left: level block.
	local left: Frame = Kit.new("Frame", {
		Name = "Progress",
		Size = UDim2.fromOffset(LEFT_W, BODY.Y),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, body)
	local badge: Frame = Kit.new("Frame", {
		Name = "LevelBadge",
		Size = UDim2.fromOffset(BADGE_R * 2, BADGE_R * 2),
		Position = UDim2.fromOffset(0, 2),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, left)
	hexagon(badge, "Rim", BADGE_R, COLORS.Border, 1)
	hexagon(badge, "Face", BADGE_R - 3, COLORS.GraphiteRaised, 2)
	local badgeNumber = Kit.text(badge, "1", UDim2.fromScale(1, 1), UDim2.new(), nil, {
		name = "Number",
		font = FONTS.Heavy,
		textSize = 24,
		zIndex = 3,
	})
	local textX = BADGE_R * 2 + 10
	local levelLabel = Kit.text(left, "LEVEL 1", UDim2.fromOffset(LEFT_W - textX, 22), UDim2.fromOffset(textX, 4), nil, {
		name = "Level",
		font = FONTS.Heavy,
		textSize = 20,
		alignX = Enum.TextXAlignment.Left,
	})
	local track: Frame = Kit.new("Frame", {
		Name = "LevelTrack",
		Size = UDim2.fromOffset(LEFT_W - textX, 10),
		Position = UDim2.fromOffset(textX, 30),
		BackgroundColor3 = COLORS.Track,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 1,
	}, left)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 5) }, track)
	local barFill: Frame = Kit.new("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = COLORS.Orange,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, track)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 5) }, barFill)
	local xpText = Kit.text(left, "", UDim2.fromOffset(LEFT_W - textX, 14), UDim2.fromOffset(textX, 44), nil, {
		name = "XPProgress",
		font = FONTS.Bold,
		textSize = 12,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
	})

	-- Left: level rewards.
	sectionTitle(left, "LEVEL REWARDS", UDim2.fromOffset(0, REWARDS_TITLE_Y), LEFT_W)
	local rewardRows: { RewardRow } = {}
	for index, reward in Progression.LevelRewards do
		local frame = Kit.panel(left, UDim2.fromOffset(LEFT_W, REWARD_ROW_H - 3), UDim2.fromOffset(0, REWARDS_Y + (index - 1) * REWARD_ROW_H), nil, {
			name = "Reward_" .. reward.id,
			style = "fill",
			color = COLORS.GraphiteRaised,
			sliceScale = 0.4,
		})
		local marker: Frame = Kit.new("Frame", {
			Name = "Marker",
			Size = UDim2.new(0, 3, 1, -6),
			Position = UDim2.new(0, 3, 0.5, 0),
			AnchorPoint = Vector2.new(0, 0.5),
			BackgroundColor3 = COLORS.Orange,
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 1,
		}, frame)
		local levelText = Kit.text(frame, "LV " .. reward.level, UDim2.new(0, 40, 1, 0), UDim2.fromOffset(10, 0), nil, {
			name = "Level",
			font = FONTS.Heavy,
			textSize = 11,
			color = COLORS.Muted,
			alignX = Enum.TextXAlignment.Left,
		})
		local nameText = Kit.text(frame, reward.name, UDim2.new(1, -56, 1, 0), UDim2.fromOffset(50, 0), nil, {
			name = "Name",
			font = FONTS.Bold,
			textSize = 11,
			color = COLORS.Muted,
			alignX = Enum.TextXAlignment.Left,
			truncate = true,
		})
		table.insert(rewardRows, { frame = frame, marker = marker, level = levelText, name = nameText })
	end
	local listBottom = REWARDS_Y + #Progression.LevelRewards * REWARD_ROW_H
	local nextLine = Kit.text(left, "", UDim2.fromOffset(LEFT_W, math.max(14, BODY.Y - listBottom - 2)), UDim2.fromOffset(0, listBottom + 2), nil, {
		name = "NextReward",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})

	-- Right: career tiles, two columns.
	local rows = math.ceil(#TILES / TILE_COLS)
	local tileW = (RIGHT_W - TILE_GAP * (TILE_COLS - 1)) / TILE_COLS
	local tileH = math.floor((BODY.Y - TILE_GAP * (rows - 1)) / rows)
	local tiles: { [string]: TextLabel } = {}
	for index, spec in TILES do
		local col = (index - 1) % TILE_COLS
		local row = (index - 1) // TILE_COLS
		local tile = Kit.panel(body, UDim2.fromOffset(tileW, tileH), UDim2.fromOffset(RIGHT_X + col * (tileW + TILE_GAP), row * (tileH + TILE_GAP)), nil, {
			name = "Tile_" .. spec.key,
			style = "fill",
			color = COLORS.Graphite,
			transparency = 0.1,
			sliceScale = 0.6,
		})
		Kit.text(tile, spec.label, UDim2.new(1, -20, 0, 12), UDim2.fromOffset(10, 6), nil, {
			name = "Label",
			font = FONTS.Heavy,
			textSize = 10,
			color = COLORS.Muted,
			alignX = Enum.TextXAlignment.Left,
			truncate = true,
		})
		tiles[spec.key] = Kit.text(tile, "-", UDim2.new(1, -20, 1, -20), UDim2.fromOffset(10, 18), nil, {
			name = "Value",
			font = FONTS.Heavy,
			textSize = 22,
			alignX = Enum.TextXAlignment.Left,
			truncate = true,
		})
	end

	local created: Refs = {
		modal = modal,
		badgeNumber = badgeNumber,
		levelLabel = levelLabel,
		barFill = barFill,
		xpText = xpText,
		rewardRows = rewardRows,
		nextLine = nextLine,
		tiles = tiles,
	}
	modal.Opened:Connect(function()
		render(created)
	end)
	player.AttributeChanged:Connect(function(name: string)
		if WATCHED[name] and modal:isOpen() then
			render(created)
		end
	end)
	return created
end

local function ensureBuilt(): Refs
	local existing = refs
	if existing then
		return existing
	end
	local created = build()
	refs = created
	return created
end

----------------------------------------------------------------------------------------------------
-- Public

function CareerScreen.open()
	local r = ensureBuilt()
	render(r)
	r.modal:open()
end

function CareerScreen.close()
	local r = refs
	if r then
		r.modal:close()
	end
end

function CareerScreen.isOpen(): boolean
	local r = refs
	return r ~= nil and r.modal:isOpen()
end

return CareerScreen
