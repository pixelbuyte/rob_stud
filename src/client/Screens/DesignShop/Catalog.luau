--!strict
-- DESIGN SHOP catalog access, client side (docs/blackline/DESIGN_SHOP.md). Real Roblox catalog data
-- only: every name, price, creator, description and LIMITED flag shown comes from
-- AvatarEditorService:SearchCatalogAsync (CatalogSearchParams) or MarketplaceService product info.
--
--   Catalog.feed(key, specs): Feed   one paged result list per tab or search, cached for
--       Config.DesignShop.PageCacheSeconds. specs: Config.DesignShop.Featured-style entries; their
--       pages are read one after another. feed:loadMore(onChanged) fetches the next page (no-op while
--       loading, finished, past MaxPagesPerFeed, or inside the retry wait after an error).
--   Catalog.details(item, onDone)    product info (description, for sale, price), cached.
--   Catalog.owns(id, onDone)         MarketplaceService:PlayerOwnsAsset(Async) for the local player,
--       cached Config.DesignShop.OwnershipCacheSeconds; Catalog.markOwned(id) / Catalog.forgetOwned(id).
--   Catalog.thumbnail(id, size)      rbxthumb://type=Asset&id=...&w=..&h=..
-- Requests are serialised and spaced by Config.DesignShop.SearchCooldown, so a fast scroller or a
-- tab spammer never floods the catalog API. Bundles are skipped (assets only).

local AvatarEditorService = game:GetService("AvatarEditorService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local DesignOutfit = require(Shared.DesignOutfit)

local SETTINGS = Config.DesignShop
local player = Players.LocalPlayer

local Catalog = {}

export type Item = {
	id: number,
	name: string,
	assetTypeId: number,
	creator: string, -- "" when the catalog gave none
	price: number?, -- Robux; nil when the catalog gave no price
	offsale: boolean,
	limited: boolean,
	description: string,
	detailed: boolean, -- product info has been merged in
}

export type Spec = {
	Keyword: string,
	Category: string?,
	Sort: string?,
	AssetTypes: { string },
}

export type Feed = {
	key: string,
	items: { Item },
	loading: boolean,
	finished: boolean,
	pages: number,
	err: string?,
	retryAt: number,
	createdAt: number,
	loadMore: (self: Feed, onChanged: () -> ()) -> (),
}

type FeedState = {
	specs: { Spec },
	specIndex: number,
	pages: any, -- the current CatalogPages
	seen: { [number]: boolean },
}

local ALL_TYPES: { string } = {}
for _, name in SETTINGS.ClothingAssetTypes do
	table.insert(ALL_TYPES, name)
end
for _, name in SETTINGS.AccessoryAssetTypes do
	table.insert(ALL_TYPES, name)
end
Catalog.AllTypes = ALL_TYPES

local feeds: { [string]: Feed } = {}
local states: { [Feed]: FeedState } = {}
local details: { [number]: { ok: boolean, info: any, waiting: { () -> () }? } } = {}
local ownership: { [number]: { owned: boolean, at: number } } = {}
local ownWaiting: { [number]: { (boolean) -> () } } = {}

local function hasMember(instance: Instance, name: string): boolean
	local ok, value = pcall(function(): any
		return (instance :: any)[name]
	end)
	return ok and value ~= nil
end

local HAS_SEARCH_ASYNC = hasMember(AvatarEditorService, "SearchCatalogAsync")
local HAS_INFO_ASYNC = hasMember(MarketplaceService, "GetProductInfoAsync")
local HAS_OWNS_ASYNC = hasMember(MarketplaceService, "PlayerOwnsAssetAsync")

-- Request queue ----------------------------------------------------------------------------------

local queue: { () -> () } = {}
local queueRunning = false
local lastRequestAt = -math.huge

local function enqueue(job: () -> ())
	table.insert(queue, job)
	if queueRunning then
		return
	end
	queueRunning = true
	task.spawn(function()
		while #queue > 0 do
			local wait = lastRequestAt + SETTINGS.SearchCooldown - os.clock()
			if wait > 0 then
				task.wait(wait)
			end
			local nextJob = table.remove(queue, 1)
			lastRequestAt = os.clock()
			if nextJob then
				local ok, err = pcall(nextJob)
				if not ok then
					warn("[DesignShop] catalog job failed: " .. tostring(err))
				end
			end
		end
		queueRunning = false
	end)
end

-- Parsing ----------------------------------------------------------------------------------------

local function hasRestriction(raw: any, names: { string }): boolean
	local list = raw.ItemRestrictions
	if typeof(list) ~= "table" then
		return false
	end
	for _, value in list do
		if typeof(value) == "string" and table.find(names, value) then
			return true
		end
	end
	return false
end

local function parse(raw: any): Item?
	if typeof(raw) ~= "table" then
		return nil
	end
	if raw.ItemType ~= nil and raw.ItemType ~= "Asset" then
		return nil -- bundles are skipped
	end
	local id = raw.Id
	if typeof(id) ~= "number" or id < 1 or id ~= math.floor(id) then
		return nil
	end
	local typeId = DesignOutfit.typeIdOf(raw.AssetType)
	if typeId == nil or not DesignOutfit.isWearable(typeId) then
		return nil
	end
	local price: number? = if typeof(raw.Price) == "number" then raw.Price else nil
	if price == nil and typeof(raw.LowestPrice) == "number" then
		price = raw.LowestPrice
	end
	local status = if typeof(raw.PriceStatus) == "string" then string.lower(raw.PriceStatus) else ""
	local offsale = string.find(status, "off", 1, true) ~= nil or (price == nil and status ~= "free")
	if status == "free" and price == nil then
		price = 0
	end
	return {
		id = id,
		name = if typeof(raw.Name) == "string" then raw.Name else ("Item " .. id),
		assetTypeId = typeId,
		creator = if typeof(raw.CreatorName) == "string" then raw.CreatorName else "",
		price = price,
		offsale = offsale,
		limited = hasRestriction(raw, { "Limited", "LimitedUnique", "Collectible" }),
		description = if typeof(raw.Description) == "string" then raw.Description else "",
		detailed = false,
	}
end

-- Searching --------------------------------------------------------------------------------------

local function buildParams(spec: Spec): CatalogSearchParams
	local params = CatalogSearchParams.new()
	local p: any = params
	p.SearchKeyword = spec.Keyword or ""
	local names = if #spec.AssetTypes > 0 then spec.AssetTypes else ALL_TYPES
	p.AssetTypes = DesignOutfit.avatarAssetTypes(names)
	pcall(function()
		p.BundleTypes = {}
	end)
	p.IncludeOffSale = SETTINGS.IncludeOffSale == true
	pcall(function()
		p.Limit = SETTINGS.PageSize
	end)
	local category = spec.Category
	if category and category ~= "" then
		pcall(function()
			p.CategoryFilter = (Enum.CatalogCategoryFilter :: any)[category]
		end)
	end
	local sort = spec.Sort
	if sort and sort ~= "" then
		pcall(function()
			p.SortType = (Enum.CatalogSortType :: any)[sort]
		end)
	end
	return params
end

local function search(params: CatalogSearchParams): any
	local service: any = AvatarEditorService
	if HAS_SEARCH_ASYNC then
		return service:SearchCatalogAsync(params)
	end
	return service:SearchCatalog(params)
end

local function friendlyError(err: any): string
	local text = string.lower(tostring(err))
	if string.find(text, "429", 1, true) or string.find(text, "too many", 1, true) or string.find(text, "throttl", 1, true) then
		return "THE CATALOG IS BUSY. TRYING AGAIN SHORTLY."
	end
	return "THE CATALOG DIDN'T ANSWER. TRYING AGAIN SHORTLY."
end

local function addPage(feed: Feed, state: FeedState, page: any)
	if typeof(page) ~= "table" then
		return
	end
	for _, raw in page do
		local item = parse(raw)
		if item and not state.seen[item.id] then
			state.seen[item.id] = true
			table.insert(feed.items, item)
		end
	end
end

local function loadMore(feed: Feed, onChanged: () -> ())
	local state = states[feed]
	if state == nil or feed.loading or feed.finished then
		return
	end
	if feed.pages >= SETTINGS.MaxPagesPerFeed then
		feed.finished = true
		onChanged()
		return
	end
	if os.clock() < feed.retryAt then
		return
	end
	feed.loading = true
	feed.err = nil
	onChanged()
	enqueue(function()
		local ok, err = pcall(function()
			if state.pages == nil then
				local spec = state.specs[state.specIndex]
				state.pages = search(buildParams(spec))
			else
				state.pages:AdvanceToNextPageAsync()
			end
			addPage(feed, state, state.pages:GetCurrentPage())
			feed.pages += 1
			if state.pages.IsFinished then
				state.specIndex += 1
				state.pages = nil
				if state.specIndex > #state.specs then
					feed.finished = true
				end
			end
		end)
		feed.loading = false
		if not ok then
			warn("[DesignShop] catalog search failed: " .. tostring(err))
			feed.err = friendlyError(err)
			feed.retryAt = os.clock() + SETTINGS.SearchRetrySeconds
			-- A spec that keeps failing is skipped after its retry, so one bad query can't block a tab.
			if state.pages == nil and state.specIndex < #state.specs then
				state.specIndex += 1
			end
		end
		onChanged()
	end)
end

--- The cached feed for `key`, or a new one for `specs`.
function Catalog.feed(key: string, specs: { Spec }): Feed
	local existing = feeds[key]
	if existing and os.clock() - existing.createdAt < SETTINGS.PageCacheSeconds and not existing.loading then
		return existing
	elseif existing and existing.loading then
		return existing
	end
	local feed: Feed = {
		key = key,
		items = {},
		loading = false,
		finished = #specs == 0,
		pages = 0,
		err = nil,
		retryAt = 0,
		createdAt = os.clock(),
		loadMore = function(self: Feed, onChanged: () -> ())
			loadMore(self, onChanged)
		end,
	}
	feeds[key] = feed
	states[feed] = { specs = specs, specIndex = 1, pages = nil, seen = {} }
	if existing then
		states[existing] = nil
	end
	return feed
end

-- Details and ownership --------------------------------------------------------------------------

--- Merges product info (description, for sale, price, creator) into the item, once. onDone runs when
--- the info is in (or failed).
function Catalog.details(item: Item, onDone: () -> ())
	if item.detailed then
		onDone()
		return
	end
	local entry = details[item.id]
	if entry and entry.waiting == nil then
		onDone()
		return
	end
	if entry and entry.waiting then
		table.insert(entry.waiting :: { () -> () }, onDone)
		return
	end
	local fresh = { ok = false, info = nil :: any, waiting = { onDone } :: { () -> () }? }
	details[item.id] = fresh
	enqueue(function()
		local ok, info = pcall(function(): any
			local market: any = MarketplaceService
			if HAS_INFO_ASYNC then
				return market:GetProductInfoAsync(item.id, Enum.InfoType.Asset)
			end
			return market:GetProductInfo(item.id, Enum.InfoType.Asset)
		end)
		fresh.ok = ok and typeof(info) == "table"
		fresh.info = if fresh.ok then info else nil
		if fresh.ok then
			local i = info
			item.detailed = true
			if typeof(i.Description) == "string" and i.Description ~= "" then
				item.description = i.Description
			end
			if typeof(i.Creator) == "table" and typeof(i.Creator.Name) == "string" and item.creator == "" then
				item.creator = i.Creator.Name
			end
			local limited = i.IsLimited == true or i.IsLimitedUnique == true or item.limited
			item.limited = limited
			if i.IsForSale == true and typeof(i.PriceInRobux) == "number" then
				item.price = i.PriceInRobux
				item.offsale = false
			elseif i.IsForSale == false and not limited then
				item.offsale = true
			end
		end
		local waiting = fresh.waiting or {}
		fresh.waiting = nil
		for _, callback in waiting do
			task.spawn(callback)
		end
	end)
end

--- Cached ownership (nil while unknown).
function Catalog.cachedOwns(id: number): boolean?
	local entry = ownership[id]
	if entry and os.clock() - entry.at < SETTINGS.OwnershipCacheSeconds then
		return entry.owned
	end
	return nil
end

--- Asks Roblox whether the local player owns the asset (cached). onDone(owned).
function Catalog.owns(id: number, onDone: (boolean) -> ())
	local cached = Catalog.cachedOwns(id)
	if cached ~= nil then
		onDone(cached)
		return
	end
	local waiting = ownWaiting[id]
	if waiting then
		table.insert(waiting, onDone)
		return
	end
	ownWaiting[id] = { onDone }
	task.spawn(function()
		local ok, owned = pcall(function(): boolean
			local market: any = MarketplaceService
			if HAS_OWNS_ASYNC then
				return market:PlayerOwnsAssetAsync(player, id) == true
			end
			return market:PlayerOwnsAsset(player, id) == true
		end)
		local result = ok and owned == true
		if ok then
			ownership[id] = { owned = result, at = os.clock() }
		end
		local list = ownWaiting[id] or {}
		ownWaiting[id] = nil
		for _, callback in list do
			task.spawn(callback, result)
		end
	end)
end

function Catalog.markOwned(id: number)
	ownership[id] = { owned = true, at = os.clock() }
end

function Catalog.forgetOwned(id: number)
	ownership[id] = nil
end

function Catalog.thumbnail(id: number, size: number?): string
	local s = size or 150
	return string.format("rbxthumb://type=Asset&id=%d&w=%d&h=%d", id, s, s)
end

--- "120 R$", "FREE", "OFFSALE" or "" (no price from the catalog).
function Catalog.priceText(item: Item): string
	if item.offsale then
		return "OFFSALE"
	end
	local price = item.price
	if price == nil then
		return ""
	elseif price == 0 then
		return "FREE"
	end
	return string.format("%d R$", price)
end

--- True when Roblox can sell it now (a price and not off sale).
function Catalog.buyable(item: Item): boolean
	return not item.offsale and item.price ~= nil
end

return Catalog
