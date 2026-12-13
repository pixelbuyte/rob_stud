--!strict
-- CinematicController: starts the companion unlock cinematics and shows the HQ partner vignette.
-- Client only and purely visual: it never fires a remote, and nothing it plays counts for anything.
--
--   CinematicCue (server -> client, src/shared/Net.luau):
--     "unlock"(id, look?)   a companion was bought (ShopSystem). Plays UnlockCinematic.play(id, look) once
--                           the player is in the HQ (CinematicConfig.Trigger.PlayIn); a purchase made
--                           elsewhere waits. A match that starts mid-cinematic cuts it; it plays again on
--                           the next return to the HQ.
--     "replay"(id, look?)   /cwunlock (Studio): plays at once wherever the player is.
--     "partner"(cairnLook, aerieLook) | "rivals"(id) | "stop"   /cwvignette (Studio): a vignette in front
--                           of the player for CinematicConfig.HQVignette.DevSeconds.
--   HQ partner vignette: while the player is in the HQ and owns both Cairn and Aerie, Aerie perches on
--   Cairn's antlers on the open floor at CinematicConfig.HQVignette.Position, in the looks the player picked
--   (CompanionLook_<id>). Its actors never collide or take queries, and it hides if a spawn pad or a prompt
--   is within ClearRadius of that spot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("CrosswireShared")
local Net = require(Shared.Net)
local CinematicConfig = require(Shared.CinematicConfig)
local Cinematics = script.Parent.Parent:WaitForChild("Cinematics")
local UnlockCinematic = require(Cinematics:WaitForChild("UnlockCinematic"))
local CompanionVignettes = require(Cinematics:WaitForChild("CompanionVignettes"))

local player = Players.LocalPlayer
local TRIGGER = CinematicConfig.Trigger
local HQV = CinematicConfig.HQVignette
local VARIANTS = CinematicConfig.Variants

local HQ_MODEL_NAME = "BlacklineHQ" -- Map/HQBuilder.NAME
local FOLDER_NAME = "CinematicVignettes"
local MAX_ARG_LENGTH = 16

type Handle = CompanionVignettes.Handle
type Pending = { id: string, look: string?, now: boolean }

local Controller = {}

local pending: { Pending } = {}
local worker: thread? = nil
local playing: Pending? = nil
local interrupted = false

local hqHandle: Handle? = nil
local hqKey = ""
local devHandle: Handle? = nil
local warnedBlocked = false

local function flowAllows(): boolean
	local flow = player:GetAttribute("FlowState")
	return typeof(flow) == "string" and TRIGGER.PlayIn[flow] == true
end

local function knownId(value: any): string?
	if typeof(value) ~= "string" or #value > MAX_ARG_LENGTH then
		return nil
	end
	return if VARIANTS[value] then value else nil
end

local function knownLook(id: string, value: any): string?
	if typeof(value) ~= "string" or #value > MAX_ARG_LENGTH then
		return nil
	end
	return if table.find(VARIANTS[id], value) then value else nil
end

----------------------------------------------------------------------------------------------------
-- Unlock cinematics: one worker plays the waiting unlocks in order.

local clearHQ: () -> ()
local refreshHQ: () -> ()

-- The first waiting entry that may play now: a replay (now = true) anywhere, an unlock only in the HQ.
local function nextPlayable(): Pending?
	local allowed = flowAllows()
	for _, entry in pending do
		if entry.now or allowed then
			return entry
		end
	end
	return nil
end

local function pump()
	-- task.spawn runs the worker at once: when it finishes without yielding, `worker` holds a dead thread.
	local running = worker
	if running and coroutine.status(running) ~= "dead" then
		return
	end
	worker = task.spawn(function()
		while true do
			if not nextPlayable() then
				break
			end
			task.wait(TRIGGER.SettleSeconds)
			-- the queue or the flow may have changed while settling: look again
			local entry = nextPlayable()
			if not entry then
				break
			end
			local index = table.find(pending, entry)
			if index then
				table.remove(pending, index)
			end
			playing = entry
			interrupted = false
			clearHQ() -- the HQ vignette's actors would only cost frames behind the cinematic
			local ok, err = pcall(UnlockCinematic.play, entry.id, entry.look)
			if not ok then
				warn("[CinematicController] " .. tostring(err))
			end
			playing = nil
			refreshHQ()
			if interrupted then
				-- Cut by a match start: it plays again from the start back in the HQ.
				table.insert(pending, 1, { id = entry.id, look = entry.look, now = false })
				interrupted = false
			end
		end
	end)
end

local function enqueue(id: string, look: string?, now: boolean)
	for _, entry in pending do
		if entry.id == id and entry.look == look then
			return -- already waiting
		end
	end
	if not now and #pending >= TRIGGER.MaxWaiting then
		table.remove(pending, 1)
	end
	table.insert(pending, { id = id, look = look, now = now })
	pump()
end

local function onFlowChanged()
	if flowAllows() then
		pump()
	else
		local current = playing
		if current and not current.now then
			interrupted = true
			UnlockCinematic.cancelAll()
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Vignettes

local function vignetteFolder(): Folder
	local existing = workspace:FindFirstChild(FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	folder.Parent = workspace
	return folder
end

local function owns(id: string): boolean
	local owned = player:GetAttribute("Owned")
	return typeof(owned) == "string" and string.find("," .. owned .. ",", ",pet_" .. id .. ",", 1, true) ~= nil
end

local function lookOf(id: string): string
	local value = player:GetAttribute("CompanionLook_" .. id)
	return knownLook(id, value) or VARIANTS[id][1]
end

local function flat(v: Vector3): Vector3?
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 1e-3 then f.Unit else nil
end

-- Where the HQ vignette stands: the configured spot snapped onto the HQ floor, facing the room. Nil when
-- the HQ is not there (yet) or a spawn pad / prompt is too close.
local function hqPlace(): CFrame?
	local hq = workspace:FindFirstChild(HQ_MODEL_NAME)
	if not hq then
		return nil
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { hq }
	local hit = workspace:Raycast(HQV.Position, Vector3.new(0, -HQV.FloorProbe, 0), params)
	if not hit then
		return nil
	end
	local at = hit.Position
	for _, item in hq:GetDescendants() do
		local point: Vector3? = nil
		if item:IsA("ProximityPrompt") then
			local holder = item.Parent
			if holder and holder:IsA("BasePart") then
				point = holder.Position
			elseif holder and holder:IsA("Attachment") then
				point = holder.WorldPosition
			end
		elseif item:IsA("BasePart") and item:GetAttribute("HQSpawn") == true then
			point = item.Position
		end
		if point and (Vector3.new(point.X, at.Y, point.Z) - at).Magnitude < HQV.ClearRadius then
			if not warnedBlocked then
				warnedBlocked = true
				warn("[CinematicController] HQ vignette spot is too close to " .. item:GetFullName() .. "; not shown")
			end
			return nil
		end
	end
	local facing = flat(HQV.FaceToward - at) or Vector3.new(1, 0, 0)
	return CFrame.lookAt(at, at + facing)
end

clearHQ = function()
	local handle = hqHandle
	hqHandle = nil
	hqKey = ""
	if handle then
		handle:destroy()
	end
end

-- The last hqPlace() miss: which HQ model it was for and when. While the same HQ model is there, the
-- raycast and the walk over all its descendants run again only every HQV.BlockedRetrySeconds.
local blockedHQ: Instance? = nil
local blockedAt = 0

refreshHQ = function()
	local wanted = flowAllows() and owns("Cairn") and owns("Aerie") and playing == nil and not UnlockCinematic.isPlaying()
	if not wanted then
		clearHQ()
		return
	end
	local key = lookOf("Cairn") .. "|" .. lookOf("Aerie")
	local handle = hqHandle
	if handle and handle:isAlive() and hqKey == key then
		return
	end
	clearHQ()
	local hq = workspace:FindFirstChild(HQ_MODEL_NAME)
	if hq and hq == blockedHQ and os.clock() - blockedAt < HQV.BlockedRetrySeconds then
		return
	end
	local at = hqPlace()
	if not at then
		blockedHQ = hq
		blockedAt = os.clock()
		return
	end
	blockedHQ = nil
	hqHandle = CompanionVignettes.partner(vignetteFolder(), at, { Cairn = lookOf("Cairn"), Aerie = lookOf("Aerie") })
	hqKey = key
end

local function clearDev()
	local handle = devHandle
	devHandle = nil
	if handle then
		handle:destroy()
	end
end

local function devPlace(): CFrame?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (root and root:IsA("BasePart")) then
		return nil
	end
	local forward = flat(root.CFrame.LookVector) or Vector3.new(0, 0, -1)
	local ahead = root.Position + forward * HQV.DevDistance
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character :: Model, vignetteFolder() }
	local hit = workspace:Raycast(ahead + Vector3.new(0, HQV.FloorProbe / 2, 0), Vector3.new(0, -HQV.FloorProbe * 2, 0), params)
	local at = if hit then hit.Position else ahead - Vector3.new(0, 3, 0)
	return CFrame.lookAt(at, at - forward) -- facing the player
end

local function showDev(kind: string, a: any, b: any)
	clearDev()
	if kind == "stop" then
		return
	end
	local at = devPlace()
	if not at then
		warn("[CinematicController] no character to place the vignette in front of")
		return
	end
	local handle: Handle
	if kind == "partner" then
		handle = CompanionVignettes.partner(vignetteFolder(), at, {
			Cairn = knownLook("Cairn", a) or VARIANTS.Cairn[1],
			Aerie = knownLook("Aerie", b) or VARIANTS.Aerie[1],
		})
	else
		local id = knownId(a)
		if not id then
			return
		end
		handle = CompanionVignettes.rivals(id, vignetteFolder(), at)
	end
	devHandle = handle
	task.delay(HQV.DevSeconds, function()
		if devHandle == handle then
			clearDev()
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Cues

local function onCue(kind: any, a: any, b: any)
	if typeof(kind) ~= "string" then
		return
	end
	if kind == "unlock" or kind == "replay" then
		local id = knownId(a)
		if id then
			enqueue(id, knownLook(id, b), kind == "replay")
		end
	elseif kind == "partner" or kind == "rivals" or kind == "stop" then
		showDev(kind, a, b)
	end
end

function Controller.init()
	vignetteFolder()
end

function Controller.start()
	Net.event("CinematicCue").OnClientEvent:Connect(onCue)
	player:GetAttributeChangedSignal("FlowState"):Connect(function()
		onFlowChanged()
		refreshHQ()
	end)
	for _, attribute in { "Owned", "CompanionLook_Cairn", "CompanionLook_Aerie" } do
		player:GetAttributeChangedSignal(attribute):Connect(refreshHQ)
	end
	-- The HQ model can stream in after start; a cheap periodic re-check also revives a vignette whose
	-- parent folder was removed.
	while true do
		refreshHQ()
		task.wait(HQV.RefreshSeconds)
	end
end

return Controller
