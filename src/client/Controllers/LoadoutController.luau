--!strict
-- BLACKLINE loadout picker (client; docs/blackline/EQUIPMENT_SPEC.md section 5, FLOW_SPEC.md
-- "LoadoutScreen"). Compact, per the owner's feedback ("too large"): one Kit.modal no taller than
-- about 60% of the screen (MAX_SCREEN_SHARE), one row per slot (PRIMARY, SECONDARY, MELEE,
-- GADGET 1, GADGET 2), each row a sideways-scrolling strip of small cards (icon, name, state).
-- When the rows don't all fit (phones) the panel scrolls vertically too.
--   * Owned items are pickable; the equipped one has an orange outline and EQUIPPED.
--   * Locked items show a lock and their CR price; tapping one jumps to the Armory on that item
--     (ShopScreen.open). Closing the Armory (by the player, in HQ or the briefing) reopens the
--     picker with the same returnTo.
--   * Only items the game has are listed (Progression.isAvailable via the Armory catalog).
-- Tapping a card sends LoadoutSelect(slot, id). The server (LoadoutSystem) checks ownership and
-- mirrors the result on the Player as Equipped_<slot> (legacy Loadout_<slot> is still read for
-- weapons). A tapped card lights up at once (pending) and falls back to the server's answer if
-- none arrives. A gadget can't sit in both slots: picking the one in the other slot swaps the two.
-- During live play a pick applies from the next spawn (the note in the title bar says so).
-- [Creator] D17 (docs/blackline/CREATOR_MODE.md 5.12): during live play a living player who has
-- been out of combat long enough swaps at once (LoadoutSystem canSwapLive). The note reads the
-- server's timers (Loadout_CombatUntil, Loadout_SwapReadyAt): "EQUIPS NOW", "IN COMBAT - EQUIPS
-- IN Ns", "EQUIPS IN Ns" (swap cooldown) or "APPLIES ON NEXT SPAWN" (dead, downed, held, frozen).
-- It refreshes on those attributes and every NOTE_REFRESH seconds while the picker is open.
--
-- HUD button: a LOADOUT button top left (under the Roblox top bar), hidden until FlowController
-- calls setButtonVisible(true) (HQ and briefing only). L on a keyboard toggles the picker while
-- the button is shown.
--
-- API
--   LoadoutController.open(returnTo?)    opens the picker; returnTo is handed back by Closed
--                                         ("Briefing", "HQ", ...). Opening from code always works.
--   LoadoutController.close()
--   LoadoutController.isOpen(): boolean    also true during an Armory jump that will return here
--   LoadoutController.Closed              Signal (returnTo: string?) fired when the picker session
--                                         ends (close button, close(), Kit.closeAll). A jump to the
--                                         Armory doesn't end it; if code closes the Armory instead
--                                         of the player, Closed fires then.
--   LoadoutController.setButtonVisible(visible)   the LOADOUT HUD button.
-- Nothing here yields. The UI is built in start(), or on the first API call if that comes first.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local State = require(Shared.State)
local Progression = require(Shared.Progression)
local Gadgets = require(Shared.Weapons.Gadgets)
local SignalModule = require(Shared.Util.Signal)
local InputController = require(script.Parent.InputController)
local Kit = require(script.Parent.Parent.UI.Kit)
local Common = require(script.Parent.Parent.Screens.Armory.Common)
local ShopScreen = require(script.Parent.Parent.Screens.ShopScreen)

type Button = Kit.Button
type Modal = Kit.Modal
type ShopItem = Progression.ShopItem
type GadgetSlot = Gadgets.Slot

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts
local LEFT = Enum.TextXAlignment.Left
local RIGHT = Enum.TextXAlignment.Right

local LoadoutController = {}

LoadoutController.Closed = SignalModule.new() -- (returnTo: string?)

-- Layout, base pixels before Kit's scale ---------------------------------------------------------

local MAX_W = 640
local HEADER_H = 48 -- title bar (the body starts under it)
local ROW_H = 52
local ROW_GAP = 4
local LABEL_W = 84
local CARD = Vector2.new(124, 48)
local CARD_GAP = 6
local SCROLLBAR = 4
local MAX_SCREEN_SHARE = 0.6 -- never taller than this share of the screen
local MIN_H = 160
local DISPLAY_ORDER = 34 -- over a briefing or HQ screen without closing it
local HUD_BUTTON = Vector2.new(148, 44)
local HUD_DISPLAY_ORDER = 8 -- above the HUD (5) and the controls (6)

local SEND_GAP = 0.15 -- seconds between picks from this client (the server rate-limits too)
local PENDING_SECONDS = 2 -- how long a tapped card stays lit without the server's answer
local MOUSE_STEP = "BlacklineLoadoutMouse"
local NOTE_REFRESH = 0.5 -- [Creator] seconds between note updates while the picker is open (countdowns)

local SLOTS: { string } = Progression.EquipSlots -- Primary, Secondary, Melee, Gadget1, Gadget2
local SLOT_TITLE: { [string]: string } = {
	Primary = "PRIMARY",
	Secondary = "SECONDARY",
	Melee = "MELEE",
	Gadget1 = "GADGET 1",
	Gadget2 = "GADGET 2",
}
local SLOT_KEY: { [string]: string } = {
	Primary = "1",
	Secondary = "2",
	Melee = "3",
	Gadget1 = "4 / G",
	Gadget2 = "Q",
}
local FULL_H = HEADER_H + #SLOTS * ROW_H + (#SLOTS - 1) * ROW_GAP + 10

type Card = {
	slot: string,
	id: string,
	button: Button,
	name: TextLabel,
	state: TextLabel,
	price: Frame,
	priceLabel: TextLabel,
	lock: Frame,
	icon: GuiObject,
}

local built = false
local modal: Modal? = nil
local refs: { [string]: any } = {}
local cards: { Card } = {}
local pending: { [string]: { id: string, at: number } } = {}
local currentReturnTo: string? = nil
local buttonWanted = false
local mouseBound = false
local lastSend = 0
local handingOff = false -- closing the picker to show the Armory; the session goes on
local shopToken = 0
local inShop: number? = nil -- token of the Armory visit the picker is waiting on
local noteTicker = 0 -- [Creator] bumped to stop the note countdown loop

-- Helpers -----------------------------------------------------------------------------------------

local function isAlive(): boolean
	local character = player.Character
	if character == nil then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

local function otherGadgetSlot(slot: string): string
	return if slot == "Gadget1" then "Gadget2" else "Gadget1"
end

-- The server's current pick for a slot (for a gadget slot, a pick queued for the next spawn
-- during live play counts: LoadoutSystem mirrors it as Queued_<slot>).
local function serverPick(slot: string): string?
	if Gadgets.isSlot(slot) then
		return Common.gadgetIn(slot)
	end
	return Common.equippedWeapon(slot)
end

-- What the highlight shows: a fresh tap first, then the server's answer.
local function chosen(slot: string): string?
	local p = pending[slot]
	if p and os.clock() - p.at < PENDING_SECONDS then
		return p.id
	end
	return serverPick(slot)
end

local function paintIcon(icon: GuiObject, color: Color3)
	if icon:IsA("ImageLabel") then
		(icon :: ImageLabel).ImageColor3 = color
	elseif icon:IsA("TextLabel") then
		(icon :: TextLabel).TextColor3 = color
	end
end

-- [Creator] D17: a server-time attribute the server wrote (0 when missing or junk).
local function serverTimeAttribute(name: string): number
	local value = player:GetAttribute(name)
	if typeof(value) == "number" and value == value and value < math.huge then
		return value
	end
	return 0
end

-- [Creator] D17: the states in which the server keeps a live pick for the next spawn anyway.
local function heldUp(now: number): boolean
	local character = player.Character
	if character == nil then
		return true
	end
	if character:GetAttribute("Downed") or character:GetAttribute("BellvineHeld") ~= nil or character:GetAttribute("DragonRider") ~= nil then
		return true
	end
	local frozenUntil = character:GetAttribute("FrozenUntil")
	return typeof(frozenUntil) == "number" and frozenUntil > now
end

-- (text, emphasised) for the title-bar note.
local function noteState(): (string, boolean)
	local flow = player:GetAttribute("FlowState")
	if flow == nil or flow == "InMatch" then
		-- A dead player gets the pick on respawn.
		if not isAlive() then
			return "APPLIES ON NEXT SPAWN", true
		end
		if State.isCombatLive() then
			-- [Creator] D17: live play swaps at once once the player is out of combat and the swap
			-- cooldown is over (LoadoutSystem canSwapLive); until then a pick waits for the next spawn.
			local now = workspace:GetServerTimeNow()
			if heldUp(now) then
				return "APPLIES ON NEXT SPAWN", true
			end
			local combatUntil = serverTimeAttribute("Loadout_CombatUntil")
			local readyAt = math.max(combatUntil, serverTimeAttribute("Loadout_SwapReadyAt"))
			if readyAt <= now then
				return "EQUIPS NOW", false
			end
			local seconds = math.max(1, math.ceil(readyAt - now))
			if combatUntil > now then
				return string.format("IN COMBAT - EQUIPS IN %ds", seconds), true
			end
			return string.format("EQUIPS IN %ds", seconds), true
		end
		return "SWAPS NOW", false
	end
	return "SAVED FOR YOUR NEXT MATCH", false
end

-- Panel size for this screen: full width up to MAX_W, never taller than MAX_SCREEN_SHARE.
local function panelSize(): Vector2
	local camera = workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(844, 390)
	local scale = math.max(Kit.getScale(), 0.3)
	local width = math.clamp((viewport.X - Kit.Layout.FitMargin * 2) / scale, 320, MAX_W)
	local height = math.clamp(viewport.Y * MAX_SCREEN_SHARE / scale, MIN_H, FULL_H)
	return Vector2.new(math.floor(width), math.floor(height))
end

-- Refresh -----------------------------------------------------------------------------------------

-- [Creator] D17: the title-bar note alone (cheap; the countdown loop calls it).
local function refreshNote()
	if not built then
		return
	end
	local note: TextLabel? = refs.note
	if note == nil then
		return
	end
	local text, emphasised = noteState()
	note.Text = text
	note.TextColor3 = if emphasised then COLORS.Text else COLORS.Muted
end

local function refresh()
	if not built then
		return
	end
	local owned = Common.readOwned()
	for _, card in cards do
		local item = Progression.shopItem(card.id)
		local selected = chosen(card.slot) == card.id
		local locked = not Progression.owns(owned, card.id)
		local color = if selected then COLORS.Orange elseif locked then COLORS.Muted else COLORS.Text
		card.button:setSelected(selected)
		card.name.TextColor3 = color
		paintIcon(card.icon, color)
		card.lock.Visible = locked
		local forSale = item ~= nil and item.forSale and not item.free
		card.price.Visible = locked and forSale
		card.state.Visible = not (locked and forSale)
		if locked then
			card.priceLabel.Text = if item then Common.cr(item.price) else ""
			card.state.Text = "LOCKED"
			card.state.TextColor3 = COLORS.Muted
		elseif selected then
			card.state.Text = "EQUIPPED"
			card.state.TextColor3 = COLORS.Orange
		elseif Gadgets.isSlot(card.slot) and chosen(otherGadgetSlot(card.slot)) == card.id then
			card.state.Text = "IN " .. (SLOT_TITLE[otherGadgetSlot(card.slot)] or "")
			card.state.TextColor3 = COLORS.Muted
		else
			card.state.Text = if item and item.role then string.upper(item.role) else ""
			card.state.TextColor3 = COLORS.Muted
		end
	end
	refreshNote()
end

-- [Creator] D17: keeps the note's countdown current while the picker is open.
local function startNoteTicker()
	noteTicker += 1
	local token = noteTicker
	task.spawn(function()
		while noteTicker == token do
			task.wait(NOTE_REFRESH)
			local m = modal
			if noteTicker ~= token or m == nil or not m:isOpen() then
				break
			end
			refreshNote()
		end
	end)
end

-- Open / close plumbing ---------------------------------------------------------------------------

-- Runs after the camera scripts every frame while open: the first-person lock re-centres the
-- mouse each frame, so a one-off change would be undone at once.
local function freeMouse()
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
end

local function bindMouse()
	if not mouseBound then
		RunService:BindToRenderStep(MOUSE_STEP, Enum.RenderPriority.Last.Value, freeMouse)
		mouseBound = true
	end
end

local function unbindMouse()
	if mouseBound then
		RunService:UnbindFromRenderStep(MOUSE_STEP)
		mouseBound = false
	end
	-- Only live play hides the cursor (first person; CameraController hides it once at init).
	local flow = player:GetAttribute("FlowState")
	if flow == nil or flow == "InMatch" then
		UserInputService.MouseIconEnabled = false
	end
end

local function applySize()
	local m = modal
	if m == nil then
		return
	end
	local size = panelSize()
	m.panel.Size = UDim2.fromOffset(size.X, size.Y)
	Kit.scale(m.panel, 1, size)
end

-- Assigned below; the Armory's onClosed and the cards reach them through these slots.
local openEditor: (returnTo: string?) -> () = function(_returnTo: string?) end
local closeEditor: () -> () = function() end

-- Shows the Armory in place of the picker. Closing the Armory (by the player, in HQ or the
-- briefing) brings the picker back with the same returnTo.
local function jumpToShop(itemId: string?, tab: string?)
	local returnTo = currentReturnTo
	shopToken += 1
	local token = shopToken
	local m = modal
	if m and m:isOpen() then
		handingOff = true
		m:close()
		handingOff = false
	end
	inShop = token
	ShopScreen.open(tab or "Armory", {
		item = itemId,
		onClosed = function(reason: string)
			if inShop ~= token then
				return -- the picker was reopened or closed by code meanwhile
			end
			inShop = nil
			local flow = player:GetAttribute("FlowState")
			if reason == "user" and (flow == nil or flow == "HQ" or flow == "Briefing") then
				openEditor(returnTo)
			else
				LoadoutController.Closed:Fire(returnTo)
			end
		end,
	})
end

local function choose(slot: string, id: string)
	if not Common.owns(id) then
		jumpToShop(id, nil)
		return
	end
	if chosen(slot) == id then
		return
	end
	local now = os.clock()
	if now - lastSend < SEND_GAP then
		return
	end
	lastSend = now
	if Gadgets.isSlot(slot) then
		-- LoadoutSystem swaps the two slots when the pick sits in the other one; show that at once.
		local other = otherGadgetSlot(slot)
		local current = chosen(slot)
		if chosen(other) == id and current ~= nil and current ~= id then
			pending[other] = { id = current, at = now }
		end
	end
	pending[slot] = { id = id, at = now }
	Net.event("LoadoutSelect"):FireServer(slot, id)
	refresh()
	-- If the server never answers (rejected or rate-limited), drop back to its last word.
	task.delay(PENDING_SECONDS + 0.05, refresh)
end

-- Rows and cards ----------------------------------------------------------------------------------

local function buildCard(parent: Instance, slot: string, item: ShopItem, order: number): Card
	local button = Kit.button(parent, "", { name = item.id, size = UDim2.fromOffset(CARD.X, CARD.Y), layoutOrder = order })
	local root = button.root
	local icon = Common.itemIcon(root, item, 30, UDim2.new(0, 6, 0.5, 0), Vector2.new(0, 0.5))
	local name = Kit.text(root, string.upper(item.displayName), UDim2.new(1, -46, 0, 14), UDim2.fromOffset(40, 8), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 10,
		alignX = LEFT,
		truncate = true,
		zIndex = 2,
	})
	local state = Kit.text(root, "", UDim2.new(1, -46, 0, 13), UDim2.fromOffset(40, 26), nil, {
		name = "State",
		font = FONTS.Heavy,
		textSize = 9,
		color = COLORS.Muted,
		alignX = LEFT,
		truncate = true,
		zIndex = 2,
	})
	local price, priceLabel = Common.priceTag(root, UDim2.new(1, -46, 0, 13), UDim2.fromOffset(40, 26), nil, 9, false, "Price")
	local lock = Common.lock(root, 11, UDim2.new(1, -5, 0, 5), Vector2.new(1, 0))
	button.Activated:Connect(function()
		choose(slot, item.id)
	end)
	return { slot = slot, id = item.id, button = button, name = name, state = state, price = price, priceLabel = priceLabel, lock = lock, icon = icon }
end

local function rebuildRows()
	if not built then
		return
	end
	for _, card in cards do
		card.button:destroy()
	end
	table.clear(cards)
	local strips: { [string]: ScrollingFrame } = refs.strips
	for _, slot in SLOTS do
		local strip = strips[slot]
		if strip then
			for index, item in Common.itemsForLoadoutSlot(slot) do
				table.insert(cards, buildCard(strip, slot, item, index))
			end
			strip.CanvasPosition = Vector2.zero
		end
	end
	refresh()
end

-- Build -------------------------------------------------------------------------------------------

local function updateButton()
	local holder: Frame? = refs.hudHolder
	if holder then
		holder.Visible = buttonWanted and InputController.mode() == "Foot"
	end
	local key: TextLabel? = refs.hudKey
	if key then
		key.Visible = not Kit.isTouch()
	end
end

local function toggle()
	local m = modal
	if m and m:isOpen() then
		closeEditor()
	elseif buttonWanted and InputController.mode() == "Foot" then
		-- During an Armory visit this brings the picker back with the same returnTo.
		openEditor(if inShop ~= nil then currentReturnTo else nil)
	end
end

local function onModalClosed()
	noteTicker += 1 -- [Creator] stops the note countdown loop
	unbindMouse()
	InputController.clear()
	if handingOff then
		return -- on the way to the Armory; the picker session continues
	end
	LoadoutController.Closed:Fire(currentReturnTo)
end

local function buildHudButton()
	local gui = Kit.screen("BlacklineLoadout", HUD_DISPLAY_ORDER)
	-- Just under the Roblox top bar (CoreUISafeInsets starts below it), away from the kill feeds.
	local holder: Frame = Kit.new("Frame", {
		Name = "LoadoutButton",
		Size = UDim2.fromOffset(HUD_BUTTON.X, HUD_BUTTON.Y),
		Position = UDim2.fromOffset(12, 2),
		BackgroundTransparency = 1,
		Visible = false,
	}, gui)
	Kit.scale(holder)
	local button = Kit.button(holder, "LOADOUT", {
		name = "Button",
		icon = "rifle",
		size = UDim2.fromOffset(HUD_BUTTON.X, HUD_BUTTON.Y),
		textSize = 15,
	})
	button.Activated:Connect(toggle)
	refs.hudKey = Kit.text(button.root, "L", UDim2.fromOffset(12, 12), UDim2.new(1, -8, 0.5, 0), Vector2.new(1, 0.5), {
		name = "Key",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
		zIndex = 2,
	})
	refs.hudHolder = holder
end

local function buildEditor()
	local size = panelSize()
	local m = Kit.modal("BlacklineLoadout", {
		title = "LOADOUT",
		size = size,
		closable = false, -- our own close button, so a handoff to the Armory can be told apart
		dismissOnDim = false,
		exclusive = false, -- sits over the briefing or HQ screen without closing it
		displayOrder = DISPLAY_ORDER,
	})
	modal = m
	local panel = m.panel
	local body = m.body
	-- A slimmer header than Kit's default: the rows start right under the title bar.
	body.Position = UDim2.fromOffset(10, HEADER_H)
	body.Size = UDim2.new(1, -20, 1, -HEADER_H - 6)

	local closeButton = Kit.button(panel, "", {
		name = "Close",
		icon = "exit",
		size = UDim2.fromOffset(44, 44),
		position = UDim2.new(1, -4, 0, 2),
		anchor = Vector2.new(1, 0),
	})
	if closeButton.icon == nil then
		closeButton:setLabel("X")
	end
	closeButton.Activated:Connect(function()
		closeEditor()
	end)
	m.dim.Activated:Connect(function()
		closeEditor()
	end)

	local armoryButton = Kit.button(panel, "ARMORY", {
		name = "Armory",
		size = UDim2.fromOffset(92, 44),
		position = UDim2.new(1, -52, 0, 2),
		anchor = Vector2.new(1, 0),
		textSize = 13,
	})
	armoryButton.Activated:Connect(function()
		jumpToShop(nil, "Armory")
	end)
	refs.note = Kit.text(panel, "", UDim2.fromOffset(200, 14), UDim2.new(1, -150, 0, 24), Vector2.new(1, 0.5), {
		name = "Note",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = RIGHT,
	})

	-- Rows: vertical scroll when they don't all fit (phones), each row scrolls sideways.
	local rows: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Rows",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = SCROLLBAR,
		ScrollBarImageColor3 = COLORS.Border,
		ScrollBarImageTransparency = 0.4,
		VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
		ZIndex = 1,
	}, body)
	Kit.list(rows, Enum.FillDirection.Vertical, ROW_GAP)
	local strips: { [string]: ScrollingFrame } = {}
	for index, slot in SLOTS do
		local row: Frame = Kit.new("Frame", {
			Name = "Row_" .. slot,
			Size = UDim2.new(1, 0, 0, ROW_H),
			BackgroundTransparency = 1,
			LayoutOrder = index,
			ZIndex = 1,
		}, rows)
		local label = Kit.panel(row, UDim2.fromOffset(LABEL_W, ROW_H - 4), UDim2.new(0, 0, 0.5, 0), Vector2.new(0, 0.5), {
			name = "Label",
			style = "fill",
			color = COLORS.GraphiteRaised,
			sliceScale = 0.5,
		})
		Kit.text(label, SLOT_TITLE[slot] or string.upper(slot), UDim2.new(1, -12, 0, 14), UDim2.fromOffset(8, 9), nil, {
			name = "Slot",
			font = FONTS.Heavy,
			textSize = 11,
			alignX = LEFT,
			zIndex = 2,
		})
		Kit.text(label, SLOT_KEY[slot] or "", UDim2.new(1, -12, 0, 12), UDim2.fromOffset(8, 26), nil, {
			name = "Key",
			font = FONTS.Heavy,
			textSize = 9,
			color = COLORS.Muted,
			alignX = LEFT,
			zIndex = 2,
		})
		local strip: ScrollingFrame = Kit.new("ScrollingFrame", {
			Name = "Strip",
			Size = UDim2.new(1, -LABEL_W - 6, 1, 0),
			Position = UDim2.fromOffset(LABEL_W + 6, 0),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.X,
			ScrollingDirection = Enum.ScrollingDirection.X,
			ScrollBarThickness = 3,
			ScrollBarImageColor3 = COLORS.Border,
			ScrollBarImageTransparency = 0.5,
			HorizontalScrollBarInset = Enum.ScrollBarInset.None,
			ZIndex = 1,
		}, row)
		-- 3 px of padding keeps the selection outline (drawn outside the card) inside the clip.
		Kit.pad(strip, 3, 3, 2, 2)
		Kit.list(strip, Enum.FillDirection.Horizontal, CARD_GAP, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center)
		strips[slot] = strip
	end
	refs.strips = strips

	m.Closed:Connect(onModalClosed)
end

local function build()
	if built then
		return
	end
	buildHudButton()
	buildEditor()
	built = true
	rebuildRows()
	updateButton()

	for _, slot in SLOTS do
		local function answered()
			pending[slot] = nil -- the server answered
			refresh()
		end
		player:GetAttributeChangedSignal("Equipped_" .. slot):Connect(answered)
		player:GetAttributeChangedSignal("Loadout_" .. slot):Connect(answered)
		if Gadgets.isSlot(slot) then
			player:GetAttributeChangedSignal("Queued_" .. slot):Connect(answered)
		end
	end
	player:GetAttributeChangedSignal("Owned"):Connect(refresh)
	player:GetAttributeChangedSignal("FlowState"):Connect(refresh)
	-- [Creator] D17: the server's live-swap timers.
	player:GetAttributeChangedSignal("Loadout_CombatUntil"):Connect(refreshNote)
	player:GetAttributeChangedSignal("Loadout_SwapReadyAt"):Connect(refreshNote)
	State.changed("Phase", function(_phase: any)
		refresh()
	end)
	InputController.ModeChanged:Connect(function(mode: any)
		updateButton()
		if mode ~= "Foot" then
			closeEditor() -- the drone took over
		end
	end)
	UserInputService.LastInputTypeChanged:Connect(function()
		task.defer(updateButton) -- after Kit has switched between touch and desktop sizing
	end)
	Kit.ScaleChanged:Connect(function()
		updateButton()
		applySize()
	end)
	local function watchViewport()
		local camera = workspace.CurrentCamera
		if camera then
			camera:GetPropertyChangedSignal("ViewportSize"):Connect(applySize)
		end
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchViewport)
	watchViewport()
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed then
			return -- typing in chat or a text box
		end
		if input.KeyCode == Enum.KeyCode.L then
			toggle()
		end
	end)
end

openEditor = function(returnTo: string?)
	build()
	local m = modal
	if m == nil then
		return
	end
	currentReturnTo = returnTo
	if inShop ~= nil then
		-- Reopened by code while an Armory visit was pending: that visit no longer returns here.
		inShop = nil
		ShopScreen.close()
	elseif ShopScreen.isOpen() then
		-- The Armory opened on its own: both modals share display order 34, so never stack them.
		ShopScreen.close()
	end
	if m:isOpen() then
		refresh()
		return
	end
	InputController.clear() -- drop a held trigger / aim so nothing keeps firing under the panel
	applySize()
	m:open()
	bindMouse()
	rebuildRows()
	startNoteTicker() -- [Creator] D17 countdowns
end

closeEditor = function()
	if inShop ~= nil then
		-- Closed by code during an Armory visit: the visit ends the picker session too.
		inShop = nil
		ShopScreen.close()
		LoadoutController.Closed:Fire(currentReturnTo)
		return
	end
	local m = modal
	if m and m:isOpen() then
		m:close() -- onModalClosed fires Closed
	end
end

-- API ---------------------------------------------------------------------------------------------

function LoadoutController.open(returnTo: string?)
	openEditor(returnTo)
end

function LoadoutController.close()
	closeEditor()
end

-- True while the picker session lasts, including a jump to the Armory that returns here (the
-- briefing polls this and must not treat the hand-off as a close).
function LoadoutController.isOpen(): boolean
	local m = modal
	return (m ~= nil and m:isOpen()) or inShop ~= nil
end

-- FlowController shows the LOADOUT HUD button in HQ and the briefing only.
function LoadoutController.setButtonVisible(visible: boolean)
	buttonWanted = visible == true
	build()
	updateButton()
end

function LoadoutController.start()
	build()
end

return LoadoutController
