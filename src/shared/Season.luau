--!strict
-- BLACKLINE seasons (Part 2 step 4). Config-driven: a new season is a new entry in Season.List.
-- Season XP is every bit of profile XP earned while the season runs (matches, contracts,
-- achievements), so nothing new has to be ground. Each tier needs XpPerTier. Rewards pay
-- automatically when a tier is reached (SeasonSystem), free track for everyone, premium track for
-- players who own the season's premium product.
-- Premium: while PremiumProductId is 0 the product does not exist and the SEASON window says
-- "Coming soon". The OWNER creates the developer product in Creator Hub, confirms the price and puts
-- its id here; PurchaseSystem then grants it and every premium tier already reached pays at once.

local Season = {}

export type Reward = { credits: number, item: string?, label: string }
export type Def = {
	id: string,
	number: number,
	name: string,
	startsAt: number, -- UTC seconds
	endsAt: number,
	tiers: number,
	xpPerTier: number,
	premiumProductId: number,
	premiumDisplayRobux: number,
	free: { Reward },
	premium: { Reward },
}

local function credits(n: number): Reward
	return { credits = n, item = nil, label = string.format("%d CR", n) }
end

-- An item reward; `fallback` Credits instead when the player already owns the item.
local function item(id: string, label: string, fallback: number): Reward
	return { credits = fallback, item = id, label = label }
end

local function track(tiers: number, base: Reward, special: { [number]: Reward }): { Reward }
	local list = {}
	for tier = 1, tiers do
		list[tier] = special[tier] or base
	end
	return list
end

Season.List = {
	{
		id = "S01",
		number = 1,
		name = "Obsidian Protocol",
		startsAt = 1796083200, -- 2026-12-01 00:00 UTC
		endsAt = 1803859200, -- 2027-03-01 00:00 UTC
		tiers = 50,
		xpPerTier = 1000,
		premiumProductId = 0, -- OWNER: create the developer product, then put its id here
		premiumDisplayRobux = 399,
		free = track(50, credits(50), {
			[5] = credits(150),
			[10] = item("tracer_cyan", "Cyan Tracer", 300),
			[15] = credits(200),
			[20] = item("tracer_crimson", "Crimson Tracer", 300),
			[25] = item("p9_sidekick_obsidian", "P-9 Obsidian skin", 700),
			[30] = credits(300),
			[35] = credits(350),
			[40] = credits(400),
			[45] = credits(500),
			[50] = item("ar47_vandal_obsidian", "AR-47 Obsidian skin", 900),
		}),
		premium = track(50, credits(100), {
			[10] = credits(500),
			[20] = credits(500),
			[30] = credits(500),
			[40] = credits(500),
			[50] = credits(1500),
		}),
	},
} :: { Def }

-- Catch-up (Part 2 step 5): a player who skipped at least one whole week of the season (or joined
-- after it started) gets +50% season XP until a bonus pool runs out. The pool is PerWeek bonus XP
-- per missed week, at most Max; coming back again refills it to the new size if that is bigger.
Season.WeekSeconds = 7 * 24 * 3600
Season.Catchup = {
	rate = 0.5,
	perWeek = 1500,
	max = 4500,
}

-- Whole weeks since the season started (0 in its first week).
function Season.weekOf(def: Def, now: number): number
	return math.max(0, math.floor((now - def.startsAt) / Season.WeekSeconds))
end

-- The season running at `now` (UTC seconds), or nil between seasons.
function Season.current(now: number): Def?
	for _, def in Season.List do
		if now >= def.startsAt and now < def.endsAt then
			return def
		end
	end
	return nil
end

function Season.get(id: any): Def?
	for _, def in Season.List do
		if def.id == id then
			return def
		end
	end
	return nil
end

-- Tier reached with `xp` season XP (0 .. tiers).
function Season.tierFor(def: Def, xp: number): number
	return math.clamp(math.floor(xp / def.xpPerTier), 0, def.tiers)
end

return Season
