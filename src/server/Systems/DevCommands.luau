--!strict
-- Studio-only test commands. Never active in live servers (RunService:IsStudio() gate).
--
-- Chat:   /cwsolo  /cwduo  /cwend  /cwtime <s>  /cwscore <teal|amber>  /cwbridge  /cwshutter
--         /cwdummy  /cwkill  /cwtp <core|deck|tunnel|tealpad|amberpad|catwalk>  /cwstate  /cwflow
--         /cwmap <floodline|blacksite|frostline|district09|canalward> (next session skips the vote)  /cwmaps
--         /cwbots [n|off]  /cwbotskill <easy|normal|hard>
--         /cwgun <ar47_vandal|r90_striker|sg12_breaker|dmr14_hunter|titan12|shadow_tanto|phantom_karambit>
--         /cwenv <room|test|breach|reset|charge>  (destruction test room at (0, 0, 400); test = headless self-test)
-- Player flow (SessionSystem):
--   /cwsolo   queue size 1, queues you and starts a session with bots right away
--   /cwduo    queue size 2 (two Studio clients)
--   /cwend    ends the current session phase (vote closes, match ends, briefing/results countdown stops)
--   /cwtime   seconds left in the current phase (match, briefing or results)
--   /cwflow   prints the session phase, the queue and every player's FlowState
--   /cwreward runs the last session's reward again; it must not change anyone's Credits or XP
-- Tests:  game.ServerStorage.CrosswireDev:Invoke("/cwbridge")  (from the Server datamodel)
--
-- Useful combos for the playtest gates:
--   end during a warning:      /cwbridge then /cwend within 1 second
--   bridge restore with a body: stand on the deck, /cwbridge, jump in the gap as it returns
--   timeout return:            pick up the Core, /cwkill, wait 10 s

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Types = require(Shared.Types)
local ArenaSystem = require(script.Parent.ArenaSystem)
local BotSystem = require(script.Parent.BotSystem)
local MapSystem = require(script.Parent.MapSystem)
local MatchSystem = require(script.Parent.MatchSystem)
local SessionSystem = require(script.Parent.SessionSystem)
local SwitchSystem = require(script.Parent.SwitchSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)

local DevCommands = {}

type Handler = (player: Player?, args: { string }) -> string

local TELEPORTS: { [string]: Vector3 } = {
	core = Vector3.new(0, 15.5, 10.5),
	deck = Vector3.new(-6, 15.5, 0),
	landing = Vector3.new(0, 3.5, 0),
	tealpad = Vector3.new(-50, 15.5, 0),
	amberpad = Vector3.new(50, 15.5, 0),
	platform = Vector3.new(-30, 25.5, 34),
	amberexit = Vector3.new(68, 19.5, 11),
}

local function rootOf(player: Player?): BasePart?
	local character = if player then player.Character else nil
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function spawnDummy(player: Player?): string
	local team = TeamUtil.teamOf(player)
	local enemy = if team then TeamUtil.other(team) else "Amber"
	local root = rootOf(player)
	local origin = if root then root.CFrame * CFrame.new(0, 0, -16) else CFrame.new(0, 15, 0)
	local description = Instance.new("HumanoidDescription")
	local dummy = Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	dummy.Name = enemy .. "Dummy"
	dummy:SetAttribute("CrosswireTeam", enemy)
	local humanoid = dummy:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.MaxHealth = Config.Blaster.MaxHealth
		humanoid.Health = Config.Blaster.MaxHealth
		humanoid.DisplayName = enemy .. " dummy"
		humanoid.Died:Connect(function()
			task.delay(4, function()
				dummy:Destroy()
			end)
		end)
	end
	dummy:PivotTo(CFrame.new(origin.Position + Vector3.new(0, 1, 0)))
	dummy.Parent = MapSystem.dummies
	return "Spawned " .. dummy.Name
end

local handlers: { [string]: Handler } = {
	solo = function(player)
		MatchSystem.devSetMinPlayers(1)
		if MatchSystem.botFill() <= 0 then
			MatchSystem.devSetBotFill(Config.Bots.FillToTeamSize)
		end
		local target = player or Players:GetPlayers()[1]
		if target == nil then
			return "QueueNeeded = 1 (no player to queue)"
		end
		return "QueueNeeded = 1, bots on; " .. target.Name .. " " .. SessionSystem.devQueue(target)
	end,
	duo = function()
		MatchSystem.devSetMinPlayers(2)
		return "QueueNeeded = 2"
	end,
	["end"] = function()
		if not SessionSystem.isRunning() then
			MatchSystem.devEndMatch()
			return "No session running"
		end
		return SessionSystem.devSkip()
	end,
	time = function(_, args)
		local seconds = tonumber(args[2] or "") or 10
		return SessionSystem.devSetTimeLeft(seconds)
	end,
	flow = function()
		return SessionSystem.describe()
	end,
	reward = function()
		return SessionSystem.devReaward()
	end,
	score = function(player, args)
		local which = string.lower(args[2] or "")
		local team: Types.TeamName = if which == "amber" then "Amber" else "Teal"
		MatchSystem.devScore(team, if player then player.DisplayName else "dev")
		return "Scored for " .. team
	end,
	bots = function(_, args)
		local arg = string.lower(args[2] or "")
		if arg == "" then
			return BotSystem.describe()
		end
		local size = if arg == "off" then 0 else (tonumber(arg) or Config.Bots.FillToTeamSize)
		MatchSystem.devSetBotFill(size)
		return "Bot fill per team during sessions = " .. MatchSystem.botFill()
	end,
	botskill = function(_, args)
		local name = args[2] or ""
		name = string.upper(string.sub(name, 1, 1)) .. string.lower(string.sub(name, 2))
		return if BotSystem.setSkill(name) then "Bot skill = " .. name else "Usage: /cwbotskill easy|normal|hard"
	end,
	bridge = function(player)
		return if SwitchSystem.forceActivate("Bridge", player) then "Bridge switch activated" else "Bridge switch busy (cooldown)"
	end,
	shutter = function(player)
		return if SwitchSystem.forceActivate("Shutter", player) then "Shutter switch activated" else "Shutter switch busy (cooldown)"
	end,
	dummy = function(player)
		return spawnDummy(player)
	end,
	kill = function(player)
		local character = if player then player.Character else nil
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		if humanoid then
			humanoid.Health = 0
		end
		return "Eliminated self"
	end,
	tp = function(player, args)
		local spot = TELEPORTS[string.lower(args[2] or "")]
		local character = if player then player.Character else nil
		if spot and character then
			character:SetAttribute("CrosswireDevMove", os.clock()) -- exempts this move from carrier speed checks
			character:PivotTo(CFrame.new(spot))
			return "Teleported to " .. (args[2] :: string)
		end
		return "Usage: /cwtp core|deck|landing|tealpad|amberpad|platform|amberexit"
	end,
	env = function(player, args)
		local Dev = require(script.Parent.Parent.Environment.EnvDev) :: any
		local what = string.lower(args[2] or "room")
		if what == "room" then
			Dev.buildTestRoom()
			local root = rootOf(player)
			if root then
				root.CFrame = CFrame.new(0, 5, 385)
			end
			return "Built EnvTestRoom at (0, 0, 400)"
		elseif what == "test" then
			return tostring(Dev.selfTest())
		elseif what == "breach" then
			Dev.breachAll()
			return "Breached every wall"
		elseif what == "reset" then
			Dev.reset()
			return "Environment reset"
		elseif what == "charge" then
			-- Same path as a Breaching Charge: WeaponSystem's environment hook with 1000 damage.
			local room = workspace:FindFirstChild("EnvTestRoom")
			local hook = WeaponSystem.environmentHook()
			if not (room and hook) then
				return "Build the room first (/cwenv room)"
			end
			for _, m in room:GetDescendants() do
				if m:IsA("Model") and m:GetAttribute("KitId") == "wall_concrete" then
					local before = m:GetAttribute("State")
					for _, box in m:GetDescendants() do
						if box:IsA("BasePart") and box.CanQuery and box.Parent and box.Parent.Name == "Collision" then
							hook(box, 1000, box.Position, Vector3.zAxis, nil)
							return string.format("%s state %s -> %s", m.Name, tostring(before), tostring(m:GetAttribute("State")))
						end
					end
				end
			end
			return "No wall_concrete in the room"
		end
		return "Usage: /cwenv room|test|breach|reset"
	end,
	gun = function(player, args)
		local id = string.lower(args[2] or "")
		local target = player or Players:GetPlayers()[1]
		if target and WeaponSystem.setLoadout(target, id) then
			return "Equipped " .. id
		end
		return "Unknown weapon " .. id
	end,
	map = function(_, args)
		local id = args[2] or ""
		if SessionSystem.devForceArena(id) then
			return "Next session plays " .. id .. " and skips the vote"
		end
		return "Unknown map. Arenas: " .. ArenaSystem.describe()
	end,
	maps = function()
		return ArenaSystem.describe()
	end,
	state = function()
		local keys = {
			"SessionPhase", "SessionId", "SessionArena", "SessionEndsAt", "QueueCount", "QueueNeeded",
			"ArenaId", "Mode", "ScoreToWin",
			"Phase", "PhaseEndsAt", "ScoreTeal", "ScoreAmber", "Winner", "PlayerCount", "MinPlayers", "MatchIndex",
			"CoreState", "CoreCarrier", "CoreTeam", "CoreReturnAt",
			"BridgePhase", "BridgeReadyAt", "ShutterPhase", "ShutterReadyAt", "ShutterClosed", "ShutterWarnSide",
		}
		local parts: { string } = { string.format("now=%.2f", State.now()) }
		for _, key in keys do
			table.insert(parts, key .. "=" .. tostring(State.get(key :: any)))
		end
		return table.concat(parts, " ")
	end,
}

function DevCommands.run(player: Player?, text: string): string
	local args = string.split(text, " ")
	local name = string.lower(args[1] or "")
	name = string.gsub(name, "^/cw", "")
	local handler = handlers[name]
	if handler == nil then
		return "Unknown command " .. name
	end
	local ok, result = pcall(handler, player, args)
	return if ok then tostring(result) else "Error: " .. tostring(result)
end

function DevCommands.init()
	if not (RunService:IsStudio() and Config.Dev.EnableStudioCommands) then
		return
	end

	if TextChatService.ChatVersion == Enum.ChatVersion.TextChatService then
		local parent = TextChatService:FindFirstChild("TextChatCommands") or TextChatService
		for name in handlers do
			local command = Instance.new("TextChatCommand")
			command.Name = "Crosswire_" .. name
			command.PrimaryAlias = "/cw" .. name
			command.Triggered:Connect(function(source: TextSource, text: string)
				local player = Players:GetPlayerByUserId(source.UserId)
				print("[Crosswire dev]", text, "->", DevCommands.run(player, text))
			end)
			command.Parent = parent
		end
	else
		Players.PlayerAdded:Connect(function(player)
			player.Chatted:Connect(function(message)
				if string.sub(message, 1, 3) == "/cw" then
					print("[Crosswire dev]", message, "->", DevCommands.run(player, message))
				end
			end)
		end)
	end

	-- Server-side hook for automated checks (execute code in the Server datamodel).
	local existing = ServerStorage:FindFirstChild("CrosswireDev")
	if existing then
		existing:Destroy()
	end
	local hook = Instance.new("BindableFunction")
	hook.Name = "CrosswireDev"
	hook.OnInvoke = function(text: string, userId: number?): string
		local player = if userId then Players:GetPlayerByUserId(userId) else Players:GetPlayers()[1]
		return DevCommands.run(player, text)
	end
	hook.Parent = ServerStorage
end

return DevCommands
