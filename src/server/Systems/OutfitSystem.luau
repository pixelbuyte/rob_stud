--!strict
-- DESIGN SHOP, server side (docs/blackline/DESIGN_SHOP.md). The Design Shop sells REAL Roblox
-- catalog items through Roblox's own purchase window; the game never sells Robux, never takes
-- payment itself and never grants an item. This system only:
--   * wears catalog items on the player's character (try-on is free on Roblox: wearing an item in
--     an experience does not need ownership), saves the outfit in the profile and re-applies it on
--     every spawn, in HQ and in matches;
--   * opens Roblox's bulk purchase prompt for a cart (MarketplaceService:PromptBulkPurchase is
--     server-only). Roblox shows the price and the confirmation; nothing is charged without it.
--
-- Remotes (client -> server)
--   DesignOutfitSet(assetIds: {number})  the full outfit, replacing the last one. An array of at most
--     Config.DesignShop.MaxOutfitItems whole, positive, finite, unique ids; every id must be an
--     avatar asset whose AssetTypeId (MarketplaceService product info, cached) is in
--     Config.DesignShop.WearableAssetTypes. An empty list restores the player's own avatar.
--     Rate limited (OutfitCooldown). Saved as profile.outfit (DataService mirrors the DesignOutfit
--     attribute) and applied to the live character at once.
--   DesignCartBuy(assetIds: {number})    at most Config.DesignShop.MaxCartItems (Roblox allows 20)
--     ids, validated the same way, then PromptBulkPurchase(player, lineItems, {}). Rate limited
--     (CartCooldown). The result (PromptBulkPurchaseFinished) is read by the client.
-- Answers: FlowNotice OutfitSaved / OutfitError (DesignOutfitSet), CartError (DesignCartBuy; a
-- prompt that opens needs no answer).
--
-- Applying: on each spawn (TeamSystem.CharacterSpawned) the system waits for the character's
-- appearance (CharacterAppearanceLoaded, at most Config.DesignShop.ApplyTimeout seconds), keeps that
-- character's own HumanoidDescription as the base (so the experience's avatar settings are kept),
-- and calls Humanoid:ApplyDescription on a copy of the base plus the outfit (shared/DesignOutfit).
-- Applies are serialised per player. Team visuals are untouched (no Highlight, ForceField or world
-- weapon is a description item).

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local DesignOutfit = require(Shared.DesignOutfit)
local DataService = require(script.Parent.DataService)
local TeamSystem = require(script.Parent.TeamSystem)

local SETTINGS = Config.DesignShop
local MAX_ASSET_ID = 1e15 -- far above any real id; keeps the number an exact integer

local OutfitSystem = {}

type Lookup = { typeId: number?, ok: boolean, at: number }

local market: any = MarketplaceService
local infoCache: { [number]: Lookup } = {}
local lastOutfit: { [Player]: number } = {}
local lastCart: { [Player]: number } = {}
local busy: { [Player]: boolean } = {}
local applying: { [Player]: boolean } = {}
local again: { [Player]: boolean } = {}
-- The character's own description as it spawned (weak keys: gone with the character).
local bases: { [Model]: HumanoidDescription } = setmetatable({} :: { [Model]: HumanoidDescription }, { __mode = "k" })
local appearanceLoaded: { [Model]: boolean } = setmetatable({} :: { [Model]: boolean }, { __mode = "k" })

local function notice(player: Player, kind: string, text: string)
	if player.Parent == Players then
		Net.event("FlowNotice"):FireClient(player, kind, text)
	end
end

-- A clean list of unique asset ids, nil when the payload is malformed.
local function readIds(payload: any, limit: number): { number }?
	if typeof(payload) ~= "table" then
		return nil
	end
	local list: { number } = {}
	local seen: { [number]: boolean } = {}
	local n = 0
	for key, value in payload do
		n += 1
		if n > limit then
			return nil
		end
		if typeof(key) ~= "number" or key ~= math.floor(key) or key < 1 or key > limit then
			return nil
		end
		if typeof(value) ~= "number" or value ~= value or value < 1 or value > MAX_ASSET_ID or value ~= math.floor(value) then
			return nil
		end
		if not seen[value] then
			seen[value] = true
			table.insert(list, value)
		end
	end
	return list
end

-- True when the instance has a member of that name (indexing a missing member throws).
local function hasMember(instance: Instance, name: string): boolean
	local ok, value = pcall(function(): any
		return (instance :: any)[name]
	end)
	return ok and value ~= nil
end

-- The *Async spellings replace the deprecated ones; use whichever this engine has.
local HAS_INFO_ASYNC = hasMember(MarketplaceService, "GetProductInfoAsync")
local HAS_APPLY_ASYNC = false -- set in init() from a Humanoid

-- Product info for an asset.
local function fetchInfo(assetId: number): (boolean, any)
	return pcall(function(): any
		if HAS_INFO_ASYNC then
			return market:GetProductInfoAsync(assetId, Enum.InfoType.Asset)
		end
		return market:GetProductInfo(assetId, Enum.InfoType.Asset)
	end)
end

-- (assetTypeId?, lookupWorked). Yields on a cache miss.
local function assetTypeOf(assetId: number): (number?, boolean)
	local now = os.clock()
	local cached = infoCache[assetId]
	if cached then
		local life = if cached.ok then SETTINGS.ProductInfoCacheSeconds else SETTINGS.ProductInfoFailSeconds
		if now - cached.at < life then
			return cached.typeId, cached.ok
		end
	end
	local ok, info = fetchInfo(assetId)
	local typeId: number? = nil
	if ok and typeof(info) == "table" and typeof(info.AssetTypeId) == "number" then
		typeId = info.AssetTypeId
	else
		ok = false
	end
	infoCache[assetId] = { typeId = typeId, ok = ok, at = os.clock() }
	return typeId, ok
end

-- Checks every id; (items, errorText).
local function validate(ids: { number }): ({ DesignOutfit.Item }?, string?)
	local items: { DesignOutfit.Item } = {}
	for _, id in ids do
		local typeId, ok = assetTypeOf(id)
		if not ok then
			return nil, "Roblox couldn't check one of those items right now. Try again in a moment."
		end
		if typeId == nil or not DesignOutfit.isWearable(typeId) then
			return nil, "One of those items isn't clothing or an accessory, so it can't be used here."
		end
		table.insert(items, { id = id, assetTypeId = typeId :: number })
	end
	return items, nil
end

-- The saved outfit as items (ids whose type can't be read right now are skipped).
local function savedItems(player: Player): { DesignOutfit.Item }
	local profile = DataService.get(player)
	local items: { DesignOutfit.Item } = {}
	if profile == nil then
		return items
	end
	for _, id in table.clone(profile.outfit) do
		local typeId = assetTypeOf(id)
		if typeId and DesignOutfit.isWearable(typeId) then
			table.insert(items, { id = id, assetTypeId = typeId })
		end
	end
	return items
end

local function liveHumanoid(player: Player): (Model?, Humanoid?)
	local character = player.Character
	if character == nil or not character:IsDescendantOf(workspace) then
		return nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return nil, nil
	end
	return character, humanoid
end

local function applyDescription(humanoid: Humanoid, description: HumanoidDescription): boolean
	local h: any = humanoid
	local ok, err = pcall(function()
		if HAS_APPLY_ASYNC then
			h:ApplyDescriptionAsync(description)
		else
			h:ApplyDescription(description)
		end
	end)
	if not ok then
		warn("[Outfit] ApplyDescription failed: " .. tostring(err))
	end
	return ok
end

-- Puts base + outfit on the live character. Serialised: a request during an apply runs once after it.
local function applyNow(player: Player)
	if applying[player] then
		again[player] = true
		return
	end
	applying[player] = true
	repeat
		again[player] = false
		local character, humanoid = liveHumanoid(player)
		local base = if character then bases[character] else nil
		if character and humanoid and base then
			local items = savedItems(player)
			if player.Character == character and humanoid.Parent == character then
				local description = base:Clone()
				DesignOutfit.apply(description, items)
				applyDescription(humanoid, description)
				description:Destroy()
			end
		end
	until not again[player] or player.Parent ~= Players
	applying[player] = nil
	again[player] = nil
end

local function onSpawned(player: Player, character: Model, humanoid: Humanoid)
	local started = os.clock()
	while not appearanceLoaded[character] and os.clock() - started < SETTINGS.ApplyTimeout do
		if player.Character ~= character or character.Parent == nil then
			return
		end
		task.wait(0.1)
	end
	if player.Character ~= character or humanoid.Parent ~= character or not character:IsDescendantOf(workspace) then
		return
	end
	local ok, base = pcall(function(): HumanoidDescription
		return humanoid:GetAppliedDescription()
	end)
	if not ok or base == nil then
		warn("[Outfit] could not read the spawned description: " .. tostring(base))
		return
	end
	bases[character] = base
	DataService.ready(player)
	local profile = DataService.get(player)
	if profile and #profile.outfit > 0 then
		applyNow(player)
	end
end

local function onOutfitSet(player: Player, payload: any)
	local now = os.clock()
	local last = lastOutfit[player]
	if last and now - last < SETTINGS.OutfitCooldown then
		notice(player, "OutfitError", "One moment: your last outfit is still being applied.")
		return
	end
	lastOutfit[player] = now
	local ids = readIds(payload, SETTINGS.MaxOutfitItems)
	if ids == nil then
		notice(player, "OutfitError", "That outfit couldn't be read (at most " .. SETTINGS.MaxOutfitItems .. " items).")
		return
	end
	if busy[player] then
		notice(player, "OutfitError", "One moment: your last outfit is still being applied.")
		return
	end
	if not DataService.isLoaded(player) then
		notice(player, "OutfitError", "Your profile is still loading. Try again in a moment.")
		return
	end
	busy[player] = true
	local items, problem = validate(ids)
	busy[player] = nil
	if player.Parent ~= Players then
		return
	end
	if items == nil then
		notice(player, "OutfitError", problem or "That outfit couldn't be worn.")
		return
	end
	local list = ids :: { number }
	DataService.update(player, function(profile)
		profile.outfit = table.clone(list)
	end)
	task.spawn(applyNow, player)
	if #list == 0 then
		notice(player, "OutfitSaved", "Your own avatar is back.")
	else
		notice(player, "OutfitSaved", if #list == 1 then "Outfit saved: 1 item worn." else string.format("Outfit saved: %d items worn.", #list))
	end
end

local function onCartBuy(player: Player, payload: any)
	local now = os.clock()
	local last = lastCart[player]
	if last and now - last < SETTINGS.CartCooldown then
		notice(player, "CartError", "One moment before opening another purchase window.")
		return
	end
	lastCart[player] = now
	local ids = readIds(payload, math.min(SETTINGS.MaxCartItems, 20))
	if ids == nil or #ids == 0 then
		notice(player, "CartError", "That cart couldn't be read.")
		return
	end
	local _items, problem = validate(ids :: { number })
	if problem then
		notice(player, "CartError", problem)
		return
	end
	if player.Parent ~= Players then
		return
	end
	local lineItems: { { [string]: any } } = {}
	for _, id in ids :: { number } do
		table.insert(lineItems, { Type = Enum.MarketplaceProductType.AvatarAsset, Id = string.format("%d", id) })
	end
	local ok, err = pcall(function()
		market:PromptBulkPurchase(player, lineItems, {})
	end)
	if not ok then
		warn("[Outfit] PromptBulkPurchase failed: " .. tostring(err))
		notice(player, "CartError", "Roblox couldn't open the purchase window. Buy the items one at a time instead.")
	end
end

-- API ---------------------------------------------------------------------------------------------

--- Re-applies the saved outfit to the player's live character (e.g. after another system changed it).
function OutfitSystem.reapply(player: Player)
	task.spawn(applyNow, player)
end

function OutfitSystem.init()
	local probe = Instance.new("Humanoid")
	HAS_APPLY_ASYNC = hasMember(probe, "ApplyDescriptionAsync")
	probe:Destroy()
	local function watch(player: Player)
		player.CharacterAppearanceLoaded:Connect(function(character: Model)
			appearanceLoaded[character] = true
		end)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		lastOutfit[player] = nil
		lastCart[player] = nil
		busy[player] = nil
		applying[player] = nil
		again[player] = nil
	end)
	TeamSystem.CharacterSpawned:Connect(function(player: Player, character: Model, humanoid: Humanoid)
		if player:IsA("Player") then
			onSpawned(player, character, humanoid)
		end
	end)
	Net.event("DesignOutfitSet").OnServerEvent:Connect(onOutfitSet)
	Net.event("DesignCartBuy").OnServerEvent:Connect(onCartBuy)
end

return OutfitSystem
