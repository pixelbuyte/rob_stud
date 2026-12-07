--!strict
-- CraneView: this client's one visible rendering of the crane rig and rescue pod, posed every frame from the plan.
-- Owns the local rig and pod copies, the operator's target preview, ping beacons, and cue sounds and pulses.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local CraneMath = require(Shared:WaitForChild("CraneMath"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local RigPose = require(Shared:WaitForChild("RigPose"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))
local Theme = require(Shared:WaitForChild("Theme"))

local ClientState = require(script.Parent.ClientState)
local InputController = require(script.Parent.InputController)

type Snapshot = RoundTypes.Snapshot
type Segment = RoundTypes.Segment
type Payload = { [string]: any }

-- Visual detail only. Gameplay tuning lives in GameConfig; layout lives in MapSpec.
local LOCAL_FOLDER_NAME = "TideliftLocalView"
local RIG_PART_NAMES = { "Bridge", "Trolley", "Cable", "Hook" }
local POD_ID = MapSpec.Pod.id
local ORIGINAL_ATTRIBUTE = "TideliftLocalOriginal" -- client-only attribute: what a hidden server instance looked like
local STRIP_CLASSES = { "ProximityPrompt", "ClickDetector", "BaseScript" } -- never carried into local copies
local WAIT_STEP_SECONDS = 5 -- WaitForChild timeout per try (no infinite-yield warnings, notices a removed parent)
local REBIND_RETRY_SECONDS = 1
local CABLE_THICKNESS = MapSpec.CraneRig.cableThickness
local CABLE_EPSILON = 1e-3
local POD_HANG = Vector3.new(0, GameConfig.PodHeight, 0)
local AXIS_UP = CFrame.Angles(0, 0, math.rad(90)) -- turns a cylinder's axis (local X) to world Y
local DISC_MATCH_DISTANCE = 0.5 -- a marker disc within this of a socket belongs to that target

-- Target preview ring: lies on the target, just above its marker disc (0.1 thick, resting on the floor).
local RING_THICKNESS = 0.12
local RING_EXTRA_DIAMETER = 2
local RING_LIFT = 0.13 + RING_THICKNESS / 2
local DEFAULT_DISC_DIAMETER = 10
local RING_TRANSPARENCY = 0.35
-- Selection acknowledgement: one short fade from this value back to RING_TRANSPARENCY, then the ring is static.
local RING_ACK_TRANSPARENCY = 0.6
local RING_ACK_INFO = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local RING_LABEL_HEIGHT = 5
local TARGET_LABEL_SIZE = UDim2.fromOffset(220, 40)

-- Ping beacons
local PING_POOL_SIZE = 4 -- one active ping per player, up to 4 players
local BEACON_WIDTH = 0.6
local BEACON_HEIGHT = 18
local BEACON_TRANSPARENCY = 0.45
local BEACON_STACK_STEP = 0.9 -- side offset for a second ping on the same target (no coplanar faces)
local PING_LABEL_SIZE = UDim2.fromOffset(220, 34)
local PING_LABEL_GAP = 1.5
local PING_LABEL_STACK = 2.2

-- Labels
local LABEL_TEXT_MIN = 12
local LABEL_TEXT_MAX = 22
local LABEL_PADDING_X = UDim.new(0, 10)
local LABEL_PADDING_Y = UDim.new(0, 4)

-- Cues
local HIGHLIGHT_FILL_TRANSPARENCY = 0.5
local LATCH_HOLD_SECONDS = 0.1
local LATCH_FADE_INFO = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local SEATED_HOLD_SECONDS = 1
local SEATED_FADE_INFO = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local PAD_FADE_INFO = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local DEFAULT_PAD_NAME = "FerryLandingPad"
local SOUND_PREFIX = "TideliftCue"

type CueSound = { id: string, volume: number, speed: number? }

-- Built-in client sounds only (no external asset ids).
local CUE_SOUNDS: { [string]: CueSound } = {
	Latch = { id = "rbxasset://sounds/clickfast.wav", volume = 0.6 },
	Seated = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.7 },
	Denied = { id = "rbxasset://sounds/button.wav", volume = 0.25 }, -- quiet: a nudge, not an alarm
	Ping = { id = "rbxasset://sounds/swoosh.wav", volume = 0.5 },
	-- Final-minute warning: the Seated ping pitched down so the two never read as the same event.
	TimeWarning = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.8, speed = 0.7 },
}

local TARGETS: { [string]: MapSpec.TargetSpec } = {}
local TARGET_DISCS: { [string]: MapSpec.DiscSpec } = {}
for _, target in MapSpec.Targets do
	TARGETS[target.id] = target
	for _, disc in MapSpec.Discs do
		if (disc.center - target.socket).Magnitude < DISC_MATCH_DISTANCE then
			TARGET_DISCS[target.id] = disc
		end
	end
end

type RigParts = { bridge: BasePart, trolley: BasePart, cable: BasePart, hook: BasePart }

type ServerParts = {
	runtime: Instance,
	rigModel: Instance,
	rig: RigParts,
	podModel: Model,
}

-- One bound copy of the server runtime: the server instances we hide and the local copies we draw.
type Binding = {
	runtime: Instance,
	serverRig: Instance,
	serverPod: Model,
	rig: RigParts, -- local copies
	pod: Model, -- local copy
	connections: { RBXScriptConnection },
}

type PingSlot = {
	beacon: Part,
	billboard: BillboardGui,
	label: TextLabel,
	active: boolean,
	expiresAt: number,
}

type CraneViewFields = {
	_state: ClientState.ClientState,
	_input: InputController.InputController,
	_alive: boolean,
	_folder: Folder,
	_binding: Binding?,
	_bindThread: thread?,
	_connections: { RBXScriptConnection },
	_signalConnections: { Signal.Connection },
	_roundId: number?,
	_lastPose: Vector3?,
	_lastCableLength: number,
	_lastPodPivot: CFrame?,
	_ring: Part,
	_ringLabel: TextLabel,
	_ringTween: Tween,
	_previewTargetId: string?, -- non-nil while the preview is shown
	_pingSlots: { PingSlot },
	_highlight: Highlight,
	_highlightTween: Tween?,
	_highlightToken: number, -- bumped by every new pulse or stop; stale delayed steps do nothing
	_padOriginals: { [BasePart]: Color3 },
	_padTween: Tween?,
	_padToken: number,
	_sounds: { [string]: Sound },
}

local CraneView = {}
CraneView.__index = CraneView

export type CraneView = typeof(setmetatable({} :: CraneViewFields, CraneView))

local warned: { [string]: boolean } = {}
local function warnOnce(message: string)
	if not warned[message] then
		warned[message] = true
		warn("[Tidelift] CraneView: " .. message)
	end
end

local function forTree(root: Instance, fn: (Instance) -> ())
	fn(root)
	for _, descendant in root:GetDescendants() do
		fn(descendant)
	end
end

-- Hides one server instance on this client only. The server never writes these properties, so the
-- override sticks. The original value is kept in a client-side attribute so copies and destroy() can
-- restore it.
local function hideLocally(instance: Instance)
	if instance:IsA("LayerCollector") then -- SurfaceGui, BillboardGui
		if instance:GetAttribute(ORIGINAL_ATTRIBUTE) == nil then
			instance:SetAttribute(ORIGINAL_ATTRIBUTE, instance.Enabled)
		end
		instance.Enabled = false
	elseif instance:IsA("BasePart") or instance:IsA("Decal") then -- Texture is a Decal too
		local surface = instance :: any -- both classes carry a number Transparency
		if surface:GetAttribute(ORIGINAL_ATTRIBUTE) == nil then
			surface:SetAttribute(ORIGINAL_ATTRIBUTE, surface.Transparency)
		end
		surface.Transparency = 1
	end
end

local function restoreLocally(instance: Instance)
	local original: any = instance:GetAttribute(ORIGINAL_ATTRIBUTE)
	if original == nil then
		return
	end
	if instance:IsA("LayerCollector") then
		if typeof(original) == "boolean" then
			instance.Enabled = original
		end
	elseif instance:IsA("BasePart") or instance:IsA("Decal") then
		if typeof(original) == "number" then
			local surface = instance :: any -- both classes carry a number Transparency
			surface.Transparency = original
		end
	end
	instance:SetAttribute(ORIGINAL_ATTRIBUTE, nil)
end

-- Local copy of a server instance: original look restored, interactive and script children removed,
-- anchored and out of collision, touch and raycasts (so it never blocks the camera or players).
local function cloneLocal(original: Instance): Instance?
	local copy = (original:Clone() :: any) :: Instance?
	if copy == nil then
		return nil -- Archivable = false
	end
	for _, descendant in copy:GetDescendants() do
		for _, className in STRIP_CLASSES do
			if descendant:IsA(className) then
				descendant:Destroy()
				break
			end
		end
	end
	forTree(copy, function(instance: Instance)
		restoreLocally(instance)
		if instance:IsA("BasePart") then
			instance.Anchored = true
			instance.CanCollide = false
			instance.CanQuery = false
			instance.CanTouch = false
		end
	end)
	return copy
end

local function newLocalPart(name: string, color: Color3, transparency: number): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = Enum.PartType.Cylinder
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.SmoothPlastic
	part.Color = color
	part.Transparency = transparency
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	return part
end

-- A world label: BaseDark panel, one 1 px Accent stroke, Theme font, always readable on top.
local function newLabel(name: string, size: UDim2, font: Enum.Font): (BillboardGui, TextLabel)
	local billboard = Instance.new("BillboardGui")
	billboard.Name = name
	billboard.Size = size
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0

	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundColor3 = Theme.BaseDark
	label.BackgroundTransparency = Theme.PanelTransparency
	label.BorderSizePixel = 0
	label.Font = font
	label.Text = ""
	label.TextColor3 = Theme.Text
	label.TextScaled = true
	label.Parent = billboard

	local corner = Instance.new("UICorner")
	corner.CornerRadius = Theme.CornerRadius
	corner.Parent = label

	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = Theme.Accent
	stroke.Thickness = 1
	stroke.Parent = label

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = LABEL_PADDING_X
	padding.PaddingRight = LABEL_PADDING_X
	padding.PaddingTop = LABEL_PADDING_Y
	padding.PaddingBottom = LABEL_PADDING_Y
	padding.Parent = label

	local textSize = Instance.new("UITextSizeConstraint")
	textSize.MinTextSize = LABEL_TEXT_MIN
	textSize.MaxTextSize = LABEL_TEXT_MAX
	textSize.Parent = label

	return billboard, label
end

-- The last Release segment of `plan` that has finished by server time `t`, if any.
local function finishedRelease(plan: { Segment }, t: number): Segment?
	local found: Segment? = nil
	for _, segment in plan do
		if segment.kind == "Release" and segment.t0 + segment.duration <= t then
			found = segment
		end
	end
	return found
end

-- Where the local pod belongs at server time `t`, given the hook pose and carrying flag from the plan.
local function podPivot(snapshot: Snapshot, pose: Vector3, carrying: boolean, t: number): CFrame?
	local pod: RoundTypes.PodSnapshot? = nil
	for _, entry in snapshot.pods do
		if entry.id == POD_ID then
			pod = entry
			break
		end
	end
	if pod == nil then
		return nil
	end
	local plan = snapshot.crane.plan
	-- A delivered pod is never carried again; otherwise the plan leads (it knows the latch before the
	-- Hooked snapshot arrives) and an idle loaded hook keeps the pod.
	if pod.state ~= "Delivered" and (carrying or (pod.state == "Hooked" and #plan == 0)) then
		return RigPose.carriedPodPivot(pose)
	end
	-- Bridges the gap between the end of the Release pause and the Delivered snapshot.
	local release = finishedRelease(plan, t)
	if release ~= nil then
		return CFrame.new(release.to - POD_HANG)
	end
	local target = TARGETS[pod.targetId]
	if target == nil then
		return nil
	end
	return RigPose.restingPodPivot(target.socket)
end

function CraneView.new(state: ClientState.ClientState, input: InputController.InputController): CraneView
	-- One rendering path per player: a leftover local view would draw a second rig.
	local stale = Workspace:FindFirstChild(LOCAL_FOLDER_NAME)
	if stale then
		stale:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = LOCAL_FOLDER_NAME
	folder.Parent = Workspace

	local ring = newLocalPart("TargetRing", Theme.Accent, RING_TRANSPARENCY)
	local ringBillboard, ringLabel = newLabel("TargetLabel", TARGET_LABEL_SIZE, Theme.FontHeading)
	ringBillboard.StudsOffset = Vector3.new(0, RING_LABEL_HEIGHT, 0)
	ringBillboard.Parent = ring
	local ringTween = TweenService:Create(ring, RING_ACK_INFO, { Transparency = RING_TRANSPARENCY })

	local highlight = Instance.new("Highlight")
	highlight.Name = "PodCue"
	highlight.Enabled = false
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.FillTransparency = 1
	highlight.OutlineTransparency = 1
	highlight.Parent = folder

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
		sound.SoundId = spec.id
		sound.Volume = spec.volume
		sound.PlaybackSpeed = spec.speed or 1
		sound.Looped = false
		sounds[name] = sound
	end

	local self = setmetatable(
		{
			_state = state,
			_input = input,
			_alive = true,
			_folder = folder,
			_binding = nil,
			_bindThread = nil,
			_connections = {},
			_signalConnections = {},
			_roundId = nil,
			_lastPose = nil,
			_lastCableLength = -1,
			_lastPodPivot = nil,
			_ring = ring,
			_ringLabel = ringLabel,
			_ringTween = ringTween,
			_previewTargetId = nil,
			_pingSlots = {},
			_highlight = highlight,
			_highlightTween = nil,
			_highlightToken = 0,
			_padOriginals = {},
			_padTween = nil,
			_padToken = 0,
			_sounds = sounds,
		} :: CraneViewFields,
		CraneView
	)

	for _ = 1, PING_POOL_SIZE do
		self:_newPingSlot()
	end

	table.insert(
		self._signalConnections,
		state.Changed:Connect(function()
			self:_onChanged()
		end)
	)
	table.insert(
		self._signalConnections,
		state.Cue:Connect(function(name: RoundTypes.CueName, payload: Payload?)
			self:_onCue(name, payload)
		end)
	)
	table.insert(
		self._signalConnections,
		input.SelectionChanged:Connect(function()
			-- Also fires when a cycle press keeps the same target: replay the ring fade as an acknowledgement.
			self:_refreshPreview(true)
		end)
	)
	table.insert(
		self._connections,
		RunService.Heartbeat:Connect(function()
			self:_render()
		end)
	)

	self:_onChanged()
	self:_startBinding()
	return self
end

-- Binding the server runtime ------------------------------------------------------------------------

-- Waits for parent[name] while the view is alive and `parent` is still in the Workspace.
function CraneView._waitChild(self: CraneView, parent: Instance, name: string): Instance?
	while self._alive and (parent == Workspace or parent:IsDescendantOf(Workspace)) do
		local child = parent:WaitForChild(name, WAIT_STEP_SECONDS) :: Instance?
		if child ~= nil then
			return child
		end
	end
	return nil
end

function CraneView._waitForServerParts(self: CraneView): ServerParts?
	local runtime = self:_waitChild(Workspace, MapSpec.RuntimeFolderName)
	if runtime == nil then
		return nil
	end
	local craneFolder = self:_waitChild(runtime, "Crane")
	if craneFolder == nil then
		return nil
	end
	local rigModel = self:_waitChild(craneFolder, "CraneRig")
	if rigModel == nil then
		return nil
	end
	local found: { [string]: BasePart } = {}
	for _, name in RIG_PART_NAMES do
		local part = self:_waitChild(rigModel, name)
		if part == nil then
			return nil
		end
		if not part:IsA("BasePart") then
			warnOnce("CraneRig." .. name .. " is not a BasePart")
			return nil
		end
		found[name] = part :: BasePart
	end
	local podsFolder = self:_waitChild(runtime, "Pods")
	if podsFolder == nil then
		return nil
	end
	local podModel = self:_waitChild(podsFolder, POD_ID)
	if podModel == nil then
		return nil
	end
	if not podModel:IsA("Model") then
		warnOnce("Pods." .. POD_ID .. " is not a Model")
		return nil
	end
	-- The pivot part: a copy made before it arrives would have no PrimaryPart.
	if self:_waitChild(podModel, "Base") == nil then
		return nil
	end
	return {
		runtime = runtime,
		rigModel = rigModel,
		rig = { bridge = found.Bridge, trolley = found.Trolley, cable = found.Cable, hook = found.Hook },
		podModel = podModel :: Model,
	}
end

-- Runs in its own thread. Exits once bound or when the view is destroyed; every pass yields.
function CraneView._waitAndBind(self: CraneView)
	if not game:IsLoaded() then
		game.Loaded:Wait()
	end
	while self._alive and self._binding == nil do
		local parts = self:_waitForServerParts()
		if parts ~= nil and self._alive and parts.runtime:IsDescendantOf(Workspace) then
			self:_bind(parts)
		end
		if self._binding == nil then
			task.wait(REBIND_RETRY_SECONDS)
		end
	end
end

function CraneView._startBinding(self: CraneView)
	if not self._alive then
		return
	end
	local thread = self._bindThread
	if thread ~= nil and coroutine.status(thread) ~= "dead" then
		return
	end
	self._bindThread = task.spawn(function()
		self:_waitAndBind()
	end)
end

function CraneView._bind(self: CraneView, parts: ServerParts)
	-- Copy first, while the originals still look like the server built them; then hide the originals.
	local bridge = cloneLocal(parts.rig.bridge)
	local trolley = cloneLocal(parts.rig.trolley)
	local cable = cloneLocal(parts.rig.cable)
	local hook = cloneLocal(parts.rig.hook)
	local pod = cloneLocal(parts.podModel)
	if bridge == nil or trolley == nil or cable == nil or hook == nil or pod == nil then
		warnOnce("server rig or pod is not Archivable; cannot draw local copies")
		return
	end
	local rig: RigParts = {
		bridge = bridge :: BasePart,
		trolley = trolley :: BasePart,
		cable = cable :: BasePart,
		hook = hook :: BasePart,
	}
	local podCopy = pod :: Model
	rig.bridge.Parent = self._folder
	rig.trolley.Parent = self._folder
	rig.cable.Parent = self._folder
	rig.hook.Parent = self._folder
	podCopy.Parent = self._folder

	forTree(parts.rigModel, hideLocally)
	forTree(parts.podModel, hideLocally)

	local binding: Binding = {
		runtime = parts.runtime,
		serverRig = parts.rigModel,
		serverPod = parts.podModel,
		rig = rig,
		pod = podCopy,
		connections = {},
	}

	-- Parts that (re)arrive later, e.g. through streaming, are hidden too.
	table.insert(binding.connections, parts.rigModel.DescendantAdded:Connect(hideLocally))
	table.insert(
		binding.connections,
		parts.podModel.DescendantAdded:Connect(function(descendant: Instance)
			self:_onServerPodDescendant(binding, descendant)
		end)
	)
	-- A rebuilt runtime (MapBuilder.build replaces the whole folder) means new server instances.
	local function onAncestryChanged()
		if self._binding ~= binding then
			return
		end
		local inWorld = binding.runtime:IsDescendantOf(Workspace)
			and binding.serverRig:IsDescendantOf(Workspace)
			and binding.serverPod:IsDescendantOf(Workspace)
		if not inWorld then
			self:_rebind()
		end
	end
	table.insert(binding.connections, parts.runtime.AncestryChanged:Connect(onAncestryChanged))
	table.insert(binding.connections, parts.rigModel.AncestryChanged:Connect(onAncestryChanged))
	table.insert(binding.connections, parts.podModel.AncestryChanged:Connect(onAncestryChanged))

	self._binding = binding
	self._lastPose = nil
	self._lastPodPivot = nil
	self._lastCableLength = -1
end

-- A server pod part that arrives after binding: copy it into the local pod if it is new, then hide it.
function CraneView._onServerPodDescendant(self: CraneView, binding: Binding, descendant: Instance)
	if self._binding == binding and descendant:IsA("BasePart") and descendant.Parent == binding.serverPod then
		if binding.serverPod.PrimaryPart ~= nil and binding.pod:FindFirstChild(descendant.Name) == nil then
			local copy = cloneLocal(descendant)
			if copy ~= nil and copy:IsA("BasePart") then
				local relative = binding.serverPod:GetPivot():ToObjectSpace(descendant.CFrame)
				copy.CFrame = binding.pod:GetPivot() * relative
				copy.Parent = binding.pod
			end
		end
	end
	hideLocally(descendant)
end

function CraneView._rebind(self: CraneView)
	if not self._alive then
		return
	end
	self:_unbind()
	self:_startBinding()
end

function CraneView._unbind(self: CraneView)
	local binding = self._binding
	if binding == nil then
		return
	end
	self._binding = nil
	for _, connection in binding.connections do
		connection:Disconnect()
	end
	table.clear(binding.connections)
	self:_stopHighlight()
	self._highlight.Adornee = nil
	self:_restorePads()
	table.clear(self._padOriginals)
	-- Hand drawing back to the server instances (harmless for ones that are already gone).
	forTree(binding.serverRig, restoreLocally)
	forTree(binding.serverPod, restoreLocally)
	binding.rig.bridge:Destroy()
	binding.rig.trolley:Destroy()
	binding.rig.cable:Destroy()
	binding.rig.hook:Destroy()
	binding.pod:Destroy()
	self._lastPose = nil
	self._lastPodPivot = nil
	self._lastCableLength = -1
end

-- Per frame ------------------------------------------------------------------------------------------

-- Poses the local rig and pod for the current server time. Writes only when something moved.
function CraneView._render(self: CraneView)
	if not self._alive then
		return
	end
	local t = Workspace:GetServerTimeNow()
	self:_expirePings(t)

	local binding = self._binding
	local snapshot = self._state.snapshot
	if binding == nil or snapshot == nil then
		return
	end
	local crane = snapshot.crane
	if typeof(crane.restPosition) ~= "Vector3" then
		return
	end
	local pose, carrying = CraneMath.poseAt(crane.plan, crane.restPosition, t)
	if pose ~= self._lastPose then
		self._lastPose = pose
		local frames = RigPose.compute(pose)
		local rig = binding.rig
		rig.bridge.CFrame = frames.bridge
		rig.trolley.CFrame = frames.trolley
		rig.hook.CFrame = frames.hook
		-- Size before CFrame so the cable ends exactly on the computed frame.
		if math.abs(frames.cableLength - self._lastCableLength) > CABLE_EPSILON then
			self._lastCableLength = frames.cableLength
			rig.cable.Size = Vector3.new(CABLE_THICKNESS, frames.cableLength, CABLE_THICKNESS)
		end
		rig.cable.CFrame = frames.cable
	end

	local pivot = podPivot(snapshot, pose, carrying, t)
	if pivot ~= nil and pivot ~= self._lastPodPivot then
		self._lastPodPivot = pivot
		binding.pod:PivotTo(pivot)
	end
end

-- Snapshot -------------------------------------------------------------------------------------------

function CraneView._onChanged(self: CraneView)
	if not self._alive then
		return
	end
	local snapshot = self._state.snapshot
	if snapshot == nil then
		self:_hidePreview()
		return
	end
	if snapshot.roundId ~= self._roundId then
		-- A new round (Run Again) ends every light effect from the last one.
		self._roundId = snapshot.roundId
		self:_endEffects()
	end
	self:_refreshPreview(false)
	self:_refreshPings(snapshot)
end

-- Target preview -------------------------------------------------------------------------------------

function CraneView._hidePreview(self: CraneView)
	if self._previewTargetId == nil then
		return
	end
	self._previewTargetId = nil
	self._ringTween:Cancel()
	self._ring.Parent = nil
end

-- Ring and "Target: <label>" on the selected target, only while this player operates the crane.
function CraneView._refreshPreview(self: CraneView, acknowledge: boolean)
	if not self._alive then
		return
	end
	local targetId = self._input:getSelectedTarget()
	local target = if targetId ~= nil then TARGETS[targetId] else nil
	if target == nil or self._state.snapshot == nil or not self._state:isOperator() then
		self:_hidePreview()
		return
	end
	local wasVisible = self._previewTargetId ~= nil
	local restart = acknowledge or not wasVisible
	if self._previewTargetId ~= target.id then
		local disc = TARGET_DISCS[target.id]
		local diameter = (if disc ~= nil then disc.diameter else DEFAULT_DISC_DIAMETER) + RING_EXTRA_DIAMETER
		local ring = self._ring
		ring.Size = Vector3.new(RING_THICKNESS, diameter, diameter)
		ring.CFrame = CFrame.new(target.socket + Vector3.new(0, RING_LIFT, 0)) * AXIS_UP
		self._ringLabel.Text = "Target: " .. target.label
		self._previewTargetId = target.id
		restart = true
	end
	if not wasVisible then
		self._ring.Parent = self._folder
	end
	if restart then
		self._ringTween:Cancel()
		self._ring.Transparency = RING_ACK_TRANSPARENCY
		self._ringTween:Play()
	end
end

-- Pings ----------------------------------------------------------------------------------------------

function CraneView._newPingSlot(self: CraneView): PingSlot
	local beacon = newLocalPart("PingBeacon", Theme.Accent, BEACON_TRANSPARENCY)
	beacon.Size = Vector3.new(BEACON_HEIGHT, BEACON_WIDTH, BEACON_WIDTH)
	local billboard, label = newLabel("PingLabel", PING_LABEL_SIZE, Theme.FontBody)
	billboard.StudsOffset = Vector3.new(0, BEACON_HEIGHT / 2 + PING_LABEL_GAP, 0)
	billboard.Parent = beacon
	local slot: PingSlot = {
		beacon = beacon,
		billboard = billboard,
		label = label,
		active = false,
		expiresAt = 0,
	}
	table.insert(self._pingSlots, slot)
	return slot
end

function CraneView._showPing(
	self: CraneView,
	slot: PingSlot,
	ping: RoundTypes.PingSnapshot,
	target: MapSpec.TargetSpec,
	stack: number
)
	local center = target.socket + Vector3.new(stack * BEACON_STACK_STEP, BEACON_HEIGHT / 2, 0)
	slot.beacon.CFrame = CFrame.new(center) * AXIS_UP
	slot.billboard.StudsOffset = Vector3.new(0, BEACON_HEIGHT / 2 + PING_LABEL_GAP + stack * PING_LABEL_STACK, 0)
	local action = if target.kind == "Drop" then "drop here" else "hook here"
	slot.label.Text = tostring(ping.name) .. ": " .. action
	slot.expiresAt = ping.expiresAt
	if not slot.active then
		slot.active = true
		slot.beacon.Parent = self._folder
	end
end

function CraneView._hidePing(_self: CraneView, slot: PingSlot)
	if slot.active then
		slot.active = false
		slot.beacon.Parent = nil
	end
end

-- Shows every unexpired snapshot ping (stable order by userId) and parks the unused pooled slots.
function CraneView._refreshPings(self: CraneView, snapshot: Snapshot)
	local now = Workspace:GetServerTimeNow()
	local live: { RoundTypes.PingSnapshot } = {}
	for _, ping in snapshot.pings do
		if TARGETS[ping.targetId] ~= nil and ping.expiresAt > now then
			table.insert(live, ping)
		end
	end
	table.sort(live, function(a: RoundTypes.PingSnapshot, b: RoundTypes.PingSnapshot): boolean
		return a.userId < b.userId
	end)

	local stacks: { [string]: number } = {}
	for index, ping in live do
		local target = TARGETS[ping.targetId]
		local slot = self._pingSlots[index]
		if slot == nil then
			slot = self:_newPingSlot()
		end
		local stack = stacks[target.id] or 0
		stacks[target.id] = stack + 1
		self:_showPing(slot, ping, target, stack)
	end
	for index = #live + 1, #self._pingSlots do
		self:_hidePing(self._pingSlots[index])
	end
end

function CraneView._expirePings(self: CraneView, now: number)
	for _, slot in self._pingSlots do
		if slot.active and now >= slot.expiresAt then
			self:_hidePing(slot)
		end
	end
end

-- Cues -----------------------------------------------------------------------------------------------

function CraneView._play(self: CraneView, name: string)
	local sound = self._sounds[name]
	if sound == nil then
		return
	end
	sound.TimePosition = 0
	sound:Play()
end

function CraneView._onCue(self: CraneView, name: RoundTypes.CueName, payload: Payload?)
	if not self._alive then
		return
	end
	if name == "Latch" then
		self:_play("Latch")
		self:_pulsePod(Theme.Text, LATCH_HOLD_SECONDS, LATCH_FADE_INFO)
	elseif name == "Seated" then
		local targetId: string? = nil
		if payload ~= nil and typeof(payload.targetId) == "string" then
			targetId = payload.targetId
		end
		self:_play("Seated")
		self:_pulsePod(Theme.SignalGood, SEATED_HOLD_SECONDS, SEATED_FADE_INFO)
		self:_flashPad(targetId)
	elseif name == "Denied" then
		self:_play("Denied")
	elseif name == "Ping" then
		self:_play("Ping")
	elseif name == "TimeWarning" then
		self:_play("TimeWarning")
	end
end

function CraneView._stopHighlight(self: CraneView)
	self._highlightToken += 1
	local tween = self._highlightTween
	if tween ~= nil then
		tween:Cancel()
		self._highlightTween = nil
	end
	self._highlight.Enabled = false
end

-- Lights the local pod in `color`, holds, then fades out. A newer pulse or a new round cancels it.
function CraneView._pulsePod(self: CraneView, color: Color3, holdSeconds: number, fade: TweenInfo)
	local binding = self._binding
	if binding == nil then
		return
	end
	self:_stopHighlight()
	local token = self._highlightToken
	local roundId = self._roundId
	local highlight = self._highlight
	highlight.Adornee = binding.pod
	highlight.FillColor = color
	highlight.OutlineColor = color
	highlight.FillTransparency = HIGHLIGHT_FILL_TRANSPARENCY
	highlight.OutlineTransparency = 0
	highlight.Enabled = true

	task.delay(holdSeconds, function()
		if not self._alive or self._highlightToken ~= token or self._roundId ~= roundId then
			return
		end
		local tween = TweenService:Create(highlight, fade, { FillTransparency = 1, OutlineTransparency = 1 })
		self._highlightTween = tween
		tween:Play()
		task.delay(fade.Time, function()
			if not self._alive or self._highlightToken ~= token or self._roundId ~= roundId then
				return
			end
			highlight.Enabled = false
			self._highlightTween = nil
		end)
	end)
end

-- The landing pad disc for a drop target: Markers.<disc name>, or anywhere in the runtime folder.
function CraneView._findPad(self: CraneView, targetId: string?): BasePart?
	local binding = self._binding
	local runtime = if binding ~= nil then binding.runtime else Workspace:FindFirstChild(MapSpec.RuntimeFolderName)
	if runtime == nil then
		return nil
	end
	local padName = DEFAULT_PAD_NAME
	if targetId ~= nil then
		local disc = TARGET_DISCS[targetId]
		if disc ~= nil then
			padName = disc.name
		end
	end
	local markers = runtime:FindFirstChild("Markers")
	local pad = if markers ~= nil then markers:FindFirstChild(padName) else nil
	if pad == nil then
		pad = runtime:FindFirstChild(padName, true)
	end
	if pad ~= nil and pad:IsA("BasePart") then
		return pad :: BasePart
	end
	return nil
end

-- Puts every flashed pad back to the colour the server built it with.
function CraneView._restorePads(self: CraneView)
	self._padToken += 1
	local tween = self._padTween
	if tween ~= nil then
		tween:Cancel()
		self._padTween = nil
	end
	for pad, color in self._padOriginals do
		pad.Color = color
	end
end

-- Local-only flash of the landing pad (the server never writes its colour, so restoring is safe).
function CraneView._flashPad(self: CraneView, targetId: string?)
	local pad = self:_findPad(targetId)
	if pad == nil then
		return
	end
	self:_restorePads()
	if self._padOriginals[pad] == nil then
		self._padOriginals[pad] = pad.Color
	end
	local token = self._padToken
	local roundId = self._roundId
	pad.Color = Theme.SignalGood

	task.delay(SEATED_HOLD_SECONDS, function()
		if not self._alive or self._padToken ~= token or self._roundId ~= roundId then
			return
		end
		local original = self._padOriginals[pad]
		if original == nil then
			return
		end
		local tween = TweenService:Create(pad, PAD_FADE_INFO, { Color = original })
		self._padTween = tween
		tween:Play()
	end)
end

function CraneView._endEffects(self: CraneView)
	self:_stopHighlight()
	self:_restorePads()
end

-- Teardown -------------------------------------------------------------------------------------------

-- Stops drawing, disconnects everything, gives the server rig and pod their own look back.
function CraneView.destroy(self: CraneView)
	if not self._alive then
		return
	end
	self._alive = false
	local thread = self._bindThread
	if thread ~= nil and coroutine.status(thread) == "suspended" then
		task.cancel(thread)
	end
	self._bindThread = nil
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	for _, connection in self._signalConnections do
		connection:Disconnect()
	end
	table.clear(self._signalConnections)

	self:_hidePreview()
	self._ringTween:Cancel()
	self:_endEffects()
	self:_unbind()

	for _, slot in self._pingSlots do
		slot.beacon:Destroy()
	end
	table.clear(self._pingSlots)
	self._ring:Destroy()
	self._highlight:Destroy()
	self._folder:Destroy()
	for _, sound in self._sounds do
		sound:Destroy()
	end
	table.clear(self._sounds)
end

return CraneView
