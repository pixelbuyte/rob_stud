--!strict
-- BLACKLINE contracts (Part 2 step 1, docs/blackline/PART2_PLAN.md). Templates only: a server
-- ContractSystem picks each player's 3 daily and 7 weekly contracts from these lists with a
-- deterministic seed (userId + day / week number), so no AI API and no stored random state is needed.
-- Progress comes from the match stats StatsSystem already keeps (M_Kills, M_Assists, M_Captures,
-- M_ObjectiveSeconds, M_Damage, M_Healed) plus "wins" and "matches", added at match end.
-- Missing a day never costs anything: unfinished contracts simply rotate out.

export type Stat = "kills" | "assists" | "captures" | "objectiveSeconds" | "damage" | "healed" | "wins" | "matches"

export type Template = {
	id: string,
	title: string,
	description: string, -- "%d" is replaced by the goal
	stat: Stat,
	goal: number,
	xp: number,
	credits: number,
}

local Contracts = {}

Contracts.DAILY_COUNT = 3
Contracts.WEEKLY_COUNT = 7
Contracts.DAY_SECONDS = 86400
Contracts.WEEK_SECONDS = 7 * 86400
Contracts.WEEK_EPOCH_OFFSET = 4 * 86400 -- weeks start on Monday 00:00 UTC (1970-01-01 was a Thursday)

Contracts.Daily = {
	{ id = "d_elim_15", title = "Tactical Eliminations", description = "Get %d eliminations", stat = "kills", goal = 15, xp = 500, credits = 150 },
	{ id = "d_elim_25", title = "Clear the Lane", description = "Get %d eliminations", stat = "kills", goal = 25, xp = 750, credits = 200 },
	{ id = "d_assist_8", title = "Support Operator", description = "Earn %d assists", stat = "assists", goal = 8, xp = 500, credits = 150 },
	{ id = "d_damage_2000", title = "Suppressing Fire", description = "Deal %d damage", stat = "damage", goal = 2000, xp = 500, credits = 150 },
	{ id = "d_heal_150", title = "Field Medic", description = "Heal %d HP with the Field Medkit", stat = "healed", goal = 150, xp = 600, credits = 175 },
	{ id = "d_win_2", title = "Win Some", description = "Win %d matches", stat = "wins", goal = 2, xp = 750, credits = 200 },
	{ id = "d_play_3", title = "Report for Duty", description = "Finish %d matches", stat = "matches", goal = 3, xp = 400, credits = 125 },
	{ id = "d_capture_3", title = "Secure Objectives", description = "Capture %d objectives", stat = "captures", goal = 3, xp = 750, credits = 250 },
} :: { Template }

Contracts.Weekly = {
	{ id = "w_win_10", title = "Victory Streak", description = "Win %d matches", stat = "wins", goal = 10, xp = 3000, credits = 750 },
	{ id = "w_elim_100", title = "Operator Elite", description = "Get %d eliminations", stat = "kills", goal = 100, xp = 3000, credits = 750 },
	{ id = "w_assist_40", title = "Team Player", description = "Earn %d assists", stat = "assists", goal = 40, xp = 2500, credits = 600 },
	{ id = "w_damage_12000", title = "Heavy Hitter", description = "Deal %d damage", stat = "damage", goal = 12000, xp = 2500, credits = 600 },
	{ id = "w_heal_800", title = "Combat Medic", description = "Heal %d HP with the Field Medkit", stat = "healed", goal = 800, xp = 2500, credits = 600 },
	{ id = "w_play_15", title = "Full Rotation", description = "Finish %d matches", stat = "matches", goal = 15, xp = 2000, credits = 500 },
	{ id = "w_capture_15", title = "Objective Unit", description = "Capture %d objectives", stat = "captures", goal = 15, xp = 3000, credits = 800 },
	{ id = "w_objective_300", title = "Hold the Line", description = "Spend %d seconds on objectives", stat = "objectiveSeconds", goal = 300, xp = 2500, credits = 650 },
	{ id = "w_elim_60", title = "Steady Aim", description = "Get %d eliminations", stat = "kills", goal = 60, xp = 2000, credits = 500 },
	{ id = "w_win_6", title = "Closer", description = "Win %d matches", stat = "wins", goal = 6, xp = 2000, credits = 500 },
} :: { Template }

-- Small deterministic generator (no shared Random state; same inputs, same picks on every server).
local function lcg(seed: number): () -> number
	local state = seed % 2147483647
	if state <= 0 then
		state += 2147483646
	end
	return function(): number
		state = (state * 48271) % 2147483647
		return state / 2147483647
	end
end

local function pick(list: { Template }, count: number, seed: number): { Template }
	local pool = table.clone(list)
	local rand = lcg(seed)
	local out: { Template } = {}
	for _ = 1, math.min(count, #pool) do
		local i = math.floor(rand() * #pool) + 1
		table.insert(out, pool[i])
		table.remove(pool, i)
	end
	return out
end

function Contracts.dayIndex(serverTime: number): number
	return math.floor(serverTime / Contracts.DAY_SECONDS)
end

function Contracts.weekIndex(serverTime: number): number
	return math.floor((serverTime - Contracts.WEEK_EPOCH_OFFSET) / Contracts.WEEK_SECONDS)
end

-- The player's contracts for a day / week (pure: the client shows the same list the server tracks).
function Contracts.dailyFor(userId: number, day: number): { Template }
	return pick(Contracts.Daily, Contracts.DAILY_COUNT, userId * 31 + day * 7919 + 17)
end

function Contracts.weeklyFor(userId: number, week: number): { Template }
	return pick(Contracts.Weekly, Contracts.WEEKLY_COUNT, userId * 37 + week * 104729 + 29)
end

function Contracts.describe(template: Template): string
	return (string.gsub(template.description, "%%d", tostring(template.goal)))
end

return Contracts
