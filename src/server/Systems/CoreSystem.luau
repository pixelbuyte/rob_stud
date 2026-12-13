--!strict
-- Server-owned Core possession and scoring. Any combatant (a player's character or a bot)
-- can take, carry, drop and score it.
--   Home     hovering over the pier pedestal; the nearest living combatant in range takes it
--            (one decision per server step, so simultaneous touches resolve to one carrier)
--   Carried  welded to the carrier's back; the carrier keeps shooting; highlight + HUD marker
--   Dropped  on elimination or disconnect it drops at the carrier's last grounded spot if that
--            spot is still solid ground, otherwise it returns to mid. 10 s unattended -> mid.
-- Carrying it onto your own team's deposit pad scores and resets it to mid.
-- Human carriers are also movement-checked (the client owns its physics); bots are server-run.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Types = require(Shared.Types)
local MapSystem = require(script.Parent.MapSystem)
local SwitchSystem = require(script.Parent.SwitchSystem)

local CoreSystem = {}
CoreSystem.Scored = Signal.new() -- (team: Types.TeamName, scorerName: string, player: Player?)

local RETURN_TEXT = "CORE RETURNED TO MID"

type Carrier = {
	model: Model,
	player: Player?,
	team: Types.TeamName,
	name: string,
	root: BasePart,
	humanoid: Humanoid,
}

export type Info = {
	state: Types.CoreStateName,
	position: Vector3,
	carrierModel: Model?,
	carrierTeam: Types.TeamName?,
}

local corePart: Part = nil :: any
local enabled = true -- false on team deathmatch arenas
local state: Types.CoreStateName = "Home"
local carrier: Carrier? = nil
local carrierConnections: { RBXScriptConnection } = {}
local weld: WeldConstraint? = nil
local highlight: Highlight? = nil
local lastGrounded: Vector3? = nil
local returnAt = 0
-- Human carrier movement validation
local carryStart: Vector3 = Vector3.zero
local carryStartTime = 0
local samplePos: Vector3 = Vector3.zero
local sampleTime = 0
local devCarry = false -- Studio dev teleport used during this carry (skips the checks)

-- [Creator] Permissions.sessionKind() (src/server/Systems/Permissions.luau): creators never carry the
-- Core on public servers. Required lazily and guarded, so a broken or missing creator module can never
-- stop the Core (nothing is skipped then: without Permissions nobody gets CreatorMode anyway).
local permissions: any = nil
local function publicSession(): boolean
	if permissions == nil then
		local module = script.Parent:FindFirstChild("Permissions")
		local ok: boolean = false
		local result: any = nil
		if module and module:IsA("ModuleScript") then
			ok, result = pcall(require, module)
		end
		permissions = if ok and typeof(result) == "table" then result else false
	end
	if permissions and typeof(permissions.sessionKind) == "function" then
		local ok, kind = pcall(permissions.sessionKind)
		return not ok or kind == "Public"
	end
	return false
end

-- [Creator] CreatorMode is written by the server only (CreatorSystem), never trusted from a client.
local function creatorOn(player: Player?): boolean
	return player ~= nil and player:GetAttribute("CreatorMode") == true
end

local function announce(message: Types.Announcement)
	Net.event("Announce"):FireAllClients(message)
end

local function publish()
	local c = carrier
	State.set("CoreState", state)
	State.set("CoreCarrier", if c and c.player then c.player.UserId else 0)
	State.set("CoreTeam", if c then c.team else "")
	State.set("CoreReturnAt", if state == "Dropped" then returnAt else 0)
end

local function tint(color: Color3)
	corePart.Color = color
	local light = corePart:FindFirstChildOfClass("PointLight")
	if light then
		light.Color = color
	end
end

-- Detach from the carrier and restore their speed. Leaves the Core anchored where it is.
local function release()
	for _, connection in carrierConnections do
		connection:Disconnect()
	end
	table.clear(carrierConnections)
	if weld then
		weld:Destroy()
		weld = nil
	end
	if highlight then
		highlight:Destroy()
		highlight = nil
	end
	local c = carrier
	if c and c.humanoid.Health > 0 then
		c.humanoid.WalkSpeed = Config.Match.WalkSpeed
	end
	carrier = nil
	lastGrounded = nil
	corePart.Anchored = true
	corePart.Massless = false
end

local function placeAt(position: Vector3)
	corePart.Anchored = true
	corePart.CFrame = CFrame.new(position)
end

local function goHome(reason: string?)
	release()
	placeAt(MapSystem.refs.coreHome.Position)
	tint(Config.Colors.Core)
	state = "Home"
	returnAt = 0
	publish()
	if reason then
		announce({ kind = "CoreReturned", text = reason })
	end
end

-- Solid, walkable ground straight below `position` (inside the station bounds).
local function groundBelow(position: Vector3, depth: number): RaycastResult?
	local result = workspace:Raycast(position, Vector3.new(0, -depth, 0), MapSystem.geometryParams())
	if result and result.Normal.Y > 0.6 and MapSystem.inBounds(result.Position) then
		return result
	end
	return nil
end

local function take(c: Carrier)
	carrier = c
	state = "Carried"
	lastGrounded = nil
	carryStart = c.root.Position
	carryStartTime = os.clock()
	samplePos = c.root.Position
	sampleTime = carryStartTime
	devCarry = false

	corePart.Anchored = true
	corePart.CFrame = c.root.CFrame * CFrame.new(0, 1.4, 1.5)
	local w = Instance.new("WeldConstraint")
	w.Part0 = c.root
	w.Part1 = corePart
	w.Parent = corePart
	weld = w
	corePart.Massless = true
	corePart.Anchored = false

	local h = Instance.new("Highlight")
	h.Name = "CoreCarrier"
	h.FillColor = TeamUtil.color(c.team)
	h.OutlineColor = TeamUtil.color(c.team)
	h.FillTransparency = 0.72
	h.OutlineTransparency = 0
	h.DepthMode = Enum.HighlightDepthMode.Occluded
	h.Adornee = c.model
	h.Parent = c.model
	highlight = h

	c.humanoid.WalkSpeed = Config.Core.CarrierWalkSpeed
	tint(TeamUtil.color(c.team))
	table.insert(
		carrierConnections,
		c.humanoid.Died:Connect(function()
			CoreSystem.drop("eliminated")
		end)
	)
	table.insert(
		carrierConnections,
		c.model.AncestryChanged:Connect(function(_, parent)
			if parent == nil then
				CoreSystem.drop("removed")
			end
		end)
	)
	publish()
	announce({ kind = "CoreTaken", team = c.team, player = c.name })
end

-- Elimination, disconnect, or character removal while carrying.
function CoreSystem.drop(reason: string)
	if state ~= "Carried" then
		return
	end
	local c = carrier
	local grounded = lastGrounded
	release()

	local spot: Vector3? = nil
	if grounded then
		local hit = groundBelow(grounded + Vector3.new(0, 3, 0), 7)
		if hit then
			spot = hit.Position
		end
	end
	if spot == nil then
		goHome(RETURN_TEXT)
		return
	end
	placeAt(spot + Vector3.new(0, Config.Core.HoverHeight, 0))
	tint(Config.Colors.Core)
	state = "Dropped"
	returnAt = State.now() + Config.Core.UnattendedReturnSeconds
	publish()
	announce({ kind = "CoreDropped", player = if c then c.name else nil, text = reason })
end

local function nearestTaker(): Carrier?
	local position = corePart.Position
	local best: Carrier? = nil
	local bestDistance = Config.Core.PickupRadius
	local isPublic: boolean? = nil -- [Creator] resolved once per call, only when a creator is near
	for _, combatant in MapSystem.combatants() do
		local root = combatant.model:FindFirstChild("HumanoidRootPart")
		local humanoid = combatant.model:FindFirstChildOfClass("Humanoid")
		local team = combatant.team
		-- [Creator] Creators in creator mode never take the Core on a public server.
		local barred = false
		if creatorOn(combatant.player) then
			if isPublic == nil then
				isPublic = publicSession()
			end
			barred = isPublic == true
		end
		if not barred and root and root:IsA("BasePart") and humanoid and humanoid.Health > 0 and (team == "Teal" or team == "Amber") then
			local distance = (root.Position - position).Magnitude
			if distance <= bestDistance then
				bestDistance = distance
				best = {
					model = combatant.model,
					player = combatant.player,
					team = team,
					name = combatant.name,
					root = root,
					humanoid = humanoid,
				}
			end
		end
	end
	return best
end

local function scoreFor(c: Carrier)
	release()
	placeAt(MapSystem.refs.coreHome.Position)
	tint(Config.Colors.Core)
	state = "Home"
	returnAt = 0
	publish()
	CoreSystem.Scored:Fire(c.team, c.name, c.player)
end

local function step()
	if not enabled then
		return
	end
	local c = carrier
	if state == "Carried" and c then
		local root = c.root
		if c.model.Parent == nil or root.Parent == nil then
			CoreSystem.drop("lost")
			return
		end
		if c.humanoid.Parent == nil or c.humanoid.Health <= 0 then
			CoreSystem.drop("eliminated")
			return
		end
		if root.Position.Y < Config.Core.OutOfBoundsY or not MapSystem.inBounds(root.Position) then
			goHome(RETURN_TEXT)
			return
		end
		local now = os.clock()
		if c.player then
			-- [Creator] Fly / super speed / dodge move a creator faster than any walk: exempt like a dev
			-- move. On a public server a creator never carries it at all (switched on mid-carry: drop).
			local creator = creatorOn(c.player)
			if creator and publicSession() then
				CoreSystem.drop("creator")
				return
			end
			-- The client owns its physics: verify the carrier could really have moved this far.
			local devMove = c.model:GetAttribute("CrosswireDevMove")
			if creator or (typeof(devMove) == "number" and now - devMove < 1) then
				devCarry = true
				samplePos, sampleTime = root.Position, now
			else
				local moved = root.Position - samplePos
				local horizontal = Vector2.new(moved.X, moved.Z).Magnitude
				local limit = c.humanoid.WalkSpeed * Config.Core.SpeedTolerance * (now - sampleTime) + Config.Core.SpeedSlackStuds
				if horizontal > limit then
					goHome(RETURN_TEXT)
					return
				end
				if now - sampleTime >= Config.Core.SpeedSampleSeconds then
					samplePos, sampleTime = root.Position, now
				end
			end
		end
		-- Remember the last solid ground under the carrier for a safe drop spot.
		local hit = workspace:Raycast(root.Position, Vector3.new(0, -4.5, 0), MapSystem.geometryParams())
		if hit and hit.Normal.Y > 0.6 then
			lastGrounded = hit.Position
		end
		if State.isCombatLive() then
			local pad = MapSystem.refs.deposits[c.team]
			local offset = root.Position - pad.Position
			if Vector2.new(offset.X, offset.Z).Magnitude <= Config.Core.DepositRadius and math.abs(offset.Y) <= Config.Core.DepositHeight then
				local trip = pad.Position - carryStart
				local minimum = Vector2.new(trip.X, trip.Z).Magnitude / (Config.Core.CarrierWalkSpeed * Config.Core.MinCarrySpeedFactor)
				if c.player == nil or devCarry or now - carryStartTime >= minimum then
					scoreFor(c)
				else
					goHome(RETURN_TEXT) -- arrived faster than anyone can run
				end
			end
		end
		return
	end

	if state == "Dropped" and State.now() >= returnAt then
		goHome(RETURN_TEXT)
		return
	end

	if State.isCombatLive() then
		local taker = nearestTaker()
		if taker then
			take(taker)
		end
	end
end

-- Team deathmatch arenas have no Core: hide it and stop pickups.
function CoreSystem.setEnabled(on: boolean)
	enabled = on
	goHome(nil)
	if corePart then
		corePart.Transparency = if on then 0 else 1
		local light = corePart:FindFirstChildOfClass("PointLight")
		if light then
			light.Enabled = on
		end
	end
end

function CoreSystem.reset()
	goHome(nil)
end

function CoreSystem.carrier(): Player?
	local c = carrier
	return if c then c.player else nil
end

-- Read-only snapshot for AI and tools.
function CoreSystem.info(): Info
	local c = carrier
	return {
		state = state,
		position = corePart.Position,
		carrierModel = if c then c.model else nil,
		carrierTeam = if c then c.team else nil,
	}
end

function CoreSystem.init()
	local part = Instance.new("Part")
	part.Name = "Core"
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.new(2.4, 2.4, 2.4)
	part.Material = Enum.Material.Neon
	part.Color = Config.Colors.Core
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Anchored = true
	local light = Instance.new("PointLight")
	light.Range = 14
	light.Brightness = 2.5
	light.Color = Config.Colors.Core
	light.Parent = part
	part.Parent = MapSystem.runtime
	corePart = part
	goHome(nil)

	-- A Core resting on the deck must not float when the deck slides away.
	SwitchSystem.DeckChanged:Connect(function(extended: boolean)
		if extended or state ~= "Dropped" then
			return
		end
		if groundBelow(corePart.Position, Config.Core.HoverHeight + 2) == nil then
			goHome(RETURN_TEXT)
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		local c = carrier
		if c and c.player == player then
			CoreSystem.drop("disconnected")
		end
	end)
end

function CoreSystem.start()
	RunService.Heartbeat:Connect(step)
end

return CoreSystem
