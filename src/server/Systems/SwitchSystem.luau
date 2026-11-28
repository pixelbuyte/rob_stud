--!strict
-- Server-owned switch state: the bridge deck and the two bridge shutters.
--
-- Bridge switch:  valid hit -> 1 s warning -> both deck halves slide into the concourse for
--                 6 s -> occupancy check -> deck returns. While a character is inside the deck
--                 volume the return is deferred; after DeckMaxDeferSeconds the deck snaps back
--                 and lifts anyone inside onto it, so the route can never get stuck.
-- Shutter switch: valid hit -> 1 s warning on the opening that will close -> occupancy check
--                 -> swap. If the doorway stays blocked for ShutterMaxDeferSeconds the swap is
--                 skipped (announced as jammed).
-- Each switch has its own cooldown measured from activation; hits during it are ignored.
-- Every pending step carries a generation number, so reset() cancels it instantly and the
-- geometry snaps to its home state even halfway through a warning or a move.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Types = require(Shared.Types)
local MapSystem = require(script.Parent.MapSystem)

type Mover = {
	model: Model,
	home: CFrame, -- extended deck / deployed shutter, as saved in the place
	away: CFrame, -- retracted deck / stowed shutter
	boxCFrame: CFrame, -- collision box at home, for occupancy checks
	boxSize: Vector3,
}

type Runtime = {
	id: Types.SwitchId,
	generation: number,
	readyAt: number,
	phase: Types.SwitchPhase,
	model: Model,
}

local SwitchSystem = {}
SwitchSystem.DeckChanged = Signal.new() -- (extended: boolean)
SwitchSystem.Activated = Signal.new() -- (id: Types.SwitchId, player: Player?)

local decks: { Mover } = {}
local shutters: { [string]: Mover } = {}
local bridge: Runtime = nil :: any
local shutter: Runtime = nil :: any
local closedSide: Types.Side = "West"

local function makeMover(model: Model, offsetAttribute: string): Mover
	local offset = model:GetAttribute(offsetAttribute)
	assert(typeof(offset) == "Vector3", model:GetFullName() .. " needs a Vector3 attribute " .. offsetAttribute)
	local collision = model:FindFirstChild("Collision")
	assert(collision and collision:IsA("BasePart"), model:GetFullName() .. " needs a Collision part")
	local home = model:GetPivot()
	return {
		model = model,
		home = home,
		away = home + offset,
		boxCFrame = collision.CFrame,
		boxSize = collision.Size,
	}
end

local function characterRoots(): { Instance }
	local list: { Instance } = { MapSystem.dummies, MapSystem.bots }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(list, player.Character)
		end
	end
	return list
end

-- Living characters whose parts overlap the box.
local function occupants(cframe: CFrame, size: Vector3): { Model }
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = characterRoots()
	local found: { Model } = {}
	for _, part in workspace:GetPartBoundsInBox(cframe, size, params) do
		local model = TeamUtil.resolveCharacter(part)
		if model and not table.find(found, model) then
			local humanoid = model:FindFirstChildOfClass("Humanoid")
			if humanoid and humanoid.Health > 0 then
				table.insert(found, model)
			end
		end
	end
	return found
end

-- Moves models to their targets over `duration` (eased). Returns false if cancelled.
local function moveAll(movers: { Mover }, targets: { CFrame }, duration: number, isCurrent: () -> boolean): boolean
	local starts: { CFrame } = {}
	for i, mover in movers do
		starts[i] = mover.model:GetPivot()
	end
	local t0 = os.clock()
	while true do
		if not isCurrent() then
			return false
		end
		local alpha = math.clamp((os.clock() - t0) / duration, 0, 1)
		local eased = TweenService:GetValue(alpha, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
		for i, mover in movers do
			mover.model:PivotTo(starts[i]:Lerp(targets[i], eased))
		end
		if alpha >= 1 then
			return true
		end
		RunService.Heartbeat:Wait()
	end
end

local function paint(rt: Runtime)
	local live = rt.phase == "Ready"
	local alert = rt.phase == "Warning" or rt.phase == "Active" or rt.phase == "Restoring"
	for _, d in rt.model:GetDescendants() do
		if d:IsA("BasePart") and (d.Name == "Target" or d.Name == "TargetBack") then
			d.Material = if live or alert then Enum.Material.Neon else Enum.Material.SmoothPlastic
			d.Color = if alert then Config.Colors.Warning elseif live then Config.Colors.Switch else Config.Colors.SwitchCooldown
		elseif d:IsA("PointLight") then
			d.Enabled = live or alert
			d.Color = if alert then Config.Colors.Warning else Config.Colors.Switch
		end
	end
end

local function publish(rt: Runtime, phase: Types.SwitchPhase, endsAt: number)
	rt.phase = phase
	if rt.id == "Bridge" then
		State.set("BridgePhase", phase)
		State.set("BridgePhaseEndsAt", endsAt)
		State.set("BridgeReadyAt", rt.readyAt)
	else
		State.set("ShutterPhase", phase)
		State.set("ShutterPhaseEndsAt", endsAt)
		State.set("ShutterReadyAt", rt.readyAt)
	end
	paint(rt)
end

-- After a sequence: show the remaining cooldown, then become Ready (unless reset meanwhile).
local function finish(rt: Runtime, generation: number)
	local now = State.now()
	if now >= rt.readyAt then
		publish(rt, "Ready", 0)
		return
	end
	publish(rt, "Cooldown", rt.readyAt)
	task.delay(rt.readyAt - now, function()
		if rt.generation == generation then
			publish(rt, "Ready", 0)
		end
	end)
end

local function deckOccupants(): { Model }
	local all: { Model } = {}
	for _, deck in decks do
		-- Shrunk vertically so someone standing at the island edge (feet at the deck top) does not block.
		for _, model in occupants(deck.boxCFrame, deck.boxSize - Vector3.new(0.2, 0.4, 0.2)) do
			if not table.find(all, model) then
				table.insert(all, model)
			end
		end
	end
	return all
end

local function liftOntoDeck(models: { Model })
	local deck = decks[1]
	local deckTop = deck.boxCFrame.Position.Y + deck.boxSize.Y / 2
	for _, model in models do
		local pivot = model:GetPivot()
		local rise = math.max(0, deckTop + 3.2 - pivot.Position.Y)
		model:PivotTo(pivot + Vector3.new(0, rise, 0))
	end
end

-- Anyone left inside a closed shutter is pushed out to the side of the doorway they were on.
local function clearShutter(mover: Mover)
	local frame, size = mover.boxCFrame, mover.boxSize
	for _, model in occupants(frame, size + Vector3.new(0, -0.4, 0.6)) do
		local pivot = model:GetPivot()
		local rel = frame:PointToObjectSpace(pivot.Position)
		local side = if rel.Z >= 0 then 1 else -1
		local push = side * (size.Z / 2 + 2.5) - rel.Z
		model:PivotTo(pivot + frame.ZVector * push)
	end
end

-- Final safety pass after any move or snap: nobody stays embedded in anchored geometry.
local function clearRoutes()
	local stuck = deckOccupants()
	if #stuck > 0 and decks[1].model:GetPivot().Position:FuzzyEq(decks[1].home.Position, 0.05) then
		liftOntoDeck(stuck)
	end
	clearShutter(shutters[closedSide])
end

local function activateBridge()
	local cfg = Config.Switches.Bridge
	bridge.generation += 1
	local generation = bridge.generation
	local function current(): boolean
		return bridge.generation == generation
	end
	local t0 = State.now()
	bridge.readyAt = t0 + cfg.CooldownSeconds
	publish(bridge, "Warning", t0 + cfg.WarningSeconds)

	task.delay(cfg.WarningSeconds, function()
		if not current() then
			return
		end
		publish(bridge, "Active", t0 + cfg.WarningSeconds + cfg.RetractedSeconds)
		local away: { CFrame } = {}
		for i, deck in decks do
			away[i] = deck.away
		end
		if not moveAll(decks, away, cfg.MoveSeconds, current) then
			return
		end
		SwitchSystem.DeckChanged:Fire(false)

		task.wait(math.max(0, cfg.RetractedSeconds - cfg.MoveSeconds))
		if not current() then
			return
		end
		publish(bridge, "Restoring", 0)

		local deadline = os.clock() + Config.Switches.DeckMaxDeferSeconds
		local forced = false
		while true do
			local blocked = deckOccupants()
			if #blocked == 0 then
				break
			end
			if os.clock() >= deadline then
				-- Safety valve: snap the deck back, then put anyone inside it on top.
				for _, deck in decks do
					deck.model:PivotTo(deck.home)
				end
				liftOntoDeck(blocked)
				forced = true
				break
			end
			task.wait(Config.Switches.OccupancyRetrySeconds)
			if not current() then
				return
			end
		end

		if not forced then
			local home: { CFrame } = {}
			for i, deck in decks do
				home[i] = deck.home
			end
			if not moveAll(decks, home, cfg.MoveSeconds, current) then
				return
			end
		end
		clearRoutes() -- someone may have stepped into the gap during the 0.35 s move
		SwitchSystem.DeckChanged:Fire(true)
		finish(bridge, generation)
	end)
end

local function activateShutter()
	local cfg = Config.Switches.Shutter
	shutter.generation += 1
	local generation = shutter.generation
	local function current(): boolean
		return shutter.generation == generation
	end
	local t0 = State.now()
	shutter.readyAt = t0 + cfg.CooldownSeconds
	local closing: Types.Side = if closedSide == "West" then "East" else "West"
	local opening: Types.Side = closedSide
	State.set("ShutterWarnSide", closing)
	publish(shutter, "Warning", t0 + cfg.WarningSeconds)

	task.delay(cfg.WarningSeconds, function()
		if not current() then
			return
		end
		local closingMover, openingMover = shutters[closing], shutters[opening]
		-- Doorway volume: the panel's footprint, thickened so people standing in the opening count.
		local boxSize = closingMover.boxSize + Vector3.new(0, -0.4, 2.4)
		local deadline = os.clock() + Config.Switches.ShutterMaxDeferSeconds
		while #occupants(closingMover.boxCFrame, boxSize) > 0 do
			if os.clock() >= deadline then
				State.set("ShutterWarnSide", "")
				Net.event("Announce"):FireAllClients({ kind = "SwitchJammed", text = "SHUTTER JAMMED: DOORWAY BLOCKED" })
				finish(shutter, generation)
				return
			end
			task.wait(Config.Switches.OccupancyRetrySeconds)
			if not current() then
				return
			end
		end

		publish(shutter, "Active", 0)
		if not moveAll({ closingMover, openingMover }, { closingMover.home, openingMover.away }, cfg.MoveSeconds, current) then
			return
		end
		closedSide = closing
		clearShutter(closingMover) -- someone may have stepped into the doorway during the move
		State.set("ShutterClosed", closing)
		State.set("ShutterWarnSide", "")
		finish(shutter, generation)
	end)
end

-- Returns the switch id if `instance` is part of a switch target.
function SwitchSystem.switchIdOf(instance: Instance): Types.SwitchId?
	local id = instance:GetAttribute("SwitchId")
	if id == nil then
		local model = instance:FindFirstAncestorOfClass("Model")
		if model then
			id = model:GetAttribute("SwitchId")
		end
	end
	if id == "Bridge" then
		return "Bridge"
	elseif id == "Shutter" then
		return "Shutter"
	end
	return nil
end

-- Activation ignoring the match phase (cooldown still applies). Used by dev commands.
function SwitchSystem.forceActivate(id: Types.SwitchId, player: Player?): boolean
	local rt = if id == "Bridge" then bridge else shutter
	if rt.phase ~= "Ready" or State.now() < rt.readyAt then
		return false
	end
	if id == "Bridge" then
		activateBridge()
	else
		activateShutter()
	end
	SwitchSystem.Activated:Fire(id, player)
	return true
end

-- A valid shot on a switch during live play.
function SwitchSystem.tryActivate(id: Types.SwitchId, player: Player?): boolean
	if not State.isCombatLive() then
		return false
	end
	return SwitchSystem.forceActivate(id, player)
end

-- Cancels everything pending and snaps the routes to their match-start state.
function SwitchSystem.reset(defaultClosed: Types.Side)
	bridge.generation += 1
	shutter.generation += 1
	bridge.readyAt = 0
	shutter.readyAt = 0
	for _, deck in decks do
		deck.model:PivotTo(deck.home)
	end
	closedSide = defaultClosed
	local open: Types.Side = if defaultClosed == "West" then "East" else "West"
	shutters[defaultClosed].model:PivotTo(shutters[defaultClosed].home)
	shutters[open].model:PivotTo(shutters[open].away)
	clearRoutes()
	State.set("ShutterClosed", defaultClosed)
	State.set("ShutterWarnSide", "")
	publish(bridge, "Ready", 0)
	publish(shutter, "Ready", 0)
	SwitchSystem.DeckChanged:Fire(true)
end

function SwitchSystem.closedSide(): Types.Side
	return closedSide
end

function SwitchSystem.init()
	local refs = MapSystem.refs
	decks = { makeMover(refs.deckWest, "RetractOffset"), makeMover(refs.deckEast, "RetractOffset") }
	shutters = {
		West = makeMover(refs.shutterWest, "StowOffset"),
		East = makeMover(refs.shutterEast, "StowOffset"),
	}
	bridge = { id = "Bridge", generation = 0, readyAt = 0, phase = "Ready", model = refs.bridgeSwitch }
	shutter = { id = "Shutter", generation = 0, readyAt = 0, phase = "Ready", model = refs.shutterSwitch }
	SwitchSystem.reset("West")
end

return SwitchSystem
