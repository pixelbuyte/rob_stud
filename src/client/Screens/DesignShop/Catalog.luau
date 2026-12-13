--!strict
-- Cached, round-robin catalog pages. The server independently checks every wearable ID.
local AvatarEditorService = game:GetService("AvatarEditorService")
local MarketplaceService = game:GetService("MarketplaceService")
local player = game:GetService("Players").LocalPlayer
local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local Outfit = require(Shared.DesignOutfit)
local settings = require(Shared.Config).DesignShop

export type Item = {
	id: number, assetTypeId: number, name: string, creator: string, description: string,
	price: number?, offsale: boolean, limited: boolean, checkedAt: number?, checking: boolean?,
}
export type Spec = { Keyword: string, AssetTypes: { string }, Category: string?, Sort: string? }
export type Feed = {
	items: { Item }, loading: boolean, finished: boolean, retryAt: number, err: string?,
	loadMore: (self: Feed, changed: () -> ()) -> (),
}
type Source = { spec: Spec, pages: CatalogPages? }
type Ownership = { value: boolean?, expires: number, listeners: { (boolean) -> () }? }

local Catalog = {}
local owners: { [number]: Ownership } = {}
local feeds: { [string]: { feed: Feed, expires: number } } = {}
local nextSearch = 0

function Catalog.thumbnail(id: number, size: number): string
	return string.format("rbxthumb://type=Asset&id=%d&w=%d&h=%d", id, size, size)
end

function Catalog.buyable(item: Item): boolean
	return not item.offsale and item.price ~= nil and item.price >= 0
end

function Catalog.priceText(item: Item): string
	if item.offsale then
		return "OFFSALE"
	elseif item.price == nil then
		return ""
	end
	return if item.price == 0 then "FREE" else string.format("%d R$", item.price)
end

function Catalog.markOwned(id: number)
	owners[id] = { value = true, expires = math.huge }
end

function Catalog.forgetOwned(id: number)
	owners[id] = nil
end

function Catalog.cachedOwns(id: number): boolean?
	local entry = owners[id]
	return if entry and entry.expires > os.clock() then entry.value else nil
end

function Catalog.owns(id: number, done: (boolean) -> ())
	local cached = Catalog.cachedOwns(id)
	if cached ~= nil then
		task.defer(done, cached)
		return
	end
	local current = owners[id]
	if current and current.listeners then
		table.insert(current.listeners, done)
		return
	end
	local waiting = { done }
	local request: Ownership = { expires = 0, listeners = waiting }
	owners[id] = request
	task.spawn(function()
		local ok, owned = pcall(function()
			return MarketplaceService:PlayerOwnsAssetAsync(player, id)
		end)
		request.listeners = nil
		if ok then
			request.value = owned
			request.expires = os.clock() + settings.OwnershipCacheSeconds
		end
		-- A purchase event can supersede an in-flight lookup.
		for _, callback in waiting do
			task.defer(callback, Catalog.cachedOwns(id) == true)
		end
	end)
end

function Catalog.details(item: Item, changed: () -> ())
	if item.checking or (item.checkedAt and os.clock() - item.checkedAt < settings.ProductInfoCacheSeconds) then
		return
	end
	item.checking = true
	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfoAsync(item.id, Enum.InfoType.Asset)
		end)
		item.checking = false
		if ok and type(info) == "table" and info.AssetTypeId == item.assetTypeId then
			item.checkedAt = os.clock()
			item.description = info.Description or item.description
			item.creator = if info.Creator then info.Creator.Name or item.creator else item.creator
			item.limited = info.IsLimited == true or info.IsLimitedUnique == true or item.limited
			if type(info.IsForSale) == "boolean" then
				item.offsale = not info.IsForSale
			end
			if type(info.PriceInRobux) == "number" then
				item.price = info.PriceInRobux
			end
			changed()
		end
	end)
end

local function readItem(row: any): Item?
	local typeId = Outfit.typeIdOf(row.AssetType)
	if not typeId or not Outfit.isWearable(typeId) or typeof(row.Id) ~= "number" or row.Id <= 0 then
		return nil
	end
	local restrictions = row.ItemRestrictions or {}
	return {
		id = row.Id, assetTypeId = typeId, name = row.Name or "", creator = row.CreatorName or "",
		description = row.Description or "", offsale = row.PriceStatus == "Off Sale" or row.IsForSale == false,
		price = if type(row.Price) == "number" then row.Price elseif row.PriceStatus == "Free" then 0 else nil,
		limited = table.find(restrictions, "Limited") ~= nil or table.find(restrictions, "LimitedUnique") ~= nil,
	}
end

local function search(spec: Spec): CatalogPages
	local params = CatalogSearchParams.new()
	params.SearchKeyword = spec.Keyword
	params.Limit = settings.PageSize
	params.IncludeOffSale = settings.IncludeOffSale
	local names = spec.AssetTypes
	if #names == 0 then
		names = {}
		for _, id in settings.WearableAssetTypes do
			local info = Outfit.info(id)
			if info then
				table.insert(names, info.name)
			end
		end
	end
	params.AssetTypes = Outfit.avatarAssetTypes(names)
	if spec.Category and spec.Category ~= "None" then
		params.CategoryFilter = (Enum.CatalogCategoryFilter :: any)[spec.Category]
	end
	if spec.Sort then
		params.SortType = (Enum.CatalogSortType :: any)[spec.Sort]
	end
	return AvatarEditorService:SearchCatalogAsync(params)
end

function Catalog.feed(key: string, specs: { Spec }): Feed
	for name, entry in feeds do
		if entry.expires <= os.clock() then
			feeds[name] = nil
		end
	end
	if feeds[key] then
		return feeds[key].feed
	end
	local sources: { Source } = {}
	for _, spec in specs do
		table.insert(sources, { spec = spec })
	end
	local seen: { [number]: boolean } = {}
	local count = 0
	local function loadMore(self: Feed, changed: () -> ())
		if self.loading or self.finished or os.clock() < self.retryAt then
			return
		end
		self.loading = true
		self.err = nil
		changed()
		local start = math.max(nextSearch, os.clock())
		nextSearch = start + settings.SearchCooldown
		task.delay(math.max(0, start - os.clock()), function()
			local source = table.remove(sources, 1) :: Source
			local before = #self.items
			local ok, pages = pcall(function(): CatalogPages
				local previous = source.pages
				if previous then
					previous:AdvanceToNextPageAsync()
					return previous
				end
				return search(source.spec)
			end)
			if ok then
				count += 1
				for _, row in pages:GetCurrentPage() do
					local item = readItem(row)
					if item and not seen[item.id] then
						seen[item.id] = true
						table.insert(self.items, item)
					end
				end
				if not pages.IsFinished then
					source.pages = pages
					table.insert(sources, source)
				end
			else
				table.insert(sources, source)
				self.err = "CATALOG UNAVAILABLE · RETRYING"
				self.retryAt = os.clock() + settings.SearchRetrySeconds
			end
			self.finished = #sources == 0 or count >= settings.MaxPagesPerFeed
			self.loading = false
			changed()
			if ok and not self.finished and #self.items == before then
				self:loadMore(changed)
			end
		end)
	end
	local feed: Feed = {
		items = {}, loading = false, finished = #sources == 0, retryAt = 0, loadMore = loadMore,
	}
	feeds[key] = { feed = feed, expires = os.clock() + settings.PageCacheSeconds }
	return feed
end

return Catalog
