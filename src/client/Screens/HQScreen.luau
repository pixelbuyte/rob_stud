--!strict
-- HQ (docs/blackline/FLOW_SPEC.md, "Client screens" 2): the lobby overlay while the player walks
-- around HQ with the normal Roblox controls. Laid out around the default touch controls (thumbstick
-- bottom left, jump bottom right) and the Roblox buttons (top left):
--   * top right: Credits and Level chips (Credits / Level / XP attributes from DataService);
--   * right column: the DEPLOY panel (mode label, queue status, FIND MATCH) and LOADOUT, OPERATORS,
--     SETTINGS, then the oxygen tier line (UI/OxygenProgress);
--   * left column: SHOP (with DESIGN SHOP beside it: Screens/DesignShopScreen, required on use) and
--     DAILY SUPPLIES side buttons (DailyReadyAt drives the caption) and
--     LEADERBOARDS (Screens/LeaderboardsScreen, required on use) with CAREER beside it
--     (Screens/CareerScreen, required on use).
-- While a session is running and can still be joined (its team pick, or a live match with room),
-- FIND MATCH joins it straight away (SessionSystem puts the player in the team picker); the status
-- line says so.
-- FIND MATCH fires QueueJoin; while the player's FlowState is "Queued" the panel shows
-- "SEARCHING mm:ss" (from QueuedAt), "x/y PLAYERS" (QueueCount / QueueNeeded) and CANCEL
-- (QueueLeave). Both buttons wait for the server's answer (FlowState) and re-enable after a few
-- seconds if none arrives. While a short queue waits for its solo start (State QueueSoloAt), the
-- mode line under DEPLOY reads "STARTING WITH BOTS IN 6s" (orange).
-- Openers shared with FlowController: HQScreen.openShop(tab), HQScreen.openLoadout(returnTo) and
-- HQScreen.focusDeploy() (the command table's Deploy prompt); HQScreen.openDesignShop().

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local Kit = require(script.Parent.Parent.UI.Kit)
local SettingsScreen = require(script.Parent.SettingsScreen)
local OperatorsScreen = require(script.Parent.OperatorsScreen)
local OxygenProgress = require(script.Parent.Parent.UI.OxygenProgress)

local player = Players.LocalPlayer
local Colors = Kit.Colors
local Fonts = Kit.Fonts

local HQScreen = {}

-- Layout (base pixels before Kit scale).
local EDGE = 12 -- screen-edge margin, real pixels
local CHIP = Vector2.new(132, 40)
local CHIP_GAP = 8
local COLUMN_WIDTH = 232
local DEPLOY_HEIGHT = 128
local COLUMN_GAP = 8
local ROW_GAP = 6
local BUTTON_HEIGHT = 44
local RIGHT_HOLDER = Vector2.new(CHIP.X * 2 + CHIP_GAP, CHIP.Y + COLUMN_GAP + DEPLOY_HEIGHT + COLUMN_GAP + BUTTON_HEIGHT * 2 + ROW_GAP)
local LEFT_WIDTH = 156
local LEFT_HOLDER = Vector2.new(LEFT_WIDTH, 30 + 8 + 48 + 8 + 56 + 8 + BUTTON_HEIGHT)
local DISPLAY_ORDER = 8
-- Behaviour.
local MODE_LABEL = "TEAM DEATHMATCH / CORE - MAP VOTE"
local REQUEST_TIMEOUT = 3 -- seconds a FIND MATCH / CANCEL waits for the server before re-enabling
local PULSE_SECONDS = 1.6 -- how long the DEPLOY panel stays outlined after the Deploy prompt
local TICK_SECONDS = 0.5

type Refs = {
	gui: ScreenGui,
	credits: TextLabel,
	level: TextLabel,
	xp: TextLabel,
	deploy: Frame,
	mode: TextLabel,
	status: TextLabel,
	searching: Kit.Timer,
	findMatch: Kit.Button,
	queuedRow: Frame,
	players: TextLabel,
	busy: TextLabel,
	cancel: Kit.Button,
	daily: Kit.Button,
	dailyCaption: TextLabel,
}

local refs: Refs? = nil
local open = false
local joinSentAt: number? = nil
local leaveSentAt: number? = nil
local pulseToken = 0
local tickConn: RBXScriptConnection? = nil

----------------------------------------------------------------------------------------------------
-- Helpers

local function commas(value: number): string
	local digits = tostring(math.floor(math.max(0, value)))
	local grouped = string.reverse((string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")))
	if string.sub(grouped, 1, 1) == "," then
		grouped = string.sub(grouped, 2)
	end
	return grouped
end

local function numberAttr(instance: Instance, name: string): number?
	local value = instance:GetAttribute(name)
	if typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return nil
end

local function stateNumber(key: State.Key, fallback: number): number
	local value = State.get(key)
	if typeof(value) == "number" and value == value then
		return value
	end
	return fallback
end

-- Requires a module some other agent owns, without letting a missing or broken file break HQ.
local function lazyModule(folder: Instance?, name: string): any
	if folder == nil then
		return nil
	end
	local module = folder:FindFirstChild(name)
	if module == nil or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok then
		return result
	end
	warn(string.format("[HQ] %s failed to load: %s", name, tostring(result)))
	return nil
end

local function pending(sentAt: number?): boolean
	return sentAt ~= nil and os.clock() - sentAt < REQUEST_TIMEOUT
end

----------------------------------------------------------------------------------------------------
-- Openers (also used by FlowController)

--- Opens the shop on a tab ("Shop" | "Daily") through ShopScreen.open(tab).
function HQScreen.openShop(tab: string)
	if tab == "Shop" then
		local featured = lazyModule(script.Parent, "FeaturedScreen")
		if featured and typeof(featured.open) == "function" then
			featured.open()
			return
		end
	end
	local shop = lazyModule(script.Parent, "ShopScreen")
	if shop and typeof(shop.open) == "function" then
		shop.open(tab)
	else
		Kit.toast("THE SHOP IS NOT AVAILABLE YET", { tone = "muted" })
	end
end

--- Opens the Design Shop (real Roblox catalog items) through DesignShopScreen.open().
function HQScreen.openDesignShop()
	local screen = lazyModule(script.Parent, "DesignShopScreen")
	if screen and typeof(screen.open) == "function" then
		screen.open()
	else
		Kit.toast("THE DESIGN SHOP IS NOT AVAILABLE YET", { tone = "muted" })
	end
end

--- Opens the leaderboards through LeaderboardsScreen.open().
function HQScreen.openLeaderboards()
	local screen = lazyModule(script.Parent, "LeaderboardsScreen")
	if screen and typeof(screen.open) == "function" then
		screen.open()
	else
		Kit.toast("LEADERBOARDS ARE NOT AVAILABLE YET", { tone = "muted" })
	end
end

--- Opens the career screen through CareerScreen.open().
function HQScreen.openCareer()
	local screen = lazyModule(script.Parent, "CareerScreen")
	if screen and typeof(screen.open) == "function" then
		screen.open()
	else
		Kit.toast("CAREER IS NOT AVAILABLE YET", { tone = "muted" })
	end
end

--- Opens the loadout editor through LoadoutController.open(returnTo).
function HQScreen.openLoadout(returnTo: string?)
	local loadout = lazyModule(script.Parent.Parent:FindFirstChild("Controllers"), "LoadoutController")
	if loadout and typeof(loadout.open) == "function" then
		loadout.open(returnTo)
	else
		Kit.toast("LOADOUT IS NOT AVAILABLE YET", { tone = "muted" })
	end
end

----------------------------------------------------------------------------------------------------
-- Refresh

local function refreshProfile()
	local r = refs
	if r == nil then
		return
	end
	local credits = numberAttr(player, "Credits")
	r.credits.Text = if credits then commas(credits) else "--"
	local level = numberAttr(player, "Level")
	r.level.Text = if level then string.format("LVL %d", math.floor(level)) else "LVL --"
	local xp = numberAttr(player, "XP")
	r.xp.Text = if xp then commas(xp) .. " XP" else "LEVEL"
end

local function refreshDaily()
	local r = refs
	if r == nil then
		return
	end
	local readyAt = numberAttr(player, "DailyReadyAt")
	if readyAt == nil then
		r.dailyCaption.Text = "CREDITS EVERY DAY"
		r.dailyCaption.TextColor3 = Colors.Muted
		return
	end
	local left = readyAt - workspace:GetServerTimeNow()
	if left <= 0 then
		r.dailyCaption.Text = "READY TO CLAIM"
		r.dailyCaption.TextColor3 = Colors.Good
		return
	end
	local seconds = math.ceil(left)
	local hours = seconds // 3600
	local minutes = (seconds % 3600) // 60
	r.dailyCaption.Text = if hours > 0
		then string.format("NEXT IN %dH %02dM", hours, minutes)
		else string.format("NEXT IN %02d:%02d", minutes, seconds % 60)
	r.dailyCaption.TextColor3 = Colors.Muted
end

-- A running session that FIND MATCH would join right now (team pick, or a live match with room).
local function joinable(): boolean
	local phase = State.get("SessionPhase")
	local roomy = stateNumber("TeamCountTeal", 0) + stateNumber("TeamCountAmber", 0) < Config.Match.MaxPlayers
	if phase == "Briefing" then
		return roomy
	elseif phase == "Match" then
		local matchPhase = State.get("Phase")
		return roomy and (matchPhase == "PreMatch" or matchPhase == "Active" or matchPhase == "SuddenDeath")
	end
	return false
end

-- Solo start (SessionSystem; Config.Session): whole seconds until a short queue starts with bots,
-- or nil when none is pending. QueueSoloAt is a server time; 0 means none.
local function soloSecondsLeft(): number?
	local value = (State.get :: any)("QueueSoloAt")
	if typeof(value) ~= "number" or value ~= value or value <= 0 or value == math.huge then
		return nil
	end
	return math.max(0, math.ceil(value - workspace:GetServerTimeNow()))
end

local function refreshQueue()
	local r = refs
	if r == nil then
		return
	end
	local queued = player:GetAttribute("FlowState") == "Queued"
	local count = math.max(0, math.floor(stateNumber("QueueCount", 0)))
	local needed = math.max(1, math.floor(stateNumber("QueueNeeded", Config.Match.MinPlayers)))
	local phase = State.get("SessionPhase")
	local busy = typeof(phase) == "string" and phase ~= "Idle"
	local playersText = string.format("%d/%d PLAYERS", count, needed)

	if queued then
		joinSentAt = nil
		r.status.Visible = false
		r.searching.label.Visible = true
		r.searching:setDeadline(numberAttr(player, "QueuedAt") or workspace:GetServerTimeNow())
		r.findMatch.root.Visible = false
		r.queuedRow.Visible = true
		r.players.Text = playersText
		r.busy.Text = if busy then "MATCH IN PROGRESS" else "WAITING FOR PLAYERS"
		-- The mode line turns into the solo-start countdown.
		local soloLeft = if busy then nil else soloSecondsLeft()
		if soloLeft then
			r.mode.Text = if soloLeft > 0 then string.format("STARTING WITH BOTS IN %ds", soloLeft) else "STARTING WITH BOTS..."
			r.mode.TextColor3 = Colors.Orange
		else
			r.mode.Text = MODE_LABEL
			r.mode.TextColor3 = Colors.Muted
		end
		local leaving = pending(leaveSentAt)
		r.cancel:setEnabled(not leaving)
		r.cancel:setLabel(if leaving then "..." else "CANCEL")
	else
		leaveSentAt = nil
		r.mode.Text = MODE_LABEL
		r.mode.TextColor3 = Colors.Muted
		r.searching:setDeadline(nil)
		r.searching.label.Visible = false
		r.status.Visible = true
		r.status.Text = if busy and joinable() then "MATCH LIVE - FIND MATCH TO JOIN"
			elseif busy then "MATCH IN PROGRESS - JOIN THE NEXT ONE"
			else playersText .. " IN QUEUE"
		r.queuedRow.Visible = false
		r.findMatch.root.Visible = true
		local joining = pending(joinSentAt)
		r.findMatch:setEnabled(not joining)
		r.findMatch:setLabel(if joining then "JOINING..." else "FIND MATCH")
	end
end

local function refreshAll()
	refreshProfile()
	refreshDaily()
	refreshQueue()
end

----------------------------------------------------------------------------------------------------
-- Actions

local function findMatch()
	if player:GetAttribute("FlowState") ~= "HQ" or pending(joinSentAt) then
		return
	end
	joinSentAt = os.clock()
	Net.event("QueueJoin"):FireServer()
	refreshQueue()
end

local function cancelQueue()
	if player:GetAttribute("FlowState") ~= "Queued" or pending(leaveSentAt) then
		return
	end
	leaveSentAt = os.clock()
	Net.event("QueueLeave"):FireServer()
	refreshQueue()
end

----------------------------------------------------------------------------------------------------
-- Build

local function chip(parent: Instance, name: string, order: number, withIcon: boolean): (TextLabel, TextLabel)
	local frame = Kit.panel(parent, UDim2.fromOffset(CHIP.X, CHIP.Y), UDim2.new(), nil, {
		name = name,
		layoutOrder = order,
	})
	local textLeft = 12
	if withIcon then
		textLeft = 40
		if Kit.Images.Diamond ~= "" then
			Kit.new("ImageLabel", {
				Name = "Icon",
				Size = UDim2.fromOffset(20, 20),
				Position = UDim2.new(0, 12, 0.5, 0),
				AnchorPoint = Vector2.new(0, 0.5),
				BackgroundTransparency = 1,
				Image = Kit.Images.Diamond,
				ImageColor3 = Colors.Text,
				ScaleType = Enum.ScaleType.Fit,
				ZIndex = 1,
			}, frame)
		else
			Kit.new("Frame", {
				Name = "Icon",
				Size = UDim2.fromOffset(13, 13),
				Position = UDim2.new(0, 22, 0.5, 0),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Rotation = 45,
				BackgroundColor3 = Colors.Text,
				BorderSizePixel = 0,
				ZIndex = 1,
			}, frame)
		end
	end
	local value = Kit.text(frame, "--", UDim2.new(1, -(textLeft + 8), 0, 20), UDim2.fromOffset(textLeft, 3), nil, {
		name = "Value",
		font = Fonts.Heavy,
		textSize = 17,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local caption = Kit.text(frame, "", UDim2.new(1, -(textLeft + 8), 0, 12), UDim2.fromOffset(textLeft, 23), nil, {
		name = "Caption",
		font = Fonts.Bold,
		textSize = 10,
		color = Colors.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	return value, caption
end

local function buildDeploy(parent: Instance): (Frame, TextLabel, TextLabel, Kit.Timer, Kit.Button, Frame, TextLabel, TextLabel, Kit.Button)
	local deploy = Kit.panel(parent, UDim2.fromOffset(COLUMN_WIDTH, DEPLOY_HEIGHT), UDim2.new(), nil, {
		name = "Deploy",
		layoutOrder = 2,
	})
	Kit.slash(deploy, { size = UDim2.fromOffset(20, 20), position = UDim2.fromOffset(10, 18), anchor = Vector2.new(0, 0.5) })
	Kit.text(deploy, "DEPLOY", UDim2.new(1, -46, 0, 20), UDim2.fromOffset(36, 18), Vector2.new(0, 0.5), {
		name = "Title",
		font = Fonts.Heavy,
		textSize = 17,
		alignX = Enum.TextXAlignment.Left,
	})
	-- Also the solo-start countdown line while Queued ("STARTING WITH BOTS IN 6s"; refreshQueue).
	local mode = Kit.text(deploy, MODE_LABEL, UDim2.new(1, -24, 0, 14), UDim2.fromOffset(12, 32), nil, {
		name = "Mode",
		font = Fonts.Bold,
		textSize = 11,
		color = Colors.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local status = Kit.text(deploy, "", UDim2.new(1, -24, 0, 18), UDim2.fromOffset(12, 50), nil, {
		name = "Status",
		font = Fonts.Bold,
		textSize = 12,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local searching = Kit.timer(deploy, UDim2.new(1, -24, 0, 18), UDim2.fromOffset(12, 50), nil, {
		name = "Searching",
		prefix = "SEARCHING ",
		countUp = true,
		textSize = 15,
		alignX = Enum.TextXAlignment.Left,
	})
	searching.label.Visible = false

	local find = Kit.button(deploy, "FIND MATCH", {
		name = "FindMatch",
		variant = "primary",
		size = UDim2.new(1, -20, 0, BUTTON_HEIGHT),
		position = UDim2.new(0.5, 0, 1, -10),
		anchor = Vector2.new(0.5, 1),
		textSize = 18,
	})
	find.Activated:Connect(findMatch)

	local queuedRow: Frame = Kit.new("Frame", {
		Name = "Queued",
		Size = UDim2.new(1, -20, 0, BUTTON_HEIGHT),
		Position = UDim2.new(0.5, 0, 1, -10),
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 1,
	}, deploy)
	local players = Kit.text(queuedRow, "", UDim2.new(1, -104, 0, 20), UDim2.fromOffset(2, 2), nil, {
		name = "Players",
		font = Fonts.Heavy,
		textSize = 15,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local busy = Kit.text(queuedRow, "", UDim2.new(1, -104, 0, 14), UDim2.fromOffset(2, 24), nil, {
		name = "Note",
		font = Fonts.Bold,
		textSize = 10,
		color = Colors.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local cancel = Kit.button(queuedRow, "CANCEL", {
		name = "Cancel",
		size = UDim2.fromOffset(96, BUTTON_HEIGHT),
		position = UDim2.fromScale(1, 0),
		anchor = Vector2.new(1, 0),
		textSize = 15,
	})
	cancel.Activated:Connect(cancelQueue)
	return deploy, mode, status, searching, find, queuedRow, players, busy, cancel
end

local function build(): Refs
	local gui = Kit.screen("BlacklineHQ", DISPLAY_ORDER)
	gui.Enabled = false
	-- Share the top row with the Roblox buttons (they sit top left; our chips sit top right).
	gui.IgnoreGuiInset = true

	-- Right side: chips on top, the deploy panel and the menu buttons under them.
	local right: Frame = Kit.new("Frame", {
		Name = "Right",
		Size = UDim2.fromOffset(RIGHT_HOLDER.X, RIGHT_HOLDER.Y),
		Position = UDim2.new(1, -EDGE, 0, EDGE),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundTransparency = 1,
	}, gui)
	Kit.scale(right)
	Kit.list(right, Enum.FillDirection.Vertical, COLUMN_GAP, Enum.HorizontalAlignment.Right)

	local topBar: Frame = Kit.new("Frame", {
		Name = "TopBar",
		Size = UDim2.fromOffset(RIGHT_HOLDER.X, CHIP.Y),
		BackgroundTransparency = 1,
		LayoutOrder = 1,
	}, right)
	Kit.list(topBar, Enum.FillDirection.Horizontal, CHIP_GAP, Enum.HorizontalAlignment.Right)
	local credits, creditsCaption = chip(topBar, "Credits", 1, true)
	creditsCaption.Text = "CREDITS"
	local level, xp = chip(topBar, "Level", 2, false)

	local deploy, mode, status, searching, find, queuedRow, players, busy, cancel = buildDeploy(right)

	local menu: Frame = Kit.new("Frame", {
		Name = "Menu",
		Size = UDim2.fromOffset(COLUMN_WIDTH, BUTTON_HEIGHT * 2 + ROW_GAP),
		BackgroundTransparency = 1,
		LayoutOrder = 3,
	}, right)
	local loadout = Kit.button(menu, "LOADOUT", {
		name = "Loadout",
		textSize = 13,
		size = UDim2.new(.5, -ROW_GAP / 2, 0, BUTTON_HEIGHT),
	})
	local guide = Kit.button(menu, "FIELD GUIDE", {
		name = "FieldGuide",
		textSize = 13,
		size = UDim2.new(.5, -ROW_GAP / 2, 0, BUTTON_HEIGHT),
		position = UDim2.new(.5, ROW_GAP / 2, 0, 0),
	})
	guide.Activated:Connect(function()
		require(script.Parent.FieldGuide).open()
	end)
	loadout.Activated:Connect(function()
		HQScreen.openLoadout("HQ")
	end)
	local operators = Kit.button(menu, "OPERATORS", {
		name = "Operators",
		size = UDim2.new(0.5, -ROW_GAP / 2, 0, BUTTON_HEIGHT),
		position = UDim2.fromOffset(0, BUTTON_HEIGHT + ROW_GAP),
		textSize = 13, -- a half-width button: "OPERATORS" must fit inside the 10 px label padding
	})
	operators.Activated:Connect(OperatorsScreen.open)
	local settings = Kit.button(menu, "SETTINGS", {
		name = "Settings",
		size = UDim2.new(0.5, -ROW_GAP / 2, 0, BUTTON_HEIGHT),
		position = UDim2.new(1, 0, 0, BUTTON_HEIGHT + ROW_GAP),
		anchor = Vector2.new(1, 0),
		textSize = 13,
	})
	settings.Activated:Connect(SettingsScreen.open)
	-- Oxygen tier progress under the menu (UI/OxygenProgress, docs/blackline/SWIMMING.md).
	OxygenProgress.mount(right, 4)

	-- Left side: wordmark, SHOP and DAILY SUPPLIES.
	local left: Frame = Kit.new("Frame", {
		Name = "Left",
		Size = UDim2.fromOffset(LEFT_HOLDER.X, LEFT_HOLDER.Y),
		Position = UDim2.new(0, EDGE, 0.5, -34), -- clear of the touch thumbstick (bottom left)
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundTransparency = 1,
	}, gui)
	Kit.scale(left)
	Kit.list(left, Enum.FillDirection.Vertical, 8)
	Kit.text(left, 'BLACKLINE <font color="#FF7A1A">///</font>  <font color="#969CA8">HQ</font>', UDim2.new(1, 0, 0, 30), UDim2.new(), nil, {
		name = "Wordmark",
		font = Fonts.Heavy,
		textSize = 20,
		rich = true,
		alignX = Enum.TextXAlignment.Left,
		layoutOrder = 1,
	})
	-- SHOP keeps the column width; DESIGN SHOP sits next to it (Screens/DesignShopScreen), the way
	-- CAREER sits next to LEADERBOARDS, so the column stays clear of the touch thumbstick.
	local shopRow: Frame = Kit.new("Frame", {
		Name = "ShopRow",
		Size = UDim2.new(1, 0, 0, 48),
		BackgroundTransparency = 1,
		LayoutOrder = 2,
	}, left)
	local shop = Kit.button(shopRow, "SHOP  /  FEATURED", {
		name = "Shop",
		size = UDim2.new(1, 0, 0, 48),
	})
	shop.Activated:Connect(function()
		HQScreen.openShop("Shop")
	end)
	local designShop = Kit.button(shopRow, "DESIGN SHOP", {
		name = "DesignShop",
		size = UDim2.fromOffset(112, 48),
		position = UDim2.new(1, ROW_GAP, 0, 0),
		textSize = 13,
	})
	designShop.Activated:Connect(HQScreen.openDesignShop)
	local daily = Kit.button(left, "DAILY SUPPLIES", {
		name = "Daily",
		size = UDim2.new(1, 0, 0, 56),
		textSize = 15,
		layoutOrder = 3,
	})
	daily.Activated:Connect(function()
		HQScreen.openShop("Daily")
	end)
	-- LEADERBOARDS keeps the column width; CAREER sits next to it (Screens/CareerScreen).
	local boardsRow: Frame = Kit.new("Frame", {
		Name = "BoardsRow",
		Size = UDim2.new(1, 0, 0, BUTTON_HEIGHT),
		BackgroundTransparency = 1,
		LayoutOrder = 4,
	}, left)
	local boards = Kit.button(boardsRow, "LEADERBOARDS", {
		name = "Leaderboards",
		icon = "up",
		size = UDim2.new(1, 0, 0, BUTTON_HEIGHT),
		textSize = 13,
	})
	boards.Activated:Connect(HQScreen.openLeaderboards)
	local career = Kit.button(boardsRow, "CAREER", {
		name = "Career",
		size = UDim2.fromOffset(96, BUTTON_HEIGHT),
		position = UDim2.new(1, ROW_GAP, 0, 0),
		textSize = 13,
	})
	career.Activated:Connect(HQScreen.openCareer)
	-- Lift the label and put the status caption under it.
	local content = daily.root:FindFirstChild("Content")
	if content and content:IsA("GuiObject") then
		content.Size = UDim2.new(1, 0, 1, -16)
	end
	local dailyCaption = Kit.text(daily.root, "", UDim2.new(1, -16, 0, 12), UDim2.new(0.5, 0, 1, -9), Vector2.new(0.5, 1), {
		name = "Caption",
		font = Fonts.Bold,
		textSize = 10,
		color = Colors.Muted,
		truncate = true,
	})

	-- Keep the panel current: profile mirror, queue, session phase.
	local watched: { [string]: boolean } = {
		Credits = true,
		Level = true,
		XP = true,
		FlowState = true,
		QueuedAt = true,
		DailyReadyAt = true,
	}
	player.AttributeChanged:Connect(function(name: string)
		if watched[name] and open then
			refreshAll()
		end
	end)
	for _, key in { "QueueCount", "QueueNeeded", "SessionPhase", "Phase", "TeamCountTeal", "TeamCountAmber" } :: { State.Key } do
		State.changed(key, function()
			if open then
				refreshQueue()
			end
		end)
	end

	return {
		gui = gui,
		credits = credits,
		level = level,
		xp = xp,
		deploy = deploy,
		mode = mode,
		status = status,
		searching = searching,
		findMatch = find,
		queuedRow = queuedRow,
		players = players,
		busy = busy,
		cancel = cancel,
		daily = daily,
		dailyCaption = dailyCaption,
	}
end

local function ensure(): Refs
	local existing = refs
	if existing then
		return existing
	end
	local created = build()
	refs = created
	return created
end

----------------------------------------------------------------------------------------------------
-- Screen interface

function HQScreen.show()
	local r = ensure()
	if not open then
		open = true
		r.gui.Enabled = true
		local accumulated = 0
		tickConn = RunService.Heartbeat:Connect(function(dt: number)
			accumulated += dt
			if accumulated >= TICK_SECONDS then
				accumulated = 0
				refreshDaily()
				-- Re-enables FIND MATCH / CANCEL if the server never answered; ticks the solo countdown.
				if joinSentAt or leaveSentAt or player:GetAttribute("FlowState") == "Queued" then
					refreshQueue()
				end
			end
		end)
	end
	refreshAll()
end

function HQScreen.hide()
	local r = refs
	open = false
	joinSentAt = nil
	leaveSentAt = nil
	local conn = tickConn
	tickConn = nil
	if conn then
		conn:Disconnect()
	end
	if r then
		r.gui.Enabled = false
		r.searching:setDeadline(nil)
		Kit.setOutline(r.deploy, nil)
	end
end

function HQScreen.isOpen(): boolean
	return open
end

--- The command table's Deploy prompt: closes any open panel and outlines the DEPLOY panel so the
--- player sees where FIND MATCH (or CANCEL) is. Gamepads get the button selected.
function HQScreen.focusDeploy()
	if not open then
		return
	end
	local r = ensure()
	Kit.closeAll()
	refreshQueue()
	pulseToken += 1
	local token = pulseToken
	Kit.setOutline(r.deploy, Colors.Orange)
	task.delay(PULSE_SECONDS, function()
		if token == pulseToken then
			Kit.setOutline(r.deploy, nil)
		end
	end)
	if UserInputService.GamepadEnabled then
		local target = if r.queuedRow.Visible then r.cancel.root else r.findMatch.root
		pcall(function()
			GuiService.SelectedObject = target
		end)
	end
end

return HQScreen
