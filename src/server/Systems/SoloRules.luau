--!strict
-- Pure server rules. Call only from confirmed server events, never from client score reports.
local Solo = {}
export type Entry = { userId: number, score: number, deaths: number }
export type Match = {
	players: { [number]: Entry },
	goal: number,
	closed: boolean,
	winner: number?,
	duel: boolean,
	active: number,
}
function Solo.new(roster: { number }, goal: number, duel: boolean): Match
	assert(#roster >= 2 and (not duel or #roster == 2), "invalid roster size")
	assert(goal > 0 and goal % 1 == 0, "invalid score goal")
	local players: { [number]: Entry } = {}
	for _, id in roster do
		assert(id % 1 == 0 and not players[id], "invalid or duplicate id")
		players[id] = { userId = id, score = 0, deaths = 0 }
	end
	return { players = players, goal = goal, closed = false, winner = nil, duel = duel, active = #roster }
end
function Solo.record(match: Match, victim: number, scorer: number?): boolean
	local eliminated = match.players[victim]
	if match.closed or not eliminated then
		return false
	end
	eliminated.deaths += 1
	local entry = if scorer ~= nil then match.players[scorer] else nil
	if not entry or entry == eliminated then
		return false
	end
	entry.score += 1
	if entry.score >= match.goal then
		match.winner = entry.userId
		match.closed = true
	end
	return true
end
function Solo.leave(match: Match, id: number)
	if match.closed or not match.players[id] then
		return
	end
	match.players[id] = nil
	match.active -= 1
	if match.active == 1 then
		match.closed = true
		for remaining in match.players do
			match.winner = remaining
		end
	end
end
function Solo.standings(match: Match): { Entry }
	local board: { Entry } = {}
	for _, entry in match.players do
		table.insert(board, table.clone(entry))
	end
	table.sort(board, function(a: Entry, b: Entry)
		if a.score ~= b.score then
			return a.score > b.score
		end
		if a.deaths ~= b.deaths then
			return a.deaths < b.deaths
		end
		return a.userId < b.userId
	end)
	return board
end
function Solo.finish(match: Match): number?
	if not match.closed then
		local board = Solo.standings(match)
		match.closed = true
		-- Sorting by deaths and ID makes display stable without awarding a tied match.
		if board[1].score > board[2].score then
			match.winner = board[1].userId
		end
	end
	return match.winner
end
-- Resolve one bracket round from completed duels. Draws require a replay.
function Solo.advance(round: { Match }): { number }?
	local seen: { [number]: boolean } = {}
	local nextSeeds: { number } = {}
	if #round == 0 then
		return nil
	end
	for _, match in round do
		if not match.duel or not match.closed or not match.winner or not match.players[match.winner] then
			return nil
		end
		for id in match.players do
			if seen[id] then
				return nil
			end
			seen[id] = true
		end
		table.insert(nextSeeds, match.winner)
	end
	return nextSeeds
end
return Solo
