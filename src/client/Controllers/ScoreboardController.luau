--!strict
-- BLACKLINE live scoreboard, hold to peek (docs/blackline/EQUIPMENT_SPEC.md section 4, target
-- docs/blackline/reference/ui_hold_scoreboard.png).
-- While the local player is InMatch, holding Tab (desktop), the View button (gamepad) or the podium
-- button (HudController, top right) shows the pop-up; releasing hides it at once. There is no
-- toggle and no paging. The pop-up is display only: nothing in it is Active, so it never sinks a
-- fire or move touch and never frees or captures the mouse.
-- Layout: map / mode title, the score bar (BLUE left, RED right, the clock between), then two team
-- tables side by side (Teal = BLUE on the left, Amber = RED on the right) with K / D / A / CAP per
-- player from StatsSystem's M_Kills, M_Deaths, M_Assists, M_Captures attributes (on the Player or
-- the bot model). Your row carries an orange marker, an outline and "(YOU)". Team names and
-- colours come from Config.Teams[...].DisplayName / Color.
-- The Roblox player list is turned off during a match so Tab shows only this board.
-- API: ScoreboardController.setPeek(source, held), .peek(held) (the touch podium), .show(), .hide(),
-- .isOpen().

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local BotNames = require(Shared.BotNames)
local Kit = require(script.Parent.Parent.UI.Kit)
local HudController = require(script.Parent.HudController)

type MapInfo = { DisplayName: string, Description: string, Objective: string, Thumbnail: string }

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local ScoreboardController = {}

-- Base layout (pixels before Kit scaling; the canvas fits a 667x375 phone under the score plate).
local PAD = 10
local TITLE_H = 22
local SCORE_H = 30
local HEAD_H = 20
local ROW_H = 22
local NAME_TEXT_SIZE = 13 -- player name in a row (the bot marker is scaled from it)
local MIN_ROWS = 4
local MAX_ROWS = 6
local GAP = 8
local CANVAS_W = 560
local CLOCK_W = 92
local TABLE_W = (CANVAS_W - PAD * 2 - GAP) / 2
local STAT_COLS = { "K", "D", "A", "CAP" }
local STAT_W = { 30, 30, 30, 40 }
local TOP_SECTION = PAD + TITLE_H + 6 + SCORE_H + GAP
local CANVAS_H = TOP_SECTION + HEAD_H + MAX_ROWS * ROW_H + PAD
local DISPLAY_ORDER = 12 -- over the HUD (5) and controls (6), under the flow screens (18+)
local REFRESH_HZ = 10
local BOT_FOLDER = "CrosswireBots"
local TEAMS = { "Teal", "Amber" } -- left table, right table (BLUE left, RED right)

type Entry = {
	name: string,
	kills: number,
	deaths: number,
	assists: number,
	captures: number,
	isBot: boolean,
	isMe: boolean,
}

type RowRefs = {
	frame: Frame,
	marker: Frame,
	stroke: UIStroke,
	name: TextLabel,
	stats: { TextLabel },
}

type TableRefs = {
	frame: Frame,
	rows: { RowRefs },
}

type Refs = {
	gui: ScreenGui,
	area: Frame,
	window: Frame,
	title: TextLabel,
	clock: TextLabel,
	scoreNames: { TextLabel },
	scoreValues: { TextLabel },
	tables: { TableRefs },
}

local refs: Refs? = nil
local holds: { [string]: boolean } = {}
local open = false
local playerListHidden = false
local refreshAccum = 0

-- Data ------------------------------------------------------------------------------------------

local function stat(instance: Instance, name: string): number
	local value = instance:GetAttribute(name)
	if typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return math.max(0, math.floor(value))
	end
	return 0
end

local function entryFor(instance: Instance, name: string, isBot: boolean, isMe: boolean): Entry
	return {
		name = name,
		kills = stat(instance, "M_Kills"),
		deaths = stat(instance, "M_Deaths"),
		assists = stat(instance, "M_Assists"),
		captures = stat(instance, "M_Captures"),
		isBot = isBot,
		isMe = isMe,
	}
end

-- Every combatant on a team: players with a Teal / Amber Team, and the bots in Workspace.
local function collect(): { [string]: { Entry } }
	local byTeam: { [string]: { Entry } } = { Teal = {}, Amber = {} }
	for _, other in Players:GetPlayers() do
		local team = TeamUtil.teamOf(other)
		if team then
			table.insert(byTeam[team], entryFor(other, other.DisplayName, false, other == player))
		end
	end
	local bots = workspace:FindFirstChild(BOT_FOLDER)
	if bots then
		for _, model in bots:GetChildren() do
			local team = model:GetAttribute("CrosswireTeam")
			if model:IsA("Model") and (team == "Teal" or team == "Amber") then
				local name = BotNames.fromModelName(model.Name) or model.Name
				table.insert(byTeam[team], entryFor(model, name, true, false))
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
	local value: any = if team == "Teal" then State.get("ScoreTeal") else State.get("ScoreAmber")
	return if typeof(value) == "number" and value == value then math.max(0, math.floor(value)) else 0
end

-- The board is available in a match: FlowState InMatch, or (an old-style test with no FlowState
-- at all) while the match phases run.
local function available(): boolean
	local flow = player:GetAttribute("FlowState")
	if flow ~= nil then
		return flow == "InMatch"
	end
	local phase = State.get("Phase")
	return phase == "PreMatch" or phase == "Active" or phase == "SuddenDeath"
end

-- View ------------------------------------------------------------------------------------------

-- Right edge x of stat column `index` inside a table (columns are right-aligned, CAP last).
local function statRight(index: number): number
	local right = TABLE_W - 8
	for i = #STAT_COLS, index + 1, -1 do
		right -= STAT_W[i]
	end
	return right
end

local function statsWidth(): number
	local total = 0
	for _, w in STAT_W do
		total += w
	end
	return total
end

local function cell(parent: Instance, text: string, x: number, width: number, alignX: Enum.TextXAlignment, color: Color3, font: Enum.Font, size: number, name: string): TextLabel
	return Kit.text(parent, text, UDim2.new(0, width, 1, 0), UDim2.new(0, x, 0, 0), nil, {
		name = name,
		font = font,
		textSize = size,
		color = color,
		alignX = alignX,
		truncate = true,
		zIndex = 3,
	})
end

local function buildTable(window: Frame, index: number, team: string): TableRefs
	local color = TeamUtil.color(team)
	local frame: Frame = Kit.new("Frame", {
		Name = "Table" .. team,
		Size = UDim2.fromOffset(TABLE_W, HEAD_H + MAX_ROWS * ROW_H),
		Position = UDim2.fromOffset(PAD + (index - 1) * (TABLE_W + GAP), TOP_SECTION),
		BackgroundColor3 = COLORS.GraphiteRaised,
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 2,
	}, window)
	Kit.new("Frame", {
		Name = "TeamStrip",
		Size = UDim2.new(0, 3, 1, 0),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, frame)
	local header: Frame = Kit.new("Frame", {
		Name = "Header",
		Size = UDim2.new(1, 0, 0, HEAD_H),
		BackgroundColor3 = COLORS.Graphite,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, frame)
	cell(header, "PLAYER", 12, TABLE_W - statsWidth() - 20, Enum.TextXAlignment.Left, COLORS.Muted, FONTS.Heavy, 11, "Player")
	for i, label in STAT_COLS do
		cell(header, label, statRight(i) - STAT_W[i], STAT_W[i], Enum.TextXAlignment.Right, COLORS.Muted, FONTS.Heavy, 11, label)
	end
	local rows: { RowRefs } = {}
	for r = 1, MAX_ROWS do
		local row: Frame = Kit.new("Frame", {
			Name = "Row" .. r,
			Size = UDim2.new(1, -6, 0, ROW_H - 2),
			Position = UDim2.fromOffset(4, HEAD_H + (r - 1) * ROW_H + 1),
			BackgroundColor3 = COLORS.OrangeDim,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 2,
		}, frame)
		local stroke: UIStroke = Kit.new("UIStroke", {
			Color = COLORS.Orange,
			Thickness = 1.5,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Enabled = false,
		}, row)
		local marker: Frame = Kit.new("Frame", {
			Name = "Marker",
			Size = UDim2.new(0, 3, 1, 0),
			BackgroundColor3 = COLORS.Orange,
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 3,
		}, row)
		local stats: { TextLabel } = {}
		for i, label in STAT_COLS do
			stats[i] = cell(row, "", statRight(i) - STAT_W[i] - 4, STAT_W[i], Enum.TextXAlignment.Right, COLORS.Text, FONTS.Bold, 13, label)
		end
		local nameLabel = cell(row, "", 8, TABLE_W - statsWidth() - 22, Enum.TextXAlignment.Left, COLORS.Text, FONTS.Bold, NAME_TEXT_SIZE, "Name")
		nameLabel.RichText = true -- the bot marker (paintRow)
		rows[r] = {
			frame = row,
			marker = marker,
			stroke = stroke,
			name = nameLabel,
			stats = stats,
		}
	end
	return { frame = frame, rows = rows }
end

local function scoreBlock(window: Frame, team: string, index: number): (TextLabel, TextLabel)
	local info = Config.Teams[team]
	local width = (CANVAS_W - PAD * 2 - CLOCK_W - 8) / 2
	local x = if index == 1 then PAD else CANVAS_W - PAD - width
	local block: Frame = Kit.new("Frame", {
		Name = "Score" .. team,
		Size = UDim2.fromOffset(width, SCORE_H),
		Position = UDim2.fromOffset(x, PAD + TITLE_H + 6),
		BackgroundColor3 = COLORS.White, -- the gradient carries the team colours
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, window)
	Kit.new("UIGradient", {
		Color = ColorSequence.new(if index == 1 then info.Color else info.Dim, if index == 1 then info.Dim else info.Color),
	}, block)
	-- BLUE reads "BLUE ... 32" (score towards the clock); RED reads "RED ... 27".
	local name = Kit.text(block, info.DisplayName, UDim2.new(0.6, 0, 1, 0), UDim2.fromOffset(12, 0), nil, {
		name = "Team",
		font = FONTS.Heavy,
		textSize = 16,
		alignX = Enum.TextXAlignment.Left,
		zIndex = 3,
	})
	local value = Kit.text(block, "0", UDim2.new(0.35, 0, 1, 0), UDim2.new(1, -12, 0, 0), Vector2.new(1, 0), {
		name = "Score",
		font = FONTS.Heavy,
		textSize = 22,
		alignX = Enum.TextXAlignment.Right,
		zIndex = 3,
	})
	return name, value
end

local function build(): Refs
	local gui = Kit.screen("BlacklineScoreboard", DISPLAY_ORDER)
	gui.Enabled = false
	-- Full-screen coordinates, so the area can start right under the HUD's score plate.
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	local area: Frame = Kit.new("Frame", {
		Name = "Area",
		Size = UDim2.new(1, 0, 1, -80),
		Position = UDim2.fromOffset(0, 72),
		BackgroundTransparency = 1,
	}, gui)
	local canvas = Kit.canvas(area, Vector2.new(CANVAS_W, CANVAS_H), {
		name = "Canvas",
		position = UDim2.fromScale(0.5, 0),
		anchor = Vector2.new(0.5, 0),
	})
	local window = Kit.panel(canvas, UDim2.new(1, 0, 0, CANVAS_H), UDim2.new(), nil, { name = "Window", transparency = 0.08 })
	local title = Kit.text(window, "", UDim2.new(1, -PAD * 2, 0, TITLE_H), UDim2.fromOffset(PAD, PAD), nil, {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 17,
		truncate = true,
		zIndex = 3,
	})
	local scoreNames: { TextLabel } = {}
	local scoreValues: { TextLabel } = {}
	for index, team in TEAMS do
		scoreNames[index], scoreValues[index] = scoreBlock(window, team, index)
	end
	local clockBox: Frame = Kit.new("Frame", {
		Name = "ClockBox",
		Size = UDim2.fromOffset(CLOCK_W, SCORE_H),
		Position = UDim2.fromOffset(CANVAS_W / 2, PAD + TITLE_H + 6),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundColor3 = COLORS.Graphite,
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, window)
	local clock = Kit.text(clockBox, "--:--", UDim2.fromScale(1, 1), UDim2.new(), nil, {
		name = "Clock",
		font = FONTS.Heavy,
		textSize = 18,
		zIndex = 3,
	})
	local tables: { TableRefs } = {}
	for index, team in TEAMS do
		tables[index] = buildTable(window, index, team)
	end
	return {
		gui = gui,
		area = area,
		window = window,
		title = title,
		clock = clock,
		scoreNames = scoreNames,
		scoreValues = scoreValues,
		tables = tables,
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

local function paintRow(row: RowRefs, entry: Entry)
	row.frame.Visible = true
	row.frame.BackgroundTransparency = if entry.isMe then 0.35 else 1
	row.stroke.Enabled = entry.isMe
	row.marker.Visible = entry.isMe
	local safe = BotNames.escape(entry.name)
	local name = if entry.isMe then "▶ " .. safe .. " (YOU)" else safe
	-- Bots: the small grey marker (text, colour and size from Config.Session via BotNames). It goes
	-- before the name so a long name's truncation never hides it.
	local tag = if entry.isBot then BotNames.richTag(NAME_TEXT_SIZE) else ""
	row.name.Text = if tag ~= "" then tag .. " " .. name else name
	row.name.Font = if entry.isMe then FONTS.Heavy else FONTS.Bold
	local values = { entry.kills, entry.deaths, entry.assists, entry.captures }
	for i, label in row.stats do
		label.Text = tostring(values[i] or 0)
		label.Font = if entry.isMe then FONTS.Heavy else FONTS.Bold
	end
end

-- The rows a table shows: the top MAX_ROWS, with your own row swapped in last if it fell off.
local function visibleEntries(list: { Entry }): { Entry }
	local out: { Entry } = {}
	local mine: Entry? = nil
	for i, entry in list do
		if i <= MAX_ROWS then
			table.insert(out, entry)
		elseif entry.isMe then
			mine = entry
		end
	end
	if mine then
		out[MAX_ROWS] = mine
	end
	return out
end

local function refresh()
	local r = refs
	if r == nil or not open then
		return
	end
	-- Start under the HUD's score plate / top-right row.
	local top = HudController.topReserve() + 6
	r.area.Position = UDim2.fromOffset(0, top)
	r.area.Size = UDim2.new(1, 0, 1, -(top + 6))

	local byTeam = collect()
	local shown = MIN_ROWS
	for index, team in TEAMS do
		local entries = visibleEntries(byTeam[team])
		shown = math.max(shown, #entries)
		local tbl = r.tables[index]
		for i, row in tbl.rows do
			local entry = entries[i]
			if entry then
				paintRow(row, entry)
			else
				row.frame.Visible = false
			end
		end
		local info = Config.Teams[team]
		r.scoreNames[index].Text = info.DisplayName
		r.scoreValues[index].Text = tostring(teamScore(team))
	end
	shown = math.min(shown, MAX_ROWS)
	local tableH = HEAD_H + shown * ROW_H
	for _, tbl in r.tables do
		tbl.frame.Size = UDim2.fromOffset(TABLE_W, tableH)
	end
	r.window.Size = UDim2.new(1, 0, 0, TOP_SECTION + tableH + PAD)

	local phase = State.get("Phase")
	local endsAt = State.get("PhaseEndsAt")
	r.clock.Text = if phase ~= nil and phase ~= "Waiting" and typeof(endsAt) == "number" then Kit.formatClock(endsAt - State.now()) else "--:--"
	r.clock.TextColor3 = if phase == "SuddenDeath" then COLORS.Bad else COLORS.Text

	local arena = State.get("ArenaId")
	local info: MapInfo? = if typeof(arena) == "string" and arena ~= "" then Config.Maps[arena] else nil
	local arenaName = State.get("ArenaName")
	local mapName = if info and info.DisplayName ~= "" then info.DisplayName elseif typeof(arenaName) == "string" then arenaName else ""
	local mode = State.get("Mode")
	local modeText = if mode == "Core" then "CORE CAPTURE" elseif mode == "TDM" then "TEAM DEATHMATCH" else ""
	mapName = string.upper(mapName)
	r.title.Text = if mapName ~= "" and modeText ~= "" then mapName .. "  /  " .. modeText elseif mapName ~= "" then mapName else (if modeText ~= "" then modeText else "SCOREBOARD")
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
	if value == open then
		return
	end
	local r = ensureBuilt()
	open = value
	if value then
		refreshAccum = 0
		refresh()
	end
	r.gui.Enabled = value
end

local function anyHeld(): boolean
	for _, held in holds do
		if held then
			return true
		end
	end
	return false
end

local function sync()
	setOpen(anyHeld() and available())
end

-- Availability and the core player list follow the flow state.
local function syncAvailability()
	local can = available()
	setPlayerListHidden(can)
	if not can then
		table.clear(holds)
	end
	sync()
end

-- Public ----------------------------------------------------------------------------------------

-- A hold source ("tab", "touch", "pad", ...) went down or up. The board shows while any is held.
function ScoreboardController.setPeek(source: string, held: boolean)
	if held and not available() then
		return
	end
	holds[source] = if held then true else nil
	sync()
end

-- The touch podium button (HudController): held = finger down.
function ScoreboardController.peek(held: boolean)
	ScoreboardController.setPeek("touch", held)
end

function ScoreboardController.show()
	ScoreboardController.setPeek("api", true)
end

function ScoreboardController.hide()
	table.clear(holds)
	setOpen(false)
end

function ScoreboardController.isOpen(): boolean
	return open
end

function ScoreboardController.init()
	-- Nothing to wire before start(); the board is built on first use and never yields.
end

function ScoreboardController.start()
	ensureBuilt()
	UserInputService.InputBegan:Connect(function(input: InputObject)
		local key = input.KeyCode
		if key == Enum.KeyCode.Tab then
			if UserInputService:GetFocusedTextBox() == nil then
				ScoreboardController.setPeek("tab", true)
			end
		elseif key == Enum.KeyCode.ButtonSelect then
			ScoreboardController.setPeek("pad", true)
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		local key = input.KeyCode
		if key == Enum.KeyCode.Tab then
			ScoreboardController.setPeek("tab", false)
		elseif key == Enum.KeyCode.ButtonSelect then
			ScoreboardController.setPeek("pad", false)
		end
	end)
	-- Alt-tabbing away mid-hold never delivers the key-up; drop every hold.
	UserInputService.WindowFocusReleased:Connect(function()
		ScoreboardController.hide()
	end)

	player:GetAttributeChangedSignal("FlowState"):Connect(syncAvailability)
	State.changed("Phase", function()
		syncAvailability()
	end)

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
