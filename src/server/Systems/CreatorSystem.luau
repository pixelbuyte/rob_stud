--!strict
-- CREATOR MODE server hub (docs/blackline/CREATOR_MODE.md sections 2 and 3, owner decisions D2-D7).
-- The live-safe creator path (DevCommands stays Studio-only, D24). It owns:
--   * the two client remotes CreatorToggle(toggleId, on) and CreatorAction(actionId, a, b, c): every
--     call re-checks authorization (Permissions), the session policy, the rate limits, the argument
--     schema and the cooldowns before anything happens;
--   * routing: toggles and actions go to the handler modules in src/server/Creator (Movement,
--     Targeting, Domain, BuildingCut, HandCombat, Equip, Creatures, QuickTests) through the handler
--     API (init / start / onToggle / onAction / clearPlayer / resetWorld). A handler that is missing or
--     fails to load is marked unavailable; its toggles and actions answer "Not available yet";
--   * ENABLE ALL / DISABLE ALL and the master switch ("CreatorMode": off runs DISABLE ALL);
--   * attribute replication (CreatorAuthorized, CreatorMode, Creator_<ToggleId>, Creator_TestSession,
--     Creator_RewardsOff); the server never reads its own state back from attributes;
--   * the session policy and the reward Gate (src/server/Creator/Gate.luau): Studio / Private matches
--     become test sessions for everyone ("TEST SESSION - NO REWARDS"), Public creators lose only their
--     own rewards for the rest of the server session;
--   * the policy helpers handed to handlers in `ctx` (canAffect, validateTarget, losClear, damage, ...);
--   * an audit log (printed, plus a bounded in-memory ring);
--   * cleanup on respawn (CharacterRemoving), leave (PlayerRemoving) and world reset.
--
-- API
--   CreatorSystem.init() / start()
--   CreatorSystem.isOn(player, toggleId): boolean   CreatorMode and that toggle, from server state
--   CreatorSystem.auditLog(): { AuditEntry }        a copy, newest last
-- Handlers never require this module (no cycles); they get everything through `ctx`.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local CreatorConfig = require(Shared.CreatorConfig)
local CreatorCatalog = require(Shared.CreatorCatalog)
local Signal = require(Shared.Util.Signal)
local Validate = require(Shared.Util.Validate)
local TeamUtil = require(Shared.Util.TeamUtil)
local State = require(Shared.State)
local Permissions = require(script.Parent.Permissions)
local Gate = require(script.Parent.Parent.Creator.Gate)
local WeaponSystem = require(script.Parent.WeaponSystem)
local StatusSystem = require(script.Parent.StatusSystem)
local BotSystem = require(script.Parent.BotSystem)
local MapSystem = require(script.Parent.MapSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local MatchSystem = require(script.Parent.MatchSystem)
local Environment = require(script.Parent.Parent.Environment.Environment)

export type SessionKind = "Studio" | "Private" | "Public"
export type ClearReason = "Disabled" | "DisableAll" | "Respawn" | "Leaving" | "ClearEffects"
export type ResetReason = "MatchEnd" | "Setup" | "Start" | "Restore"
export type Target = {
	model: Model,
	root: BasePart,
	humanoid: Humanoid,
	player: Player?, -- owner when it is a player character
	team: string?, -- "Teal" | "Amber" | nil
	isBot: boolean, -- parent == MapSystem.bots
	isDummy: boolean, -- parent == MapSystem.dummies
	name: string,
}
export type CreatorContext = {
	Config: any,
	Catalog: any,
	Gate: any,
	Weapon: any,
	Status: any,
	Bots: any,
	Map: any,
	Teams: any,
	Match: any,
	Environment: any,
	Net: any,

	now: () -> number,
	sessionKind: () -> SessionKind,
	isOn: (player: Player, toggleId: string) -> boolean,
	creatorBody: (player: Player) -> (Model?, BasePart?, Humanoid?, BasePart?),
	combatants: () -> { Target },
	targetOf: (value: any) -> Target?,
	isEnemy: (creator: Player, model: Model) -> boolean,
	canAffect: (creator: Player, model: Model) -> boolean,
	validateTarget: (creator: Player, value: any, maxRange: number, needLos: boolean) -> (Target?, string?),
	losClear: (from: Vector3, to: Vector3, ignore: { Instance }?) -> boolean,
	damage: (creator: Player, model: Model, amount: number, sourceId: string, from: Vector3?) -> boolean,
	knock: (model: Model, velocity: Vector3) -> (),
	fx: (kind: string, ...any) -> (),
	fxTo: (player: Player, kind: string, ...any) -> (),
	notice: (player: Player, text: string, kind: string?) -> (),
	audit: (player: Player?, what: string, detail: string?) -> (),
	cooldownReady: (player: Player, key: string, seconds: number) -> boolean,
	resetCooldowns: (player: Player) -> (),
	runFolder: (name: string) -> Folder,
	clearEffects: (player: Player) -> (),
	CharacterSpawned: any, -- Signal (player, character, humanoid), creators with CreatorMode only
}
export type Handler = {
	init: (ctx: CreatorContext) -> (),
	start: ((ctx: CreatorContext) -> ())?,
	onToggle: (player: Player, toggleId: string, on: boolean) -> (),
	onAction: (player: Player, actionId: string, a: any, b: any, c: any) -> (boolean, string?),
	clearPlayer: ((player: Player, reason: ClearReason) -> ())?,
	resetWorld: ((reason: ResetReason) -> ())?,
}
export type AuditKind = "toggle" | "action" | "denied" | "error" | "info"
export type AuditEntry = {
	t: number,
	userId: number,
	name: string,
	kind: AuditKind,
	id: string,
	ok: boolean,
	detail: string?,
	count: number?, -- identical consecutive entries are folded into one (hand shots at 12/s)
}

local CreatorSystem = {}

local REMOTE = CreatorConfig.Remote
local NOTICES = CreatorConfig.Notices
local TARGET = CreatorConfig.Target
local AUDIT = CreatorConfig.Audit
local MASTER: string = CreatorConfig.MasterToggle
local ALL: string = CreatorConfig.AllToggle
local TOGGLE_IDS: { string } = CreatorConfig.ToggleIds
local ACTION_IDS: { string } = CreatorConfig.ActionIds
local COOLDOWNS: { [string]: number } = CreatorConfig.Cooldowns :: any
local ACTION_REQUIRES: { [string]: string } = CreatorConfig.ActionRequires :: any
local SETTING_ACTIONS: { [string]: boolean } = CreatorConfig.SettingActions :: any

local DAMAGE_PREFIX = "creator_" -- ctx.damage sources; the Targeting damage modifier keys bypass on it
local ACTION_KEY = "@" -- generic per-action cooldown keys ("@Freeze"), separate from handler sub-keys
local EPSILON = 1e-3
local AUDIT_TEXT_MAX = 200

-- Routing tables (section 3.4).
local HANDLERS = { "Movement", "Targeting", "Domain", "BuildingCut", "HandCombat", "Equip", "Creatures", "QuickTests" }
local TOGGLE_OWNER: { [string]: string } = {
	Fly = "Movement",
	SuperSpeed = "Movement",
	SuperJump = "Movement",
	Dodge = "Movement",
	NoCooldowns = "Movement",
	OneShot = "Targeting",
	Goggles = "Targeting",
	Betrayal = "Targeting",
	Shielded = "Targeting",
	Domain = "Domain",
	OverloadBurst = "Domain",
	BuildingSlash = "BuildingCut",
	HandCombat = "HandCombat",
}
local ACTION_OWNER: { [string]: string } = {
	Freeze = "Targeting",
	Detonate = "Targeting",
	Track = "Targeting",
	SetFreezeSeconds = "Targeting",
	DomainCast = "Domain",
	Burst = "Domain",
	Slash = "BuildingCut",
	Restore = "BuildingCut",
	Punch = "HandCombat",
	HandShot = "HandCombat",
	Dodge = "Movement",
	SetSpeed = "Movement",
	EquipNow = "Equip",
	SpawnCreature = "Creatures",
	ClearCreatures = "Creatures",
	QuickReset = "QuickTests",
	QuickHeal = "QuickTests",
	SpawnDummy = "QuickTests",
	ClearEffects = "QuickTests",
	Recharge = "QuickTests",
}

-- Argument schema per action (section 2.4). "?" = optional; a slot not listed must be nil.
type ArgKind = "model" | "vec" | "dir" | "num" | "int" | "str"
type ArgSlot = { kind: ArgKind, optional: boolean }
local SCHEMA_SOURCE: { [string]: { string } } = {
	Freeze = { "model", "int?" },
	Detonate = { "model" },
	Track = { "model" },
	DomainCast = {},
	Slash = { "vec", "dir", "num?" }, -- origin, look, blade roll (radians, CreatorConfig.Slash.Angles)
	Burst = {},
	Punch = { "dir", "int" },
	HandShot = { "vec", "dir" },
	Dodge = { "dir" },
	EquipNow = { "str", "str" },
	Restore = {},
	QuickReset = {},
	QuickHeal = {},
	SpawnDummy = {},
	ClearEffects = {},
	Recharge = {},
	SpawnCreature = { "str" },
	ClearCreatures = {},
	SetSpeed = { "num" },
	SetFreezeSeconds = { "int" },
}
local SCHEMA: { [string]: { ArgSlot } } = {}
for actionId, source in SCHEMA_SOURCE do
	local slots: { ArgSlot } = {}
	for _, text in source do
		local optional = string.sub(text, -1) == "?"
		local kind = if optional then string.sub(text, 1, -2) else text
		table.insert(slots, { kind = kind :: ArgKind, optional = optional })
	end
	SCHEMA[actionId] = slots
end

local TOGGLE_SET: { [string]: boolean } = {}
for _, id in TOGGLE_IDS do
	TOGGLE_SET[id] = true
end
local ACTION_SET: { [string]: boolean } = {}
for _, id in ACTION_IDS do
	ACTION_SET[id] = true
end

----------------------------------------------------------------------------------------------------
-- State

type PlayerState = {
	mode: boolean,
	toggles: { [string]: boolean },
	connections: { RBXScriptConnection },
}
type Throttle = {
	toggleWindow: number,
	toggleCount: number,
	actionWindow: number,
	actionCount: number,
	deniedAt: number,
	noticeAt: number,
}

local states: { [Player]: PlayerState } = {}
local throttles: { [Player]: Throttle } = {}
local cooldowns: { [Player]: { [string]: number } } = {}
local publicNoticed: { [number]: boolean } = {} -- UserIds told about the public reward block (once per server)
local handlers: { [string]: Handler } = {}
local runFolders: { [string]: Folder } = {}
local auditEntries: { AuditEntry } = {}
local sessionKind: SessionKind = "Public"
local ctx: CreatorContext
local fxRemote: RemoteEvent
local noticeRemote: RemoteEvent

----------------------------------------------------------------------------------------------------
-- Audit

local function clip(text: string?, max: number): string?
	if text == nil then
		return nil
	end
	return string.sub(text, 1, max)
end

-- A printable id for any remote value (strings are clipped and stripped of odd characters).
local function safeId(value: any): string
	if typeof(value) == "string" then
		local clipped = string.sub(value, 1, REMOTE.MaxIdLength)
		return (string.gsub(clipped, "[^%w_%-]", "?"))
	end
	return "<" .. typeof(value) .. ">"
end

local function record(player: Player?, kind: AuditKind, id: string, ok: boolean, detail: string?)
	local userId = if player then player.UserId else 0
	local name = if player then player.Name else "server"
	local text = clip(detail, AUDIT_TEXT_MAX)
	local newest = auditEntries[#auditEntries]
	if newest and newest.userId == userId and newest.kind == kind and newest.id == id and newest.ok == ok and newest.detail == text then
		newest.count = (newest.count or 1) + 1
		newest.t = workspace:GetServerTimeNow()
		return
	end
	table.insert(auditEntries, {
		t = workspace:GetServerTimeNow(),
		userId = userId,
		name = name,
		kind = kind,
		id = id,
		ok = ok,
		detail = text,
	})
	while #auditEntries > AUDIT.MaxEntries do
		table.remove(auditEntries, 1)
	end
	if AUDIT.Print then
		print(string.format("[Creator] %s %s %s %s", name, kind, id, if ok then (if text then "ok " .. text else "ok") else (text or "refused")))
	end
end

local function throttleOf(player: Player): Throttle
	local th = throttles[player]
	if th == nil then
		th = { toggleWindow = 0, toggleCount = 0, actionWindow = 0, actionCount = 0, deniedAt = -math.huge, noticeAt = -math.huge }
		throttles[player] = th
	end
	return th :: Throttle
end

-- Refused calls from players who may be probing: logged at most once per DeniedLogSeconds each.
local function logDenied(player: Player, id: string, detail: string)
	local th = throttleOf(player)
	local t = os.clock()
	if t - th.deniedAt < REMOTE.DeniedLogSeconds then
		return
	end
	th.deniedAt = t
	record(player, "denied", id, false, detail)
end

----------------------------------------------------------------------------------------------------
-- Messages and FX

local function notice(player: Player, text: string, kind: string?)
	if typeof(player) ~= "Instance" or not player:IsA("Player") or player.Parent ~= Players or typeof(text) ~= "string" then
		return
	end
	local noticeKind = if typeof(kind) == "string" then kind else "Creator"
	if noticeKind == "CreatorError" then
		local th = throttleOf(player)
		local t = os.clock()
		if t - th.noticeAt < REMOTE.NoticeMinGapSeconds then
			return
		end
		th.noticeAt = t
	end
	noticeRemote:FireClient(player, noticeKind, text)
end

local function errorNotice(player: Player, text: string)
	notice(player, text, "CreatorError")
end

local function fx(kind: string, ...: any)
	fxRemote:FireAllClients(kind, ...)
end

local function fxTo(player: Player, kind: string, ...: any)
	if typeof(player) == "Instance" and player:IsA("Player") and player.Parent == Players then
		fxRemote:FireClient(player, kind, ...)
	end
end

----------------------------------------------------------------------------------------------------
-- Handlers

local function callHandler(name: string, method: string, ...: any): (boolean, any, any)
	local handler = handlers[name]
	if handler == nil then
		return false, "unavailable", nil
	end
	local fn = (handler :: any)[method]
	if typeof(fn) ~= "function" then
		return true, nil, nil
	end
	local ok, a, b = pcall(fn, ...)
	if not ok then
		warn(string.format("[Creator] %s.%s failed: %s", name, method, tostring(a)))
	end
	return ok, a, b
end

local function forEachHandler(method: string, ...: any)
	for _, name in HANDLERS do
		if handlers[name] then
			callHandler(name, method, ...)
		end
	end
end

-- Loads, checks and initializes every handler. Returns how many are available.
local function loadHandlers(): number
	local available = 0
	local folder = script.Parent.Parent:FindFirstChild("Creator")
	for _, name in HANDLERS do
		local module = if folder then folder:FindFirstChild(name) else nil
		if module == nil or not module:IsA("ModuleScript") then
			warn("[Creator] handler " .. name .. " is not installed; its toggles and actions answer 'Not available yet'")
			continue
		end
		local okRequire, loaded = pcall(require, module)
		if not okRequire or typeof(loaded) ~= "table" then
			warn("[Creator] handler " .. name .. " failed to load: " .. tostring(loaded))
			continue
		end
		local handler: any = loaded
		if typeof(handler.init) ~= "function" or typeof(handler.onToggle) ~= "function" or typeof(handler.onAction) ~= "function" then
			warn("[Creator] handler " .. name .. " is missing init / onToggle / onAction; skipped")
			continue
		end
		local okInit, initErr = pcall(handler.init, ctx)
		if not okInit then
			warn("[Creator] handler " .. name .. " init failed: " .. tostring(initErr))
			continue
		end
		handlers[name] = handler
		available += 1
	end
	-- The routing tables must cover the config ids exactly (a mismatch is a merge error).
	for _, id in TOGGLE_IDS do
		if TOGGLE_OWNER[id] == nil then
			warn("[Creator] toggle " .. id .. " has no owner handler")
		end
	end
	for _, id in ACTION_IDS do
		if ACTION_OWNER[id] == nil or SCHEMA[id] == nil or COOLDOWNS[id] == nil then
			warn("[Creator] action " .. id .. " is missing an owner, schema or cooldown")
		end
	end
	return available
end

----------------------------------------------------------------------------------------------------
-- Policy helpers (section 3.3; implemented exactly as specified)

local function now(): number
	return workspace:GetServerTimeNow()
end

local function sessionAllowed(): boolean
	return sessionKind ~= "Public" or CreatorConfig.AllowPublicServers == true
end

local function isOn(player: Player, toggleId: string): boolean
	local st = states[player]
	return st ~= nil and st.mode and st.toggles[toggleId] == true
end

local function creatorBody(player: Player): (Model?, BasePart?, Humanoid?, BasePart?)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return nil, nil, nil, nil
	end
	local character = player.Character
	if character == nil or not character:IsDescendantOf(workspace) then
		return nil, nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or humanoid.Health <= 0 or root == nil or not root:IsA("BasePart") then
		return nil, nil, nil, nil
	end
	local rootPart = root :: BasePart
	local head = character:FindFirstChild("Head")
	local headPart: BasePart = if head and head:IsA("BasePart") then head :: BasePart else rootPart
	return character, rootPart, humanoid, headPart
end

local function teamOfModel(model: Model): string?
	local owner = Players:GetPlayerFromCharacter(model)
	if owner then
		return TeamUtil.teamOf(owner)
	end
	local attr = model:GetAttribute("CrosswireTeam")
	if attr == "Teal" or attr == "Amber" then
		return attr
	end
	return nil
end

-- A Model (or any part inside one) resolved to a living combatant: a player character, a bot or a dummy.
local function targetOf(value: any): Target?
	if typeof(value) ~= "Instance" then
		return nil
	end
	local inst: Instance = value
	if not inst:IsDescendantOf(workspace) then
		return nil
	end
	local model: Model? = nil
	if inst:IsA("Model") and inst:FindFirstChildOfClass("Humanoid") then
		model = inst :: Model
	else
		model = TeamUtil.resolveCharacter(inst)
	end
	if model == nil then
		return nil
	end
	local found: Model = model
	local humanoid = found:FindFirstChildOfClass("Humanoid")
	local root = found:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or humanoid.Health <= 0 or root == nil or not root:IsA("BasePart") then
		return nil
	end
	local player = Players:GetPlayerFromCharacter(found)
	local isBot = MapSystem.bots ~= nil and found.Parent == MapSystem.bots
	local isDummy = MapSystem.dummies ~= nil and found.Parent == MapSystem.dummies
	if player == nil and not isBot and not isDummy then
		return nil -- dragons, creatures and other NPCs are not combatants
	end
	local name: string
	if player then
		name = player.DisplayName
	elseif isDummy and humanoid.DisplayName ~= "" then
		name = humanoid.DisplayName
	else
		name = found.Name
	end
	return {
		model = found,
		root = root :: BasePart,
		humanoid = humanoid,
		player = player,
		team = teamOfModel(found),
		isBot = isBot,
		isDummy = isDummy,
		name = name,
	}
end

local function combatants(): { Target }
	local list: { Target } = {}
	local seen: { [Model]: boolean } = {}
	local function add(model: Instance)
		local t = targetOf(model)
		if t and not seen[t.model] then
			seen[t.model] = true
			table.insert(list, t)
		end
	end
	for _, entry in MapSystem.combatants() do
		add(entry.model)
	end
	if MapSystem.dummies then
		for _, child in MapSystem.dummies:GetChildren() do
			if child:IsA("Model") then
				add(child)
			end
		end
	end
	return list
end

local function isEnemy(creator: Player, model: Model): boolean
	if typeof(creator) ~= "Instance" or not creator:IsA("Player") then
		return false
	end
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return false
	end
	local mine = TeamUtil.teamOf(creator)
	if mine == nil then
		-- A creator with no team (HQ) only fights Studio / creator dummies.
		return MapSystem.dummies ~= nil and model.Parent == MapSystem.dummies
	end
	local theirs = teamOfModel(model)
	return theirs ~= nil and theirs ~= mine
end

local function canAffect(creator: Player, model: Model): boolean
	if typeof(creator) ~= "Instance" or not creator:IsA("Player") then
		return false
	end
	local t = targetOf(model)
	if t == nil then
		return false
	end
	if t.model == creator.Character then
		return false
	end
	if not isEnemy(creator, t.model) then
		return false -- teammates are never affected (D3, D12)
	end
	if sessionKind == "Public" and Players:GetPlayerFromCharacter(t.model) ~= nil then
		return false -- public servers: creator powers only ever touch bots and dummies
	end
	return true
end

local function losClear(from: Vector3, to: Vector3, ignore: { Instance }?): boolean
	if not Validate.finiteVector3(from) or not Validate.finiteVector3(to) then
		return false
	end
	local delta = to - from
	if delta.Magnitude < EPSILON then
		return true
	end
	local params = MapSystem.geometryParams()
	if ignore and #ignore > 0 then
		local list = params.FilterDescendantsInstances
		for _, inst in ignore do
			if typeof(inst) == "Instance" then
				table.insert(list, inst)
			end
		end
		params.FilterDescendantsInstances = list
	end
	local hit = workspace:Raycast(from, delta, params)
	return hit == nil or (hit.Position - to).Magnitude <= TARGET.LosToleranceStuds
end

local function validateTarget(creator: Player, value: any, maxRange: number, needLos: boolean): (Target?, string?)
	local t = targetOf(value)
	if t == nil then
		return nil, NOTICES.NoTarget
	end
	local _, root, _, head = creatorBody(creator)
	if root == nil then
		return nil, NOTICES.NotAlive
	end
	local range = if Validate.finiteNumber(maxRange) and maxRange > 0 then maxRange else TARGET.MaxRangeStuds
	if (t.root.Position - root.Position).Magnitude > range then
		return nil, NOTICES.OutOfRange
	end
	if needLos then
		local eye = if head then head.Position else root.Position
		if not losClear(eye, t.root.Position, nil) then
			return nil, NOTICES.NoLineOfSight
		end
	end
	if not canAffect(creator, t.model) then
		return nil, NOTICES.Policy
	end
	return t, nil
end

-- Creator damage always goes through WeaponSystem.damage (team rules, live play, kill credit). The
-- "creator_" source prefix is what makes the Targeting damage modifier bypass downs and armor (D12).
local function damage(creator: Player, model: Model, amount: number, sourceId: string, from: Vector3?): boolean
	assert(
		typeof(sourceId) == "string" and string.sub(sourceId, 1, #DAMAGE_PREFIX) == DAMAGE_PREFIX,
		"[Creator] ctx.damage sourceId must start with " .. DAMAGE_PREFIX
	)
	if not canAffect(creator, model) then
		return false
	end
	-- A creator with no team (HQ) can only affect dummies (isEnemy), and WeaponSystem.damage refuses a
	-- teamless attacker: hurt the dummy through the uncredited hazard path instead (dummies only).
	if TeamUtil.teamOf(creator) == nil then
		if MapSystem.dummies == nil or model.Parent ~= MapSystem.dummies then
			return false
		end
		local origin: Vector3? = from
		if origin == nil then
			local _, root = creatorBody(creator)
			origin = if root then root.Position else model:GetPivot().Position
		end
		return WeaponSystem.hazardDamage(model, amount, sourceId, origin :: Vector3, nil)
	end
	return WeaponSystem.damage(creator, model, amount, sourceId, from)
end

local function knock(model: Model, velocity: Vector3)
	if typeof(model) ~= "Instance" or not model:IsA("Model") or not Validate.finiteVector3(velocity) then
		return
	end
	local owner = Players:GetPlayerFromCharacter(model)
	if owner then
		fxTo(owner, "Knock", velocity) -- players own their root: their client applies the push
		return
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") and not root.Anchored then
		root.AssemblyLinearVelocity += velocity
	end
end

local function cooldownTable(player: Player): { [string]: number }
	local t = cooldowns[player]
	if t == nil then
		t = {}
		cooldowns[player] = t
	end
	return t :: { [string]: number }
end

-- Consumes the cooldown `key` when it is ready. A use may arrive up to CooldownSlackSeconds early
-- (network jitter), but the next slot is always a full cooldown after the previous one, so the
-- sustained rate never exceeds 1 / seconds.
local function cooldownReady(player: Player, key: string, seconds: number): boolean
	if typeof(player) ~= "Instance" or not player:IsA("Player") or typeof(key) ~= "string" then
		return false
	end
	local duration = CreatorCatalog.effectiveCooldown(key, seconds, isOn(player, "NoCooldowns"))
	local slots = cooldownTable(player)
	local t = os.clock()
	local readyAt = slots[key] or -math.huge
	-- HandShot fires at its full rate, so jitter can bunch two rounds by a whole interval: allow one
	-- full interval of slack there (the next slot still comes a full interval later, so the sustained
	-- rate is unchanged; HandCombat's own limiter does the same).
	local slack = REMOTE.CooldownSlackSeconds
	if string.sub(key, -8) == "HandShot" then
		slack = math.max(slack, duration)
	end
	if t < readyAt - slack then
		return false
	end
	slots[key] = math.max(t, readyAt) + duration
	return true
end

local function resetCooldowns(player: Player)
	local t = cooldowns[player]
	if t then
		table.clear(t)
	end
end

local function runFolder(name: string): Folder
	local cached = runFolders[name]
	if cached and cached.Parent ~= nil then
		return cached
	end
	local runtime: Instance = MapSystem.runtime
	local existing = runtime:FindFirstChild(name)
	local folder: Folder
	if existing and existing:IsA("Folder") then
		folder = existing :: Folder
	else
		folder = Instance.new("Folder")
		folder.Name = name
		folder.Parent = runtime
	end
	runFolders[name] = folder
	return folder
end

local function clearEffects(player: Player)
	forEachHandler("clearPlayer", player, "ClearEffects")
end

local function handlerAudit(player: Player?, what: string, detail: string?)
	record(player, "info", safeId(what), true, detail)
end

----------------------------------------------------------------------------------------------------
-- Session policy and the reward gate (section 3.2)

local function setTestSession(on: boolean)
	for _, player in Players:GetPlayers() do
		player:SetAttribute("Creator_TestSession", on)
	end
end

-- A creator used a power: apply the session policy.
local function noteUse(player: Player)
	if player.Parent ~= Players then
		return
	end
	if sessionKind == "Public" then
		Gate.blockUser(player.UserId)
		Gate.markCreator(player, true)
		player:SetAttribute("Creator_RewardsOff", true)
		if not publicNoticed[player.UserId] then
			publicNoticed[player.UserId] = true
			notice(player, NOTICES.PublicCreator, "Creator")
			record(player, "info", "RewardsOff", true, "public session: this player's rewards are off")
		end
		return
	end
	Gate.markCreator(player, false)
	if MatchSystem.isRunning() and not Gate.matchIsTest() then
		Gate.setMatchTest(true)
		setTestSession(true)
		for _, other in Players:GetPlayers() do
			notice(other, NOTICES.TestSession, "CreatorTest")
		end
		record(player, "info", "TestSession", true, "this match pays no rewards")
	end
end

local function anyToggleOn(st: PlayerState): boolean
	for _, on in st.toggles do
		if on then
			return true
		end
	end
	return false
end

local function onMatchStarting(_matchIndex: any)
	Gate.resetMatch()
	setTestSession(false)
	for player, st in states do
		if st.mode and anyToggleOn(st) then
			noteUse(player)
		end
	end
end

local function onWorldReset(reason: any)
	local why: ResetReason = if reason == "MatchEnd" or reason == "Setup" or reason == "Start" or reason == "Restore"
		then reason
		else "MatchEnd"
	forEachHandler("resetWorld", why)
end

----------------------------------------------------------------------------------------------------
-- Toggles (section 2.2)

local function ensureState(player: Player): PlayerState
	local existing = states[player]
	if existing then
		return existing
	end
	local st: PlayerState = { mode = false, toggles = {}, connections = {} }
	states[player] = st
	player:SetAttribute("CreatorAuthorized", true)
	player:SetAttribute("CreatorMode", false)
	for _, id in TOGGLE_IDS do
		player:SetAttribute("Creator_" .. id, false)
	end
	if Gate.userBlocked(player.UserId) then
		player:SetAttribute("Creator_RewardsOff", true) -- sticky public block, kept across a rejoin
	end
	table.insert(
		st.connections,
		player.CharacterRemoving:Connect(function()
			forEachHandler("clearPlayer", player, "Respawn") -- toggles stay on
		end)
	)
	return st
end

-- Sets one toggle and tells its handler. Reverts when the handler errors. Returns ok, notice text.
local function applyToggle(player: Player, st: PlayerState, id: string, on: boolean): (boolean, string?)
	local previous = st.toggles[id] == true
	if previous == on then
		return true, nil
	end
	local ownerName = TOGGLE_OWNER[id]
	local handler = if ownerName then handlers[ownerName] else nil
	if handler == nil then
		if on then
			record(player, "toggle", id, false, "unavailable")
			return false, NOTICES.Unavailable
		end
		st.toggles[id] = false
		player:SetAttribute("Creator_" .. id, false)
		return true, nil
	end
	st.toggles[id] = on
	player:SetAttribute("Creator_" .. id, on)
	local ok, err = pcall(handler.onToggle, player, id, on)
	if not ok then
		st.toggles[id] = previous
		player:SetAttribute("Creator_" .. id, previous)
		record(player, "error", id, false, tostring(err))
		warn(string.format("[Creator] %s.onToggle(%s, %s) failed: %s", ownerName :: string, id, tostring(on), tostring(err)))
		return false, NOTICES.Failed
	end
	record(player, "toggle", id, true, if on then "on" else "off")
	return true, nil
end

local function disableAll(player: Player, st: PlayerState, reason: ClearReason)
	for index = #TOGGLE_IDS, 1, -1 do
		local id = TOGGLE_IDS[index]
		if st.toggles[id] then
			local ok = applyToggle(player, st, id, false)
			if not ok then
				-- DISABLE ALL always wins: the handler's clearPlayer below removes what is left.
				st.toggles[id] = false
				player:SetAttribute("Creator_" .. id, false)
			end
		end
	end
	forEachHandler("clearPlayer", player, reason)
end

local function enableAll(player: Player, st: PlayerState)
	local anyOn = false
	local refusal: string? = nil -- the first refusal text; one notice for the whole sweep
	for _, id in TOGGLE_IDS do
		local ok, err = applyToggle(player, st, id, true)
		if ok then
			anyOn = true
		elseif refusal == nil then
			refusal = err or NOTICES.Unavailable
		end
	end
	if anyOn then
		noteUse(player)
	end
	if refusal then
		errorNotice(player, refusal)
	end
end

local function setMaster(player: Player, st: PlayerState, on: boolean)
	if on then
		if st.mode then
			return
		end
		st.mode = true
		player:SetAttribute("CreatorMode", true)
		record(player, "toggle", MASTER, true, "on")
		-- Public: switching the console on already costs this player's rewards. Studio / Private: only a
		-- toggle or an action during a running match turns the match into a test.
		if sessionKind == "Public" then
			noteUse(player)
		end
		return
	end
	if not st.mode then
		return
	end
	disableAll(player, st, "DisableAll")
	st.mode = false
	player:SetAttribute("CreatorMode", false)
	record(player, "toggle", MASTER, true, "off")
end

local function onToggleRemote(player: Player, toggleId: any, on: any)
	if player.Parent ~= Players then
		return
	end
	-- 1. Types.
	if typeof(toggleId) ~= "string" or #toggleId == 0 or #toggleId > REMOTE.MaxIdLength or typeof(on) ~= "boolean" then
		logDenied(player, safeId(toggleId), "bad args")
		return
	end
	-- 2. Rate limit (silent).
	local th = throttleOf(player)
	local t = os.clock()
	if t - th.toggleWindow >= 1 then
		th.toggleWindow = t
		th.toggleCount = 0
	end
	th.toggleCount += 1
	if th.toggleCount > REMOTE.TogglesPerSecond then
		return
	end
	-- 3. Authorization, every call.
	if not Permissions.isAuthorized(player) then
		logDenied(player, safeId(toggleId), "not authorized")
		return
	end
	-- 4. Session gate.
	if not sessionAllowed() then
		errorNotice(player, NOTICES.NotAllowedHere)
		logDenied(player, toggleId, "public servers are off")
		return
	end
	local st = ensureState(player)
	-- 5. Known id.
	if toggleId == MASTER then
		setMaster(player, st, on)
		return
	end
	if toggleId ~= ALL and not TOGGLE_SET[toggleId] then
		logDenied(player, safeId(toggleId), "unknown toggle")
		return
	end
	-- 6. Master switch on.
	if not st.mode then
		errorNotice(player, NOTICES.NeedsMode)
		record(player, "toggle", toggleId, false, "creator mode is off")
		return
	end
	-- 7. Apply.
	if toggleId == ALL then
		if on then
			enableAll(player, st)
		else
			disableAll(player, st, "DisableAll")
		end
		return
	end
	local ok, err = applyToggle(player, st, toggleId, on)
	if not ok then
		if err then
			errorNotice(player, err)
		end
		return
	end
	if on then
		noteUse(player)
	end
end

----------------------------------------------------------------------------------------------------
-- Actions (section 2.4)

local function checkArg(kind: ArgKind, value: any): (boolean, any)
	if kind == "model" then
		if typeof(value) == "Instance" and value:IsA("Model") and value:IsDescendantOf(workspace) then
			return true, value
		end
	elseif kind == "vec" then
		if Validate.finiteVector3(value) then
			return true, value
		end
	elseif kind == "dir" then
		if Validate.finiteVector3(value) then
			local vector: Vector3 = value
			local magnitude = vector.Magnitude
			if magnitude >= REMOTE.DirectionMinMagnitude and magnitude <= REMOTE.DirectionMaxMagnitude then
				return true, vector.Unit
			end
		end
	elseif kind == "num" then
		if Validate.finiteNumber(value) then
			return true, value
		end
	elseif kind == "int" then
		if Validate.finiteNumber(value) and value == math.floor(value) then
			return true, value
		end
	elseif kind == "str" then
		if typeof(value) == "string" and #value > 0 and #value <= REMOTE.MaxIdLength then
			return true, value
		end
	end
	return false, nil
end

-- Validates a, b, c against the action's schema. Returns ok and the cleaned values (directions unitized).
local function checkArgs(actionId: string, a: any, b: any, c: any): (boolean, any, any, any)
	local slots = SCHEMA[actionId]
	if slots == nil then
		return false, nil, nil, nil
	end
	local given = { a, b, c }
	local cleaned: { any } = {}
	for index = 1, 3 do
		local slot = slots[index]
		local value = given[index]
		if slot == nil then
			if value ~= nil then
				return false, nil, nil, nil -- arguments outside the schema must be nil
			end
		elseif value == nil then
			if not slot.optional then
				return false, nil, nil, nil
			end
		else
			local ok, clean = checkArg(slot.kind, value)
			if not ok then
				return false, nil, nil, nil
			end
			cleaned[index] = clean
		end
	end
	return true, cleaned[1], cleaned[2], cleaned[3]
end

local function onActionRemote(player: Player, actionId: any, a: any, b: any, c: any)
	if player.Parent ~= Players then
		return
	end
	-- 1. A known action id.
	if typeof(actionId) ~= "string" or #actionId > REMOTE.MaxIdLength or not ACTION_SET[actionId] then
		logDenied(player, safeId(actionId), "bad args")
		return
	end
	-- 2. Rate limit (silent).
	local th = throttleOf(player)
	local t = os.clock()
	if t - th.actionWindow >= 1 then
		th.actionWindow = t
		th.actionCount = 0
	end
	th.actionCount += 1
	if th.actionCount > REMOTE.ActionsPerSecond then
		return
	end
	-- 3. Authorization, every call.
	if not Permissions.isAuthorized(player) then
		logDenied(player, actionId, "not authorized")
		return
	end
	-- 4. Session gate.
	if not sessionAllowed() then
		errorNotice(player, NOTICES.NotAllowedHere)
		logDenied(player, actionId, "public servers are off")
		return
	end
	local st = ensureState(player)
	-- 5. Master switch on.
	if not st.mode then
		errorNotice(player, NOTICES.NeedsMode)
		record(player, "action", actionId, false, "creator mode is off")
		return
	end
	-- 6. The toggle this action needs.
	local required = ACTION_REQUIRES[actionId]
	if required and st.toggles[required] ~= true then
		errorNotice(player, string.format(NOTICES.NeedsToggle, CreatorCatalog.toggleName(required)))
		record(player, "action", actionId, false, "needs " .. required)
		return
	end
	-- 7. Argument schema.
	local okArgs, ca, cb, cc = checkArgs(actionId, a, b, c)
	if not okArgs then
		logDenied(player, actionId, "bad args")
		return
	end
	local ownerName = ACTION_OWNER[actionId]
	local handler = if ownerName then handlers[ownerName] else nil
	if handler == nil then
		errorNotice(player, NOTICES.Unavailable)
		record(player, "action", actionId, false, "unavailable")
		return
	end
	-- 8. Per-action cooldown (silent).
	if not cooldownReady(player, ACTION_KEY .. actionId, COOLDOWNS[actionId] or 0) then
		return
	end
	local ok, result, err = pcall(handler.onAction, player, actionId, ca, cb, cc)
	if not ok then
		record(player, "error", actionId, false, tostring(result))
		warn(string.format("[Creator] %s.onAction(%s) failed: %s", ownerName :: string, actionId, tostring(result)))
		errorNotice(player, NOTICES.Failed)
		return
	end
	if result ~= true then
		local text = if typeof(err) == "string" and err ~= "" then err else nil
		record(player, "action", actionId, false, text or "refused")
		if text then
			errorNotice(player, text)
		end
		return
	end
	record(player, "action", actionId, true, nil)
	if not SETTING_ACTIONS[actionId] then
		noteUse(player)
	end
end

----------------------------------------------------------------------------------------------------
-- Players

local setupStarted: { [Player]: boolean } = {}

local function setupPlayer(player: Player)
	if player.Parent ~= Players or setupStarted[player] then
		return
	end
	setupStarted[player] = true
	-- Every player sees whether the running match is a test (and is told when they join one).
	local test = Gate.matchIsTest()
	player:SetAttribute("Creator_TestSession", test)
	if test then
		notice(player, NOTICES.TestSession, "CreatorTest")
	end
	local authorized = Permissions.whenResolved(player)
	if player.Parent ~= Players or not authorized then
		return
	end
	if not sessionAllowed() then
		return -- no launcher where the console could never work; remotes refuse anyway
	end
	ensureState(player)
	record(player, "info", "Authorized", true, sessionKind)
end

local function onPlayerRemoving(player: Player)
	local st = states[player]
	if st then
		disableAll(player, st, "Leaving")
		st.mode = false
		for _, connection in st.connections do
			connection:Disconnect()
		end
		states[player] = nil
	end
	throttles[player] = nil
	cooldowns[player] = nil
	setupStarted[player] = nil
end

----------------------------------------------------------------------------------------------------
-- Lifecycle

function CreatorSystem.isOn(player: Player, toggleId: string): boolean
	return isOn(player, toggleId)
end

function CreatorSystem.auditLog(): { AuditEntry }
	local copy: { AuditEntry } = {}
	for _, entry in auditEntries do
		table.insert(copy, table.clone(entry))
	end
	return copy
end

function CreatorSystem.init()
	sessionKind = Permissions.sessionKind()
	Gate.setSessionKind(sessionKind)
	fxRemote = Net.event("CreatorFx")
	noticeRemote = Net.event("FlowNotice")

	ctx = {
		Config = CreatorConfig,
		Catalog = CreatorCatalog,
		Gate = Gate,
		Weapon = WeaponSystem,
		Status = StatusSystem,
		Bots = BotSystem,
		Map = MapSystem,
		Teams = TeamSystem,
		Match = MatchSystem,
		Environment = Environment,
		Net = Net,

		now = now,
		sessionKind = function(): SessionKind
			return sessionKind
		end,
		isOn = isOn,
		creatorBody = creatorBody,
		combatants = combatants,
		targetOf = targetOf,
		isEnemy = isEnemy,
		canAffect = canAffect,
		validateTarget = validateTarget,
		losClear = losClear,
		damage = damage,
		knock = knock,
		fx = fx,
		fxTo = fxTo,
		notice = notice,
		audit = handlerAudit,
		cooldownReady = cooldownReady,
		resetCooldowns = resetCooldowns,
		runFolder = runFolder,
		clearEffects = clearEffects,
		CharacterSpawned = Signal.new(),
	}

	local available = loadHandlers()

	Net.event("CreatorToggle").OnServerEvent:Connect(onToggleRemote)
	Net.event("CreatorAction").OnServerEvent:Connect(onActionRemote)
	print(string.format("[Creator] ready: %s session, %d of %d handlers", sessionKind, available, #HANDLERS))
end

function CreatorSystem.start()
	Players.PlayerAdded:Connect(function(player: Player)
		task.spawn(setupPlayer, player)
	end)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	-- A slow group-rank lookup can resolve after setupPlayer stopped waiting: authorize them then.
	Permissions.Resolved:Connect(function(player: Player, authorized: boolean)
		if authorized == true and player.Parent == Players and sessionAllowed() then
			ensureState(player)
		end
	end)

	TeamSystem.CharacterSpawned:Connect(function(player: Player, character: Model, humanoid: Humanoid)
		local st = states[player]
		if st and st.mode then
			ctx.CharacterSpawned:Fire(player, character, humanoid)
		end
	end)

	-- MatchSystem.MatchStarting / WorldReset come from the domain package's MatchSystem hook. Until
	-- it lands, fall back to the match counter (State "MatchIndex") and the environment reset signal.
	local match: any = MatchSystem
	local matchStarting = match.MatchStarting
	if matchStarting ~= nil and typeof(matchStarting.Connect) == "function" then
		matchStarting:Connect(onMatchStarting)
	else
		warn("[Creator] MatchSystem.MatchStarting is missing; using State MatchIndex for the per-match reset")
		State.changed("MatchIndex", onMatchStarting)
	end
	local worldReset = match.WorldReset
	if worldReset ~= nil and typeof(worldReset.Connect) == "function" then
		worldReset:Connect(onWorldReset)
	else
		warn("[Creator] MatchSystem.WorldReset is missing; using Environment.Reset for world resets")
		local envReset: any = (Environment :: any).Reset
		if envReset ~= nil and typeof(envReset.Connect) == "function" then
			envReset:Connect(function()
				onWorldReset("MatchEnd")
			end)
		end
	end

	for _, name in HANDLERS do
		local handler = handlers[name]
		if handler and typeof(handler.start) == "function" then
			local ok, err = pcall(handler.start :: (CreatorContext) -> (), ctx)
			if not ok then
				warn("[Creator] handler " .. name .. " start failed: " .. tostring(err))
			end
		end
	end

	for _, player in Players:GetPlayers() do
		task.spawn(setupPlayer, player)
	end
end

return CreatorSystem
