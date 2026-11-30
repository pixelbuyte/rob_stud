--!strict
-- BLACKLINE leaderboards (docs/blackline/EQUIPMENT_SPEC.md section 6, target ui_leaderboards.png).
-- Weekly and all-time boards for Wins, Eliminations and Captures, kept in OrderedDataStores:
--   BlacklineLB_v1_<Stat>_All             all-time (set to the profile's lifetime totals)
--   BlacklineLB_v1_<Stat>_W<year>-<week>  ISO week, UTC (incremented by each match's numbers)
-- Keys are "u_<userId>". Reads are cached for Config.SessionFlow.LeaderboardCacheSeconds; writes are
-- coalesced and flushed in the background (and on shutdown). Every DataStore call is pcall'd. In
-- Studio without API access the boards run in memory (warned once); a live server keeps its last
-- cached board when a read fails and retries failed writes.
--
-- API
--   LeaderboardService.recordMatch(player, delta, totals?)
--       delta  = { wins, eliminations, captures } for this match (weekly boards add it)
--       totals = the profile's lifetime { wins, eliminations, captures } (all-time boards store it;
--                without it the all-time boards add the delta too)
--     Called by RewardSystem once per player per session (the reward guard makes it idempotent).
--   LeaderboardService.describe(): string   (DevCommands /cwlb)
--
-- Remotes
--   LeaderboardRequest(period: "Weekly" | "AllTime", stat: "Wins" | "Eliminations" | "Captures")
--     validated (types, enums, per-player cooldown), answered with
--   LeaderboardData({ period, stat, week, rows = { { rank, userId, name, value } } (top 10),
--                     you = { userId, name, value, rank? } (rank nil = outside the scanned top),
--                     scanned, ok })

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local DataService = require(script.Parent.DataService)

export type Period = "Weekly" | "AllTime"
export type Stat = "Wins" | "Eliminations" | "Captures"
export type Counts = { wins: number, eliminations: number, captures: number }
export type Row = { rank: number, userId: number, name: string, value: number }

type Board = { rows: { Row }, ranks: { [number]: Row }, fetchedAt: number, ok: boolean }

local LeaderboardService = {}

local STORE_PREFIX = "BlacklineLB_v1_"
local KEY_PREFIX = "u_"
local PERIODS: { [string]: Period } = { Weekly = "Weekly", AllTime = "AllTime" }
local STATS: { [string]: Stat } = { Wins = "Wins", Eliminations = "Eliminations", Captures = "Captures" }
local STAT_LIST: { Stat } = { "Wins", "Eliminations", "Captures" }
-- Field in Counts for each board stat.
local FIELD: { [Stat]: string } = { Wins = "wins", Eliminations = "eliminations", Captures = "captures" }
-- Field in the profile's lifetime stats (DataService Profile.stats).
local PROFILE_FIELD: { [Stat]: string } = { Wins = "wins", Eliminations = "kills", Captures = "captures" }

-- Infrastructure (not gameplay tuning).
local FLUSH_SECONDS = 6
local CLOSE_TIMEOUT = 20
local INFLIGHT_WAIT = 10
local NAME_CACHE_MAX = 500
local MAX_VALUE = 1e9

local cfg = Config.SessionFlow
local TOP: number = cfg.LeaderboardTop
local SCAN: number = math.clamp(cfg.LeaderboardScan, TOP, 100)
local CACHE_SECONDS: number = cfg.LeaderboardCacheSeconds
local REQUEST_COOLDOWN: number = cfg.LeaderboardRequestCooldown

local isStudio = RunService:IsStudio()
local memoryOnly = false
local warned = false
local memory: { [string]: { [string]: number } } = {}
local stores: { [string]: OrderedDataStore } = {}
local boards: { [string]: Board } = {}
local inflight: { [string]: boolean } = {}
local names: { [number]: string } = {}
local nameCount = 0
local lastRequest: { [Player]: number } = {}
-- Pending writes, coalesced: store name -> key -> delta / absolute value.
local pendingAdd: { [string]: { [string]: number } } = {}
local pendingSet: { [string]: { [string]: number } } = {}
-- Your own weekly value when you are outside the scanned top: store name -> userId -> { value, at }.
local ownCache: { [string]: { [number]: { value: number, at: number } } } = {}

----------------------------------------------------------------------------------------------------
-- Helpers

local function clean(value: any): number
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return 0
	end
	return math.clamp(math.floor(value), 0, MAX_VALUE)
end

-- ISO 8601 week of a Unix time, in UTC: the week of that week's Thursday.
local function isoWeek(unix: number): string
	local day = math.floor(unix / 86400)
	local weekday = (day + 3) % 7 + 1 -- 1970-01-01 was a Thursday; Monday = 1 ... Sunday = 7
	local thursday = day - weekday + 4
	local date = os.date("!*t", thursday * 86400) :: any
	local year: number = date.year
	local yday: number = date.yday
	return string.format("%04d-%02d", year, (yday - 1) // 7 + 1)
end

local function storeName(period: Period, stat: Stat, week: string?): string
	if period == "AllTime" then
		return STORE_PREFIX .. stat .. "_All"
	end
	return STORE_PREFIX .. stat .. "_W" .. (week or isoWeek(os.time()))
end

local function keyFor(userId: number): string
	return KEY_PREFIX .. tostring(userId)
end

local function userIdOf(key: string): number?
	if string.sub(key, 1, #KEY_PREFIX) ~= KEY_PREFIX then
		return nil
	end
	local id = tonumber(string.sub(key, #KEY_PREFIX + 1))
	if id == nil or id ~= id or id % 1 ~= 0 then
		return nil
	end
	return id
end

local function useMemory(reason: string)
	memoryOnly = true
	if not warned then
		warned = true
		warn("[Blackline] leaderboards run in memory (" .. reason .. "); nothing is saved.")
	end
end

local function memoryStore(name: string): { [string]: number }
	local found = memory[name]
	if found then
		return found
	end
	local created: { [string]: number } = {}
	memory[name] = created
	return created
end

local function getStore(name: string): OrderedDataStore?
	if memoryOnly then
		return nil
	end
	local cached = stores[name]
	if cached then
		return cached
	end
	local ok, result = pcall(function()
		return DataStoreService:GetOrderedDataStore(name)
	end)
	if ok and typeof(result) == "Instance" and result:IsA("OrderedDataStore") then
		stores[name] = result
		return result
	end
	useMemory(tostring(result))
	return nil
end

-- A failed call in Studio means no API access: switch to memory. Live servers just retry later.
local function failed(err: any)
	if isStudio then
		useMemory(tostring(err))
	else
		warn("[Blackline] leaderboard request failed: " .. tostring(err))
	end
end

local function rememberName(userId: number, name: string)
	if names[userId] == nil then
		nameCount += 1
		if nameCount > NAME_CACHE_MAX then
			names = {}
			nameCount = 1
		end
	end
	names[userId] = name
end

-- Yields (GetNameFromUserIdAsync) for players who are not in this server.
local function nameOf(userId: number): string
	local present = Players:GetPlayerByUserId(userId)
	if present then
		rememberName(userId, present.DisplayName)
		return present.DisplayName
	end
	local cached = names[userId]
	if cached then
		return cached
	end
	if userId <= 0 then
		return "Player"
	end
	local ok, result = pcall(function()
		return Players:GetNameFromUserIdAsync(userId)
	end)
	local name = if ok and typeof(result) == "string" then result else ("Player " .. tostring(userId))
	rememberName(userId, name)
	return name
end

----------------------------------------------------------------------------------------------------
-- Writes

local function queueAdd(name: string, key: string, delta: number)
	if delta <= 0 then
		return
	end
	local bucket = pendingAdd[name] or {}
	pendingAdd[name] = bucket
	bucket[key] = (bucket[key] or 0) + delta
end

local function queueSet(name: string, key: string, value: number)
	local bucket = pendingSet[name] or {}
	pendingSet[name] = bucket
	bucket[key] = value
end

local function applyMemoryAdd(name: string, key: string, delta: number)
	local store = memoryStore(name)
	store[key] = clean((store[key] or 0) + delta)
end

local function applyMemorySet(name: string, key: string, value: number)
	memoryStore(name)[key] = clean(value)
end

local function flush()
	local adds, sets = pendingAdd, pendingSet
	pendingAdd, pendingSet = {}, {}
	for name, bucket in adds do
		local store = getStore(name)
		for key, delta in bucket do
			if store == nil then
				applyMemoryAdd(name, key, delta)
				continue
			end
			local ok, err = pcall(function()
				(store :: OrderedDataStore):IncrementAsync(key, delta)
			end)
			if not ok then
				failed(err)
				if memoryOnly then
					applyMemoryAdd(name, key, delta)
				else
					queueAdd(name, key, delta) -- retried on the next flush
				end
			end
		end
		boards[name] = nil
	end
	for name, bucket in sets do
		local store = getStore(name)
		for key, value in bucket do
			if store == nil then
				applyMemorySet(name, key, value)
				continue
			end
			local ok, err = pcall(function()
				-- Lifetime totals only grow; never let an older value overwrite a newer one.
				(store :: OrderedDataStore):UpdateAsync(key, function(old: any): any
					local current = clean(old)
					return if value > current then value else nil
				end)
			end)
			if not ok then
				failed(err)
				local newer = pendingSet[name]
				if memoryOnly then
					applyMemorySet(name, key, value)
				elseif newer == nil or newer[key] == nil then
					queueSet(name, key, value) -- retried on the next flush unless a newer total is queued
				end
			end
		end
		boards[name] = nil
	end
end

function LeaderboardService.recordMatch(player: Player, delta: Counts, totals: Counts?)
	if typeof(delta) ~= "table" then
		return
	end
	local key = keyFor(player.UserId)
	rememberName(player.UserId, player.DisplayName)
	local week = isoWeek(os.time())
	for _, stat in STAT_LIST do
		local field = FIELD[stat]
		local amount = clean((delta :: any)[field])
		queueAdd(storeName("Weekly", stat, week), key, amount)
		local total = if typeof(totals) == "table" then clean((totals :: any)[field]) else nil
		if total ~= nil then
			if total > 0 then
				queueSet(storeName("AllTime", stat), key, total)
			end
		else
			queueAdd(storeName("AllTime", stat), key, amount)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Reads

local function readEntries(name: string): ({ { key: string, value: number } }, boolean)
	local store = getStore(name)
	if store then
		local ok, result = pcall(function()
			local pages = (store :: OrderedDataStore):GetSortedAsync(false, SCAN)
			return pages:GetCurrentPage()
		end)
		if ok and typeof(result) == "table" then
			local list: { { key: string, value: number } } = {}
			for _, entry in result do
				if typeof(entry) == "table" and typeof(entry.key) == "string" then
					table.insert(list, { key = entry.key, value = clean(entry.value) })
				end
			end
			return list, true
		end
		failed(result)
		if not memoryOnly then
			return {}, false
		end
	end
	local list: { { key: string, value: number } } = {}
	for key, value in memoryStore(name) do
		if value > 0 then
			table.insert(list, { key = key, value = value })
		end
	end
	table.sort(list, function(a, b)
		if a.value ~= b.value then
			return a.value > b.value
		end
		return a.key < b.key
	end)
	while #list > SCAN do
		table.remove(list)
	end
	return list, true
end

-- The board for a store, cached; yields on a cache miss. Concurrent requests share one read.
local function board(name: string): Board
	local started = os.clock()
	while inflight[name] and os.clock() - started < INFLIGHT_WAIT do
		task.wait(0.1)
	end
	local cached = boards[name]
	if cached and os.clock() - cached.fetchedAt < CACHE_SECONDS then
		return cached
	end
	inflight[name] = true
	local entries, ok = readEntries(name)
	local result: Board
	if not ok and cached then
		result = cached -- keep the last good board; try again after the cache window
		result.fetchedAt = os.clock()
	else
		local rows: { Row } = {}
		local ranks: { [number]: Row } = {}
		for index, entry in entries do
			local userId = userIdOf(entry.key)
			if userId then
				local row: Row = { rank = index, userId = userId, name = "", value = entry.value }
				ranks[userId] = row
				if #rows < TOP then
					table.insert(rows, row)
				end
			end
		end
		for _, row in rows do
			row.name = nameOf(row.userId)
		end
		result = { rows = rows, ranks = ranks, fetchedAt = os.clock(), ok = ok }
	end
	boards[name] = result
	inflight[name] = nil
	return result
end

local function ownWeekly(name: string, userId: number): number
	local byUser = ownCache[name] or {}
	ownCache[name] = byUser
	local hit = byUser[userId]
	if hit and os.clock() - hit.at < CACHE_SECONDS then
		return hit.value
	end
	local value = 0
	local store = getStore(name)
	if store then
		local ok, result = pcall(function()
			return (store :: OrderedDataStore):GetAsync(keyFor(userId))
		end)
		if ok then
			value = clean(result)
		else
			failed(result)
		end
	end
	if store == nil or memoryOnly then
		value = clean(memoryStore(name)[keyFor(userId)])
	end
	-- Writes still waiting for the flush count too.
	local pending = pendingAdd[name]
	if pending then
		value += clean(pending[keyFor(userId)])
	end
	byUser[userId] = { value = value, at = os.clock() }
	return value
end

local function respond(player: Player, period: Period, stat: Stat)
	local week = isoWeek(os.time())
	local name = storeName(period, stat, week)
	local b = board(name)
	if player.Parent ~= Players then
		return
	end
	local mine = b.ranks[player.UserId]
	local value: number
	if period == "AllTime" then
		local profile = DataService.get(player)
		value = if profile then clean((profile.stats :: any)[PROFILE_FIELD[stat]]) else (if mine then mine.value else 0)
	elseif mine then
		value = mine.value
	else
		value = ownWeekly(name, player.UserId)
	end
	local rows: { any } = {}
	for _, row in b.rows do
		table.insert(rows, { rank = row.rank, userId = row.userId, name = row.name, value = row.value })
	end
	Net.event("LeaderboardData"):FireClient(player, {
		period = period,
		stat = stat,
		week = week,
		rows = rows,
		you = {
			userId = player.UserId,
			name = player.DisplayName,
			value = value,
			rank = if mine then mine.rank else nil,
		},
		scanned = SCAN,
		ok = b.ok,
	})
end

local function onRequest(player: Player, period: any, stat: any)
	local now = os.clock()
	local last = lastRequest[player]
	if last and now - last < REQUEST_COOLDOWN then
		return
	end
	lastRequest[player] = now
	if typeof(period) ~= "string" or typeof(stat) ~= "string" then
		return
	end
	local p = PERIODS[period]
	local s = STATS[stat]
	if p == nil or s == nil then
		return
	end
	task.spawn(function()
		local ok, err = pcall(respond, player, p, s)
		if not ok then
			warn("[Blackline] leaderboard reply failed: " .. tostring(err))
		end
	end)
end

function LeaderboardService.describe(): string
	local parts: { string } = { string.format("week=%s memory=%s", isoWeek(os.time()), tostring(memoryOnly)) }
	for name, store in memory do
		local count = 0
		for _ in store do
			count += 1
		end
		table.insert(parts, string.format("%s:%d", string.sub(name, #STORE_PREFIX + 1), count))
	end
	return table.concat(parts, " ")
end

----------------------------------------------------------------------------------------------------
-- Lifecycle

function LeaderboardService.init()
	if isStudio and game.PlaceId == 0 then
		useMemory("unpublished place")
	end
	Net.event("LeaderboardRequest").OnServerEvent:Connect(onRequest)
	Players.PlayerRemoving:Connect(function(player: Player)
		lastRequest[player] = nil
	end)
	game:BindToClose(function()
		local started = os.clock()
		local ok, err = pcall(flush)
		if not ok then
			warn("[Blackline] leaderboard flush on close failed: " .. tostring(err))
		end
		-- A retried write gets one more chance while the server is still up.
		if next(pendingAdd) ~= nil or next(pendingSet) ~= nil then
			task.wait(math.min(2, math.max(0, CLOSE_TIMEOUT - (os.clock() - started))))
			pcall(flush)
		end
	end)
end

function LeaderboardService.start()
	while true do
		task.wait(FLUSH_SECONDS)
		local ok, err = pcall(flush)
		if not ok then
			warn("[Blackline] leaderboard flush failed: " .. tostring(err))
		end
	end
end

return LeaderboardService
