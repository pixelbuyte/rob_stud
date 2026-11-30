--!strict
-- BLACKLINE leaderboards (docs/blackline/EQUIPMENT_SPEC.md section 6, target ui_leaderboards.png).
-- Opened from the HQ (LEADERBOARDS button). A Kit modal that fits a 667x375 phone:
--   * WEEKLY / ALL-TIME toggle (the current one in orange);
--   * WINS / ELIMINATIONS / CAPTURES tabs;
--   * the top 10 (rank badge, avatar headshot, name, value) and your own row pinned underneath.
-- Every change fires LeaderboardRequest(period, stat); the server (LeaderboardService) answers with
-- LeaderboardData { period, stat, week, rows = { { rank, userId, name, value } }, you = { userId,
-- name, value, rank? }, scanned, ok }. Answers are kept for a short while so flipping tabs does not
-- ask again; the server caches its reads too.
--   LeaderboardsScreen.open(period?, stat?) / close() / isOpen()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Kit = require(script.Parent.Parent.UI.Kit)

type Button = Kit.Button
type Modal = Kit.Modal
type Period = "Weekly" | "AllTime"
type Stat = "Wins" | "Eliminations" | "Captures"
type Row = { rank: number, userId: number, name: string, value: number }
type Board = { period: Period, stat: Stat, week: string, rows: { Row }, you: Row?, youRanked: boolean, scanned: number, ok: boolean, at: number }

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local LeaderboardsScreen = {}

-- Layout (base pixels; Kit.modal's body is MODAL_SIZE - (28, 64)).
local MODAL_SIZE = Vector2.new(640, 340)
local BODY = Vector2.new(MODAL_SIZE.X - 28, MODAL_SIZE.Y - 64)
local TOGGLE_W = 112
local CONTROL_H = 40
local TABS_Y = CONTROL_H + 6
local TABLE_Y = TABS_Y + CONTROL_H + 8
local HEADER_H = 14
local ROW_H = 24
local YOU_H = 28
local RANK_X, RANK_W = 6, 34
local AVATAR_X, AVATAR = 48, 20
local NAME_X = 76
local VALUE_W = 90
local CLIENT_CACHE_SECONDS = 20
local REQUEST_GAP: number = Config.SessionFlow.LeaderboardRequestCooldown + 0.1
local RETRY_SECONDS = 4
local RANK_COLORS: { [number]: Color3 } = {
	[1] = Color3.fromRGB(226, 182, 64),
	[2] = Color3.fromRGB(176, 186, 200),
	[3] = Color3.fromRGB(196, 120, 64),
}
local STAT_LABELS: { [Stat]: string } = { Wins = "WINS", Eliminations = "ELIMINATIONS", Captures = "CAPTURES" }
local STAT_ICONS: { [Stat]: string } = { Wins = "up", Eliminations = "crosshair", Captures = "charge" }

type Refs = {
	modal: Modal,
	weekly: Button,
	allTime: Button,
	tabs: { [Stat]: Button },
	valueHeader: TextLabel,
	list: ScrollingFrame,
	status: TextLabel,
	you: Frame,
	youRank: TextLabel,
	youValue: TextLabel,
	caption: TextLabel,
}

local refs: Refs? = nil
local period: Period = "Weekly"
local stat: Stat = "Wins"
local boards: { [string]: Board } = {}
local listening = false
local lastSentAt = -math.huge
local sendQueued = false
local retrySeq = 0

local function keyOf(p: Period, s: Stat): string
	return p .. "/" .. s
end

local function num(value: any, fallback: number): number
	if typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return fallback
end

local function commas(value: number): string
	local digits = tostring(math.floor(math.max(0, value)))
	local grouped = string.reverse((string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")))
	if string.sub(grouped, 1, 1) == "," then
		grouped = string.sub(grouped, 2)
	end
	return grouped
end

local function headshot(userId: number): string
	if userId <= 0 then
		return ""
	end
	return string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=48&h=48", userId)
end

----------------------------------------------------------------------------------------------------
-- Rows

local function rankBadge(parent: Instance, rank: number?, height: number): TextLabel
	local color = if rank then RANK_COLORS[rank] else nil
	if color then
		Kit.panel(parent, UDim2.fromOffset(RANK_W, height - 6), UDim2.new(0, RANK_X, 0.5, 0), Vector2.new(0, 0.5), {
			name = "Badge",
			style = "fill",
			color = color,
			sliceScale = 0.4,
		})
	end
	return Kit.text(parent, if rank then tostring(rank) else "-", UDim2.fromOffset(RANK_W, height), UDim2.new(0, RANK_X, 0.5, 0), Vector2.new(0, 0.5), {
		name = "Rank",
		font = FONTS.Heavy,
		textSize = 14,
		color = if color then COLORS.Graphite else COLORS.Text,
		zIndex = 2,
	})
end

local function avatar(parent: Instance, userId: number)
	local image: ImageLabel = Kit.new("ImageLabel", {
		Name = "Avatar",
		Size = UDim2.fromOffset(AVATAR, AVATAR),
		Position = UDim2.new(0, AVATAR_X, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = COLORS.GraphiteRaised,
		BorderSizePixel = 0,
		Image = headshot(userId),
		ScaleType = Enum.ScaleType.Crop,
		ZIndex = 2,
	}, parent)
	Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, image)
end

local function addRow(list: Instance, row: Row, isMe: boolean, order: number)
	local frame: Frame = Kit.new("Frame", {
		Name = "Row_" .. row.rank,
		Size = UDim2.new(1, 0, 0, ROW_H),
		BackgroundColor3 = COLORS.GraphiteRaised,
		BackgroundTransparency = if isMe then 0.2 elseif order % 2 == 0 then 0.75 else 1,
		BorderSizePixel = 0,
		LayoutOrder = order,
	}, list)
	rankBadge(frame, row.rank, ROW_H)
	avatar(frame, row.userId)
	Kit.text(frame, row.name, UDim2.new(1, -(NAME_X + VALUE_W + 8), 1, 0), UDim2.fromOffset(NAME_X, 0), nil, {
		name = "Name",
		font = if isMe then FONTS.Heavy else FONTS.Bold,
		textSize = 14,
		color = if isMe then COLORS.Orange else COLORS.Text,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	Kit.text(frame, commas(row.value), UDim2.new(0, VALUE_W, 1, 0), UDim2.new(1, -10, 0, 0), Vector2.new(1, 0), {
		name = "Value",
		font = FONTS.Heavy,
		textSize = 15,
		alignX = Enum.TextXAlignment.Right,
	})
end

----------------------------------------------------------------------------------------------------
-- View

local function paintControls(r: Refs)
	r.weekly:setPrimary(period == "Weekly")
	r.allTime:setPrimary(period == "AllTime")
	for s, button in r.tabs do
		button:setPrimary(s == stat)
	end
	r.valueHeader.Text = STAT_LABELS[stat]
end

local function render(r: Refs)
	paintControls(r)
	for _, child in r.list:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local board = boards[keyOf(period, stat)]
	if board == nil then
		r.status.Text = "LOADING..."
		r.status.Visible = true
		r.youRank.Text = "-"
		r.youValue.Text = "-"
		r.caption.Text = ""
		return
	end
	r.caption.Text = if period == "Weekly" then "WEEK " .. board.week .. " (UTC)" else "ALL MATCHES"
	if #board.rows == 0 then
		r.status.Text = if board.ok then "NO ENTRIES YET - PLAY A MATCH" else "LEADERBOARDS ARE UNAVAILABLE RIGHT NOW"
		r.status.Visible = true
	else
		r.status.Visible = false
	end
	for index, row in board.rows do
		addRow(r.list, row, row.userId == player.UserId, index)
	end
	local you = board.you
	if you then
		if board.youRanked then
			r.youRank.Text = tostring(you.rank)
		else
			r.youRank.Text = if you.value > 0 then tostring(board.scanned) .. "+" else "-"
		end
		r.youValue.Text = commas(you.value)
	else
		r.youRank.Text = "-"
		r.youValue.Text = "-"
	end
end

-- The server drops requests closer together than Config.SessionFlow.LeaderboardRequestCooldown, so
-- quick tab flips are spaced out here (the latest choice is what gets sent), and a board that has
-- not arrived a few seconds later is asked for again.
local function fresh(): boolean
	local board = boards[keyOf(period, stat)]
	return board ~= nil and os.clock() - board.at < CLIENT_CACHE_SECONDS
end

local function request()
	if fresh() then
		return
	end
	local now = os.clock()
	local remaining = lastSentAt + REQUEST_GAP - now
	if remaining > 0 then
		if not sendQueued then
			sendQueued = true
			task.delay(remaining, function()
				sendQueued = false
				request()
			end)
		end
		return
	end
	lastSentAt = now
	retrySeq += 1
	local seq = retrySeq
	local sentKey = keyOf(period, stat)
	Net.event("LeaderboardRequest"):FireServer(period, stat)
	task.delay(RETRY_SECONDS, function()
		local r = refs
		if seq == retrySeq and keyOf(period, stat) == sentKey and boards[sentKey] == nil and r and r.modal:isOpen() then
			request()
		end
	end)
end

local function choose(p: Period?, s: Stat?)
	if p then
		period = p
	end
	if s then
		stat = s
	end
	local r = refs
	if r then
		render(r)
	end
	request()
end

local function parse(raw: any): Board?
	if typeof(raw) ~= "table" then
		return nil
	end
	local p: Period? = if raw.period == "Weekly" then "Weekly" elseif raw.period == "AllTime" then "AllTime" else nil
	local s: Stat? = if raw.stat == "Wins" then "Wins" elseif raw.stat == "Eliminations" then "Eliminations" elseif raw.stat == "Captures" then "Captures" else nil
	if p == nil or s == nil then
		return nil
	end
	local rows: { Row } = {}
	if typeof(raw.rows) == "table" then
		for _, entry in raw.rows do
			if typeof(entry) == "table" then
				table.insert(rows, {
					rank = math.max(1, math.floor(num(entry.rank, #rows + 1))),
					userId = math.floor(num(entry.userId, 0)),
					name = if typeof(entry.name) == "string" then entry.name else "Player",
					value = math.max(0, math.floor(num(entry.value, 0))),
				})
			end
		end
	end
	local you: Row? = nil
	local ranked = false
	if typeof(raw.you) == "table" then
		ranked = typeof(raw.you.rank) == "number"
		you = {
			rank = math.max(1, math.floor(num(raw.you.rank, 0))),
			userId = player.UserId,
			name = "You",
			value = math.max(0, math.floor(num(raw.you.value, 0))),
		}
	end
	return {
		period = p,
		stat = s,
		week = if typeof(raw.week) == "string" then raw.week else "",
		rows = rows,
		you = you,
		youRanked = ranked,
		scanned = math.max(1, math.floor(num(raw.scanned, 100))),
		ok = raw.ok ~= false,
		at = os.clock(),
	}
end

local function onData(raw: any)
	local board = parse(raw)
	if board == nil then
		return
	end
	boards[keyOf(board.period, board.stat)] = board
	local r = refs
	if r and r.modal:isOpen() and board.period == period and board.stat == stat then
		render(r)
	end
end

----------------------------------------------------------------------------------------------------
-- Build

local function build(): Refs
	local modal = Kit.modal("Leaderboards", { title = "LEADERBOARDS", size = MODAL_SIZE })
	local body = modal.body

	Kit.text(body, "COMPETE  ·  CLIMB  ·  REPRESENT BLACKLINE", UDim2.new(1, -(TOGGLE_W * 2 + 16), 0, 14), UDim2.fromOffset(2, 6), nil, {
		name = "Tagline",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local caption = Kit.text(body, "", UDim2.new(1, -(TOGGLE_W * 2 + 16), 0, 14), UDim2.fromOffset(2, 22), nil, {
		name = "Period",
		font = FONTS.Bold,
		textSize = 11,
		color = COLORS.Text,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local weekly = Kit.button(body, "WEEKLY", {
		name = "Weekly",
		size = UDim2.fromOffset(TOGGLE_W, CONTROL_H),
		position = UDim2.new(1, -(TOGGLE_W + 6), 0, 0),
		anchor = Vector2.new(1, 0),
		textSize = 14,
	})
	local allTime = Kit.button(body, "ALL-TIME", {
		name = "AllTime",
		size = UDim2.fromOffset(TOGGLE_W, CONTROL_H),
		position = UDim2.fromScale(1, 0),
		anchor = Vector2.new(1, 0),
		textSize = 14,
	})
	weekly.Activated:Connect(function()
		choose("Weekly", nil)
	end)
	allTime.Activated:Connect(function()
		choose("AllTime", nil)
	end)

	local tabs: { [Stat]: Button } = {}
	local tabW = (BODY.X - 12) / 3
	for index, s in { "Wins", "Eliminations", "Captures" } :: { Stat } do
		local button = Kit.button(body, STAT_LABELS[s], {
			name = s,
			icon = STAT_ICONS[s],
			size = UDim2.fromOffset(tabW, CONTROL_H),
			position = UDim2.fromOffset((index - 1) * (tabW + 6), TABS_Y),
			textSize = 14,
		})
		button.Activated:Connect(function()
			choose(nil, s)
		end)
		tabs[s] = button
	end

	-- Table header and rows.
	Kit.text(body, "#", UDim2.fromOffset(RANK_W, HEADER_H), UDim2.fromOffset(RANK_X, TABLE_Y), nil, {
		name = "RankHeader",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
	})
	Kit.text(body, "PLAYER", UDim2.fromOffset(160, HEADER_H), UDim2.fromOffset(NAME_X, TABLE_Y), nil, {
		name = "PlayerHeader",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
	})
	local valueHeader = Kit.text(body, "WINS", UDim2.fromOffset(VALUE_W, HEADER_H), UDim2.new(1, -10, 0, TABLE_Y), Vector2.new(1, 0), {
		name = "ValueHeader",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Right,
	})
	local listTop = TABLE_Y + HEADER_H + 2
	local listH = BODY.Y - listTop - YOU_H - 6
	local list: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Rows",
		Size = UDim2.new(1, 0, 0, listH),
		Position = UDim2.fromOffset(0, listTop),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = COLORS.Border,
		ScrollBarImageTransparency = 0.4,
		ZIndex = 1,
	}, body)
	Kit.list(list, Enum.FillDirection.Vertical, 0)
	local status = Kit.text(body, "LOADING...", UDim2.new(1, 0, 0, 20), UDim2.new(0.5, 0, 0, listTop + listH / 2), Vector2.new(0.5, 0.5), {
		name = "Status",
		font = FONTS.Heavy,
		textSize = 13,
		color = COLORS.Muted,
	})

	-- Your row, pinned.
	local you = Kit.panel(body, UDim2.new(1, 0, 0, YOU_H), UDim2.new(0, 0, 1, 0), Vector2.new(0, 1), {
		name = "You",
		style = "fill",
		color = COLORS.OrangeDim,
		transparency = 0.2,
		sliceScale = 0.5,
		outline = COLORS.Orange,
	})
	local youRank = rankBadge(you, nil, YOU_H)
	avatar(you, player.UserId)
	Kit.text(you, "You", UDim2.new(1, -(NAME_X + VALUE_W + 8), 1, 0), UDim2.fromOffset(NAME_X, 0), nil, {
		name = "Name",
		font = FONTS.Heavy,
		textSize = 15,
		alignX = Enum.TextXAlignment.Left,
	})
	local youValue = Kit.text(you, "-", UDim2.new(0, VALUE_W, 1, 0), UDim2.new(1, -10, 0, 0), Vector2.new(1, 0), {
		name = "Value",
		font = FONTS.Heavy,
		textSize = 16,
		alignX = Enum.TextXAlignment.Right,
	})

	modal.Opened:Connect(function()
		local r = refs
		if r then
			render(r)
		end
	end)

	return {
		modal = modal,
		weekly = weekly,
		allTime = allTime,
		tabs = tabs,
		valueHeader = valueHeader,
		list = list,
		status = status,
		you = you,
		youRank = youRank,
		youValue = youValue,
		caption = caption,
	}
end

local function ensureBuilt(): Refs
	local existing = refs
	if existing then
		return existing
	end
	if not listening then
		listening = true
		Net.event("LeaderboardData").OnClientEvent:Connect(onData)
	end
	local created = build()
	refs = created
	return created
end

----------------------------------------------------------------------------------------------------
-- Public

--- Opens the leaderboards (optionally on a period "Weekly" | "AllTime" and a stat).
function LeaderboardsScreen.open(p: string?, s: string?)
	local r = ensureBuilt()
	if p == "Weekly" then
		period = "Weekly"
	elseif p == "AllTime" then
		period = "AllTime"
	end
	if s == "Wins" then
		stat = "Wins"
	elseif s == "Eliminations" then
		stat = "Eliminations"
	elseif s == "Captures" then
		stat = "Captures"
	end
	render(r)
	r.modal:open()
	request()
end

function LeaderboardsScreen.close()
	local r = refs
	if r then
		r.modal:close()
	end
end

function LeaderboardsScreen.isOpen(): boolean
	local r = refs
	return r ~= nil and r.modal:isOpen()
end

return LeaderboardsScreen
