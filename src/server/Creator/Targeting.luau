--!strict
-- [Creator] Targeting handler (docs/blackline/CREATOR_MODE.md 3.6.2; owner decisions D10-D14). Loaded
-- by CreatorSystem, never by the server ORDER; it gets the CreatorContext and never requires
-- CreatorSystem.
--
-- Toggles (CreatorSystem has already checked authorization and set Creator_<id> before onToggle):
--   OneShot    the damage modifier makes any hit this creator lands on an affectable target lethal
--              (OneShot.Damage, bypassing rider armor and the revive down).
--   Goggles    attribute gate only (GogglesController draws the overlay and sends the actions).
--   Betrayal   bots of the other team(s) get Betrayed = true (BotSystem picks same-team targets, their
--              shots stop excluding teammates). Never bot.team / CrosswireTeam. Cleared once no
--              creator still has it on.
--   Shielded   the damage modifier cancels every WeaponSystem hit on this creator; CreatorFx shimmer.
-- Actions (generic checks and the Cooldowns.<id> wait already passed; every target is re-validated
-- here with ctx.validateTarget: alive combatant, range, line of sight, policy):
--   Freeze(model, seconds?)   StatusSystem "Frozen" for 8 / 12 / 15 s (Creator_FreezeSeconds default).
--   Detonate(model)           Detonate.ChargeSeconds glyph, then an energy burst: lethal to the target,
--                             splash to affectable combatants, props / pre-fractured walls woken.
--   Track(model)              CreatorTracked = now + Track.Seconds; a marker on the creator's client.
--   SetFreezeSeconds(n)       n in Freeze.Choices -> Creator_FreezeSeconds.
-- Damage modifier (WeaponSystem.setDamageModifier), first matching rule wins:
--   P. Public session: a CreatorMode player hitting another human                   -> 0
--   0. a Betrayed bot hitting a human of its own team the betrayal filter refuses -> 0 (policy)
--   1. the victim is a player with Shielded on                                    -> 0
--   2. the victim player's Creator_DodgeUntil is in the future                       -> 0
--      (Public sessions: 1 and 2 only cancel bot and hazard hits, never a human attacker's)
--   3. a CreatorMode attacker, weaponId "creator_*", canAffect                       -> damage, bypass
--   4. an attacker with OneShot on, canAffect                                        -> max(damage, OneShot.Damage), bypass
--   5. anything else                                                                 -> damage

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local TeamUtil = require(Shared.Util.TeamUtil)

-- The CreatorContext table built by CreatorSystem (section 3.3). Kept as `any` so this handler never
-- needs CreatorSystem's types.
type Ctx = any

local Targeting = {}

local TARGET = CreatorConfig.Target
local FREEZE = CreatorConfig.Freeze
local DETONATE = CreatorConfig.Detonate
local TRACK = CreatorConfig.Track
local ONESHOT = CreatorConfig.OneShot
local BETRAYAL = CreatorConfig.Betrayal
local NOTICES = CreatorConfig.Notices
local CREATOR_PREFIX = "creator_" -- ctx.damage source ids; the modifier gives them bypass (D12)

local ctx: Ctx = nil

-- Models this handler froze -> who froze them, plus the watcher that ends the record (and plays the
-- shatter) when the freeze ends for any reason (expiry, death, ClearEffects, phase end).
type FrozenEntry = { creator: Player, conns: { RBXScriptConnection } }
local frozenBy: { [Model]: FrozenEntry } = {}
-- Tracks this handler wrote: model -> { creator, until }.
type TrackEntry = { creator: Player, untilAt: number }
local trackedBy: { [Model]: TrackEntry } = {}
-- Creators with Betrayal on (server state; refreshed on toggles, respawns, leaving and new bots).
local betrayers: { [Player]: boolean } = {}
-- Detonations still charging, per creator, so DisableAll / Leaving / ClearEffects can cancel them.
type Pending = { cancelled: boolean }
local pendingBy: { [Player]: { [Pending]: boolean } } = {}

local function isChoice(value: any): boolean
	return typeof(value) == "number" and table.find(FREEZE.Choices, value) ~= nil
end

local function freezeSecondsOf(player: Player): number
	local value = player:GetAttribute("Creator_FreezeSeconds")
	if isChoice(value) then
		return value :: number
	end
	return FREEZE.DefaultSeconds
end

local function ensureFreezeDefault(player: Player)
	if not isChoice(player:GetAttribute("Creator_FreezeSeconds")) then
		player:SetAttribute("Creator_FreezeSeconds", FREEZE.DefaultSeconds)
	end
end

local function isPlayer(value: any): boolean
	return typeof(value) == "Instance" and value:IsA("Player")
end

---------------------------------------------------------------------------------------------------
-- Betrayal (D14)

-- True when `bot` should be Betrayed: some creator with Betrayal on is not on its team.
local function shouldBetray(bot: Instance): boolean
	if not bot:IsA("Model") then
		return false
	end
	local team = bot:GetAttribute("CrosswireTeam")
	for creator in betrayers do
		if creator.Parent == Players and ctx.isOn(creator, "Betrayal") and team ~= TeamUtil.teamOf(creator) then
			return true
		end
	end
	return false
end

local function applyBetrayal(bot: Instance)
	if not bot:IsA("Model") then
		return
	end
	local want = shouldBetray(bot)
	local has = bot:GetAttribute("Betrayed") == true
	if want and not has then
		bot:SetAttribute("Betrayed", true)
	elseif has and not want then
		bot:SetAttribute("Betrayed", nil)
	end
end

local function refreshBetrayal()
	local bots = ctx.Map.bots
	if bots == nil then
		return
	end
	-- Forget creators who left or turned it off (server state only).
	for creator in table.clone(betrayers) do
		if creator.Parent ~= Players or not ctx.isOn(creator, "Betrayal") then
			betrayers[creator] = nil
		end
	end
	for _, bot in bots:GetChildren() do
		applyBetrayal(bot)
	end
end

-- BotSystem.setBetrayalFilter: which same-team combatants a Betrayed bot may pick. Bots and dummies
-- always; humans only in Studio / private test sessions when Betrayal.AllowHumansInTestSessions.
local function betrayalFilter(_bot: Model, candidate: Model): boolean
	if Players:GetPlayerFromCharacter(candidate) == nil then
		return true
	end
	return ctx.sessionKind() ~= "Public" and BETRAYAL.AllowHumansInTestSessions == true
end

---------------------------------------------------------------------------------------------------
-- Damage modifier (D13)

local function modifier(attacker: Player?, victim: Model, damage: number, weaponId: string?, attackerModel: Model?): (number, boolean)
	if typeof(victim) ~= "Instance" or not victim:IsA("Model") then
		return damage, false
	end
	local owner = Players:GetPlayerFromCharacter(victim)
	local public = ctx.sessionKind() == "Public"
	local humanAttacker = attacker ~= nil and isPlayer(attacker)
	-- P. Public servers: a player in CreatorMode never hurts another human, with any weapon.
	if public and owner and humanAttacker and owner ~= attacker and (attacker :: Player):GetAttribute("CreatorMode") == true then
		return 0, false
	end
	-- 0. A Betrayed bot never hurts a human of its own team the policy keeps out (public servers).
	if owner and attacker == nil and typeof(attackerModel) == "Instance" and attackerModel:GetAttribute("Betrayed") == true then
		if attackerModel:GetAttribute("CrosswireTeam") == TeamUtil.teamOf(owner) and not betrayalFilter(attackerModel, victim) then
			return 0, false
		end
	end
	-- Public servers: Shielded and dodge i-frames only cancel bot and hazard hits, never a human's.
	if owner and not (public and humanAttacker) then
		-- 1. Shielded creator.
		if ctx.isOn(owner, "Shielded") then
			return 0, false
		end
		-- 2. Dodge i-frames (Movement writes Creator_DodgeUntil on the server).
		local dodgeUntil = owner:GetAttribute("Creator_DodgeUntil")
		if typeof(dodgeUntil) == "number" and dodgeUntil > ctx.now() then
			return 0, false
		end
	end
	if attacker == nil or not isPlayer(attacker) then
		return damage, false
	end
	-- 3. Creator powers (ctx.damage): lethal through armor and revive downs.
	if
		attacker:GetAttribute("CreatorMode") == true
		and typeof(weaponId) == "string"
		and string.sub(weaponId, 1, #CREATOR_PREFIX) == CREATOR_PREFIX
		and ctx.canAffect(attacker, victim)
	then
		return damage, true
	end
	-- 4. OneShot: whatever the creator hits once dies.
	if ctx.isOn(attacker, "OneShot") and ctx.canAffect(attacker, victim) then
		return math.max(damage, ONESHOT.Damage), true
	end
	-- 5.
	return damage, false
end

---------------------------------------------------------------------------------------------------
-- Freeze (D11)

local function forgetFrozen(model: Model, playShatter: boolean)
	local entry = frozenBy[model]
	if entry == nil then
		return
	end
	frozenBy[model] = nil
	for _, conn in entry.conns do
		conn:Disconnect()
	end
	if playShatter then
		ctx.fx("FreezeEnd", model)
	end
end

local function rememberFrozen(model: Model, creator: Player)
	local existing = frozenBy[model]
	if existing then
		existing.creator = creator -- the latest freeze owns it
		return
	end
	local entry: FrozenEntry = { creator = creator, conns = {} }
	frozenBy[model] = entry
	table.insert(
		entry.conns,
		model:GetAttributeChangedSignal("FrozenUntil"):Connect(function()
			local untilAt = model:GetAttribute("FrozenUntil")
			if typeof(untilAt) ~= "number" then
				forgetFrozen(model, true) -- the freeze ended (expiry, death, clear): shatter the shell
			end
		end)
	)
	table.insert(
		entry.conns,
		model.AncestryChanged:Connect(function(_, parent)
			if model.Parent == nil or parent == nil then
				forgetFrozen(model, false) -- the body is gone: nothing left to shatter
			end
		end)
	)
end

local function onFreeze(player: Player, a: any, b: any): (boolean, string?)
	local target, err = ctx.validateTarget(player, a, TARGET.MaxRangeStuds, true)
	if target == nil then
		return false, err or NOTICES.NoTarget
	end
	ensureFreezeDefault(player)
	local seconds = if isChoice(b) then b :: number else freezeSecondsOf(player)
	local model: Model = target.model
	if not ctx.Status.apply(model, "Frozen", seconds) then
		return false, NOTICES.NoTarget
	end
	rememberFrozen(model, player)
	local untilAt = model:GetAttribute("FrozenUntil")
	ctx.fx("FreezeShell", model, if typeof(untilAt) == "number" then untilAt else ctx.now() + seconds)
	return true, nil
end

---------------------------------------------------------------------------------------------------
-- Detonate (D12)

local function cancelPending(player: Player)
	local list = pendingBy[player]
	if list then
		for pending in list do
			pending.cancelled = true
		end
		pendingBy[player] = nil
	end
end

local function onDetonate(player: Player, a: any): (boolean, string?)
	local target, err = ctx.validateTarget(player, a, TARGET.MaxRangeStuds, true)
	if target == nil then
		return false, err or NOTICES.NoTarget
	end
	local model: Model = target.model
	local root: BasePart = target.root
	local pending: Pending = { cancelled = false }
	local list = pendingBy[player]
	if list == nil then
		list = {}
		pendingBy[player] = list
	end
	list[pending] = true
	ctx.fx("DetonateCharge", model, DETONATE.ChargeSeconds)
	task.delay(DETONATE.ChargeSeconds, function()
		local mine = pendingBy[player]
		if mine then
			mine[pending] = nil
			if next(mine) == nil then
				pendingBy[player] = nil
			end
		end
		if pending.cancelled then
			return
		end
		-- The burst plays where the target is now, or where its root last was (died or left).
		local position = root.Position
		local live = ctx.targetOf(model)
		if live then
			position = live.root.Position
		end
		if live and player.Parent == Players and ctx.canAffect(player, model) then
			ctx.damage(player, model, DETONATE.TargetDamage, "creator_detonate", position)
			for _, other in ctx.combatants() do
				if other.model ~= model and (other.root.Position - position).Magnitude <= DETONATE.SplashRadius and ctx.canAffect(player, other.model) then
					ctx.damage(player, other.model, DETONATE.SplashDamage, "creator_detonate_splash", position)
				end
			end
			-- Public servers skip the environment blast: a woken barrel's blast and fire reach humans
			-- through HazardDamageSystem (uncredited once the creator is unarmed or gone).
			local environment = if ctx.sessionKind() == "Public" then nil else ctx.Environment
			if environment and typeof(environment.applyExplosion) == "function" then
				local ok, failure = pcall(environment.applyExplosion, position, DETONATE.PropRadius, DETONATE.PropDamage, player)
				if not ok then
					ctx.audit(player, "error", "Detonate applyExplosion: " .. tostring(failure))
				end
			end
		end
		ctx.fx("DetonateBurst", position, DETONATE.SplashRadius)
	end)
	return true, nil
end

---------------------------------------------------------------------------------------------------
-- Track

local function clearTrack(model: Model)
	trackedBy[model] = nil
	if model:GetAttribute("CreatorTracked") ~= nil then
		model:SetAttribute("CreatorTracked", nil)
	end
end

local function onTrack(player: Player, a: any): (boolean, string?)
	local target, err = ctx.validateTarget(player, a, TARGET.MaxRangeStuds, true)
	if target == nil then
		return false, err or NOTICES.NoTarget
	end
	local model: Model = target.model
	local untilAt = ctx.now() + TRACK.Seconds
	model:SetAttribute("CreatorTracked", untilAt)
	trackedBy[model] = { creator = player, untilAt = untilAt }
	ctx.fxTo(player, "Track", model, untilAt)
	task.delay(TRACK.Seconds + 0.1, function()
		local entry = trackedBy[model]
		if entry and entry.untilAt == untilAt then
			clearTrack(model) -- expired, and nobody tracked it again since
		end
	end)
	return true, nil
end

local function onSetFreezeSeconds(player: Player, a: any): (boolean, string?)
	if not isChoice(a) then
		return false, nil
	end
	player:SetAttribute("Creator_FreezeSeconds", a)
	return true, nil
end

---------------------------------------------------------------------------------------------------
-- Handler API

function Targeting.init(context: Ctx)
	ctx = context
	ctx.Weapon.setDamageModifier(modifier)
	ctx.Bots.setBetrayalFilter(betrayalFilter)
	local bots = ctx.Map.bots
	if bots then
		-- A bot (re)spawns as a new model: give it the betrayal state the toggles ask for.
		bots.ChildAdded:Connect(function(child: Instance)
			if next(betrayers) ~= nil then
				applyBetrayal(child)
			end
		end)
	end
	-- Creators respawn: the shield shimmer follows the new body, and a team change re-targets betrayal.
	ctx.CharacterSpawned:Connect(function(player: Player, character: Model?, _humanoid: Humanoid?)
		if not isPlayer(player) then
			return
		end
		if ctx.isOn(player, "Shielded") and typeof(character) == "Instance" then
			ctx.fx("Shield", character, true)
		end
		if betrayers[player] then
			refreshBetrayal()
		end
	end)
end

function Targeting.onToggle(player: Player, toggleId: string, on: boolean)
	if toggleId == "Betrayal" then
		if on then
			betrayers[player] = true
		else
			betrayers[player] = nil
		end
		refreshBetrayal()
	elseif toggleId == "Shielded" then
		local character = ctx.creatorBody(player)
		if character then
			ctx.fx("Shield", character, on)
		end
	elseif toggleId == "Goggles" then
		if on then
			ensureFreezeDefault(player)
		end
	end
	-- OneShot is read by the damage modifier from the toggle itself: nothing else to do.
end

function Targeting.onAction(player: Player, actionId: string, a: any, b: any, _c: any): (boolean, string?)
	if actionId == "Freeze" then
		return onFreeze(player, a, b)
	elseif actionId == "Detonate" then
		return onDetonate(player, a)
	elseif actionId == "Track" then
		return onTrack(player, a)
	elseif actionId == "SetFreezeSeconds" then
		return onSetFreezeSeconds(player, a)
	end
	return false, nil
end

function Targeting.clearPlayer(player: Player, reason: string)
	if reason == "DisableAll" or reason == "Leaving" or reason == "ClearEffects" then
		cancelPending(player)
		-- Unfreeze what this creator froze; every client sees the shell shatter.
		local frozen: { Model } = {}
		for model, entry in frozenBy do
			if entry.creator == player then
				table.insert(frozen, model)
			end
		end
		for _, model in frozen do
			ctx.Status.clear(model, "Frozen")
			forgetFrozen(model, true) -- a no-op when the FrozenUntil watcher already did it
		end
		-- And the tracks they made.
		local tracks: { Model } = {}
		for model, entry in trackedBy do
			if entry.creator == player then
				table.insert(tracks, model)
			end
		end
		for _, model in tracks do
			clearTrack(model)
		end
	end
	-- DisableAll already turned Shielded off through onToggle; a leaving creator drops the shimmer.
	if reason == "Leaving" and ctx.isOn(player, "Shielded") then
		local character = player.Character
		if character then
			ctx.fx("Shield", character, false)
		end
	end
	-- Betrayal ends with its toggle (or the creator leaving); Respawn / ClearEffects keep it.
	if betrayers[player] and (reason == "Leaving" or not ctx.isOn(player, "Betrayal")) then
		betrayers[player] = nil
		refreshBetrayal()
	end
end

-- Clears CreatorTracked from every model that can carry it: bots, dummies and player characters.
local function sweepTracked()
	for _, folder in { ctx.Map.bots, ctx.Map.dummies } do
		if typeof(folder) == "Instance" then
			for _, child in folder:GetChildren() do
				if child:IsA("Model") and child:GetAttribute("CreatorTracked") ~= nil then
					child:SetAttribute("CreatorTracked", nil)
				end
			end
		end
	end
	for _, player in Players:GetPlayers() do
		local character = player.Character
		if character and character:GetAttribute("CreatorTracked") ~= nil then
			character:SetAttribute("CreatorTracked", nil)
		end
	end
end

function Targeting.resetWorld(_reason: string)
	-- Tracks end with the match. StatusSystem already clears Frozen when live play ends.
	local tracks: { Model } = {}
	for model in trackedBy do
		table.insert(tracks, model)
	end
	for _, model in tracks do
		clearTrack(model)
	end
	sweepTracked()
	for player in table.clone(pendingBy) do
		cancelPending(player)
	end
end

return Targeting
