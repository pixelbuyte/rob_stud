--!strict
-- BLACKLINE revival (owner request 2026-12-03). A hit that would kill a PLAYER downs them instead:
--   * the elimination is credited at the down (kill feed, score, stats unchanged), Health = 1;
--   * character attributes Downed = true, DownedUntil (server time), and the existing slow
--     (SlowFactor / SlowedUntil) so they crawl; weapons, reloads and gadgets refuse (the alive checks
--     in WeaponSystem / GadgetSystem treat Downed as not alive), regeneration pauses (HealthSystem);
--   * a teammate holds the RevivePrompt on them (ReviveHoldSeconds) to bring them back at
--     ReviveHealth; any further hit finishes them (WeaponSystem), and BleedOutSeconds ends them.
-- Bots and dummies die as before. Off with Config.Revive.Enabled = false.
-- Paid revive tokens (ReviveTokenSystem) use standUp / bleedOut below; nothing here sells anything.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Signal = require(Shared.Util.Signal)
local State = require(Shared.State)
local Net = require(Shared.Net)
local TeamUtil = require(Shared.Util.TeamUtil)
local WeaponSystem = require(script.Parent.WeaponSystem)

local ReviveSystem = {}
ReviveSystem.Downed = Signal.new() -- (player: Player, character: Model)
ReviveSystem.Revived = Signal.new() -- (player: Player, reviver: Player)

local R = Config.Revive

local function now(): number
	return workspace:GetServerTimeNow()
end

-- Bleed-out paused for a Robux revive checkout (pauseBleedOut): seconds that were left.
local pausedLeft: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

local function clearDown(character: Model)
	pausedLeft[character] = nil
	character:SetAttribute("Downed", nil)
	character:SetAttribute("DownedUntil", nil)
	character:SetAttribute("DownedPaused", nil)
	character:SetAttribute("SlowFactor", nil)
	character:SetAttribute("SlowedUntil", nil)
	local root = character:FindFirstChild("HumanoidRootPart")
	local prompt = if root then root:FindFirstChild("RevivePrompt") else nil
	if prompt then
		prompt:Destroy()
	end
end

-- Bleeds the character out at `untilAt` (server time) unless DownedUntil moved since (a pause, a
-- resume or a new down each schedule their own end).
local function scheduleBleedOut(character: Model, untilAt: number)
	task.delay(math.max(0, untilAt - now()), function()
		if character.Parent and character:GetAttribute("Downed") and character:GetAttribute("DownedUntil") == untilAt then
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			clearDown(character)
			if humanoid then
				humanoid.Health = 0 -- bled out
			end
		end
	end)
end

local function revive(downedPlayer: Player, character: Model, reviver: Player | Model)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not (humanoid and humanoid.Health > 0 and character:GetAttribute("Downed")) then
		return
	end
	clearDown(character)
	humanoid.Health = math.min(humanoid.MaxHealth, R.ReviveHealth)
	ReviveSystem.Revived:Fire(downedPlayer, reviver)
	-- A bot reviver's Humanoid can be gone (it died the same frame): fall back to the model name
	-- instead of erroring inside BotSystem's loop.
	local reviverName: string
	if reviver:IsA("Player") then
		reviverName = reviver.DisplayName
	else
		local botHumanoid = reviver:FindFirstChildOfClass("Humanoid")
		reviverName = if botHumanoid and botHumanoid.DisplayName ~= "" then botHumanoid.DisplayName else reviver.Name
	end
	Net.event("FlowNotice"):FireClient(downedPlayer, "Revived", reviverName .. " revived you")
	if reviver:IsA("Player") then
		Net.event("FlowNotice"):FireClient(reviver, "Revive", "Revived " .. downedPlayer.DisplayName)
	end
end

-- Called by WeaponSystem.damageCharacter for a lethal hit. Returns true when the victim was downed.
local function tryDown(character: Model, victim: Player?): boolean
	if not R.Enabled or victim == nil or character:GetAttribute("Downed") then
		return false
	end
	if not State.isCombatLive() then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not (humanoid and root and root:IsA("BasePart")) then
		return false
	end
	local team = TeamUtil.teamOf(victim)
	-- No teammate alive and standing: there is nobody to revive them, so they just die.
	local helper = false
	for _, other in Players:GetPlayers() do
		local c = other.Character
		local h = c and c:FindFirstChildOfClass("Humanoid")
		if other ~= victim and TeamUtil.teamOf(other) == team and h and h.Health > 0 and not c:GetAttribute("Downed") then
			helper = true
			break
		end
	end
	-- Bots on the team revive too (BotSystem walks over and calls ReviveSystem.botRevive).
	local bots = workspace:FindFirstChild("CrosswireBots")
	if not helper and bots then
		for _, bot in bots:GetChildren() do
			local h = bot:FindFirstChildOfClass("Humanoid")
			if bot:GetAttribute("CrosswireTeam") == team and h and h.Health > 0 then
				helper = true
				break
			end
		end
	end
	if not helper then
		return false
	end
	humanoid.Health = 1
	local untilAt = now() + R.BleedOutSeconds
	character:SetAttribute("Downed", true)
	character:SetAttribute("DownedUntil", untilAt)
	character:SetAttribute("SlowFactor", R.CrawlSpeedFactor)
	character:SetAttribute("SlowedUntil", untilAt)
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "RevivePrompt"
	prompt.ActionText = "Revive"
	prompt.ObjectText = victim.DisplayName
	prompt.HoldDuration = R.ReviveHoldSeconds
	prompt.MaxActivationDistance = 8
	prompt.RequiresLineOfSight = false
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.Parent = root
	prompt.Triggered:Connect(function(reviver: Player)
		if reviver == victim or TeamUtil.teamOf(reviver) ~= team then
			return
		end
		local rc = reviver.Character
		local rh = rc and rc:FindFirstChildOfClass("Humanoid")
		local rroot = rc and rc:FindFirstChild("HumanoidRootPart")
		if not (rh and rh.Health > 0 and rroot and rroot:IsA("BasePart")) or rc:GetAttribute("Downed") then
			return
		end
		if rc:GetAttribute("BellvineHeld") then
			return -- [Review] a player held by a Claw Cage / Bellvine can't revive
		end
		if (rroot.Position - root.Position).Magnitude > 12 then
			return
		end
		revive(victim, character, reviver)
	end)
	-- Finished off while down (WeaponSystem kills a downed target outright and only clears the
	-- Downed flag): remove the prompt and the crawl attributes too, or teammates keep seeing
	-- "Revive" on the corpse and hold it for nothing until the respawn.
	humanoid.Died:Once(function()
		clearDown(character)
	end)
	ReviveSystem.Downed:Fire(victim, character)
	scheduleBleedOut(character, untilAt)
	return true
end

-- BotSystem: a bot standing next to a downed teammate player revives them (it waited the hold time).
function ReviveSystem.botRevive(character: Model, bot: Model): boolean
	local downedPlayer = Players:GetPlayerFromCharacter(character)
	local root = character:FindFirstChild("HumanoidRootPart")
	local botRoot = bot:FindFirstChild("HumanoidRootPart")
	if not (downedPlayer and root and botRoot and root:IsA("BasePart") and botRoot:IsA("BasePart")) then
		return false
	end
	if bot:GetAttribute("CrosswireTeam") ~= TeamUtil.teamOf(downedPlayer) or (root.Position - botRoot.Position).Magnitude > 9 then
		return false
	end
	local botHumanoid = bot:FindFirstChildOfClass("Humanoid")
	if not (botHumanoid and botHumanoid.Health > 0) or bot:GetAttribute("Downed") then
		return false -- a dead bot can't finish a revive
	end
	if bot:GetAttribute("BellvineHeld") then
		return false -- [Review] neither can a bot held by a Claw Cage / Bellvine
	end
	revive(downedPlayer, character, bot)
	return true
end

-- Studio test (DevCommands /cwrevive down): downs the player exactly like a lethal hit would, with
-- the same rules (live combat, a standing teammate or team bot to help). Returns true when downed.
function ReviveSystem.devDown(player: Player): boolean
	local character = player.Character
	return character ~= nil and tryDown(character, player)
end

function ReviveSystem.isDowned(character: Model?): boolean
	return character ~= nil and character:GetAttribute("Downed") == true
end

-- ReviveTokenSystem (paid revive token): ends the down without a reviver. The caller restores
-- health and placement. Returns false when the character is not downed and alive.
function ReviveSystem.standUp(character: Model): boolean
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not (humanoid and humanoid.Health > 0 and character:GetAttribute("Downed")) then
		return false
	end
	clearDown(character)
	return true
end

-- ReviveTokenSystem (a Robux revive checkout opened): stops the bleed-out clock. The down still
-- ends after `maxSeconds` (a checkout that never reports back), and finishing shots and teammate
-- revives work as usual. Attribute DownedPaused = true while paused; DownedUntil is that cap.
-- Returns false when not downed or already paused.
function ReviveSystem.pauseBleedOut(character: Model, maxSeconds: number): boolean
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local untilAt = character:GetAttribute("DownedUntil")
	if not (humanoid and humanoid.Health > 0 and character:GetAttribute("Downed")) or typeof(untilAt) ~= "number" or pausedLeft[character] then
		return false
	end
	pausedLeft[character] = math.max(0, untilAt - now())
	-- A backstop 2 s past the caller's cap: the caller's own cap (resumeBleedOut) normally runs first
	-- and gives back the time that was left; this only fires if the caller never resumes.
	local capAt = now() + maxSeconds + 2
	character:SetAttribute("DownedPaused", true)
	character:SetAttribute("DownedUntil", capAt)
	character:SetAttribute("SlowedUntil", capAt)
	scheduleBleedOut(character, capAt)
	return true
end

-- The checkout closed without a purchase: the clock runs again with what was left (at least
-- `minSeconds`, so a player who just closed the window can still pick another option).
function ReviveSystem.resumeBleedOut(character: Model, minSeconds: number): boolean
	local left = pausedLeft[character]
	if left == nil or not character:GetAttribute("Downed") then
		return false
	end
	pausedLeft[character] = nil
	local untilAt = now() + math.max(left, minSeconds)
	character:SetAttribute("DownedPaused", nil)
	character:SetAttribute("DownedUntil", untilAt)
	character:SetAttribute("SlowedUntil", untilAt)
	scheduleBleedOut(character, untilAt)
	return true
end

-- ReviveTokenSystem (free respawn from the downed panel): bleeds out now, exactly like the timer
-- running out (the elimination was already credited at the down). Returns false when not downed.
function ReviveSystem.bleedOut(character: Model): boolean
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not (humanoid and humanoid.Health > 0 and character:GetAttribute("Downed")) then
		return false
	end
	clearDown(character)
	humanoid.Health = 0
	return true
end

function ReviveSystem.init()
	WeaponSystem.setDownHook(tryDown)
	-- A new life is never downed; a match reset stands everyone up. Sudden death is still live
	-- combat (State.isCombatLive): downs carry on into it instead of standing up at 1 HP.
	State.changed("Phase", function(phase)
		if phase ~= "Active" and phase ~= "SuddenDeath" then
			for _, player in Players:GetPlayers() do
				local c = player.Character
				if c and c:GetAttribute("Downed") then
					clearDown(c) -- the round ended while they were down: stand them up
				end
			end
		end
	end)
end

return ReviveSystem
