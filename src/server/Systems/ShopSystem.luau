--!strict
-- BLACKLINE Armory, daily supplies and settings, server side (docs/blackline/EQUIPMENT_SPEC.md
-- sections 5 and 6, docs/blackline/FLOW_SPEC.md). Credits only: nothing is ever sold for Robux and
-- no developer products exist.
-- (The separate Design Shop, Systems/OutfitSystem, offers real Roblox catalog items through Roblox's own
-- purchase window; it sells no game items.)
--
-- Remotes (client -> server)
--   ShopBuy(itemIds: {string})   a cart, all or nothing. Every id must be in
--     Progression.ShopCatalog, for sale (Progression.isForSale: available in game, not free, not a
--     daily-only reward), not owned, listed once, at most Progression.MaxCartItems, and the total
--     must fit the player's Credits. Then Credits drop and the items become owned in one profile
--     update. Buying works in any FlowState; it never equips anything.
--   ShopEquip(itemId)            an owned item goes to its slot:
--     weapons and melee through LoadoutSystem.select (Primary / Secondary / Melee): in HQ or the
--       briefing it is the loadout at once; during live play it is used from the next spawn
--       (WeaponSystem.setPreferred);
--     gadgets through LoadoutSystem.equipGadget (Gadget1 / Gadget2);
--     tracers and charms straight into the profile (equipped.tracer / equipped.charm);
--     weapon skins into equipped["skin:<weaponId>"]; equipping the skin already on toggles it off.
--   ShopWishlist(itemId, on)     stars / unstars an Armory item that isn't owned yet (max
--     DataService.MaxWishlist). Buying an item takes it off the wishlist.
--   Every Credits purchase is added to profile.purchases (newest DataService.MaxPurchases kept).
--   DailyClaim()                 claims today's daily supplies (Progression.dailyStatus /
--     Progression.dailyReward): Credits, and on day 7 the Signal Tag charm too.
--   CompanionLook(id, look)      [Cinematic] picks the look ("A" | "B", CinematicConfig.Variants) of an
--     owned companion, like a free skin: saved in equipped["look:<id>"] ("A" clears it), mirrored as the
--     CompanionLook_<id> attribute. Answers ShopEquipped / ShopEquipError.
--   SettingsSave(settings)       a map of known setting names (Progression.Settings) to values.
--     Unknown keys and mistyped values are ignored, numbers are clamped and snapped.
--
-- Every request answers with FlowNotice(kind, text). Kinds (a kind ending in "Error" is a failure):
--   ShopBought / ShopError, ShopEquipped / ShopEquipError, DailyClaimed / DailyError,
--   SettingsSaved / SettingsError.
-- ShopBought's text lists the bought display names; the new state arrives as the Credits / Owned /
-- Tracer / Charm / Equipped_* / Daily* / Setting_* player attributes (DataService mirror).
--
-- A Volatile profile (failed load, see DataService) refuses purchases and daily claims so nobody
-- spends or earns Credits that would vanish when they leave.
--
-- [Cinematic] A cart that bought a companion (pet_<id>) also sends CinematicCue("unlock", id, look) to
-- the buyer (the client plays the unlock cinematic, once it is back in the HQ) and awards the Roblox
-- badge Config.CompanionBadges[id] when that id is not 0 (BadgeService, pcall; a failure only warns).

local BadgeService = game:GetService("BadgeService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local State = require(Shared.State)
local Skins = require(Shared.Skins)
local Config = require(Shared.Config)
local CinematicConfig = require(Shared.CinematicConfig)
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

local function commas(value: number): string
	local text = tostring(math.floor(math.max(0, value)))
	while true do
		local replaced, n = string.gsub(text, "^(%d+)(%d%d%d)", "%1,%2")
		text = replaced
		if n == 0 then
			break
		end
	end
	return text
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
		notice(player, "ShopError", "The Armory is unavailable because your progress didn't load.")
		return
	end

	local total = 0
	local names: { string } = {}
	for _, id in cart :: { string } do
		local item = Progression.shopItem(id)
		if item == nil then
			notice(player, "ShopError", "An item in your cart isn't in the Armory.")
			return
		end
		if Progression.owns(profile.owned, id) then
			notice(player, "ShopError", item.displayName .. " is already yours.")
			return
		end
		if not Progression.isForSale(id) then
			notice(player, "ShopError", item.displayName .. " isn't for sale.")
			return
		end
		total += item.price
		table.insert(names, item.displayName)
	end
	if total > profile.credits then
		notice(player, "ShopError", string.format("Not enough Credits: %s CR needed, %s CR available.", commas(total), commas(profile.credits)))
		return
	end

	local bought = false
	DataService.update(player, function(data)
		-- Re-checked inside the update: nothing between the checks above and here yields, but
		-- keeping the rules next to the write makes it impossible to spend into the negative or
		-- pay twice for one item.
		if total > data.credits then
			return
		end
		for _, id in cart :: { string } do
			if data.owned[id] == true then
				return
			end
		end
		data.credits -= total
		for _, id in cart :: { string } do
			data.owned[id] = true
			data.wishlist[id] = nil
		end
		table.insert(data.purchases, { ids = table.clone(cart :: { string }), credits = total, at = math.floor(workspace:GetServerTimeNow()) })
		while #data.purchases > DataService.MaxPurchases do
			table.remove(data.purchases, 1)
		end
		bought = true
	end)
	if bought then
		notice(player, "ShopBought", "Unlocked: " .. table.concat(names, ", "))
		-- [Cinematic] companion unlocks: the reveal cinematic (client) and the optional Roblox badge.
		for _, id in cart :: { string } do
			local companion = string.match(id, "^pet_(%a+)$")
			if companion and CinematicConfig.Variants[companion] then
				local look = player:GetAttribute("CompanionLook_" .. companion)
				Net.event("CinematicCue"):FireClient(player, "unlock", companion, if typeof(look) == "string" then look else nil)
				local badgeId = Config.CompanionBadges[companion]
				if typeof(badgeId) == "number" and badgeId > 0 then
					task.spawn(function()
						local ok, err = pcall(function()
							BadgeService:AwardBadge(player.UserId, badgeId)
						end)
						if not ok then
							warn("[ShopSystem] badge " .. tostring(badgeId) .. " for " .. companion .. " not awarded: " .. tostring(err))
						end
					end)
				end
			end
		end
	else
		notice(player, "ShopError", "The purchase didn't go through. Nothing was charged.")
	end
end

-- ShopEquip ----------------------------------------------------------------------------------------

-- True while a deployed player is in live combat: a weapon pick then waits for the next spawn.
local function liveCombat(player: Player): boolean
	local flow = player:GetAttribute("FlowState")
	return (flow == nil or flow == "InMatch") and State.isCombatLive()
end

local function onEquip(player: Player, itemId: any)
	if not allow(player, "ShopEquip") then
		return
	end
	if not isId(itemId) then
		return
	end
	local id = itemId :: string
	local item = Progression.shopItem(id)
	if item == nil or not Progression.isAvailable(id) then
		notice(player, "ShopEquipError", "That item can't be equipped.")
		return
	end
	local profile = DataService.get(player)
	if profile == nil then
		notice(player, "ShopEquipError", "Your profile is still loading.")
		return
	end
	if not Progression.owns(profile.owned, id) then
		notice(player, "ShopEquipError", "Unlock " .. item.displayName .. " first.")
		return
	end
	if item.kind == "Weapon" or item.kind == "Melee" then
		-- [Creator] D17: LoadoutSystem.select returns "(from your next spawn)" only when the pick waits
		-- (a live swap out of combat goes into the hands at once), like the Gadget branch below.
		local ok, reason = LoadoutSystem.select(player, item.slot, id)
		if ok then
			notice(player, "ShopEquipped", item.displayName .. (if reason then " " .. reason else ""))
		else
			notice(player, "ShopEquipError", reason or "That weapon can't be equipped.")
		end
	elseif item.kind == "Gadget" then
		local ok, reason = LoadoutSystem.equipGadget(player, id)
		if ok then
			notice(player, "ShopEquipped", item.displayName .. (if reason then " " .. reason else ""))
		else
			notice(player, "ShopEquipError", reason or "That gadget can't be equipped.")
		end
	elseif item.kind == "Tracer" then
		DataService.update(player, function(data)
			data.equipped.tracer = id
		end)
		notice(player, "ShopEquipped", item.displayName)
	elseif item.kind == "Banner" then
		local remove = profile.equipped.banner == id
		DataService.update(player, function(data)
			data.equipped.banner = if remove then "" else id
		end)
		notice(player, "ShopEquipped", if remove then "Banner removed" else item.displayName)
	elseif item.kind == "Charm" then
		DataService.update(player, function(data)
			data.equipped.charm = id
		end)
		notice(player, "ShopEquipped", item.displayName)
	elseif item.kind == "Skin" then
		local skin = Skins.get(id)
		if skin == nil then
			return
		end
		local key = Skins.slotKey(skin.weapon)
		local removed = false
		DataService.update(player, function(data)
			if data.equipped[key] == id then
				data.equipped[key] = nil
				removed = true
			else
				data.equipped[key] = id
			end
		end)
		notice(player, "ShopEquipped", if removed then item.role .. ": standard finish" else item.displayName .. " on the " .. string.gsub(item.role, " skin$", ""))
	end
end

-- CompanionLook ([Cinematic]) -------------------------------------------------------------------------

local function onLook(player: Player, companionId: any, look: any)
	if not allow(player, "CompanionLook") then
		return
	end
	if not isId(companionId) or typeof(look) ~= "string" or #look > 8 then
		return
	end
	local id = companionId :: string
	local looks = CinematicConfig.Variants[id]
	if looks == nil or not table.find(looks, look) then
		notice(player, "ShopEquipError", "That look doesn't exist.")
		return
	end
	local profile = DataService.get(player)
	if profile == nil then
		notice(player, "ShopEquipError", "Your profile is still loading.")
		return
	end
	local item = Progression.shopItem("pet_" .. id)
	if item == nil or not Progression.owns(profile.owned, item.id) then
		notice(player, "ShopEquipError", "Unlock " .. (if item then item.displayName else id) .. " first.")
		return
	end
	local saved = DataService.update(player, function(data)
		data.equipped["look:" .. id] = if look == looks[1] then nil else look
	end)
	if saved then
		notice(player, "ShopEquipped", item.displayName .. ": " .. (CinematicConfig.LookNames[look] or look))
	else
		notice(player, "ShopEquipError", "Your profile is still loading.")
	end
end

-- ShopWishlist -------------------------------------------------------------------------------------

local function onWishlist(player: Player, itemId: any, on: any)
	if not allow(player, "ShopWishlist") or not isId(itemId) or typeof(on) ~= "boolean" then
		return
	end
	local id = itemId :: string
	local item = Progression.shopItem(id)
	local profile = DataService.get(player)
	if item == nil or profile == nil then
		return
	end
	if on and Progression.owns(profile.owned, id) then
		return
	end
	local count = 0
	for _ in profile.wishlist do
		count += 1
	end
	if on and not profile.wishlist[id] and count >= DataService.MaxWishlist then
		notice(player, "ShopError", "Your wishlist is full (" .. DataService.MaxWishlist .. " items).")
		return
	end
	DataService.update(player, function(data)
		data.wishlist[id] = if on then true else nil
	end)
end

-- DailyClaim ---------------------------------------------------------------------------------------

local function formatWait(remaining: number): string
	local hours = math.floor(remaining / 3600)
	local minutes = math.ceil((remaining - hours * 3600) / 60)
	if minutes >= 60 then
		hours += 1
		minutes -= 60
	end
	return string.format("%dh %02dm", hours, minutes)
end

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
	local day, readyAt = Progression.dailyStatus(profile.dailyStreak, profile.dailyClaimedAt, now)
	if now < readyAt then
		notice(player, "DailyError", "Daily supplies are ready in " .. formatWait(readyAt - now) .. ".")
		return
	end
	local reward = Progression.dailyReward(day)
	local bonus = if reward.item then Progression.shopItem(reward.item) else nil
	local claimed = DataService.update(player, function(data)
		data.credits += reward.credits
		if bonus then
			data.owned[bonus.id] = true
		end
		data.dailyStreak = day
		data.dailyClaimedAt = math.floor(now)
	end)
	if not claimed then
		notice(player, "DailyError", "Your profile is still loading.")
		return
	end
	local text = string.format("Day %d: +%s CR", day, commas(reward.credits))
	if bonus then
		text ..= " and the " .. bonus.displayName .. " " .. string.lower(bonus.role)
	end
	notice(player, "DailyClaimed", text)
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
	Net.event("ShopWishlist").OnServerEvent:Connect(onWishlist)
	Net.event("CompanionLook").OnServerEvent:Connect(onLook) -- [Cinematic]
	Net.event("DailyClaim").OnServerEvent:Connect(onDaily)
	Net.event("SettingsSave").OnServerEvent:Connect(onSettings)
	Players.PlayerRemoving:Connect(function(player: Player)
		windows[player] = nil
	end)
end

return ShopSystem
