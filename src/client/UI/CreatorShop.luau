--!strict
-- [Creator] The hidden creator-only shop category (D18, docs/blackline/CREATOR_MODE.md 4.12).
-- A grid of CreatorCatalog.Entries grouped by category. Every card shows the name, a one-line
-- description and its controls:
--   [IN ACTION]  ActionPreview.open({ kind = "Creator", entryId = id })
--   [STATS]      StatsPopup.openId(id)
--   [ON / OFF]   entries with a toggleId: CreatorClient.toggle(toggleId, not on)
--   [USE]        entries with an actionId that needs no arguments (none of the 16 today; kept for
--                catalog additions), or the goggles target actions (Freeze / Detonate / Track) on
--                the locked target (NO TARGET until one is locked), sent exactly like the goggles
--                buttons.
-- No prices, no currency, no purchase path (D23). The server owns every result: buttons only send
-- requests through CreatorClient, and the ON / OFF state is read back from the server's attributes.
--
-- API
--   CreatorShop.open()      refuses (with a toast) unless creator mode is on
--   CreatorShop.close()
--   CreatorShop.isOpen(): boolean
-- The modal is built on open and destroyed on close; it closes itself when creator mode turns off.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local CreatorCatalog = require(Shared.CreatorCatalog)
local ItemStats = require(Shared.ItemStats)
local Kit = require(script.Parent.Kit)
local CreatorClient = require(script.Parent.CreatorClient)
local ActionPreview = require(script.Parent.ActionPreview)
local StatsPopup = require(script.Parent.StatsPopup)

type Modal = Kit.Modal
type Button = Kit.Button

local CreatorShop = {}

local UI = CreatorConfig.Ui
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

-- Presentation (base pixels before Kit's UIScale).
local SIZE = Vector2.new(720, 400)
local SIZE_COMPACT = Vector2.new(640, 330)
local CARD_H = 118
local CARD_H_COMPACT = 124
local CARD_GAP = 8
local BUTTON_H = 44
local BUTTON_GAP = 6
local PENDING_SECONDS = 1.5 -- a toggle shows "..." until the server answers (or this long)
local CATEGORY_ORDER = { "Movement", "Targeting", "Combat", "World" }
local ON_FILL = UI.Cyan:Lerp(Color3.new(0, 0, 0), 0.45) -- readable white text on the ON state

-- Actions the shop may send with no arguments (CreatorController sends these bare too).
local ARGUMENT_FREE: { [string]: boolean } = {
	DomainCast = true,
	Burst = true,
	Restore = true,
	QuickReset = true,
	QuickHeal = true,
	SpawnDummy = true,
	ClearEffects = true,
	Recharge = true,
	ClearCreatures = true,
}
-- Goggles target actions: sent as (target) or, for Freeze, (target, freezeSeconds).
local TARGET_ACTIONS: { [string]: boolean } = { Freeze = true, Detonate = true, Track = true }

type Card = {
	entry: CreatorCatalog.Entry,
	stroke: UIStroke,
	state: TextLabel,
	toggle: Button?,
	use: Button?,
	pendingAt: number?,
}

type Session = {
	modal: Modal,
	cards: { Card },
	disconnects: { () -> () },
	connections: { RBXScriptConnection },
	finished: boolean,
}

local session: Session? = nil

local function finish(s: Session)
	if s.finished then
		return
	end
	s.finished = true
	if session == s then
		session = nil
	end
	for _, disconnect in s.disconnects do
		disconnect()
	end
	table.clear(s.disconnects)
	for _, conn in s.connections do
		conn:Disconnect()
	end
	table.clear(s.connections)
	s.modal:destroy()
end

function CreatorShop.close()
	local s = session
	if s then
		finish(s)
	end
end

function CreatorShop.isOpen(): boolean
	return session ~= nil
end

-- Paints one card from the server's state (and a local "sent" hint while a toggle is in flight).
local function paint(card: Card)
	local entry = card.entry
	local toggleId = entry.toggleId
	local toggle = card.toggle
	if toggleId and toggle then
		local on = CreatorClient.isOn(toggleId)
		local pendingAt = card.pendingAt
		local waiting = pendingAt ~= nil and os.clock() - pendingAt < PENDING_SECONDS
		if not waiting then
			card.pendingAt = nil
		end
		toggle:setLabel(if waiting then "..." elseif on then "ON" else "OFF")
		toggle:setPrimary(on)
		toggle:setEnabled(not waiting)
		card.state.Text = if on then "ACTIVE" else "OFF"
		card.state.TextColor3 = if on then UI.Cyan else COLORS.Muted
		card.stroke.Color = if on then UI.Cyan else UI.Magenta
		card.stroke.Transparency = if on then 0.1 else 0.55
	end
	local use = card.use
	local actionId = entry.actionId
	if use and actionId and TARGET_ACTIONS[actionId] then
		local target = CreatorClient.target()
		use:setEnabled(target ~= nil)
		use:setLabel(if target then "USE" else "NO TARGET")
		card.state.Text = if target then "TARGET LOCKED" else "LOCK WITH GOGGLES"
		card.state.TextColor3 = if target then UI.Cyan else COLORS.Muted
	end
end

local function paintAll(s: Session)
	for _, card in s.cards do
		paint(card)
	end
end

local function keyHint(entryId: string): string?
	local stats = ItemStats.creator(entryId)
	if stats == nil then
		return nil
	end
	for _, section in stats.sections do
		if section.title == "CONTROLS" then
			for _, line in section.lines do
				if line.label == "KEY" then
					return "KEY " .. line.value
				end
			end
		end
	end
	return nil
end

local function buildCard(s: Session, parent: Instance, entry: CreatorCatalog.Entry, order: number, compact: boolean): Card
	local frame = Instance.new("Frame")
	frame.Name = "Card_" .. entry.id
	frame.BackgroundColor3 = UI.Glass
	frame.BackgroundTransparency = UI.GlassTransparency
	frame.BorderSizePixel = 0
	frame.LayoutOrder = order
	frame.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = frame
	local stroke = Instance.new("UIStroke")
	stroke.Color = UI.Magenta
	stroke.Thickness = 1
	stroke.Transparency = 0.55
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = frame

	Kit.text(frame, string.upper(entry.name), UDim2.new(1, -140, 0, 20), UDim2.fromOffset(10, 6), nil, {
		name = "Name",
		font = FONTS.Heavy,
		textSize = if compact then 16 else 15,
		color = UI.Text,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local state = Kit.text(frame, keyHint(entry.id) or "", UDim2.fromOffset(124, 18), UDim2.new(1, -10, 0, 7), Vector2.new(1, 0), {
		name = "State",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Right,
		truncate = true,
	})
	Kit.text(frame, entry.description, UDim2.new(1, -20, 0, if compact then 38 else 34), UDim2.fromOffset(10, 28), nil, {
		name = "Description",
		font = FONTS.Medium,
		maxTextSize = if compact then 13 else 12,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})

	local row = Instance.new("Frame")
	row.Name = "Buttons"
	row.Size = UDim2.new(1, -16, 0, BUTTON_H)
	row.Position = UDim2.new(0, 8, 1, -8)
	row.AnchorPoint = Vector2.new(0, 1)
	row.BackgroundTransparency = 1
	row.Parent = frame
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, BUTTON_GAP)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Parent = row

	local thirds = UDim2.new(1 / 3, -BUTTON_GAP * 2 / 3, 0, BUTTON_H)
	local textSize = 12
	local entryId = entry.id
	Kit.button(row, "IN ACTION", {
		name = "InAction",
		size = thirds,
		textSize = textSize,
		layoutOrder = 1,
		onActivated = function()
			ActionPreview.open({ kind = "Creator", entryId = entryId })
		end,
	})
	Kit.button(row, "STATS", {
		name = "Stats",
		size = thirds,
		textSize = textSize,
		layoutOrder = 2,
		onActivated = function()
			StatsPopup.openId(entryId)
		end,
	})

	local card: Card = { entry = entry, stroke = stroke, state = state, toggle = nil, use = nil, pendingAt = nil }
	local toggleId = entry.toggleId
	local actionId = entry.actionId
	if toggleId then
		card.toggle = Kit.button(row, "OFF", {
			name = "Toggle",
			variant = "secondary",
			fill = ON_FILL,
			size = thirds,
			textSize = textSize,
			layoutOrder = 3,
			onActivated = function()
				if s.finished or not CreatorClient.isEnabled() then
					return
				end
				if CreatorClient.toggle(toggleId, not CreatorClient.isOn(toggleId)) then
					card.pendingAt = os.clock()
					paint(card)
					-- Re-paint once the hint expires even if the server never answers.
					task.delay(PENDING_SECONDS + 0.05, function()
						if not s.finished then
							paint(card)
						end
					end)
				end
			end,
		})
	elseif actionId and ARGUMENT_FREE[actionId] then
		card.use = Kit.button(row, "USE", {
			name = "Use",
			variant = "primary",
			fill = ON_FILL,
			size = thirds,
			textSize = textSize,
			layoutOrder = 3,
			onActivated = function()
				if not s.finished and CreatorClient.isEnabled() then
					CreatorClient.action(actionId)
				end
			end,
		})
	elseif actionId and TARGET_ACTIONS[actionId] then
		card.use = Kit.button(row, "NO TARGET", {
			name = "Use",
			variant = "primary",
			fill = ON_FILL,
			size = thirds,
			textSize = textSize,
			layoutOrder = 3,
			enabled = false,
			onActivated = function()
				local target = CreatorClient.target()
				if s.finished or target == nil or not CreatorClient.isEnabled() then
					return
				end
				if actionId == "Freeze" then
					CreatorClient.action("Freeze", target, CreatorClient.freezeSeconds())
				else
					CreatorClient.action(actionId, target)
				end
			end,
		})
	end
	return card
end

--- CreatorShop.open(): the creator-only grid. Does nothing (and says why) unless creator mode is on.
function CreatorShop.open()
	if not CreatorClient.isEnabled() then
		Kit.toast(CreatorConfig.Notices.NeedsMode, { tone = "bad" })
		return
	end
	local existing = session
	if existing and not existing.finished then
		existing.modal:open()
		return
	end
	local compact = Kit.isTouch()
	local modal = Kit.modal("CreatorShop", {
		title = "CREATOR ONLY",
		exclusive = false,
		displayOrder = UI.PopupDisplayOrder - 1,
		size = if compact then SIZE_COMPACT else SIZE,
	})
	modal.titleLabel.TextColor3 = UI.Magenta
	local s: Session = { modal = modal, cards = {}, disconnects = {}, connections = {}, finished = false }
	session = s

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Entries"
	scroll.Size = UDim2.fromScale(1, 1)
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.CanvasSize = UDim2.new()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = if compact then 8 else 5
	scroll.ScrollBarImageColor3 = UI.Magenta
	scroll.Parent = modal.body
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.Padding = UDim.new(0, 6)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = scroll
	local pad = Instance.new("UIPadding")
	pad.PaddingRight = UDim.new(0, 10)
	pad.PaddingBottom = UDim.new(0, 6)
	pad.Parent = scroll

	local cardH = if compact then CARD_H_COMPACT else CARD_H
	local order = 0
	for _, category in CATEGORY_ORDER do
		local entries: { CreatorCatalog.Entry } = {}
		for _, entry in CreatorCatalog.Entries do
			if entry.category == category then
				table.insert(entries, entry)
			end
		end
		if #entries > 0 then
			order += 1
			local header = Instance.new("Frame")
			header.Name = "Header_" .. category
			header.Size = UDim2.new(1, 0, 0, 24)
			header.BackgroundTransparency = 1
			header.LayoutOrder = order
			header.Parent = scroll
			local accent = Instance.new("Frame")
			accent.Name = "Accent"
			accent.Size = UDim2.fromOffset(4, 14)
			accent.Position = UDim2.new(0, 0, 0.5, 0)
			accent.AnchorPoint = Vector2.new(0, 0.5)
			accent.BackgroundColor3 = UI.Magenta
			accent.BorderSizePixel = 0
			accent.Parent = header
			Kit.text(header, string.upper(category), UDim2.new(1, -12, 1, 0), UDim2.fromOffset(12, 0), nil, {
				name = "Title",
				font = FONTS.Heavy,
				textSize = 13,
				color = UI.Cyan,
				alignX = Enum.TextXAlignment.Left,
			})

			order += 1
			local grid = Instance.new("Frame")
			grid.Name = "Grid_" .. category
			grid.Size = UDim2.new(1, 0, 0, 0)
			grid.AutomaticSize = Enum.AutomaticSize.Y
			grid.BackgroundTransparency = 1
			grid.LayoutOrder = order
			grid.Parent = scroll
			local layout = Instance.new("UIGridLayout")
			layout.CellSize = UDim2.new(0.5, -CARD_GAP / 2, 0, cardH)
			layout.CellPadding = UDim2.fromOffset(CARD_GAP, CARD_GAP)
			layout.SortOrder = Enum.SortOrder.LayoutOrder
			layout.Parent = grid
			for index, entry in entries do
				table.insert(s.cards, buildCard(s, grid, entry, index, compact))
			end
		end
	end
	paintAll(s)

	table.insert(s.disconnects, CreatorClient.Changed:Connect(function(key: string, value: any)
		if s.finished then
			return
		end
		if key == "CreatorMode" and value ~= true then
			finish(s)
			return
		end
		for _, card in s.cards do
			if card.entry.toggleId == key then
				card.pendingAt = nil
				paint(card)
			end
		end
	end))
	table.insert(s.disconnects, CreatorClient.TargetChanged:Connect(function()
		if not s.finished then
			paintAll(s)
		end
	end))
	-- However it closes (close button, backdrop, Kit.closeAll, code), it is torn down.
	modal.Closed:Connect(function()
		finish(s)
	end)
	table.insert(s.connections, modal.gui.AncestryChanged:Connect(function()
		if modal.gui.Parent == nil then
			finish(s)
		end
	end))
	modal:open()
end

return CreatorShop
