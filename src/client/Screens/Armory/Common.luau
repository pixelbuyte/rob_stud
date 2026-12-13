--!strict
-- Small helpers shared by the Armory (ShopScreen), its panels and the loadout picker: number
-- formatting, the Owned / Credits / Equipped attribute reads, the CR credit chip, item icons and
-- drawn lock / check glyphs. Every sprite id comes from Config.Controls.Images; an empty id falls
-- back to drawn shapes or text (EQUIPMENT_SPEC.md ground rules). Nothing here yields.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Progression = require(Shared.Progression)
local Gadgets = require(Shared.Weapons.Gadgets)
local Skins = require(Shared.Skins)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)

type ShopItem = Progression.ShopItem

local player = Players.LocalPlayer
local IMG = Config.Controls.Images
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local Common = {}

Common.CreditColor = Color3.fromRGB(255, 176, 48)
Common.CreditCore = Color3.fromRGB(110, 62, 10)
Common.AfterColor = Color3.fromRGB(63, 208, 224) -- "after purchase" balance (cyan, as the reference)
Common.RarityColors = {
	Standard = COLORS.Muted,
	Common = COLORS.Border,
	Rare = Color3.fromRGB(86, 156, 255),
	Epic = Color3.fromRGB(176, 108, 255),
	Legendary = Color3.fromRGB(255, 196, 64),
} :: { [string]: Color3 }

-- Formatting -------------------------------------------------------------------------------------

function Common.commas(value: number): string
	local v = if typeof(value) == "number" and value == value and value < math.huge then value else 0
	local text = tostring(math.floor(math.max(0, v)))
	while true do
		local replaced, n = string.gsub(text, "^(%d+)(%d%d%d)", "%1,%2")
		text = replaced
		if n == 0 then
			break
		end
	end
	return text
end

-- "1,200 CR"
function Common.cr(value: number): string
	return Common.commas(value) .. " CR"
end

-- "23h 58m" / "12m 04s" for long waits.
function Common.formatWait(seconds: number): string
	local s = if seconds == seconds and seconds > 0 and seconds < math.huge then math.ceil(seconds) else 0
	local hours = s // 3600
	local minutes = (s % 3600) // 60
	if hours > 0 then
		return string.format("%dh %02dm", hours, minutes)
	end
	return string.format("%dm %02ds", minutes, s % 60)
end

-- Attribute reads (the server's word, mirrored by DataService) ----------------------------------

function Common.readOwned(): { [string]: boolean }
	local set: { [string]: boolean } = {}
	local raw = player:GetAttribute("Owned")
	if typeof(raw) == "string" then
		for part in string.gmatch(raw, "[^,]+") do
			local id = string.match(part, "^%s*(.-)%s*$")
			if id and id ~= "" then
				set[id] = true
			end
		end
	end
	return set
end

function Common.owns(id: string): boolean
	return Progression.owns(Common.readOwned(), id)
end

function Common.credits(): number
	local value = player:GetAttribute("Credits")
	if typeof(value) == "number" and value == value and value < math.huge then
		return math.max(0, math.floor(value))
	end
	return 0
end

-- The item in a loadout slot ("Primary" | "Secondary" | "Melee"), as the server mirrors it.
function Common.equippedWeapon(slot: string): string?
	for _, name in { "Equipped_" .. slot, "Loadout_" .. slot } do
		local value = player:GetAttribute(name)
		if typeof(value) == "string" and value ~= "" then
			return value
		end
	end
	return Progression.DefaultEquipped[slot]
end

-- The gadget queued for a slot ("Gadget1" | "Gadget2") during live play, applied on the next
-- spawn (LoadoutSystem mirrors it as Queued_<slot>), or nil.
function Common.queuedGadget(slot: string): string?
	local value = player:GetAttribute("Queued_" .. slot)
	if typeof(value) == "string" and Gadgets.get(value) ~= nil then
		return value
	end
	return nil
end

-- The gadget a slot holds from the player's point of view: the queued pick, else the server's
-- Equipped_<slot>.
function Common.gadgetIn(slot: string): string?
	local queuedId = Common.queuedGadget(slot)
	if queuedId then
		return queuedId
	end
	if slot ~= "Gadget1" and slot ~= "Gadget2" then
		return nil
	end
	return Gadgets.equippedId(player, slot :: Gadgets.Slot)
end

-- True when the gadget is queued for the next spawn (not yet in the current life's slot).
function Common.isQueued(id: string): boolean
	return Common.queuedGadget("Gadget1") == id or Common.queuedGadget("Gadget2") == id
end

-- True when the item sits in its slot right now (any gadget slot for gadgets; a gadget queued
-- for the next spawn counts).
function Common.isEquipped(item: ShopItem): boolean
	if item.kind == "Weapon" or item.kind == "Melee" then
		return Common.equippedWeapon(item.slot) == item.id
	elseif item.kind == "Gadget" then
		return Gadgets.get(item.id) ~= nil and (Common.gadgetIn("Gadget1") == item.id or Common.gadgetIn("Gadget2") == item.id)
	elseif item.kind == "Tracer" then
		local value = player:GetAttribute("Tracer")
		local current = if typeof(value) == "string" and value ~= "" then value else Progression.DefaultEquipped.tracer
		return current == item.id
	elseif item.kind == "Charm" then
		return player:GetAttribute("Charm") == item.id
	elseif item.kind == "Banner" then
		return player:GetAttribute("Banner") == item.id
	elseif item.kind == "Skin" then
		return item.weapon ~= nil and Skins.equippedBy(player, item.weapon) == item.id
	end
	return false
end

-- Upper-case "PRIMARY  ·  SHOTGUN"
function Common.slotLine(item: ShopItem): string
	local slot = if item.slot == "Gadget" then "GADGET" elseif item.slot == "Tracer" or item.slot == "Charm" or item.slot == "Skin" then "COSMETIC" else string.upper(item.slot)
	return slot .. "  ·  " .. string.upper(item.role)
end

-- Glyphs -----------------------------------------------------------------------------------------

-- The CR credit chip: Images.CreditChip, else Images.Icons.credits, else a drawn hexagonal coin.
function Common.creditChip(parent: Instance, size: number, position: UDim2?, anchor: Vector2?, layoutOrder: number?): GuiObject
	local icons: { [string]: string } = IMG.Icons
	local sprite = if IMG.CreditChip ~= "" then IMG.CreditChip else (icons.credits or "")
	if sprite ~= "" then
		local image: ImageLabel = Kit.new("ImageLabel", {
			Name = "CreditChip",
			Size = UDim2.fromOffset(size, size),
			Position = position or UDim2.new(),
			AnchorPoint = anchor or Vector2.zero,
			BackgroundTransparency = 1,
			Image = sprite,
			ScaleType = Enum.ScaleType.Fit,
			LayoutOrder = layoutOrder or 0,
			ZIndex = 2,
		}, parent)
		return image
	end
	local holder: Frame = Kit.new("Frame", {
		Name = "CreditChip",
		Size = UDim2.fromOffset(size, size),
		Position = position or UDim2.new(),
		AnchorPoint = anchor or Vector2.zero,
		BackgroundTransparency = 1,
		LayoutOrder = layoutOrder or 0,
		ZIndex = 2,
	}, parent)
	local coin: Frame = Kit.new("Frame", {
		Name = "Coin",
		Size = UDim2.fromScale(0.92, 0.92),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Common.CreditColor,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, holder)
	Kit.new("UICorner", { CornerRadius = UDim.new(0.3, 0) }, coin)
	Kit.new("UIStroke", { Color = Common.CreditCore, Thickness = 1, Transparency = 0.2 }, coin)
	Kit.new("TextLabel", {
		Name = "Mark",
		Text = "C",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Font = FONTS.Heavy,
		TextScaled = true,
		TextColor3 = Common.CreditCore,
		ZIndex = 3,
	}, coin)
	return holder
end

-- Chip + "1,200 CR" in a row. Returns (frame, amount label).
function Common.priceTag(parent: Instance, size: UDim2, position: UDim2, anchor: Vector2?, textSize: number, alignRight: boolean?, name: string?): (Frame, TextLabel)
	local frame: Frame = Kit.new("Frame", {
		Name = name or "Price",
		Size = size,
		Position = position,
		AnchorPoint = anchor or Vector2.zero,
		BackgroundTransparency = 1,
		ZIndex = 2,
	}, parent)
	Kit.list(frame, Enum.FillDirection.Horizontal, 4, if alignRight then Enum.HorizontalAlignment.Right else Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center)
	Common.creditChip(frame, textSize + 2, nil, nil, 1)
	local label: TextLabel = Kit.new("TextLabel", {
		Name = "Amount",
		Text = "0 CR",
		Size = UDim2.fromScale(0, 1),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		Font = FONTS.Heavy,
		TextSize = textSize,
		TextColor3 = COLORS.Text,
		LayoutOrder = 2,
		ZIndex = 2,
	}, frame)
	return frame, label
end

-- A drawn padlock (body + shackle).
function Common.lock(parent: Instance, size: number, position: UDim2, anchor: Vector2?, color: Color3?): Frame
	local tint = color or COLORS.Muted
	local box: Frame = Kit.new("Frame", {
		Name = "Lock",
		Size = UDim2.fromOffset(size, size),
		Position = position,
		AnchorPoint = anchor or Vector2.zero,
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, parent)
	local shackle: Frame = Kit.new("Frame", {
		Name = "Shackle",
		Size = UDim2.fromScale(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.08),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, box)
	Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, shackle)
	Kit.new("UIStroke", { Color = tint, Thickness = math.max(1, size / 9) }, shackle)
	local body: Frame = Kit.new("Frame", {
		Name = "Body",
		Size = UDim2.fromScale(0.72, 0.5),
		Position = UDim2.fromScale(0.5, 0.95),
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundColor3 = tint,
		BorderSizePixel = 0,
		ZIndex = 4,
	}, box)
	Kit.new("UICorner", { CornerRadius = UDim.new(0.18, 0) }, body)
	return box
end

-- A check mark from two bars (no font glyph needed).
function Common.check(parent: Instance, size: number, position: UDim2, anchor: Vector2?, color: Color3?): Frame
	local tint = color or COLORS.Good
	local box: Frame = Kit.new("Frame", {
		Name = "Check",
		Size = UDim2.fromOffset(size, size),
		Position = position,
		AnchorPoint = anchor or Vector2.zero,
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, parent)
	Kit.new("Frame", {
		Name = "Short",
		Size = UDim2.fromScale(0.38, 0.16),
		Position = UDim2.fromScale(0.3, 0.64),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = 45,
		BackgroundColor3 = tint,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, box)
	Kit.new("Frame", {
		Name = "Long",
		Size = UDim2.fromScale(0.74, 0.16),
		Position = UDim2.fromScale(0.62, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = -50,
		BackgroundColor3 = tint,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, box)
	return box
end

-- The item's icon: Images.ItemIcons[id] (rendered from the real model) when uploaded, else the
-- class icon (rifle / pistol / knife / drone ...), else initials. A tracer draws a glowing streak.
function Common.itemIcon(parent: Instance, item: ShopItem, size: number, position: UDim2, anchor: Vector2?): GuiObject
	if item.collection=="Companions" then
		local image=require(script.Parent.Parent.Parent.UI.StoreArt).portrait(item.id:sub(5))
		if image then
			return Kit.new("ImageLabel",{Name="CompanionArt",Size=UDim2.fromOffset(size*1.35,size),Position=position,AnchorPoint=anchor or Vector2.zero,BackgroundTransparency=1,ImageContent=Content.fromObject(image),ScaleType=Enum.ScaleType.Fit,ZIndex=2},parent)
		end
	end
	if item.kind == "Banner" then
		local view = require(script.Parent.Parent.Parent.UI.PlayerBanner).new(parent, UDim2.fromOffset(size, size * .58), position, 2)
		view.root.AnchorPoint = anchor or Vector2.zero
		view.show(item.id)
		return view.root
	end
	if item.kind == "Charm" and (item.collection == "Landmarks" or item.collection == "Companions") then
		local model = require(script.Parent.Parent.Parent.UI.LandmarkCharm).build(item.id)
		if model then
			local frame: ViewportFrame = Kit.new("ViewportFrame", {
				Name = "ItemIcon", Size = UDim2.fromOffset(size, size), Position = position,
				AnchorPoint = anchor or Vector2.zero, BackgroundTransparency = 1, ZIndex = 2,
				Ambient = Color3.fromRGB(195, 200, 214), LightDirection = Vector3.new(-1, -1, -1),
			}, parent)
			model.Parent = frame
			frame.CurrentCamera = Kit.new("Camera", { CFrame = CFrame.new(0, .14, 3.2), FieldOfView = 32 }, frame)
			return frame
		end
	end
	local itemIcons: { [string]: string } = IMG.ItemIcons
	local sprite = itemIcons[item.id]
	if sprite and sprite ~= "" then
		local image: ImageLabel = Kit.new("ImageLabel", {
			Name = "ItemIcon",
			Size = UDim2.fromOffset(size, size),
			Position = position,
			AnchorPoint = anchor or Vector2.zero,
			BackgroundTransparency = 1,
			Image = sprite,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = 2,
		}, parent)
		return image
	end
	if item.kind == "Gadget" then
		local icon = require(script.Parent.GadgetDisplay).icon(parent, item.id, size, position, anchor)
		if icon then return icon end
	end
	if item.kind == "Tracer" then
		local holder: Frame = Kit.new("Frame", {
			Name = "ItemIcon",
			Size = UDim2.fromOffset(size, size),
			Position = position,
			AnchorPoint = anchor or Vector2.zero,
			BackgroundTransparency = 1,
			ZIndex = 2,
		}, parent)
		local color = item.color or COLORS.Text
		for index, spec in { { 0.36, 0.75 }, { 0.18, 0.4 }, { 0.08, 0 } } do
			local beam: Frame = Kit.new("Frame", {
				Name = "Beam" .. index,
				Size = UDim2.new(0.9, 0, spec[1], 0),
				Position = UDim2.fromScale(0.5, 0.5),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Rotation = -18,
				BackgroundColor3 = color,
				BackgroundTransparency = spec[2],
				BorderSizePixel = 0,
				ZIndex = 2 + index,
			}, holder)
			Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, beam)
		end
		return holder
	end
	local key = if Kit.iconId(item.icon) ~= "" then item.icon else item.id
	return Kit.icon(parent, key, UDim2.fromOffset(size, size), position, anchor, { name = "ItemIcon", zIndex = 2 })
end

-- Item lists for the loadout picker: the loadout slot ("Primary" | "Secondary" | "Melee" |
-- "Gadget1" | "Gadget2") -> available Armory items.
function Common.itemsForLoadoutSlot(slot: string): { ShopItem }
	if slot == "Gadget1" or slot == "Gadget2" then
		return Progression.itemsForSlot("Gadget")
	end
	return Progression.itemsForSlot(slot)
end

return Common
