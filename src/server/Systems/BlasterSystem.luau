--!strict
-- Server-authoritative pulse blaster. The client plays aim, recoil, tracer and sound at
-- once and sends (seq, origin, direction, claimedPart?, claimedPos?). The server owns ammo,
-- reload, accepted fire timing, hit results, and switch activation.
--
-- Validation per shot: a raw event cap, payload types, finite vectors, unit-ish direction,
-- shooter alive and on a team, origin within MaxOriginOffset of the server head with a clear
-- head -> origin segment, not reloading, ammo left, a token-bucket fire rate (BurstTolerance
-- absorbs network stalls) and a long-run window cap so the sustained rate never exceeds
-- ShotsPerSecond.
--
-- Hit resolution: one server raycast from the validated origin against current match
-- geometry (teammates, cosmetics, runtime objects and dead bodies excluded). The first thing
-- it hits wins, so shutters, walls and switches block shots. If that ray misses a moving
-- enemy the client claims to have hit, the claim is accepted only when the claimed point lies
-- on the shot ray with nothing solid in front of it, nothing solid between it and the
-- target's server position, and the claimed part is within speed * ping + LagHitBase of it.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Types = require(Shared.Types)
local Validate = require(Shared.Util.Validate)
local Signal = require(Shared.Util.Signal)
local MapSystem = require(script.Parent.MapSystem)
local SwitchSystem = require(script.Parent.SwitchSystem)
local TeamSystem = require(script.Parent.TeamSystem)

type Weapon = {
	ammo: number,
	reloadEndsAt: number, -- os.clock(); 0 when not reloading
	reloadToken: number,
	tokens: number,
	tokenTime: number,
	recent: { number }, -- accepted shot times inside the rate window
	events: number, -- raw FireShot events in the current second
	eventsAt: number,
	ackSeq: number, -- highest client shot sequence processed (monotonic per player)
}

local BlasterSystem = {}
-- (shooterTeam: TeamName, shooterName: string, victimTeam: string) on every elimination by a blaster
BlasterSystem.Eliminated = Signal.new()

local weapons: { [Player]: Weapon } = {}

local function newWeapon(previous: Weapon?): Weapon
	return {
		ammo = Config.Blaster.MagazineSize,
		reloadEndsAt = 0,
		reloadToken = if previous then previous.reloadToken + 1 else 0,
		tokens = Config.Blaster.BurstTolerance,
		tokenTime = os.clock(),
		recent = {},
		events = if previous then previous.events else 0,
		eventsAt = if previous then previous.eventsAt else os.clock(),
		ackSeq = if previous then previous.ackSeq else 0,
	}
end

local function weaponOf(player: Player): Weapon
	local weapon = weapons[player]
	if weapon == nil then
		weapon = newWeapon(nil)
		weapons[player] = weapon
	end
	return weapon
end

local function sendAmmo(player: Player, weapon: Weapon)
	local remaining = math.max(0, weapon.reloadEndsAt - os.clock())
	Net.event("AmmoState"):FireClient(player, weapon.ammo, remaining, weapon.ackSeq)
end

local function startReload(player: Player, weapon: Weapon)
	if weapon.reloadEndsAt > os.clock() or weapon.ammo >= Config.Blaster.MagazineSize then
		return
	end
	weapon.reloadToken += 1
	local token = weapon.reloadToken
	weapon.reloadEndsAt = os.clock() + Config.Blaster.ReloadSeconds
	sendAmmo(player, weapon)
	task.delay(Config.Blaster.ReloadSeconds, function()
		if weapons[player] == weapon and weapon.reloadToken == token then
			weapon.ammo = Config.Blaster.MagazineSize
			weapon.reloadEndsAt = 0
			sendAmmo(player, weapon)
		end
	end)
end

local function aliveCharacter(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if character == nil then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local head = character:FindFirstChild("Head")
	if humanoid and humanoid.Health > 0 and head and head:IsA("BasePart") then
		return character, humanoid, head
	end
	return nil, nil, nil
end

-- Exclude teammates (no friendly blocking), cosmetics, runtime objects and the shooter.
local function shotParams(shooterTeam: Types.TeamName, shooterCharacter: Model): RaycastParams
	local exclude: { Instance } = { MapSystem.refs.cosmetic, MapSystem.runtime, shooterCharacter }
	if not Config.Blaster.FriendlyFire then
		for _, other in Players:GetPlayers() do
			if other.Character and TeamUtil.teamOf(other) == shooterTeam then
				table.insert(exclude, other.Character)
			end
		end
		for _, npcFolder in { MapSystem.dummies, MapSystem.bots } do
			for _, npc in npcFolder:GetChildren() do
				if npc:GetAttribute("CrosswireTeam") == shooterTeam then
					table.insert(exclude, npc)
				end
			end
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.IgnoreWater = true
	return params
end

type Resolution = {
	position: Vector3,
	instance: Instance?,
	character: Model?,
	victim: Player?,
	victimTeam: Types.TeamName?,
}

local function resolve(shooter: Player?, shooterTeam: Types.TeamName, shooterCharacter: Model, origin: Vector3, direction: Vector3, claimedPart: any, claimedPos: any): Resolution
	local range = Config.Blaster.Range
	local params = shotParams(shooterTeam, shooterCharacter)
	local result: RaycastResult? = nil
	-- Bodies of eliminated players never soak up shots: skip them and cast again.
	for _ = 1, 4 do
		result = workspace:Raycast(origin, direction * range, params)
		if result == nil then
			break
		end
		local model = TeamUtil.resolveCharacter(result.Instance)
		local humanoid = if model then model:FindFirstChildOfClass("Humanoid") else nil
		if model and humanoid and humanoid.Health <= 0 then
			params:AddToFilter(model)
		else
			break
		end
	end
	local resultDistance = if result then (result.Position - origin).Magnitude else range

	-- 1) The authoritative ray hit a character first.
	if result then
		local model, victim, victimTeam = TeamUtil.resolveCharacter(result.Instance)
		if model then
			return { position = result.Position, instance = result.Instance, character = model, victim = victim, victimTeam = victimTeam }
		end
	end

	-- 2) Lag-tolerant check of the client's claimed character hit.
	if typeof(claimedPart) == "Instance" and claimedPart:IsA("BasePart") and Validate.finiteVector3(claimedPos) then
		local model, victim, victimTeam = TeamUtil.resolveCharacter(claimedPart)
		local enemy = victimTeam ~= nil and (victimTeam ~= shooterTeam or Config.Blaster.FriendlyFire)
		if model and enemy then
			local humanoid = model:FindFirstChildOfClass("Humanoid")
			local root = model:FindFirstChild("HumanoidRootPart")
			local claimed = claimedPos :: Vector3
			local offRay, along = Validate.distanceToRay(origin, direction, claimed)
			if
				humanoid
				and humanoid.Health > 0
				and root
				and root:IsA("BasePart")
				and along > 0
				and along <= range
				and offRay <= Config.Blaster.ClaimRayTolerance
				and along <= resultDistance + 0.5 -- nothing solid in front of the claimed point
			then
				-- How far the target could have moved since the shooter saw it.
				local okPing, ping = pcall(function()
					return (shooter :: Player):GetNetworkPing()
				end)
				local latency = (if okPing and typeof(ping) == "number" then ping else 0.15) + 0.1
				local allowance = math.min(
					Config.Blaster.LagHitMax,
					root.AssemblyLinearVelocity.Magnitude * latency + Config.Blaster.LagHitBase
				) + (claimedPart :: BasePart).Size.Magnitude / 2
				local nearPart = ((claimedPart :: BasePart).Position - claimed).Magnitude <= allowance
				-- Cover between the claimed point and the target's real position voids the claim.
				local toTarget = root.Position - claimed
				local covered = toTarget.Magnitude > 0.05 and workspace:Raycast(claimed, toTarget, MapSystem.geometryParams()) ~= nil
				if nearPart and not covered then
					return { position = claimed, instance = claimedPart, character = model, victim = victim, victimTeam = victimTeam }
				end
			end
		end
	end

	-- 3) Geometry, a switch, or nothing.
	if result then
		return { position = result.Position, instance = result.Instance }
	end
	return { position = origin + direction * range }
end

-- shooter is nil for bots; shooterName is what the kill feed shows.
local function applyHit(shooter: Player?, shooterName: string, shooterTeam: Types.TeamName, origin: Vector3, hit: Resolution)
	local function confirm(kind: Types.HitKind)
		if shooter then
			Net.event("HitConfirm"):FireClient(shooter, kind)
		end
	end
	local character = hit.character
	if character then
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid == nil or humanoid.Health <= 0 then
			return
		end
		if hit.victimTeam == shooterTeam and not Config.Blaster.FriendlyFire then
			return
		end
		-- Players and bots only take damage during live play; Studio dummies always do (practice).
		if (hit.victim or character:GetAttribute("CrosswireBot")) and not State.isCombatLive() then
			return
		end
		if character:FindFirstChildOfClass("ForceField") then
			confirm("Shielded")
			return
		end
		humanoid:TakeDamage(Config.Blaster.Damage)
		local victim = hit.victim
		if victim then
			Net.event("Damaged"):FireClient(victim, origin)
		end
		if humanoid.Health <= 0 then
			confirm("Eliminated")
			local victimName = if victim then victim.DisplayName else character.Name
			Net.event("KillFeed"):FireAllClients(shooterName, shooterTeam, victimName, hit.victimTeam or "")
			BlasterSystem.Eliminated:Fire(shooterTeam, shooterName, hit.victimTeam or "")
		else
			confirm("Hit")
		end
		return
	end

	local instance = hit.instance
	if instance then
		local switchId = SwitchSystem.switchIdOf(instance)
		if switchId and SwitchSystem.tryActivate(switchId, shooter) then
			confirm("Switch")
		end
	end
end

local function broadcastShot(except: Player?, shooterInstance: Instance, origin: Vector3, hitPos: Vector3, team: Types.TeamName)
	local fx = Net.unreliable("ShotFx")
	for _, other in Players:GetPlayers() do
		if other ~= except then
			fx:FireClient(other, shooterInstance, origin, hitPos, team)
		end
	end
end

-- Bots fire through the same resolution and damage rules as players. The caller (BotSystem)
-- owns the bot's cadence, magazine and reload, using the same Config.Blaster numbers.
function BlasterSystem.npcFire(shooterModel: Model, shooterTeam: Types.TeamName, origin: Vector3, direction: Vector3): Instance?
	if not State.isCombatLive() or direction.Magnitude < 0.01 then
		return nil
	end
	local dir = direction.Unit
	local shield = shooterModel:FindFirstChildOfClass("ForceField")
	if shield then
		shield:Destroy()
	end
	local hit = resolve(nil, shooterTeam, shooterModel, origin, dir, nil, nil)
	applyHit(nil, shooterModel.Name, shooterTeam, origin, hit)
	broadcastShot(nil, shooterModel, origin, hit.position, shooterTeam)
	return hit.instance
end

-- Returns true when the shot was accepted (ammo spent).
local function processShot(player: Player, weapon: Weapon, origin: any, direction: any, claimedPart: any, claimedPos: any): boolean
	if not (Validate.finiteVector3(origin) and Validate.finiteVector3(direction)) then
		return false
	end
	local magnitude = (direction :: Vector3).Magnitude
	if magnitude < 0.5 or magnitude > 1.5 then
		return false
	end
	local dir = (direction :: Vector3) / magnitude
	local character, _, head = aliveCharacter(player)
	local shooterTeam = TeamUtil.teamOf(player)
	if not (character and head and shooterTeam) then
		return false
	end
	local offset = (origin :: Vector3) - head.Position
	if offset.Magnitude > Config.Blaster.MaxOriginOffset then
		return false
	end
	-- The origin may not sit on the far side of a wall or shutter from the head.
	if offset.Magnitude > 0.05 and workspace:Raycast(head.Position, offset, MapSystem.geometryParams()) then
		return false
	end

	local now = os.clock()
	if weapon.reloadEndsAt > now then
		return false
	end
	if weapon.ammo <= 0 then
		startReload(player, weapon)
		return false
	end
	weapon.tokens = math.min(Config.Blaster.BurstTolerance, weapon.tokens + (now - weapon.tokenTime) * Config.Blaster.ShotsPerSecond)
	weapon.tokenTime = now
	if weapon.tokens < 1 then
		return false
	end
	-- Long-run cap: bursts after a network stall are fine, a sustained faster rate is not.
	local window = Config.Blaster.RateWindowSeconds
	local recent = weapon.recent
	while #recent > 0 and now - recent[1] > window do
		table.remove(recent, 1)
	end
	if #recent >= Config.Blaster.ShotsPerSecond * (window + Config.Blaster.RateWindowSlack) then
		return false
	end
	table.insert(recent, now)
	weapon.tokens -= 1
	weapon.ammo -= 1

	-- Firing ends the spawn shield.
	local shield = character:FindFirstChildOfClass("ForceField")
	if shield then
		shield:Destroy()
	end

	local hit = resolve(player, shooterTeam, character, origin :: Vector3, dir, claimedPart, claimedPos)
	applyHit(player, player.DisplayName, shooterTeam, origin :: Vector3, hit)
	broadcastShot(player, player, origin :: Vector3, hit.position, shooterTeam)

	if weapon.ammo <= 0 then
		startReload(player, weapon)
	end
	return true
end

local function onFireShot(player: Player, seq: any, origin: any, direction: any, claimedPart: any, claimedPos: any)
	local weapon = weaponOf(player)
	local now = os.clock()
	if now - weapon.eventsAt >= 1 then
		weapon.eventsAt = now
		weapon.events = 0
	end
	weapon.events += 1
	if weapon.events > Config.Blaster.MaxEventsPerSecond or not Validate.finiteNumber(seq) then
		return -- flood or junk: no work, no reply
	end
	weapon.ackSeq = math.max(weapon.ackSeq, math.floor(seq))
	processShot(player, weapon, origin, direction, claimedPart, claimedPos)
	sendAmmo(player, weapon) -- acks rejected shots too, so the client's prediction settles
end

local function onReload(player: Player)
	local character = aliveCharacter(player)
	if character then
		startReload(player, weaponOf(player))
	end
end

function BlasterSystem.init()
	Net.event("FireShot").OnServerEvent:Connect(onFireShot)
	Net.event("Reload").OnServerEvent:Connect(onReload)
	TeamSystem.CharacterSpawned:Connect(function(player: Player)
		local weapon = newWeapon(weapons[player])
		weapons[player] = weapon
		sendAmmo(player, weapon)
	end)
	Players.PlayerRemoving:Connect(function(player)
		weapons[player] = nil
	end)
end

return BlasterSystem
