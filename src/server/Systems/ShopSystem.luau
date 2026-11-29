--!strict
-- BLACKLINE shop, daily supplies and settings, server side (docs/blackline/FLOW_SPEC.md).
-- Credits only: nothing is ever sold for Robux and no developer products exist.
--
-- Remotes (client -> server)
--   ShopBuy(itemIds: {string})   a cart, all or nothing. Every id must be in
--     Progression.ShopCatalog, not free, not owned, listed once, at most Progression.MaxCartItems,
--     and the total must fit the player's Credits. Then Credits drop and the items become owned in
--     one profile update.
--   ShopEquip(itemId)            a tracer the player owns (or the free default) becomes `tracer`;
--     a gadget goes through LoadoutSystem.equipGadget (ownership and slot rules).
--   DailyClaim()                 grants Progression.DailySupplies.credits once per cooldown.
--   SettingsSave(settings)       a map of known setting names (Progression.Settings) to values.
--     Unknown keys and mistyped values are ignored, numbers are clamped and snapped.
--
-- Every request answers with FlowNotice(kind, text). Kinds (a kind ending in "Error" is a failure):
--   ShopBought / ShopError, ShopEquipped / ShopEquipError, DailyClaimed / DailyError,
--   SettingsSaved / SettingsError.
-- ShopBought's text lists the bought display names; the new state arrives as the Credits / Owned /
-- Tracer / Equipped_* / DailyReadyAt / Setting_* player attributes (DataService mirror).
--
-- A Volatile profile (failed load, see DataService) refuses purchases and daily claims so nobody
-- spends or earns Credits that would vanish when they leave.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local DataService = require(script.Parent.DataService)
local LoadoutSystem = require(script.Parent.LoadoutSystem)

local ShopSystem = {}

-- Anti-spam, not tuning. Each remote has its own window per player.
local RATE_WINDOW = 1 -- seconds
local RATE_MAX = 4 -- requests per window per remote
local MAX_ID_LENGTH = 64
local MAX_SETTINGS_KEYS = 32
local MAX_KEY_LENGTH = 40

type Window = { count: number, startedAt: number }
local windows: { [Player]: { [string]: Window } } = {}

local function allow(player: Player, remote: string): boolean
	local now = os.clock()
	local byRemote = windows[player]
	if byRemote == nil then
		byRemote = {}
		windows[player] = byRemote
	end
	local map = byRemote :: { [string]: Window }
	local window = map[remote]
	if window == nil or now - window.startedAt >= RATE_WINDOW then
		window = { count = 0, startedAt = now }
		map[remote] = window
	end
	local current = window :: Window
	current.count += 1
	return current.count <= RATE_MAX
end

local function notice(player: Player, kind: string, text: string)
	Net.event("FlowNotice"):FireClient(player, kind, text)
end

local function isId(value: any): boolean
	return typeof(value) == "string" and #value > 0 and #value <= MAX_ID_LENGTH
end

-- ShopBuy ------------------------------------------------------------------------------------------

-- Reads the cart as a list of unique ids; nil when the payload is malformed.
local function readCart(itemIds: any): { string }?
	if typeof(itemIds) ~= "table" then
		return nil
	end
	local limit = Progression.MaxCartItems
	local list: { string } = {}
	local seen: { [string]: boolean } = {}
	local n = 0
	for key, value in itemIds do
		n += 1
		if n > limit then
			return nil
		end
		if typeof(key) ~= "number" or key ~= math.floor(key) or key < 1 or key > limit then
			return nil
		end
		if not isId(value) then
			return nil
		end
		local id = value :: string
		if not seen[id] then
			seen[id] = true
			table.insert(list, id)
		end
	end
	if #list == 0 then
		return nil
	end
	return list
end

local function onBuy(player: Player, itemIds: any)
	if not allow(player, "ShopBuy") then
		return
	end
	local cart = readCart(itemIds)
	if cart == nil then
		notice(player, "ShopError", "That cart couldn't be read.")
		return
	end
	local profile = DataService.get(player)
	if profile == nil then
		notice(player, "ShopError", "Your profile is still loading.")
		return
	end
	if DataService.isVolatile(player) then
		notice(player, "ShopError", "The shop is unavailable because your progress didn't load.")
		return
	end

	local total = 0
	local names: { string } = {}
	for _, id in cart :: { string } do
		local item = Progression.shopItem(id)
		if item == nil then
			notice(player, "ShopError", "An item in your cart isn't for sale.")
			return
		end
		if item.free or Progression.owns(profile.owned, id) then
			notice(player, "ShopError", item.displayName .. " is already yours.")
			return
		end
		total += item.price
		table.insert(names, item.displayName)
	end
	if total > profile.credits then
		notice(player, "ShopError", string.format("Not enough Credits: %d needed, %d available.", total, profile.credits))
		return
	end

	local bought = false
	DataService.update(player, function(data)
		-- Re-checked inside the update: nothing between the checks above and here yields, but
		-- keeping the rule next to the write makes it impossible to spend into the negative.
		if total > data.credits then
			return
		end
		data.credits -= total
		for _, id in cart :: { string } do
			data.owned[id] = true
		end
		bought = true
	end)
	if bought then
		notice(player, "ShopBought", table.concat(names, ", "))
	else
		notice(player, "ShopError", "The purchase didn't go through.")
	end
end

-- ShopEquip ----------------------------------------------------------------------------------------

local function onEquip(player: Player, itemId: any)
	if not allow(player, "ShopEquip") then
		return
	end
	if not isId(itemId) then
		return
	end
	local id = itemId :: string
	local item = Progression.shopItem(id)
	if item == nil then
		notice(player, "ShopEquipError", "That item can't be equipped.")
		return
	end
	local profile = DataService.get(player)
	if profile == nil then
		notice(player, "ShopEquipError", "Your profile is still loading.")
		return
	end
	if not Progression.owns(profile.owned, id) then
		notice(player, "ShopEquipError", "Buy " .. item.displayName .. " first.")
		return
	end
	if item.kind == "Tracer" then
		DataService.update(player, function(data)
			data.equipped.tracer = id
		end)
		notice(player, "ShopEquipped", item.displayName)
	elseif item.kind == "Gadget" then
		local ok, reason = LoadoutSystem.equipGadget(player, id)
		if ok then
			notice(player, "ShopEquipped", item.displayName)
		else
			notice(player, "ShopEquipError", reason or "That gadget can't be equipped.")
		end
	end
end

-- DailyClaim ---------------------------------------------------------------------------------------

local function onDaily(player: Player)
	if not allow(player, "DailyClaim") then
		return
	end
	local profile = DataService.get(player)
	if profile == nil then
		notice(player, "DailyError", "Your profile is still loading.")
		return
	end
	if DataService.isVolatile(player) then
		notice(player, "DailyError", "Daily supplies are unavailable because your progress didn't load.")
		return
	end
	local now = workspace:GetServerTimeNow()
	local readyAt = Progression.dailyReadyAt(profile.dailyClaimedAt)
	if now < readyAt then
		local remaining = readyAt - now
		local hours = math.floor(remaining / 3600)
		local minutes = math.ceil((remaining - hours * 3600) / 60)
		if minutes >= 60 then
			hours += 1
			minutes -= 60
		end
		notice(player, "DailyError", string.format("Daily supplies are ready in %dh %02dm.", hours, minutes))
		return
	end
	local amount = Progression.DailySupplies.credits
	DataService.update(player, function(data)
		data.credits += amount
		data.dailyClaimedAt = math.floor(now)
	end)
	notice(player, "DailyClaimed", string.format("+%d Credits", amount))
end

-- SettingsSave -------------------------------------------------------------------------------------

local function onSettings(player: Player, settings: any)
	if not allow(player, "SettingsSave") then
		return
	end
	if typeof(settings) ~= "table" then
		return
	end
	local clean: { [string]: number | boolean } = {}
	local n = 0
	for key, value in settings do
		n += 1
		if n > MAX_SETTINGS_KEYS then
			notice(player, "SettingsError", "Too many settings in one save.")
			return
		end
		if typeof(key) == "string" and #key <= MAX_KEY_LENGTH then
			local ok, cleaned = Progression.cleanSetting(key, value)
			if ok and cleaned ~= nil then
				clean[key] = cleaned
			end
		end
	end
	if next(clean) == nil then
		notice(player, "SettingsError", "Nothing to save.")
		return
	end
	local saved = DataService.update(player, function(data)
		for key, value in clean do
			data.settings[key] = value
		end
	end)
	if saved then
		notice(player, "SettingsSaved", "Settings saved.")
	else
		notice(player, "SettingsError", "Your profile is still loading.")
	end
end

function ShopSystem.init()
	Net.event("ShopBuy").OnServerEvent:Connect(onBuy)
	Net.event("ShopEquip").OnServerEvent:Connect(onEquip)
	Net.event("DailyClaim").OnServerEvent:Connect(onDaily)
	Net.event("SettingsSave").OnServerEvent:Connect(onSettings)
	Players.PlayerRemoving:Connect(function(player: Player)
		windows[player] = nil
	end)
end

return ShopSystem
