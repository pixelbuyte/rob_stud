--!strict
-- CREATOR MODE client API (docs/blackline/CREATOR_MODE.md section 4.1): the one client entry point for
-- creator state. Module-level state, no UI. Every creator controller and screen talks to the server
-- only through this module (CreatorToggle / CreatorAction); none of them touch the remotes directly.
-- The server owns every result: attributes it writes are the truth, and the local cooldowns and
-- "pending" flags here are only hints for the UI.
--
-- State (read from LocalPlayer attributes the server writes)
--   CreatorClient.ensure()                 idempotent; never yields. Every creator controller calls it in init()
--   CreatorClient.isAuthorized()           CreatorAuthorized
--   CreatorClient.isEnabled()              CreatorMode
--   CreatorClient.isOn(id)                 CreatorMode and Creator_<id>
--   CreatorClient.isPending(id)            a toggle request for `id` ("CreatorMode" too) is in flight
--   CreatorClient.speedMul() / freezeSeconds() / testSession() / rewardsOff()
-- Requests
--   CreatorClient.setEnabled(on)           CreatorToggle("CreatorMode", on)
--   CreatorClient.toggle(id, on)           CreatorToggle(id, on)
--   CreatorClient.setAll(on)               CreatorToggle("All", on)   (ENABLE ALL / DISABLE ALL)
--   CreatorClient.action(id, a, b, c)      CreatorAction; returns false when the local hint says the
--                                          action is still cooling down (nothing is sent then)
--   CreatorClient.cooldownLeft(id) / cooldownDuration(id)   seconds, for HUD rings
--   CreatorClient.setSpeed(mul)            SetSpeed, clamped, rounded to Speed.Step, trailing-throttled
--   CreatorClient.setFreezeSeconds(n)      SetFreezeSeconds (8 / 12 / 15)
-- Target (the goggles lock; only a hint, the server re-validates everything)
--   CreatorClient.target() / setTarget(model?)   TargetChanged fires on change; clears itself when the
--                                                model dies or leaves the workspace
--   CreatorClient.targetInfo(model?): TargetInfo?   name, team, HP, distance (studs) and status lines
-- Abilities (HUD buttons and keys share one handler per ability)
--   CreatorClient.registerAbility(id, handler): () -> ()   one handler per id, last wins
--   CreatorClient.press(id, pressed, input?)               HUD buttons and key binds both call this
--   CreatorClient.isRegistered(id) / abilityVisible(id)
--   CreatorClient.AbilityIds                                 every ability id, HUD order first
--   CreatorClient.AbilityAction                              ability id -> action id (cooldown rings)
--   CreatorClient.setFlying(on) / isFlying()                 CreatorController reports fly state
--   CreatorClient.setGogglesOpen(on) / gogglesOpen()         GogglesController reports the goggles view
-- Requests to other UI
--   CreatorClient.requestConsole(open?)    fires ConsoleRequested (nil = toggle)
--   CreatorClient.requestCreatorShop()     fires CreatorShopRequested
-- Signals (Shared.Util.Signal; Connect returns a disconnect function)
--   Changed (key, value)   keys: "CreatorMode", "Authorized", "TestSession", "SpeedMul", "FreezeSeconds",
--                          "RewardsOff" and every ToggleId (value = that attribute, booleans as booleans)
--   TargetChanged (model?)   AbilitiesChanged ()   ConsoleRequested (open?)   CreatorShopRequested ()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local CreatorConfig = require(Shared.CreatorConfig)
local CreatorCatalog = require(Shared.CreatorCatalog)
local Signal = require(Shared.Util.Signal)

export type ToggleId =
	"Fly"
	| "SuperSpeed"
	| "SuperJump"
	| "Dodge"
	| "OneShot"
	| "Goggles"
	| "Betrayal"
	| "Domain"
	| "BuildingSlash"
	| "HandCombat"
	| "OverloadBurst"
	| "NoCooldowns"
	| "Shielded"
export type ActionId = string -- one of CreatorConfig.ActionIds
export type AbilityId =
	"Ascend"
	| "Descend"
	| "Dodge"
	| "Punch"
	| "HandShot"
	| "Domain"
	| "Slash"
	| "SlashAngle"
	| "Goggles"
	| "Burst"
	| "Freeze"
	| "Detonate"
	| "Track"
	| "ZoomIn"
	| "ZoomOut"
export type TargetInfo = {
	model: Model,
	name: string,
	team: string?,
	health: number,
	maxHealth: number,
	distance: number, -- studs from the local character (or the camera when dead)
	status: { string }, -- "FROZEN 7s", "TRACKED", "BETRAYED", "DOWNED", "BOT", "DUMMY"
}
export type AbilityHandler = (pressed: boolean, input: InputObject?) -> ()

local CreatorClient = {}

CreatorClient.Changed = Signal.new()
CreatorClient.TargetChanged = Signal.new()
CreatorClient.AbilitiesChanged = Signal.new()
CreatorClient.ConsoleRequested = Signal.new()
CreatorClient.CreatorShopRequested = Signal.new()

-- Every ability, in HUD order first (ASCEND, DESCEND, DODGE, PUNCH, HAND SHOT, DOMAIN, SLASH, GOGGLES,
-- BURST), then the goggles overlay's own buttons.
CreatorClient.AbilityIds = {
	"Ascend",
	"Descend",
	"Dodge",
	"Punch",
	"HandShot",
	"Domain",
	"Slash",
	"SlashAngle",
	"Goggles",
	"Burst",
	"Freeze",
	"Detonate",
	"Track",
	"ZoomIn",
	"ZoomOut",
} :: { AbilityId }

-- The action behind an ability (for cooldown rings); abilities without one are not listed.
CreatorClient.AbilityAction = {
	Dodge = "Dodge",
	Punch = "Punch",
	HandShot = "HandShot",
	Domain = "DomainCast",
	Slash = "Slash",
	Burst = "Burst",
	Freeze = "Freeze",
	Detonate = "Detonate",
	Track = "Track",
} :: { [string]: string }

local REMOTE = CreatorConfig.Remote
local SPEED = CreatorConfig.Speed
local FREEZE = CreatorConfig.Freeze
local MASTER: string = CreatorConfig.MasterToggle
local ALL: string = CreatorConfig.AllToggle
local ACTION_REQUIRES: { [string]: string } = CreatorConfig.ActionRequires :: any
local PENDING_SECONDS = 2 -- a toggle request with no attribute answer stops looking pending after this
local BOTS_FOLDER = "CrosswireBots" -- MapSystem.bots
local DUMMIES_FOLDER = "CrosswireDummies" -- MapSystem.dummies

local TOGGLE_SET: { [string]: boolean } = {}
for _, id in CreatorConfig.ToggleIds do
	TOGGLE_SET[id] = true
end
local ACTION_SET: { [string]: boolean } = {}
for _, id in CreatorConfig.ActionIds do
	ACTION_SET[id] = true
end
local ABILITY_SET: { [string]: boolean } = {}
for _, id in CreatorClient.AbilityIds do
	ABILITY_SET[id] = true
end

-- LocalPlayer attribute -> Changed key.
local ATTRIBUTE_KEYS: { [string]: string } = {
	CreatorAuthorized = "Authorized",
	CreatorMode = "CreatorMode",
	Creator_TestSession = "TestSession",
	Creator_SpeedMul = "SpeedMul",
	Creator_FreezeSeconds = "FreezeSeconds",
	Creator_RewardsOff = "RewardsOff",
}
for _, id in CreatorConfig.ToggleIds do
	ATTRIBUTE_KEYS["Creator_" .. id] = id
end

local localPlayer = Players.LocalPlayer
local ensured = false
local pending: { [string]: number } = {} -- toggle id (or "CreatorMode") -> os.clock() of the request
local readyAt: { [string]: number } = {} -- action id -> os.clock() when the local hint says it is ready
local toggleWindow, toggleCount = 0, 0
local actionWindow, actionCount = 0, 0
local abilityHandlers: { [string]: AbilityHandler } = {}
local flying = false
local slashAngle = 1 -- index into CreatorConfig.Slash.Angles (the blade roll the next Slash uses)
local gogglesView = false
local currentTarget: Model? = nil
local targetConnections: { RBXScriptConnection } = {}
-- Trailing throttle for slider-like settings: the latest value is sent once its cooldown is over.
local trailing: { [string]: { value: any, scheduled: boolean } } = {}

----------------------------------------------------------------------------------------------------
-- Attributes

local function attr(name: string): any
	return if localPlayer then localPlayer:GetAttribute(name) else nil
end

function CreatorClient.isAuthorized(): boolean
	return attr("CreatorAuthorized") == true
end

function CreatorClient.isEnabled(): boolean
	return attr("CreatorMode") == true
end

function CreatorClient.isOn(id: string): boolean
	return TOGGLE_SET[id] == true and CreatorClient.isEnabled() and attr("Creator_" .. id) == true
end

function CreatorClient.isPending(id: string): boolean
	local at = pending[id]
	return at ~= nil and os.clock() - at < PENDING_SECONDS
end

function CreatorClient.speedMul(): number
	local value = attr("Creator_SpeedMul")
	if typeof(value) == "number" and value == value then
		return math.clamp(value, SPEED.Min, SPEED.Max)
	end
	return SPEED.Default
end

function CreatorClient.freezeSeconds(): number
	local value = attr("Creator_FreezeSeconds")
	if typeof(value) == "number" and table.find(FREEZE.Choices, value) ~= nil then
		return value
	end
	return FREEZE.DefaultSeconds
end

function CreatorClient.testSession(): boolean
	return attr("Creator_TestSession") == true
end

function CreatorClient.rewardsOff(): boolean
	return attr("Creator_RewardsOff") == true
end

----------------------------------------------------------------------------------------------------
-- Target

local function dropTargetConnections()
	for _, connection in targetConnections do
		connection:Disconnect()
	end
	table.clear(targetConnections)
end

local function livingModel(value: any): Model?
	if typeof(value) ~= "Instance" or not value:IsA("Model") or not value:IsDescendantOf(workspace) then
		return nil
	end
	local model: Model = value
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return nil
	end
	return model
end

function CreatorClient.target(): Model?
	if currentTarget and livingModel(currentTarget) == nil then
		CreatorClient.setTarget(nil)
	end
	return currentTarget
end

function CreatorClient.setTarget(model: Model?)
	local nextTarget = livingModel(model)
	if nextTarget == currentTarget then
		return
	end
	dropTargetConnections()
	currentTarget = nextTarget
	if nextTarget then
		local target: Model = nextTarget
		local humanoid = target:FindFirstChildOfClass("Humanoid")
		if humanoid then
			table.insert(
				targetConnections,
				humanoid.Died:Connect(function()
					if currentTarget == target then
						CreatorClient.setTarget(nil)
					end
				end)
			)
		end
		table.insert(
			targetConnections,
			target.AncestryChanged:Connect(function()
				if currentTarget == target and not target:IsDescendantOf(workspace) then
					CreatorClient.setTarget(nil)
				end
			end)
		)
	end
	CreatorClient.TargetChanged:Fire(currentTarget)
end

local function teamOfModel(model: Model, owner: Player?): string?
	if owner then
		local team = owner.Team
		if team and (team.Name == "Teal" or team.Name == "Amber") then
			return team.Name
		end
		return nil
	end
	local value = model:GetAttribute("CrosswireTeam")
	if value == "Teal" or value == "Amber" then
		return value
	end
	return nil
end

local function positionOf(model: Model): Vector3
	local root = model:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position
	end
	return model:GetPivot().Position
end

local function myPosition(): Vector3?
	local character = if localPlayer then localPlayer.Character else nil
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		return root.Position
	end
	local camera = workspace.CurrentCamera
	return if camera then camera.CFrame.Position else nil
end

function CreatorClient.targetInfo(model: Model?): TargetInfo?
	local subject = model or currentTarget
	if subject == nil or typeof(subject) ~= "Instance" or not subject:IsA("Model") or not subject:IsDescendantOf(workspace) then
		return nil
	end
	local target: Model = subject
	local humanoid = target:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return nil
	end
	local owner = Players:GetPlayerFromCharacter(target)
	local bots = workspace:FindFirstChild(BOTS_FOLDER)
	local dummies = workspace:FindFirstChild(DUMMIES_FOLDER)
	local isBot = bots ~= nil and target.Parent == bots
	local isDummy = dummies ~= nil and target.Parent == dummies
	local name: string
	if owner then
		name = owner.DisplayName
	elseif isDummy and humanoid.DisplayName ~= "" then
		name = humanoid.DisplayName
	else
		name = target.Name
	end
	local from = myPosition()
	local distance = if from then (positionOf(target) - from).Magnitude else 0

	local status: { string } = {}
	local serverNow = workspace:GetServerTimeNow()
	local frozenUntil = target:GetAttribute("FrozenUntil")
	if typeof(frozenUntil) == "number" and frozenUntil > serverNow then
		table.insert(status, string.format("FROZEN %ds", math.ceil(frozenUntil - serverNow)))
	end
	local trackedUntil = target:GetAttribute("CreatorTracked")
	if typeof(trackedUntil) == "number" and trackedUntil > serverNow then
		table.insert(status, "TRACKED")
	end
	if target:GetAttribute("Betrayed") == true then
		table.insert(status, "BETRAYED")
	end
	if target:GetAttribute("Downed") then
		table.insert(status, "DOWNED")
	end
	if isBot then
		table.insert(status, "BOT")
	elseif isDummy then
		table.insert(status, "DUMMY")
	end

	return {
		model = target,
		name = name,
		team = teamOfModel(target, owner),
		health = math.max(0, humanoid.Health),
		maxHealth = humanoid.MaxHealth,
		distance = distance,
		status = status,
	}
end

----------------------------------------------------------------------------------------------------
-- Requests

local function toggleBudget(): boolean
	local t = os.clock()
	if t - toggleWindow >= 1 then
		toggleWindow = t
		toggleCount = 0
	end
	if toggleCount >= REMOTE.TogglesPerSecond then
		return false
	end
	toggleCount += 1
	return true
end

local function actionBudget(): boolean
	local t = os.clock()
	if t - actionWindow >= 1 then
		actionWindow = t
		actionCount = 0
	end
	if actionCount >= REMOTE.ActionsPerSecond then
		return false
	end
	actionCount += 1
	return true
end

local function sendToggle(id: string, on: boolean): boolean
	if not toggleBudget() then
		return false
	end
	local t = os.clock()
	pending[id] = t
	if id == ALL then
		for toggleId in TOGGLE_SET do
			pending[toggleId] = t
		end
	end
	Net.event("CreatorToggle"):FireServer(id, on)
	return true
end

function CreatorClient.setEnabled(on: boolean): boolean
	if typeof(on) ~= "boolean" then
		return false
	end
	return sendToggle(MASTER, on)
end

function CreatorClient.toggle(id: string, on: boolean): boolean
	if not TOGGLE_SET[id] or typeof(on) ~= "boolean" then
		warn("[Creator] unknown toggle " .. tostring(id))
		return false
	end
	return sendToggle(id, on)
end

function CreatorClient.setAll(on: boolean): boolean
	if typeof(on) ~= "boolean" then
		return false
	end
	return sendToggle(ALL, on)
end

function CreatorClient.cooldownDuration(id: string): number
	return CreatorCatalog.cooldownFor(id, CreatorClient.isOn("NoCooldowns"))
end

function CreatorClient.cooldownLeft(id: string): number
	local at = readyAt[id]
	if at == nil then
		return 0
	end
	return math.max(0, at - os.clock())
end

function CreatorClient.action(id: string, a: any?, b: any?, c: any?): boolean
	if not ACTION_SET[id] then
		warn("[Creator] unknown action " .. tostring(id))
		return false
	end
	local t = os.clock()
	local previous = readyAt[id]
	if previous and t < previous - REMOTE.CooldownSlackSeconds then
		return false -- still cooling down (the server would drop it silently)
	end
	if not actionBudget() then
		return false
	end
	-- Only a request the server will likely accept starts the local cooldown hint.
	local required = ACTION_REQUIRES[id]
	if CreatorClient.isEnabled() and (required == nil or CreatorClient.isOn(required)) then
		readyAt[id] = math.max(t, previous or t) + CreatorClient.cooldownDuration(id)
	end
	Net.event("CreatorAction"):FireServer(id, a, b, c)
	return true
end

-- Sends `value` for a setting action now, or once its cooldown is over (only the latest value).
local function sendSetting(actionId: string, value: number)
	local slot = trailing[actionId]
	if slot == nil then
		slot = { value = value, scheduled = false }
		trailing[actionId] = slot
	end
	local entry = slot :: { value: any, scheduled: boolean }
	entry.value = value
	if entry.scheduled then
		return
	end
	local left = CreatorClient.cooldownLeft(actionId)
	if left <= 0 and CreatorClient.action(actionId, value) then
		return
	end
	entry.scheduled = true
	task.delay(math.max(left, REMOTE.CooldownSlackSeconds), function()
		entry.scheduled = false
		if not CreatorClient.action(actionId, entry.value) then
			sendSetting(actionId, entry.value) -- budget full: try again shortly
		end
	end)
end

function CreatorClient.setSpeed(mul: number)
	if typeof(mul) ~= "number" or mul ~= mul then
		return
	end
	local step = SPEED.Step
	local rounded = math.floor(math.clamp(mul, SPEED.Min, SPEED.Max) / step + 0.5) * step
	local value = math.clamp(tonumber(string.format("%.2f", rounded)) or SPEED.Default, SPEED.Min, SPEED.Max)
	sendSetting("SetSpeed", value)
end

function CreatorClient.setFreezeSeconds(n: number)
	if typeof(n) ~= "number" or table.find(FREEZE.Choices, n) == nil then
		return
	end
	sendSetting("SetFreezeSeconds", n)
end

----------------------------------------------------------------------------------------------------
-- Abilities

function CreatorClient.registerAbility(id: string, handler: AbilityHandler): () -> ()
	if not ABILITY_SET[id] then
		warn("[Creator] registerAbility: unknown ability " .. tostring(id))
	end
	abilityHandlers[id] = handler
	CreatorClient.AbilitiesChanged:Fire()
	return function()
		if abilityHandlers[id] == handler then
			abilityHandlers[id] = nil
			CreatorClient.AbilitiesChanged:Fire()
		end
	end
end

function CreatorClient.isRegistered(id: string): boolean
	return abilityHandlers[id] ~= nil
end

function CreatorClient.press(id: string, pressed: boolean, input: InputObject?)
	local handler = abilityHandlers[id]
	if handler == nil then
		return
	end
	local ok, err = pcall(handler, pressed == true, input)
	if not ok then
		warn(string.format("[Creator] ability %s failed: %s", tostring(id), tostring(err)))
	end
end

function CreatorClient.abilityVisible(id: string): boolean
	if not CreatorClient.isEnabled() then
		return false
	end
	if id == "Ascend" or id == "Descend" then
		return CreatorClient.isOn("Fly") and flying
	elseif id == "Dodge" then
		return CreatorClient.isOn("Dodge")
	elseif id == "Punch" or id == "HandShot" then
		return CreatorClient.isOn("HandCombat")
	elseif id == "Domain" then
		return CreatorClient.isOn("Domain")
	elseif id == "Slash" or id == "SlashAngle" then
		return CreatorClient.isOn("BuildingSlash")
	elseif id == "Burst" then
		return CreatorClient.isOn("OverloadBurst")
	elseif id == "Goggles" then
		return CreatorClient.isOn("Goggles")
	elseif id == "Freeze" or id == "Detonate" or id == "Track" or id == "ZoomIn" or id == "ZoomOut" then
		return CreatorClient.isOn("Goggles") and gogglesView
	end
	return false
end

-- The Building Slash blade angle (D-TRUE-SLASH): an index into CreatorConfig.Slash.Angles. Local only;
-- the roll travels as the third Slash argument and the server clamps it.
function CreatorClient.slashAngle(): (number, number, string)
	local angles: { number } = CreatorConfig.Slash.Angles
	local names: { string } = CreatorConfig.Slash.AngleNames
	local i = math.clamp(slashAngle, 1, math.max(#angles, 1))
	return i, angles[i] or 0, names[i] or "LEVEL"
end

function CreatorClient.cycleSlashAngle(): string
	local angles: { number } = CreatorConfig.Slash.Angles
	slashAngle = slashAngle % math.max(#angles, 1) + 1
	local _, _, name = CreatorClient.slashAngle()
	CreatorClient.Changed:Fire("SlashAngle", slashAngle)
	return name
end

function CreatorClient.setFlying(on: boolean)
	local value = on == true
	if value ~= flying then
		flying = value
		CreatorClient.AbilitiesChanged:Fire()
	end
end

function CreatorClient.isFlying(): boolean
	return flying
end

function CreatorClient.setGogglesOpen(on: boolean)
	local value = on == true
	if value ~= gogglesView then
		gogglesView = value
		CreatorClient.AbilitiesChanged:Fire()
	end
end

function CreatorClient.gogglesOpen(): boolean
	return gogglesView
end

function CreatorClient.requestConsole(open: boolean?)
	CreatorClient.ConsoleRequested:Fire(open)
end

function CreatorClient.requestCreatorShop()
	CreatorClient.CreatorShopRequested:Fire()
end

----------------------------------------------------------------------------------------------------
-- Setup

local function onAttribute(name: string, key: string)
	pending[key] = nil
	local value: any
	if key == "SpeedMul" then
		value = CreatorClient.speedMul()
	elseif key == "FreezeSeconds" then
		value = CreatorClient.freezeSeconds()
	else
		value = attr(name) == true
	end
	if key == "CreatorMode" and value ~= true then
		CreatorClient.setTarget(nil)
		table.clear(readyAt)
	end
	CreatorClient.Changed:Fire(key, value)
	if key == "CreatorMode" or key == "Authorized" or TOGGLE_SET[key] then
		CreatorClient.AbilitiesChanged:Fire()
	end
end

function CreatorClient.ensure()
	if ensured or localPlayer == nil then
		return
	end
	ensured = true
	for name, key in ATTRIBUTE_KEYS do
		localPlayer:GetAttributeChangedSignal(name):Connect(function()
			onAttribute(name, key)
		end)
	end
end

return CreatorClient
