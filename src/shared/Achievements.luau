--!strict
-- BLACKLINE achievements (Part 2 step 2). 30 one-time goals, 3 of them hidden until earned.
-- Each reads one number (`stat`) from the profile and unlocks at `goal`; AchievementSystem pays the
-- XP and Credits once. Stats come from three places:
--   career.*  profile.stats (RewardSystem: kills, assists, captures, matches, wins, medkitHealed)
--   n.*       profile.achievements.n counters (AchievementSystem: melee kills, streaks, revives ...)
--   derived   level, daily streak, mastery (computed from the profile)

local Achievements = {}

export type Def = {
	id: string,
	title: string,
	description: string,
	stat: string,
	goal: number,
	xp: number,
	credits: number,
	hidden: boolean?,
}

Achievements.List = {
	-- Combat
	{ id = "first_blood", title = "First Blood", description = "Get your first elimination", stat = "career.kills", goal = 1, xp = 100, credits = 50 },
	{ id = "kills_100", title = "Centurion", description = "Get 100 eliminations", stat = "career.kills", goal = 100, xp = 500, credits = 250 },
	{ id = "kills_1000", title = "Thousand Cuts", description = "Get 1,000 eliminations", stat = "career.kills", goal = 1000, xp = 2000, credits = 1000 },
	{ id = "assists_50", title = "Wingman", description = "Get 50 assists", stat = "career.assists", goal = 50, xp = 400, credits = 200 },
	{ id = "double_kill", title = "Double Tap", description = "Get 2 eliminations within 4 seconds", stat = "n.multi2", goal = 1, xp = 200, credits = 100 },
	{ id = "triple_kill", title = "Triple Threat", description = "Get 3 eliminations within 4 seconds each", stat = "n.multi3", goal = 1, xp = 500, credits = 250 },
	{ id = "streak_5", title = "On a Roll", description = "Get 5 eliminations without dying", stat = "n.bestStreak", goal = 5, xp = 300, credits = 150 },
	{ id = "streak_10", title = "Untouchable", description = "Get 10 eliminations without dying", stat = "n.bestStreak", goal = 10, xp = 1000, credits = 500, hidden = true },
	{ id = "melee_25", title = "Up Close", description = "Get 25 melee eliminations", stat = "n.meleeKills", goal = 25, xp = 400, credits = 200 },
	{ id = "melee_100", title = "Blade Dancer", description = "Get 100 melee eliminations", stat = "n.meleeKills", goal = 100, xp = 1200, credits = 600 },
	{ id = "match_kills_15", title = "Rampage", description = "Get 15 eliminations in one match", stat = "n.bestMatchKills", goal = 15, xp = 600, credits = 300 },
	{ id = "match_damage_3000", title = "Heavy Hitter", description = "Deal 3,000 damage in one match", stat = "n.bestMatchDamage", goal = 3000, xp = 600, credits = 300 },
	{ id = "close_call", title = "Close Call", description = "Get an elimination with 15 health or less", stat = "n.closeCalls", goal = 1, xp = 400, credits = 200, hidden = true },
	-- Objective and team
	{ id = "capture_1", title = "Core Runner", description = "Score a Core capture", stat = "career.captures", goal = 1, xp = 200, credits = 100 },
	{ id = "capture_25", title = "Courier", description = "Score 25 Core captures", stat = "career.captures", goal = 25, xp = 800, credits = 400 },
	{ id = "revive_1", title = "Medic!", description = "Revive a downed teammate", stat = "n.revives", goal = 1, xp = 200, credits = 100 },
	{ id = "revive_25", title = "Guardian Angel", description = "Revive 25 teammates", stat = "n.revives", goal = 25, xp = 800, credits = 400 },
	{ id = "heal_5000", title = "Field Surgeon", description = "Heal 5,000 HP with the Field Medkit", stat = "career.medkitHealed", goal = 5000, xp = 600, credits = 300 },
	-- Matches
	{ id = "matches_10", title = "Regular", description = "Finish 10 matches", stat = "career.matches", goal = 10, xp = 300, credits = 150 },
	{ id = "matches_100", title = "Veteran", description = "Finish 100 matches", stat = "career.matches", goal = 100, xp = 1500, credits = 750 },
	{ id = "wins_1", title = "First Victory", description = "Win a match", stat = "career.wins", goal = 1, xp = 200, credits = 100 },
	{ id = "wins_50", title = "Champion", description = "Win 50 matches", stat = "career.wins", goal = 50, xp = 1500, credits = 750 },
	{ id = "flawless", title = "Flawless", description = "Win a match with 5+ eliminations and no deaths", stat = "n.flawless", goal = 1, xp = 1000, credits = 500, hidden = true },
	-- Progression
	{ id = "level_10", title = "Rising", description = "Reach level 10", stat = "level", goal = 10, xp = 0, credits = 300 },
	{ id = "level_50", title = "Elite Operator", description = "Reach level 50", stat = "level", goal = 50, xp = 0, credits = 2000 },
	{ id = "mastery_10", title = "Specialist", description = "Reach mastery 10 with any weapon", stat = "mastery.best", goal = 10, xp = 500, credits = 250 },
	{ id = "mastery_20", title = "Weapon Master", description = "Reach mastery 20 with any weapon", stat = "mastery.best", goal = 20, xp = 1500, credits = 750 },
	{ id = "mastery_5x5", title = "Arsenal", description = "Reach mastery 5 with 5 different weapons", stat = "mastery.at5", goal = 5, xp = 800, credits = 400 },
	{ id = "contracts_10", title = "Contractor", description = "Complete 10 contracts", stat = "n.contracts", goal = 10, xp = 500, credits = 250 },
	{ id = "daily_7", title = "Dedicated", description = "Reach a 7-day daily supplies streak", stat = "dailyStreak", goal = 7, xp = 300, credits = 150 },
} :: { Def }

-- Counter names AchievementSystem keeps in profile.achievements.n (DataService validates these).
Achievements.Counters = {
	"multi2", "multi3", "bestStreak", "meleeKills", "bestMatchKills", "bestMatchDamage",
	"closeCalls", "revives", "flawless", "contracts",
} :: { string }

local byId: { [string]: Def } = {}
for _, def in Achievements.List do
	byId[def.id] = def
end

function Achievements.get(id: string): Def?
	return byId[id]
end

return Achievements
