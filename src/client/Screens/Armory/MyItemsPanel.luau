--!strict
-- MY ITEMS window (Part 2 step 3), opened from the Armory header. Three tabs:
--   COLLECTIONS  weapon skins grouped by collection (shared/Skins.luau) with owned counts
--   WISHLIST     items starred in the Armory (attribute "Wishlist"), with the total to unlock them
--   HISTORY      the last Credits purchases (attribute "PurchaseHistory", newest first)
-- Tapping a collection or wishlist row shows that item in the Armory.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Progression = require(Shared.Progression)
local Skins = require(Shared.Skins)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)
local Common = require(script.Parent.Common)

local player = Players.LocalPlayer
local MyItemsPanel = {}

local ORANGE = Color3.fromRGB(255, 122, 26)
local GOOD = Color3.fromRGB(76, 201, 133)
local MUTED = Color3.fromRGB(150, 154, 160)
local ROW_COLOR = Color3.fromRGB(28, 30, 34)

local TABS = { { id = "Collections", label = "COLLECTIONS" }, { id = "Wishlist", label = "WISHLIST" }, { id = "History", label = "HISTORY" } }

local modal: any = nil
local rowsFrame: ScrollingFrame? = nil
local summary: TextLabel? = nil
local tabs: { [string]: any } = {}
local current = "Collections"
local order = 0

local function credits(): number
	local value = player:GetAttribute("Credits")
	return if typeof(value) == "number" then value else 0
end

local function showInArmory(id: string)
	if modal then
		modal:close()
	end
	require(script.Parent.Parent.ShopScreen).open(nil, { item = id })
end

local function header(frame: ScrollingFrame, text: string)
	order += 1
	local h = Instance.new("Frame")
	h.Name = "Header"
	h.Size = UDim2.new(1, -8, 0, 22)
	h.BackgroundTransparency = 1
	h.LayoutOrder = order
	h.Parent = frame
	Kit.text(h, text, UDim2.fromScale(1, 1), UDim2.fromOffset(0, 0), nil, { textSize = 13, color = ORANGE, alignX = Enum.TextXAlignment.Left })
end

-- One row: left text (title + subtitle), right text, optional tap target.
local function row(frame: ScrollingFrame, name: string, title: string, sub: string, right: string, rightColor: Color3?, onTap: (() -> ())?)
	order += 1
	local r: GuiObject
	if onTap then
		local button = Instance.new("TextButton")
		button.Text = ""
		button.AutoButtonColor = true
		button.Activated:Connect(onTap)
		r = button
	else
		r = Instance.new("Frame")
	end
	r.Name = name
	r.Size = UDim2.new(1, -8, 0, 44)
	r.BackgroundColor3 = ROW_COLOR
	r.BackgroundTransparency = 0.2
	r.BorderSizePixel = 0
	r.LayoutOrder = order
	r.Parent = frame
	Kit.text(r, title, UDim2.new(1, -180, 0, 20), UDim2.fromOffset(8, 3), nil, { textSize = 13, alignX = Enum.TextXAlignment.Left, truncate = true })
	Kit.text(r, sub, UDim2.new(1, -180, 0, 16), UDim2.fromOffset(8, 24), nil, { textSize = 11, color = MUTED, alignX = Enum.TextXAlignment.Left, truncate = true })
	Kit.text(r, right, UDim2.fromOffset(170, 20), UDim2.new(1, -8, 0.5, 0), Vector2.new(1, 0.5), { textSize = 12, color = rightColor or ORANGE, alignX = Enum.TextXAlignment.Right, truncate = true })
end

local function itemState(id: string): (string, Color3)
	local item = Progression.shopItem(id)
	if item == nil then
		return "", MUTED
	end
	if Common.owns(id) then
		return if Common.isEquipped(item) then "EQUIPPED" else "OWNED", GOOD
	end
	if not item.forSale then
		return if item.earn then item.earn.card else "REWARD", MUTED
	end
	return Common.cr(item.price), if item.price <= credits() then ORANGE else MUTED
end

local function paintCollections(frame: ScrollingFrame)
	local owned, total = 0, 0
	header(frame, "LANDMARK CHARMS AND PLAYER BANNERS")
	for _, item in Progression.itemsForTab("Cosmetics") do
		if item.kind == "Banner" or (item.kind == "Charm" and item.collection == "Landmarks") then
			total += 1
			if Common.owns(item.id) then owned += 1 end
			local state, color = itemState(item.id)
			row(frame, "Landmark_" .. item.id, item.displayName, item.role, state, color, function()
				showInArmory(item.id)
			end)
		end
	end
	for _, collection in Skins.Collections do
		local members = {}
		local have = 0
		for _, skin in Skins.List do
			if skin.collection == collection then
				table.insert(members, skin)
				if Common.owns(skin.id) then
					have += 1
				end
			end
		end
		owned += have
		total += #members
		header(frame, string.format("%s  \u{00B7}  %d / %d OWNED", string.upper(collection), have, #members))
		for _, skin in members do
			local item = Progression.shopItem(skin.id)
			local state, color = itemState(skin.id)
			row(frame, "Skin_" .. skin.id, skin.name, if item then item.role else skin.weapon, state, color, function()
				showInArmory(skin.id)
			end)
		end
	end
	if summary then
		summary.Text = string.format("Collection items owned   %d / %d", owned, total)
	end
end

local function paintWishlist(frame: ScrollingFrame)
	local raw = player:GetAttribute("Wishlist")
	local ids = if typeof(raw) == "string" and raw ~= "" then string.split(raw, ",") else {}
	local cost = 0
	for _, id in ids do
		local item = Progression.shopItem(id)
		if item then
			local state, color = itemState(id)
			if item.forSale and not Common.owns(id) then
				cost += item.price
			end
			row(frame, "Wish_" .. id, item.displayName, Common.slotLine(item), state, color, function()
				showInArmory(id)
			end)
		end
	end
	if #ids == 0 then
		header(frame, "Nothing starred yet. Tap \u{2606} next to an item in the Armory.")
	end
	if summary then
		summary.Text = string.format("%d starred  \u{00B7}  %s to unlock them all  \u{00B7}  you have %s", #ids, Common.cr(cost), Common.cr(credits()))
	end
end

local function paintHistory(frame: ScrollingFrame)
	local raw = player:GetAttribute("PurchaseHistory")
	local ok, list = pcall(HttpService.JSONDecode, HttpService, if typeof(raw) == "string" then raw else "[]")
	if not ok or typeof(list) ~= "table" then
		list = {}
	end
	local spent = 0
	for i = #list, 1, -1 do
		local entry = list[i]
		local names = {}
		for _, id in entry.ids or {} do
			local item = Progression.shopItem(id)
			table.insert(names, if item then item.displayName else tostring(id))
		end
		spent += tonumber(entry.credits) or 0
		local when = if typeof(entry.at) == "number" and entry.at > 0 then os.date("%d %b %Y  %H:%M", entry.at) else ""
		row(frame, "Purchase_" .. i, table.concat(names, ", "), tostring(when), "-" .. Common.cr(tonumber(entry.credits) or 0), MUTED, nil)
	end
	if #list == 0 then
		header(frame, "No purchases yet.")
	end
	if summary then
		summary.Text = string.format("Last %d purchases  \u{00B7}  %s spent. Credits only; nothing here costs Robux.", #list, Common.cr(spent))
	end
end

local function paint()
	local frame = rowsFrame
	if frame == nil then
		return
	end
	for _, child in frame:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	order = 0
	for id, button in tabs do
		button:setSelected(id == current)
	end
	if current == "Collections" then
		paintCollections(frame)
	elseif current == "Wishlist" then
		paintWishlist(frame)
	else
		paintHistory(frame)
	end
end

local function build()
	modal = Kit.modal("BlacklineMyItems", {
		title = "MY ITEMS",
		size = Vector2.new(600, 340),
		exclusive = false, -- opens over the Armory without closing it
		displayOrder = 40,
	})
	local body: Frame = modal.body
	for i, spec in TABS do
		local button = Kit.button(body, spec.label, {
			name = spec.id .. "Tab",
			size = UDim2.fromOffset(124, 30),
			position = UDim2.fromOffset(8 + (i - 1) * 130, 4),
			textSize = 12,
		})
		button.Activated:Connect(function()
			current = spec.id
			paint()
		end)
		tabs[spec.id] = button
	end
	summary = Kit.text(body, "", UDim2.new(1, -412, 0, 30), UDim2.new(1, -8, 0, 4), Vector2.new(1, 0), {
		name = "Summary",
		textSize = 11,
		color = MUTED,
		alignX = Enum.TextXAlignment.Right,
		wrap = true,
	})
	local list = Instance.new("ScrollingFrame")
	list.Name = "Rows"
	list.Size = UDim2.new(1, -16, 1, -60)
	list.Position = UDim2.fromOffset(8, 54)
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.CanvasSize = UDim2.new()
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.ScrollBarThickness = 4
	list.Parent = body
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 5)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = list
	rowsFrame = list
	for _, name in { "Owned", "Skins", "Banner", "Charm", "Wishlist", "PurchaseHistory", "Credits" } do
		player:GetAttributeChangedSignal(name):Connect(function()
			if modal and modal:isOpen() then
				paint()
			end
		end)
	end
end

function MyItemsPanel.open(tab: string?)
	if modal == nil then
		build()
	end
	if tab == "Collections" or tab == "Wishlist" or tab == "History" then
		current = tab
	end
	paint()
	modal:open()
end

return MyItemsPanel
