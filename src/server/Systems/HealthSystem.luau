--!strict
-- BLACKLINE health recovery and the Field Medkit heal (docs/blackline/HEALTH_PROGRESSION_SPEC.md
-- section 1). The server owns every HP change, the recovery clock, medkit charges and the heal;
-- clients only draw what the attributes below say.
--
-- Recovery (players and bots; MapSystem.combatants() covers both, bots live in MapSystem.bots):
--   * any drop in a tracked humanoid's health (shots, melee powers, hazards, anything) is a hit:
--     it stamps LastHitAt and restarts the Config.Health.RegenDelay clock;
--   * once the clock runs out the humanoid recovers Config.Health.RegenPerSecond up to MaxHealth;
--   * a dead humanoid (Health <= 0) is never healed, so recovery never revives anyone;
--   * recovery pauses while a medkit heal runs.
-- Roblox's default regeneration: an empty, disabled Script named "Health" is put in
-- StarterPlayer.StarterCharacterScripts (that replaces the default script for every new
-- character), and any "Health" script that still turns up in a character or bot is destroyed, so
-- two timers can never stack. (TeamSystem also strips it when Config.Match.DisableHealthRegen.)
--
-- Field Medkit (Gadgets def field_medkit): GadgetSystem validates the use request (rate, types,
-- equipped, alive, InMatch, live play) and calls HealthSystem.useMedkit, which also refuses a
-- dead or full-health character (the charge is kept), an empty charge count or a heal already
-- running. An accepted use spends one charge at once and restores up to healAmount over
-- healSeconds. Any damage stops the heal at once (the charge stays spent). It also ends at full
-- health, on death and when the character goes away. Every spawn resets the charges to the def's
-- `charges` (1) and starts with no heal and no recovery timer.
--
-- Attributes (server time where it is a time)
--   character  RegenActive  boolean, true while recovery is adding HP (false at full health)
--              LastHitAt    the last health drop
--              HealStart, HealUntil   the current / last medkit heal; HealUntil is pulled back to
--                           the stop time when the heal ends early
--              HealAmount   whole HP actually restored by the current / last heal (real HP: a
--                           medkit at 90 HP records 10)
--              HealBroken   when damage interrupted the heal
--   Player     MedkitCharges  charges left this life
-- API
--   HealthSystem.useMedkit(player, character): boolean
--   HealthSystem.isHealing(character): boolean
--   Signal HealthSystem.MedkitHealed(player: Player, amount: number)   real HP restored, fired per
--          step while a heal runs (StatsSystem adds it to M_Healed)
--   Signal HealthSystem.HealEnded(player: Player, character: Model, interrupted: boolean)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterPlayer = game:GetService("StarterPlayer")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Signal = require(Shared.Util.Signal)
local Gadgets = require(Shared.Weapons.Gadgets)
local MapSystem = require(script.Parent.MapSystem)
local TeamSystem = require(script.Parent.TeamSystem)

local HealthSystem = {}
HealthSystem.MedkitHealed = Signal.new() -- (player: Player, amount: number)
HealthSystem.HealEnded = Signal.new() -- (player: Player, character: Model, interrupted: boolean)

local H = Config.Health
local REGEN_DELAY: number = H.RegenDelay
local REGEN_RATE: number = H.RegenPerSecond
local TICK: number = H.TickSeconds
local FULL_EPSILON: number = H.FullEpsilon

local REGEN_ACTIVE = "RegenActive"
local LAST_HIT_AT = "LastHitAt"
local DROP_EPSILON = 0.01 -- smaller changes are float noise, not a hit

type Heal = {
	startedAt: number,
	endsAt: number,
	seconds: number,
	total: number, -- HP the full heal would restore
	applied: number, -- planned HP handed out so far (total * elapsed share)
	restored: number, -- HP actually gained (capped by MaxHealth)
	shown: number, -- the HealAmount last published
}

type Tracked = {
	model: Model,
	humanoid: Humanoid,
	player: Player?,
	lastHealth: number,
	lastHitAt: number,
	regen: boolean,
	heal: Heal?,
	connections: { RBXScriptConnection },
}

local tracked: { [Model]: Tracked } = {}
local accumulated = 0

local function now(): number
	return workspace:GetServerTimeNow()
end

local function medkitDef(): Gadgets.Def?
	return Gadgets.get(Gadgets.MEDKIT_ID)
end

-- Roblox's default regeneration script (or our blank stand-in copied from StarterCharacterScripts).
-- Deferred: destroying an instance while it is being parented warns.
local function stripHealthScript(child: Instance)
	if child.Name == "Health" and child:IsA("BaseScript") then
		task.defer(function()
			if child.Parent then
				child:Destroy()
			end
		end)
	end
end

local function replaceDefaultHealthScript()
	local folder = StarterPlayer:FindFirstChildOfClass("StarterCharacterScripts")
	if folder == nil or folder:FindFirstChild("Health") then
		return -- something already replaces the default (it is stripped from each character anyway)
	end
	local blank = Instance.new("Script")
	blank.Name = "Health"
	blank.Enabled = false
	blank.Parent = folder
end

local function setRegen(t: Tracked, on: boolean)
	if t.regen ~= on then
		t.regen = on
		t.model:SetAttribute(REGEN_ACTIVE, on)
	end
end

local function endHeal(t: Tracked, interrupted: boolean)
	local heal = t.heal
	if heal == nil then
		return
	end
	t.heal = nil
	local at = now()
	local model = t.model
	if heal.endsAt > at then
		model:SetAttribute(Gadgets.HEAL_UNTIL, at)
	end
	model:SetAttribute(Gadgets.HEAL_AMOUNT, math.floor(heal.restored + 0.001))
	if interrupted then
		model:SetAttribute(Gadgets.HEAL_BROKEN, at)
	end
	local player = t.player
	if player then
		HealthSystem.HealEnded:Fire(player, model, interrupted)
	end
end

local function onHit(t: Tracked)
	local at = now()
	t.lastHitAt = at
	t.model:SetAttribute(LAST_HIT_AT, at)
	setRegen(t, false)
	if t.heal then
		endHeal(t, true) -- any damage interrupts the heal; the charge stays spent
	end
end

-- Compares the current health with the last one seen. Called from HealthChanged and at the start
-- of every step, so a hit is caught whether property signals run immediately or deferred.
local function observe(t: Tracked)
	local health = t.humanoid.Health
	local dropped = health < t.lastHealth - DROP_EPSILON
	t.lastHealth = health
	if dropped then
		onHit(t)
	end
end

local function untrack(model: Model)
	local t = tracked[model]
	if t == nil then
		return
	end
	tracked[model] = nil
	for _, connection in t.connections do
		connection:Disconnect()
	end
	t.heal = nil
end

local function track(model: Model, humanoid: Humanoid, player: Player?)
	untrack(model)
	for _, child in model:GetChildren() do
		stripHealthScript(child)
	end
	local t: Tracked = {
		model = model,
		humanoid = humanoid,
		player = player,
		lastHealth = humanoid.Health,
		lastHitAt = -math.huge,
		regen = false,
		heal = nil,
		connections = {},
	}
	tracked[model] = t
	-- A fresh life: no recovery timer, no heal from the previous one.
	model:SetAttribute(REGEN_ACTIVE, false)
	model:SetAttribute(LAST_HIT_AT, nil)
	model:SetAttribute(Gadgets.HEAL_START, nil)
	model:SetAttribute(Gadgets.HEAL_UNTIL, nil)
	model:SetAttribute(Gadgets.HEAL_AMOUNT, nil)
	model:SetAttribute(Gadgets.HEAL_BROKEN, nil)
	table.insert(t.connections, humanoid.HealthChanged:Connect(function()
		if tracked[model] == t then
			observe(t)
		end
	end))
	table.insert(t.connections, humanoid.Died:Connect(function()
		if tracked[model] == t then
			setRegen(t, false)
			endHeal(t, true)
		end
	end))
	table.insert(t.connections, model.ChildAdded:Connect(stripHealthScript))
	table.insert(t.connections, model.AncestryChanged:Connect(function(_child: Instance, parent: Instance?)
		if parent == nil and tracked[model] == t then
			untrack(model)
		end
	end))
end

local function trackBot(child: Instance)
	if not child:IsA("Model") then
		return
	end
	local humanoid = child:FindFirstChildOfClass("Humanoid")
	if humanoid then
		track(child, humanoid, nil)
	end
end

local function resetCharges(player: Player)
	local def = medkitDef()
	player:SetAttribute(Gadgets.MEDKIT_CHARGES, if def then def.charges or 1 else 0)
end

local function stepHeal(t: Tracked, heal: Heal, at: number)
	local humanoid = t.humanoid
	local share = math.clamp((at - heal.startedAt) / heal.seconds, 0, 1)
	local target = heal.total * share
	local want = target - heal.applied
	heal.applied = target
	local before = humanoid.Health
	local maxHealth = humanoid.MaxHealth
	if want > 0 and before < maxHealth then
		humanoid.Health = math.min(maxHealth, before + want)
		local after = humanoid.Health
		t.lastHealth = after -- our own rise, not a hit
		local gained = after - before
		if gained > 0 then
			heal.restored += gained
			local shown = math.floor(heal.restored + 0.001)
			if shown ~= heal.shown then
				heal.shown = shown
				t.model:SetAttribute(Gadgets.HEAL_AMOUNT, shown)
			end
			local player = t.player
			if player then
				HealthSystem.MedkitHealed:Fire(player, gained)
			end
		end
	end
	if share >= 1 or humanoid.Health >= maxHealth then
		endHeal(t, false)
	end
end

local function stepRegen(t: Tracked, at: number, dt: number)
	local humanoid = t.humanoid
	local maxHealth = humanoid.MaxHealth
	local readyAt = t.lastHitAt + REGEN_DELAY
	-- No recovery while downed (ReviveSystem): only a teammate brings them back.
	local model = humanoid.Parent
	if at < readyAt or humanoid.Health >= maxHealth or (model and model:GetAttribute("Downed")) then
		setRegen(t, false)
		return
	end
	-- Only the time since the delay ran out counts on the first step.
	local seconds = math.min(dt, at - readyAt)
	local before = humanoid.Health
	humanoid.Health = math.min(maxHealth, before + REGEN_RATE * seconds)
	t.lastHealth = humanoid.Health -- our own rise, not a hit
	setRegen(t, humanoid.Health < maxHealth - 0.001)
end

local function step(dt: number)
	local at = now()
	-- Collect first: endHeal fires signals and handlers may (re)track models.
	local list: { Tracked } = {}
	for _, t in tracked do
		table.insert(list, t)
	end
	for _, t in list do
		if tracked[t.model] ~= t then
			continue
		end
		local humanoid = t.humanoid
		if humanoid.Parent ~= t.model then
			untrack(t.model)
			continue
		end
		observe(t)
		if humanoid.Health <= 0 then
			-- Eliminated: stays down until respawn. Nothing heals a dead humanoid.
			setRegen(t, false)
			endHeal(t, true)
			continue
		end
		local heal = t.heal
		if heal then
			setRegen(t, false) -- recovery pauses while the medkit heals
			stepHeal(t, heal, at)
		else
			stepRegen(t, at, dt)
		end
	end
end

-- Starts a medkit heal for `player`. GadgetSystem has already checked the request (rate, types,
-- equipped, alive, InMatch, live play). Returns false, keeping the charge, when the character is
-- not this player's live tracked character, is at full health, has no charge or already heals.
function HealthSystem.useMedkit(player: Player, character: Model): boolean
	local def = medkitDef()
	if def == nil or player.Character ~= character then
		return false
	end
	local t = tracked[character]
	if t == nil or t.player ~= player or t.heal ~= nil then
		return false
	end
	local humanoid = t.humanoid
	if humanoid.Parent ~= character or humanoid.Health <= 0 then
		return false
	end
	observe(t) -- a hit this very frame counts before the heal starts
	if humanoid.Health >= humanoid.MaxHealth - FULL_EPSILON then
		return false -- full health: nothing to heal, the charge is kept
	end
	local charges = Gadgets.medkitCharges(player)
	if charges < 1 then
		return false
	end
	player:SetAttribute(Gadgets.MEDKIT_CHARGES, charges - 1)
	local at = now()
	local seconds = math.max(def.healSeconds or 2, 0.05)
	t.heal = {
		startedAt = at,
		endsAt = at + seconds,
		seconds = seconds,
		total = math.max(def.healAmount or 25, 0),
		applied = 0,
		restored = 0,
		shown = 0,
	}
	setRegen(t, false)
	character:SetAttribute(Gadgets.HEAL_BROKEN, nil)
	character:SetAttribute(Gadgets.HEAL_AMOUNT, 0)
	character:SetAttribute(Gadgets.HEAL_START, at)
	character:SetAttribute(Gadgets.HEAL_UNTIL, at + seconds)
	return true
end

function HealthSystem.isHealing(character: Model): boolean
	local t = tracked[character]
	return t ~= nil and t.heal ~= nil
end

function HealthSystem.init()
	replaceDefaultHealthScript()
	TeamSystem.CharacterSpawned:Connect(function(player: Player, character: Model, humanoid: Humanoid)
		resetCharges(player)
		track(character, humanoid, player)
	end)
	MapSystem.bots.ChildAdded:Connect(trackBot)
	Players.PlayerAdded:Connect(resetCharges)
	RunService.Heartbeat:Connect(function(dt: number)
		accumulated += dt
		if accumulated >= TICK then
			local elapsed = accumulated
			accumulated = 0
			step(elapsed)
		end
	end)
end

function HealthSystem.start()
	-- Anything that already existed before init wired the signals.
	for _, player in Players:GetPlayers() do
		if player:GetAttribute(Gadgets.MEDKIT_CHARGES) == nil then
			resetCharges(player)
		end
		local character = player.Character
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		if character and humanoid and tracked[character] == nil then
			track(character, humanoid, player)
		end
	end
	for _, bot in MapSystem.bots:GetChildren() do
		if bot:IsA("Model") and tracked[bot] == nil then
			trackBot(bot)
		end
	end
end

return HealthSystem
