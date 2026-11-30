--!strict
-- BLACKLINE status effects on characters (players and bots). Server owned; clients only read the
-- attributes. Today there is one status:
--   Slowed   attributes SlowFactor (walk speed multiplier, 0.1..1) and SlowedUntil (server time)
--            on the character Model. The walk speed code multiplies by SlowFactor while
--            SlowedUntil is in the future (players: the client's walk speed code, read through
--            StatusController.speedFactor(); bots: BotSystem). Players can still move.
-- Overlapping slows keep the stronger factor and the later end.
-- Statuses clear on expiry, death, respawn (a new character starts clean), leaving the match
-- (FlowState other than InMatch), leaving the server, and when live play ends.
--
--   StatusSystem.apply(character, "Slowed", seconds, factor) -> boolean
--   StatusSystem.clear(character, status?)        status nil clears every status
--   StatusSystem.clearAll()
--   StatusSystem.slowFactor(character) -> number  1 when not slowed

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local State = require(Shared.State)
local Validate = require(Shared.Util.Validate)
local TeamSystem = require(script.Parent.TeamSystem)

export type Status = "Slowed"

local StatusSystem = {}

local MAX_SECONDS = 10
local MIN_FACTOR = 0.1

type Tracked = {
	token: number,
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

function StatusSystem.clear(character: Model, status: Status?)
	if typeof(character) ~= "Instance" or not character:IsA("Model") then
		return
	end
	if status == nil or status == "Slowed" then
		clearSlow(character)
	end
	local entry = tracked[character]
	if entry then
		entry.token += 1
	end
	untrack(character)
end

local function track(character: Model): Tracked
	local entry = tracked[character]
	if entry then
		return entry
	end
	local created: Tracked = { token = 0, died = nil, removed = nil }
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

-- Applies a status for `seconds`. Returns false for a bad request or a dead / missing character.
function StatusSystem.apply(character: Model, status: Status, seconds: number, factor: number?): boolean
	if typeof(character) ~= "Instance" or not character:IsA("Model") or character.Parent == nil then
		return false
	end
	if status ~= "Slowed" or not Validate.finiteNumber(seconds) or seconds <= 0 then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return false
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
