--!strict
-- BLACKLINE status effects on characters (players and bots). Server owned; clients only read the
-- attributes. Statuses:
--   Slowed   attributes SlowFactor (walk speed multiplier, 0.1..1) and SlowedUntil (server time)
--            on the character Model. The walk speed code multiplies by SlowFactor while
--            SlowedUntil is in the future (players: the client's walk speed code, read through
--            StatusController.speedFactor(); bots: BotSystem). Players can still move.
--   Frozen   [Creator] attribute FrozenUntil (server time) on the character Model, capped at
--            CreatorConfig.Freeze.MaxSeconds. The root is anchored (network ownership is handed back
--            on release), WalkSpeed and JumpPower are 0, WeaponSystem refuses a frozen shooter and
--            BotSystem skips a frozen bot's brain. Re-freezing keeps the later end.
--   Hasted   [Cinematic] attributes HasteFactor (walk speed multiplier, 1..1.5) and HastedUntil (server
--            time); the client walk speed code multiplies it in (StatusController.speedFactor()).
--            Frostfang's Moon Howl. Overlap: the stronger factor and the later end.
-- Overlapping slows keep the stronger factor and the later end.
-- Statuses clear on expiry, death, respawn (a new character starts clean), leaving the match
-- (FlowState other than InMatch), leaving the server, and when live play ends.
--
--   StatusSystem.apply(character, "Slowed", seconds, factor) -> boolean
--   StatusSystem.apply(character, "Frozen", seconds) -> boolean
--   StatusSystem.apply(character, "Hasted", seconds, factor) -> boolean   [Cinematic]
--   StatusSystem.clear(character, status?)        status nil clears every status
--   StatusSystem.clearAll()
--   StatusSystem.slowFactor(character) -> number  1 when not slowed
--   StatusSystem.isFrozen(character) -> boolean

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local State = require(Shared.State)
local Validate = require(Shared.Util.Validate)
local TeamSystem = require(script.Parent.TeamSystem)

export type Status = "Slowed" | "Frozen" | "Hasted"

local StatusSystem = {}

local MAX_SECONDS = 10
local MIN_FACTOR = 0.1
local MAX_HASTE = 1.5 -- [Cinematic] Hasted factor cap
local FROZEN_MAX = CreatorConfig.Freeze.MaxSeconds -- [Creator] its own cap (15 s), not MAX_SECONDS

-- [Creator] What a freeze changed, so the release puts it back exactly.
type FrozenRecord = {
	root: BasePart?,
	wasAnchored: boolean,
	owner: Player?, -- the root's network owner before the freeze (nil = the server)
	walkSpeed: number,
	jumpPower: number,
}

type Tracked = {
	token: number, -- Slowed expiry timer
	frozenToken: number, -- [Creator] Frozen expiry timer
	hasteToken: number, -- [Cinematic] Hasted expiry timer
	frozen: FrozenRecord?,
	died: RBXScriptConnection?,
	removed: RBXScriptConnection?,
}
local tracked: { [Model]: Tracked } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

local function untrack(character: Model)
	local entry = tracked[character]
	if entry then
		if entry.died then
			entry.died:Disconnect()
		end
		if entry.removed then
			entry.removed:Disconnect()
		end
		tracked[character] = nil
	end
end

local function clearSlow(character: Model)
	if character:GetAttribute("SlowFactor") ~= nil then
		character:SetAttribute("SlowFactor", nil)
	end
	if character:GetAttribute("SlowedUntil") ~= nil then
		character:SetAttribute("SlowedUntil", nil)
	end
end

local function clearHaste(character: Model)
	if character:GetAttribute("HasteFactor") ~= nil then
		character:SetAttribute("HasteFactor", nil)
	end
	if character:GetAttribute("HastedUntil") ~= nil then
		character:SetAttribute("HastedUntil", nil)
	end
end

-- [Creator] Ends a freeze: unanchors the root (when the freeze anchored it), hands physics back to
-- its owner (the player for a player character, else the recorded owner; nil = the server) and puts
-- WalkSpeed / JumpPower back unless something else changed them meanwhile.
local function releaseFrozen(character: Model, record: FrozenRecord?)
	if character:GetAttribute("FrozenUntil") ~= nil then
		character:SetAttribute("FrozenUntil", nil)
	end
	if record == nil then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		if humanoid.WalkSpeed == 0 then
			humanoid.WalkSpeed = record.walkSpeed
		end
		if humanoid.JumpPower == 0 then
			humanoid.JumpPower = record.jumpPower
		end
	end
	local root = record.root
	if root and root.Parent and not record.wasAnchored then
		root.Anchored = false
		local owner = Players:GetPlayerFromCharacter(character) or record.owner
		pcall(function()
			if owner and owner.Parent == Players then
				root:SetNetworkOwner(owner)
			else
				root:SetNetworkOwner(nil)
			end
		end)
	end
end

function StatusSystem.clear(character: Model, status: Status?)
	if typeof(character) ~= "Instance" or not character:IsA("Model") then
		return
	end
	local entry = tracked[character]
	if status == nil or status == "Slowed" then
		clearSlow(character)
		if entry then
			entry.token += 1
		end
	end
	if status == nil or status == "Hasted" then
		clearHaste(character)
		if entry then
			entry.hasteToken += 1
		end
	end
	if status == nil or status == "Frozen" then
		-- [Creator]
		local record = if entry then entry.frozen else nil
		if entry then
			entry.frozen = nil
			entry.frozenToken += 1
		end
		releaseFrozen(character, record)
	end
	-- Stop watching once nothing is active (a Slowed clear never ends a running freeze).
	if entry and entry.frozen == nil and character:GetAttribute("SlowedUntil") == nil and character:GetAttribute("HastedUntil") == nil then
		untrack(character)
	end
end

local function track(character: Model): Tracked
	local entry = tracked[character]
	if entry then
		return entry
	end
	local created: Tracked = { token = 0, frozenToken = 0, hasteToken = 0, frozen = nil, died = nil, removed = nil }
	tracked[character] = created
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		created.died = humanoid.Died:Connect(function()
			StatusSystem.clear(character)
		end)
	end
	created.removed = character.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			untrack(character)
		end
	end)
	return created
end

function StatusSystem.slowFactor(character: Model): number
	local factor = character:GetAttribute("SlowFactor")
	local untilAt = character:GetAttribute("SlowedUntil")
	if typeof(factor) == "number" and typeof(untilAt) == "number" and untilAt > now() then
		return math.clamp(factor, MIN_FACTOR, 1)
	end
	return 1
end

-- [Creator] True while the character's freeze runs (FrozenUntil in the future).
function StatusSystem.isFrozen(character: Model): boolean
	if typeof(character) ~= "Instance" or not character:IsA("Model") then
		return false
	end
	local untilAt = character:GetAttribute("FrozenUntil")
	return typeof(untilAt) == "number" and untilAt > now()
end

-- [Creator] Frozen: anchors the root and zeroes movement until FrozenUntil (capped at FROZEN_MAX).
local function applyFrozen(character: Model, humanoid: Humanoid, seconds: number): boolean
	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return false
	end
	local duration = math.min(seconds, FROZEN_MAX)
	local t = now()
	local endsAt = t + duration
	local previousEnd = character:GetAttribute("FrozenUntil")
	if typeof(previousEnd) == "number" and previousEnd > endsAt then
		endsAt = previousEnd -- overlap: the later end wins
	end
	local entry = track(character)
	if entry.frozen == nil then
		local owner: Player? = nil
		if not root.Anchored then
			local ok, current = pcall(function()
				return root:GetNetworkOwner()
			end)
			if ok and typeof(current) == "Instance" and current:IsA("Player") then
				owner = current
			end
		end
		entry.frozen = {
			root = root,
			wasAnchored = root.Anchored,
			owner = owner,
			walkSpeed = humanoid.WalkSpeed,
			jumpPower = humanoid.JumpPower,
		}
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		root.Anchored = true
		humanoid.WalkSpeed = 0
		humanoid.JumpPower = 0
	end
	character:SetAttribute("FrozenUntil", endsAt)
	entry.frozenToken += 1
	local token = entry.frozenToken
	task.delay(endsAt - t + 0.05, function()
		local live = tracked[character]
		if live == nil or live.frozenToken ~= token then
			return
		end
		local untilAt = character:GetAttribute("FrozenUntil")
		if typeof(untilAt) ~= "number" or untilAt <= now() then
			StatusSystem.clear(character, "Frozen")
		end
	end)
	return true
end

-- [Cinematic] Hasted: a walk speed bonus (HasteFactor, 1..MAX_HASTE) until HastedUntil.
local function applyHaste(character: Model, seconds: number, factor: number?): boolean
	if factor == nil or not Validate.finiteNumber(factor) or factor <= 1 then
		return false
	end
	local wanted = math.min(factor, MAX_HASTE)
	local t = now()
	local endsAt = t + math.min(seconds, MAX_SECONDS)
	local current = character:GetAttribute("HasteFactor")
	local previousEnd = character:GetAttribute("HastedUntil")
	if typeof(current) == "number" and typeof(previousEnd) == "number" and previousEnd > t then
		wanted = math.max(wanted, math.min(current, MAX_HASTE))
		endsAt = math.max(endsAt, previousEnd)
	end
	character:SetAttribute("HasteFactor", wanted)
	character:SetAttribute("HastedUntil", endsAt)
	local entry = track(character)
	entry.hasteToken += 1
	local token = entry.hasteToken
	task.delay(endsAt - t + 0.05, function()
		local live = tracked[character]
		if live == nil or live.hasteToken ~= token then
			return
		end
		local untilAt = character:GetAttribute("HastedUntil")
		if typeof(untilAt) ~= "number" or untilAt <= now() then
			StatusSystem.clear(character, "Hasted")
		end
	end)
	return true
end

-- Applies a status for `seconds`. Returns false for a bad request or a dead / missing character.
function StatusSystem.apply(character: Model, status: Status, seconds: number, factor: number?): boolean
	if typeof(character) ~= "Instance" or not character:IsA("Model") or character.Parent == nil then
		return false
	end
	if (status ~= "Slowed" and status ~= "Frozen" and status ~= "Hasted") or not Validate.finiteNumber(seconds) or seconds <= 0 then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return false
	end
	if status == "Frozen" then
		-- [Creator] Bellvine already anchors a held root and restores it on release; never stack both.
		if character:GetAttribute("BellvineHeld") then
			return false
		end
		return applyFrozen(character, humanoid, seconds)
	end
	if status == "Hasted" then
		return applyHaste(character, seconds, factor)
	end
	local wanted = if factor ~= nil and Validate.finiteNumber(factor) then math.clamp(factor, MIN_FACTOR, 1) else 0.8
	local duration = math.min(seconds, MAX_SECONDS)
	local t = now()
	local endsAt = t + duration
	-- Overlap: the stronger slow and the later end win.
	local current = StatusSystem.slowFactor(character)
	if current < 1 then
		wanted = math.min(wanted, current)
		local previousEnd = character:GetAttribute("SlowedUntil")
		if typeof(previousEnd) == "number" then
			endsAt = math.max(endsAt, previousEnd)
		end
	end
	character:SetAttribute("SlowFactor", wanted)
	character:SetAttribute("SlowedUntil", endsAt)

	local entry = track(character)
	entry.token += 1
	local token = entry.token
	task.delay(endsAt - t + 0.05, function()
		local live = tracked[character]
		if live == nil or live.token ~= token then
			return
		end
		local untilAt = character:GetAttribute("SlowedUntil")
		if typeof(untilAt) ~= "number" or untilAt <= now() then
			StatusSystem.clear(character, "Slowed")
		end
	end)
	return true
end

function StatusSystem.clearAll()
	local list: { Model } = {}
	for character in tracked do
		table.insert(list, character)
	end
	for _, character in list do
		StatusSystem.clear(character)
	end
end

function StatusSystem.init()
	TeamSystem.CharacterDied:Connect(function(_player: Player, character: Model)
		StatusSystem.clear(character)
	end)
	TeamSystem.CharacterSpawned:Connect(function(_player: Player, character: Model)
		StatusSystem.clear(character) -- a new life never starts slowed
	end)
	local function watch(player: Player)
		player:GetAttributeChangedSignal("FlowState"):Connect(function()
			local character = player.Character
			if player:GetAttribute("FlowState") ~= "InMatch" and character then
				StatusSystem.clear(character)
			end
		end)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		local character = player.Character
		if character then
			StatusSystem.clear(character)
		end
	end)
	-- Round over (post-match, pre-match, reset): nobody stays slowed.
	State.changed("Phase", function()
		if not State.isCombatLive() then
			StatusSystem.clearAll()
		end
	end)
end

return StatusSystem
