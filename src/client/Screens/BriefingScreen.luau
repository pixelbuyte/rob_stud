--!strict
-- BLACKLINE briefing screen (docs/blackline/FLOW_SPEC.md, "Briefing").
-- Shows after the map vote: the winning map's landmark thumbnail as a full-screen background, the
-- map name, the mode, a one-line objective (Config.Maps[id].Objective) and the deploy countdown
-- (SessionEndsAt), plus the equipped primary and gadget (Equipped_* attributes).
--   READY (primary) fires BriefingReady once per session and turns into "READY ✓".
--   EDIT LOADOUT (or tapping a slot) opens LoadoutController.open("Briefing"); the briefing steps
--   aside and comes back when the editor closes. A small countdown strip with a BRIEFING button
--   stays on top meanwhile, so the timer is always visible. When the countdown ends, or the
--   screen is hidden, the editor is closed cleanly.
-- FlowController routes it: BriefingScreen.show(), .hide(), .isOpen(). Nothing here decides
-- anything; the server deploys everyone when SessionEndsAt passes.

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
local Registry = require(Shared.Weapons.Registry)
local Kit = require(script.Parent.Parent.UI.Kit)

type Button = Kit.Button
type Timer = Kit.Timer
type EquipSlot = Kit.EquipSlot
type MapInfo = { DisplayName: string, Description: string, Objective: string, Thumbnail: string }

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local BriefingScreen = {}

-- Base layout (pixels before Kit scaling; the canvas fits a 667x375 phone).
local CANVAS = Vector2.new(640, 340)
local INFO_SIZE = Vector2.new(420, 156)
local CLOCK_SIZE = Vector2.new(204, 98)
local SLOT_SIZE = Vector2.new(312, 60)
local SLOT_TOP = 196
local BUTTON_H = 52 -- about 44 px on a 375-px phone once the top-bar inset is taken out
local STRIP_SIZE = Vector2.new(308, 58)
local BG_ORDER = 17
local DISPLAY_ORDER = 18
local STRIP_ORDER = 40 -- above the loadout editor (Kit modals use 30)
local MOUSE_STEP = "BlacklineBriefingMouse"
local REFRESH_HZ = 4
local EDITOR_GRACE = 0.5 -- seconds after opening before "editor is closed" polling counts

type Refs = {
	bg: ScreenGui,
	bgImage: ImageLabel,
	gui: ScreenGui,
	canvas: Frame,
	mapName: TextLabel,
	mode: TextLabel,
	objective: TextLabel,
	timer: Timer,
	readyCount: TextLabel,
	primary: EquipSlot,
	gadget: EquipSlot,
	ready: Button,
	edit: Button,
	hint: TextLabel,
	strip: ScreenGui,
	stripTimer: Timer,
	unlock: TextButton,
}

local refs: Refs? = nil
local shown = false
local editing = false
local editorOpenedAt = 0
local editorDisconnect: (() -> ())? = nil
local readySession: any = nil -- SessionId when READY was sent
local mouseBound = false
local refreshAccum = 0
local knownModes: { [string]: string } = {} -- arena id -> "Core" | "TDM", learned from VoteOptions

-- Data ------------------------------------------------------------------------------------------

local function stringAttr(instance: Instance, name: string): string?
	local value = instance:GetAttribute(name)
	return if typeof(value) == "string" and value ~= "" then value else nil
end

local function arenaId(): string
	local id = State.get("SessionArena")
	if typeof(id) == "string" and id ~= "" then
		return id
	end
	local winner = State.get("VoteWinner")
	return if typeof(winner) == "string" then winner else ""
end

local function learnModes(raw: any)
	if typeof(raw) ~= "string" or raw == "" then
		return
	end
	local ok, data = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	if not ok or typeof(data) ~= "table" then
		return
	end
	for _, entry in data do
		if typeof(entry) == "table" and typeof(entry.id) == "string" and typeof(entry.mode) == "string" then
			knownModes[entry.id] = entry.mode
		end
	end
end

local function modeOf(id: string): string
	local known = knownModes[id]
	if known then
		return known
	end
	if State.get("ArenaId") == id then
		local mode = State.get("Mode")
		if typeof(mode) == "string" and mode ~= "" then
			return mode
		end
	end
	return "TDM"
end

local function modeLabel(mode: string): string
	if mode == "Core" then
		return "CORE CAPTURE"
	elseif mode == "TDM" then
		return "TEAM DEATHMATCH"
	end
	return string.upper(mode)
end

local function teamSizeLabel(): string
	local size = Config.Bots.FillToTeamSize
	if size <= 0 then
		size = Config.Match.MaxPlayers // 2
	end
	return string.format("%dV%d", size, size)
end

-- The equipped item for a slot: the profile mirror first, then the older loadout mirror, then the
-- starter weapon so the slot never reads EMPTY for a primary.
local function equipped(slot: string): string?
	local value = stringAttr(player, "Equipped_" .. slot) or stringAttr(player, "Loadout_" .. slot)
	if value then
		return value
	end
	if slot == "Primary" then
		return Registry.StarterLoadout.Primary
	end
	return nil
end

-- The current session's id ("none" before the session flow publishes one).
local function sessionId(): any
	local id = State.get("SessionId")
	return if id ~= nil then id else "none"
end

local function isReady(): boolean
	if player:GetAttribute("BriefingReady") == true then
		return true
	end
	return readySession ~= nil and readySession == sessionId()
end

local function deadline(): number?
	local endsAt = State.get("SessionEndsAt")
	if typeof(endsAt) == "number" and endsAt == endsAt and endsAt > 0 then
		return endsAt
	end
	return nil
end

local function timeLeft(): number
	local endsAt = deadline()
	return if endsAt then endsAt - workspace:GetServerTimeNow() else math.huge
end

-- Loadout editor (LoadoutController, built by another module) -------------------------------------

-- Required lazily so the two modules can never form a require cycle at load time.
local function loadoutController(): any
	local controllers = script.Parent.Parent:FindFirstChild("Controllers")
	local module = if controllers then controllers:FindFirstChild("LoadoutController") else nil
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and typeof(result) == "table" then
			return result
		end
	end
	return nil
end

local function editorIsOpen(lc: any): boolean?
	if lc and typeof(lc.isOpen) == "function" then
		local ok, value = pcall(lc.isOpen)
		if ok and typeof(value) == "boolean" then
			return value
		end
	end
	return nil
end

-- View ------------------------------------------------------------------------------------------

local function paintReady(r: Refs)
	local ready = isReady()
	r.ready:setLabel(if ready then "READY ✓" else "READY")
	r.ready:setPrimary(not ready)
	r.ready:setSelected(ready)
end

local function readyText(): string
	local total, ready = 0, 0
	for _, other in Players:GetPlayers() do
		if other:GetAttribute("FlowState") == "Briefing" or other == player then
			total += 1
			if other:GetAttribute("BriefingReady") == true or (other == player and isReady()) then
				ready += 1
			end
		end
	end
	return string.format("%d/%d READY", ready, total)
end

local function refreshLoadout(r: Refs)
	r.primary:setItem(equipped("Primary"))
	r.gadget:setItem(equipped("Gadget1"))
end

local function refreshMap(r: Refs)
	local id = arenaId()
	local info: MapInfo? = if id ~= "" then Config.Maps[id] else nil
	r.mapName.Text = if info and info.DisplayName ~= "" then info.DisplayName elseif id ~= "" then string.upper(id) else "DEPLOYING"
	r.mode.Text = modeLabel(modeOf(id)) .. "  //  " .. teamSizeLabel()
	r.objective.Text = if info and info.Objective ~= "" then info.Objective else "Win the fight for your team."
	r.bgImage.Image = if info then info.Thumbnail else ""
end

local function refreshClock(r: Refs)
	local endsAt = deadline()
	r.timer:setDeadline(endsAt)
	r.stripTimer:setDeadline(endsAt)
	local open = timeLeft() > 0
	r.ready:setEnabled(open)
	r.edit:setEnabled(open)
	r.hint.Text = if open then "LOADOUT LOCKS WHEN THE TIMER ENDS" else "DEPLOYING"
end

local function refresh()
	local r = refs
	if r == nil or not shown then
		return
	end
	refreshMap(r)
	refreshLoadout(r)
	refreshClock(r)
	paintReady(r)
	r.readyCount.Text = readyText()
end

local function setContentVisible(r: Refs, visible: boolean)
	r.gui.Enabled = shown and visible
	r.strip.Enabled = shown and not visible
end

local function onEditorClosed()
	if not editing then
		return
	end
	editing = false
	local disconnect = editorDisconnect
	editorDisconnect = nil
	if disconnect then
		disconnect()
	end
	local r = refs
	if r and shown then
		setContentVisible(r, true)
		refresh()
	end
end

-- Closes the editor if the briefing opened it (timer ran out, screen hidden, BRIEFING pressed).
local function closeEditor()
	if not editing then
		return
	end
	local lc = loadoutController()
	if lc and typeof(lc.close) == "function" then
		local ok, err = pcall(lc.close)
		if not ok then
			warn("[Blackline] BriefingScreen could not close the loadout editor: " .. tostring(err))
		end
	end
	onEditorClosed()
end

local function openEditor()
	local r = refs
	if r == nil or not shown or editing or timeLeft() <= 0 then
		return
	end
	local lc = loadoutController()
	if lc == nil or typeof(lc.open) ~= "function" then
		Kit.toast("LOADOUT EDITOR UNAVAILABLE", { tone = "bad" })
		return
	end
	editing = true
	editorOpenedAt = os.clock()
	setContentVisible(r, false)
	local ok, err = pcall(lc.open, "Briefing")
	if not ok then
		warn("[Blackline] BriefingScreen could not open the loadout editor: " .. tostring(err))
		editing = false
		setContentVisible(r, true)
		return
	end
	-- Return to the briefing however the editor closes: its Closed signal when it has one, else
	-- isOpen() polling in the refresh loop. Polling is not used alongside the signal: isOpen() is
	-- false while the editor hands off to the shop, and that visit returns to the editor.
	-- (a Kit/Shared Signal returns a disconnect function, an RBXScriptSignal a connection).
	local closed = lc.Closed
	if closed ~= nil then
		local okConnect, result = pcall(function()
			return closed:Connect(onEditorClosed)
		end)
		if okConnect and typeof(result) == "function" then
			editorDisconnect = result
		elseif okConnect and typeof(result) == "RBXScriptConnection" then
			local connection = result :: RBXScriptConnection
			editorDisconnect = function()
				connection:Disconnect()
			end
		end
	end
end

local function onReady()
	local r = refs
	if r == nil or not shown or isReady() or timeLeft() <= 0 then
		return
	end
	readySession = sessionId()
	Net.event("BriefingReady"):FireServer()
	paintReady(r)
	r.readyCount.Text = readyText()
end

local function freeMouse()
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
end

-- Build -----------------------------------------------------------------------------------------

local function buildBackground(): (ScreenGui, ImageLabel)
	local bg = Kit.screen("BlacklineBriefingBackdrop", BG_ORDER)
	bg.Enabled = false
	bg.IgnoreGuiInset = true
	bg.ScreenInsets = Enum.ScreenInsets.None
	local image: ImageLabel = Kit.new("ImageLabel", {
		Name = "Landmark",
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = COLORS.Graphite,
		BorderSizePixel = 0,
		ScaleType = Enum.ScaleType.Crop,
		ZIndex = 0,
	}, bg)
	-- Darkens the left (text) side and the bottom (buttons) so the briefing reads on any capture.
	local shade: Frame = Kit.new("Frame", {
		Name = "Shade",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = COLORS.Dim,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, bg)
	Kit.new("UIGradient", {
		Rotation = 0,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(0.55, 0.45),
			NumberSequenceKeypoint.new(1, 0.7),
		}),
	}, shade)
	local bottom: Frame = Kit.new("Frame", {
		Name = "BottomShade",
		Size = UDim2.fromScale(1, 0.45),
		Position = UDim2.fromScale(0, 1),
		AnchorPoint = Vector2.new(0, 1),
		BackgroundColor3 = COLORS.Dim,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, bg)
	Kit.new("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(1, 0.3),
		}),
	}, bottom)
	return bg, image
end

local function buildStrip(): (ScreenGui, Timer)
	-- Shown only while the loadout editor is open: keeps the countdown visible and offers a way
	-- back even if the editor has no close signal.
	local strip = Kit.screen("BlacklineBriefingClock", STRIP_ORDER)
	strip.Enabled = false
	strip.IgnoreGuiInset = true
	strip.ScreenInsets = Enum.ScreenInsets.None
	local holder = Kit.panel(strip, UDim2.fromOffset(STRIP_SIZE.X, STRIP_SIZE.Y), UDim2.new(0.5, 0, 0, 4), Vector2.new(0.5, 0), {
		name = "Strip",
		sliceScale = 0.8,
	})
	Kit.scale(holder)
	Kit.slash(holder, { size = UDim2.fromOffset(18, 18), position = UDim2.new(0, 8, 0.5, 0) })
	Kit.text(holder, "DEPLOY IN", UDim2.fromOffset(70, 14), UDim2.new(0, 30, 0.5, 0), Vector2.new(0, 0.5), {
		name = "Caption",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
	})
	local timer = Kit.timer(holder, UDim2.fromOffset(72, 26), UDim2.new(0, 100, 0.5, 0), Vector2.new(0, 0.5), {
		name = "Countdown",
		textSize = 22,
		alignX = Enum.TextXAlignment.Left,
		warnBelow = 5,
	})
	local back = Kit.button(holder, "BRIEFING", {
		name = "Back",
		size = UDim2.fromOffset(116, 50),
		position = UDim2.new(1, -2, 0.5, 0),
		anchor = Vector2.new(1, 0.5),
		textSize = 14,
	})
	back.Activated:Connect(closeEditor)
	return strip, timer
end

local function build(): Refs
	local bg, bgImage = buildBackground()
	local strip, stripTimer = buildStrip()

	local gui = Kit.screen("BlacklineBriefing", DISPLAY_ORDER)
	gui.Enabled = false
	local canvas = Kit.canvas(gui, CANVAS, { name = "Canvas" })

	-- Map block (top left)
	local info = Kit.panel(canvas, UDim2.fromOffset(INFO_SIZE.X, INFO_SIZE.Y), UDim2.new(), nil, {
		name = "MapInfo",
		transparency = 0.12,
	})
	Kit.slash(info, { size = UDim2.fromOffset(20, 20), position = UDim2.fromOffset(14, 22), anchor = Vector2.new(0, 0.5) })
	Kit.text(info, "MISSION BRIEFING", UDim2.new(1, -60, 0, 14), UDim2.fromOffset(40, 22), Vector2.new(0, 0.5), {
		name = "Caption",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
	})
	local mapName = Kit.text(info, "", UDim2.new(1, -32, 0, 36), UDim2.fromOffset(16, 40), nil, {
		name = "MapName",
		font = FONTS.Heavy,
		textSize = 32,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local mode = Kit.text(info, "", UDim2.new(1, -32, 0, 16), UDim2.fromOffset(16, 80), nil, {
		name = "Mode",
		font = FONTS.Heavy,
		textSize = 13,
		color = COLORS.Text,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local objective = Kit.text(info, "", UDim2.new(1, -32, 0, 44), UDim2.fromOffset(16, 102), nil, {
		name = "Objective",
		font = FONTS.Medium,
		textSize = 14,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})
	objective.TextTruncate = Enum.TextTruncate.AtEnd

	-- Countdown (top right)
	local clock = Kit.panel(canvas, UDim2.fromOffset(CLOCK_SIZE.X, CLOCK_SIZE.Y), UDim2.fromScale(1, 0), Vector2.new(1, 0), {
		name = "Clock",
		transparency = 0.12,
	})
	Kit.text(clock, "DEPLOYING IN", UDim2.new(1, -28, 0, 14), UDim2.fromOffset(14, 20), Vector2.new(0, 0.5), {
		name = "Caption",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
	})
	local timer = Kit.timer(clock, UDim2.new(1, -28, 0, 48), UDim2.fromOffset(14, 32), nil, {
		name = "Countdown",
		textSize = 44,
		alignX = Enum.TextXAlignment.Left,
		warnBelow = 5,
	})
	local readyCount = Kit.text(canvas, "", UDim2.fromOffset(CLOCK_SIZE.X, 16), UDim2.new(1, -4, 0, CLOCK_SIZE.Y + 10), Vector2.new(1, 0), {
		name = "ReadyCount",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Right,
	})

	-- Loadout (middle)
	Kit.slash(canvas, { size = UDim2.fromOffset(16, 16), position = UDim2.fromOffset(2, SLOT_TOP - 14), anchor = Vector2.new(0, 0.5) })
	Kit.text(canvas, "YOUR LOADOUT", UDim2.fromOffset(200, 14), UDim2.fromOffset(24, SLOT_TOP - 14), Vector2.new(0, 0.5), {
		name = "LoadoutCaption",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
	})
	local primary = Kit.equipSlot(canvas, "Primary", nil, {
		name = "PrimarySlot",
		size = UDim2.fromOffset(SLOT_SIZE.X, SLOT_SIZE.Y),
		position = UDim2.fromOffset(0, SLOT_TOP),
	})
	local gadget = Kit.equipSlot(canvas, "Gadget", nil, {
		name = "GadgetSlot",
		size = UDim2.fromOffset(SLOT_SIZE.X, SLOT_SIZE.Y),
		position = UDim2.new(1, 0, 0, SLOT_TOP),
		anchor = Vector2.new(1, 0),
	})
	primary.Activated:Connect(openEditor)
	gadget.Activated:Connect(openEditor)

	-- Actions (bottom)
	local ready = Kit.button(canvas, "READY", {
		name = "Ready",
		variant = "primary",
		size = UDim2.fromOffset(220, BUTTON_H),
		position = UDim2.fromScale(1, 1),
		anchor = Vector2.new(1, 1),
		textSize = 19,
	})
	local edit = Kit.button(canvas, "EDIT LOADOUT", {
		name = "EditLoadout",
		size = UDim2.fromOffset(196, BUTTON_H),
		position = UDim2.new(1, -232, 1, 0),
		anchor = Vector2.new(1, 1),
		textSize = 16,
	})
	ready.Activated:Connect(onReady)
	edit.Activated:Connect(openEditor)
	local hint = Kit.text(canvas, "", UDim2.fromOffset(190, 30), UDim2.new(0, 2, 1, -10), Vector2.new(0, 1), {
		name = "Hint",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		wrap = true,
	})

	local unlock: TextButton = Kit.new("TextButton", {
		Name = "MouseUnlock",
		Text = "",
		Size = UDim2.fromOffset(1, 1),
		BackgroundTransparency = 1,
		Modal = true,
		Visible = false,
	}, canvas)

	local created: Refs = {
		bg = bg,
		bgImage = bgImage,
		gui = gui,
		canvas = canvas,
		mapName = mapName,
		mode = mode,
		objective = objective,
		timer = timer,
		readyCount = readyCount,
		primary = primary,
		gadget = gadget,
		ready = ready,
		edit = edit,
		hint = hint,
		strip = strip,
		stripTimer = stripTimer,
		unlock = unlock,
	}

	-- Countdown over: the editor closes and the buttons lock (deploy is the server's call).
	timer.Finished:Connect(function()
		if shown and timeLeft() <= 0 then
			closeEditor()
			refreshClock(created)
		end
	end)
	-- Live updates (cheap; they only matter while shown).
	local keys: { State.Key } = { "SessionArena", "SessionEndsAt", "SessionId" }
	for _, key in keys do
		State.changed(key, function()
			refresh()
		end)
	end
	for _, attribute in { "Equipped_Primary", "Equipped_Gadget1", "Loadout_Primary", "BriefingReady" } do
		player:GetAttributeChangedSignal(attribute):Connect(refresh)
	end
	RunService.Heartbeat:Connect(function(dt: number)
		if not shown then
			return
		end
		refreshAccum += dt
		if refreshAccum < 1 / REFRESH_HZ then
			return
		end
		refreshAccum = 0
		created.readyCount.Text = readyText()
		if editing and editorDisconnect == nil and os.clock() - editorOpenedAt > EDITOR_GRACE and editorIsOpen(loadoutController()) == false then
			onEditorClosed()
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

function BriefingScreen.show()
	local r = ensureBuilt()
	if shown then
		refresh()
		return
	end
	shown = true
	editing = false
	r.bg.Enabled = true
	setContentVisible(r, true)
	r.unlock.Visible = true
	learnModes(State.get("VoteOptions"))
	refresh()
	-- Slow push-in on the landmark for the length of the briefing, and a short slide for the panels.
	r.bgImage.Size = UDim2.fromScale(1.08, 1.08)
	TweenService:Create(r.bgImage, TweenInfo.new(Config.Flow.BriefingSeconds, Enum.EasingStyle.Linear), { Size = UDim2.fromScale(1, 1) }):Play()
	r.canvas.Position = UDim2.new(0.5, 0, 0.5, 14)
	TweenService:Create(r.canvas, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = UDim2.fromScale(0.5, 0.5) }):Play()
	if not mouseBound then
		RunService:BindToRenderStep(MOUSE_STEP, Enum.RenderPriority.Last.Value, freeMouse)
		mouseBound = true
	end
end

function BriefingScreen.hide()
	if not shown then
		return
	end
	closeEditor()
	shown = false
	local r = refs
	if r then
		r.gui.Enabled = false
		r.bg.Enabled = false
		r.strip.Enabled = false
		r.unlock.Visible = false
	end
	if mouseBound then
		RunService:UnbindFromRenderStep(MOUSE_STEP)
		mouseBound = false
	end
	-- The cursor state after this belongs to CameraController.setMode (FlowController).
end

function BriefingScreen.isOpen(): boolean
	return shown
end

-- Pieces the team picker (Screens/TeamSelectScreen, EQUIPMENT_SPEC.md section 7) reuses for its slim
-- loadout strip; FlowController now routes the briefing to the picker.

--- The equipped item id for a loadout slot ("Primary", "Gadget1", ...), with the starter fallback.
function BriefingScreen.equipped(slot: string): string?
	return equipped(slot)
end

--- (map name, "MODE  //  4V4", objective) for the session's arena.
function BriefingScreen.arenaSummary(): (string, string, string)
	local id = arenaId()
	local info: MapInfo? = if id ~= "" then Config.Maps[id] else nil
	local name = if info and info.DisplayName ~= "" then info.DisplayName elseif id ~= "" then string.upper(id) else "DEPLOYING"
	local objective = if info and info.Objective ~= "" then info.Objective else "Win the fight for your team."
	return name, modeLabel(modeOf(id)) .. "  //  " .. teamSizeLabel(), objective
end

--- LoadoutController, required lazily (nil when it is missing).
function BriefingScreen.loadoutController(): any
	return loadoutController()
end

-- Learn each offered map's mode while the vote is up (VoteSystem clears VoteOptions a few seconds
-- after the result), so the briefing can name the mode. Spawned so requiring this never yields.
task.spawn(function()
	State.changed("VoteOptions", learnModes)
	learnModes(State.get("VoteOptions"))
end)

return BriefingScreen
