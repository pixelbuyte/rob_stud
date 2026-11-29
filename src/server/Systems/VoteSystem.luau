--!strict
-- Session map vote (docs/blackline/FLOW_SPEC.md, step 4; BLACKLINE brief "06 MAP VOTING SYSTEM").
-- SessionSystem calls VoteSystem.run(seconds, voters), which offers every arena in
-- Config.Vote.Pool that the server can load (ArenaSystem.list(); if none of the pool exists, every
-- loaded arena), counts votes until the deadline and returns the winning arena id. With a single
-- eligible arena it returns at once without opening a vote (SessionSystem skips straight to the
-- briefing). The server owns everything: the offered set, who may vote (only the session's
-- players), each voter's single live vote, the counts and the winner. Clients only see the result
-- through replicated attributes and ask to vote through Net "VoteCast".
--
-- Replicated state (attributes on ReplicatedStorage.CrosswireState):
--   VoteOpen      boolean   true while votes are accepted
--   VoteRound     number    increments every vote, so clients know to rebuild their cards
--   VoteEndsAt    number    server time (workspace:GetServerTimeNow) when voting closes
--   VoteOptions   string    JSON array of { id, name, mode = "Core" | "TDM", desc, image }
--   VoteCounts    string    JSON array of vote counts, same order as VoteOptions
--   VoteWinner    string    winning arena id once voting closes ("" otherwise), for the reveal
--   VoteEligible  number    how many players may vote this round (the session's players)
-- Each player's own live vote is the Player attribute "CrosswireVote" (arena id or nil), so the
-- client highlights what the server actually counted, not what it hoped to send.
--
-- API
--   VoteSystem.eligible(): { Arena }             the arenas a vote would offer, in pool order
--   VoteSystem.run(seconds, voters?): string?    yields until the vote closes; nil only with no arenas
--   VoteSystem.removeVoter(player)               a player left the session: drop their vote
--   VoteSystem.tally(): { { id, name, votes } }  live counts (empty when no vote is open)
--   VoteSystem.isOpen(): boolean
--   VoteSystem.devClose()                        Studio: close the open vote now

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local ArenaSystem = require(script.Parent.ArenaSystem)

local VoteSystem = {}

type Option = { id: string, name: string, mode: string, desc: string, image: string }
export type TallyEntry = { id: string, name: string, votes: number }

-- Every Vote* attribute (VoteEligible included) is in State.Key now; the widened setter stays so
-- this file does not depend on that list.
local setState: (string, any) -> () = State.set :: any

-- Optional Config.Vote keys fall back to these defaults.
local VoteConfig: any = Config.Vote
local CAST_COOLDOWN: number = if typeof(VoteConfig.CastCooldown) == "number" then VoteConfig.CastCooldown else 0.25
local REVEAL_SECONDS: number = if typeof(VoteConfig.RevealSeconds) == "number" then VoteConfig.RevealSeconds else 3.5
local MAX_ID_LENGTH = 64 -- arena ids are short Model names; anything longer is junk
local MAX_VOTE_SECONDS = 600 -- sanity bound on the run() argument
local VOTE_ATTR = "CrosswireVote"

-- Last-resort card blurbs for arenas with neither a Description attribute nor a Config.Maps entry.
local DEFAULT_DESC: { [string]: string } = {
	Floodline = "Flooded canal plaza. Carry the Core home across the bridge.",
	Blacksite = "Abandoned industrial headquarters. Warehouses, offices and machinery.",
	Frostline = "Isolated mountain research facility. Snow, labs and warm interiors.",
	District09 = "Dense urban neighborhood. Apartments, shops, alleys and stairs.",
	CanalWard = "Canal-side ward. Bridges, quays and tight crossings.",
}

local rng = Random.new()
local open = false
local closeNow = false
local round = 0
local options: { Option } = {}
local optionIndex: { [string]: number } = {}
local votes: { [Player]: string } = {}
local lastCast: { [Player]: number } = {}
local allowed: { [Player]: boolean }? = nil -- nil = anyone in the server (dev fallback)

local function counts(): { number }
	local list = table.create(#options, 0)
	for _, id in votes do
		local index = optionIndex[id]
		if index then
			list[index] += 1
		end
	end
	return list
end

local function publishCounts()
	setState("VoteCounts", HttpService:JSONEncode(counts()))
end

local function stringAttr(model: Model, name: string): string?
	local value = model:GetAttribute(name)
	if typeof(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

-- Config.Vote.Pool filtered to the arenas this server loaded, in pool order. When none of the
-- pool exists (a place without the stored arenas), every loaded arena is eligible instead.
function VoteSystem.eligible(): { ArenaSystem.Arena }
	local all = ArenaSystem.list()
	local byId: { [string]: ArenaSystem.Arena } = {}
	for _, arena in all do
		byId[string.lower(arena.id)] = arena
	end
	local list: { ArenaSystem.Arena } = {}
	local seen: { [string]: boolean } = {}
	for _, id in Config.Vote.Pool do
		local key = string.lower(id)
		local arena = byId[key]
		if arena and not seen[key] then
			seen[key] = true
			table.insert(list, arena)
		end
	end
	if #list == 0 then
		return all
	end
	return list
end

local function buildOptions(arenas: { ArenaSystem.Arena }): { Option }
	local picked: { Option } = {}
	for _, arena in arenas do
		-- Config.Maps holds the uploaded thumbnails and card blurbs; a Model attribute overrides it
		-- so a map can be re-captioned in Studio without a code change.
		local info = Config.Maps[arena.id]
		local configDesc = if info and info.Description ~= "" then info.Description else nil
		local configImage = if info and info.Thumbnail ~= "" then info.Thumbnail else nil
		table.insert(picked, {
			id = arena.id,
			name = arena.displayName,
			mode = arena.mode,
			desc = stringAttr(arena.model, "Description") or configDesc or DEFAULT_DESC[arena.id] or "",
			image = stringAttr(arena.model, "PreviewImage") or configImage or "",
		})
	end
	return picked
end

-- Highest count wins; ties (including nobody voting at all) are broken at random.
local function resolve(): string
	local tally = counts()
	local best = -1
	local tied: { string } = {}
	for index, option in options do
		local c = tally[index] or 0
		if c > best then
			best = c
			tied = { option.id }
		elseif c == best then
			table.insert(tied, option.id)
		end
	end
	return tied[rng:NextInteger(1, #tied)]
end

local function clearPlayerVotes()
	for _, player in Players:GetPlayers() do
		player:SetAttribute(VOTE_ATTR, nil)
	end
end

local function clear()
	open = false
	options = {}
	optionIndex = {}
	allowed = nil
	table.clear(votes)
	table.clear(lastCast)
	clearPlayerVotes()
	setState("VoteOpen", false)
	setState("VoteOptions", "")
	setState("VoteCounts", "")
	setState("VoteWinner", "")
	setState("VoteEndsAt", 0)
	setState("VoteEligible", 0)
end

local function onCast(player: Player, arenaId: unknown)
	if not open or player.Parent == nil then
		return
	end
	if typeof(arenaId) ~= "string" then
		return
	end
	local id = arenaId :: string
	if #id == 0 or #id > MAX_ID_LENGTH then
		return
	end
	-- Rate limit before the lookup so a flood of requests costs one comparison each.
	local now = os.clock()
	local last = lastCast[player]
	if last and now - last < CAST_COOLDOWN then
		return
	end
	lastCast[player] = now
	local voters = allowed
	if voters and not voters[player] then
		return -- only the session's players vote
	end
	if optionIndex[id] == nil or votes[player] == id then
		return
	end
	-- One live vote per player; a new pick replaces the old one.
	votes[player] = id
	player:SetAttribute(VOTE_ATTR, id)
	publishCounts()
end

function VoteSystem.removeVoter(player: Player)
	local voters = allowed
	if voters then
		voters[player] = nil
	end
	local had = votes[player] ~= nil
	votes[player] = nil
	lastCast[player] = nil
	if player.Parent then
		player:SetAttribute(VOTE_ATTR, nil)
	end
	if open then
		local eligibleCount = 0
		if voters then
			for _ in voters do
				eligibleCount += 1
			end
			setState("VoteEligible", eligibleCount)
			if eligibleCount == 0 then
				closeNow = true -- every voter left the session: nobody is waiting on this vote
			end
		end
		if had then
			publishCounts()
		end
	end
end

function VoteSystem.init()
	clear()
	Net.event("VoteCast").OnServerEvent:Connect(onCast)
	Players.PlayerRemoving:Connect(function(player)
		VoteSystem.removeVoter(player)
	end)
end

function VoteSystem.start() end

function VoteSystem.isOpen(): boolean
	return open
end

function VoteSystem.tally(): { TallyEntry }
	local list: { TallyEntry } = {}
	if not open then
		return list
	end
	local tally = counts()
	for index, option in options do
		table.insert(list, { id = option.id, name = option.name, votes = tally[index] or 0 })
	end
	return list
end

function VoteSystem.devClose()
	if open then
		closeNow = true
	end
end

-- Runs one vote and yields until it closes. Returns the winning arena id, or nil when there are
-- no arenas at all. With a single candidate there is nothing to choose, so it returns at once.
-- `voters`: the session's players (nil lets anyone in the server vote, for dev tests).
function VoteSystem.run(seconds: number, voters: { Player }?): string?
	if open then
		warn("[Crosswire] VoteSystem.run called while a vote is already open")
		return nil
	end
	local picks = buildOptions(VoteSystem.eligible())
	if #picks == 0 then
		return nil
	end
	if #picks == 1 then
		return picks[1].id
	end
	if typeof(seconds) ~= "number" or seconds ~= seconds or seconds <= 0 or seconds > MAX_VOTE_SECONDS then
		seconds = Config.Vote.Seconds
	end

	round += 1
	local myRound = round
	options = picks
	optionIndex = {}
	for index, option in picks do
		optionIndex[option.id] = index
	end
	table.clear(votes)
	table.clear(lastCast)
	clearPlayerVotes()
	local eligibleCount = #Players:GetPlayers()
	if voters then
		local set: { [Player]: boolean } = {}
		eligibleCount = 0
		for _, player in voters do
			if player.Parent == Players and not set[player] then
				set[player] = true
				eligibleCount += 1
			end
		end
		allowed = set
	else
		allowed = nil
	end
	closeNow = false

	local endsAt = State.now() + seconds
	setState("VoteOptions", HttpService:JSONEncode(picks))
	setState("VoteWinner", "")
	setState("VoteEndsAt", endsAt)
	setState("VoteEligible", eligibleCount)
	publishCounts()
	setState("VoteRound", myRound)
	open = true
	setState("VoteOpen", true)

	while State.now() < endsAt and not closeNow do
		task.wait(math.clamp(endsAt - State.now(), 0.03, 0.25))
	end
	closeNow = false

	-- Stop counting first, then publish the final counts and the winner before VoteOpen flips,
	-- so clients go straight from the countdown to the reveal.
	open = false
	local winner = resolve()
	publishCounts()
	setState("VoteWinner", winner)
	setState("VoteOpen", false)
	print(string.format("[Crosswire] map vote round %d -> %s", myRound, winner))

	-- Keep the options and winner up long enough for the reveal, then clear. A newer vote
	-- (round changed) owns the attributes by then, so it is left alone.
	task.delay(REVEAL_SECONDS, function()
		if round == myRound and not open then
			clear()
		end
	end)
	return winner
end

return VoteSystem
