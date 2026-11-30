--!strict
-- BLACKLINE map vote screen (docs/blackline/FLOW_SPEC.md, "Vote").
-- One large Kit.mapCard per offered map: the real thumbnail (Config.Maps), name, short description
-- and a live vote count. The header shows the mode, the countdown and how many players have voted.
-- Tapping, clicking or gamepad-selecting a card asks the server to count that vote; it can be
-- changed until the deadline. The card the server actually counted (Player attribute
-- "CrosswireVote") gets the orange outline and the YOUR VOTE check, so a change of vote moves the
-- highlight off the old card and onto the new one. When voting closes the winner is revealed:
-- "NEXT MAP <name>", the winner outlined and the other cards faded.
--
-- Everything shown comes from VoteSystem's attributes on ReplicatedStorage.CrosswireState
-- (VoteOpen, VoteRound, VoteEndsAt, VoteOptions, VoteCounts, VoteWinner); this module decides
-- nothing. FlowController shows and hides it:
--   VoteController.show()            opens the screen (rebuilds the cards if the vote changed)
--   VoteController.hide(immediate?)  closes it; while the winner reveal is playing the close waits
--                                    until the reveal has had Config.Vote.RevealSeconds, unless
--                                    `immediate` is true
--   VoteController.isOpen()          true while shown and not already on its way out
-- It also follows the local player's FlowState by itself (FlowController routes it too, as the
-- fallback for a missing Screens/VoteScreen; both paths are idempotent): shown while "Voting", closed on leaving it
-- (after the reveal when the next state is "Briefing"). Before the session flow exists (no
-- FlowState attribute) the screen opens whenever a vote is open, so the old post-match vote works.

local GuiService = game:GetService("GuiService")
local HttpService = game:GetService("HttpService")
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

type MapCard = Kit.MapCard
type Timer = Kit.Timer
type MapInfo = { DisplayName: string, Description: string, Objective: string, Thumbnail: string }

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local VoteController = {}

local VOTE_ATTR = "CrosswireVote"
-- Client pacing sits a little above the server's per-player cooldown so jitter never makes the
-- server drop a pick the client already shows.
local CAST_GAP = Config.Vote.CastCooldown * 1.5
local PENDING_SECONDS = 1 -- a sent pick shows this long before the server's answer is trusted
local REVEAL_SECONDS = Config.Vote.RevealSeconds
local REFRESH_HZ = 4 -- voted count, pending expiry and the reveal outline while shown
local WINNER_GRACE = 0.6 -- a close that arrives before VoteWinner waits this long for the reveal

-- Base layout (pixels before Kit scaling; the canvas fits a 667x375 phone).
local CANVAS = Vector2.new(640, 340)
local EDGE = 14
local HEADER_H = 58
local CARD_TOP = 66
local CARD_MAX = Vector2.new(198, 236)
local CARD_GAP = 12
local DISPLAY_ORDER = 20 -- above the HQ screen and the briefing (18/19), under Kit modals (30)
local MOUSE_STEP = "BlacklineVoteMouse"

type Option = { id: string, name: string, mode: string, desc: string, image: string }
type Entry = { option: Option, card: MapCard, disconnect: () -> () }
type Refs = {
	gui: ScreenGui,
	window: Frame,
	title: TextLabel,
	mode: TextLabel,
	timer: Timer,
	voted: TextLabel,
	cards: Frame,
	status: TextLabel,
	hint: TextLabel,
	unlock: TextButton,
}

local refs: Refs? = nil
local entries: { Entry } = {}
local builtOptions = "" -- "<VoteRound>|<VoteOptions>" the cards were built from
local tally: { number } = {}
local shown = false
local pendingHide = false
local autoShown = false -- opened by the no-FlowController fallback
local mouseBound = false
local pendingId: string? = nil
local pendingAt = 0
local lastSend = -math.huge
local queuedId: string? = nil -- a pick tapped inside CAST_GAP, sent when the gap ends
local revealWinner = ""
local revealAt = 0
local refreshAccum = 0
local hideSeq = 0 -- invalidates older delayed closes

-- Replicated state ------------------------------------------------------------------------------

local function decodeOptions(raw: any): { Option }
	local list: { Option } = {}
	if typeof(raw) ~= "string" or raw == "" then
		return list
	end
	local ok, data = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	if not ok or typeof(data) ~= "table" then
		return list
	end
	for _, entry in data do
		if typeof(entry) == "table" and typeof(entry.id) == "string" and entry.id ~= "" then
			table.insert(list, {
				id = entry.id,
				name = if typeof(entry.name) == "string" then entry.name else entry.id,
				mode = if typeof(entry.mode) == "string" then entry.mode else "TDM",
				desc = if typeof(entry.desc) == "string" then entry.desc else "",
				image = if typeof(entry.image) == "string" then entry.image else "",
			})
		end
	end
	return list
end

local function decodeCounts(raw: any): { number }
	local list: { number } = {}
	if typeof(raw) ~= "string" or raw == "" then
		return list
	end
	local ok, data = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	if ok and typeof(data) == "table" then
		for index, value in data do
			if typeof(index) == "number" and typeof(value) == "number" and value == value then
				list[index] = math.max(0, math.floor(value))
			end
		end
	end
	return list
end

local function votingOpen(): boolean
	return State.get("VoteOpen") == true
end

local function rawOptions(): string
	local raw = State.get("VoteOptions")
	return if typeof(raw) == "string" then raw else ""
end

local function winnerId(): string
	local winner = State.get("VoteWinner")
	return if typeof(winner) == "string" then winner else ""
end

local function modeLabel(mode: string): string
	if mode == "Core" then
		return "CORE CAPTURE"
	elseif mode == "TDM" then
		return "TEAM DEATHMATCH"
	end
	return string.upper(mode)
end

local function mapName(option: Option): string
	local info: MapInfo? = Config.Maps[option.id]
	if info and info.DisplayName ~= "" then
		return info.DisplayName
	end
	return string.upper(option.name)
end

-- The pick to highlight: a just-sent pick for a moment while the server's answer travels back,
-- then what the server counted.
local function myChoice(): string?
	local pending = pendingId
	if pending and os.clock() - pendingAt < PENDING_SECONDS then
		return pending
	end
	local counted = player:GetAttribute(VOTE_ATTR)
	return if typeof(counted) == "string" and counted ~= "" then counted else nil
end

-- Players taking part in this vote: VoteSystem's VoteEligible (the session's players), else
-- everyone whose FlowState is Voting, else (before the session flow exists) everyone on the server.
-- VoteEligible is not in State.Key, so it is read through a widened getter.
local getState: (string) -> any = State.get :: any
local function voterCount(): number
	local eligible = getState("VoteEligible")
	if typeof(eligible) == "number" and eligible == eligible and eligible > 0 then
		return math.floor(eligible)
	end
	local all = Players:GetPlayers()
	local voting = 0
	for _, other in all do
		if other:GetAttribute("FlowState") == "Voting" then
			voting += 1
		end
	end
	return if voting > 0 then voting else #all
end

-- Cards -----------------------------------------------------------------------------------------

local refresh: () -> () -- defined below; card handlers call it
local scheduleHide: (delay: number) -> () -- defined below; refresh extends a pending close with it

local function cast(id: string)
	if not votingOpen() or myChoice() == id then
		queuedId = nil
		return
	end
	local now = os.clock()
	local gap = CAST_GAP - (now - lastSend)
	if gap > 0 then
		-- Too soon after the last send: keep only the newest pick and send it when the gap ends,
		-- so a quick change of mind is never dropped.
		local first = queuedId == nil
		queuedId = id
		if first then
			task.delay(gap, function()
				local queued = queuedId
				queuedId = nil
				if queued then
					cast(queued)
					refresh()
				end
			end)
		end
		return
	end
	queuedId = nil
	lastSend = now
	pendingId = id
	pendingAt = now
	Net.event("VoteCast"):FireServer(id)
end

local function clearCards()
	for _, entry in entries do
		entry.disconnect()
		entry.card:destroy()
	end
	table.clear(entries)
	builtOptions = ""
end

local function popIn(card: MapCard, index: number)
	local found = card.root:FindFirstChild("Press")
	if found == nil or not found:IsA("UIScale") then
		return
	end
	local press = found :: UIScale
	press.Scale = 0.86
	task.delay(0.05 * index, function()
		if press.Parent then
			TweenService:Create(press, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		end
	end)
end

local function rebuild(r: Refs, raw: string, key: string)
	clearCards()
	builtOptions = key
	revealWinner = ""
	pendingId = nil
	queuedId = nil
	local options = decodeOptions(raw)
	local n = #options
	if n == 0 then
		return
	end
	local avail = CANVAS.X - EDGE * 2
	local width = math.min(CARD_MAX.X, math.floor((avail - CARD_GAP * (n - 1)) / n))
	-- A common mode goes in the header; mixed offers keep it on each card only.
	local firstMode = options[1].mode
	local mixed = false
	for _, option in options do
		if option.mode ~= firstMode then
			mixed = true
		end
	end
	r.mode.Text = if mixed then "MIXED MODES  //  PICK A MAP" else modeLabel(firstMode) .. "  //  PICK A MAP"
	for index, option in options do
		local info: MapInfo? = Config.Maps[option.id]
		local card = Kit.mapCard(r.cards, option.id, {
			name = mapName(option),
			description = if option.desc ~= "" then option.desc else nil,
			mode = modeLabel(option.mode),
			size = UDim2.fromOffset(width, CARD_MAX.Y),
			layoutOrder = index,
			votes = 0,
		})
		-- No uploaded thumbnail in Config.Maps: use the server's preview id if it sent one.
		local configThumb = if info then info.Thumbnail else ""
		if configThumb == "" and option.image ~= "" then
			local thumb = card.root:FindFirstChild("Thumbnail")
			if thumb and thumb:IsA("ImageLabel") then
				thumb.Image = option.image
				local placeholder = thumb:FindFirstChild("Placeholder")
				if placeholder and placeholder:IsA("GuiObject") then
					placeholder.Visible = false
				end
			end
		end
		local id = option.id
		local disconnect = card.Activated:Connect(function()
			cast(id)
			refresh()
		end)
		table.insert(entries, { option = option, card = card, disconnect = disconnect })
		popIn(card, index)
	end
end

-- Show / hide -----------------------------------------------------------------------------------

local function freeMouse()
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
end

local function build(): Refs
	local gui = Kit.screen("BlacklineVote", DISPLAY_ORDER)
	gui.Enabled = false
	-- Dims the world and sinks taps; oversized so it also covers the notch and top-bar insets.
	Kit.new("Frame", {
		Name = "Dim",
		Size = UDim2.new(1, 400, 1, 400),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = COLORS.Dim,
		BackgroundTransparency = Kit.Layout.DimTransparency,
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 0,
	}, gui)
	-- Large panel (EQUIPMENT_SPEC.md section 8): most of the screen on desktop, about 92% of a phone.
	local canvas = Kit.canvas(gui, CANVAS, {
		name = "Canvas",
		fill = { width = Config.SessionFlow.PanelFillDesktop, compactWidth = Config.SessionFlow.PanelFillPhone },
	})
	local window = Kit.panel(canvas, UDim2.fromScale(1, 1), UDim2.new(), nil, { name = "Window" })

	Kit.slash(window, { size = UDim2.fromOffset(24, 24), position = UDim2.fromOffset(EDGE, 22), anchor = Vector2.new(0, 0.5) })
	local title = Kit.text(window, "MAP VOTE", UDim2.new(1, -230, 0, 26), UDim2.fromOffset(EDGE + 30, 22), Vector2.new(0, 0.5), {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 22,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
		rich = true,
	})
	local mode = Kit.text(window, "", UDim2.new(1, -230, 0, 14), UDim2.fromOffset(EDGE + 30, 44), Vector2.new(0, 0.5), {
		name = "Mode",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local timer = Kit.timer(window, UDim2.fromOffset(120, 30), UDim2.new(1, -EDGE, 0, 21), Vector2.new(1, 0.5), {
		name = "Countdown",
		textSize = 28,
		alignX = Enum.TextXAlignment.Right,
		warnBelow = 5,
	})
	local voted = Kit.text(window, "", UDim2.fromOffset(180, 14), UDim2.new(1, -EDGE, 0, 44), Vector2.new(1, 0.5), {
		name = "Voted",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Muted,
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

	local cards: Frame = Kit.new("Frame", {
		Name = "Cards",
		Size = UDim2.new(1, -EDGE * 2, 0, CARD_MAX.Y),
		Position = UDim2.fromOffset(EDGE, CARD_TOP),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, window)
	Kit.list(cards, Enum.FillDirection.Horizontal, CARD_GAP, Enum.HorizontalAlignment.Center, Enum.VerticalAlignment.Top)
	local status = Kit.text(window, "PREPARING THE MAP VOTE", UDim2.new(1, -EDGE * 2, 0, 20), UDim2.new(0.5, 0, 0, CARD_TOP + CARD_MAX.Y / 2), Vector2.new(0.5, 0.5), {
		name = "Status",
		font = FONTS.Heavy,
		textSize = 16,
		color = COLORS.Muted,
	})
	local hint = Kit.text(window, "", UDim2.new(1, -EDGE * 2, 0, 14), UDim2.new(0.5, 0, 1, -12), Vector2.new(0.5, 1), {
		name = "Hint",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
	})
	-- A visible Modal button makes Roblox release a first-person mouse lock (backed up by
	-- freeMouse every frame while shown).
	local unlock: TextButton = Kit.new("TextButton", {
		Name = "MouseUnlock",
		Text = "",
		Size = UDim2.fromOffset(1, 1),
		BackgroundTransparency = 1,
		Modal = true,
		Visible = false,
	}, window)

	return {
		gui = gui,
		window = window,
		title = title,
		mode = mode,
		timer = timer,
		voted = voted,
		cards = cards,
		status = status,
		hint = hint,
		unlock = unlock,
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

-- Rebuild the cards when the offer changed. An empty offer only clears stale cards when no
-- reveal is on screen (the server clears VoteOptions a few seconds after the result).
local function syncOptions(r: Refs)
	local raw = rawOptions()
	if raw ~= "" then
		-- Keyed by round too: two votes can offer the same maps in the same order.
		local key = tostring(State.get("VoteRound")) .. "|" .. raw
		if key ~= builtOptions then
			rebuild(r, raw, key)
		end
	elseif revealWinner == "" and #entries > 0 and not votingOpen() then
		clearCards()
	end
end

refresh = function()
	local r = refs
	if r == nil or not shown then
		return
	end
	syncOptions(r)
	local isOpen = votingOpen()
	local winner = winnerId()

	-- The reveal starts once, the first time a winner shows up for the cards on screen.
	if isOpen then
		revealWinner = ""
	elseif winner ~= "" and revealWinner ~= winner then
		for _, entry in entries do
			if entry.option.id == winner then
				revealWinner = winner
				revealAt = os.clock()
			end
		end
		if revealWinner == winner and pendingHide then
			scheduleHide(REVEAL_SECONDS) -- the close came first: give the reveal its full time
		end
	end
	local revealing = revealWinner ~= ""

	local total = 0
	for _, count in tally do
		total += count
	end
	local choice = myChoice()
	local winnerName = ""
	for index, entry in entries do
		local card = entry.card
		local id = entry.option.id
		card:setVotes(tally[index] or 0, total)
		if revealing then
			local isWinner = id == revealWinner
			if isWinner then
				winnerName = mapName(entry.option)
				card:setEnabled(true)
				card:setSelected(choice == id)
				Kit.setOutline(card.root, COLORS.Orange) -- the winner is outlined whoever voted for it
			else
				card:setSelected(false)
				card:setEnabled(false)
			end
		else
			card:setEnabled(isOpen)
			card:setSelected(choice == id)
		end
	end

	r.status.Visible = #entries == 0
	if revealing then
		r.title.Text = string.format('NEXT MAP  <font color="#%s">%s</font>', COLORS.Orange:ToHex(), winnerName)
		r.timer.label.Visible = false
		r.voted.Text = "VOTING CLOSED"
		r.hint.Text = "DEPLOYING TO " .. winnerName
	else
		r.title.Text = "MAP VOTE"
		r.timer.label.Visible = true
		r.voted.Text = string.format("%d/%d VOTED", total, voterCount())
		if isOpen then
			r.hint.Text = if Kit.isTouch() then "TAP A MAP TO VOTE  //  YOU CAN CHANGE YOUR VOTE" else "CLICK A MAP TO VOTE  //  YOU CAN CHANGE YOUR VOTE"
		else
			r.hint.Text = if #entries > 0 then "COUNTING VOTES" else ""
		end
	end
	if #entries == 0 then
		r.mode.Text = ""
	end
	local endsAt = State.get("VoteEndsAt")
	if typeof(endsAt) ~= "number" or endsAt <= 0 then
		endsAt = State.get("SessionEndsAt")
	end
	r.timer:setDeadline(if isOpen and typeof(endsAt) == "number" and endsAt > 0 then endsAt else nil)
end

local function finishHide()
	pendingHide = false
	autoShown = false
	if not shown then
		return
	end
	shown = false
	local r = refs
	if r then
		r.gui.Enabled = false
		r.unlock.Visible = false
		local selected = GuiService.SelectedObject
		if selected and selected:IsDescendantOf(r.gui) then
			GuiService.SelectedObject = nil
		end
	end
	if mouseBound then
		RunService:UnbindFromRenderStep(MOUSE_STEP)
		mouseBound = false
	end
	-- The cursor state after this belongs to CameraController.setMode (FlowController).
end

scheduleHide = function(delay: number)
	hideSeq += 1
	local seq = hideSeq
	pendingHide = true
	task.delay(delay, function()
		if pendingHide and seq == hideSeq then
			finishHide()
		end
	end)
end

function VoteController.show()
	local r = ensureBuilt()
	pendingHide = false
	if shown then
		refresh()
		return
	end
	shown = true
	r.gui.Enabled = true
	r.unlock.Visible = true
	tally = decodeCounts(State.get("VoteCounts"))
	if rawOptions() == "" and not votingOpen() then
		-- Nothing to show yet, or a leftover from an earlier vote: start clean.
		clearCards()
		revealWinner = ""
	end
	refresh()
	r.window.Position = UDim2.fromOffset(0, 16)
	TweenService:Create(r.window, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = UDim2.new() }):Play()
	if not mouseBound then
		RunService:BindToRenderStep(MOUSE_STEP, Enum.RenderPriority.Last.Value, freeMouse)
		mouseBound = true
	end
	if UserInputService.GamepadEnabled and entries[1] then
		GuiService.SelectedObject = entries[1].card.root
	end
end

function VoteController.hide(immediate: boolean?)
	if not shown then
		return
	end
	if immediate == true then
		finishHide()
		return
	end
	if pendingHide then
		return -- already on its way out (refresh extends the wait if the reveal starts meanwhile)
	end
	refresh() -- starts the reveal if the winner has already replicated
	if revealWinner ~= "" then
		-- Let the winner reveal finish over whatever screen comes next.
		local left = REVEAL_SECONDS - (os.clock() - revealAt)
		if left > 0 then
			scheduleHide(left)
			return
		end
		finishHide()
		return
	end
	-- FlowState can replicate a moment before VoteWinner: wait briefly for the reveal.
	scheduleHide(WINNER_GRACE)
end

function VoteController.isOpen(): boolean
	return shown and not pendingHide
end

-- Lifecycle -------------------------------------------------------------------------------------

-- FlowController routes Screens/VoteScreen, and this screen lives in Controllers/VoteController,
-- so it also follows the local player's FlowState itself: open while "Voting"; on leaving, close
-- after the reveal when moving on to the briefing, at once otherwise. show/hide are idempotent,
-- so a router calling them as well does no harm.
local function followFlow()
	local flow = player:GetAttribute("FlowState")
	if flow == nil then
		return
	end
	autoShown = false
	if flow == "Voting" then
		if not shown or pendingHide then
			VoteController.show()
		end
	elseif shown then
		VoteController.hide(flow ~= "Briefing")
	end
end

-- Fallback while the session flow is not running (no FlowState on the local player): follow the
-- vote itself, as the post-match vote did before FlowController.
local function autoFollow()
	if player:GetAttribute("FlowState") ~= nil then
		return
	end
	if votingOpen() and rawOptions() ~= "" then
		if not shown then
			autoShown = true
			VoteController.show()
		end
	elseif autoShown and shown and not pendingHide then
		VoteController.hide()
	end
end

function VoteController.init()
	-- Nothing to wire before start(); the screen is built on first use and never yields.
end

function VoteController.start()
	ensureBuilt()
	local keys: { State.Key } = { "VoteRound", "VoteOptions", "VoteOpen", "VoteWinner", "VoteEndsAt" }
	for _, key in keys do
		State.changed(key, function()
			refresh()
			autoFollow()
		end)
	end
	-- Counts change a handful of times per vote, so decode them here rather than every refresh.
	State.changed("VoteCounts", function(raw: any)
		tally = decodeCounts(raw)
		refresh()
	end)
	player:GetAttributeChangedSignal(VOTE_ATTR):Connect(function()
		pendingId = nil -- the server answered; show what it counted
		refresh()
	end)
	RunService.Heartbeat:Connect(function(dt: number)
		if not shown then
			return
		end
		refreshAccum += dt
		if refreshAccum >= 1 / REFRESH_HZ then
			refreshAccum = 0
			refresh()
		end
	end)
	player:GetAttributeChangedSignal("FlowState"):Connect(followFlow)
	tally = decodeCounts(State.get("VoteCounts"))
	followFlow()
	autoFollow() -- a late joiner arriving mid-vote
end

return VoteController
