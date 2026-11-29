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
--   Signals CharacterSpawned(player, character, humanoid), CharacterDied(player, character)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Teams = game:GetService("Teams")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Signal = require(Shared.Util.Signal)
local TeamUtil = require(Shared.Util.TeamUtil)
local Registry = require(Shared.Weapons.Registry)
local WorldWeapon = require(script.Parent.Parent.Weapons.WorldWeapon)
local HQBuilder = require(script.Parent.Parent.Map.HQBuilder)

local TeamSystem = {}
TeamSystem.CharacterSpawned = Signal.new() -- (player: Player, character: Model, humanoid: Humanoid)
TeamSystem.CharacterDied = Signal.new() -- (player: Player, character: Model)

local HQ_SHIELD = "HQShield"

-- Optional Config.Flow.HQRespawnSeconds (main owns Config); HQ deaths (character reset) come
-- back quickly, match deaths keep Config.Match.RespawnSeconds.
local FlowConfig: any = Config.Flow
local HQ_RESPAWN_SECONDS: number = if typeof(FlowConfig.HQRespawnSeconds) == "number" then FlowConfig.HQRespawnSeconds else 2

local teamObjects: { [string]: Team } = {}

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

function TeamSystem.init()
	ensureTeams()
	Players.CharacterAutoLoads = false
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player)
		processed[player] = nil
	end)
end

function TeamSystem.start()
	-- Players who joined before the server script ran (Studio play solo)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

return TeamSystem
