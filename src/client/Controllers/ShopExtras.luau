--!strict
-- [Creator] Shop overlay (D18, docs/blackline/CREATOR_MODE.md 4.8). Adds to both shops without
-- editing them (Storefront.luau, ShopScreen.luau, Preview.luau and Kit.luau stay untouched):
--   * a round STATS button at the top right of the item details (StatsPopup);
--   * an IN ACTION / STATS / EQUIP NOW row under the 3D stage;
--   * a CREATOR tab in the Storefront header while creator mode is on (CreatorShop);
--   * Armory equip label fix (D17): "EQUIP  ·  NEXT SPAWN" reads "EQUIP NOW" while a live swap is
--     allowed (out of combat, swap cooldown over, alive), matching what the server will do.
-- It finds the shop instances by name (PlayerGui.Modal_Storefront / Modal_BlacklineArmory) and is a
-- safe no-op when any of them is missing. Overlay instances exist only while the shop's ScreenGui
-- is enabled; on disable or removal every instance is destroyed, every size and label it touched is
-- restored, and every connection is dropped.
-- While an IN ACTION preview is open, the shops' own animated ViewportFrames stop rendering (their
-- CurrentCamera is parked) so only one animated viewport runs at a time.
-- The server owns every result: EQUIP NOW only sends ShopEquip (or, for creators, the EquipNow
-- creator action), and the row repaints from the attributes the server writes back.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local Gadgets = require(Shared.Weapons.Gadgets)
local ItemStats = require(Shared.ItemStats)
local CreatorConfig = require(Shared.CreatorConfig)
local UIFolder = script.Parent.Parent.UI
local Kit = require(UIFolder.Kit)
local CreatorClient = require(UIFolder.CreatorClient)
local StatsPopup = require(UIFolder.StatsPopup)
local ActionPreview = require(UIFolder.ActionPreview)
local CreatorShop = require(UIFolder.CreatorShop)

type ShopItem = Progression.ShopItem
type ShopKind = "Storefront" | "Armory"

local ShopExtras = {}

local player = Players.LocalPlayer
local UI = CreatorConfig.Ui
local FONTS = Kit.Fonts

-- Presentation (base pixels before the shops' UIScale; positions from the contract, section 4.8).
local EQUIP_NEXT_SPAWN = "EQUIP  \u{B7}  NEXT SPAWN"
local EQUIP_NOW = "EQUIP NOW"
local EQUIPPING_SECONDS = 1.2 -- "EQUIPPING..." hint until the server's attributes answer
local LABEL_POLL_SECONDS = 0.25 -- re-check the live-swap window while the Armory is open
local MIN_HIT = Kit.Layout.MinTouch
local ROW_BUTTON_W = 82
local ROW_GAP = 6
local ROW_W = ROW_BUTTON_W * 3 + ROW_GAP * 2
local TAB_MAX_W = 96
local TAB_FALLBACK = Vector2.new(544, 0)
local CLOSE_W = 44
local STORE_RARITY_W = 200
local STORE_NAME_W_TOUCH = 196
local MODAL_NAMES: { [string]: ShopKind } = {
	Modal_Storefront = "Storefront",
	Modal_BlacklineArmory = "Armory",
}
local EQUIPPABLE: { [string]: boolean } = { Weapon = true, Melee = true, Gadget = true }

----------------------------------------------------------------------------------------------------
-- Item identity

local byName: { [string]: string }? = nil

-- Weapons / melee / gadgets win a name clash, then companions, then cosmetics.
local function rank(item: ShopItem): number
	if EQUIPPABLE[item.kind] then
		return 3
	elseif string.sub(item.id, 1, 4) == "pet_" then
		return 2
	end
	return 1
end

local function idForName(text: string): string?
	local map = byName
	if map == nil then
		local built: { [string]: string } = {}
		for id, item in Progression.ShopCatalog do
			local key = string.upper(item.displayName)
			local current = built[key]
			if current == nil then
				built[key] = id
			else
				local other = Progression.ShopCatalog[current]
				if other == nil or rank(item) > rank(other) or (rank(item) == rank(other) and id < current) then
					built[key] = id
				end
			end
		end
		byName = built
		map = built
	end
	return map[string.upper(text)]
end

local RICH_UNESCAPE: { [string]: string } = {
	["&amp;"] = "&",
	["&lt;"] = "<",
	["&gt;"] = ">",
	["&quot;"] = '"',
	["&apos;"] = "'",
}

-- The Armory's rich-text title ("AR-47 Vandal <font ...>/</font>") as plain text: "AR-47 Vandal".
local function plainTitle(text: string): string
	local plain = string.gsub(text, "<[^>]->", "")
	plain = string.gsub(plain, "&%a+;", function(entity: string): string
		return RICH_UNESCAPE[entity] or entity
	end)
	plain = string.match(plain, "^%s*(.-)%s*$") or plain
	plain = string.gsub(plain, "%s*/$", "")
	return plain
end

----------------------------------------------------------------------------------------------------
-- Player state (the attributes the shops read)

local function ownedSet(): { [string]: boolean }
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

local function weaponIn(slot: string): string?
	for _, name in { "Equipped_" .. slot, "Loadout_" .. slot } do
		local value = player:GetAttribute(name)
		if typeof(value) == "string" and value ~= "" then
			return value
		end
	end
	return Progression.DefaultEquipped[slot]
end

local function gadgetIn(slot: Gadgets.Slot): string?
	local queued = player:GetAttribute("Queued_" .. slot)
	if typeof(queued) == "string" and Gadgets.get(queued) ~= nil then
		return queued
	end
	return Gadgets.equippedId(player, slot)
end

local function isEquipped(item: ShopItem): boolean
	if item.kind == "Gadget" then
		return gadgetIn("Gadget1") == item.id or gadgetIn("Gadget2") == item.id
	end
	return weaponIn(item.slot) == item.id
end

-- A server-time attribute (0 when missing or junk), as LoadoutController reads it.
local function serverTime(name: string): number
	local value = player:GetAttribute(name)
	if typeof(value) == "number" and value == value and value < math.huge then
		return value
	end
	return 0
end

-- D17: the server swaps a live pick at once (LoadoutSystem canSwapLive) when this is true.
local function liveSwapAllowed(): boolean
	local now = workspace:GetServerTimeNow()
	if serverTime("Loadout_CombatUntil") > now or serverTime("Loadout_SwapReadyAt") > now then
		return false
	end
	local character = player.Character
	if character == nil then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return false
	end
	if character:GetAttribute("Downed") or character:GetAttribute("BellvineHeld") ~= nil or character:GetAttribute("DragonRider") ~= nil then
		return false
	end
	local frozenUntil = character:GetAttribute("FrozenUntil")
	return not (typeof(frozenUntil) == "number" and frozenUntil > now)
end

----------------------------------------------------------------------------------------------------
-- Small UI pieces

type Chip = { root: TextButton, label: TextLabel, stroke: UIStroke }

-- A compact pill button for the action row (Kit.button keeps a 44 px minimum the desktop row is
-- shorter than; on touch the row is 44 px tall).
local function chip(parent: Instance, name: string, text: string, order: number, height: number): Chip
	local root = Instance.new("TextButton")
	root.Name = name
	root.Text = ""
	root.AutoButtonColor = false
	root.Size = UDim2.fromOffset(ROW_BUTTON_W, height)
	root.BackgroundColor3 = UI.Glass
	root.BackgroundTransparency = UI.GlassTransparency
	root.BorderSizePixel = 0
	root.LayoutOrder = order
	root.ZIndex = 10
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = root
	local stroke = Instance.new("UIStroke")
	stroke.Color = UI.Cyan
	stroke.Thickness = 1
	stroke.Transparency = 0.25
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = root
	local label = Kit.text(root, text, UDim2.new(1, -8, 1, 0), UDim2.fromOffset(4, 0), nil, {
		name = "Label",
		font = FONTS.Heavy,
		maxTextSize = 12,
		color = UI.Text,
		zIndex = 11,
	})
	root.Parent = parent
	return { root = root, label = label, stroke = stroke }
end

-- The round STATS button: a three-bar glyph in a circle. `visual` is the drawn size; the hit area
-- is never below Kit.Layout.MinTouch on touch screens.
local function statsButton(parent: Instance, center: UDim2, visual: number, touch: boolean): TextButton
	local hit = if touch then math.max(visual, MIN_HIT) else visual
	local root = Instance.new("TextButton")
	root.Name = "CreatorStatsButton"
	root.Text = ""
	root.AutoButtonColor = false
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromOffset(hit, hit)
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = center
	root.ZIndex = 20
	local face = Instance.new("Frame")
	face.Name = "Face"
	face.AnchorPoint = Vector2.new(0.5, 0.5)
	face.Position = UDim2.fromScale(0.5, 0.5)
	face.Size = UDim2.fromOffset(visual, visual)
	face.BackgroundColor3 = UI.Glass
	face.BackgroundTransparency = 0.1
	face.BorderSizePixel = 0
	face.ZIndex = 20
	face.Parent = root
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = face
	local stroke = Instance.new("UIStroke")
	stroke.Color = UI.Cyan
	stroke.Thickness = 1.5
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = face
	for i, height in { 0.28, 0.5, 0.38 } do
		local bar = Instance.new("Frame")
		bar.Name = "Bar" .. i
		bar.AnchorPoint = Vector2.new(0.5, 1)
		bar.Position = UDim2.fromScale(0.3 + (i - 1) * 0.2, 0.72)
		bar.Size = UDim2.fromScale(0.12, height)
		bar.BackgroundColor3 = if i == 2 then UI.Magenta else UI.Cyan
		bar.BorderSizePixel = 0
		bar.ZIndex = 21
		bar.Parent = face
	end
	root.Parent = parent
	return root
end

----------------------------------------------------------------------------------------------------
-- Mounts (one per enabled shop modal)

type Mount = {
	kind: ShopKind,
	gui: ScreenGui,
	alive: boolean,
	instances: { Instance },
	connections: { RBXScriptConnection },
	restores: { () -> () },
	itemId: string?,
	inAction: Chip?,
	stats: Chip?,
	equip: Chip?,
	statsRound: TextButton?,
	tab: TextButton?,
	equippingUntil: number,
	suppressed: { [ViewportFrame]: Camera },
	viewports: () -> { ViewportFrame },
	openedPreview: boolean,
	openedStats: boolean,
}

local mounts: { [ScreenGui]: Mount } = {}
local watched: { [ScreenGui]: { RBXScriptConnection } } = {}

local function child(parent: Instance?, name: string, className: string): Instance?
	if parent == nil then
		return nil
	end
	local found = parent:FindFirstChild(name)
	if found and found:IsA(className) then
		return found
	end
	return nil
end

-- Park / restore the shop's own animated viewports while an IN ACTION preview runs.
local function suppress(mount: Mount, on: boolean)
	if on then
		for _, viewport in mount.viewports() do
			local camera = viewport.CurrentCamera
			if camera and mount.suppressed[viewport] == nil then
				mount.suppressed[viewport] = camera
				viewport.CurrentCamera = nil
			end
		end
	else
		for viewport, camera in mount.suppressed do
			if viewport.CurrentCamera == nil and viewport.Parent ~= nil then
				viewport.CurrentCamera = camera
			end
		end
		table.clear(mount.suppressed)
	end
end

local function itemOf(mount: Mount): ShopItem?
	local id = mount.itemId
	return if id then Progression.shopItem(id) else nil
end

-- Repaints the row and the round button for the current item.
local function paintRow(mount: Mount)
	if not mount.alive then
		return
	end
	local id = mount.itemId
	local hasStats = id ~= nil and ItemStats.forId(id) ~= nil
	local spec = if id then ActionPreview.specFor(id) else nil
	local inAction = mount.inAction
	if inAction then
		inAction.root.Visible = spec ~= nil
	end
	local stats = mount.stats
	if stats then
		stats.root.Visible = hasStats
	end
	local round = mount.statsRound
	if round then
		round.Visible = hasStats
	end
	local equip = mount.equip
	if equip then
		local item = itemOf(mount)
		local creator = CreatorClient.isEnabled()
		local show = item ~= nil
			and EQUIPPABLE[item.kind] == true
			and Progression.isAvailable(item.id)
			and Progression.owns(ownedSet(), item.id)
			and not isEquipped(item)
		equip.root.Visible = show
		local busy = os.clock() < mount.equippingUntil
		equip.label.Text = if busy then "EQUIPPING..." else EQUIP_NOW
		equip.root.Active = not busy
		equip.stroke.Color = if creator then UI.Magenta else UI.Cyan
	end
end

-- `closePopups`: the shop itself closed (not a rebuild), so close the pop-ups this overlay opened.
local function unmount(mount: Mount, closePopups: boolean)
	if not mount.alive then
		return
	end
	mount.alive = false
	if mounts[mount.gui] == mount then
		mounts[mount.gui] = nil
	end
	suppress(mount, false)
	for _, restore in mount.restores do
		pcall(restore)
	end
	table.clear(mount.restores)
	for _, conn in mount.connections do
		conn:Disconnect()
	end
	table.clear(mount.connections)
	for _, instance in mount.instances do
		instance:Destroy()
	end
	table.clear(mount.instances)
	if not closePopups then
		return
	end
	if mount.openedPreview and ActionPreview.isOpen() then
		ActionPreview.close()
	end
	if mount.openedStats and StatsPopup.isOpen() then
		StatsPopup.close()
	end
end

local function onEquip(mount: Mount)
	local item = itemOf(mount)
	if item == nil or not EQUIPPABLE[item.kind] or os.clock() < mount.equippingUntil then
		return
	end
	if not Progression.owns(ownedSet(), item.id) then
		return
	end
	if CreatorClient.isEnabled() then
		-- Creators skip the combat / swap-cooldown checks: the server swaps it at once (D17).
		local slot = if item.kind == "Gadget" then "Gadget1" else item.slot
		if not CreatorClient.action("EquipNow", slot, item.id) then
			return
		end
	else
		Net.event("ShopEquip"):FireServer(item.id)
	end
	mount.equippingUntil = os.clock() + EQUIPPING_SECONDS
	paintRow(mount)
	task.delay(EQUIPPING_SECONDS + 0.05, function()
		paintRow(mount)
	end)
end

-- Builds the IN ACTION / STATS / EQUIP NOW row inside `parent`.
local function buildRow(mount: Mount, parent: Instance, size: UDim2, position: UDim2, anchor: Vector2, height: number)
	local row = Instance.new("Frame")
	row.Name = "CreatorActionRow"
	row.Size = size
	row.Position = position
	row.AnchorPoint = anchor
	row.BackgroundTransparency = 1
	row.ZIndex = 10
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Padding = UDim.new(0, ROW_GAP)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = row
	local inAction = chip(row, "InAction", "IN ACTION", 1, height)
	local stats = chip(row, "Stats", "STATS", 2, height)
	local equip = chip(row, "EquipNow", EQUIP_NOW, 3, height)
	equip.root.BackgroundColor3 = UI.Cyan:Lerp(Color3.new(0, 0, 0), 0.45)
	equip.root.BackgroundTransparency = 0.05
	mount.inAction = inAction
	mount.stats = stats
	mount.equip = equip
	table.insert(mount.connections, inAction.root.Activated:Connect(function()
		local id = mount.itemId
		local spec = if id then ActionPreview.specFor(id) else nil
		if spec then
			-- After open(): open() closes any earlier preview first, and that Changed(false)
			-- clears every mount's flag.
			ActionPreview.open(spec)
			mount.openedPreview = ActionPreview.isOpen()
		end
	end))
	table.insert(mount.connections, stats.root.Activated:Connect(function()
		local id = mount.itemId
		if id and StatsPopup.openId(id) then
			mount.openedStats = true
		end
	end))
	table.insert(mount.connections, equip.root.Activated:Connect(function()
		onEquip(mount)
	end))
	row.Parent = parent
	table.insert(mount.instances, row)
end

local function addStatsRound(mount: Mount, parent: Instance, center: UDim2, visual: number, touch: boolean)
	local round = statsButton(parent, center, visual, touch)
	mount.statsRound = round
	table.insert(mount.instances, round)
	table.insert(mount.connections, round.Activated:Connect(function()
		local id = mount.itemId
		if id and StatsPopup.openId(id) then
			mount.openedStats = true
		end
	end))
end

-- Shrinks a GuiObject's width (offset) for the overlay's life; restores it on unmount.
local function shrinkWidth(mount: Mount, target: GuiObject, offsetX: number, absolute: boolean)
	local original = target.Size
	if absolute then
		target.Size = UDim2.new(original.X.Scale, offsetX, original.Y.Scale, original.Y.Offset)
	else
		target.Size = UDim2.new(original.X.Scale, original.X.Offset + offsetX, original.Y.Scale, original.Y.Offset)
	end
	table.insert(mount.restores, function()
		target.Size = original
	end)
end

local function newMount(kind: ShopKind, gui: ScreenGui): Mount
	return {
		kind = kind,
		gui = gui,
		alive = true,
		instances = {},
		connections = {},
		restores = {},
		itemId = nil,
		inAction = nil,
		stats = nil,
		equip = nil,
		statsRound = nil,
		tab = nil,
		equippingUntil = 0,
		suppressed = {},
		viewports = function(): { ViewportFrame }
			return {}
		end,
		openedPreview = false,
		openedStats = false,
	}
end

local function paintTab(mount: Mount)
	local tab = mount.tab
	if tab then
		tab.Visible = CreatorClient.isEnabled()
	end
end

-- The CREATOR tab right of the Storefront's Navigation buttons (or at Body (544, 0) when the gap
-- before the close button is too narrow).
local function buildTab(mount: Mount, panel: GuiObject, body: GuiObject, navigation: GuiObject)
	local right = 0
	for _, button in navigation:GetChildren() do
		if button:IsA("GuiObject") then
			right = math.max(right, button.Position.X.Offset + button.Size.X.Offset)
		end
	end
	local x = body.Position.X.Offset + navigation.Position.X.Offset + right + 3
	local closeLeft = panel.Size.X.Offset - 4 - CLOSE_W
	local width = math.min(TAB_MAX_W, closeLeft - 3 - x)
	-- 41 px tall like the Navigation buttons; on touch screens 44 px (Kit.Layout.MinTouch).
	local height = if Kit.isTouch() then MIN_HIT else 41
	local top = if Kit.isTouch() then 3 else 5
	local parent: GuiObject = panel
	local position = UDim2.fromOffset(x, top)
	if width < MIN_HIT then
		parent = body
		position = UDim2.fromOffset(TAB_FALLBACK.X, TAB_FALLBACK.Y)
		width = MIN_HIT
	end
	local tab = Instance.new("TextButton")
	tab.Name = "CreatorTab"
	tab.Text = ""
	tab.AutoButtonColor = false
	tab.Size = UDim2.fromOffset(width, height)
	tab.Position = position
	tab.BackgroundColor3 = UI.Glass
	tab.BackgroundTransparency = 0.1
	tab.BorderSizePixel = 0
	tab.ZIndex = 20
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = tab
	local stroke = Instance.new("UIStroke")
	stroke.Color = UI.Magenta
	stroke.Thickness = 1.5
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = tab
	Kit.text(tab, "CREATOR", UDim2.new(1, -6, 1, -10), UDim2.fromOffset(3, 5), nil, {
		name = "Label",
		font = FONTS.Heavy,
		maxTextSize = 13,
		color = UI.Magenta,
		zIndex = 21,
	})
	tab.Parent = parent
	mount.tab = tab
	table.insert(mount.instances, tab)
	table.insert(mount.connections, tab.Activated:Connect(function()
		CreatorShop.open()
	end))
	paintTab(mount)
end

local function mountStorefront(gui: ScreenGui, mount: Mount): boolean
	local panel = child(gui, "Panel", "GuiObject")
	local body = child(panel, "Body", "GuiObject")
	local details = child(body, "Details", "GuiObject")
	local showroom = child(body, "Showroom", "GuiObject")
	local navigation = child(body, "Navigation", "GuiObject")
	local itemName = child(details, "ItemName", "TextLabel")
	local rarity = child(details, "Rarity", "GuiObject")
	if panel == nil or body == nil or details == nil or showroom == nil or itemName == nil then
		return false
	end
	local panelObj = panel :: GuiObject
	local bodyObj = body :: GuiObject
	local detailsObj = details :: GuiObject
	local showroomObj = showroom :: GuiObject
	local nameLabel = itemName :: TextLabel
	local touch = Kit.isTouch()
	mount.viewports = function(): { ViewportFrame }
		local list: { ViewportFrame } = {}
		for _, d in showroomObj:GetDescendants() do
			if d:IsA("ViewportFrame") then
				table.insert(list, d)
			end
		end
		return list
	end

	-- STATS round button: desktop 30x30 at (226, 5); touch 40x40 at (216, 2).
	local visual = if touch then 40 else 30
	local corner = if touch then Vector2.new(216, 2) else Vector2.new(226, 5)
	addStatsRound(mount, detailsObj, UDim2.fromOffset(corner.X + visual / 2, corner.Y + visual / 2), visual, touch)
	if rarity then
		shrinkWidth(mount, rarity :: GuiObject, STORE_RARITY_W, true)
	end
	if touch then
		shrinkWidth(mount, nameLabel, STORE_NAME_W_TOUCH, true)
	end

	-- Row: x 120..378 in the Showroom; desktop h34 at y188, touch h44 at y180.
	local height = if touch then 44 else 34
	buildRow(mount, showroomObj, UDim2.fromOffset(ROW_W, height), UDim2.fromOffset(120, if touch then 180 else 188), Vector2.zero, height)

	if navigation then
		buildTab(mount, panelObj, bodyObj, navigation :: GuiObject)
	end

	local function readItem()
		mount.itemId = if nameLabel.Text ~= "" then idForName(nameLabel.Text) else nil
		paintRow(mount)
	end
	table.insert(mount.connections, nameLabel:GetPropertyChangedSignal("Text"):Connect(readItem))
	readItem()
	return true
end

local function mountArmory(gui: ScreenGui, mount: Mount): boolean
	local panel = child(gui, "Panel", "GuiObject")
	local body = child(panel, "Body", "GuiObject")
	local detail = child(body, "Detail", "GuiObject")
	local preview = child(body, "Preview", "GuiObject")
	local itemName = child(detail, "ItemName", "TextLabel")
	if body == nil or detail == nil or itemName == nil then
		return false
	end
	local detailObj = detail :: GuiObject
	local nameLabel = itemName :: TextLabel
	local touch = Kit.isTouch()
	mount.viewports = function(): { ViewportFrame }
		local root = child(body, "Preview", "GuiObject")
		local viewport = child(root, "Viewport", "ViewportFrame")
		return if viewport then { viewport :: ViewportFrame } else {}
	end

	-- STATS round button left of the Wishlist star: 30x30 (touch 36x36), right edge at (1, -44).
	local visual = if touch then 36 else 30
	addStatsRound(mount, detailObj, UDim2.new(1, -44 - visual / 2, 0, 3 + visual / 2), visual, touch)
	-- Keep the long title clear of the new button (restored on unmount).
	shrinkWidth(mount, nameLabel, -(visual + 4), false)

	if preview then
		local height = if touch then 44 else 34
		buildRow(mount, preview :: GuiObject, UDim2.fromOffset(ROW_W, height), UDim2.new(0.5, 0, 1, -6), Vector2.new(0.5, 1), height)
	end

	local function readItem()
		local plain = plainTitle(nameLabel.Text)
		mount.itemId = if plain ~= "" then idForName(plain) else nil
		paintRow(mount)
	end
	table.insert(mount.connections, nameLabel:GetPropertyChangedSignal("Text"):Connect(readItem))
	readItem()

	-- D17 equip label: "EQUIP  ·  NEXT SPAWN" -> "EQUIP NOW" while a live swap is allowed.
	-- The Armory never shows exactly "EQUIP NOW", so that text is always this overlay's own write;
	-- that keeps the hook right under deferred signal behaviour too.
	local primary = child(detailObj, "Primary", "GuiObject")
	local content = child(primary, "Content", "GuiObject")
	local labelInstance = child(content, "Label", "TextLabel")
	if labelInstance then
		local label = labelInstance :: TextLabel
		local shopText = if label.Text == EQUIP_NOW then EQUIP_NEXT_SPAWN else label.Text -- the Armory's own text
		local function evaluate()
			if not mount.alive or label.Parent == nil then
				return
			end
			local want = if shopText == EQUIP_NEXT_SPAWN and liveSwapAllowed() then EQUIP_NOW else shopText
			if label.Text ~= want then
				label.Text = want
			end
		end
		table.insert(mount.connections, label:GetPropertyChangedSignal("Text"):Connect(function()
			local text = label.Text
			if text == EQUIP_NOW then
				return
			end
			shopText = text
			evaluate()
		end))
		for _, name in { "Loadout_CombatUntil", "Loadout_SwapReadyAt" } do
			table.insert(mount.connections, player:GetAttributeChangedSignal(name):Connect(evaluate))
		end
		-- Time passing opens the window too (combat timers run out): a light poll while mounted.
		task.spawn(function()
			while mount.alive do
				evaluate()
				task.wait(LABEL_POLL_SECONDS)
			end
		end)
		table.insert(mount.restores, function()
			if label.Parent ~= nil and label.Text == EQUIP_NOW then
				label.Text = shopText
			end
		end)
	end
	return true
end

local function mount(gui: ScreenGui)
	local existing = mounts[gui]
	local openedPreview, openedStats = false, false
	if existing then
		-- A rebuild (layout change): keep the pop-ups and remember who opened them.
		openedPreview, openedStats = existing.openedPreview, existing.openedStats
		unmount(existing, false)
	end
	if not gui.Enabled or gui.Parent == nil then
		return
	end
	local kind = MODAL_NAMES[gui.Name]
	if kind == nil then
		return
	end
	local m = newMount(kind, gui)
	local ok, result = pcall(function(): boolean
		return if kind == "Storefront" then mountStorefront(gui, m) else mountArmory(gui, m)
	end)
	if not ok or result ~= true then
		if not ok then
			warn("[Creator] shop overlay skipped: " .. tostring(result))
		end
		-- Drop whatever was built before the shop turned out to be missing a piece.
		unmount(m, false)
		return
	end
	m.openedPreview = openedPreview and ActionPreview.isOpen()
	m.openedStats = openedStats and StatsPopup.isOpen()
	mounts[gui] = m
	-- Attribute changes that move the row (ownership, loadout, creator mode).
	table.insert(m.connections, player.AttributeChanged:Connect(function(name: string)
		if name == "Owned"
			or string.sub(name, 1, 9) == "Equipped_"
			or string.sub(name, 1, 8) == "Loadout_" and name ~= "Loadout_CombatUntil" and name ~= "Loadout_SwapReadyAt"
			or string.sub(name, 1, 7) == "Queued_"
		then
			m.equippingUntil = 0
			paintRow(m)
		end
	end))
	if ActionPreview.isOpen() then
		suppress(m, true)
	end
end

local function remount(gui: ScreenGui)
	task.defer(function()
		if gui.Enabled and gui.Parent ~= nil then
			mount(gui)
		end
	end)
end

local function watch(instance: Instance)
	if not instance:IsA("ScreenGui") or MODAL_NAMES[instance.Name] == nil then
		return
	end
	local gui = instance :: ScreenGui
	if watched[gui] then
		return
	end
	local conns: { RBXScriptConnection } = {}
	watched[gui] = conns
	table.insert(conns, gui:GetPropertyChangedSignal("Enabled"):Connect(function()
		if gui.Enabled then
			-- The shop fills its body right after enabling: build the overlay a moment later.
			remount(gui)
		else
			local m = mounts[gui]
			if m then
				unmount(m, true)
			end
		end
	end))
	table.insert(conns, gui.AncestryChanged:Connect(function()
		if gui.Parent ~= nil then
			return
		end
		local m = mounts[gui]
		if m then
			unmount(m, true)
		end
		local list = watched[gui]
		watched[gui] = nil
		if list then
			for _, conn in list do
				conn:Disconnect()
			end
		end
	end))
	if gui.Enabled then
		remount(gui)
	end
end

----------------------------------------------------------------------------------------------------
-- Lifecycle

function ShopExtras.init()
	CreatorClient.ensure()
end

function ShopExtras.start()
	CreatorClient.CreatorShopRequested:Connect(function()
		CreatorShop.open()
	end)
	CreatorClient.Changed:Connect(function(key: string)
		if key ~= "CreatorMode" then
			return
		end
		for _, m in mounts do
			paintTab(m)
			paintRow(m)
		end
	end)
	ActionPreview.Changed:Connect(function(open: boolean)
		for _, m in mounts do
			suppress(m, open == true)
			if not open then
				m.openedPreview = false
			end
		end
	end)
	-- Touch / desktop layouts differ: rebuild open overlays when the UI scale changes.
	Kit.ScaleChanged:Connect(function()
		for gui in mounts do
			remount(gui)
		end
	end)
	local playerGui = player:WaitForChild("PlayerGui")
	playerGui.ChildAdded:Connect(watch)
	for _, instance in playerGui:GetChildren() do
		watch(instance)
	end
end

return ShopExtras
