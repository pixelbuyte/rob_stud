--!strict
-- PlayerData: the only module that touches DataStoreService. Owns per-player save sessions (claim with a session
-- lock, grants, autosave, release, BindToClose), the saved schema and its migration, and the EquipPaint remote.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local Net = require(Shared:WaitForChild("Net"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))

type ProfileData = RoundTypes.ProfileData
type RunGrant = RoundTypes.RunGrant
type SaveState = RoundTypes.SaveState
type Payload = { [string]: any }

-- Structural copy of RoundService.RoundAccess (GAME.md). RoundService requires this module for its types, so
-- requiring RoundService back would create a require cycle.
type RoundAccess = {
	getPhase: () -> RoundTypes.Phase,
	getRoundId: () -> number,
	isParticipant: (player: Player) -> boolean,
	credit: (player: Player, key: RoundTypes.CreditKey) -> (),
}

-- Only the Broadcaster methods this module calls.
type BroadcasterLike = {
	markDirty: (self: any) -> (),
	cueTo: (self: any, player: Player, name: RoundTypes.CueName, payload: Payload?) -> (),
}

type Paint = { id: string, label: string, unlockAt: number, themeKey: string }

export type GrantResult = {
	applied: boolean, -- false: this runKey was already granted; nothing changed
	bolts: number, -- view.bolts after the grant
	lifetimeBolts: number,
	unlocked: { string }, -- paint ids this grant unlocked, in unlock order
	saveState: SaveState,
}

export type PlayerDataDeps = {
	broadcaster: any, -- markDirty, cueTo
	round: RoundAccess, -- getPhase, for EquipPaint
	remotes: Net.Remotes?, -- nil: EquipPaint is not wired (tests)
	dataStoreService: any?, -- default game:GetService("DataStoreService")
	isStudio: boolean?, -- default RunService:IsStudio()
	bindToClose: boolean?, -- default true
}

-- Pending: Studio probe in flight. Store: DataStore usable. Memory: Studio without DataStore access.
-- None: GetDataStore failed outside Studio (every session NotSaving).
type StoreMode = "Pending" | "Store" | "Memory" | "None"

type ClaimOutcome = "Claimed" | "Locked" | "Unreadable" | "TooNew" | "Error"
type SaveOutcome = "Saved" | "TooNew" | "LockLost" | "Error"

-- One player's save session on this server. Server-only; never replicated.
type Session = {
	player: Player,
	userId: number,
	key: string,
	state: SaveState,
	base: ProfileData?, -- the last copy the store confirmed (nil until a claim succeeds; the default in Memory)
	pending: { RunGrant }, -- grants not yet confirmed by a save, in grant order
	view: ProfileData, -- what the player sees: base (or the default) + pending + this session's edits
	equipped: string?, -- the paint this session equipped, if any
	onboardingStep: number, -- highest onboarding step this session recorded
	claimInFlight: boolean,
	writing: boolean, -- a save is in flight (at most one per key)
	queued: boolean, -- a save was requested during a write; one more runs after it
	saveScheduled: boolean, -- a save is waiting for MinSaveGapSeconds
	lastWriteStart: number, -- os.clock() when the latest claim or save started
	lastAttemptEnd: number, -- os.clock() when the latest save ended
	stopWrites: boolean, -- a foreign lock or a newer schema was met: never write again
	releaseStarted: boolean,
	released: boolean,
	lastError: string?,
}

type PlayerDataFields = {
	Loaded: Signal.Signal<Player, SaveState>, -- when a session leaves Loading, and on a late load
	_broadcaster: BroadcasterLike,
	_round: RoundAccess,
	_dataStoreService: any,
	_isStudio: boolean,
	_storeName: string,
	_store: any?,
	_mode: StoreMode,
	_sessionId: string,
	_sessions: { [Player]: Session }, -- players in the server
	_releasing: { [number]: { Session } }, -- userId -> sessions whose release has not finished
	_carry: { [number]: { RunGrant } }, -- userId -> grants a finished release left unsaved, for the next session
	_lastEquip: { [Player]: number }, -- os.clock() of the last EquipPaint that passed the rate check
	_connections: { RBXScriptConnection },
	_warnedMemory: boolean,
	_closing: boolean,
	_alive: boolean,
}

local SAVE = GameConfig.Save
local ONBOARDING_STEP_COUNT = #GameConfig.Analytics.OnboardingSteps
local PROBE_KEY = "studio_probe" -- the only key ever read with GetAsync (Studio probe)
local WAIT_STEP = 0.1 -- poll step while waiting for a probe, a claim, a write or a release
local MAX_COPY_DEPTH = 16 -- stored values are shallow; deeper tables are dropped as damage
local MEMORY_WARNING = "[PlayerData] DataStore unavailable in Studio (turn on Studio access to API services to "
	.. "test saving); progress stays in memory"

local PAINTS: { Paint } = {}
local PAINT_BY_ID: { [string]: Paint } = {}
for _, entry in GameConfig.Paints do
	local paint: Paint = { id = entry.id, label = entry.label, unlockAt = entry.unlockAt, themeKey = entry.themeKey }
	table.insert(PAINTS, paint)
	PAINT_BY_ID[paint.id] = paint
end

local PlayerData = {}
PlayerData.__index = PlayerData

export type PlayerData = typeof(setmetatable({} :: PlayerDataFields, PlayerData))

-- Pure helpers -------------------------------------------------------------------------------------------

local function isCount(value: any): boolean
	return type(value) == "number"
		and value == value
		and value >= 0
		and value < math.huge
		and value == math.floor(value)
end

local function toCount(value: any): number
	return if isCount(value) then value else 0
end

-- Copy of a JSON-like value. Tables nested deeper than MAX_COPY_DEPTH are dropped.
local function deepCopy(value: any, depth: number): any
	if type(value) ~= "table" then
		return value
	end
	if depth >= MAX_COPY_DEPTH then
		return nil
	end
	local out = {}
	for key, item in value do
		out[key] = deepCopy(item, depth + 1)
	end
	return out
end

-- Wait before the next attempt after attempt `n` failed: RetryBaseSeconds * 2^(n - 1), capped.
local function backoff(n: number): number
	return math.min(SAVE.RetryBaseSeconds * 2 ^ (n - 1), SAVE.RetryMaxSeconds)
end

local function cleanRuns(raw: any): { string }
	local kept: { string } = {}
	if type(raw) ~= "table" then
		return kept
	end
	for index = 1, #raw do
		local runKey = raw[index]
		if type(runKey) == "string" then
			table.insert(kept, runKey)
		end
	end
	local extra = #kept - SAVE.GrantedRunsMax
	if extra > 0 then
		local newest: { string } = {}
		for index = extra + 1, #kept do
			table.insert(newest, kept[index])
		end
		return newest
	end
	return kept
end

local function cleanLock(raw: any): RoundTypes.SessionLock?
	if type(raw) ~= "table" then
		return nil
	end
	local jobId = raw.jobId
	local at = raw.at
	if type(jobId) ~= "string" or type(at) ~= "number" or at ~= at or math.abs(at) == math.huge then
		return nil
	end
	return { jobId = jobId, at = at }
end

-- Schema migrations: MIGRATIONS[v] turns a version v record into version v + 1. Schema 1 has one step.
local MIGRATIONS: { [number]: ({ [any]: any }) -> { [any]: any } } = {
	-- 0 -> 1: fill every missing field from the default (records written before versioning).
	[0] = function(data: { [any]: any }): { [any]: any }
		local defaults = (PlayerData.defaultProfile() :: any) :: { [any]: any }
		for key, value in defaults do
			if data[key] == nil then
				data[key] = value
			end
		end
		return data
	end,
}

function PlayerData.storeName(isStudio: boolean): string
	return if isStudio then SAVE.StudioStoreName else SAVE.StoreName
end

function PlayerData.keyFor(userId: number): string
	return SAVE.KeyPrefix .. tostring(userId)
end

-- A fresh default profile each call (never share one table between players).
function PlayerData.defaultProfile(): ProfileData
	return {
		version = SAVE.SchemaVersion,
		bolts = 0,
		lifetimeBolts = 0,
		equippedPaint = GameConfig.DefaultPaint,
		grantedRuns = {},
		funnel = { onboardingStep = 0 },
		stats = { runs = 0, rescues = 0, pods = 0 },
		lock = nil,
		updatedAt = 0,
	}
end

-- Pure. Reads any stored value into a schema-v1 profile (a new table; `raw` is never changed).
-- nil (a new player) gives the default. Returns nil plus "Unreadable" (not a table, or a version this code
-- cannot read) or "TooNew" (written by a newer schema); such a record must never be written by this server.
function PlayerData.normalize(raw: unknown): (ProfileData?, string?)
	if raw == nil then
		return PlayerData.defaultProfile(), nil
	end
	if type(raw) ~= "table" then
		return nil, "Unreadable"
	end
	local data: { [any]: any } = deepCopy(raw, 0)
	local version: any = data.version
	if version == nil then
		version = 0
	end
	if not isCount(version) then
		return nil, "Unreadable"
	end
	if version > SAVE.SchemaVersion then
		return nil, "TooNew"
	end
	while version < SAVE.SchemaVersion do
		local step = MIGRATIONS[version]
		if not step then
			return nil, "Unreadable"
		end
		data = step(data)
		version += 1
		data.version = version
	end

	local bolts = toCount(data.bolts)
	data.bolts = bolts
	data.lifetimeBolts = math.max(toCount(data.lifetimeBolts), bolts)
	local paintId = data.equippedPaint
	data.equippedPaint = if type(paintId) == "string" and PAINT_BY_ID[paintId] ~= nil
		then paintId
		else GameConfig.DefaultPaint
	data.grantedRuns = cleanRuns(data.grantedRuns)
	local funnel: { [any]: any } = if type(data.funnel) == "table" then data.funnel else {}
	funnel.onboardingStep = math.clamp(toCount(funnel.onboardingStep), 0, ONBOARDING_STEP_COUNT)
	data.funnel = funnel
	local stats: { [any]: any } = if type(data.stats) == "table" then data.stats else {}
	stats.runs = toCount(stats.runs)
	stats.rescues = toCount(stats.rescues)
	stats.pods = toCount(stats.pods)
	data.stats = stats
	data.lock = cleanLock(data.lock)
	data.updatedAt = toCount(data.updatedAt)
	data.version = SAVE.SchemaVersion
	return (data :: any) :: ProfileData, nil
end

-- Mutates `data`. False (and no change) when grant.runKey is already in data.grantedRuns.
function PlayerData.applyGrant(data: ProfileData, grant: RunGrant): boolean
	if table.find(data.grantedRuns, grant.runKey) ~= nil then
		return false
	end
	local bolts = toCount(grant.bolts)
	data.bolts += bolts
	data.lifetimeBolts += bolts
	data.stats.runs += 1
	data.stats.pods += toCount(grant.pods)
	if grant.rescued then
		data.stats.rescues += 1
	end
	table.insert(data.grantedRuns, grant.runKey)
	while #data.grantedRuns > SAVE.GrantedRunsMax do
		table.remove(data.grantedRuns, 1)
	end
	return true
end

-- Unlocked paint ids in GameConfig.Paints order (the default paint is always first).
function PlayerData.unlockedPaints(lifetimeBolts: number): { string }
	local list: { string } = {}
	for _, paint in PAINTS do
		if lifetimeBolts >= paint.unlockAt then
			table.insert(list, paint.id)
		end
	end
	return list
end

function PlayerData.isUnlocked(paintId: string, lifetimeBolts: number): boolean
	local paint = PAINT_BY_ID[paintId]
	return paint ~= nil and lifetimeBolts >= paint.unlockAt
end

-- Session bookkeeping ------------------------------------------------------------------------------------

function PlayerData._setState(self: PlayerData, session: Session, state: SaveState)
	if session.state ~= state then
		session.state = state
		self._broadcaster:markDirty()
	end
end

function PlayerData._deny(self: PlayerData, player: Player, reason: string)
	self._broadcaster:cueTo(player, "Denied", { reason = reason })
end

-- The equipped paint as shown: the view's paint while it is unlocked, else the default.
function PlayerData._equippedOf(_self: PlayerData, session: Session): string
	local view = session.view
	if PlayerData.isUnlocked(view.equippedPaint, view.lifetimeBolts) then
		return view.equippedPaint
	end
	return GameConfig.DefaultPaint
end

-- view = base (or the default) + pending (merged by run key) + this session's onboarding step and equip.
function PlayerData._rebuildView(_self: PlayerData, session: Session)
	local base = session.base
	local view: ProfileData = if base then deepCopy(base, 0) else PlayerData.defaultProfile()
	for _, grant in session.pending do
		PlayerData.applyGrant(view, grant)
	end
	view.funnel.onboardingStep = math.max(view.funnel.onboardingStep, session.onboardingStep)
	local equipped = session.equipped
	if equipped ~= nil and PlayerData.isUnlocked(equipped, view.lifetimeBolts) then
		view.equippedPaint = equipped
	end
	if not PlayerData.isUnlocked(view.equippedPaint, view.lifetimeBolts) then
		view.equippedPaint = GameConfig.DefaultPaint
	end
	session.view = view
end

function PlayerData._hasPending(_self: PlayerData, session: Session, runKey: string): boolean
	for _, grant in session.pending do
		if grant.runKey == runKey then
			return true
		end
	end
	return false
end

-- A release that ends with grants still pending (its writes failed, the lock was lost, or the load never
-- succeeded) leaves them for this userId's next session on this server. Grant order is kept.
function PlayerData._keepCarry(self: PlayerData, session: Session)
	if #session.pending == 0 then
		return
	end
	local carry = self._carry[session.userId]
	if carry == nil then
		carry = {}
		self._carry[session.userId] = carry
	end
	for _, grant in session.pending do
		local seen = false
		for _, kept in carry do
			if kept.runKey == grant.runKey then
				seen = true
				break
			end
		end
		if not seen then
			table.insert(carry, grant)
		end
	end
end

-- The new session takes the carried grants once, ahead of its own (merged by run key). No double grant: the view
-- rebuild, the save transform and the post-save filter all skip a key the stored record already holds, so a
-- release write that committed but lost its reply grants nothing twice.
function PlayerData._takeCarry(self: PlayerData, session: Session)
	local carry = self._carry[session.userId]
	if carry == nil then
		return
	end
	self._carry[session.userId] = nil
	local merged: { RunGrant } = {}
	for _, grant in carry do
		if not self:_hasPending(session, grant.runKey) then
			table.insert(merged, grant)
		end
	end
	for _, grant in session.pending do
		table.insert(merged, grant)
	end
	session.pending = merged
	self:_rebuildView(session)
	self._broadcaster:markDirty()
end

function PlayerData._isReleasing(self: PlayerData, userId: number, except: Session): boolean
	local list = self._releasing[userId]
	if not list then
		return false
	end
	for _, other in list do
		if other ~= except and not other.released then
			return true
		end
	end
	return false
end

-- Load ---------------------------------------------------------------------------------------------------

function PlayerData._loadStopped(self: PlayerData, session: Session): boolean
	return not self._alive or self._closing or session.releaseStarted or session.player.Parent ~= Players
end

-- The load gave up (or the record cannot be written by this server): play on, never write.
function PlayerData._giveUp(self: PlayerData, session: Session, reason: string)
	warn(string.format("[PlayerData] could not load %s (%s); progress is not saving this session", session.key, reason))
	self:_setState(session, "NotSaving")
	self.Loaded:Fire(session.player, "NotSaving")
end

-- grantRun cues no unlocks before a base is known (its view counted this session only). A load that merges this
-- session's grants into the stored record cues each paint the merge unlocked: unlockAt in (storedLifetime,
-- view.lifetimeBolts]. Grants the record already holds are skipped by the merge, so they cue nothing.
function PlayerData._cueMergedUnlocks(self: PlayerData, session: Session, storedLifetime: number)
	local lifetime = session.view.lifetimeBolts
	for _, paint in PAINTS do
		if paint.unlockAt > storedLifetime and paint.unlockAt <= lifetime then
			self._broadcaster:cueTo(session.player, "Unlocked", { paintId = paint.id, label = paint.label })
		end
	end
end

-- A claim succeeded: `data` is the record as stored with this server's lock.
function PlayerData._onClaimed(self: PlayerData, session: Session, data: ProfileData)
	session.base = data
	if session.releaseStarted or not self._alive then
		-- The player left while the claim was in flight: the release thread writes once to clear the lock.
		session.state = "Ready"
		return
	end
	local storedLifetime = data.lifetimeBolts
	self:_rebuildView(session)
	session.state = "Ready"
	self._broadcaster:markDirty() -- the view changed even when the state did not (a late load)
	self.Loaded:Fire(session.player, "Ready")
	if #session.pending > 0 then
		self:_cueMergedUnlocks(session, storedLifetime)
		self:_requestSave(session)
	end
end

-- One claim: UpdateAsync that takes the session lock unless another server holds a fresh one.
-- The transform never yields and never touches the session (Roblox may run it more than once).
function PlayerData._claim(self: PlayerData, session: Session): ClaimOutcome
	local store = self._store
	if store == nil then
		return "Error"
	end
	local sessionId = self._sessionId
	local outcome: ClaimOutcome = "Error"
	local function transform(stored: unknown): ProfileData?
		outcome = "Error"
		local data, problem = PlayerData.normalize(stored)
		if not data then
			outcome = if problem == "TooNew" then "TooNew" else "Unreadable"
			return nil
		end
		local now = os.time()
		local lock = data.lock
		if lock and lock.jobId ~= sessionId and now - lock.at < SAVE.LockStaleSeconds then
			outcome = "Locked"
			return nil
		end
		data.lock = { jobId = sessionId, at = now }
		data.updatedAt = now
		outcome = "Claimed"
		return data
	end
	local started = os.clock()
	session.claimInFlight = true
	local ok, result = pcall(store.UpdateAsync, store, session.key, transform)
	session.claimInFlight = false
	if not ok then
		session.lastError = tostring(result)
		return "Error"
	end
	if outcome == "Claimed" then
		local data = PlayerData.normalize(result)
		if not data then
			-- The write happened but the reply is unreadable: the next attempt finds this server's own lock.
			session.lastError = "unreadable claim reply"
			return "Error"
		end
		session.lastWriteStart = started
		self:_onClaimed(session, data)
	end
	return outcome
end

-- The whole load: wait for an earlier release of this userId and for the Studio probe, then claim with
-- retries, then late loads. Runs on its own thread; a stop condition ends it at the next check.
function PlayerData._load(self: PlayerData, session: Session)
	while self:_isReleasing(session.userId, session) do
		task.wait(WAIT_STEP)
		if self:_loadStopped(session) then
			return
		end
	end
	if self:_loadStopped(session) then
		return -- the carry stays for the next session
	end
	self:_takeCarry(session)
	while self._mode == "Pending" do
		task.wait(WAIT_STEP)
		if self:_loadStopped(session) then
			return
		end
	end
	if self:_loadStopped(session) then
		return
	end

	if self._mode == "Memory" then
		local base = PlayerData.defaultProfile()
		local merged = #session.pending > 0
		for _, grant in session.pending do
			PlayerData.applyGrant(base, grant)
		end
		table.clear(session.pending)
		session.base = base
		self:_rebuildView(session)
		self:_setState(session, "Memory")
		self.Loaded:Fire(session.player, "Memory")
		if merged then
			self:_cueMergedUnlocks(session, 0)
		end
		return
	end
	if self._mode ~= "Store" then
		self:_setState(session, "NotSaving")
		self.Loaded:Fire(session.player, "NotSaving")
		return
	end

	for attempt = 1, SAVE.LoadAttempts do
		if attempt > 1 then
			task.wait(backoff(attempt - 1))
			if self:_loadStopped(session) then
				return
			end
		end
		local outcome = self:_claim(session)
		if outcome == "Claimed" then
			return
		elseif outcome == "Unreadable" or outcome == "TooNew" then
			self:_giveUp(session, outcome)
			return -- no late loads: this server must never write that record
		end
	end
	if self:_loadStopped(session) then
		return
	end
	self:_giveUp(session, session.lastError or "locked by another server")

	-- Late loads: a lock held by a server that died goes stale, and the store may come back.
	for _ = 1, SAVE.LateLoadAttempts do
		task.wait(SAVE.LateLoadSeconds)
		if self:_loadStopped(session) then
			return
		end
		local outcome = self:_claim(session)
		if outcome ~= "Locked" and outcome ~= "Error" then
			return
		end
	end
end

function PlayerData._startSession(self: PlayerData, player: Player)
	if not self._alive or player.Parent ~= Players or self._sessions[player] ~= nil then
		return
	end
	local session: Session = {
		player = player,
		userId = player.UserId,
		key = PlayerData.keyFor(player.UserId),
		state = "Loading",
		base = nil,
		pending = {},
		view = PlayerData.defaultProfile(),
		equipped = nil,
		onboardingStep = 0,
		claimInFlight = false,
		writing = false,
		queued = false,
		saveScheduled = false,
		lastWriteStart = -math.huge,
		lastAttemptEnd = -math.huge,
		stopWrites = false,
		releaseStarted = false,
		released = false,
		lastError = nil,
	}
	self._sessions[player] = session
	self._broadcaster:markDirty()
	if self._closing then
		self:_setState(session, "NotSaving") -- no new loads while the server shuts down
		return
	end
	task.spawn(function()
		local ok, err = pcall(function()
			self:_load(session)
		end)
		session.claimInFlight = false
		if not ok then
			warn("[PlayerData] load failed: " .. tostring(err))
			if session.state == "Loading" and not session.releaseStarted then
				self:_setState(session, "NotSaving")
				self.Loaded:Fire(player, "NotSaving")
			end
		end
	end)
end

-- Save ---------------------------------------------------------------------------------------------------

function PlayerData._canWrite(self: PlayerData, session: Session): boolean
	return self._alive
		and not self._closing
		and self._mode == "Store"
		and self._store ~= nil
		and not session.stopWrites
		and not session.releaseStarted
		and (session.state == "Ready" or session.state == "Retrying")
end

-- One save (UpdateAsync, up to SaveAttempts). `release` clears the lock. The caller makes sure no other
-- write is in flight. The transform works on the stored value only, never on the session.
function PlayerData._save(self: PlayerData, session: Session, release: boolean)
	local store = self._store
	if store == nil or session.stopWrites then
		return
	end
	session.writing = true
	session.lastWriteStart = os.clock()
	local batch: { RunGrant } = {}
	for index = 1, math.min(#session.pending, SAVE.GrantedRunsMax) do
		table.insert(batch, table.clone(session.pending[index]))
	end
	local viewStep = session.view.funnel.onboardingStep
	local equipped = session.equipped
	local sessionId = self._sessionId
	local outcome: SaveOutcome = "Error"
	local function transform(stored: unknown): ProfileData?
		outcome = "Error"
		local data = PlayerData.normalize(stored)
		if not data then
			outcome = "TooNew"
			return nil
		end
		local lock = data.lock
		if lock and lock.jobId ~= sessionId then
			outcome = "LockLost" -- another server owns this profile now
			return nil
		end
		for _, grant in batch do
			PlayerData.applyGrant(data, grant) -- skips a key already stored (a retried write)
		end
		data.funnel.onboardingStep = math.max(data.funnel.onboardingStep, viewStep)
		if equipped ~= nil and PlayerData.isUnlocked(equipped, data.lifetimeBolts) then
			data.equippedPaint = equipped
		end
		local now = os.time()
		data.lock = if release then nil else { jobId = sessionId, at = now }
		data.updatedAt = now
		data.version = SAVE.SchemaVersion
		outcome = "Saved"
		return data
	end

	local saved: ProfileData? = nil
	local refused = false
	local lastError = "unknown error"
	for attempt = 1, SAVE.SaveAttempts do
		local ok, result = pcall(store.UpdateAsync, store, session.key, transform)
		if ok and outcome == "Saved" then
			saved = PlayerData.normalize(result)
			if saved then
				break
			end
			lastError = "unreadable save reply"
		elseif ok and (outcome == "TooNew" or outcome == "LockLost") then
			refused = true
			break
		elseif not ok then
			lastError = tostring(result)
		end
		if attempt < SAVE.SaveAttempts then
			task.wait(backoff(attempt))
			if not self._alive then
				break
			end
		end
	end
	session.writing = false
	session.lastAttemptEnd = os.clock()

	if saved then
		session.base = saved
		local kept: { RunGrant } = {}
		for _, grant in session.pending do
			if table.find(saved.grantedRuns, grant.runKey) == nil then
				table.insert(kept, grant)
			end
		end
		session.pending = kept
		self:_rebuildView(session)
		session.state = "Ready"
		self._broadcaster:markDirty()
	elseif refused then
		session.stopWrites = true
		warn(string.format("[PlayerData] %s: %s; this server stops saving it", session.key, outcome))
		self:_setState(session, "NotSaving")
	else
		warn(string.format("[PlayerData] save failed for %s: %s", session.key, lastError))
		self:_setState(session, "Retrying")
	end
end

-- Runs one save, then one more if a request arrived during it.
function PlayerData._saveThenQueued(self: PlayerData, session: Session)
	local ok, err = pcall(function()
		self:_save(session, false)
	end)
	if not ok then
		session.writing = false
		warn("[PlayerData] save error: " .. tostring(err))
	end
	-- One write applies at most GrantedRunsMax grants: run again while an overflow is still pending.
	if session.queued or #session.pending > 0 and session.state == "Ready" then
		session.queued = false
		self:_requestSave(session)
	end
end

-- A save at max(now, lastWriteStart + MinSaveGapSeconds); at most one write per key at a time.
function PlayerData._requestSave(self: PlayerData, session: Session)
	if not self:_canWrite(session) then
		return
	end
	if session.writing then
		session.queued = true
		return
	end
	if session.saveScheduled then
		return
	end
	session.saveScheduled = true
	local delaySeconds = math.max(0, session.lastWriteStart + SAVE.MinSaveGapSeconds - os.clock())
	task.delay(delaySeconds, function()
		session.saveScheduled = false
		if not self:_canWrite(session) then
			return -- a release or close writes instead
		end
		if session.writing then
			session.queued = true
			return
		end
		self:_saveThenQueued(session)
	end)
end

function PlayerData._autosaveTick(self: PlayerData)
	if self._mode ~= "Store" then
		return
	end
	local service = self._dataStoreService
	local okBudget, budget =
		pcall(service.GetRequestBudgetForRequestType, service, Enum.DataStoreRequestType.UpdateAsync)
	if okBudget and type(budget) == "number" and budget < SAVE.MinAutosaveBudget then
		return -- keep the budget for joins, leaves and grants
	end
	local now = os.clock()
	for _, session in self._sessions do
		if session.writing or session.saveScheduled then
			continue
		end
		-- Ready: refresh the lock and flush edits every AutosaveSeconds. Retrying: try again after RetrySaveSeconds.
		local due = (session.state == "Ready" and now - session.lastWriteStart >= SAVE.AutosaveSeconds)
			or (session.state == "Retrying" and now - session.lastAttemptEnd >= SAVE.RetrySaveSeconds)
		if due then
			self:_requestSave(session)
		end
	end
end

-- Release ------------------------------------------------------------------------------------------------

-- The release body: wait for a claim in flight, then a write in flight, then one release save.
function PlayerData._runRelease(self: PlayerData, session: Session)
	while session.claimInFlight do
		task.wait(WAIT_STEP)
	end
	if session.state ~= "Ready" and session.state ~= "Retrying" then
		return -- Loading, NotSaving or Memory: drop without writing
	end
	while session.writing do
		task.wait(WAIT_STEP)
	end
	if self._mode ~= "Store" then
		return
	end
	-- One write applies at most GrantedRunsMax grants: flush an overflow first (keeping the lock), while it helps.
	while
		#session.pending > SAVE.GrantedRunsMax
		and (session.state == "Ready" or session.state == "Retrying")
		and not session.stopWrites
	do
		local before = #session.pending
		self:_save(session, false)
		if #session.pending >= before then
			break
		end
	end
	if session.state == "Ready" or session.state == "Retrying" then
		self:_save(session, true)
	end
end

-- One release per session; a second request is a no-op (callers wait with _waitReleased).
function PlayerData._beginRelease(self: PlayerData, session: Session)
	if session.releaseStarted then
		return
	end
	session.releaseStarted = true
	if self._sessions[session.player] == session then
		self._sessions[session.player] = nil
	end
	local list = self._releasing[session.userId]
	if not list then
		list = {}
		self._releasing[session.userId] = list
	end
	table.insert(list, session)
	self._broadcaster:markDirty()
	task.spawn(function()
		local ok, err = pcall(function()
			self:_runRelease(session)
		end)
		if not ok then
			warn("[PlayerData] release failed for " .. session.key .. ": " .. tostring(err))
		end
		session.writing = false
		self:_keepCarry(session) -- before `released`, so a session waiting for this release finds it
		session.released = true
		local current = self._releasing[session.userId]
		if current then
			local index = table.find(current, session)
			if index then
				table.remove(current, index)
			end
			if #current == 0 then
				self._releasing[session.userId] = nil
			end
		end
	end)
end

function PlayerData._onPlayerRemoving(self: PlayerData, player: Player)
	self._lastEquip[player] = nil
	local session = self._sessions[player]
	if session then
		self:_beginRelease(session)
	end
end

-- game:BindToClose: release every loaded (or loading, or claiming) session in parallel, wait within the budget.
function PlayerData._onClose(self: PlayerData)
	if not self._alive or self._closing then
		return
	end
	self._closing = true
	if self._mode == "Memory" then
		return
	end
	local waiting: { Session } = {}
	local live: { Session } = {}
	for _, session in self._sessions do
		table.insert(live, session)
	end
	for _, session in live do
		local state = session.state
		-- claimInFlight: a NotSaving session's late claim may land after close began; its release waits for the
		-- claim and writes once (clearing the lock it took, with its pending grants) only if the claim landed.
		if state == "Ready" or state == "Retrying" or state == "Loading" or session.claimInFlight then
			self:_beginRelease(session)
			table.insert(waiting, session)
		end
	end
	for _, list in self._releasing do
		for _, session in list do
			if table.find(waiting, session) == nil then
				table.insert(waiting, session)
			end
		end
	end
	local budget = if self._isStudio then SAVE.StudioCloseBudgetSeconds else SAVE.CloseBudgetSeconds
	local waited = 0
	while waited < budget do
		local done = true
		for _, session in waiting do
			if not session.released then
				done = false
				break
			end
		end
		if done then
			return
		end
		waited += task.wait(WAIT_STEP)
	end
	warn("[PlayerData] close budget used up before every save finished")
end

-- EquipPaint ---------------------------------------------------------------------------------------------

-- GAME.md "EquipPaint (remote)": rate, type, known, session, phase, unlocked, already equipped, apply.
function PlayerData._onEquipPaint(self: PlayerData, player: Player, rawPaintId: unknown)
	local now = os.clock()
	local last = self._lastEquip[player]
	if last ~= nil and now - last < GameConfig.EquipCooldown then
		return
	end
	self._lastEquip[player] = now
	if typeof(rawPaintId) ~= "string" then
		return
	end
	local paintId = rawPaintId :: string
	if #paintId == 0 or #paintId > GameConfig.MaxPaintIdLength then
		return
	end
	local paint = PAINT_BY_ID[paintId]
	if not paint then
		return
	end
	local session = self._sessions[player]
	if not session or session.state == "Loading" or session.releaseStarted then
		self:_deny(player, "Your progress is still loading")
		return
	end
	local phase = self._round.getPhase()
	if phase ~= "Dock" and phase ~= "Debrief" then
		self:_deny(player, "Change paint at the dock")
		return
	end
	if session.view.lifetimeBolts < paint.unlockAt then
		-- Without a base (NotSaving after a failed or refused load) the view counts this session only, so the
		-- saved record may own this paint: never call it locked.
		if session.base == nil then
			self:_deny(player, "Your progress did not load")
		else
			self:_deny(player, string.format("Locked: %d lifetime bolts", paint.unlockAt))
		end
		return
	end
	if self:_equippedOf(session) == paintId then
		return
	end
	session.view.equippedPaint = paintId
	session.equipped = paintId
	local base = session.base
	if session.state == "Memory" and base then
		base.equippedPaint = paintId
	end
	self._broadcaster:markDirty()
	self._broadcaster:cueTo(player, "PaintEquipped", { paintId = paintId, label = paint.label })
end

-- Public API ---------------------------------------------------------------------------------------------

function PlayerData.getSessionId(self: PlayerData): string
	return self._sessionId
end

function PlayerData.getState(self: PlayerData, player: Player): SaveState?
	local session = self._sessions[player]
	return if session then session.state else nil
end

function PlayerData.getEquippedPaint(self: PlayerData, player: Player): string
	local session = self._sessions[player]
	if not session then
		return GameConfig.DefaultPaint
	end
	return self:_equippedOf(session)
end

-- Never yields. nil: no session, or the session is releasing.
function PlayerData.grantRun(self: PlayerData, player: Player, grant: RunGrant): GrantResult?
	local session = self._sessions[player]
	if not session or session.releaseStarted then
		return nil
	end
	local view = session.view
	if table.find(view.grantedRuns, grant.runKey) ~= nil or self:_hasPending(session, grant.runKey) then
		return {
			applied = false,
			bolts = view.bolts,
			lifetimeBolts = view.lifetimeBolts,
			unlocked = {},
			saveState = session.state,
		}
	end
	local before = view.lifetimeBolts
	local copy: RunGrant = table.clone(grant)
	if session.state == "Memory" then
		PlayerData.applyGrant(view, copy)
		local base = session.base
		if base then
			PlayerData.applyGrant(base, copy)
		end
	else
		table.insert(session.pending, copy)
		PlayerData.applyGrant(view, copy)
		if session.state == "Ready" or session.state == "Retrying" then
			self:_requestSave(session)
		end
	end
	-- Unlocks only from a known base: a view without one (Loading, or NotSaving after a failed load) counts this
	-- session only, so its crossings say nothing about the saved record. The load cues what the merge unlocks.
	local unlocked: { string } = {}
	if session.base ~= nil then
		for _, paint in PAINTS do
			if paint.unlockAt > before and paint.unlockAt <= view.lifetimeBolts then
				table.insert(unlocked, paint.id)
			end
		end
	end
	self._broadcaster:markDirty()
	return {
		applied = true,
		bolts = view.bolts,
		lifetimeBolts = view.lifetimeBolts,
		unlocked = unlocked,
		saveState = session.state,
	}
end

-- True (and the step recorded in the view) only for a loaded profile whose last logged step is step - 1.
-- Never yields. The step reaches the store with the next write.
function PlayerData.advanceOnboarding(self: PlayerData, player: Player, step: number): boolean
	local session = self._sessions[player]
	if not session or session.releaseStarted then
		return false
	end
	local state = session.state
	if state ~= "Ready" and state ~= "Retrying" and state ~= "Memory" then
		return false
	end
	local funnel = session.view.funnel
	if funnel.onboardingStep ~= step - 1 then
		return false
	end
	funnel.onboardingStep = step
	session.onboardingStep = math.max(session.onboardingStep, step)
	return true
end

-- One entry per player with a session, sorted by userId. Never yields.
function PlayerData.getProgressSnapshot(self: PlayerData): { RoundTypes.PlayerProgress }
	local list: { RoundTypes.PlayerProgress } = {}
	for _, session in self._sessions do
		local view = session.view
		local lifetime = view.lifetimeBolts
		local unsaved = 0
		for _, grant in session.pending do
			unsaved += grant.bolts
		end
		local nextPaint: Paint? = nil
		for _, paint in PAINTS do
			if lifetime < paint.unlockAt then
				nextPaint = paint
				break
			end
		end
		table.insert(list, {
			userId = session.userId,
			saveState = session.state,
			bolts = view.bolts,
			lifetimeBolts = lifetime,
			unsavedBolts = unsaved,
			baseLoaded = session.base ~= nil,
			equippedPaint = self:_equippedOf(session),
			unlockedPaints = PlayerData.unlockedPaints(lifetime),
			nextPaintId = if nextPaint then nextPaint.id else nil,
			nextUnlockAt = if nextPaint then nextPaint.unlockAt else nil,
		})
	end
	table.sort(list, function(a: RoundTypes.PlayerProgress, b: RoundTypes.PlayerProgress): boolean
		return a.userId < b.userId
	end)
	return list
end

-- Tests only: stops loops and drops every connection and listener. Does not save.
function PlayerData.destroy(self: PlayerData)
	self._alive = false
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	self.Loaded:DisconnectAll()
end

function PlayerData._enterMemory(self: PlayerData)
	self._mode = "Memory"
	self._store = nil
	if not self._warnedMemory then
		self._warnedMemory = true
		warn(MEMORY_WARNING)
	end
end

function PlayerData.new(deps: PlayerDataDeps): PlayerData
	local isStudio = if deps.isStudio ~= nil then deps.isStudio else RunService:IsStudio()
	local service = if deps.dataStoreService ~= nil then deps.dataStoreService else DataStoreService
	local jobId = game.JobId
	local self = setmetatable(
		{
			Loaded = Signal.new(),
			_broadcaster = deps.broadcaster,
			_round = deps.round,
			_dataStoreService = service,
			_isStudio = isStudio,
			_storeName = PlayerData.storeName(isStudio),
			_store = nil,
			_mode = "Pending",
			-- game.JobId is empty in Studio; a GUID keeps run keys and locks unique per server anyway.
			_sessionId = if jobId ~= "" then jobId else HttpService:GenerateGUID(false),
			_sessions = {},
			_releasing = {},
			_carry = {},
			_lastEquip = {},
			_connections = {},
			_warnedMemory = false,
			_closing = false,
			_alive = true,
		} :: PlayerDataFields,
		PlayerData
	)

	local okStore, store = pcall(service.GetDataStore, service, self._storeName)
	if okStore and store ~= nil then
		self._store = store
		if isStudio then
			-- Studio only: one probe read tells whether API access is on. Loads wait for it.
			task.spawn(function()
				local okProbe = pcall(store.GetAsync, store, PROBE_KEY)
				if not self._alive then
					return
				end
				if okProbe then
					self._mode = "Store"
				else
					self:_enterMemory()
				end
			end)
		else
			self._mode = "Store"
		end
	elseif isStudio then
		self:_enterMemory()
	else
		self._mode = "None"
		warn("[PlayerData] DataStore unavailable (" .. tostring(store) .. "); progress is not saving on this server")
	end

	local remotes = deps.remotes
	if remotes then
		local equipRemote = remotes["EquipPaint"]
		assert(equipRemote, "[PlayerData] EquipPaint remote missing")
		table.insert(
			self._connections,
			equipRemote.OnServerEvent:Connect(function(player: Player, paintId: unknown)
				self:_onEquipPaint(player, paintId)
			end)
		)
	end
	table.insert(
		self._connections,
		Players.PlayerAdded:Connect(function(player: Player)
			self:_startSession(player)
		end)
	)
	table.insert(
		self._connections,
		Players.PlayerRemoving:Connect(function(player: Player)
			self:_onPlayerRemoving(player)
		end)
	)
	-- Deferred so listeners connected later in Bootstrap's same resumption still see every Loaded.
	for _, player in Players:GetPlayers() do
		task.defer(function()
			self:_startSession(player)
		end)
	end

	if deps.bindToClose ~= false then
		game:BindToClose(function()
			self:_onClose()
		end)
	end

	-- Autosave loop: lives until the server closes (or destroy, in tests).
	task.spawn(function()
		while self._alive and not self._closing do
			task.wait(SAVE.AutosaveCheckSeconds)
			if not self._alive or self._closing then
				break
			end
			local ok, err = pcall(function()
				self:_autosaveTick()
			end)
			if not ok then
				warn("[PlayerData] autosave failed: " .. tostring(err))
			end
		end
	end)
	return self
end

return PlayerData
