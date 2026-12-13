--!strict
-- [Creator] Shop STATS pop-up (D18, docs/blackline/CREATOR_MODE.md 4.10). Shows the exact numbers
-- from ItemStats (the same values the server plays with): one row per line with its label, value
-- and an optional bar, grouped under section headers, in a scrolling list.
--
-- API
--   StatsPopup.open(stats)      show an ItemStats.Stats card (replaces any open card)
--   StatsPopup.openId(id): boolean   ItemStats.forId(id); false (and nothing opens) for unknown ids
--   StatsPopup.close()
--   StatsPopup.isOpen(): boolean
--
-- The modal is built on open and destroyed on close (a fresh touch / desktop layout every time, and
-- nothing left behind). It never closes other modals (exclusive = false) and sits above the shops.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local ItemStats = require(Shared.ItemStats)
local Kit = require(script.Parent.Kit)

type Modal = Kit.Modal

local StatsPopup = {}

local UI = CreatorConfig.Ui
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

-- Presentation (base pixels before Kit's UIScale).
local SIZE = Vector2.new(460, 360)
local SIZE_COMPACT = Vector2.new(440, 300)
local ROW_H = 30
local ROW_H_COMPACT = 34
local HEADER_H = 26
local LABEL_W = 118
local BAR_W = 92
local GAP = 4
local MAX_LINES = 64 -- cap on rows built for one card

local current: Modal? = nil

local function closeModal(modal: Modal)
	if current == modal then
		current = nil
	end
	modal:destroy()
end

function StatsPopup.close()
	local modal = current
	if modal then
		closeModal(modal)
	end
end

function StatsPopup.isOpen(): boolean
	local modal = current
	return modal ~= nil and modal:isOpen()
end

local function sectionHeader(parent: Instance, title: string, order: number)
	local row: Frame = Kit.new("Frame", {
		Name = "Section" .. order,
		Size = UDim2.new(1, 0, 0, HEADER_H),
		BackgroundTransparency = 1,
		LayoutOrder = order,
	}, parent)
	Kit.new("Frame", {
		Name = "Accent",
		Size = UDim2.fromOffset(4, 14),
		Position = UDim2.new(0, 0, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = UI.Magenta,
		BorderSizePixel = 0,
	}, row)
	Kit.text(row, title, UDim2.new(1, -12, 1, 0), UDim2.fromOffset(12, 0), nil, {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 13,
		color = UI.Cyan,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
end

local function statRow(parent: Instance, line: ItemStats.Line, order: number, rowHeight: number, compact: boolean)
	local row: Frame = Kit.new("Frame", {
		Name = "Line" .. order,
		Size = UDim2.new(1, 0, 0, rowHeight),
		BackgroundColor3 = UI.Glass,
		BackgroundTransparency = if order % 2 == 0 then 0.55 else 0.75,
		BorderSizePixel = 0,
		LayoutOrder = order,
	}, parent)
	Kit.text(row, line.label, UDim2.new(0, LABEL_W, 1, 0), UDim2.fromOffset(10, 0), nil, {
		name = "Label",
		font = FONTS.Heavy,
		textSize = if compact then 12 else 11,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local fill = line.bar
	local valueRight = if fill ~= nil then -(BAR_W + 18) else -10
	Kit.text(row, line.value, UDim2.new(1, valueRight - (LABEL_W + 14), 1, -4), UDim2.fromOffset(LABEL_W + 14, 2), nil, {
		name = "Value",
		font = FONTS.Bold,
		maxTextSize = if compact then 15 else 14,
		color = UI.Text,
		alignX = Enum.TextXAlignment.Left,
	})
	if fill ~= nil then
		local track: Frame = Kit.new("Frame", {
			Name = "Bar",
			Size = UDim2.fromOffset(BAR_W, 6),
			Position = UDim2.new(1, -10, 0.5, 0),
			AnchorPoint = Vector2.new(1, 0.5),
			BackgroundColor3 = COLORS.Track,
			BorderSizePixel = 0,
		}, row)
		Kit.new("Frame", {
			Name = "Fill",
			Size = UDim2.fromScale(math.clamp(fill, 0, 1), 1),
			BackgroundColor3 = UI.Cyan,
			BorderSizePixel = 0,
		}, track)
	end
end

--- StatsPopup.open(stats): shows one ItemStats card. Replaces any card already open.
function StatsPopup.open(stats: ItemStats.Stats)
	if typeof(stats) ~= "table" or typeof(stats.sections) ~= "table" then
		return
	end
	StatsPopup.close()
	local compact = Kit.isTouch()
	local name = if typeof(stats.name) == "string" then stats.name else "ITEM"
	local modal = Kit.modal("CreatorStats", {
		title = string.upper(name) .. "  /  STATS",
		exclusive = false,
		displayOrder = UI.PopupDisplayOrder,
		size = if compact then SIZE_COMPACT else SIZE,
	})
	current = modal
	modal.titleLabel.TextColor3 = UI.Text

	local rowHeight = if compact then ROW_H_COMPACT else ROW_H
	local scroll: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Lines",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = if compact then 8 else 5,
		ScrollBarImageColor3 = UI.Cyan,
		ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
	}, modal.body)
	Kit.list(scroll, Enum.FillDirection.Vertical, GAP)
	Kit.pad(scroll, 0, 10, 0, 4)

	local order = 0
	local built = 0
	for _, section in stats.sections do
		if built >= MAX_LINES then
			break
		end
		order += 1
		sectionHeader(scroll, string.upper(section.title), order)
		for _, line in section.lines do
			if built >= MAX_LINES then
				break
			end
			order += 1
			built += 1
			statRow(scroll, line, order, rowHeight, compact)
		end
	end
	if built == 0 then
		order += 1
		Kit.text(scroll, "NO NUMBERS FOR THIS ITEM", UDim2.new(1, 0, 0, rowHeight), UDim2.new(), nil, {
			name = "Empty",
			font = FONTS.Heavy,
			textSize = 13,
			color = COLORS.Muted,
			layoutOrder = order,
		})
	end

	-- However it closes (close button, backdrop, Kit.closeAll, code), the modal is destroyed.
	modal.Closed:Connect(function()
		closeModal(modal)
	end)
	modal:open()
end

--- StatsPopup.openId(id): opens the card for a shop item, creature or creator entry id.
function StatsPopup.openId(id: string): boolean
	local stats = ItemStats.forId(id)
	if stats == nil then
		return false
	end
	StatsPopup.open(stats)
	return true
end

return StatsPopup
