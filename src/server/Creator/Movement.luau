--!strict
-- [Creator] Movement handler (docs/blackline/CREATOR_MODE.md 3.6.1, owner decision D15). Loaded by
-- CreatorSystem, never by the server ORDER; it gets the CreatorContext and never requires CreatorSystem.
--
-- Toggles (CreatorSystem has already checked authorization and set Creator_<id> before onToggle):
--   Fly          attribute gate only. The client flies itself (CreatorController); CoreSystem exempts
--                creators from the carrier speed check.
--   SuperSpeed   the client multiplies its own WalkSpeed by Creator_SpeedMul (WeaponController). Here:
--                a missing Creator_SpeedMul gets Speed.Default when it turns on.
--   SuperJump    JumpPower = Config.Match.JumpPower * Jump.Multiplier now and on every respawn
--                (ctx.CharacterSpawned); off restores Config.Match.JumpPower.
--   Dodge        enables the Dodge action.
--   NoCooldowns  melee power cooldowns scale to 0 (MeleeAbilitySystem cooldown hook); creator action
--                cooldowns scale in ctx.cooldownReady.
-- Actions (generic checks, the required toggle and the Cooldowns.<id> wait already passed):
--   SetSpeed(mul)  clamped to Speed.Min..Max and rounded to Speed.Step -> Creator_SpeedMul.
--   Dodge(dir)     flattened to horizontal (must keep magnitude >= 0.5); alive, not frozen, not downed,
--                  held, riding or seated. Creator_DodgeUntil = now + Dodge.IFrameSeconds (the Targeting
--                  damage modifier reads it) plus the Phase Dash ForceField (MeleeAbilitySystem.grantPhase)
--                  for the same window. The client moves itself; every client draws the afterimage.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local CreatorConfig = require(Shared.CreatorConfig)
local MeleeAbilitySystem = require(script.Parent.Parent.Systems.MeleeAbilitySystem)

-- The CreatorContext table built by CreatorSystem (section 3.3). Kept as `any` so this handler never
-- needs CreatorSystem's types.
type Ctx = any

local Movement = {}

local SPEED = CreatorConfig.Speed
local JUMP = CreatorConfig.Jump
local DODGE = CreatorConfig.Dodge
local DIRECTION_MIN = 0.5 -- the flattened dodge direction must keep at least this much length (spec 2.4)
local AFTERIMAGE_WALL_GAP = 1.5 -- studs: the afterimage stops this short of a wall it would cross
local FROZEN_REAPPLY_DELAY = 0.1 -- seconds after a freeze ends before the jump power is applied again

local ctx: Ctx = nil
-- Bumped to cancel a jump re-apply that waits for a freeze to end.
local jumpTokens: { [Player]: number } = {}

local function finite(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

-- Seconds of freeze still left on `character` (0 when not frozen).
local function frozenLeft(character: Model): number
	local untilAt = character:GetAttribute("FrozenUntil")
	if typeof(untilAt) == "number" and finite(untilAt) then
		return math.max(0, untilAt - ctx.now())
	end
	return 0
end

local function wantedJump(player: Player): number
	if ctx.isOn(player, "SuperJump") then
		return Config.Match.JumpPower * JUMP.Multiplier
	end
	return Config.Match.JumpPower
end

local function setJump(humanoid: Humanoid, power: number)
	humanoid.UseJumpPower = true
	if math.abs(humanoid.JumpPower - power) > 0.01 then
		humanoid.JumpPower = power
	end
end

-- Brings the living character's jump power in line with the SuperJump toggle. A frozen character
-- keeps StatusSystem's 0 (it restores its own snapshot on release), so the jump is applied again
-- right after the freeze ends.
local function applyJump(player: Player, given: Humanoid?)
	local token = (jumpTokens[player] or 0) + 1
	jumpTokens[player] = token
	local character: Model? = nil
	local humanoid: Humanoid? = nil
	if given and given.Parent and given.Health > 0 and given.Parent == player.Character then
		character, humanoid = player.Character, given
	else
		local model, _, alive = ctx.creatorBody(player)
		character, humanoid = model, alive
	end
	if character == nil or humanoid == nil then
		return -- dead: TeamSystem sets the base jump on respawn, then CharacterSpawned re-applies
	end
	local left = frozenLeft(character)
	if left > 0 then
		task.delay(math.min(left, CreatorConfig.Freeze.MaxSeconds) + FROZEN_REAPPLY_DELAY, function()
			if jumpTokens[player] == token and player.Parent == Players then
				applyJump(player, nil)
			end
		end)
		return
	end
	setJump(humanoid, wantedJump(player))
end

-- Back to the normal jump (DisableAll / Leaving), whatever the toggle says.
local function restoreJump(player: Player)
	jumpTokens[player] = (jumpTokens[player] or 0) + 1
	local character, _, humanoid = ctx.creatorBody(player)
	if character and humanoid and frozenLeft(character) <= 0 then
		setJump(humanoid, Config.Match.JumpPower)
	end
end

-- Rounds to Speed.Step and clamps to Speed.Min..Max (no float noise like 2.3000000000000003).
local function cleanSpeed(value: number): number
	local stepped = math.round(value / SPEED.Step) * SPEED.Step
	stepped = math.round(stepped * 1000) / 1000
	return math.clamp(stepped, SPEED.Min, SPEED.Max)
end

local function onSetSpeed(player: Player, value: any): (boolean, string?)
	if typeof(value) ~= "number" or not finite(value) then
		return false, nil
	end
	player:SetAttribute("Creator_SpeedMul", cleanSpeed(value))
	return true, nil
end

local function onDodge(player: Player, direction: any): (boolean, string?)
	if typeof(direction) ~= "Vector3" then
		return false, nil
	end
	local flat = Vector3.new(direction.X, 0, direction.Z)
	local length = flat.Magnitude
	if not finite(length) or length < DIRECTION_MIN then
		return false, nil
	end
	flat /= length
	local character, root, humanoid = ctx.creatorBody(player)
	if character == nil or root == nil or humanoid == nil then
		return false, nil -- dead or mid-respawn: nothing to dodge with
	end
	if
		frozenLeft(character) > 0
		or character:GetAttribute("Downed")
		or character:GetAttribute("BellvineHeld")
		or character:GetAttribute("DragonRider")
		or humanoid.SeatPart ~= nil
	then
		return false, nil -- the client refuses these too; no notice for a pressed key
	end
	player:SetAttribute("Creator_DodgeUntil", ctx.now() + DODGE.IFrameSeconds)
	MeleeAbilitySystem.grantPhase(character, DODGE.IFrameSeconds)
	-- The afterimage streak: from here along the dash, stopped short of a wall it would cross.
	local from = root.Position
	local reach = flat * DODGE.DistanceStuds
	local to = from + reach
	local hit = workspace:Raycast(from, reach, ctx.Map.geometryParams())
	if hit then
		to = from + flat * math.max(0, hit.Distance - AFTERIMAGE_WALL_GAP)
	end
	ctx.fx("Dodge", character, from, to)
	return true, nil
end

-- Handler API ------------------------------------------------------------------------------------

function Movement.init(context: Ctx)
	ctx = context
	-- NoCooldowns: a creator's melee powers come back at once (scale 0); everyone else pays in full.
	-- Public servers: never (melee powers can hit humans there), so the scale is always 1.
	MeleeAbilitySystem.setCooldownScaleHook(function(player: Player): number
		return if ctx.sessionKind() ~= "Public" and ctx.isOn(player, "NoCooldowns") then 0 else 1
	end)
	-- Respawn (creators only): TeamSystem has just set the base jump; re-apply SuperJump on top.
	ctx.CharacterSpawned:Connect(function(player: Player, _character: Model?, humanoid: Humanoid?)
		if typeof(player) == "Instance" and player:IsA("Player") then
			applyJump(player, if typeof(humanoid) == "Instance" and humanoid:IsA("Humanoid") then humanoid else nil)
		end
	end)
end

function Movement.onToggle(player: Player, toggleId: string, on: boolean)
	if toggleId == "SuperJump" then
		applyJump(player, nil)
	elseif toggleId == "SuperSpeed" then
		if on and typeof(player:GetAttribute("Creator_SpeedMul")) ~= "number" then
			player:SetAttribute("Creator_SpeedMul", SPEED.Default)
		end
	end
	-- Fly, Dodge and NoCooldowns are attribute gates: nothing else to do on the server.
end

function Movement.onAction(player: Player, actionId: string, a: any, _b: any, _c: any): (boolean, string?)
	if actionId == "SetSpeed" then
		return onSetSpeed(player, a)
	elseif actionId == "Dodge" then
		return onDodge(player, a)
	end
	return false, nil
end

function Movement.clearPlayer(player: Player, reason: string)
	player:SetAttribute("Creator_DodgeUntil", nil)
	if reason == "DisableAll" then
		restoreJump(player)
	elseif reason == "Leaving" then
		jumpTokens[player] = nil
	elseif reason == "ClearEffects" then
		applyJump(player, nil) -- toggles stay: keep the jump the toggle asks for
	elseif reason == "Respawn" then
		jumpTokens[player] = (jumpTokens[player] or 0) + 1 -- the next life re-applies on spawn
	end
end

function Movement.resetWorld(_reason: string)
	-- Movement effects are per player (attributes and jump power); a world reset leaves them alone.
end

return Movement
