--!strict
-- WorldView: poses the tide water and the gate panels on this client every frame from replicated state.
-- Owns the local water height, the local gate panel poses, the tide and gate cue sounds and the water entry
-- splash. No authority: the server never moves the Water part, and gate collision lives on server colliders
-- this never touches.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))
local Theme = require(Shared:WaitForChild("Theme"))

local ClientState = require(script.Parent.ClientState)

type Payload = { [string]: any }

-- Visual detail only. Gameplay tuning lives in GameConfig; layout lives in MapSpec.
local STRUCTURE_FOLDER = "Structure"
local WATER_NAME = "Water"
local GATES_FOLDER = "Gates"
local PANEL_SUFFIX = "Panel" -- MapBuilder names each gate's visible panel "<id>Panel"
local SEARCH_INTERVAL = 0.5 -- seconds between look-ups while a part is missing (rebuild, late replication)
local WRITE_EPSILON = 1e-3 -- skip property writes smaller than this
local SOUND_PREFIX = "TideliftWorld"
local GATE_SOUND_ROLLOFF = 90 -- studs; the gate clank is positional at the doorway

type CueSound = { id: string, volume: number, speed: number? }

-- Built-in client sounds only (no external asset ids).
local CUE_SOUNDS: { [string]: CueSound } = {
	-- Tide warning: the ping pitched well below the time warning (0.7) so the two never read as one event.
	TideWarning = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.8, speed = 0.5 },
	TideRise = { id = "rbxasset://sounds/impact_water.mp3", volume = 0.7 },
}
local GATE_SOUND: CueSound = { id = "rbxasset://sounds/clickfast.wav", volume = 0.9, speed = 0.55 }

-- Water entry splash (Milestone 3): particles where a character's feet cross the surface, plus a quiet
-- positional splash sound. The particles are the cue; the sound is extra. Built-in content only.
local SPLASH_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"
local SPLASH_SOUND: CueSound = { id = "rbxasset://sounds/impact_water.mp3", volume = 0.35 }
local SPLASH_COUNT = 16
local SPLASH_MIN_INTERVAL = 1.5 -- seconds, per character
local SPLASH_MAX_DISTANCE = 200 -- studs from the camera; farther entries make no splash
local SPLASH_ROLLOFF = 80 -- studs
local SPLASH_POOL_SIZE = 4 -- one per player, up to 4 players
local R6_LEG_HEIGHT = 2 -- R6 reports HipHeight 0 (the M2 feetY rule, as in SafetyService)

local GATE_SPECS: { [string]: MapSpec.GateSpec } = {}
for _, gate in MapSpec.Gates do
	GATE_SPECS[gate.id] = gate
end

-- A server panel this client poses, with the CFrame it had when found (restored by destroy()).
type PanelRef = { part: BasePart, original: CFrame, lastPosition: Vector3? }

-- One pooled splash: an attachment in the Terrain with its emitter and sound.
type SplashSlot = { attachment: Attachment, emitter: ParticleEmitter, sound: Sound }

-- Per player: the character last seen, whether its feet were above the water then, and the last splash.
type FeetTrack = { character: Model?, above: boolean?, lastSplash: number }

type WorldViewFields = {
	_state: ClientState.ClientState,
	_alive: boolean,
	_connections: { RBXScriptConnection },
	_signalConnections: { Signal.Connection },
	_water: BasePart?,
	_waterOriginal: CFrame?,
	_waterTopY: number?, -- last top-surface Y written to the water part
	_panels: { [string]: PanelRef }, -- gate id -> its visible panel
	_nextSearch: number, -- os.clock() of the next look-up while something is missing
	_sounds: { [string]: Sound },
	_gateSounds: { [string]: Sound }, -- gate id -> positional sound at the doorway
	_gateAttachments: { Attachment },
	_splashSlots: { SplashSlot },
	_splashNext: number, -- round-robin index into _splashSlots
	_feet: { [Player]: FeetTrack },
}

local WorldView = {}
WorldView.__index = WorldView

export type WorldView = typeof(setmetatable({} :: WorldViewFields, WorldView))

local function applySound(sound: Sound, spec: CueSound)
	sound.SoundId = spec.id
	sound.Volume = spec.volume
	sound.PlaybackSpeed = spec.speed or 1
	sound.Looped = false
end

-- World Y of a character's feet (GAME.md "In the water", the same rule as the server's SafetyService).
local function feetY(root: BasePart, humanoid: Humanoid): number
	local hip = humanoid.HipHeight
	if humanoid.RigType == Enum.HumanoidRigType.R6 then
		hip = R6_LEG_HEIGHT
	end
	return root.Position.Y - hip - root.Size.Y / 2
end

local function newSplashSlot(index: number): SplashSlot
	local attachment = Instance.new("Attachment")
	attachment.Name = SOUND_PREFIX .. "Splash" .. index
	attachment.Parent = Workspace.Terrain
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "Splash"
	emitter.Enabled = false
	emitter.Rate = 0
	emitter.Texture = SPLASH_TEXTURE
	emitter.Color = ColorSequence.new(Theme.Text, Theme.Water)
	emitter.LightEmission = 0
	emitter.Lifetime = NumberRange.new(0.4, 0.6)
	emitter.Speed = NumberRange.new(5, 9)
	emitter.SpreadAngle = Vector2.new(50, 50)
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Acceleration = Vector3.new(0, -25, 0)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.8),
		NumberSequenceKeypoint.new(1, 1.6),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Parent = attachment
	local sound = Instance.new("Sound")
	sound.Name = "Splash"
	applySound(sound, SPLASH_SOUND)
	sound.RollOffMaxDistance = SPLASH_ROLLOFF
	sound.Parent = attachment
	return { attachment = attachment, emitter = emitter, sound = sound }
end

-- Panel pose for a gate state at server time `t` (RoundTypes.GateSnapshot rule): Closed -> closed;
-- Open -> closed minus travel; Opening / Closing -> linear from the start pose to the end pose.
local function panelPosition(spec: MapSpec.GateSpec, gate: RoundTypes.GateSnapshot, t: number): Vector3
	local closed = spec.closedCenter
	local open = closed - Vector3.new(0, spec.travel, 0)
	local state = gate.state
	if state == "Closed" then
		return closed
	elseif state == "Open" then
		return open
	end
	local from, to = closed, open
	if state == "Closing" then
		from, to = open, closed
	end
	local duration = gate.duration
	if typeof(duration) ~= "number" or typeof(gate.t0) ~= "number" or duration <= 0 then
		return to
	end
	local alpha = math.clamp((t - gate.t0) / duration, 0, 1)
	return from:Lerp(to, alpha)
end

function WorldView.new(state: ClientState.ClientState): WorldView
	local sounds: { [string]: Sound } = {}
	for name, spec in CUE_SOUNDS do
		local soundName = SOUND_PREFIX .. name
		local existing = SoundService:FindFirstChild(soundName)
		local sound: Sound
		if existing ~= nil and existing:IsA("Sound") then
			sound = existing :: Sound
		else
			sound = Instance.new("Sound")
			sound.Name = soundName
			sound.Parent = SoundService
		end
		applySound(sound, spec)
		sounds[name] = sound
	end

	-- Positional gate sounds on client-only attachments in the Terrain, so a rebuilt runtime never takes them.
	local gateSounds: { [string]: Sound } = {}
	local gateAttachments: { Attachment } = {}
	for _, spec in MapSpec.Gates do
		local attachment = Instance.new("Attachment")
		attachment.Name = SOUND_PREFIX .. spec.id
		attachment.Position = spec.closedCenter
		attachment.Parent = Workspace.Terrain
		local sound = Instance.new("Sound")
		sound.Name = "GateMove"
		applySound(sound, GATE_SOUND)
		sound.RollOffMaxDistance = GATE_SOUND_ROLLOFF
		sound.Parent = attachment
		gateSounds[spec.id] = sound
		table.insert(gateAttachments, attachment)
	end

	local splashSlots: { SplashSlot } = {}
	for index = 1, SPLASH_POOL_SIZE do
		table.insert(splashSlots, newSplashSlot(index))
	end

	local self = setmetatable(
		{
			_state = state,
			_alive = true,
			_connections = {},
			_signalConnections = {},
			_water = nil,
			_waterOriginal = nil,
			_waterTopY = nil,
			_panels = {},
			_nextSearch = 0,
			_sounds = sounds,
			_gateSounds = gateSounds,
			_gateAttachments = gateAttachments,
			_splashSlots = splashSlots,
			_splashNext = 1,
			_feet = {},
		} :: WorldViewFields,
		WorldView
	)

	table.insert(
		self._signalConnections,
		state.Cue:Connect(function(name: RoundTypes.CueName, payload: Payload?)
			self:_onCue(name, payload)
		end)
	)
	-- Before the frame renders, so the water and panels never lag a frame behind the camera.
	table.insert(
		self._connections,
		RunService.RenderStepped:Connect(function()
			self:_render()
		end)
	)
	table.insert(
		self._connections,
		Players.PlayerRemoving:Connect(function(player: Player)
			self._feet[player] = nil
		end)
	)
	return self
end

-- Finding the server parts ---------------------------------------------------------------------------

local function inWorld(part: BasePart?): boolean
	return part ~= nil and part:IsDescendantOf(Workspace)
end

function WorldView._missingParts(self: WorldView): boolean
	if not inWorld(self._water) then
		return true
	end
	for id in GATE_SPECS do
		local ref = self._panels[id]
		if ref == nil or not inWorld(ref.part) then
			return true
		end
	end
	return false
end

-- Looks up whatever is missing. A rebuilt runtime holds new parts, so stale references are dropped first.
function WorldView._findParts(self: WorldView)
	local runtime = Workspace:FindFirstChild(MapSpec.RuntimeFolderName)
	if runtime == nil then
		return
	end
	if not inWorld(self._water) then
		self._water = nil
		self._waterOriginal = nil
		self._waterTopY = nil
		local structure = runtime:FindFirstChild(STRUCTURE_FOLDER)
		local water = if structure ~= nil then structure:FindFirstChild(WATER_NAME) else nil
		if water ~= nil and water:IsA("BasePart") then
			self._water = water
			self._waterOriginal = water.CFrame
		end
	end
	local gatesFolder = runtime:FindFirstChild(GATES_FOLDER)
	local searchRoot: Instance = gatesFolder or runtime
	for id in GATE_SPECS do
		local ref = self._panels[id]
		if ref == nil or not inWorld(ref.part) then
			self._panels[id] = nil
			local panel = searchRoot:FindFirstChild(id .. PANEL_SUFFIX, true)
			if panel ~= nil and panel:IsA("BasePart") then
				self._panels[id] = { part = panel, original = panel.CFrame, lastPosition = nil }
			end
		end
	end
end

-- Per frame ------------------------------------------------------------------------------------------

function WorldView._render(self: WorldView)
	if not self._alive then
		return
	end
	if self:_missingParts() then
		local clock = os.clock()
		if clock >= self._nextSearch then
			self._nextSearch = clock + SEARCH_INTERVAL
			self:_findParts()
		end
	end
	self:_renderWater()
	self:_renderGates()
	self:_renderSplashes()
end

-- Splashes where a character's feet go from above to below the current water line (a jump in, or the tide
-- rising past someone). At most one per character per SPLASH_MIN_INTERVAL; none far from the camera.
function WorldView._renderSplashes(self: WorldView)
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end
	local cameraPosition = camera.CFrame.Position
	local waterY = self._state:waterY()
	local now = os.clock()
	for _, player in Players:GetPlayers() do
		local track: FeetTrack = self._feet[player] or { character = nil, above = nil, lastSplash = -math.huge }
		self._feet[player] = track
		local character = player.Character
		if character ~= track.character then
			-- A new or respawned character starts unknown, so spawning never counts as an entry.
			track.character = character
			track.above = nil
		end
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
		if root ~= nil and root:IsA("BasePart") and humanoid ~= nil then
			local above = feetY(root, humanoid) >= waterY
			local position = root.Position
			if
				track.above == true
				and not above
				and now - track.lastSplash >= SPLASH_MIN_INTERVAL
				and (position - cameraPosition).Magnitude <= SPLASH_MAX_DISTANCE
			then
				track.lastSplash = now
				self:_splash(Vector3.new(position.X, waterY, position.Z))
			end
			track.above = above
		else
			track.above = nil
		end
	end
end

function WorldView._splash(self: WorldView, position: Vector3)
	local slots = self._splashSlots
	if #slots == 0 then
		return
	end
	local index = self._splashNext
	self._splashNext = (index % #slots) + 1
	local slot = slots[index]
	slot.attachment.WorldPosition = position
	slot.emitter:Emit(SPLASH_COUNT)
	slot.sound.TimePosition = 0
	slot.sound:Play()
end

-- Moves the water part so its top surface sits at the replicated tide level. Keeps X, Z and rotation.
function WorldView._renderWater(self: WorldView)
	local water = self._water
	if water == nil then
		return
	end
	local topY = self._state:waterY()
	local last = self._waterTopY
	if last ~= nil and math.abs(topY - last) < WRITE_EPSILON then
		return
	end
	self._waterTopY = topY
	local current = water.CFrame
	local position = current.Position
	water.CFrame = CFrame.new(position.X, topY - water.Size.Y / 2, position.Z) * current.Rotation
end

function WorldView._renderGates(self: WorldView)
	local snapshot = self._state.snapshot
	if snapshot == nil then
		return
	end
	local t = self._state:serverNow()
	for _, gate in snapshot.gates do
		local spec = GATE_SPECS[gate.id]
		local ref = self._panels[gate.id]
		if spec ~= nil and ref ~= nil then
			local position = panelPosition(spec, gate, t)
			local last = ref.lastPosition
			if last == nil or (position - last).Magnitude >= WRITE_EPSILON then
				ref.lastPosition = position
				ref.part.CFrame = CFrame.new(position) * ref.part.CFrame.Rotation
			end
		end
	end
end

-- Cues -----------------------------------------------------------------------------------------------

function WorldView._play(self: WorldView, name: string)
	local sound: Sound? = self._sounds[name]
	if sound == nil then
		return
	end
	sound.TimePosition = 0
	sound:Play()
end

function WorldView._onCue(self: WorldView, name: RoundTypes.CueName, payload: Payload?)
	if not self._alive then
		return
	end
	if name == "TideWarning" then
		self:_play("TideWarning")
	elseif name == "TideRise" then
		self:_play("TideRise")
	elseif name == "GateMoved" and payload ~= nil then
		-- The clank marks the start of a motion; the toast (HUD) covers the end states.
		local gateId, gateState = payload.gateId, payload.state
		if typeof(gateId) == "string" and (gateState == "Opening" or gateState == "Closing") then
			local sound: Sound? = self._gateSounds[gateId]
			if sound ~= nil then
				sound.TimePosition = 0
				sound:Play()
			end
		end
	end
end

-- Teardown -------------------------------------------------------------------------------------------

-- Tests or teardown only: stops posing and puts the server parts back where they were found.
function WorldView.destroy(self: WorldView)
	if not self._alive then
		return
	end
	self._alive = false
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	for _, connection in self._signalConnections do
		connection:Disconnect()
	end
	table.clear(self._signalConnections)

	local water, original = self._water, self._waterOriginal
	if water ~= nil and original ~= nil and inWorld(water) then
		water.CFrame = original
	end
	self._water = nil
	for _, ref in self._panels do
		if inWorld(ref.part) then
			ref.part.CFrame = ref.original
		end
	end
	table.clear(self._panels)
	for _, sound in self._sounds do
		sound:Destroy()
	end
	table.clear(self._sounds)
	for _, attachment in self._gateAttachments do
		attachment:Destroy()
	end
	table.clear(self._gateAttachments)
	table.clear(self._gateSounds)
	for _, slot in self._splashSlots do
		slot.attachment:Destroy()
	end
	table.clear(self._splashSlots)
	table.clear(self._feet)
end

return WorldView
