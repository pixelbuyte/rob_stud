--!strict
-- CREATOR MODE reward gate (docs/blackline/CREATOR_MODE.md section 3.2, owner decision D4).
-- Dependency-free on purpose: no require, no services, plain state. CreatorSystem writes it; the quiet
-- reward systems (RewardSystem, StatsSystem, ContractSystem, AchievementSystem, MasterySystem,
-- SeasonSystem, MatchSystem) only read it, so there is never a require cycle.
-- State is keyed by UserId, so it survives a leave and rejoin within the same server.
--
-- Session policy (D3), driven by CreatorSystem:
--   Studio / Private: the first creator toggle or action during a running match makes the whole match a
--     test (setMatchTest): rewards for EVERYONE are off until the next match starts (resetMatch).
--   Public: the creator's own rewards are off for the rest of this server session (blockUser), and the
--     creator's kills never count for anybody (markCreator sticky).
--
-- API
--   Gate.setSessionKind(kind) / Gate.sessionKind()   "Studio" | "Private" | "Public" (default "Public")
--   Gate.rewardsBlocked(player): boolean            the match is a test, or this user is blocked
--   Gate.matchIsTest(): boolean
--   Gate.isCreatorKill(attacker): boolean           a marked creator Player, or a Model made by creator
--                                                   mode (CreatorSpawned). Never errors (nil, strings,
--                                                   destroyed instances).
--   Gate.isBetrayedTeamKill(attacker, victimTeam)   a Betrayed bot hitting its own team (StatsSystem
--                                                   skips those); never errors.
--   Gate.markCreator(player, sticky)                sticky = for the whole server session (Public)
--   Gate.blockUser(userId) / Gate.userBlocked(userId)
--   Gate.setMatchTest(on)                           CreatorSystem only
--   Gate.resetMatch()                               clears the test flag and per-match creators; keeps
--                                                   the sticky sets
--   Gate.snapshot(): { matchTest, blocked, creators }   debug / smoke test
--
-- [Cinematic] Non-counting companion skills (CinematicConfig.NonCountingSkills: VolcanoDrop, HornToss).
-- A death they cause gives no kill, death, assist, KillCounted, reward or achievement; StatsSystem,
-- RewardSystem and AchievementSystem read this exactly like isCreatorKill.
--   Gate.setNonCountingSkills(set)                  { [skillId] = true } (StatsSystem / PortWildlifeSystem
--                                                   init, from CinematicConfig); a copy is kept
--   Gate.isNonCountingSkill(sourceId): boolean
--   Gate.markNonCounting(victim, skill, seconds, now?)   PortWildlifeSystem, when a listed skill hits:
--                                                   tags the victim's BODY for `seconds` (clamped to
--                                                   NON_COUNTING_MAX_SECONDS, only ever extended). The tag
--                                                   lives on the body (weak keys), so a respawn, which is
--                                                   a new body, never carries it. Unlisted skills are ignored.
--   Gate.clearNonCounting(victim)                   a skill was cancelled, or a real kill took the body
--   Gate.nonCountingTag(victim, now?): string?      the live tag's skill id, else nil
--   Gate.isNonCountingKill(victim, attacker, sourceId, now?): boolean
--                                                   the source is a listed skill, or the victim carries a
--                                                   live tag and nobody gets the credit (attacker nil: the
--                                                   lava, the fall, the hazard drop). A real attacker with
--                                                   a normal weapon still counts inside the tag window.
-- Players may be real Player instances or plain tables with a numeric UserId (Lune smoke tests);
-- models may be real Models or tables with a GetAttribute method.

export type SessionKind = "Studio" | "Private" | "Public"

local Gate = {}

local session: SessionKind = "Public"
local matchTest = false
local blockedUsers: { [number]: boolean } = {}
local matchCreators: { [number]: boolean } = {}
local sessionCreators: { [number]: boolean } = {}

-- [Cinematic] Non-counting skills and the tags they leave on victim bodies (weak keys: bodies go away).
type NonCountingTag = { skill: string, untilAt: number }
local NON_COUNTING_MAX_SECONDS = 30 -- sanity clamp: no tag outlives a short cinematic beat
local nonCountingSkills: { [string]: boolean } = {}
local nonCountingTags: { [any]: NonCountingTag } = setmetatable({}, { __mode = "k" }) :: any

local function validUserId(value: any): number?
	if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return nil
end

-- The UserId of a Player (or a stand-in table with a UserId), else nil. Never errors.
local function userIdOf(value: any): number?
	local kind = typeof(value)
	if kind == "Instance" then
		local ok, result = pcall(function(): number?
			if value:IsA("Player") then
				return validUserId(value.UserId)
			end
			return nil
		end)
		return if ok then result else nil
	elseif kind == "table" then
		local ok, result = pcall(function(): any
			return value.UserId
		end)
		return if ok then validUserId(result) else nil
	end
	return nil
end

-- True when `value` is a Model (or a stand-in with GetAttribute) whose attribute `name` is true.
local function modelFlag(value: any, name: string): boolean
	local kind = typeof(value)
	if kind == "Instance" then
		local ok, result = pcall(function(): boolean
			return value:IsA("Model") and value:GetAttribute(name) == true
		end)
		return ok and result == true
	elseif kind == "table" then
		local ok, result = pcall(function(): boolean
			local getter = value.GetAttribute
			return type(getter) == "function" and getter(value, name) == true
		end)
		return ok and result == true
	end
	return false
end

local function count(set: { [number]: boolean }): number
	local n = 0
	for _ in set do
		n += 1
	end
	return n
end

function Gate.setSessionKind(kind: SessionKind)
	if kind == "Studio" or kind == "Private" or kind == "Public" then
		session = kind
	end
end

function Gate.sessionKind(): SessionKind
	return session
end

function Gate.rewardsBlocked(player: Player): boolean
	if matchTest then
		return true
	end
	local userId = userIdOf(player)
	return userId ~= nil and blockedUsers[userId] == true
end

function Gate.matchIsTest(): boolean
	return matchTest
end

function Gate.isCreatorKill(attacker: any): boolean
	if attacker == nil then
		return false
	end
	local userId = userIdOf(attacker)
	if userId ~= nil then
		return matchCreators[userId] == true or sessionCreators[userId] == true
	end
	return modelFlag(attacker, "CreatorSpawned")
end

-- A Betrayed bot (Betrayal toggle) hitting its own team: `attacker` is a Betrayed model whose
-- CrosswireTeam equals `victimTeam` ("Teal" / "Amber"). Its kills on enemies still count normally.
function Gate.isBetrayedTeamKill(attacker: any, victimTeam: any): boolean
	if type(victimTeam) ~= "string" or victimTeam == "" or not modelFlag(attacker, "Betrayed") then
		return false
	end
	local ok, team = pcall(function(): any
		return attacker:GetAttribute("CrosswireTeam")
	end)
	return ok and team == victimTeam
end

function Gate.markCreator(player: Player, sticky: boolean)
	local userId = userIdOf(player)
	if userId == nil then
		return
	end
	matchCreators[userId] = true
	if sticky == true then
		sessionCreators[userId] = true
	end
end

function Gate.blockUser(userId: number)
	local id = validUserId(userId)
	if id ~= nil then
		blockedUsers[id] = true
	end
end

function Gate.userBlocked(userId: number): boolean
	local id = validUserId(userId)
	return id ~= nil and blockedUsers[id] == true
end

function Gate.setMatchTest(on: boolean)
	matchTest = on == true
end

function Gate.resetMatch()
	matchTest = false
	table.clear(matchCreators)
end

----------------------------------------------------------------------------------------------------
-- [Cinematic] Non-counting companion skills

local function finiteTime(value: any): number?
	if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return nil
end

-- A body we may key a tag on: an Instance or a stand-in table (never a string or number, which a
-- weak table would keep forever).
local function bodyKey(value: any): boolean
	local kind = typeof(value)
	return kind == "Instance" or kind == "table"
end

function Gate.setNonCountingSkills(set: { [string]: boolean })
	local copy: { [string]: boolean } = {}
	if type(set) == "table" then
		for id, on in set do
			if type(id) == "string" and on == true then
				copy[id] = true
			end
		end
	end
	nonCountingSkills = copy
end

function Gate.isNonCountingSkill(sourceId: any): boolean
	return type(sourceId) == "string" and nonCountingSkills[sourceId] == true
end

function Gate.markNonCounting(victim: any, skill: string, seconds: number, now: number?)
	if not bodyKey(victim) or not Gate.isNonCountingSkill(skill) then
		return
	end
	local length = finiteTime(seconds)
	local at = finiteTime(now) or os.clock()
	if length == nil or length <= 0 then
		return
	end
	local untilAt = at + math.min(length, NON_COUNTING_MAX_SECONDS)
	local existing = nonCountingTags[victim]
	if existing and existing.untilAt > at and existing.untilAt >= untilAt then
		return -- only ever extended
	end
	nonCountingTags[victim] = { skill = skill, untilAt = untilAt }
end

function Gate.clearNonCounting(victim: any)
	if bodyKey(victim) then
		nonCountingTags[victim] = nil
	end
end

function Gate.nonCountingTag(victim: any, now: number?): string?
	if not bodyKey(victim) then
		return nil
	end
	local tag = nonCountingTags[victim]
	if tag == nil then
		return nil
	end
	local at = finiteTime(now) or os.clock()
	if at >= tag.untilAt then
		nonCountingTags[victim] = nil -- expired
		return nil
	end
	return tag.skill
end

function Gate.isNonCountingKill(victim: any, attacker: any, sourceId: any, now: number?): boolean
	if Gate.isNonCountingSkill(sourceId) then
		return true
	end
	return attacker == nil and Gate.nonCountingTag(victim, now) ~= nil
end

function Gate.snapshot(): { matchTest: boolean, blocked: number, creators: number }
	local creators: { [number]: boolean } = table.clone(sessionCreators)
	for userId in matchCreators do
		creators[userId] = true
	end
	return { matchTest = matchTest, blocked = count(blockedUsers), creators = count(creators) }
end

return Gate
