--!strict
-- BLACKLINE oxygen and drowning (docs/blackline/SWIMMING.md). The server owns every breath: it
-- checks each combatant's head against Terrain water (shared/Util/Water, one ReadVoxels per head
-- every Config.Swim.ServerTickSeconds), drains and refills oxygen and deals the drowning damage.
-- Clients only draw the attributes below (SwimController / SwimHud).
--
-- Rules (every number in Config.Swim):
--   * combatants only (MapSystem.combatants(): deployed players on a team, and bots); anyone else,
--     the dead, and a player outside the match (FlowState other than "InMatch") breathe freely and
--     read full oxygen;
--   * head under Terrain water during live play: oxygen drains to empty over the player's air time,
--     OxygenTiers by the Player attribute Level (DataService): 14 s at level 1-9, 24 s at 10-19,
--     28 s from 20 by default; bots use the lowest tier. Oxygen is kept as a share (0..1), so a
--     level-up mid-dive keeps the same share and simply drains slower from then on;
--   * head above water, or no live play (pre-round, results): oxygen refills from empty to full
--     over RefillSeconds;
--   * empty and still under: DrownDamagePerSecond, dealt every DrownTickSeconds through
--     WeaponSystem.hazardDamage (source DamageSourceId, kill feed name
--     Config.Hazards.KillerNames.drowning), so spawn shields, live play, downs, eliminations and the
--     kill feed follow the normal rules and nobody gets kill credit. Never one big lethal hit;
--   * every spawn starts full (a new character is a new record), and so does leaving the match.
-- Bots use the same rules (they rarely go under: BotSystem paths avoid water through the
-- Config.Swim.BotWaterCost path cost, and an idle humanoid floats at the surface).
--
-- Attributes
--   Player     Oxygen      number 0..1 (two decimals; 1 = full)
--   character  Underwater  true while the head is under water (nil otherwise); players and bots,
--              so every client can draw bubbles on anyone underwater

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local State = require(Shared.State)
local Water = require(Shared.Util.Water)
local OxygenTiers = require(Shared.Util.OxygenTiers)
local MapSystem = require(script.Parent.MapSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)

local S = Config.Swim

local OXYGEN = "Oxygen"
local UNDERWATER = "Underwater"

type Breath = {
	model: Model,
	player: Player?,
	oxygen: number, -- 0..1
	underwater: boolean,
	drownClock: number, -- seconds at empty since the last drowning hit
}

local OxygenSystem = {}

local breaths: { [Model]: Breath } = {}

local function publish(player: Player, oxygen: number)
	local rounded = math.floor(math.clamp(oxygen, 0, 1) * 100 + 0.5) / 100
	if player:GetAttribute(OXYGEN) ~= rounded then
		player:SetAttribute(OXYGEN, rounded)
	end
end

local function setUnderwater(b: Breath, under: boolean)
	if b.underwater ~= under then
		b.underwater = under
		if b.model.Parent then
			b.model:SetAttribute(UNDERWATER, if under then true else nil)
		end
	end
end

local function fresh(model: Model, player: Player?): Breath
	local b: Breath = { model = model, player = player, oxygen = 1, underwater = false, drownClock = 0 }
	breaths[model] = b
	model:SetAttribute(UNDERWATER, nil)
	if player then
		publish(player, 1)
	end
	return b
end

-- A player counts only while deployed ("InMatch", or no FlowState in an old-style Studio test).
local function deployed(player: Player?): boolean
	if player == nil then
		return true
	end
	local flow = player:GetAttribute("FlowState")
	return flow == nil or flow == "InMatch"
end

local function step(dt: number)
	local live = State.isCombatLive()
	local seen: { [Model]: boolean } = {}
	local covered: { [Player]: boolean } = {}
	for _, c in MapSystem.combatants() do
		local model = c.model
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		local found = model:FindFirstChild("Head")
		if
			humanoid == nil
			or humanoid.Health <= 0
			or found == nil
			or not found:IsA("BasePart")
			or not deployed(c.player)
		then
			continue -- dropped below: breathes freely, reads full
		end
		local head = found :: BasePart
		seen[model] = true
		local player = c.player
		if player then
			covered[player] = true
		end
		local b = breaths[model] or fresh(model, player)
		local under = Water.isSubmerged(head.Position)
		setUnderwater(b, under)
		if under and live then
			local airSeconds = if player then OxygenTiers.secondsForPlayer(player) else OxygenTiers.baseSeconds()
			b.oxygen = math.max(0, b.oxygen - dt / math.max(airSeconds, 1))
			if b.oxygen <= 0 then
				b.drownClock += dt
				if b.drownClock >= S.DrownTickSeconds then
					b.drownClock -= S.DrownTickSeconds
					-- Origin straight above the head: the damage flash shows, no direction pip.
					local origin = head.Position + Vector3.new(0, S.DamageOriginLift, 0)
					WeaponSystem.hazardDamage(
						model,
						S.DrownDamagePerSecond * S.DrownTickSeconds,
						S.DamageSourceId,
						origin,
						nil
					)
				end
			end
		else
			b.drownClock = 0
			b.oxygen = math.min(1, b.oxygen + dt / S.RefillSeconds)
		end
		if player then
			publish(player, b.oxygen)
		end
	end
	-- Gone, dead, out of the match: forget the record (the next life starts full).
	for model, b in breaths do
		if not seen[model] then
			breaths[model] = nil
			setUnderwater(b, false)
			local player = b.player
			if player and not covered[player] and player.Parent == Players then
				publish(player, 1)
			end
		end
	end
end

-- Current oxygen 0..1 of a combatant model (1 when untracked). For dev commands and tests.
function OxygenSystem.oxygenOf(model: Model): number
	local b = breaths[model]
	return if b then b.oxygen else 1
end

function OxygenSystem.init()
	-- Every spawn starts with full lungs.
	TeamSystem.CharacterSpawned:Connect(function(player: Player, character: Model, _humanoid: Humanoid)
		fresh(character, player)
	end)
	Players.PlayerAdded:Connect(function(player: Player)
		publish(player, 1)
	end)
end

function OxygenSystem.start()
	for _, player in Players:GetPlayers() do
		if player:GetAttribute(OXYGEN) == nil then
			publish(player, 1)
		end
	end
	local last = os.clock()
	while true do
		task.wait(S.ServerTickSeconds)
		local now = os.clock()
		local dt = math.min(now - last, 1) -- a long server hitch never drains a whole breath at once
		last = now
		local ok, err = pcall(step, dt)
		if not ok then
			warn("[OxygenSystem] step failed: " .. tostring(err))
		end
	end
end

return OxygenSystem
