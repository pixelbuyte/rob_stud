--!strict
-- Teams, spawning and respawns. CharacterAutoLoads is turned off so the server decides when
-- characters load (join, death + respawn delay, match start, return to HQ).
--
-- Player flow (docs/blackline/FLOW_SPEC.md): only session players who are deployed
-- (FlowState "InMatch") have a team; they spawn on the arena's team SpawnLocations and respawn
-- there during the match as before. Everyone else (Opening, HQ, Queued, Voting, Briefing,
-- Results) has no team and spawns on an HQSpawn pad (Map/HQBuilder) with an invisible
-- ForceField ("HQShield"); WeaponSystem keeps them unarmed and refuses their damage.
--
-- API
--   TeamSystem.inMatch(player): boolean            FlowState == "InMatch"
--   TeamSystem.assignSession(players)               fresh, even teams for a session's players
--   TeamSystem.assign(player)                       puts one player on the smaller team
--   TeamSystem.clearTeam(player)                    no team (Neutral)
--   TeamSystem.balance()                            evens out players who already have a team
--   TeamSystem.counts(): (teal, amber)              players per team
--   TeamSystem.respawn(player)                      LoadCharacter (spawn point follows FlowState)
--   TeamSystem.respawnAll(players?)                 every listed player (default: everyone)
--   TeamSystem.sendToHQ(player)                     clearTeam + respawn at HQ
--   TeamSystem.ensureTeams(players)                 anyone listed without a team joins the smaller one
--   Signals CharacterSpawned(player, character, humanoid), CharacterDied(player, character)
--
-- Team picker (EQUIPMENT_SPEC.md section 7). Internal ids stay Teal / Amber; players see BLUE / RED
-- and request a team with TeamPick("Red" | "Blue") (Config.Teams[*].PickName). SessionSystem opens
-- the picker for the briefing (and for each player joining a running match); a pick is a
-- reservation until applyPicks() puts the player on the Team at deployment.
--   TeamSystem.capacity(): number                   Config.Match.MaxPlayers // 2 per team
--   TeamSystem.openPicker(players)                  fresh picker for these players
--   TeamSystem.addPicker(player) / removePicker(player)
--   TeamSystem.isPicking(player): boolean           in the picker and not yet applied
--   TeamSystem.pickOf(player): TeamName?            the confirmed pick
--   TeamSystem.autoPick(player): TeamName?          puts an unpicked picker on the smaller team
--   TeamSystem.closePicker()                        every unpicked picker joins the smaller team
--   TeamSystem.applyPicks(players)                  sets Player.Team from the picks, leaves the picker
--   TeamSystem.resetPicker()                        clears everything (session end)
--   TeamSystem.publishPicker()                      republishes the counts (cheap; skips unchanged)
--   TeamSystem.devPick(player, team): string        Studio: force a pick (ignores balance) or switch
--   Signal Picked(player, team)                     after every confirmed pick (player or auto)
-- Validation for TeamPick: rate limit (Config.SessionFlow.PickCooldown), a "Red" / "Blue" string,
-- the player is in the picker with FlowState "Briefing" and has not picked yet, the team is under
-- capacity, and joining keeps the team sizes within one of each other. Requests are handled one at
-- a time, so two taps on the last spot confirm one player; the other gets
-- FlowNotice("TeamPickError", text) and the live counts.
-- Published: player attribute PickedTeam ("Teal" | "Amber" while reserved), State TeamPickOpen,
-- TeamCountTeal, TeamCountAmber (humans picked or deployed per team), TeamCapacity.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Teams = game:GetService("Teams")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Types = require(Shared.Types)
local Registry = require(Shared.Weapons.Registry)
local WorldWeapon = require(script.Parent.Parent.Weapons.WorldWeapon)
local HQBuilder = require(script.Parent.Parent.Map.HQBuilder)

local TeamSystem = {}
TeamSystem.CharacterSpawned = Signal.new() -- (player: Player, character: Model, humanoid: Humanoid)
TeamSystem.CharacterDied = Signal.new() -- (player: Player, character: Model)
TeamSystem.Picked = Signal.new() -- (player: Player, team: TeamName)

local HQ_SHIELD = "HQShield"

-- Optional Config.Flow.HQRespawnSeconds (main owns Config); HQ deaths (character reset) come
-- back quickly, match deaths keep Config.Match.RespawnSeconds.
local FlowConfig: any = Config.Flow
local HQ_RESPAWN_SECONDS: number = if typeof(FlowConfig.HQRespawnSeconds) == "number" then FlowConfig.HQRespawnSeconds else 2

-- Dead character -> server time its respawn waits for (ReviveTokenSystem: a Robux revive checkout).
local respawnHolds: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

--- Holds a dead character's automatic respawn until `untilAt` (server time); nil releases it (the
--- respawn then follows at once if its normal delay has passed). Only ever delays, never speeds up.
function TeamSystem.holdRespawn(character: Model, untilAt: number?)
	respawnHolds[character] = untilAt
end

local teamObjects: { [string]: Team } = {}

local PICK_ATTR = "PickedTeam"
local PICK_COOLDOWN: number = Config.SessionFlow.PickCooldown
local pickers: { [Player]: boolean } = {}
local picks: { [Player]: Types.TeamName } = {}
local lastPick: { [Player]: number } = {}

local function ensureTeams()
	for _, name in Config.TeamOrder do
		local info = Config.Teams[name]
		local existing = Teams:FindFirstChild(name)
		local team: Team
		if existing and existing:IsA("Team") then
			team = existing
		else
			team = Instance.new("Team")
			team.Name = name
			team.Parent = Teams
		end
		team.TeamColor = BrickColor.new(info.BrickColor)
		team.AutoAssignable = false
		teamObjects[name] = team
	end
end

local function members(team: Team): { Player }
	local list: { Player } = {}
	for _, player in Players:GetPlayers() do
		if player.Team == team then
			table.insert(list, player)
		end
	end
	return list
end

function TeamSystem.inMatch(player: Player): boolean
	return player:GetAttribute("FlowState") == "InMatch"
end

function TeamSystem.assign(player: Player)
	local teal, amber = teamObjects.Teal, teamObjects.Amber
	player.Neutral = false
	player.Team = if #members(teal) <= #members(amber) then teal else amber
end

function TeamSystem.clearTeam(player: Player)
	player.Team = nil
	player.Neutral = true
end

-- Fresh teams for a session: alternate in queue order, so teams differ by at most one.
function TeamSystem.assignSession(players: { Player })
	for _, player in players do
		TeamSystem.clearTeam(player)
	end
	local index = 0
	for _, player in players do
		if player.Parent == Players then
			index += 1
			player.Neutral = false
			player.Team = if index % 2 == 1 then teamObjects.Teal else teamObjects.Amber
		end
	end
end

-- Even out teams (difference of at most one player) among players who already have one.
function TeamSystem.balance()
	local teal, amber = teamObjects.Teal, teamObjects.Amber
	local tealPlayers, amberPlayers = members(teal), members(amber)
	while #tealPlayers - #amberPlayers > 1 do
		local moved = table.remove(tealPlayers) :: Player
		moved.Team = amber
		table.insert(amberPlayers, moved)
	end
	while #amberPlayers - #tealPlayers > 1 do
		local moved = table.remove(amberPlayers) :: Player
		moved.Team = teal
		table.insert(tealPlayers, moved)
	end
end

function TeamSystem.counts(): (number, number)
	return #members(teamObjects.Teal), #members(teamObjects.Amber)
end

-- Third-person weapon for bots (players get theirs from WeaponSystem when they spawn).
-- Kept under the old name so BotSystem's call site stays the same.
function TeamSystem.attachBlaster(character: Model, _humanoid: Humanoid, _color: Color3)
	WorldWeapon.attach(character, Registry.require(Registry.BotWeapon))
end

-- Called synchronously from CharacterAdded, before anything yields, so the character never
-- shows up on the arena first.
local function placeInHQ(player: Player, character: Model)
	if TeamSystem.inMatch(player) and TeamUtil.teamOf(player) ~= nil then
		return
	end
	local ok, err = pcall(function()
		local target = HQBuilder.spawnCFrame()
		character:PivotTo(target)
		-- If the spawn logic moved the body after CharacterAdded, put it back on the pad once.
		task.defer(function()
			if character.Parent and player.Character == character and not TeamSystem.inMatch(player) then
				if (character:GetPivot().Position - target.Position).Magnitude > 20 then
					character:PivotTo(target)
				end
			end
		end)
	end)
	if not ok then
		warn("[Crosswire] could not place a character in HQ:", err)
	end
	local shield = Instance.new("ForceField")
	shield.Name = HQ_SHIELD
	shield.Visible = false
	shield.Parent = character
end

local function setupCharacter(player: Player, character: Model)
	local found = character:WaitForChild("Humanoid", 10)
	if not (found and found:IsA("Humanoid")) then
		-- Never leave a player without a working character (CharacterAutoLoads is off).
		if player.Parent == Players and player.Character == character then
			player:LoadCharacter()
		end
		return
	end
	local humanoid: Humanoid = found
	humanoid.MaxHealth = Config.Blaster.MaxHealth
	humanoid.Health = Config.Blaster.MaxHealth
	humanoid.WalkSpeed = Config.Match.WalkSpeed
	humanoid.UseJumpPower = true
	humanoid.JumpPower = Config.Match.JumpPower

	if Config.Match.DisableHealthRegen then
		task.spawn(function()
			local regen = character:WaitForChild("Health", 3)
			if regen and regen:IsA("Script") then
				regen:Destroy()
			end
		end)
	end

	local ended = false
	local function onEnded()
		if ended then
			return
		end
		ended = true
		TeamSystem.CharacterDied:Fire(player, character)
		local respawnIn = if TeamSystem.inMatch(player) then Config.Match.RespawnSeconds else HQ_RESPAWN_SECONDS
		task.delay(respawnIn, function()
			-- A Robux revive checkout holds the respawn (TeamSystem.holdRespawn) until it closes.
			while player.Parent == Players and player.Character == character and (respawnHolds[character] or 0) > workspace:GetServerTimeNow() do
				task.wait(0.2)
			end
			respawnHolds[character] = nil
			if player.Parent == Players and player.Character == character then
				player:LoadCharacter()
			end
		end)
	end
	humanoid.Died:Connect(onEnded)
	-- A Humanoid deleted from the client side counts as an elimination too.
	character.ChildRemoved:Connect(function(child)
		if child == humanoid then
			onEnded()
		end
	end)

	TeamSystem.CharacterSpawned:Fire(player, character, humanoid)
end

local processed: { [Player]: boolean } = {}

local function onPlayerAdded(player: Player)
	if processed[player] then
		return
	end
	processed[player] = true
	-- Nobody has a team until a session deploys them.
	if not TeamSystem.inMatch(player) then
		TeamSystem.clearTeam(player)
	end
	player.CharacterAdded:Connect(function(character)
		placeInHQ(player, character)
		setupCharacter(player, character)
	end)
	task.spawn(function()
		if player.Parent == Players then
			player:LoadCharacter()
		end
	end)
end

function TeamSystem.respawn(player: Player)
	task.spawn(function()
		if player.Parent == Players then
			player:LoadCharacter()
		end
	end)
end

function TeamSystem.respawnAll(players: { Player }?)
	for _, player in players or Players:GetPlayers() do
		TeamSystem.respawn(player)
	end
end

function TeamSystem.sendToHQ(player: Player)
	TeamSystem.clearTeam(player)
	TeamSystem.respawn(player)
end

----------------------------------------------------------------------------------------------------
-- Team picker

local capacityOverride: number? = nil -- Studio tests only (DevCommands /cwcap)

function TeamSystem.capacity(): number
	return capacityOverride or math.max(1, Config.Match.MaxPlayers // 2)
end

-- Studio: a smaller team size, so two clients can fill a team (nil restores the Config value).
function TeamSystem.devSetCapacity(size: number?)
	capacityOverride = if size then math.clamp(math.floor(size), 1, 16) else nil
	TeamSystem.publishPicker()
end

local function displayName(team: Types.TeamName): string
	return Config.Teams[team].DisplayName
end

-- Humans on a team: reserved picks plus deployed players already on it.
local function teamCount(team: Types.TeamName): number
	local n = 0
	for player, picked in picks do
		if picked == team and player.Parent == Players then
			n += 1
		end
	end
	for _, player in Players:GetPlayers() do
		if picks[player] == nil and TeamSystem.inMatch(player) and TeamUtil.teamOf(player) == team then
			n += 1
		end
	end
	return n
end

local function smallerTeam(): Types.TeamName
	local teal, amber = teamCount("Teal"), teamCount("Amber")
	if teal ~= amber then
		return if teal < amber then "Teal" else "Amber"
	end
	return if math.random() < 0.5 then "Teal" else "Amber"
end

local function setState(key: State.Key, value: any)
	if State.get(key) ~= value then
		State.set(key, value)
	end
end

function TeamSystem.publishPicker()
	setState("TeamCapacity", TeamSystem.capacity())
	setState("TeamCountTeal", teamCount("Teal"))
	setState("TeamCountAmber", teamCount("Amber"))
	setState("TeamPickOpen", next(pickers) ~= nil)
end

local function reserve(player: Player, team: Types.TeamName)
	picks[player] = team
	player:SetAttribute(PICK_ATTR, team)
	TeamSystem.publishPicker()
	TeamSystem.Picked:Fire(player, team)
end

-- (ok, reason) for one more player on the team.
local function canJoin(team: Types.TeamName, ignoreBalance: boolean?): (boolean, string?)
	local mine = teamCount(team)
	local other = teamCount(TeamUtil.other(team))
	if mine >= TeamSystem.capacity() then
		return false, displayName(team) .. " IS FULL"
	end
	if not ignoreBalance and mine > other then
		return false, "TEAMS STAY EVEN - JOIN " .. displayName(TeamUtil.other(team))
	end
	return true, nil
end

local function teamFromPick(choice: string): Types.TeamName?
	local lowered = string.lower(choice)
	for _, name in Config.TeamOrder do
		local info = Config.Teams[name]
		if info and string.lower(info.PickName) == lowered then
			return if name == "Amber" then "Amber" elseif name == "Teal" then "Teal" else nil
		end
	end
	return nil
end

local function pickNotice(player: Player, text: string)
	if player.Parent == Players then
		Net.event("FlowNotice"):FireClient(player, "TeamPickError", text)
	end
end

local function onTeamPick(player: Player, choice: any)
	local now = os.clock()
	local last = lastPick[player]
	if last and now - last < PICK_COOLDOWN then
		return
	end
	lastPick[player] = now
	if typeof(choice) ~= "string" or #choice > 16 then
		return
	end
	local team = teamFromPick(choice)
	if team == nil then
		return
	end
	if not pickers[player] or player:GetAttribute("FlowState") ~= "Briefing" then
		pickNotice(player, "TEAM SELECTION IS CLOSED")
		return
	end
	if picks[player] ~= nil then
		return -- already confirmed
	end
	local ok, reason = canJoin(team)
	if not ok then
		pickNotice(player, reason or "THAT TEAM IS NOT AVAILABLE")
		TeamSystem.publishPicker()
		return
	end
	reserve(player, team)
end

function TeamSystem.isPicking(player: Player): boolean
	return pickers[player] == true
end

function TeamSystem.pickOf(player: Player): Types.TeamName?
	return picks[player]
end

function TeamSystem.addPicker(player: Player)
	pickers[player] = true
	picks[player] = nil
	player:SetAttribute(PICK_ATTR, nil)
	TeamSystem.publishPicker()
end

function TeamSystem.removePicker(player: Player)
	pickers[player] = nil
	picks[player] = nil
	if player.Parent == Players then
		player:SetAttribute(PICK_ATTR, nil)
	end
	TeamSystem.publishPicker()
end

function TeamSystem.resetPicker()
	for player in pickers do
		if player.Parent == Players then
			player:SetAttribute(PICK_ATTR, nil)
		end
	end
	pickers = {}
	picks = {}
	TeamSystem.publishPicker()
end

function TeamSystem.openPicker(players: { Player })
	TeamSystem.resetPicker()
	for _, player in players do
		if player.Parent == Players then
			pickers[player] = true
			player:SetAttribute(PICK_ATTR, nil)
		end
	end
	TeamSystem.publishPicker()
end

function TeamSystem.autoPick(player: Player): Types.TeamName?
	if not pickers[player] then
		return nil
	end
	local existing = picks[player]
	if existing then
		return existing
	end
	local team = smallerTeam()
	if teamCount(team) >= TeamSystem.capacity() then
		local other = TeamUtil.other(team)
		if teamCount(other) < TeamSystem.capacity() then
			team = other
		end
	end
	reserve(player, team)
	return team
end

-- Countdown over: everyone still undecided joins the smaller team, one at a time.
function TeamSystem.closePicker()
	local undecided: { Player } = {}
	for player in pickers do
		if picks[player] == nil and player.Parent == Players then
			table.insert(undecided, player)
		end
	end
	for _, player in undecided do
		TeamSystem.autoPick(player)
	end
end

-- Puts each listed player on their picked team (anyone without a pick gets the smaller one first)
-- and takes them out of the picker.
function TeamSystem.applyPicks(players: { Player })
	for _, player in players do
		if player.Parent == Players and picks[player] == nil then
			pickers[player] = true
			TeamSystem.autoPick(player)
		end
	end
	for _, player in players do
		local team = picks[player]
		if team and player.Parent == Players then
			player.Neutral = false
			player.Team = teamObjects[team]
		end
		pickers[player] = nil
		picks[player] = nil
		if player.Parent == Players then
			player:SetAttribute(PICK_ATTR, nil)
		end
	end
	TeamSystem.publishPicker()
end

-- Anyone listed without a team joins the smaller one (counted among the listed players).
function TeamSystem.ensureTeams(players: { Player })
	local counts: { [string]: number } = { Teal = 0, Amber = 0 }
	for _, player in players do
		local team = TeamUtil.teamOf(player)
		if team then
			counts[team] += 1
		end
	end
	for _, player in players do
		if player.Parent == Players and TeamUtil.teamOf(player) == nil then
			local team: Types.TeamName = if counts.Teal <= counts.Amber then "Teal" else "Amber"
			counts[team] += 1
			player.Neutral = false
			player.Team = teamObjects[team]
		end
	end
end

function TeamSystem.devPick(player: Player, team: Types.TeamName): string
	if pickers[player] then
		local existing = picks[player]
		if existing ~= nil then
			return "already picked " .. displayName(existing)
		end
		reserve(player, team)
		return "picked " .. displayName(team)
	end
	if TeamSystem.inMatch(player) then
		player.Neutral = false
		player.Team = teamObjects[team]
		TeamSystem.respawn(player)
		TeamSystem.publishPicker()
		return "switched to " .. displayName(team)
	end
	return "not in the team picker or a match"
end

----------------------------------------------------------------------------------------------------
-- Lifecycle

function TeamSystem.init()
	ensureTeams()
	Players.CharacterAutoLoads = false
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player)
		processed[player] = nil
		lastPick[player] = nil
		if pickers[player] or picks[player] then
			pickers[player] = nil
			picks[player] = nil
			TeamSystem.publishPicker()
		end
	end)
	Net.event("TeamPick").OnServerEvent:Connect(onTeamPick)
	TeamSystem.publishPicker()
end

function TeamSystem.start()
	-- Players who joined before the server script ran (Studio play solo)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

return TeamSystem
