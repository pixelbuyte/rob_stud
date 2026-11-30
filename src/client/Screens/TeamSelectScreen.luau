--!strict
-- BLACKLINE team picker (docs/blackline/EQUIPMENT_SPEC.md section 7, target ui_choose_team.png).
-- FlowController shows it for the "Briefing" view: after the map vote, and for a player who joins a
-- match that is already running. It shows, over the live arena:
--   * the local camera at the arena's spectator viewpoint (CrosswireState attribute
--     "SpectatorCFrame", published by ArenaSystem.spectatorCFrame) with a light local BlurEffect
--     (the UI stays sharp);
--   * "Choose a Team" above two equal cards, RED left and BLUE right (internal Amber / Teal), each
--     about 15% of the screen width with the live count ("3 / 4", State TeamCountAmber /
--     TeamCountTeal / TeamCapacity). The whole card is tappable; a full team reads FULL; a pick that
--     would unbalance the teams reads EVEN TEAMS. A tap fires TeamPick("Red" | "Blue") and waits for
--     the server: the PickedTeam attribute confirms it (cards fade, blur clears), a
--     FlowNotice("TeamPickError") or a timeout lets the player pick again;
--   * the slim loadout strip from the briefing: equipped primary and gadget, EDIT LOADOUT (the
--     LoadoutController editor, closed when the countdown ends) and the countdown (SessionEndsAt; for
--     a player joining a running match, their PickEndsAt attribute).
-- The camera and blur are always released on hide() (round reset, leaving, deploy, death), and the
-- screen hides itself if FlowState leaves "Briefing" while it is open.
--   TeamSelectScreen.show() / hide() / isOpen() / cleanup()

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
local BriefingScreen = require(script.Parent.BriefingScreen)

type Button = Kit.Button
type Timer = Kit.Timer
type EquipSlot = Kit.EquipSlot
type TeamId = "Teal" | "Amber"

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts
local CARD_FONT = Enum.Font.BuilderSansBold

local TeamSelectScreen = {}

-- Layout. Cards are sized in screen scale (15% of the width each); the strip is base pixels.
local CARD_WIDTH = 0.15
local CARD_ASPECT = 1.35 -- width / height, as in the reference
local CARD_MIN = Vector2.new(104, 77) -- a phone still gets a big touch target
local CARD_GAP = 0.018 -- screen-width share between the cards
local CARDS_Y = 0.46
local TITLE_Y = 0.25
local STRIP = Vector2.new(620, 58)
local DISPLAY_ORDER = 18
local STRIP_ORDER = 40 -- above the loadout editor (Kit modals use 30)
local CAMERA_STEP = "BlacklineTeamSelectCamera"
local MOUSE_STEP = "BlacklineTeamSelectMouse"
local BLUR_NAME = "BlacklineTeamSelectBlur"
local SPECTATOR_ATTR = "SpectatorCFrame"
local PICK_ATTR = "PickedTeam"
local PICK_ENDS_ATTR = "PickEndsAt"
local PENDING_SECONDS = 3 -- a sent pick waits this long for the server before the cards unlock
local FADE_SECONDS = 0.35
local SPECTATOR_FOV = 62
local SWAY_DEGREES = 1.6
local SWAY_SPEED = 0.12
local EDITOR_GRACE = 0.5

type Card = {
	team: TeamId,
	button: TextButton,
	count: TextLabel,
	note: TextLabel,
	scale: UIScale,
	stroke: UIStroke,
}

type Refs = {
	gui: ScreenGui,
	cardsGroup: CanvasGroup,
	title: TextLabel,
	subtitle: TextLabel,
	confirmed: TextLabel,
	cards: { [TeamId]: Card },
	strip: ScreenGui,
	stripHolder: Frame,
	primary: EquipSlot,
	gadget: EquipSlot,
	edit: Button,
	timer: Timer,
	unlock: TextButton,
}

local refs: Refs? = nil
local shown = false
local pendingTeam: TeamId? = nil
local pendingAt = 0
local confirmedTeam: TeamId? = nil
local cameraBound = false
local mouseBound = false
local blur: BlurEffect? = nil
local swayClock = 0
local editing = false
local editorOpenedAt = 0
local editorDisconnect: (() -> ())? = nil
local heartbeat: RBXScriptConnection? = nil

----------------------------------------------------------------------------------------------------
-- Data

local function num(value: any, fallback: number): number
	if typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return fallback
end

local function capacity(): number
	return math.max(1, math.floor(num(State.get("TeamCapacity"), Config.Match.MaxPlayers // 2)))
end

local function count(team: TeamId): number
	return math.max(0, math.floor(num(State.get(if team == "Teal" then "TeamCountTeal" else "TeamCountAmber"), 0)))
end

local function other(team: TeamId): TeamId
	return if team == "Teal" then "Amber" else "Teal"
end

local function pickedTeam(): TeamId?
	local value = player:GetAttribute(PICK_ATTR)
	if value == "Teal" or value == "Amber" then
		return value
	end
	return nil
end

local function deadline(): number?
	if State.get("SessionPhase") == "Match" then
		local own = player:GetAttribute(PICK_ENDS_ATTR)
		if typeof(own) == "number" and own > 0 then
			return own
		end
	end
	local endsAt = State.get("SessionEndsAt")
	if typeof(endsAt) == "number" and endsAt == endsAt and endsAt > 0 then
		return endsAt
	end
	return nil
end

local function timeLeft(): number
	local t = deadline()
	return if t then t - workspace:GetServerTimeNow() else math.huge
end

local function spectatorCFrame(): CFrame?
	local folder = ReplicatedStorage:FindFirstChild("CrosswireState")
	local value = if folder then folder:GetAttribute(SPECTATOR_ATTR) else nil
	if typeof(value) == "CFrame" then
		return value
	end
	return nil
end

-- CameraController, required lazily (it lives with the controllers; no cycle, but keep it cheap).
local function cameraController(): any
	local controllers = script.Parent.Parent:FindFirstChild("Controllers")
	local module = if controllers then controllers:FindFirstChild("CameraController") else nil
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and typeof(result) == "table" then
			return result
		end
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Camera and blur

local function setBlur(on: boolean)
	if on then
		local camera = workspace.CurrentCamera
		if camera == nil then
			return
		end
		local existing = blur
		if existing and existing.Parent == camera then
			return
		end
		if existing then
			existing:Destroy()
		end
		local created = Instance.new("BlurEffect")
		created.Name = BLUR_NAME
		created.Size = Config.SessionFlow.PickBlurSize
		created.Parent = camera -- effects under the Camera are local to this client
		blur = created
	else
		local existing = blur
		blur = nil
		if existing then
			existing:Destroy()
		end
		-- A blur left behind on a replaced camera object.
		local camera = workspace.CurrentCamera
		local stray = if camera then camera:FindFirstChild(BLUR_NAME) else nil
		if stray then
			stray:Destroy()
		end
	end
end

local function stepCamera(dt: number)
	local camera = workspace.CurrentCamera
	local cf = spectatorCFrame()
	if camera == nil or cf == nil then
		return
	end
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end
	swayClock += dt
	local sway = math.sin(swayClock * SWAY_SPEED * math.pi * 2) * math.rad(SWAY_DEGREES)
	camera.CFrame = (cf :: CFrame) * CFrame.Angles(0, sway, 0)
	camera.FieldOfView = SPECTATOR_FOV
end

local function bindCamera()
	if cameraBound then
		return
	end
	cameraBound = true
	swayClock = 0
	local cc = cameraController()
	if cc and typeof(cc.setSuspended) == "function" then
		pcall(cc.setSuspended, true)
	end
	RunService:BindToRenderStep(CAMERA_STEP, Enum.RenderPriority.Camera.Value + 5, stepCamera)
end

local function releaseCamera()
	if not cameraBound then
		return
	end
	cameraBound = false
	pcall(function()
		RunService:UnbindFromRenderStep(CAMERA_STEP)
	end)
	local camera = workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Custom
		local character = player.Character
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		if humanoid then
			camera.CameraSubject = humanoid
		end
	end
	local cc = cameraController()
	if cc then
		if typeof(cc.setSuspended) == "function" then
			pcall(cc.setSuspended, false)
		end
		-- Re-apply whatever mode FlowController set (zoom limits, mouse, first person).
		if typeof(cc.getMode) == "function" and typeof(cc.setMode) == "function" then
			local okMode, mode = pcall(cc.getMode)
			if okMode then
				pcall(cc.setMode, mode)
			end
		end
	end
end

local function freeMouse()
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
end

--- Releases the spectator camera, the blur and the mouse hold. Safe to call any time.
function TeamSelectScreen.cleanup()
	releaseCamera()
	setBlur(false)
	if mouseBound then
		pcall(function()
			RunService:UnbindFromRenderStep(MOUSE_STEP)
		end)
		mouseBound = false
	end
end

----------------------------------------------------------------------------------------------------
-- Loadout editor (LoadoutController via BriefingScreen's lazy require)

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
end

local function closeEditor()
	if not editing then
		return
	end
	local lc = BriefingScreen.loadoutController()
	if lc and typeof(lc.close) == "function" then
		pcall(lc.close)
	end
	onEditorClosed()
end

local function openEditor()
	if not shown or editing or timeLeft() <= 0 then
		return
	end
	local lc = BriefingScreen.loadoutController()
	if lc == nil or typeof(lc.open) ~= "function" then
		Kit.toast("LOADOUT EDITOR UNAVAILABLE", { tone = "bad" })
		return
	end
	editing = true
	editorOpenedAt = os.clock()
	local ok, err = pcall(lc.open, "Briefing")
	if not ok then
		warn("[Blackline] TeamSelectScreen could not open the loadout editor: " .. tostring(err))
		editing = false
		return
	end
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

----------------------------------------------------------------------------------------------------
-- View

local function teamInfo(team: TeamId): Config.TeamInfo
	return Config.Teams[team]
end

local function paintCards(r: Refs)
	local cap = capacity()
	local locked = confirmedTeam ~= nil or (pendingTeam ~= nil and os.clock() - pendingAt < PENDING_SECONDS)
	for team, card in r.cards do
		local mine = count(team)
		local full = mine >= cap
		local uneven = not full and mine > count(other(team))
		local isPending = pendingTeam == team and confirmedTeam == nil and os.clock() - pendingAt < PENDING_SECONDS
		local available = not full and not uneven and not locked
		card.count.Text = if isPending then "JOINING..." elseif full then "FULL" else string.format("%d / %d", mine, cap)
		card.note.Text = if confirmedTeam == team then "JOINED" elseif uneven and not locked then "EVEN TEAMS" else ""
		card.button.Active = available
		local dim = (full or uneven) and confirmedTeam ~= team
		local fade = if dim then 0.45 else 0
		local face = card.button:FindFirstChild("Card")
		if face and face:IsA("ImageLabel") then
			face.ImageTransparency = fade -- the TeamCard sprite
		elseif face then
			local layer = face:FindFirstChild("Background")
			if layer and layer:IsA("ImageLabel") then
				layer.ImageTransparency = fade
				if layer.Image == "" then
					layer.BackgroundTransparency = fade -- shape fallback before the sprites upload
				end
			end
		end
		card.stroke.Enabled = isPending or confirmedTeam == team
	end
end

local function paintStrip(r: Refs)
	r.primary:setItem(BriefingScreen.equipped("Primary"))
	r.gadget:setItem(BriefingScreen.equipped("Gadget1"))
	r.timer:setDeadline(deadline())
	r.edit:setEnabled(timeLeft() > 0)
end

local function paintTitle(r: Refs)
	local name, mode = BriefingScreen.arenaSummary()
	r.subtitle.Text = name .. "  //  " .. mode
	local team = confirmedTeam
	if team then
		local info = teamInfo(team)
		r.confirmed.Text = string.format('YOU ARE ON <font color="#%s">%s</font>  -  DEPLOYING SOON', info.Color:ToHex(), info.DisplayName)
		r.confirmed.Visible = true
	else
		r.confirmed.Visible = false
	end
end

local function refresh()
	local r = refs
	if r == nil or not shown then
		return
	end
	paintCards(r)
	paintStrip(r)
	paintTitle(r)
end

local function fadeCards(r: Refs)
	TweenService:Create(r.cardsGroup, TweenInfo.new(FADE_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { GroupTransparency = 1 }):Play()
	TweenService:Create(r.title, TweenInfo.new(FADE_SECONDS), { TextTransparency = 1 }):Play()
	task.delay(FADE_SECONDS, function()
		if confirmedTeam ~= nil and refs == r then
			r.cardsGroup.Visible = false
		end
	end)
end

local function onPickedChanged()
	local team = pickedTeam()
	local r = refs
	if team and confirmedTeam == nil then
		confirmedTeam = team
		pendingTeam = nil
		setBlur(false) -- the cards fade and the blur clears; the camera stays until deployment
		if r and shown then
			fadeCards(r)
		end
	end
	-- The attribute going back to nil means the pick became a team (deployment follows) or the
	-- picker closed; FlowState moves on and hide() runs, so the cards stay as they are.
	refresh()
end

local function choose(team: TeamId)
	local r = refs
	if r == nil or not shown or confirmedTeam ~= nil then
		return
	end
	if pendingTeam ~= nil and os.clock() - pendingAt < PENDING_SECONDS then
		return
	end
	local cap = capacity()
	local mine = count(team)
	if mine >= cap then
		Kit.toast(teamInfo(team).DisplayName .. " IS FULL", { tone = "bad" })
		return
	end
	pendingTeam = team
	pendingAt = os.clock()
	Net.event("TeamPick"):FireServer(teamInfo(team).PickName)
	refresh()
end

----------------------------------------------------------------------------------------------------
-- Build

local function buildCard(parent: Instance, team: TeamId, anchorX: number, x: number): Card
	local info = teamInfo(team)
	local button: TextButton = Kit.new("TextButton", {
		Name = "Card_" .. info.DisplayName,
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(CARD_WIDTH, 0.5),
		Position = UDim2.fromScale(x, CARDS_Y),
		AnchorPoint = Vector2.new(anchorX, 0.5),
		Selectable = true,
		ZIndex = 2,
	}, parent)
	Kit.new("UIAspectRatioConstraint", { AspectRatio = CARD_ASPECT, DominantAxis = Enum.DominantAxis.Width }, button)
	Kit.new("UISizeConstraint", { MinSize = CARD_MIN }, button)
	local scale: UIScale = Kit.new("UIScale", { Name = "Hover" }, button)

	-- Subtle shadow, then the clipped-corner card in the team colour.
	local shadow = Kit.panel(button, UDim2.fromScale(1, 1), UDim2.new(0, 0, 0, 5), nil, {
		name = "Shadow",
		style = "fill",
		color = Color3.new(0, 0, 0),
		transparency = 0.55,
		zIndex = 1,
	})
	shadow.Position = UDim2.new(0, 3, 0, 5)
	local cardImage = Kit.Images.TeamCard
	local card: GuiObject
	if cardImage ~= "" then
		card = Kit.new("ImageLabel", {
			Name = "Card",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = cardImage,
			ImageColor3 = info.Color,
			ScaleType = Enum.ScaleType.Stretch,
			ZIndex = 2,
		}, button)
	else
		card = Kit.panel(button, UDim2.fromScale(1, 1), UDim2.new(), nil, {
			name = "Card",
			style = "fill",
			color = info.Color,
			zIndex = 2,
		})
	end
	-- Darken toward the bottom edge, as on a lit plate.
	local background = card:FindFirstChild("Background")
	Kit.new("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(150, 150, 150)),
	}, if background then background else card)
	local stroke: UIStroke = Kit.new("UIStroke", {
		Name = "Selected",
		Color = COLORS.Orange,
		Thickness = 3,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Enabled = false,
	}, button)

	local function cardText(name: string, text: string, size: UDim2, y: number, maxSize: number, transparency: number?): TextLabel
		local label: TextLabel = Kit.new("TextLabel", {
			Name = name,
			Text = text,
			Size = size,
			Position = UDim2.fromScale(0.5, y),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundTransparency = 1,
			Font = CARD_FONT,
			TextColor3 = COLORS.White,
			TextTransparency = transparency or 0,
			TextScaled = true,
			ZIndex = 4,
		}, card)
		Kit.new("UITextSizeConstraint", { MaxTextSize = maxSize, MinTextSize = 8 }, label)
		Kit.new("UIStroke", { Color = Color3.new(0, 0, 0), Transparency = 0.7, Thickness = 1 }, label)
		return label
	end
	cardText("Brand", "// BLACKLINE", UDim2.fromScale(0.7, 0.13), 0.17, 22, 0.1)
	cardText("TeamName", info.DisplayName, UDim2.fromScale(0.86, 0.34), 0.47, 96)
	local countLabel = cardText("Count", "0 / 0", UDim2.fromScale(0.7, 0.2), 0.76, 48)
	local note = cardText("Note", "", UDim2.fromScale(0.8, 0.1), 0.92, 18, 0.15)

	button.MouseEnter:Connect(function()
		if button.Active then
			TweenService:Create(scale, TweenInfo.new(0.12), { Scale = 1.04 }):Play()
		end
	end)
	button.MouseLeave:Connect(function()
		TweenService:Create(scale, TweenInfo.new(0.12), { Scale = 1 }):Play()
	end)
	button.Activated:Connect(function()
		if button.Active then
			choose(team)
		end
	end)
	return { team = team, button = button, count = countLabel, note = note, scale = scale, stroke = stroke }
end

local function build(): Refs
	local gui = Kit.screen("BlacklineTeamSelect", DISPLAY_ORDER)
	gui.Enabled = false
	gui.IgnoreGuiInset = true

	local title: TextLabel = Kit.new("TextLabel", {
		Name = "Title",
		Text = "Choose a Team",
		Size = UDim2.fromScale(0.62, 0.1),
		Position = UDim2.fromScale(0.5, TITLE_Y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Font = CARD_FONT,
		TextColor3 = COLORS.White,
		TextScaled = true,
		ZIndex = 2,
	}, gui)
	Kit.new("UITextSizeConstraint", { MaxTextSize = 72, MinTextSize = 18 }, title)
	Kit.new("UIStroke", { Color = Color3.new(0, 0, 0), Transparency = 0.6, Thickness = 1.5 }, title)
	local subtitle: TextLabel = Kit.new("TextLabel", {
		Name = "Map",
		Text = "",
		Size = UDim2.fromScale(0.62, 0.045),
		Position = UDim2.fromScale(0.5, TITLE_Y + 0.075),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Font = FONTS.Heavy,
		TextColor3 = COLORS.Text,
		TextTransparency = 0.1,
		TextScaled = true,
		ZIndex = 2,
	}, gui)
	Kit.new("UITextSizeConstraint", { MaxTextSize = 22, MinTextSize = 9 }, subtitle)
	Kit.new("UIStroke", { Color = Color3.new(0, 0, 0), Transparency = 0.65, Thickness = 1 }, subtitle)

	local cardsGroup: CanvasGroup = Kit.new("CanvasGroup", {
		Name = "Cards",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 2,
	}, gui)
	local cards: { [TeamId]: Card } = {
		Amber = buildCard(cardsGroup, "Amber", 1, 0.5 - CARD_GAP / 2), -- RED, left
		Teal = buildCard(cardsGroup, "Teal", 0, 0.5 + CARD_GAP / 2), -- BLUE, right
	}

	local confirmed: TextLabel = Kit.new("TextLabel", {
		Name = "Confirmed",
		Text = "",
		RichText = true,
		Visible = false,
		Size = UDim2.fromScale(0.7, 0.06),
		Position = UDim2.fromScale(0.5, CARDS_Y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Font = CARD_FONT,
		TextColor3 = COLORS.White,
		TextScaled = true,
		ZIndex = 3,
	}, gui)
	Kit.new("UITextSizeConstraint", { MaxTextSize = 34, MinTextSize = 12 }, confirmed)
	Kit.new("UIStroke", { Color = Color3.new(0, 0, 0), Transparency = 0.55, Thickness = 1.5 }, confirmed)

	local unlock: TextButton = Kit.new("TextButton", {
		Name = "MouseUnlock",
		Text = "",
		Size = UDim2.fromOffset(1, 1),
		BackgroundTransparency = 1,
		Modal = true,
		Visible = false,
	}, gui)

	-- Slim loadout strip (above the loadout editor so the countdown always shows).
	local strip = Kit.screen("BlacklineTeamSelectStrip", STRIP_ORDER)
	strip.Enabled = false
	strip.IgnoreGuiInset = false
	local holder = Kit.panel(strip, UDim2.fromOffset(STRIP.X, STRIP.Y), UDim2.new(0.5, 0, 1, -10), Vector2.new(0.5, 1), {
		name = "Strip",
		transparency = 0.1,
		sliceScale = 0.8,
	})
	Kit.scale(holder, nil, STRIP)
	local primary = Kit.equipSlot(holder, "Primary", nil, {
		name = "PrimarySlot",
		size = UDim2.fromOffset(186, 46),
		position = UDim2.new(0, 6, 0.5, 0),
		anchor = Vector2.new(0, 0.5),
	})
	local gadget = Kit.equipSlot(holder, "Gadget", nil, {
		name = "GadgetSlot",
		size = UDim2.fromOffset(186, 46),
		position = UDim2.new(0, 198, 0.5, 0),
		anchor = Vector2.new(0, 0.5),
	})
	local edit = Kit.button(holder, "EDIT LOADOUT", {
		name = "EditLoadout",
		size = UDim2.fromOffset(132, 46),
		position = UDim2.new(0, 390, 0.5, 0),
		anchor = Vector2.new(0, 0.5),
		textSize = 13,
	})
	Kit.text(holder, "DEPLOY IN", UDim2.fromOffset(88, 12), UDim2.new(1, -10, 0, 12), Vector2.new(1, 0), {
		name = "Caption",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Right,
	})
	local timer = Kit.timer(holder, UDim2.fromOffset(88, 26), UDim2.new(1, -10, 1, -8), Vector2.new(1, 1), {
		name = "Countdown",
		textSize = 22,
		alignX = Enum.TextXAlignment.Right,
		warnBelow = 5,
	})
	primary.Activated:Connect(openEditor)
	gadget.Activated:Connect(openEditor)
	edit.Activated:Connect(openEditor)

	local created: Refs = {
		gui = gui,
		cardsGroup = cardsGroup,
		title = title,
		subtitle = subtitle,
		confirmed = confirmed,
		cards = cards,
		strip = strip,
		stripHolder = holder,
		primary = primary,
		gadget = gadget,
		edit = edit,
		timer = timer,
		unlock = unlock,
	}

	-- Countdown over: the editor closes (the server assigns teams and deploys).
	timer.Finished:Connect(function()
		if shown and timeLeft() <= 0 then
			closeEditor()
			refresh()
		end
	end)
	local keys: { State.Key } = { "TeamCountTeal", "TeamCountAmber", "TeamCapacity", "TeamPickOpen", "SessionEndsAt", "SessionArena", "SessionPhase" }
	for _, key in keys do
		State.changed(key, function()
			refresh()
		end)
	end
	for _, attribute in { "Equipped_Primary", "Equipped_Gadget1", "Loadout_Primary", PICK_ENDS_ATTR } do
		player:GetAttributeChangedSignal(attribute):Connect(refresh)
	end
	player:GetAttributeChangedSignal(PICK_ATTR):Connect(onPickedChanged)
	-- Safety net: never leave the camera or blur behind if FlowState moves on without a hide().
	player:GetAttributeChangedSignal("FlowState"):Connect(function()
		if shown and player:GetAttribute("FlowState") ~= "Briefing" then
			TeamSelectScreen.hide()
		end
	end)
	Net.event("FlowNotice").OnClientEvent:Connect(function(kind: any)
		if kind == "TeamPickError" and confirmedTeam == nil then
			pendingTeam = nil -- the counts already moved; pick again
			refresh()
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

function TeamSelectScreen.show()
	local r = ensureBuilt()
	if shown then
		refresh()
		return
	end
	shown = true
	editing = false
	pendingTeam = nil
	confirmedTeam = pickedTeam()
	r.gui.Enabled = true
	r.strip.Enabled = true
	r.unlock.Visible = true
	r.cardsGroup.Visible = confirmedTeam == nil
	r.cardsGroup.GroupTransparency = 0
	r.title.TextTransparency = if confirmedTeam == nil then 0 else 1
	bindCamera()
	setBlur(confirmedTeam == nil)
	if not mouseBound then
		RunService:BindToRenderStep(MOUSE_STEP, Enum.RenderPriority.Last.Value, freeMouse)
		mouseBound = true
	end
	refresh()
	-- Cards pop in.
	for _, card in r.cards do
		card.scale.Scale = 0.9
		TweenService:Create(card.scale, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	end
	local conn = heartbeat
	if conn then
		conn:Disconnect()
	end
	heartbeat = RunService.Heartbeat:Connect(function()
		if not shown then
			return
		end
		-- A pending pick with no answer unlocks the cards again.
		if pendingTeam ~= nil and confirmedTeam == nil and os.clock() - pendingAt >= PENDING_SECONDS then
			pendingTeam = nil
			refresh()
		end
		if editing and editorDisconnect == nil and os.clock() - editorOpenedAt > EDITOR_GRACE then
			local lc = BriefingScreen.loadoutController()
			if lc and typeof(lc.isOpen) == "function" then
				local ok, open = pcall(lc.isOpen)
				if ok and open == false then
					onEditorClosed()
				end
			end
		end
	end)
end

function TeamSelectScreen.hide()
	shown = false
	closeEditor()
	local conn = heartbeat
	heartbeat = nil
	if conn then
		conn:Disconnect()
	end
	local r = refs
	if r then
		r.gui.Enabled = false
		r.strip.Enabled = false
		r.unlock.Visible = false
		r.timer:setDeadline(nil)
	end
	pendingTeam = nil
	confirmedTeam = nil
	TeamSelectScreen.cleanup()
end

function TeamSelectScreen.isOpen(): boolean
	return shown
end

return TeamSelectScreen
