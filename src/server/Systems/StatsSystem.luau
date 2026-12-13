--!strict
-- Per-match stats (docs/blackline/FLOW_SPEC.md, "Stats, scoreboard and rewards").
-- Every match participant, players and bots, gets these attributes (players on the Player, bots on
-- their current model; bot models are rebuilt every life, so the numbers are kept by bot name and
-- written onto each new body):
--   M_Kills, M_Deaths, M_Assists, M_Captures, M_ObjectiveSeconds (whole seconds), M_Damage,
--   M_Healed (whole HP the Field Medkit actually restored)
--
-- Sources (counted only while the session tracks and combat is live: Active / SuddenDeath):
--   kills, assists   WeaponSystem.Eliminated (attacker) plus WeaponSystem.Damaged records: anyone
--                    else who damaged the victim within the assist window gets an assist
--   deaths           every death of a participant (TeamSystem.CharacterDied, bot Humanoid.Died),
--                    so falls and resets count too
--   damage           WeaponSystem.Damaged (health actually removed)
--   captures         CoreSystem.Scored (Core deposits)
--   objective time   seconds carrying the Core
--   healed           HealthSystem.MedkitHealed (real HP restored: a medkit at 90 HP adds 10)
--
-- API (SessionSystem)
--   StatsSystem.begin(players)     reset: clears every M_* attribute and tracks these players
--                                  (bots join automatically when they spawn)
--   StatsSystem.freeze()           stop counting; the numbers stay as they are for the results
--   StatsSystem.remove(player)     a leaver drops out of the stats (and so out of the results)
--   StatsSystem.snapshot(): Snapshot
--   StatsSystem.tracking(): boolean
--   StatsSystem.add(player)        a player who joins the running match (team picker) gets a row
--   Signal StatsSystem.KillCounted(player: Player, victimCharacter: Model, weaponId: string?)   fires once per
--                                  elimination counted for a Player (RewardSystem pays live credits)
--
-- Assists (EQUIPMENT_SPEC.md section 6): damage dealt within Config.SessionFlow.AssistWindowSeconds
-- (6 s) before a kill by someone else.
--
-- [Cinematic] Non-counting companion skills (CinematicConfig.NonCountingSkills: VolcanoDrop, HornToss)
-- go through the same path as creator kills: Gate.isNonCountingKill(victim, attacker, weaponId) is true
-- for a listed weaponId, or for an uncredited death (lava, the drop, a fall) of a body the skill tagged
-- (Gate.markNonCounting, a few seconds, per body so a respawn never carries it). Such a death gives no
-- kill, no death, no assist and no KillCounted (so no live pay, mastery or achievement either). A real
-- kill with a normal weapon on a tagged body still counts, death included, in either signal order.
-- A revive (ReviveSystem.Revived) is a fresh life for the same body: a creator or non-counting down it
-- got up from no longer hides its next death.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local CoreSystem = require(script.Parent.CoreSystem)
local HealthSystem = require(script.Parent.HealthSystem)
local MapSystem = require(script.Parent.MapSystem)
local Signal = require(Shared.Util.Signal)
local TeamSystem = require(script.Parent.TeamSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)
local ReviveSystem = require(script.Parent.ReviveSystem) -- [Cinematic] a revive is a fresh life
local Gate = require(script.Parent.Parent.Creator.Gate) -- [Creator] creator kills never count
local CinematicConfig = require(Shared.CinematicConfig) -- [Cinematic] non-counting companion skills

export type Row = {
	name: string,
	team: string, -- "Teal" | "Amber" | ""
	kills: number,
	deaths: number,
	assists: number,
	captures: number,
	objectiveSeconds: number,
	damage: number,
	healed: number, -- whole HP restored by the Field Medkit
	isBot: boolean,
	userId: number?,
	player: Player?,
}
export type Snapshot = {
	rows: { Row }, -- sorted by team, then kills (desc), then deaths (asc)
	byPlayer: { [Player]: Row },
}

type Record = {
	key: string,
	name: string,
	team: string,
	isBot: boolean,
	player: Player?,
	model: Model?,
	kills: number,
	deaths: number,
	assists: number,
	captures: number,
	objective: number,
	damage: number,
	healed: number,
}

local StatsSystem = {}
StatsSystem.KillCounted = Signal.new() -- (player: Player, victimCharacter: Model, weaponId: string?)

local ATTRIBUTES = {
	kills = "M_Kills",
	deaths = "M_Deaths",
	assists = "M_Assists",
	captures = "M_Captures",
	objective = "M_ObjectiveSeconds",
	damage = "M_Damage",
	healed = "M_Healed",
}
local ATTRIBUTE_LIST = { "M_Kills", "M_Deaths", "M_Assists", "M_Captures", "M_ObjectiveSeconds", "M_Damage", "M_Healed" }

-- Healing arrives in fractional steps; float sums like 24.9999999 must still read as 25.
local function wholeHealed(value: number): number
	return math.floor(value + 0.001)
end

local ASSIST_WINDOW: number = Config.SessionFlow.AssistWindowSeconds

local tracking = false
local records: { [string]: Record } = {}
-- victim character -> attacker record key -> os.clock() of the last damage (weak keys: bodies go away)
local damageLog: { [Model]: { [string]: number } } = setmetatable({}, { __mode = "k" }) :: any

local function playerKey(player: Player): string
	return "p" .. tostring(player.UserId)
end

local function botKey(name: string): string
	return "b" .. name
end

local function isBotModel(model: Instance): boolean
	return model:IsA("Model") and model.Parent == MapSystem.bots
end

local function live(): boolean
	return tracking and State.isCombatLive()
end

local function target(record: Record): Instance?
	local player = record.player
	if player then
		return if player.Parent == Players then player else nil
	end
	local model = record.model
	return if model and model.Parent then model else nil
end

local function publish(record: Record)
	local inst = target(record)
	if inst == nil then
		return
	end
	inst:SetAttribute(ATTRIBUTES.kills, record.kills)
	inst:SetAttribute(ATTRIBUTES.deaths, record.deaths)
	inst:SetAttribute(ATTRIBUTES.assists, record.assists)
	inst:SetAttribute(ATTRIBUTES.captures, record.captures)
	inst:SetAttribute(ATTRIBUTES.objective, math.floor(record.objective))
	inst:SetAttribute(ATTRIBUTES.damage, math.floor(record.damage))
	inst:SetAttribute(ATTRIBUTES.healed, wholeHealed(record.healed))
end

local function clearAttributes(inst: Instance)
	for _, name in ATTRIBUTE_LIST do
		inst:SetAttribute(name, nil)
	end
end

local function newRecord(key: string, name: string, isBot: boolean, player: Player?, model: Model?): Record
	return {
		key = key,
		name = name,
		team = "",
		isBot = isBot,
		player = player,
		model = model,
		kills = 0,
		deaths = 0,
		assists = 0,
		captures = 0,
		objective = 0,
		damage = 0,
		healed = 0,
	}
end

local function teamOfModel(model: Model): string
	local team = model:GetAttribute("CrosswireTeam")
	return if team == "Teal" or team == "Amber" then team else ""
end

-- A bot body appeared: make sure its record exists (while tracking) and carries its numbers.
local function botRecord(model: Model): Record?
	if not tracking then
		return nil
	end
	local key = botKey(model.Name)
	local record = records[key]
	if record == nil then
		-- BotSystem names bodies "Bot <name>"; the results table shows the name and an isBot flag.
		local display = (string.gsub(model.Name, "^Bot ", ""))
		record = newRecord(key, display, true, nil, model)
		records[key] = record
	end
	local r = record :: Record
	r.model = model
	local team = teamOfModel(model)
	if team ~= "" then
		r.team = team
	end
	return r
end

-- The record behind an attacker or victim (Player, a player's character, or a bot model).
local function recordOf(who: any): Record?
	if typeof(who) ~= "Instance" then
		return nil
	end
	local inst: Instance = who
	if inst:IsA("Player") then
		local record = records[playerKey(inst)]
		if record then
			local team = TeamUtil.teamOf(inst)
			if team then
				record.team = team
			end
		end
		return record
	end
	if inst:IsA("Model") then
		local player = Players:GetPlayerFromCharacter(inst)
		if player then
			return recordOf(player)
		end
		if isBotModel(inst) then
			return botRecord(inst)
		end
	end
	return nil
end

-- [Creator] Bodies killed by creator powers: their death is not counted (weak keys, no leak), and a death
-- already counted before the Eliminated signal arrived is taken back.
-- [Cinematic] Non-counting companion skill deaths use the same two tables.
local creatorDeaths: { [Model]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local countedDeaths: { [Model]: Record } = setmetatable({}, { __mode = "k" }) :: any
-- [Cinematic] Deaths skipped because the body still carried a non-counting tag when it died (the death
-- signal came first). A real kill arriving afterwards counts them after all.
local skippedDeaths: { [Model]: Record } = setmetatable({}, { __mode = "k" }) :: any

local function onDamaged(attacker: any, victimCharacter: any, victimPlayer: any, amount: any)
	if Gate.isCreatorKill(attacker) then
		return -- [Creator] no damage stat, no assist credit
	end
	if typeof(victimCharacter) == "Instance" and victimCharacter:IsA("Model") then
		local victimTeam = if typeof(victimPlayer) == "Instance" and victimPlayer:IsA("Player")
			then TeamUtil.teamOf(victimPlayer)
			else victimCharacter:GetAttribute("CrosswireTeam")
		if Gate.isBetrayedTeamKill(attacker, victimTeam) then
			return -- [Creator] a Betrayed bot hurting its own team: no damage stat, no assist credit
		end
	end
	if not live() or typeof(amount) ~= "number" or amount <= 0 then
		return
	end
	if typeof(victimCharacter) ~= "Instance" or not victimCharacter:IsA("Model") then
		return
	end
	local record = recordOf(attacker)
	local victimRecord = recordOf(if victimPlayer ~= nil then victimPlayer else victimCharacter)
	if record == nil or record == victimRecord then
		return
	end
	record.damage += amount
	publish(record)
	local victimModel: Model = victimCharacter
	local log = damageLog[victimModel] or {}
	damageLog[victimModel] = log
	log[record.key] = os.clock()
end

local function onEliminated(_shooterTeam: any, _shooterName: any, victimTeam: any, attacker: any, victimCharacter: any, victimPlayer: any, weaponId: any)
	if not live() then
		return
	end
	if
		Gate.isCreatorKill(attacker)
		or Gate.isBetrayedTeamKill(attacker, victimTeam)
		or Gate.isNonCountingKill(victimCharacter, attacker, weaponId)
	then
		-- [Creator] No kill, no death, no KillCounted, no assists for a creator kill or for a Betrayed
		-- bot killing its own teammate. [Cinematic] The same for a non-counting companion skill.
		if typeof(victimCharacter) == "Instance" and victimCharacter:IsA("Model") then
			local victimModel: Model = victimCharacter
			damageLog[victimModel] = nil
			creatorDeaths[victimModel] = true
			skippedDeaths[victimModel] = nil
			local counted = countedDeaths[victimModel]
			if counted then
				countedDeaths[victimModel] = nil
				counted.deaths = math.max(0, counted.deaths - 1)
				publish(counted)
			end
		end
		return
	end
	-- [Cinematic] A real kill on a body a skill tagged: the tag no longer speaks for this death, and a
	-- death skipped for it (death signal first) counts after all.
	if typeof(victimCharacter) == "Instance" and victimCharacter:IsA("Model") then
		local victimModel: Model = victimCharacter
		Gate.clearNonCounting(victimModel)
		creatorDeaths[victimModel] = nil -- an earlier skill / creator down it got up from no longer counts
		local skipped = skippedDeaths[victimModel]
		if skipped then
			skippedDeaths[victimModel] = nil
			skipped.deaths += 1
			publish(skipped)
			countedDeaths[victimModel] = skipped
		end
	end
	local killer = recordOf(attacker)
	local victimRecord = recordOf(if victimPlayer ~= nil then victimPlayer else victimCharacter)
	if killer and killer ~= victimRecord then
		killer.kills += 1
		publish(killer)
		local killerPlayer = killer.player
		if killerPlayer and typeof(victimCharacter) == "Instance" and victimCharacter:IsA("Model") then
			StatsSystem.KillCounted:Fire(killerPlayer, victimCharacter, weaponId)
		end
	end
	if typeof(victimCharacter) == "Instance" and victimCharacter:IsA("Model") then
		local victimModel: Model = victimCharacter
		local log = damageLog[victimModel]
		if log then
			local now = os.clock()
			for key, at in log do
				local helper = records[key]
				if helper and helper ~= killer and helper ~= victimRecord and now - at <= ASSIST_WINDOW then
					helper.assists += 1
					publish(helper)
				end
			end
			damageLog[victimModel] = nil
		end
	end
end

local function onMedkitHealed(player: any, amount: any)
	if not live() or typeof(amount) ~= "number" or amount <= 0 or amount ~= amount or amount == math.huge then
		return
	end
	local record = recordOf(player)
	if record then
		record.healed += amount
		publish(record)
	end
end

local function countDeath(record: Record?, body: Model?)
	if body and creatorDeaths[body] then
		-- [Creator] killed by a creator power. [Cinematic] Kept, so a real kill that still arrives for
		-- this body (it got up and was really killed) counts the death after all.
		if record and live() then
			skippedDeaths[body] = record
		end
		return
	end
	if body and Gate.isNonCountingKill(body, nil, nil) then
		-- [Cinematic] died while a non-counting skill's tag was live (the lava, the drop, a fall)
		if record and live() then
			skippedDeaths[body] = record
		end
		return
	end
	if record and live() then
		record.deaths += 1
		publish(record)
		if body then
			countedDeaths[body] = record -- [Creator] so a late creator Eliminated can take it back
		end
	end
end

local function onScored(_team: any, scorerName: any, player: any)
	if not tracking then
		return
	end
	local record: Record? = nil
	if typeof(player) == "Instance" and player:IsA("Player") then
		record = recordOf(player)
	elseif typeof(scorerName) == "string" then
		record = records[botKey(scorerName)]
	end
	if record then
		record.captures += 1
		publish(record)
	end
end

-- Puts the record's numbers on a bot body (or clears them when not tracking).
local function syncBot(bot: Model)
	local record = botRecord(bot)
	if record then
		publish(record)
	else
		clearAttributes(bot)
	end
end

-- A new bot body: sync it and count its death. Connected once per body (ChildAdded), so begin()
-- only syncs bodies that already exist; a second Died connection would count each death twice.
local function watchBot(model: Instance)
	if not model:IsA("Model") then
		return
	end
	local bot = model :: Model
	syncBot(bot)
	local humanoid = bot:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.Died:Connect(function()
			if bot.Parent == MapSystem.bots then
				countDeath(records[botKey(bot.Name)], bot) -- [Creator] body passed for the creator-kill check
			end
		end)
	end
end

local function onHeartbeat(dt: number)
	if not live() then
		return
	end
	local carrier = CoreSystem.info().carrierModel
	if carrier == nil then
		return
	end
	local record = recordOf(carrier)
	if record then
		local before = math.floor(record.objective)
		record.objective += dt
		if math.floor(record.objective) ~= before then
			publish(record)
		end
	end
end

function StatsSystem.begin(players: { Player })
	records = {}
	damageLog = setmetatable({}, { __mode = "k" }) :: any
	skippedDeaths = setmetatable({}, { __mode = "k" }) :: any
	for _, player in Players:GetPlayers() do
		clearAttributes(player)
	end
	for _, bot in MapSystem.bots:GetChildren() do
		clearAttributes(bot)
	end
	tracking = true
	for _, player in players do
		if player.Parent == Players then
			local record = newRecord(playerKey(player), player.DisplayName, false, player, nil)
			record.team = TeamUtil.teamOf(player) or ""
			records[record.key] = record
			publish(record)
		end
	end
	for _, bot in MapSystem.bots:GetChildren() do
		if bot:IsA("Model") then
			syncBot(bot)
		end
	end
end

-- A player who joins the running match through the team picker (no-op when not tracking or
-- already tracked).
function StatsSystem.add(player: Player)
	if not tracking or player.Parent ~= Players then
		return
	end
	local key = playerKey(player)
	if records[key] then
		return
	end
	local record = newRecord(key, player.DisplayName, false, player, nil)
	record.team = TeamUtil.teamOf(player) or ""
	records[key] = record
	publish(record)
end

-- Teams are refreshed one last time (SessionSystem calls this before it clears them).
function StatsSystem.freeze()
	for _, record in records do
		local player = record.player
		local model = record.model
		if player then
			local team = TeamUtil.teamOf(player)
			if team then
				record.team = team
			end
		elseif model and model.Parent then
			local team = teamOfModel(model)
			if team ~= "" then
				record.team = team
			end
		end
		publish(record)
	end
	tracking = false
end

function StatsSystem.remove(player: Player)
	records[playerKey(player)] = nil
	if player.Parent == Players then
		clearAttributes(player)
	end
end

function StatsSystem.tracking(): boolean
	return tracking
end

local TEAM_ORDER: { [string]: number } = { Teal = 1, Amber = 2 }

function StatsSystem.snapshot(): Snapshot
	local rows: { Row } = {}
	local byPlayer: { [Player]: Row } = {}
	for _, record in records do
		local player = record.player
		local row: Row = {
			name = record.name,
			team = record.team,
			kills = record.kills,
			deaths = record.deaths,
			assists = record.assists,
			captures = record.captures,
			objectiveSeconds = math.floor(record.objective),
			damage = math.floor(record.damage),
			healed = wholeHealed(record.healed),
			isBot = record.isBot,
			userId = if player then player.UserId else nil,
			player = player,
		}
		table.insert(rows, row)
		if player then
			byPlayer[player] = row
		end
	end
	table.sort(rows, function(a: Row, b: Row): boolean
		local ta, tb = TEAM_ORDER[a.team] or 3, TEAM_ORDER[b.team] or 3
		if ta ~= tb then
			return ta < tb
		end
		if a.kills ~= b.kills then
			return a.kills > b.kills
		end
		if a.deaths ~= b.deaths then
			return a.deaths < b.deaths
		end
		return a.name < b.name
	end)
	return { rows = rows, byPlayer = byPlayer }
end

function StatsSystem.init()
	Gate.setNonCountingSkills(CinematicConfig.NonCountingSkills) -- [Cinematic]
	WeaponSystem.Damaged:Connect(onDamaged)
	WeaponSystem.Eliminated:Connect(onEliminated)
	CoreSystem.Scored:Connect(onScored)
	HealthSystem.MedkitHealed:Connect(onMedkitHealed)
	TeamSystem.CharacterDied:Connect(function(player: Player, character: Model)
		if TeamSystem.inMatch(player) then
			countDeath(records[playerKey(player)], character) -- [Creator] body passed for the creator-kill check
		end
	end)
	MapSystem.bots.ChildAdded:Connect(watchBot)
	RunService.Heartbeat:Connect(onHeartbeat)
	-- [Cinematic] Back up from a creator or non-counting down: the next death of this body counts again.
	ReviveSystem.Revived:Connect(function(player: any)
		local character = if typeof(player) == "Instance" and player:IsA("Player") then player.Character else nil
		if character then
			creatorDeaths[character] = nil
			skippedDeaths[character] = nil
			Gate.clearNonCounting(character)
		end
	end)
end

return StatsSystem
