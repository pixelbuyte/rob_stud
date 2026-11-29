--!strict
-- BLACKLINE in-match scoreboard (docs/blackline/FLOW_SPEC.md, "Scoreboard").
-- While the local player is InMatch: hold Tab on desktop, or tap the small list button beside the
-- score bar on phones. Per team it lists every player and bot with kills, deaths, captures and
-- objective time (StatsSystem's M_Kills, M_Deaths, M_Captures, M_ObjectiveSeconds attributes on
-- the Player or the bot model). Your team is listed first, your row is highlighted and your
-- teammates' names are cyan. The Roblox player list is turned off during a match so Tab shows
-- only this board.
-- FlowController may also drive it: ScoreboardController.show(), .hide(), .isOpen().

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Kit = require(script.Parent.Parent.UI.Kit)

type Button = Kit.Button
type MapInfo = { DisplayName: string, Description: string, Objective: string, Thumbnail: string }

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local ScoreboardController = {}

-- Base layout (pixels before Kit scaling; the canvas fits a 667x375 phone).
local CANVAS = Vector2.new(600, 300)
local EDGE = 14
local HEADER_H = 46
local ROW_H = 22
local STAT_W = 64
local STAT_COLS = { "KILLS", "DEATHS", "CAPS", "OBJ" }
local DISPLAY_ORDER = 12 -- over the HUD (5) and controls (6), under the flow screens (18+)
local REFRESH_HZ = 4
local BOT_FOLDER = "CrosswireBots"
-- The touch button sits just right of HudController's touch score bar (350 px wide, top at
-- y = 50 in an IgnoreGuiInset ScreenGui, 66 px tall, unscaled).
local SCOREBAR_HALF_WIDTH = 175
local SCOREBAR_TOP = 50
local SCOREBAR_HEIGHT = 66
local TOUCH_BUTTON = 44

type Entry = {
	name: string,
	team: string,
	kills: number,
	deaths: number,
	captures: number,
	objective: number,
	isBot: boolean,
	isMe: boolean,
}

type RowRefs = {
	frame: Frame,
	marker: Frame,
	name: TextLabel,
	stats: { TextLabel },
}

type TeamRefs = {
	frame: Frame,
	label: TextLabel,
	score: TextLabel,
	rule: Frame,
}

type Refs = {
	gui: ScreenGui,
	canvas: Frame,
	title: TextLabel,
	subtitle: TextLabel,
	hint: TextLabel,
	list: ScrollingFrame,
	empty: TextLabel,
	buttonGui: ScreenGui,
	button: Button,
}

local refs: Refs? = nil
local rows: { RowRefs } = {}
local teamRows: { TeamRefs } = {}
local open = false
local tabHeld = false
local playerListHidden = false
local refreshAccum = 0

-- Data ------------------------------------------------------------------------------------------

local function stat(instance: Instance, name: string): number
	local value = instance:GetAttribute(name)
	if typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return math.max(0, value)
	end
	return 0
end

local function entryFor(instance: Instance, name: string, team: string, isBot: boolean, isMe: boolean): Entry
	return {
		name = name,
		team = team,
		kills = stat(instance, "M_Kills"),
		deaths = stat(instance, "M_Deaths"),
		captures = stat(instance, "M_Captures"),
		objective = stat(instance, "M_ObjectiveSeconds"),
		isBot = isBot,
		isMe = isMe,
	}
end

local function myTeam(): string?
	return TeamUtil.teamOf(player)
end

-- Every combatant on a team: players with a Teal / Amber Team, and the bots in Workspace.
local function collect(): { [string]: { Entry } }
	local byTeam: { [string]: { Entry } } = { Teal = {}, Amber = {} }
	for _, other in Players:GetPlayers() do
		local team = TeamUtil.teamOf(other)
		if team then
			table.insert(byTeam[team], entryFor(other, other.DisplayName, team, false, other == player))
		end
	end
	local bots = workspace:FindFirstChild(BOT_FOLDER)
	if bots then
		for _, model in bots:GetChildren() do
			local team = model:GetAttribute("CrosswireTeam")
			if model:IsA("Model") and (team == "Teal" or team == "Amber") then
				local name = string.gsub(model.Name, "^Bot ", "")
				table.insert(byTeam[team], entryFor(model, name, team, true, false))
			end
		end
	end
	for _, list in byTeam do
		table.sort(list, function(a: Entry, b: Entry): boolean
			if a.kills ~= b.kills then
				return a.kills > b.kills
			elseif a.captures ~= b.captures then
				return a.captures > b.captures
			elseif a.deaths ~= b.deaths then
				return a.deaths < b.deaths
			end
			return a.name < b.name
		end)
	end
	return byTeam
end

local function teamScore(team: string): number
	local value: any
	if team == "Teal" then
		value = State.get("ScoreTeal")
	else
		value = State.get("ScoreAmber")
	end
	return if typeof(value) == "number" then value else 0
end

-- The board is available in a match: FlowState InMatch, or (before the session flow exists, no
-- FlowState at all) while the match phases run.
local function available(): boolean
	local flow = player:GetAttribute("FlowState")
	if flow ~= nil then
		return flow == "InMatch"
	end
	local phase = State.get("Phase")
	return phase == "PreMatch" or phase == "Active" or phase == "SuddenDeath"
end

-- View ------------------------------------------------------------------------------------------

local function statX(index: number): number
	return CANVAS.X - EDGE * 2 - 10 - (#STAT_COLS - index + 1) * STAT_W
end

local function cell(parent: Instance, text: string, x: number, width: number, alignX: Enum.TextXAlignment, color: Color3, font: Enum.Font, size: number, name: string): TextLabel
	return Kit.text(parent, text, UDim2.new(0, width, 1, 0), UDim2.new(0, x, 0, 0), nil, {
		name = name,
		font = font,
		textSize = size,
		color = color,
		alignX = alignX,
		truncate = true,
	})
end

local function teamRow(r: Refs, index: number): TeamRefs
	local existing = teamRows[index]
	if existing then
		return existing
	end
	local frame: Frame = Kit.new("Frame", {
		Name = "Team" .. index,
		Size = UDim2.new(1, 0, 0, ROW_H + 4),
		BackgroundTransparency = 1,
	}, r.list)
	local created: TeamRefs = {
		frame = frame,
		label = cell(frame, "", 10, 200, Enum.TextXAlignment.Left, COLORS.Text, FONTS.Heavy, 15, "Team"),
		score = cell(frame, "", statX(1) - 90, 80, Enum.TextXAlignment.Right, COLORS.Text, FONTS.Heavy, 15, "Score"),
		rule = Kit.new("Frame", {
			Name = "Rule",
			Size = UDim2.new(1, -10, 0, 1),
			Position = UDim2.new(0, 6, 1, -1),
			BackgroundTransparency = 0.5,
			BorderSizePixel = 0,
		}, frame),
	}
	for i, label in STAT_COLS do
		cell(frame, label, statX(i), STAT_W, Enum.TextXAlignment.Right, COLORS.Muted, FONTS.Heavy, 10, label)
	end
	teamRows[index] = created
	return created
end

local function playerRow(r: Refs, index: number): RowRefs
	local existing = rows[index]
	if existing then
		return existing
	end
	local frame: Frame = Kit.new("Frame", {
		Name = "Row" .. index,
		Size = UDim2.new(1, 0, 0, ROW_H),
		BackgroundColor3 = COLORS.GraphiteRaised,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, r.list)
	local marker: Frame = Kit.new("Frame", {
		Name = "Marker",
		Size = UDim2.new(0, 3, 1, 0),
		BackgroundColor3 = COLORS.Orange,
		BorderSizePixel = 0,
		Visible = false,
	}, frame)
	local stats: { TextLabel } = {}
	for i, label in STAT_COLS do
		stats[i] = cell(frame, "", statX(i), STAT_W, Enum.TextXAlignment.Right, COLORS.Muted, FONTS.Bold, 14, label)
	end
	local created: RowRefs = {
		frame = frame,
		marker = marker,
		name = cell(frame, "", 12, statX(1) - 18, Enum.TextXAlignment.Left, COLORS.Text, FONTS.Bold, 14, "Name"),
		stats = stats,
	}
	rows[index] = created
	return created
end

local function paintRow(row: RowRefs, entry: Entry, teammate: boolean, order: number)
	row.frame.Visible = true
	row.frame.LayoutOrder = order
	row.frame.BackgroundTransparency = if entry.isMe then 0 else 1
	row.marker.Visible = entry.isMe
	row.name.Text = entry.name .. (if entry.isBot then "  BOT" else "")
	row.name.Font = if entry.isMe then FONTS.Heavy else FONTS.Bold
	row.name.TextColor3 = if entry.isMe then COLORS.Text elseif teammate then COLORS.Cyan else COLORS.Text
	local values = {
		tostring(math.floor(entry.kills)),
		tostring(math.floor(entry.deaths)),
		tostring(math.floor(entry.captures)),
		Kit.formatClock(entry.objective),
	}
	for i, label in row.stats do
		label.Text = values[i] or ""
		label.TextColor3 = if entry.isMe then COLORS.Text else COLORS.Muted
	end
end

local function refresh()
	local r = refs
	if r == nil or not open then
		return
	end
	local mine = myTeam()
	local order = 0
	local used = 0
	local usedTeams = 0
	local byTeam = collect()
	local teams = if mine == "Amber" then { "Amber", "Teal" } else { "Teal", "Amber" }
	for _, team in teams do
		local list = byTeam[team]
		if #list > 0 then
			usedTeams += 1
			local header = teamRow(r, usedTeams)
			local color = TeamUtil.color(team)
			order += 1
			header.frame.Visible = true
			header.frame.LayoutOrder = order
			header.label.Text = TeamUtil.symbol(team) .. "  " .. string.upper(team) .. (if team == mine then "  //  YOUR TEAM" else "")
			header.label.TextColor3 = color
			header.score.Text = tostring(math.floor(teamScore(team)))
			header.score.TextColor3 = color
			header.rule.BackgroundColor3 = color
			for _, entry in list do
				used += 1
				order += 1
				paintRow(playerRow(r, used), entry, mine ~= nil and team == mine, order)
			end
		end
	end
	for i = used + 1, #rows do
		rows[i].frame.Visible = false
	end
	for i = usedTeams + 1, #teamRows do
		teamRows[i].frame.Visible = false
	end
	r.empty.Visible = used == 0

	local arena = State.get("ArenaId")
	local info: MapInfo? = if typeof(arena) == "string" and arena ~= "" then Config.Maps[arena] else nil
	local arenaName = State.get("ArenaName")
	local mapName = if info and info.DisplayName ~= "" then info.DisplayName elseif typeof(arenaName) == "string" then string.upper(arenaName) else ""
	local mode = State.get("Mode")
	local modeText = if mode == "Core" then "CORE CAPTURE" elseif mode == "TDM" then "TEAM DEATHMATCH" else ""
	r.subtitle.Text = if mapName ~= "" and modeText ~= "" then mapName .. "  //  " .. modeText else mapName .. modeText
	r.hint.Text = if Kit.isTouch() then "" else "HOLD TAB"
end

local function setPlayerListHidden(hidden: boolean)
	if hidden == playerListHidden then
		return
	end
	-- Only remember the change once it took, so a call made before the core GUI is ready retries.
	local ok = pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, not hidden)
	end)
	if ok then
		playerListHidden = hidden
	end
end

local function setOpen(value: boolean)
	local r = refs
	if r == nil or value == open then
		return
	end
	open = value
	r.gui.Enabled = value
	r.button:setSelected(value)
	if value then
		r.list.CanvasPosition = Vector2.zero
		refreshAccum = 0
		refresh()
	end
end

-- Button visibility, availability and the core player list follow the flow state.
local function syncAvailability()
	local r = refs
	if r == nil then
		return
	end
	local can = available()
	setPlayerListHidden(can)
	r.buttonGui.Enabled = can and Kit.isTouch()
	if not can then
		tabHeld = false
		setOpen(false)
	end
end

-- Build -----------------------------------------------------------------------------------------

local function listGlyph(parent: Instance)
	local glyph: Frame = Kit.new("Frame", {
		Name = "Glyph",
		Size = UDim2.fromScale(0.42, 0.36),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		ZIndex = 2,
	}, parent)
	for i = 0, 2 do
		Kit.new("Frame", {
			Name = "Bar" .. i,
			Size = UDim2.fromScale(1, 0.2),
			Position = UDim2.fromScale(0, i * 0.4),
			BackgroundColor3 = COLORS.Text,
			BorderSizePixel = 0,
			ZIndex = 2,
		}, glyph)
	end
end

local function build(): Refs
	local gui = Kit.screen("BlacklineScoreboard", DISPLAY_ORDER)
	gui.Enabled = false
	local canvas = Kit.canvas(gui, CANVAS, { name = "Canvas" })
	local window = Kit.panel(canvas, UDim2.fromScale(1, 1), UDim2.new(), nil, { name = "Window", transparency = 0.06 })
	Kit.slash(window, { size = UDim2.fromOffset(22, 22), position = UDim2.fromOffset(EDGE, 23), anchor = Vector2.new(0, 0.5) })
	local title = Kit.text(window, "SCOREBOARD", UDim2.fromOffset(180, 22), UDim2.fromOffset(EDGE + 28, 23), Vector2.new(0, 0.5), {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 20,
		alignX = Enum.TextXAlignment.Left,
	})
	local subtitle = Kit.text(window, "", UDim2.new(1, -(EDGE * 2 + 230), 0, 14), UDim2.new(1, -EDGE - 70, 0, 23), Vector2.new(1, 0.5), {
		name = "Map",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Right,
		truncate = true,
	})
	local hint = Kit.text(window, "", UDim2.fromOffset(64, 14), UDim2.new(1, -EDGE, 0, 23), Vector2.new(1, 0.5), {
		name = "Hint",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Right,
	})
	local list: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Teams",
		Size = UDim2.new(1, -EDGE * 2, 1, -(HEADER_H + 10)),
		Position = UDim2.fromOffset(EDGE, HEADER_H),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = COLORS.Border,
		ScrollBarImageTransparency = 0.4,
		ZIndex = 1,
	}, window)
	Kit.list(list, Enum.FillDirection.Vertical, 2)
	local empty = Kit.text(window, "NO PLAYERS ON A TEAM YET", UDim2.new(1, -EDGE * 2, 0, 20), UDim2.fromScale(0.5, 0.55), Vector2.new(0.5, 0.5), {
		name = "Empty",
		font = FONTS.Heavy,
		textSize = 14,
		color = COLORS.Muted,
	})

	-- Touch toggle beside the score bar. Its own ScreenGui shares the HUD's coordinates. It draws
	-- above the board (which can reach this corner on a phone) so it can always close it again.
	local buttonGui = Kit.screen("BlacklineScoreboardButton", DISPLAY_ORDER + 1)
	buttonGui.Enabled = false
	buttonGui.IgnoreGuiInset = true
	buttonGui.ScreenInsets = Enum.ScreenInsets.None
	local button = Kit.button(buttonGui, "", {
		name = "ScoreboardToggle",
		size = UDim2.fromOffset(TOUCH_BUTTON, TOUCH_BUTTON),
		position = UDim2.new(0.5, SCOREBAR_HALF_WIDTH + 8, 0, SCOREBAR_TOP + (SCOREBAR_HEIGHT - TOUCH_BUTTON) / 2),
	})
	listGlyph(button.root)

	return {
		gui = gui,
		canvas = canvas,
		title = title,
		subtitle = subtitle,
		hint = hint,
		list = list,
		empty = empty,
		buttonGui = buttonGui,
		button = button,
	}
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

-- Public ----------------------------------------------------------------------------------------

function ScoreboardController.show()
	ensureBuilt()
	setOpen(true)
end

function ScoreboardController.hide()
	tabHeld = false
	setOpen(false)
end

function ScoreboardController.isOpen(): boolean
	return open
end

function ScoreboardController.init()
	-- Nothing to wire before start(); the board is built on first use and never yields.
end

function ScoreboardController.start()
	local r = ensureBuilt()
	r.button.Activated:Connect(function()
		if available() then
			setOpen(not open)
		end
	end)

	UserInputService.InputBegan:Connect(function(input: InputObject)
		if input.KeyCode ~= Enum.KeyCode.Tab or UserInputService:GetFocusedTextBox() ~= nil then
			return
		end
		if available() then
			tabHeld = true
			setOpen(true)
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.Tab and tabHeld then
			tabHeld = false
			setOpen(false)
		end
	end)

	player:GetAttributeChangedSignal("FlowState"):Connect(syncAvailability)
	player:GetPropertyChangedSignal("Team"):Connect(refresh)
	State.changed("Phase", function()
		syncAvailability()
	end)
	Kit.ScaleChanged:Connect(syncAvailability) -- touch <-> mouse changes the scale and the button
	UserInputService.LastInputTypeChanged:Connect(syncAvailability)

	RunService.Heartbeat:Connect(function(dt: number)
		if not open then
			return
		end
		refreshAccum += dt
		if refreshAccum >= 1 / REFRESH_HZ then
			refreshAccum = 0
			refresh()
		end
	end)
	syncAvailability()
end

return ScoreboardController
