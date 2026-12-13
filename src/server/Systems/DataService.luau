--!strict
-- BLACKLINE player data (docs/blackline/FLOW_SPEC.md, "Player data"). One profile per player in
-- DataStore BlacklineProfile_v1, key u_<userId>.
--
-- API
--   DataService.get(player): Profile?          the loaded profile (treat it as read-only), nil until loaded
--   DataService.update(player, fn): boolean    fn(profile) mutates it (must not yield); mirrors the
--                                              attributes, fires Changed and saves debounced. false if
--                                              the profile has not loaded.
--   DataService.ready(player): Profile?        yields until the profile has loaded; nil if the player left
--   DataService.isVolatile(player): boolean    true when the load failed and nothing will be saved
--   DataService.Changed                        Signal (player, profile) after every update and the load
--
-- Safety
--   * Every DataStore call is pcall'd and retried with backoff.
--   * A failed load never leads to a save: the player plays on in-memory defaults, the profile is
--     flagged Volatile (player attribute ProfileVolatile = true, a FlowNotice warns them) and it is
--     never written, so the stored profile cannot be overwritten with defaults.
--   * Studio without API access (or an unpublished place) runs every profile in memory and warns once.
--   * Saves are debounced (SAVE_DEBOUNCE), run on leave, and BindToClose waits for pending saves.
--   * A player who rejoins this server before their leave-save landed gets the in-memory profile
--     back (not a stale DataStore read); a failed leave-save is retried by the autosave loop.
--   * No cross-server session lock: joining another server within seconds of leaving can still
--     read the value from before the last save.
--
-- Attributes mirrored on the Player (clients read these, never the DataStore):
--   Credits, XP, Level, Equipped_<Primary|Secondary|Melee|Gadget1|Gadget2>, Tracer,
--   Charm, CompanionLook_<id> ("A" | "B", [Cinematic] the look picked for an owned companion with two
--   looks; stored as equipped["look:<id>"], "A" is the default and is not stored),
--   Owned (comma list, sorted, free items included), Setting_<name>, ProfileLoaded (true
--   once loaded), ProfileVolatile (true when nothing will save), and the daily supplies streak
--   (Progression.dailyStatus): DailyDay (1..7, the day the next claim pays), DailyReadyAt (server
--   time the next claim opens; 0 = ready now), DailyResetAt (server time the streak restarts at
--   day 1 if nothing is claimed; 0 = no streak), DailyStreak (claims in the current streak).
--   The daily attributes are computed when the profile changes; a client past DailyResetAt shows
--   day 1 itself, and the claim re-checks on the server.
--
-- Version 2 (Armory): every profile owns the free items (Progression.freeItems). A version 1
-- profile also keeps the weapons it had equipped, since every built weapon was free in version 1.
-- New fields: dailyStreak, equipped.charm.
-- Later fields without a version bump (missing = default): outfit (Design Shop asset ids, mirrored as
-- the DesignOutfit attribute, a comma list); reviveTokens + reviveOps (ReviveTokenSystem mirrors the
-- ReviveTokens attribute itself).
-- [TrapPlants] trapPlants (item id -> count) + trapOps (TrapPlantSystem mirrors TrapCount_<id> attributes).
--
-- Profile note: `rewarded` maps sessionKey -> the server time it was awarded (FLOW_SPEC shows
-- `true`); the time lets RewardSystem keep only the newest entries. Check it with `~= nil`.
--
-- Levels and career (HEALTH_PROGRESSION_SPEC.md sections 2 and 3): `unlocks` is a set of level
-- reward ids; every reward at or below the profile's level is granted on load and after every
-- update, so the set can never miss one. `stats` holds the career totals (matches, wins, kills =
-- eliminations, deaths, assists, captures, medkitHealed). Fields missing from older profiles
-- default to 0 / empty. Mirrored as attributes too: Unlocks (comma list, sorted) and
-- Career_<Matches|Wins|Eliminations|Deaths|Assists|Captures|MedkitHealed> (the HQ Career screen).

local HttpService = game:GetService("HttpService")
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local Wildlife = require(Shared.PortWildlife)
local Mastery = require(Shared.Mastery)
local Achievements = require(Shared.Achievements)
local Skins = require(Shared.Skins)
local CinematicConfig = require(Shared.CinematicConfig) -- [Cinematic] companion looks
local Config = require(Shared.Config)
local Signal = require(Shared.Util.Signal)

-- Career totals. `kills` is the career eliminations count (the name LeaderboardService reads).
export type Stats = {
	kills: number,
	deaths: number,
	assists: number,
	captures: number,
	matches: number,
	wins: number,
	medkitHealed: number, -- lifetime HP restored by the Field Medkit
}

export type Profile = {
	version: number,
	xp: number,
	level: number,
	credits: number,
	owned: { [string]: boolean },
	unlocks: { [string]: boolean }, -- level reward ids (Progression.LevelRewards)
	equipped: { [string]: string },
	settings: { [string]: number | boolean },
	dailyClaimedAt: number,
	dailyStreak: number,
	rewarded: { [string]: number },
	stats: Stats,
	receipts: { [string]: number }, -- Robux PurchaseId -> ProductId (PurchaseSystem: grant once)
	contracts: any, -- ContractSystem state: { day, week, progress, claimed, lastMatch }
	petXP: { [string]: number },
	mastery: { [string]: number }, -- MasterySystem: weapon id -> total mastery XP
	achievements: any, -- AchievementSystem: { unlocked = { [id] = true }, n = { [counter] = number }, lastMatch }
	wishlist: { [string]: boolean }, -- ShopSystem: Armory items the player starred (max MAX_WISHLIST)
	purchases: { Purchase }, -- ShopSystem: newest last, at most MAX_PURCHASES
	season: any, -- SeasonSystem: { id, xp, lastXp, paidFree, paidPremium, lastWeek?, catchup }
	outfit: { number }, -- OutfitSystem: Roblox catalog asset ids worn from the Design Shop (empty = own avatar)
	reviveTokens: number, -- ReviveTokenSystem: stored revive tokens (shared/ReviveShop.luau), whole, >= 0
	reviveOps: { [string]: number }, -- ReviveTokenSystem: Credits operation id -> server time (idempotent buys)
	-- [ReviveRobux] PurchaseSystem: Robux revive purchases (loyalty) and one-time specials used.
	reviveRobuxBuys: number,
	reviveSpecials: { [string]: boolean },
	-- [GadgetsV2] UpgradeSystem: Ghost Module cloak upgrade tier (0..10) and Credits op ids (idempotent buys).
	cloakTier: number,
	upgradeOps: { [string]: number },
	-- [TrapPlants] TrapPlantSystem: trap plant stacks (item id -> count, 0..999) and Credits op ids (idempotent buys).
	trapPlants: { [string]: number },
	trapOps: { [string]: number },
}

-- One Credits purchase in the history list (one entry per cart).
export type Purchase = { ids: { string }, credits: number, at: number }
local MAX_WISHLIST = 30
local MAX_PURCHASES = 30

local DataService = {}
DataService.MaxWishlist = MAX_WISHLIST
DataService.MaxPurchases = MAX_PURCHASES
DataService.Changed = Signal.new() -- (player: Player, profile: Profile)

-- Infrastructure constants (not gameplay tuning).
local STORE_NAME = "BlacklineProfile_v1"
local KEY_PREFIX = "u_"
local PROFILE_VERSION = 2
local LOAD_ATTEMPTS = 4
local SAVE_ATTEMPTS = 3
local RETRY_BASE_SECONDS = 1 -- 1, 2, 4 ... between attempts
local SAVE_DEBOUNCE = 8 -- seconds; DataStores allow one write per key every 6 s
local AUTOSAVE_SECONDS = 120
local CLOSE_TIMEOUT = 25
local MAX_OWNED = 5000 -- sanity bound when reconciling stored data (high: paid items must never drop)
local MAX_REWARDED = 200

type Record = {
	userId: number,
	profile: Profile,
	volatile: boolean,
	dirty: boolean,
	saving: boolean,
	saveQueued: boolean,
	saveScheduled: boolean,
}

local store: DataStore? = nil
local memoryOnly = false
local warnedMemory = false
local records: { [Player]: Record } = {}
local loading: { [Player]: boolean } = {}
local waiters: { [Player]: { thread } } = {}
local pendingSaves = 0
-- Players who left while their last save was still pending (dirty, in flight or failed), by
-- userId. A rejoin to this server reuses that profile instead of reading a DataStore value the
-- pending save hasn't replaced yet (which would roll back purchases and rewards).
local departed: { [number]: Record } = {}
-- Players whose PlayerRemoving already ran (weak keys; ready() must not wait on them).
local gone: { [Player]: boolean } = setmetatable({} :: { [Player]: boolean }, { __mode = "k" })

local function keyFor(userId: number): string
	return KEY_PREFIX .. tostring(userId)
end

local function useMemory(reason: string)
	memoryOnly = true
	if not warnedMemory then
		warnedMemory = true
		warn("[Blackline] DataStores unavailable (" .. reason .. "); player data runs in memory and will not be saved.")
	end
end

-- Studio without "Enable Studio Access to API Services", or an unpublished place.
local function isNoAccessError(message: string): boolean
	if not RunService:IsStudio() then
		return false
	end
	local lower = string.lower(message)
	return string.find(lower, "studioaccesstoapisnotallowed", 1, true) ~= nil
		or string.find(lower, "studio access", 1, true) ~= nil
		or string.find(lower, "publish this place", 1, true) ~= nil
		or string.find(lower, "api services", 1, true) ~= nil
end

-- Reconcile ------------------------------------------------------------------------------------

local function wholeNumber(value: any, default: number, min: number, max: number): number
	if typeof(value) ~= "number" or value ~= value then
		return default
	end
	return math.clamp(math.floor(value), min, max)
end

local function defaultSettings(): { [string]: number | boolean }
	local settings: { [string]: number | boolean } = {}
	for name, spec in Progression.Settings do
		settings[name] = spec.default
	end
	return settings
end

local function freeOwned(): { [string]: boolean }
	local owned: { [string]: boolean } = {}
	for _, id in Progression.freeItems() do
		owned[id] = true
	end
	return owned
end

local function defaultStats(): Stats
	return { kills = 0, deaths = 0, assists = 0, captures = 0, matches = 0, wins = 0, medkitHealed = 0 }
end

local function defaultProfile(): Profile
	return {
		version = PROFILE_VERSION,
		xp = 0,
		level = 1,
		credits = Progression.StartingCredits,
		owned = freeOwned(),
		unlocks = {},
		equipped = table.clone(Progression.DefaultEquipped),
		settings = defaultSettings(),
		dailyClaimedAt = 0,
		dailyStreak = 0,
		rewarded = {},
		stats = defaultStats(),
		receipts = {},
		contracts = nil,
		petXP = {},
		mastery = {},
		achievements = nil,
		wishlist = {},
		purchases = {},
		season = nil,
		outfit = {},
		reviveTokens = 0,
		reviveOps = {},
		reviveRobuxBuys = 0, -- [ReviveRobux]
		reviveSpecials = {}, -- [ReviveRobux]
		cloakTier = 0, -- [GadgetsV2]
		upgradeOps = {}, -- [GadgetsV2]
		trapPlants = {}, -- [TrapPlants]
		trapOps = {}, -- [TrapPlants]
	}
end

-- Grants every level reward at or below the profile's level (never removes one).
local function syncUnlocks(profile: Profile)
	for _, reward in Progression.rewardsUpTo(profile.level) do
		profile.unlocks[reward.id] = true
	end
	if profile.unlocks.banner_district09 then
		profile.owned.banner_district09 = true
		profile.wishlist.banner_district09 = nil
	end
end

-- Builds a clean profile from whatever the DataStore returned: missing or mistyped fields get
-- defaults, unknown fields are dropped. Item validity (owned ids, equipped ids) is checked by the
-- systems that use them (LoadoutSystem falls back to defaults for anything it can't equip).
local function reconcile(raw: any): Profile
	local profile = defaultProfile()
	if typeof(raw) ~= "table" then
		return profile
	end
	profile.xp = wholeNumber(raw.xp, 0, 0, 1e9)
	profile.level = Progression.levelFromXp(profile.xp)
	profile.credits = wholeNumber(raw.credits, Progression.StartingCredits, 0, 1e9)
	profile.dailyClaimedAt = wholeNumber(raw.dailyClaimedAt, 0, 0, 1e10)
	profile.dailyStreak = wholeNumber(raw.dailyStreak, 0, 0, #Progression.Daily.Rewards)
	local storedVersion = wholeNumber(raw.version, 1, 0, 1e6)

	if typeof(raw.owned) == "table" then
		local n = 0
		for id, value in raw.owned do
			if typeof(id) == "string" and value == true and #id <= 64 then
				profile.owned[id] = true
				n += 1
				if n >= MAX_OWNED then
					break
				end
			end
		end
	end

	if typeof(raw.equipped) == "table" then
		for slot, default in Progression.DefaultEquipped do
			local id = raw.equipped[slot]
			profile.equipped[slot] = if typeof(id) == "string" and #id > 0 and #id <= 64 then id else default
		end
		-- Version 1 had every built weapon free: keep the ones this profile had equipped.
		if storedVersion < 2 then
			for _, slot in { "Primary", "Secondary", "Melee" } do
				local id = raw.equipped[slot]
				local item = if typeof(id) == "string" then Progression.shopItem(id) else nil
				if item and (item.kind == "Weapon" or item.kind == "Melee") then
					profile.owned[item.id] = true
				end
			end
		end
	end
	-- Cosmetics are checked here (LoadoutSystem only checks weapons and gadgets).
	local tracer = profile.equipped.tracer
	local tracerItem = Progression.shopItem(tracer)
	if tracerItem == nil or tracerItem.kind ~= "Tracer" or not Progression.owns(profile.owned, tracer) then
		profile.equipped.tracer = Progression.DefaultEquipped.tracer
	end
	local charm = profile.equipped.charm or ""
	local charmItem = if charm ~= "" then Progression.shopItem(charm) else nil
	if charm ~= "" and (charmItem == nil or charmItem.kind ~= "Charm" or not Progression.owns(profile.owned, charm)) then
		profile.equipped.charm = ""
	end
	-- Weapon skins: equipped["skin:<weaponId>"] = an owned skin made for that weapon.
	if typeof(raw.equipped) == "table" then
		for key, id in raw.equipped do
			local weaponId = if typeof(key) == "string" then string.match(key, "^skin:([%w_]+)$") else nil
			local skin = Skins.get(id)
			if weaponId and skin and skin.weapon == weaponId and Progression.owns(profile.owned, skin.id) then
				profile.equipped[key] = skin.id
			end
		end
	end
	-- [Cinematic] Companion looks: equipped["look:<id>"] = a non-default look of CinematicConfig.Variants[id]
	-- for an owned companion (pet_<id>).
	if typeof(raw.equipped) == "table" then
		for key, look in raw.equipped do
			local companion = if typeof(key) == "string" then string.match(key, "^look:(%a+)$") else nil
			local looks = if companion then CinematicConfig.Variants[companion] else nil
			if companion and looks and typeof(look) == "string" and look ~= looks[1] and table.find(looks, look)
				and Progression.owns(profile.owned, "pet_" .. companion)
			then
				profile.equipped[key] = look
			end
		end
	end
	-- Wishlist: known, not-yet-owned items only.
	if typeof(raw.wishlist) == "table" then
		local n = 0
		for id, on in raw.wishlist do
			if on == true and typeof(id) == "string" and Progression.shopItem(id) and not Progression.owns(profile.owned, id) and n < MAX_WISHLIST then
				profile.wishlist[id] = true
				n += 1
			end
		end
	end
	-- Season pass state: one season's numbers, all whole and non-negative.
	if typeof(raw.season) == "table" and typeof(raw.season.id) == "string" and #raw.season.id <= 16 then
		local s = raw.season
		profile.season = {
			id = s.id,
			xp = wholeNumber(s.xp, 0, 0, 1e7),
			lastXp = wholeNumber(s.lastXp, 0, 0, 1e12),
			paidFree = wholeNumber(s.paidFree, 0, 0, 1000),
			paidPremium = wholeNumber(s.paidPremium, 0, 0, 1000),
			lastWeek = if typeof(s.lastWeek) == "number" then wholeNumber(s.lastWeek, 0, -1000, 1000) else nil,
			catchup = wholeNumber(s.catchup, 0, 0, 1e6),
		}
	end
	-- Purchase history: well-formed entries, newest MAX_PURCHASES kept.
	if typeof(raw.purchases) == "table" then
		for _, entry in raw.purchases do
			if typeof(entry) == "table" and typeof(entry.ids) == "table" and typeof(entry.credits) == "number" and typeof(entry.at) == "number" then
				local ids = {}
				for _, id in entry.ids do
					if typeof(id) == "string" and #id <= 64 and #ids < 10 then
						table.insert(ids, id)
					end
				end
				table.insert(profile.purchases, { ids = ids, credits = wholeNumber(entry.credits, 0, 0, 1e9), at = wholeNumber(entry.at, 0, 0, 1e10) })
			end
		end
		while #profile.purchases > MAX_PURCHASES do
			table.remove(profile.purchases, 1)
		end
	end

	-- Design Shop outfit (added without a version bump: older profiles simply have none). Whole,
	-- positive, unique ids, at most Config.DesignShop.MaxOutfitItems; OutfitSystem re-checks the
	-- asset types before anything is worn.
	if typeof(raw.outfit) == "table" then
		local seen: { [number]: boolean } = {}
		for _, id in raw.outfit do
			if typeof(id) == "number" and id == id and id >= 1 and id <= 1e15 and id == math.floor(id) and not seen[id] and #profile.outfit < Config.DesignShop.MaxOutfitItems then
				seen[id] = true
				table.insert(profile.outfit, id)
			end
		end
	end

	-- Revive tokens (ReviveTokenSystem; added without a version bump: older profiles have none).
	-- Paid inventory, so the bound is generous; reviveOps keeps recent Credits operation ids only.
	profile.reviveTokens = wholeNumber(raw.reviveTokens, 0, 0, 1e6)
	if typeof(raw.reviveOps) == "table" then
		local n = 0
		for key, value in raw.reviveOps do
			if typeof(key) == "string" and #key <= 64 and typeof(value) == "number" and value == value and n < 64 then
				profile.reviveOps[key] = value
				n += 1
			end
		end
	end
	-- [ReviveRobux] Robux revive purchase count and the one-time specials used (sku -> true).
	profile.reviveRobuxBuys = wholeNumber(raw.reviveRobuxBuys, 0, 0, 1e6)
	if typeof(raw.reviveSpecials) == "table" then
		for key, value in raw.reviveSpecials do
			if typeof(key) == "string" and #key <= 32 and value == true then
				profile.reviveSpecials[key] = true
			end
		end
	end
	-- [GadgetsV2] Ghost Module upgrade tier (UpgradeSystem) and its recent Credits operation ids.
	profile.cloakTier = wholeNumber(raw.cloakTier, 0, 0, 10)
	if typeof(raw.upgradeOps) == "table" then
		local n = 0
		for key, value in raw.upgradeOps do
			if typeof(key) == "string" and #key <= 64 and typeof(value) == "number" and value == value and n < 64 then
				profile.upgradeOps[key] = value
				n += 1
			end
		end
	end
	-- [TrapPlants] Trap plant stacks (generic: short word keys, whole counts) and recent Credits op ids.
	if typeof(raw.trapPlants) == "table" then
		local n = 0
		for key, value in raw.trapPlants do
			if typeof(key) == "string" and #key <= 32 and string.match(key, "^[%w_]+$") ~= nil and n < 16 then
				local count = wholeNumber(value, 0, 0, 999)
				if count > 0 then
					profile.trapPlants[key] = count
					n += 1
				end
			end
		end
	end
	if typeof(raw.trapOps) == "table" then
		local n = 0
		for key, value in raw.trapOps do
			if typeof(key) == "string" and #key <= 64 and typeof(value) == "number" and value == value and n < 64 then
				profile.trapOps[key] = value
				n += 1
			end
		end
	end

	if typeof(raw.settings) == "table" then
		for name in Progression.Settings do
			local ok, value = Progression.cleanSetting(name, raw.settings[name])
			if ok and value ~= nil then
				profile.settings[name] = value
			end
		end
	end

	-- Contracts (ContractSystem re-validates the period on use; only plain numbers / flags are kept).
	if typeof(raw.contracts) == "table" then
		local c = raw.contracts
		local clean = { day = wholeNumber(c.day, 0, 0, 1e7), week = wholeNumber(c.week, 0, 0, 1e7), progress = {}, claimed = {}, lastMatch = if typeof(c.lastMatch) == "string" then string.sub(c.lastMatch, 1, 64) else "" }
		if typeof(c.progress) == "table" then
			for id, v in c.progress do
				if typeof(id) == "string" and #id <= 32 and typeof(v) == "number" then
					clean.progress[id] = math.clamp(math.floor(v), 0, 1e7)
				end
			end
		end
		if typeof(c.claimed) == "table" then
			for id, v in c.claimed do
				if typeof(id) == "string" and #id <= 48 and v == true then
					clean.claimed[id] = true
				end
			end
		end
		profile.contracts = clean
	end

	profile.petXP = Wildlife.cleanXP(raw.petXP)
	-- Weapon mastery: only known weapon ids, whole non-negative XP (capped well past level 20).
	if typeof(raw.mastery) == "table" then
		for id, xp in raw.mastery do
			if Mastery.isWeapon(id) and typeof(xp) == "number" then
				profile.mastery[id] = wholeNumber(xp, 0, 0, 1e7)
			end
		end
	end

	-- Achievements: known ids only, known counters only.
	if typeof(raw.achievements) == "table" then
		local a = raw.achievements
		local clean = { unlocked = {}, n = {}, lastMatch = if typeof(a.lastMatch) == "string" then string.sub(a.lastMatch, 1, 64) else "" }
		if typeof(a.unlocked) == "table" then
			for id, v in a.unlocked do
				if typeof(id) == "string" and v == true and Achievements.get(id) then
					clean.unlocked[id] = true
				end
			end
		end
		if typeof(a.n) == "table" then
			for _, key in Achievements.Counters do
				local v = a.n[key]
				if typeof(v) == "number" then
					clean.n[key] = wholeNumber(v, 0, 0, 1e9)
				end
			end
		end
		profile.achievements = clean
	end

	-- Purchase receipts are never trimmed: they are what stops a paid grant from repeating.
	if typeof(raw.receipts) == "table" then
		for key, value in raw.receipts do
			if typeof(key) == "string" and #key <= 64 and typeof(value) == "number" then
				profile.receipts[key] = value
			end
		end
	end

	if typeof(raw.rewarded) == "table" then
		local n = 0
		for key, value in raw.rewarded do
			if typeof(key) == "string" then
				-- Older data may hold `true`; it still guards, it just sorts as oldest.
				profile.rewarded[key] = if typeof(value) == "number" and value == value then value else 0
				n += 1
				if n >= MAX_REWARDED then
					break
				end
			end
		end
	end

	if typeof(raw.stats) == "table" then
		local s = raw.stats
		profile.stats = {
			kills = wholeNumber(s.kills, 0, 0, 1e9),
			deaths = wholeNumber(s.deaths, 0, 0, 1e9),
			assists = wholeNumber(s.assists, 0, 0, 1e9),
			captures = wholeNumber(s.captures, 0, 0, 1e9),
			matches = wholeNumber(s.matches, 0, 0, 1e9),
			wins = wholeNumber(s.wins, 0, 0, 1e9),
			medkitHealed = wholeNumber(s.medkitHealed, 0, 0, 1e12),
		}
	end

	-- Level reward unlocks: only known ids are kept; anything earned by level is (re)granted.
	if typeof(raw.unlocks) == "table" then
		for id, value in raw.unlocks do
			if typeof(id) == "string" and value == true and Progression.levelRewardById(id) ~= nil then
				profile.unlocks[id] = true
			end
		end
	end
	syncUnlocks(profile)
	local banner = Progression.shopItem(profile.equipped.banner)
	if not banner or banner.kind ~= "Banner" or not profile.owned[banner.id] then
		profile.equipped.banner = ""
	end
	return profile
end

-- A plain deep copy for the DataStore (no shared references with the live profile).
local function snapshot(profile: Profile): { [string]: any }
	return {
		version = PROFILE_VERSION,
		xp = profile.xp,
		level = profile.level,
		credits = profile.credits,
		owned = table.clone(profile.owned),
		unlocks = table.clone(profile.unlocks),
		equipped = table.clone(profile.equipped),
		settings = table.clone(profile.settings),
		dailyClaimedAt = profile.dailyClaimedAt,
		dailyStreak = profile.dailyStreak,
		rewarded = table.clone(profile.rewarded),
		stats = table.clone(profile.stats),
		receipts = table.clone(profile.receipts),
		contracts = profile.contracts,
		petXP = table.clone(profile.petXP),
		mastery = table.clone(profile.mastery),
		achievements = profile.achievements,
		wishlist = table.clone(profile.wishlist),
		purchases = profile.purchases,
		season = profile.season,
		outfit = table.clone(profile.outfit),
		reviveTokens = profile.reviveTokens,
		reviveOps = table.clone(profile.reviveOps),
		reviveRobuxBuys = profile.reviveRobuxBuys, -- [ReviveRobux]
		reviveSpecials = table.clone(profile.reviveSpecials), -- [ReviveRobux]
		cloakTier = profile.cloakTier, -- [GadgetsV2]
		upgradeOps = table.clone(profile.upgradeOps), -- [GadgetsV2]
		trapPlants = table.clone(profile.trapPlants), -- [TrapPlants]
		trapOps = table.clone(profile.trapOps), -- [TrapPlants]
	}
end

-- Attribute mirror -------------------------------------------------------------------------------

local function ownedList(profile: Profile): string
	local list: { string } = {}
	local seen: { [string]: boolean } = {}
	for id, value in profile.owned do
		if value == true and not seen[id] then
			seen[id] = true
			table.insert(list, id)
		end
	end
	for id, item in Progression.ShopCatalog do
		if item.free and not seen[id] then
			seen[id] = true
			table.insert(list, id)
		end
	end
	table.sort(list)
	return table.concat(list, ",")
end

local function mirror(player: Player, profile: Profile)
	for _,name in Wildlife.Names do
		player:SetAttribute("PetXP_"..name,profile.petXP[name] or 0)
	end
	player:SetAttribute("Credits", profile.credits)
	player:SetAttribute("XP", profile.xp)
	player:SetAttribute("Level", profile.level)
	for _, slot in Progression.EquipSlots do
		player:SetAttribute("Equipped_" .. slot, profile.equipped[slot])
	end
	player:SetAttribute("Tracer", profile.equipped.tracer)
	player:SetAttribute("Charm", profile.equipped.charm or "")
	player:SetAttribute("Banner", profile.equipped.banner or "")
	local skins: { [string]: string } = {}
	for key, id in profile.equipped do
		local weaponId = string.match(key, "^skin:([%w_]+)$")
		if weaponId then
			skins[weaponId] = id
		end
	end
	player:SetAttribute("Skins", HttpService:JSONEncode(skins))
	-- [Cinematic] the look picked for each companion with more than one look ("A" when none is stored).
	for companion, looks in CinematicConfig.Variants do
		if #looks > 1 then
			player:SetAttribute("CompanionLook_" .. companion, profile.equipped["look:" .. companion] or looks[1])
		end
	end
	local wish: { string } = {}
	for id in profile.wishlist do
		table.insert(wish, id)
	end
	table.sort(wish)
	player:SetAttribute("Wishlist", table.concat(wish, ","))
	player:SetAttribute("PurchaseHistory", HttpService:JSONEncode(profile.purchases))
	local outfitIds: { string } = {}
	for _, id in profile.outfit do
		table.insert(outfitIds, string.format("%d", id))
	end
	player:SetAttribute("DesignOutfit", table.concat(outfitIds, ","))
	player:SetAttribute("Owned", ownedList(profile))
	local day, readyAt, resetAt = Progression.dailyStatus(profile.dailyStreak, profile.dailyClaimedAt, workspace:GetServerTimeNow())
	player:SetAttribute("DailyDay", day)
	player:SetAttribute("DailyReadyAt", readyAt)
	player:SetAttribute("DailyResetAt", resetAt)
	player:SetAttribute("DailyStreak", if resetAt > 0 then profile.dailyStreak else 0)
	for name, value in profile.settings do
		player:SetAttribute("Setting_" .. name, value)
	end
	-- Level rewards and career totals (HQ Career screen, results screen).
	local unlockList: { string } = {}
	for id, value in profile.unlocks do
		if value == true then
			table.insert(unlockList, id)
		end
	end
	table.sort(unlockList)
	player:SetAttribute("Unlocks", table.concat(unlockList, ","))
	local s = profile.stats
	player:SetAttribute("Career_Matches", s.matches)
	player:SetAttribute("Career_Wins", s.wins)
	player:SetAttribute("Career_Eliminations", s.kills)
	player:SetAttribute("Career_Deaths", s.deaths)
	player:SetAttribute("Career_Assists", s.assists)
	player:SetAttribute("Career_Captures", s.captures)
	player:SetAttribute("Career_MedkitHealed", s.medkitHealed)
end

-- Saving -----------------------------------------------------------------------------------------

local function persistent(record: Record): boolean
	return not memoryOnly and not record.volatile and store ~= nil
end

local function save(record: Record): boolean
	if not persistent(record) then
		record.dirty = false
		return true
	end
	if record.saving then
		record.saveQueued = true
		return false
	end
	local dataStore = store :: DataStore
	record.saving = true
	record.dirty = false
	pendingSaves += 1
	local userId = record.userId
	local key = keyFor(userId)
	local data = snapshot(record.profile)
	local ok = false
	for attempt = 1, SAVE_ATTEMPTS do
		local success, err = pcall(function()
			dataStore:SetAsync(key, data, { userId })
		end)
		if success then
			ok = true
			break
		end
		warn(string.format("[Blackline] profile save failed for %d (attempt %d): %s", userId, attempt, tostring(err)))
		if attempt < SAVE_ATTEMPTS then
			task.wait(RETRY_BASE_SECONDS * 2 ^ (attempt - 1))
		end
	end
	if not ok then
		record.dirty = true -- try again on the next debounce, autosave or leave
	end
	pendingSaves -= 1
	record.saving = false
	if record.saveQueued then
		record.saveQueued = false
		if record.dirty then
			task.spawn(save, record)
		end
	end
	if departed[userId] == record and not record.saving and not record.dirty then
		departed[userId] = nil -- the stored value is current again
	end
	return ok
end

local function scheduleSave(player: Player, record: Record)
	if record.saveScheduled or not persistent(record) then
		return
	end
	record.saveScheduled = true
	task.delay(SAVE_DEBOUNCE, function()
		record.saveScheduled = false
		if record.dirty and records[player] == record then
			save(record)
		end
	end)
end

-- Loading ----------------------------------------------------------------------------------------

local function wake(player: Player, profile: Profile?)
	local list = waiters[player]
	waiters[player] = nil
	if list then
		for _, thread in list do
			task.spawn(thread, profile)
		end
	end
end

-- Returns (ok, raw data). ok = false only when every attempt failed for a real outage.
local function fetch(userId: number): (boolean, any)
	local dataStore = store
	if memoryOnly or dataStore == nil then
		return true, nil
	end
	local key = keyFor(userId)
	for attempt = 1, LOAD_ATTEMPTS do
		local success, result = pcall(function(): any
			-- Outer parentheses keep only the value (GetAsync also returns DataStoreKeyInfo).
			return ((dataStore :: DataStore):GetAsync(key))
		end)
		if success then
			return true, result
		end
		local message = tostring(result)
		if isNoAccessError(message) then
			useMemory(message)
			return true, nil
		end
		warn(string.format("[Blackline] profile load failed for %d (attempt %d): %s", userId, attempt, message))
		if attempt < LOAD_ATTEMPTS then
			task.wait(RETRY_BASE_SECONDS * 2 ^ (attempt - 1))
		end
	end
	return false, nil
end

local function load(player: Player)
	if records[player] or loading[player] then
		return
	end
	local userId = player.UserId
	local record: Record
	local previous = departed[userId]
	if previous then
		-- Rejoined this server before the last save landed: the in-memory profile is the newest.
		-- Mark it dirty so this session writes it again (covers a leave-save that failed).
		departed[userId] = nil
		record = {
			userId = userId,
			profile = previous.profile,
			volatile = false,
			dirty = true,
			saving = false,
			saveQueued = false,
			saveScheduled = false,
		}
	else
		loading[player] = true
		local ok, raw = fetch(userId)
		if not loading[player] or player.Parent ~= Players then
			-- Left while loading: nothing to keep, nothing to save.
			loading[player] = nil
			return
		end
		loading[player] = nil
		record = {
			userId = userId,
			profile = reconcile(raw),
			volatile = not ok,
			dirty = false,
			saving = false,
			saveQueued = false,
			saveScheduled = false,
		}
	end
	records[player] = record
	if record.dirty then
		scheduleSave(player, record)
	end
	mirror(player, record.profile)
	player:SetAttribute("ProfileVolatile", record.volatile)
	player:SetAttribute("ProfileLoaded", true)
	if record.volatile then
		warn("[Blackline] profile for " .. player.UserId .. " failed to load; this session will not be saved.")
		Net.event("FlowNotice"):FireClient(player, "DataError", "Your progress couldn't load. Nothing from this session will be saved; rejoin to try again.")
	end
	wake(player, record.profile)
	DataService.Changed:Fire(player, record.profile)
end

local function onPlayerRemoving(player: Player)
	gone[player] = true
	loading[player] = nil
	local record = records[player]
	records[player] = nil
	wake(player, nil)
	if record and persistent(record) and (record.dirty or record.saving) then
		departed[record.userId] = record
		if record.dirty then
			task.spawn(save, record)
		end
	end
end

-- API --------------------------------------------------------------------------------------------

function DataService.get(player: Player): Profile?
	local record = records[player]
	return if record then record.profile else nil
end

function DataService.isVolatile(player: Player): boolean
	local record = records[player]
	return record ~= nil and record.volatile
end

-- True once the profile has loaded (volatile or not).
function DataService.isLoaded(player: Player): boolean
	return records[player] ~= nil
end

function DataService.ready(player: Player): Profile?
	local record = records[player]
	if record then
		return record.profile
	end
	if gone[player] or player.Parent ~= Players then
		return nil
	end
	local list = waiters[player]
	if list == nil then
		list = {}
		waiters[player] = list
	end
	table.insert(list :: { thread }, coroutine.running())
	return coroutine.yield()
end

-- Saves the profile now and waits for the write (purchases). True when the stored value is current.
function DataService.saveNow(player: Player): boolean
	local record = records[player]
	if record == nil then
		return false
	end
	if not persistent(record) then
		return true -- Studio / no API access: the in-memory profile is the record
	end
	record.dirty = true
	for _ = 1, 20 do
		if not record.saving then
			break
		end
		task.wait(0.25)
	end
	return save(record)
end

function DataService.update(player: Player, fn: (Profile) -> ()): boolean
	local record = records[player]
	if record == nil then
		return false
	end
	fn(record.profile)
	local profile = record.profile
	profile.credits = math.max(0, math.floor(profile.credits))
	profile.xp = math.max(0, math.floor(profile.xp))
	profile.level = Progression.levelFromXp(profile.xp)
	syncUnlocks(profile)
	mirror(player, profile)
	record.dirty = true
	scheduleSave(player, record)
	DataService.Changed:Fire(player, profile)
	return true
end

function DataService.init()
	if game.PlaceId == 0 then
		useMemory("unpublished place")
	else
		local ok, result = pcall(function(): DataStore
			return DataStoreService:GetDataStore(STORE_NAME)
		end)
		if ok then
			store = result
		else
			useMemory(tostring(result))
		end
	end
	Players.PlayerAdded:Connect(function(player: Player)
		task.spawn(load, player)
	end)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	game:BindToClose(function()
		if not memoryOnly then
			for _, record in records do
				if record.dirty or record.saving then
					task.spawn(save, record)
				end
			end
			for _, record in departed do
				if record.dirty and not record.saving then
					task.spawn(save, record)
				end
			end
		end
		local started = os.clock()
		while pendingSaves > 0 and os.clock() - started < CLOSE_TIMEOUT do
			task.wait(0.1)
		end
	end)
end

function DataService.start()
	-- Players who joined before init connected PlayerAdded (Studio play solo).
	for _, player in Players:GetPlayers() do
		task.spawn(load, player)
	end
	while true do
		task.wait(AUTOSAVE_SECONDS)
		for _, record in records do
			if record.dirty and not record.saving then
				task.spawn(save, record)
			end
		end
		-- Retry leave-saves that failed (the player is gone; the profile is still in memory).
		for _, record in departed do
			if record.dirty and not record.saving then
				task.spawn(save, record)
			end
		end
	end
end

return DataService
