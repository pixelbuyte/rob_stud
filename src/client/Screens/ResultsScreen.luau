--!strict
-- BLACKLINE results screen (docs/blackline/FLOW_SPEC.md "Results", EQUIPMENT_SPEC.md section 6,
-- target ui_match_earnings.png). Built from the server's Net "Results" payload:
--   { sessionKey, arena, mode, outcome = "Victory" | "Defeat" | "Draw", score = { Teal, Amber },
--     team, players = { { name, team, kills, deaths, assists, captures, objectiveSeconds, isBot, userId? } },
--     you = { kills, deaths, assists, captures, objectiveSeconds, xp, credits, levelBefore, levelAfter },
--     earnings = { lines = { { label, count, credits, text } }, total, walletAfter } }
-- Layout (one large panel: Config.SessionFlow.PanelFillDesktop of the screen width on desktop,
-- PanelFillPhone on a phone):
--   * header: VICTORY / DEFEAT / DRAW, map // mode, the final score (BLUE - RED) and the wallet;
--   * left: the player table, per team (K / D / A / CAP / OBJ), your row marked;
--   * right: MATCH EARNINGS, one line per earning ("6 eliminations  +120"), the TOTAL bar
--     ("+276 CR"), then XP earned and an animated level bar;
--   * bottom: VIEW ARMORY (ShopScreen.open("Armory"), required lazily), RETURN TO HQ (FlowReturnHQ)
--     and PLAY AGAIN (QueueJoin, primary), plus the countdown to the automatic return.
-- The payload is cached whenever it arrives (even before the screen opens). Opening with no payload
-- for the current session fires ResultsRequest; reopening shows the same numbers, and the client
-- never awards anything (RewardSystem does, once per session).
-- FlowController routes it: ResultsScreen.show(), .hide(), .isOpen().

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local Kit = require(script.Parent.Parent.UI.Kit)

type Button = Kit.Button
type Timer = Kit.Timer
type MapInfo = { DisplayName: string, Description: string, Objective: string, Thumbnail: string }

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local ResultsScreen = {}

-- Base layout (pixels before Kit scaling; the canvas is scaled to fill the screen width share).
local CANVAS = Vector2.new(640, 340)
local EDGE = 14
local HEADER_H = 62
local BODY_TOP = HEADER_H + 8
local BUTTON_H = 48
local BODY_H = CANVAS.Y - BODY_TOP - BUTTON_H - 22
local TABLE_W = 300
local SIDE_X = EDGE + TABLE_W + 12
local SIDE_W = CANVAS.X - SIDE_X - EDGE
local ROW_H = 20
local LINE_H = 22
local TOTAL_H = 34
local DISPLAY_ORDER = 20
local MOUSE_STEP = "BlacklineResultsMouse"
local REQUEST_RETRY = 3 -- seconds between ResultsRequest retries while waiting
local REQUEST_TRIES = 3
local ACTION_LOCK = 2 -- seconds the buttons stay locked after a choice (the server moves us on)
local BAR_SECONDS = 0.7
-- Table columns: name, then K / D / A / CAP / OBJ right-aligned.
local STAT_COLS = { "K", "D", "A", "CAP", "OBJ" }
local STAT_W = 32

type Row = { name: string, team: string, kills: number, deaths: number, assists: number, captures: number, objectiveSeconds: number, isBot: boolean, userId: number? }
type You = { kills: number, deaths: number, assists: number, captures: number, objectiveSeconds: number, xp: number, credits: number, levelBefore: number, levelAfter: number, progressBefore: number?, progressAfter: number? }
type Line = { label: string, count: number, credits: number, text: string }
type Earnings = { lines: { Line }, total: number, walletAfter: number? }
type Payload = { sessionKey: string, arena: string, mode: string, outcome: string, scoreTeal: number, scoreAmber: number, team: string, players: { Row }, you: You, earnings: Earnings }

type Refs = {
	gui: ScreenGui,
	window: Frame,
	slash: TextLabel,
	outcome: TextLabel,
	subtitle: TextLabel,
	score: TextLabel,
	wallet: TextLabel,
	playerTable: ScrollingFrame,
	loading: TextLabel,
	lines: Frame,
	totalValue: TextLabel,
	xp: TextLabel,
	levelLabel: TextLabel,
	levelNote: TextLabel,
	barFill: Frame,
	timer: Timer,
	armory: Button,
	playAgain: Button,
	returnHQ: Button,
	unlock: TextButton,
}

local refs: Refs? = nil
local shown = false
local cached: Payload? = nil
local cachedSession: any = nil -- SessionId when the payload arrived
local renderedKey = "" -- sessionKey on screen, so a repeat payload does not replay the bar
local requestTries = 0
local lastRequest = -math.huge
local actionLockUntil = 0
local animSeq = 0
local mouseBound = false

-- Payload parsing (the server's word, but checked so a bad field never breaks the screen) --------

local function num(value: any, default: number): number
	if typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return default
end

local function str(value: any, default: string): string
	if typeof(value) == "string" then
		return value
	elseif typeof(value) == "number" then
		return tostring(value)
	end
	return default
end

local function parseEarnings(raw: any): Earnings
	local lines: { Line } = {}
	local total = 0
	local wallet: number? = nil
	if typeof(raw) == "table" then
		if typeof(raw.lines) == "table" then
			for _, entry in raw.lines do
				if typeof(entry) == "table" then
					local label = str(entry.label, "")
					local count = math.max(0, math.floor(num(entry.count, 0)))
					local text = str(entry.text, "")
					table.insert(lines, {
						label = label,
						count = count,
						credits = math.max(0, math.floor(num(entry.credits, 0))),
						text = if text ~= "" then text else label,
					})
				end
			end
		end
		total = math.max(0, math.floor(num(raw.total, 0)))
		if typeof(raw.walletAfter) == "number" then
			wallet = math.max(0, math.floor(num(raw.walletAfter, 0)))
		end
	end
	return { lines = lines, total = total, walletAfter = wallet }
end

local function parse(raw: any): Payload?
	if typeof(raw) ~= "table" then
		return nil
	end
	local rows: { Row } = {}
	if typeof(raw.players) == "table" then
		for _, entry in raw.players do
			if typeof(entry) == "table" then
				table.insert(rows, {
					name = str(entry.name, "?"),
					team = str(entry.team, ""),
					kills = num(entry.kills, 0),
					deaths = num(entry.deaths, 0),
					assists = num(entry.assists, 0),
					captures = num(entry.captures, 0),
					objectiveSeconds = num(entry.objectiveSeconds, 0),
					isBot = entry.isBot == true,
					userId = if typeof(entry.userId) == "number" then entry.userId else nil,
				})
			end
		end
	end
	local you: any = if typeof(raw.you) == "table" then raw.you else {}
	local levelBefore = math.max(1, math.floor(num(you.levelBefore, 1)))
	local progressBefore = you.progressBefore
	local progressAfter = you.progressAfter
	local score: any = if typeof(raw.score) == "table" then raw.score else {}
	return {
		sessionKey = str(raw.sessionKey, ""),
		arena = str(raw.arena, ""),
		mode = str(raw.mode, ""),
		outcome = str(raw.outcome, "Draw"),
		scoreTeal = num(score.Teal, 0),
		scoreAmber = num(score.Amber, 0),
		team = str(raw.team, ""),
		players = rows,
		you = {
			kills = num(you.kills, 0),
			deaths = num(you.deaths, 0),
			assists = num(you.assists, 0),
			captures = num(you.captures, 0),
			objectiveSeconds = num(you.objectiveSeconds, 0),
			xp = math.max(0, num(you.xp, 0)),
			credits = math.max(0, num(you.credits, 0)),
			levelBefore = levelBefore,
			levelAfter = math.max(levelBefore, math.floor(num(you.levelAfter, levelBefore))),
			progressBefore = if typeof(progressBefore) == "number" then math.clamp(num(progressBefore, 0), 0, 1) else nil,
			progressAfter = if typeof(progressAfter) == "number" then math.clamp(num(progressAfter, 0), 0, 1) else nil,
		},
		earnings = parseEarnings(raw.earnings),
	}
end

local function currentSession(): any
	local id = State.get("SessionId")
	return if id ~= nil then id else "none"
end

local function commas(value: number): string
	local digits = tostring(math.floor(math.max(0, value)))
	local grouped = string.reverse((string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")))
	if string.sub(grouped, 1, 1) == "," then
		grouped = string.sub(grouped, 2)
	end
	return grouped
end

-- Level progress --------------------------------------------------------------------------------

-- Optional: Shared.Progression.xpForLevel(level) -> total XP at which `level` starts.
local function xpForLevel(level: number): number?
	local module = Shared:FindFirstChild("Progression")
	if module == nil or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, progression = pcall(require, module)
	if not ok or typeof(progression) ~= "table" or typeof(progression.xpForLevel) ~= "function" then
		return nil
	end
	local okCall, value = pcall(progression.xpForLevel, level)
	if okCall and typeof(value) == "number" and value == value then
		return value
	end
	return nil
end

local function fractionIn(level: number, totalXp: number): number?
	local start = xpForLevel(level)
	local nextStart = xpForLevel(level + 1)
	if start == nil or nextStart == nil or nextStart <= start then
		return nil
	end
	return math.clamp((totalXp - start) / (nextStart - start), 0, 1)
end

-- Bar fractions before and after this match: the payload's own numbers, else Progression and the
-- XP attribute (total XP after the award), else a plain sweep.
local function progress(you: You): (number, number)
	local before = you.progressBefore
	local after = you.progressAfter
	if before and after then
		return before, after
	end
	local total = player:GetAttribute("XP")
	if typeof(total) == "number" then
		local fa = fractionIn(you.levelAfter, total)
		local fb = fractionIn(you.levelBefore, total - you.xp)
		if fa and fb then
			return fb, fa
		end
	end
	return 0, 1
end

-- View ------------------------------------------------------------------------------------------

local function teamColor(team: string): Color3
	if team == "Teal" then
		return COLORS.Teal
	elseif team == "Amber" then
		return COLORS.Amber
	end
	return COLORS.Text
end

local function teamName(team: string): string
	local info = Config.Teams[team]
	return if info then info.DisplayName else string.upper(team)
end

local function modeLabel(mode: string): string
	if mode == "Core" then
		return "CORE CAPTURE"
	elseif mode == "TDM" then
		return "TEAM DEATHMATCH"
	end
	return string.upper(mode)
end

local function cell(parent: Instance, text: string, x: number, width: number, alignX: Enum.TextXAlignment, color: Color3, font: Enum.Font, name: string): TextLabel
	return Kit.text(parent, text, UDim2.new(0, width, 1, 0), UDim2.new(0, x, 0, 0), nil, {
		name = name,
		font = font,
		textSize = 12,
		color = color,
		alignX = alignX,
		truncate = true,
	})
end

local function statX(index: number): number
	return TABLE_W - 8 - (#STAT_COLS - index + 1) * STAT_W
end

local function addHeaderRow(parent: Instance, order: number)
	local row: Frame = Kit.new("Frame", {
		Name = "Columns",
		Size = UDim2.new(1, 0, 0, 16),
		BackgroundTransparency = 1,
		LayoutOrder = order,
	}, parent)
	cell(row, "PLAYER", 10, 140, Enum.TextXAlignment.Left, COLORS.Muted, FONTS.Heavy, "Name").TextSize = 10
	for index, label in STAT_COLS do
		cell(row, label, statX(index), STAT_W, Enum.TextXAlignment.Right, COLORS.Muted, FONTS.Heavy, label).TextSize = 10
	end
end

local function addTeamRow(parent: Instance, team: string, mine: boolean, score: number, order: number)
	local row: Frame = Kit.new("Frame", {
		Name = "Team_" .. team,
		Size = UDim2.new(1, 0, 0, ROW_H + 2),
		BackgroundTransparency = 1,
		LayoutOrder = order,
	}, parent)
	local label = teamName(team) .. (if mine then "  //  YOUR TEAM" else "")
	cell(row, label, 10, 200, Enum.TextXAlignment.Left, teamColor(team), FONTS.Heavy, "Team")
	cell(row, tostring(math.floor(score)), TABLE_W - 8 - 60, 60, Enum.TextXAlignment.Right, teamColor(team), FONTS.Heavy, "Score")
	Kit.new("Frame", {
		Name = "Rule",
		Size = UDim2.new(1, -10, 0, 1),
		Position = UDim2.new(0, 6, 1, -1),
		BackgroundColor3 = teamColor(team),
		BackgroundTransparency = 0.5,
		BorderSizePixel = 0,
	}, row)
end

local function addPlayerRow(parent: Instance, entry: Row, isMe: boolean, teammate: boolean, order: number)
	local row: Frame = Kit.new("Frame", {
		Name = "Row",
		Size = UDim2.new(1, 0, 0, ROW_H),
		BackgroundColor3 = COLORS.GraphiteRaised,
		BackgroundTransparency = if isMe then 0 else 1,
		BorderSizePixel = 0,
		LayoutOrder = order,
	}, parent)
	if isMe then
		Kit.new("Frame", {
			Name = "Marker",
			Size = UDim2.new(0, 3, 1, 0),
			BackgroundColor3 = COLORS.Orange,
			BorderSizePixel = 0,
		}, row)
	end
	local nameColor = if isMe then COLORS.Text elseif teammate then COLORS.Cyan else COLORS.Text
	local name = entry.name .. (if entry.isBot then "  BOT" else "")
	cell(row, name, 10, statX(1) - 14, Enum.TextXAlignment.Left, nameColor, if isMe then FONTS.Heavy else FONTS.Bold, "Name")
	local values = {
		tostring(math.floor(entry.kills)),
		tostring(math.floor(entry.deaths)),
		tostring(math.floor(entry.assists)),
		tostring(math.floor(entry.captures)),
		Kit.formatClock(entry.objectiveSeconds),
	}
	for index, value in values do
		cell(row, value, statX(index), STAT_W, Enum.TextXAlignment.Right, if isMe then COLORS.Text else COLORS.Muted, FONTS.Bold, STAT_COLS[index])
	end
end

local function sortRows(list: { Row })
	table.sort(list, function(a: Row, b: Row): boolean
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

local function fillTable(r: Refs, payload: Payload)
	for _, child in r.playerTable:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local myName = player.DisplayName
	local myTeam = payload.team
	local order = 1
	addHeaderRow(r.playerTable, order)
	-- Your team first, then the other; anything unteamed last.
	local teams = if myTeam == "Amber" then { "Amber", "Teal" } else { "Teal", "Amber" }
	local seen: { [string]: boolean } = { Teal = true, Amber = true }
	for _, entry in payload.players do
		if not seen[entry.team] then
			seen[entry.team] = true
			table.insert(teams, entry.team)
		end
	end
	local meMarked = false
	-- With user ids in the payload, match on them only; names are the fallback.
	local byUserId = false
	for _, entry in payload.players do
		if entry.userId ~= nil then
			byUserId = true
			break
		end
	end
	for _, team in teams do
		local list: { Row } = {}
		for _, entry in payload.players do
			if entry.team == team then
				table.insert(list, entry)
			end
		end
		if #list > 0 then
			sortRows(list)
			local score = if team == "Teal" then payload.scoreTeal elseif team == "Amber" then payload.scoreAmber else 0
			order += 1
			addTeamRow(r.playerTable, team, team == myTeam, score, order)
			for _, entry in list do
				local isMe: boolean
				if byUserId then
					isMe = entry.userId == player.UserId
				else
					isMe = not meMarked and not entry.isBot and team == myTeam and (entry.name == myName or entry.name == player.Name)
				end
				if isMe then
					meMarked = true
				end
				order += 1
				addPlayerRow(r.playerTable, entry, isMe, team == myTeam and myTeam ~= "", order)
			end
		end
	end
end

local function capitalize(text: string): string
	return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

local function fillEarnings(r: Refs, earnings: Earnings)
	for _, child in r.lines:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	for index, line in earnings.lines do
		local row: Frame = Kit.new("Frame", {
			Name = "Line_" .. line.label,
			Size = UDim2.new(1, 0, 0, LINE_H),
			BackgroundTransparency = 1,
			LayoutOrder = index,
		}, r.lines)
		Kit.text(row, capitalize(line.text), UDim2.new(1, -70, 1, 0), UDim2.fromOffset(4, 0), nil, {
			name = "Label",
			font = FONTS.Bold,
			textSize = 14,
			alignX = Enum.TextXAlignment.Left,
			truncate = true,
		})
		Kit.text(row, "+" .. commas(line.credits), UDim2.new(0, 66, 1, 0), UDim2.new(1, -4, 0, 0), Vector2.new(1, 0), {
			name = "Credits",
			font = FONTS.Heavy,
			textSize = 15,
			color = COLORS.Orange,
			alignX = Enum.TextXAlignment.Right,
		})
		Kit.new("Frame", {
			Name = "Rule",
			Size = UDim2.new(1, 0, 0, 1),
			Position = UDim2.fromScale(0, 1),
			AnchorPoint = Vector2.new(0, 1),
			BackgroundColor3 = COLORS.Track,
			BorderSizePixel = 0,
		}, row)
	end
	if #earnings.lines == 0 then
		Kit.text(r.lines, "NO EARNINGS THIS MATCH", UDim2.new(1, 0, 0, LINE_H), UDim2.new(), nil, {
			name = "Empty",
			font = FONTS.Heavy,
			textSize = 12,
			color = COLORS.Muted,
			alignX = Enum.TextXAlignment.Left,
		})
	end
	r.totalValue.Text = string.format("+%s CR", commas(earnings.total))
end

local function setWallet(r: Refs, value: number?)
	local amount = value
	if amount == nil then
		local attr = player:GetAttribute("Credits")
		amount = if typeof(attr) == "number" then attr else nil
	end
	r.wallet.Text = if amount then commas(amount) .. " CR" else "-- CR"
end

local function animateBar(r: Refs, you: You)
	animSeq += 1
	local seq = animSeq
	local before, after = progress(you)
	local levelUp = you.levelAfter > you.levelBefore
	local info = TweenInfo.new(BAR_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	r.levelLabel.Text = "LEVEL " .. you.levelBefore
	r.levelNote.Text = ""
	r.barFill.Size = UDim2.fromScale(before, 1)
	task.delay(0.35, function()
		if seq ~= animSeq or not shown then
			return
		end
		if not levelUp then
			TweenService:Create(r.barFill, info, { Size = UDim2.fromScale(after, 1) }):Play()
			return
		end
		local first = TweenService:Create(r.barFill, info, { Size = UDim2.fromScale(1, 1) })
		first.Completed:Connect(function()
			if seq ~= animSeq then
				return
			end
			r.levelLabel.Text = "LEVEL " .. you.levelAfter
			r.levelNote.Text = "LEVEL UP"
			r.barFill.Size = UDim2.fromScale(0, 1)
			TweenService:Create(r.barFill, info, { Size = UDim2.fromScale(after, 1) }):Play()
		end)
		first:Play()
	end)
end

-- `payload` nil shows the waiting state.
local function render(r: Refs, payload: Payload?, replayBar: boolean)
	r.loading.Visible = payload == nil
	r.playerTable.Visible = payload ~= nil
	if payload == nil then
		r.outcome.Text = "MATCH COMPLETE"
		r.outcome.TextColor3 = COLORS.Text
		r.slash.TextColor3 = COLORS.Muted
		r.subtitle.Text = ""
		r.score.Text = ""
		fillEarnings(r, { lines = {}, total = 0, walletAfter = nil })
		setWallet(r, nil)
		r.xp.Text = "-"
		r.levelLabel.Text = ""
		r.levelNote.Text = ""
		r.barFill.Size = UDim2.fromScale(0, 1)
		return
	end
	local outcome = string.upper(payload.outcome)
	local tone = if payload.outcome == "Victory" then COLORS.Cyan elseif payload.outcome == "Defeat" then COLORS.Bad else COLORS.Muted
	r.outcome.Text = outcome
	r.outcome.TextColor3 = COLORS.Text
	r.slash.TextColor3 = tone
	local info: MapInfo? = if payload.arena ~= "" then Config.Maps[payload.arena] else nil
	local mapName = if info and info.DisplayName ~= "" then info.DisplayName else string.upper(payload.arena)
	local mode = modeLabel(payload.mode)
	r.subtitle.Text = if mode ~= "" then mapName .. "  //  " .. mode else mapName
	r.score.Text = string.format(
		'<font color="#%s">%s %d</font>  <font color="#%s">-</font>  <font color="#%s">%d %s</font>',
		COLORS.Teal:ToHex(),
		teamName("Teal"),
		math.floor(payload.scoreTeal),
		COLORS.Muted:ToHex(),
		COLORS.Amber:ToHex(),
		math.floor(payload.scoreAmber),
		teamName("Amber")
	)
	fillTable(r, payload)
	fillEarnings(r, payload.earnings)
	setWallet(r, payload.earnings.walletAfter)
	r.xp.Text = "+" .. commas(payload.you.xp) .. " XP"
	if replayBar then
		animateBar(r, payload.you)
	end
end

local function refreshTimer(r: Refs)
	local endsAt = State.get("SessionEndsAt")
	if State.get("SessionPhase") ~= "Results" then
		endsAt = (State.get :: any)("ResultsEndsAt")
	end
	r.timer:setDeadline(if typeof(endsAt) == "number" and endsAt > 0 then endsAt else nil)
end

local function request()
	local now = os.clock()
	if now - lastRequest < REQUEST_RETRY or requestTries >= REQUEST_TRIES then
		return
	end
	lastRequest = now
	requestTries += 1
	Net.event("ResultsRequest"):FireServer()
end

local function hasCurrent(): boolean
	return cached ~= nil and cachedSession == currentSession()
end

local function onResults(raw: any)
	local payload = parse(raw)
	if payload == nil then
		return
	end
	cached = payload
	cachedSession = currentSession()
	requestTries = 0
	local r = refs
	if r and shown then
		local fresh = payload.sessionKey ~= renderedKey
		renderedKey = payload.sessionKey
		render(r, payload, fresh)
	end
end

local function choose(remote: "QueueJoin" | "FlowReturnHQ")
	local current = refs
	local now = os.clock()
	if current == nil or not shown or now < actionLockUntil then
		return
	end
	local r: Refs = current
	actionLockUntil = now + ACTION_LOCK
	Net.event(remote):FireServer()
	r.playAgain:setEnabled(false)
	r.returnHQ:setEnabled(false)
	task.delay(ACTION_LOCK, function()
		-- Still here (the server said no, or is slow): let the player try again.
		if shown and os.clock() >= actionLockUntil then
			r.playAgain:setEnabled(true)
			r.returnHQ:setEnabled(true)
		end
	end)
end

-- The Armory lives in ShopScreen (another builder's screen), required on use.
local function openArmory()
	local module = script.Parent:FindFirstChild("ShopScreen")
	if module and module:IsA("ModuleScript") then
		local ok, shop = pcall(require, module)
		if ok and typeof(shop) == "table" and typeof(shop.open) == "function" then
			local okOpen, err = pcall(shop.open, "Armory")
			if not okOpen then
				warn("[Blackline] ResultsScreen could not open the Armory: " .. tostring(err))
			end
			return
		end
	end
	Kit.toast("THE ARMORY IS NOT AVAILABLE YET", { tone = "muted" })
end

local function freeMouse()
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
end

-- Build -----------------------------------------------------------------------------------------

local function build(): Refs
	local gui = Kit.screen("BlacklineResults", DISPLAY_ORDER)
	gui.Enabled = false
	Kit.new("Frame", {
		Name = "Dim",
		Size = UDim2.new(1, 400, 1, 400),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = COLORS.Dim,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 0,
	}, gui)
	local canvas = Kit.canvas(gui, CANVAS, {
		name = "Canvas",
		fill = { width = Config.SessionFlow.PanelFillDesktop, compactWidth = Config.SessionFlow.PanelFillPhone },
	})
	local window = Kit.panel(canvas, UDim2.fromScale(1, 1), UDim2.new(), nil, { name = "Window" })

	-- Header: // OUTCOME, map // mode, score, wallet
	local slash = Kit.text(window, "//", UDim2.fromOffset(34, 34), UDim2.fromOffset(EDGE, 8), nil, {
		name = "Slash",
		font = FONTS.Heavy,
		textSize = 32,
		color = COLORS.Cyan,
		alignX = Enum.TextXAlignment.Left,
	})
	Kit.text(window, "MATCH EARNINGS", UDim2.fromOffset(200, 12), UDim2.fromOffset(EDGE + 40, 6), nil, {
		name = "Caption",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
	})
	local outcome = Kit.text(window, "MATCH COMPLETE", UDim2.fromOffset(250, 32), UDim2.fromOffset(EDGE + 40, 16), nil, {
		name = "Outcome",
		font = FONTS.Heavy,
		textSize = 30,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local subtitle = Kit.text(window, "", UDim2.fromOffset(230, 13), UDim2.fromOffset(EDGE + 40, 46), nil, {
		name = "Map",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local score = Kit.text(window, "", UDim2.fromOffset(190, 24), UDim2.new(1, -EDGE - 150, 0, 40), Vector2.new(1, 0.5), {
		name = "Score",
		font = FONTS.Heavy,
		textSize = 18,
		alignX = Enum.TextXAlignment.Right,
		rich = true,
	})
	-- Wallet chip (top right): credit chip sprite, or a diamond before the sprite is uploaded.
	local walletChip = Kit.panel(window, UDim2.fromOffset(140, 36), UDim2.new(1, -EDGE, 0, 12), Vector2.new(1, 0), {
		name = "Wallet",
		style = "fill",
		color = COLORS.GraphiteRaised,
		sliceScale = 0.6,
	})
	local chipImage = Kit.Images.CreditChip
	if chipImage ~= "" then
		Kit.new("ImageLabel", {
			Name = "Chip",
			Size = UDim2.fromOffset(20, 20),
			Position = UDim2.new(0, 10, 0.5, 0),
			AnchorPoint = Vector2.new(0, 0.5),
			BackgroundTransparency = 1,
			Image = chipImage,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = 1,
		}, walletChip)
	else
		Kit.new("Frame", {
			Name = "Chip",
			Size = UDim2.fromOffset(11, 11),
			Position = UDim2.new(0, 18, 0.5, 0),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Rotation = 45,
			BackgroundColor3 = COLORS.Orange,
			BorderSizePixel = 0,
			ZIndex = 1,
		}, walletChip)
	end
	Kit.text(walletChip, "WALLET", UDim2.fromOffset(50, 12), UDim2.new(0, 34, 0.5, 0), Vector2.new(0, 0.5), {
		name = "Caption",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
	})
	local wallet = Kit.text(walletChip, "-- CR", UDim2.fromOffset(64, 22), UDim2.new(1, -8, 0.5, 0), Vector2.new(1, 0.5), {
		name = "Value",
		font = FONTS.Heavy,
		textSize = 16,
		color = COLORS.Orange,
		alignX = Enum.TextXAlignment.Right,
	})
	Kit.new("Frame", {
		Name = "Divider",
		Size = UDim2.new(1, -EDGE * 2, 0, 1),
		Position = UDim2.fromOffset(EDGE, HEADER_H),
		BackgroundColor3 = COLORS.Track,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, window)

	-- Player table (left)
	local scroller: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Players",
		Size = UDim2.fromOffset(TABLE_W, BODY_H),
		Position = UDim2.fromOffset(EDGE, BODY_TOP),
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
	Kit.list(scroller, Enum.FillDirection.Vertical, 2)
	local loading = Kit.text(window, "LOADING RESULTS", UDim2.fromOffset(TABLE_W, 20), UDim2.fromOffset(EDGE + TABLE_W / 2, BODY_TOP + BODY_H / 2), Vector2.new(0.5, 0.5), {
		name = "Loading",
		font = FONTS.Heavy,
		textSize = 14,
		color = COLORS.Muted,
	})

	-- Match earnings (right)
	local earningsPanel = Kit.panel(window, UDim2.fromOffset(SIDE_W, BODY_H), UDim2.fromOffset(SIDE_X, BODY_TOP), nil, {
		name = "Earnings",
		style = "fill",
		color = COLORS.Graphite,
		transparency = 0.1,
		sliceScale = 0.6,
	})
	local linesTop = 8
	local linesH = BODY_H - linesTop - TOTAL_H - 44
	local lines: Frame = Kit.new("Frame", {
		Name = "Lines",
		Size = UDim2.new(1, -20, 0, linesH),
		Position = UDim2.fromOffset(10, linesTop),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		ZIndex = 1,
	}, earningsPanel)
	Kit.list(lines, Enum.FillDirection.Vertical, 0)
	local totalTop = linesTop + linesH + 4
	local totalBar = Kit.panel(earningsPanel, UDim2.new(1, -20, 0, TOTAL_H), UDim2.fromOffset(10, totalTop), nil, {
		name = "Total",
		style = "fill",
		color = COLORS.GraphiteRaised,
		sliceScale = 0.6,
		outline = COLORS.Orange,
	})
	Kit.text(totalBar, "TOTAL", UDim2.new(0.45, -12, 1, 0), UDim2.fromOffset(12, 0), nil, {
		name = "Caption",
		font = FONTS.Heavy,
		textSize = 18,
		alignX = Enum.TextXAlignment.Left,
	})
	local totalFill = Kit.panel(totalBar, UDim2.new(0.55, 0, 1, 0), UDim2.fromScale(1, 0), Vector2.new(1, 0), {
		name = "Value",
		style = "fill",
		color = COLORS.Orange,
		sliceScale = 0.6,
	})
	local totalValue = Kit.text(totalFill, "+0 CR", UDim2.new(1, -16, 1, 0), UDim2.new(1, -8, 0, 0), Vector2.new(1, 0), {
		name = "Amount",
		font = FONTS.Heavy,
		textSize = 20,
		color = COLORS.Graphite,
		alignX = Enum.TextXAlignment.Right,
	})
	-- XP and level (under the total)
	local xpTop = totalTop + TOTAL_H + 6
	local xp = Kit.text(earningsPanel, "-", UDim2.fromOffset(90, 14), UDim2.fromOffset(10, xpTop), nil, {
		name = "XP",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Text,
		alignX = Enum.TextXAlignment.Left,
	})
	local levelLabel = Kit.text(earningsPanel, "", UDim2.fromOffset(80, 14), UDim2.fromOffset(100, xpTop), nil, {
		name = "Level",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
	})
	local levelNote = Kit.text(earningsPanel, "", UDim2.fromOffset(80, 14), UDim2.new(1, -10, 0, xpTop), Vector2.new(1, 0), {
		name = "LevelNote",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Good,
		alignX = Enum.TextXAlignment.Right,
	})
	local track: Frame = Kit.new("Frame", {
		Name = "LevelTrack",
		Size = UDim2.new(1, -20, 0, 6),
		Position = UDim2.fromOffset(10, xpTop + 20),
		BackgroundColor3 = COLORS.Track,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 1,
	}, earningsPanel)
	local barFill: Frame = Kit.new("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = COLORS.Text,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, track)

	-- Actions (bottom): VIEW ARMORY left; RETURN TO HQ and PLAY AGAIN right; countdown between.
	local armory = Kit.button(window, "VIEW ARMORY", {
		name = "ViewArmory",
		icon = "rifle",
		size = UDim2.fromOffset(168, BUTTON_H),
		position = UDim2.new(0, EDGE, 1, -12),
		anchor = Vector2.new(0, 1),
		textSize = 15,
	})
	local timer = Kit.timer(window, UDim2.fromOffset(110, 14), UDim2.new(0, EDGE + 176, 1, -12 - BUTTON_H / 2), Vector2.new(0, 0.5), {
		name = "ReturnCountdown",
		textSize = 11,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		prefix = "HQ IN ",
	})
	local playAgain = Kit.button(window, "PLAY AGAIN", {
		name = "PlayAgain",
		variant = "primary",
		size = UDim2.fromOffset(164, BUTTON_H),
		position = UDim2.new(1, -EDGE, 1, -12),
		anchor = Vector2.new(1, 1),
	})
	local returnHQ = Kit.button(window, "RETURN TO HQ", {
		name = "ReturnHQ",
		size = UDim2.fromOffset(150, BUTTON_H),
		position = UDim2.new(1, -(EDGE + 164 + 8), 1, -12),
		anchor = Vector2.new(1, 1),
		textSize = 14,
	})
	armory.Activated:Connect(openArmory)
	playAgain.Activated:Connect(function()
		choose("QueueJoin")
	end)
	returnHQ.Activated:Connect(function()
		choose("FlowReturnHQ")
	end)

	local unlock: TextButton = Kit.new("TextButton", {
		Name = "MouseUnlock",
		Text = "",
		Size = UDim2.fromOffset(1, 1),
		BackgroundTransparency = 1,
		Modal = true,
		Visible = false,
	}, window)

	local created: Refs = {
		gui = gui,
		window = window,
		slash = slash,
		outcome = outcome,
		subtitle = subtitle,
		score = score,
		wallet = wallet,
		playerTable = scroller,
		loading = loading,
		lines = lines,
		totalValue = totalValue,
		xp = xp,
		levelLabel = levelLabel,
		levelNote = levelNote,
		barFill = barFill,
		timer = timer,
		armory = armory,
		playAgain = playAgain,
		returnHQ = returnHQ,
		unlock = unlock,
	}
	local keys: { State.Key } = { "SessionEndsAt", "SessionPhase" }
	for _, key in keys do
		State.changed(key, function()
			if shown then
				refreshTimer(created)
			end
		end)
	end
	-- Waiting for a payload: ask again a couple of times (lost on a reconnect, or sent before the
	-- client listened).
	RunService.Heartbeat:Connect(function()
		if shown and not hasCurrent() then
			request()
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

-- Public ----------------------------------------------------------------------------------------

function ResultsScreen.show()
	local r = ensureBuilt()
	if shown then
		return
	end
	shown = true
	r.gui.Enabled = true
	r.unlock.Visible = true
	actionLockUntil = 0
	r.playAgain:setEnabled(true)
	r.returnHQ:setEnabled(true)
	refreshTimer(r)
	local payload = cached
	if payload and hasCurrent() then
		-- A reopen shows the same numbers; the bar replays so the screen never looks half-built.
		renderedKey = payload.sessionKey
		render(r, payload, true)
	else
		-- Nothing for this session yet (an older payload stays out of sight): ask the server.
		requestTries = 0
		lastRequest = -math.huge
		renderedKey = ""
		render(r, nil, false)
		request()
	end
	r.window.Position = UDim2.fromOffset(0, 16)
	TweenService:Create(r.window, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = UDim2.new() }):Play()
	if not mouseBound then
		RunService:BindToRenderStep(MOUSE_STEP, Enum.RenderPriority.Last.Value, freeMouse)
		mouseBound = true
	end
end

function ResultsScreen.hide()
	if not shown then
		return
	end
	shown = false
	animSeq += 1
	local r = refs
	if r then
		r.gui.Enabled = false
		r.unlock.Visible = false
	end
	if mouseBound then
		RunService:UnbindFromRenderStep(MOUSE_STEP)
		mouseBound = false
	end
	-- The cursor state after this belongs to CameraController.setMode (FlowController).
end

function ResultsScreen.isOpen(): boolean
	return shown
end

-- Listen from the moment this module is required, so a payload sent before the screen opens is
-- cached. Spawned so requiring the module never yields.
task.spawn(function()
	Net.event("Results").OnClientEvent:Connect(onResults)
end)

return ResultsScreen
