--!strict
-- BLACKLINE loadout editor (client; docs/blackline/FLOW_SPEC.md, "LoadoutScreen"). Built with the
-- UI kit (src/client/UI/Kit.luau) as one Kit.modal of 640x340 base pixels, so it fits a 667x375
-- phone:
--   * left: five equip slots, PRIMARY / SECONDARY / MELEE / GADGET 1 / GADGET 2, each showing what
--     is equipped. Tapping one selects it (orange outline);
--   * right: the options for the selected slot. Weapons are cards from Registry.Options (icon,
--     role, name, damage / magazine / rpm). Every built weapon is free. Gadgets list every gadget:
--     owned ones are pickable, locked ones show their Credits price and jump to the shop
--     (ShopScreen, Gadgets tab, that item's details);
--   * title bar: a note on when a pick applies, a SHOP button and close.
-- Tapping a card sends LoadoutSelect(slot, id). The server (LoadoutSystem / DataService) decides
-- and mirrors the result on the Player as Equipped_<slot> attributes (legacy Loadout_<slot> is
-- still read for weapons). A tapped card lights up at once (pending) and falls back to the
-- server's answer if none arrives. A gadget can't sit in both slots: picking the one already in
-- the other slot swaps the two (LoadoutSystem does the swap; the editor predicts it).
--
-- HUD button: a LOADOUT button top left (under the Roblox top bar), hidden until FlowController
-- calls setButtonVisible(true) (HQ and briefing only). L on a keyboard toggles the editor while
-- the button is shown.
--
-- API
--   LoadoutController.open(returnTo?)    opens the editor; returnTo is handed back by Closed
--                                         ("Briefing", "HQ", ...). Opening from code always works.
--   LoadoutController.close()
--   LoadoutController.isOpen(): boolean    also true during a shop jump that will return here
--   LoadoutController.Closed              Signal (returnTo: string?) fired when the editor session
--                                         ends (close button, backdrop, close(), Kit.closeAll). A
--                                         jump to the shop doesn't end it: when the player closes
--                                         the shop (in HQ or the briefing) the editor reopens;
--                                         if code closes the shop instead, Closed fires then.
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
local Registry = require(Shared.Weapons.Registry)
local Gadgets = require(Shared.Weapons.Gadgets)
local SignalModule = require(Shared.Util.Signal)
local InputController = require(script.Parent.InputController)
local Kit = require(script.Parent.Parent.UI.Kit)
local ShopScreen = require(script.Parent.Parent.Screens.ShopScreen)

type Button = Kit.Button
type Modal = Kit.Modal
type EquipSlot = Kit.EquipSlot
type Def = Registry.Def
type GadgetSlot = Gadgets.Slot

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts
local LEFT = Enum.TextXAlignment.Left
local RIGHT = Enum.TextXAlignment.Right

local LoadoutController = {}

LoadoutController.Closed = SignalModule.new() -- (returnTo: string?)

-- Layout, base pixels before Kit's scale ---------------------------------------------------------

local MODAL_SIZE = Vector2.new(640, 340)
local BODY = Vector2.new(MODAL_SIZE.X - 28, MODAL_SIZE.Y - 64) -- Kit.modal's body (612 x 276)
local SLOT_W = 204
local SLOT_H = 48
local SLOT_GAP = (BODY.Y - SLOT_H * 5) / 4
local GRID_X = SLOT_W + 10
local GRID_W = BODY.X - GRID_X
local HEADER_H = 18
local CARD = Vector2.new(124, 80) -- three per row in GRID_W
local CARD_GAP = 8
local SCROLLBAR = 4
local DISPLAY_ORDER = 34 -- over a briefing or HQ screen without closing it
local HUD_BUTTON = Vector2.new(148, 44)
local HUD_DISPLAY_ORDER = 8 -- above the HUD (5) and the controls (6)

local SEND_GAP = 0.15 -- seconds between picks from this client (the server rate-limits too)
local PENDING_SECONDS = 2 -- how long a tapped card stays lit without the server's answer
local MOUSE_STEP = "BlacklineLoadoutMouse"

local SLOTS: { string } = Progression.EquipSlots -- Primary, Secondary, Melee, Gadget1, Gadget2
local SLOT_TITLE: { [string]: string } = {
	Primary = "PRIMARY",
	Secondary = "SECONDARY",
	Melee = "MELEE",
	Gadget1 = "GADGET 1",
	Gadget2 = "GADGET 2",
}

type Card = {
	slot: string,
	id: string,
	button: Button,
	name: TextLabel,
	tag: TextLabel,
	icon: GuiObject,
	gadget: boolean,
}

local built = false
local modal: Modal? = nil
local refs: { [string]: any } = {}
local slotViews: { [string]: EquipSlot } = {}
local cards: { Card } = {}
local pending: { [string]: { id: string, at: number } } = {}
local currentSlot = "Primary"
local currentReturnTo: string? = nil
local buttonWanted = false
local mouseBound = false
local lastSend = 0
local handingOff = false -- closing the editor to show the shop; the session goes on
local shopToken = 0
local inShop: number? = nil -- token of the shop visit the editor is waiting on

-- Helpers -----------------------------------------------------------------------------------------

local function int(value: number): string
	return tostring(math.floor(value + 0.5))
end

local function commas(value: number): string
	local text = tostring(math.floor(math.max(0, value)))
	while true do
		local replaced, count = string.gsub(text, "^(%d+)(%d%d%d)", "%1,%2")
		text = replaced
		if count == 0 then
			break
		end
	end
	return text
end

-- Two short lines rather than one long one, so the text stays readable in a 124-px card.
local function statsLine(def: Def): string
	if def.fireMode == "Melee" then
		local swing = if def.melee then def.melee.swingSeconds else 0
		return string.format("%s DMG\n%.2fs SWING", int(def.damage), swing)
	end
	local damage = if def.pellets > 1 then int(def.damage) .. "x" .. int(def.pellets) else int(def.damage)
	return string.format("%s DMG   %s MAG\n%s RPM", damage, int(def.magazine), int(def.rpm))
end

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

-- The server's current pick for a slot.
local function serverPick(slot: string): string?
	if Gadgets.isSlot(slot) then
		return Gadgets.equippedId(player, slot :: GadgetSlot)
	end
	local value = player:GetAttribute("Equipped_" .. slot)
	if typeof(value) == "string" and value ~= "" then
		return value
	end
	local legacy = player:GetAttribute("Loadout_" .. slot)
	if typeof(legacy) == "string" and legacy ~= "" then
		return legacy
	end
	return Progression.DefaultEquipped[slot]
end

-- What the highlight shows: a fresh tap first, then the server's answer.
local function chosen(slot: string): string?
	local p = pending[slot]
	if p and os.clock() - p.at < PENDING_SECONDS then
		return p.id
	end
	return serverPick(slot)
end

-- Gadgets in display order: the default pair, then the shop's order, then anything else.
local function gadgetOptions(): { string }
	local out: { string } = {}
	local function add(id: string)
		if Gadgets.get(id) ~= nil and table.find(out, id) == nil then
			table.insert(out, id)
		end
	end
	for _, id in Gadgets.Loadout do
		add(id)
	end
	for _, id in Progression.ShopOrder do
		local item = Progression.shopItem(id)
		if item and item.kind == "Gadget" then
			add(id)
		end
	end
	for _, id in Gadgets.ids() do
		add(id)
	end
	return out
end

local function paintIcon(icon: GuiObject, color: Color3)
	if icon:IsA("ImageLabel") then
		(icon :: ImageLabel).ImageColor3 = color
	elseif icon:IsA("TextLabel") then
		(icon :: TextLabel).TextColor3 = color
	end
end

-- (text, emphasised) for the title-bar note.
local function noteState(): (string, boolean)
	local flow = player:GetAttribute("FlowState")
	if flow == nil or flow == "InMatch" then
		-- Live play keeps the current life's weapons (server rule) and a dead player gets the pick
		-- on respawn, so only a living player outside live play swaps on the spot.
		if State.isCombatLive() or not isAlive() then
			return "APPLIES ON NEXT SPAWN", true
		end
		return "SWAPS NOW", false
	end
	return "SAVED FOR YOUR NEXT MATCH", false
end

-- Refresh -----------------------------------------------------------------------------------------

local function refresh()
	if not built then
		return
	end
	for _, slot in SLOTS do
		local view = slotViews[slot]
		if view then
			view:setItem(chosen(slot))
			view:setSelected(slot == currentSlot)
		end
	end
	for _, card in cards do
		local selected = chosen(card.slot) == card.id
		local locked = card.gadget and not ShopScreen.isOwned(card.id)
		local color = if selected then COLORS.Orange elseif locked then COLORS.Muted else COLORS.Text
		card.button:setSelected(selected)
		card.name.TextColor3 = color
		paintIcon(card.icon, color)
		if card.gadget then
			local other = otherGadgetSlot(card.slot)
			local elsewhere = not selected and chosen(other) == card.id
			card.tag.Text = if locked then "LOCKED" elseif selected then "EQUIPPED" elseif elsewhere then "IN " .. (SLOT_TITLE[other] or other) else ""
			card.tag.TextColor3 = if selected then COLORS.Orange else COLORS.Muted
		end
	end
	local note: TextLabel = refs.note
	local text, emphasised = noteState()
	note.Text = text
	note.TextColor3 = if emphasised then COLORS.Text else COLORS.Muted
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

-- Assigned below; the shop's onClosed and the cards reach them through these slots.
local openEditor: (returnTo: string?) -> () = function(_returnTo: string?) end
local closeEditor: () -> () = function() end

-- Shows the shop in place of the editor. Closing the shop (by the player, in HQ or the briefing)
-- brings the editor back with the same returnTo.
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
	ShopScreen.open(tab or "Gadgets", {
		item = itemId,
		onClosed = function(reason: string)
			if inShop ~= token then
				return -- the editor was reopened or closed by code meanwhile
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
	if chosen(slot) == id then
		return
	end
	if Gadgets.isSlot(slot) then
		if not ShopScreen.isOwned(id) then
			jumpToShop(id, "Gadgets")
			return
		end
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

-- Cards -------------------------------------------------------------------------------------------

local function buildWeaponCard(parent: Instance, slot: string, def: Def, order: number): Card
	local button = Kit.button(parent, "", { name = def.id, size = UDim2.fromOffset(CARD.X, CARD.Y), layoutOrder = order })
	local root = button.root
	local wide = slot ~= "Melee"
	local icon = Kit.icon(root, slot, if wide then UDim2.fromOffset(48, 20) else UDim2.fromOffset(20, 20), UDim2.fromOffset(8, 9), nil, { name = "Glyph" })
	local tag = Kit.text(root, Registry.Roles[def.id] or string.upper(def.category), UDim2.fromOffset(64, 12), UDim2.new(1, -8, 0, 8), Vector2.new(1, 0), {
		name = "Role",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = RIGHT,
	})
	local name = Kit.text(root, string.upper(def.displayName), UDim2.new(1, -16, 0, 16), UDim2.fromOffset(8, 34), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 13,
		alignX = LEFT,
		truncate = true,
	})
	Kit.text(root, statsLine(def), UDim2.new(1, -16, 0, 26), UDim2.fromOffset(8, 51), nil, {
		name = "Stats",
		font = FONTS.Bold,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Top,
	})
	button.Activated:Connect(function()
		choose(slot, def.id)
	end)
	return { slot = slot, id = def.id, button = button, name = name, tag = tag, icon = icon, gadget = false }
end

local function buildGadgetCard(parent: Instance, slot: string, id: string, order: number): Card
	local def = Gadgets.get(id)
	local item = Progression.shopItem(id)
	local owned = ShopScreen.isOwned(id)
	local button = Kit.button(parent, "", { name = id, size = UDim2.fromOffset(CARD.X, CARD.Y), layoutOrder = order })
	local root = button.root
	local iconKey = if def and Kit.iconId(def.icon) ~= "" then def.icon else id
	local icon = Kit.icon(root, iconKey, UDim2.fromOffset(22, 22), UDim2.fromOffset(8, 8), nil, { name = "Glyph" })
	local tag = Kit.text(root, "", UDim2.fromOffset(84, 12), UDim2.new(1, -8, 0, 8), Vector2.new(1, 0), {
		name = "Tag",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = RIGHT,
	})
	local name = Kit.text(root, Kit.itemName(id), UDim2.new(1, -16, 0, 16), UDim2.fromOffset(8, 34), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 13,
		alignX = LEFT,
		truncate = true,
	})
	if owned then
		local cooldown = if def then math.floor(def.cooldown + 0.5) else 0
		local short = if def then def.short else ""
		Kit.text(root, string.format("%s\nCOOLDOWN %ss", short, tostring(cooldown)), UDim2.new(1, -16, 0, 26), UDim2.fromOffset(8, 51), nil, {
			name = "Stats",
			font = FONTS.Bold,
			textSize = 10,
			color = COLORS.Muted,
			alignX = LEFT,
			alignY = Enum.TextYAlignment.Top,
		})
	else
		local price = if item then item.price else 0
		Kit.text(root, commas(price) .. " CREDITS", UDim2.new(1, -16, 0, 13), UDim2.fromOffset(8, 51), nil, {
			name = "Price",
			font = FONTS.Heavy,
			textSize = 11,
			alignX = LEFT,
		})
		Kit.text(root, "TAP TO UNLOCK IN SHOP", UDim2.new(1, -16, 0, 12), UDim2.fromOffset(8, 64), nil, {
			name = "Hint",
			font = FONTS.Bold,
			textSize = 9,
			color = COLORS.Muted,
			alignX = LEFT,
			truncate = true,
		})
	end
	button.Activated:Connect(function()
		choose(slot, id)
	end)
	return { slot = slot, id = id, button = button, name = name, tag = tag, icon = icon, gadget = true }
end

local function rebuildOptions()
	if not built then
		return
	end
	for _, card in cards do
		card.button:destroy()
	end
	table.clear(cards)
	local grid: ScrollingFrame = refs.grid
	local slot = currentSlot
	local gadgetSlot = Gadgets.isSlot(slot)
	if gadgetSlot then
		for index, id in gadgetOptions() do
			table.insert(cards, buildGadgetCard(grid, slot, id, index))
		end
	else
		local list: { string } = (Registry.Options :: any)[slot] or {}
		for index, id in list do
			local def = Registry.get(id)
			if def and def.slot == slot then
				table.insert(cards, buildWeaponCard(grid, slot, def, index))
			end
		end
	end
	grid.CanvasPosition = Vector2.zero
	local hint = if gadgetSlot then "LOCKED GADGETS UNLOCK IN THE SHOP" else "TAP A WEAPON TO EQUIP"
	refs.header.Text = (SLOT_TITLE[slot] or string.upper(slot)) .. "  //  " .. hint
	refresh()
end

local function selectSlot(slot: string)
	if currentSlot == slot then
		return
	end
	currentSlot = slot
	rebuildOptions()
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
		-- During a shop visit this brings the editor back with the same returnTo.
		openEditor(if inShop ~= nil then currentReturnTo else nil)
	end
end

local function onModalClosed()
	unbindMouse()
	if handingOff then
		return -- on the way to the shop; the editor session continues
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
	local m = Kit.modal("BlacklineLoadout", {
		title = "LOADOUT",
		size = MODAL_SIZE,
		closable = false, -- our own close button, so a handoff to the shop can be told apart
		dismissOnDim = false,
		exclusive = false, -- sits over the briefing or HQ screen without closing it
		displayOrder = DISPLAY_ORDER,
	})
	modal = m
	local panel = m.panel
	local body = m.body

	local closeButton = Kit.button(panel, "", {
		name = "Close",
		icon = "exit",
		size = UDim2.fromOffset(44, 44),
		position = UDim2.new(1, -4, 0, 4),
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

	local shopButton = Kit.button(panel, "SHOP", {
		name = "Shop",
		size = UDim2.fromOffset(92, 44),
		position = UDim2.new(1, -52, 0, 4),
		anchor = Vector2.new(1, 0),
		textSize = 14,
	})
	shopButton.Activated:Connect(function()
		jumpToShop(nil, if Gadgets.isSlot(currentSlot) then "Gadgets" else "All")
	end)
	refs.note = Kit.text(panel, "", UDim2.fromOffset(220, 14), UDim2.new(1, -156, 0, 26), Vector2.new(1, 0.5), {
		name = "Note",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
		alignX = RIGHT,
	})

	-- Left: the five equip slots.
	local column: Frame = Kit.new("Frame", {
		Name = "Slots",
		Size = UDim2.fromOffset(SLOT_W, BODY.Y),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, body)
	Kit.list(column, Enum.FillDirection.Vertical, SLOT_GAP)
	for index, slot in SLOTS do
		local view = Kit.equipSlot(column, slot, chosen(slot), {
			size = UDim2.fromOffset(SLOT_W, SLOT_H),
			layoutOrder = index,
			selected = slot == currentSlot,
		})
		-- Long names ("BREACHING CHARGE") shrink to fit instead of being cut.
		local nameLabel = view.root:FindFirstChild("ItemName")
		if nameLabel and nameLabel:IsA("TextLabel") then
			nameLabel.TextScaled = true
			Kit.new("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 9 }, nameLabel)
		end
		view.Activated:Connect(function()
			selectSlot(slot)
		end)
		slotViews[slot] = view
	end

	-- Right: the options for the selected slot.
	refs.header = Kit.text(body, "", UDim2.fromOffset(GRID_W, HEADER_H), UDim2.fromOffset(GRID_X, 0), nil, {
		name = "Header",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Muted,
		alignX = LEFT,
		truncate = true,
	})
	local grid: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Options",
		Position = UDim2.fromOffset(GRID_X, HEADER_H + 4),
		Size = UDim2.fromOffset(GRID_W, BODY.Y - HEADER_H - 4),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = SCROLLBAR,
		ScrollBarImageColor3 = COLORS.Border,
		ScrollBarImageTransparency = 0.4,
		VerticalScrollBarInset = Enum.ScrollBarInset.None,
		ZIndex = 1,
	}, body)
	-- 3 px of padding keeps the selection outline (drawn outside the card) inside the clip.
	Kit.pad(grid, 3, 0, 3, 6)
	Kit.new("UIGridLayout", {
		CellSize = UDim2.fromOffset(CARD.X, CARD.Y),
		CellPadding = UDim2.fromOffset(CARD_GAP, CARD_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, grid)
	refs.grid = grid

	m.Closed:Connect(onModalClosed)
end

local function build()
	if built then
		return
	end
	buildHudButton()
	buildEditor()
	built = true
	rebuildOptions()
	updateButton()

	for _, slot in SLOTS do
		local function answered()
			pending[slot] = nil -- the server answered
			refresh()
		end
		player:GetAttributeChangedSignal("Equipped_" .. slot):Connect(answered)
		player:GetAttributeChangedSignal("Loadout_" .. slot):Connect(answered)
	end
	player:GetAttributeChangedSignal("Owned"):Connect(function()
		-- A purchase turns a locked gadget card into a pickable one.
		if Gadgets.isSlot(currentSlot) then
			rebuildOptions()
		else
			refresh()
		end
	end)
	player:GetAttributeChangedSignal("FlowState"):Connect(refresh)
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
	end)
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
		-- Reopened by code while a shop visit was pending: that visit no longer returns here.
		inShop = nil
		ShopScreen.close()
	elseif ShopScreen.isOpen() then
		-- The shop opened on its own (HQ): both modals share display order 34, so never stack them.
		ShopScreen.close()
	end
	if m:isOpen() then
		refresh()
		return
	end
	InputController.clear() -- drop a held trigger / aim so nothing keeps firing under the panel
	m:open()
	bindMouse()
	rebuildOptions()
end

closeEditor = function()
	if inShop ~= nil then
		-- Closed by code during a shop visit: the visit ends the editor session too.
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

-- True while the editor session lasts, including a jump to the shop that returns here (the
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
