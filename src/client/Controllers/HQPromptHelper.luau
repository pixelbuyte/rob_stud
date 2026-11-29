--!strict
-- HQ command table, client side (docs/blackline/FLOW_SPEC.md, "HQ"). Not a controller in the
-- client ORDER: FlowController requires it and calls HQPromptHelper.start() once.
--
-- * Facing check: the table has two ProximityPrompts (attribute HQAction = "Deploy" | "Loadout")
--   about 7 studs apart. Only the one the player faces (camera look, flattened) is enabled on this
--   client, and only while the player is in HQ or Queued; prompts are client-visible, so turning
--   one off here touches nobody else.
-- * Personal screen lines the server leaves to each client:
--     Screen_Deploy  "Personal"  "SEARCHING 0:12" while Queued, empty otherwise
--     Screen_Loadout "Equipped"  the local player's equipped primary (Equipped_Primary, falling
--                                back to Loadout_Primary)
--
-- API
--   HQPromptHelper.start()              idempotent; runs until stop()
--   HQPromptHelper.stop()
--   HQPromptHelper.setActive(on: boolean?)   force prompts on/off; nil = follow FlowState
--   HQPromptHelper.current(): ProximityPrompt?   the prompt shown right now

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared -- init.client waits for it before any require
local Config = require(Shared.Config)
local Registry = require(Shared.Weapons.Registry)

local HQPromptHelper = {}

local HQ_NAME = "BlacklineHQ"
local ACTION_ATTRIBUTE = "HQAction"
local UPDATE_SECONDS = 0.1
local RESCAN_SECONDS = 2
local RANGE_SLACK = 2 -- studs beyond MaxActivationDistance where a prompt can still be "chosen"

-- Optional Config.Flow.PromptFacingDot (main owns Config): how squarely the player must face a
-- tablet (dot product of the flattened look and the direction to the prompt).
local FlowConfig: any = Config.Flow
local FACING_MIN: number = if typeof(FlowConfig.PromptFacingDot) == "number" then FlowConfig.PromptFacingDot else 0.2

local player = Players.LocalPlayer
local connection: RBXScriptConnection? = nil
local override: boolean? = nil
local prompts: { ProximityPrompt } = {}
local scannedAt = -math.huge
local accumulator = 0
local shown: ProximityPrompt? = nil

local function hq(): Instance?
	return workspace:FindFirstChild(HQ_NAME)
end

local function rescan()
	scannedAt = os.clock()
	table.clear(prompts)
	local root = hq()
	if root == nil then
		return
	end
	for _, d in root:GetDescendants() do
		if d:IsA("ProximityPrompt") and typeof(d:GetAttribute(ACTION_ATTRIBUTE)) == "string" then
			table.insert(prompts, d)
		end
	end
end

local function promptPosition(prompt: ProximityPrompt): Vector3?
	local parent = prompt.Parent
	if parent == nil then
		return nil
	end
	if parent:IsA("Attachment") then
		return parent.WorldPosition
	elseif parent:IsA("BasePart") then
		return parent.Position
	elseif parent:IsA("Model") then
		return parent:GetPivot().Position
	end
	return nil
end

local function allowed(): boolean
	if override ~= nil then
		return override
	end
	local flow = player:GetAttribute("FlowState")
	return flow == "HQ" or flow == "Queued"
end

local function flat(v: Vector3): Vector3?
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude < 1e-3 then
		return nil
	end
	return f.Unit
end

local function choose(): ProximityPrompt?
	if not allowed() then
		return nil
	end
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	local camera = workspace.CurrentCamera
	if not (root and root:IsA("BasePart") and camera) then
		return nil
	end
	if camera.CameraType == Enum.CameraType.Scriptable then
		return nil -- opening shot or a menu camera: no prompts
	end
	local look = flat(camera.CFrame.LookVector)
	if look == nil then
		return nil
	end
	local best: ProximityPrompt? = nil
	local bestScore = FACING_MIN
	for _, prompt in prompts do
		local at = promptPosition(prompt)
		if at then
			local offset = at - root.Position
			local toward = flat(offset)
			local distance = Vector3.new(offset.X, 0, offset.Z).Magnitude
			if toward and distance <= prompt.MaxActivationDistance + RANGE_SLACK then
				local score = (look :: Vector3):Dot(toward)
				if score > bestScore then
					bestScore = score
					best = prompt
				end
			end
		end
	end
	return best
end

local function screenLabel(carrierName: string, labelName: string): TextLabel?
	local root = hq()
	local tableRoot = if root then root:FindFirstChild("CommandTable") else nil
	local carriers = if tableRoot then tableRoot:FindFirstChild("ScreenCarriers") else nil
	local carrier = if carriers then carriers:FindFirstChild(carrierName) else nil
	local gui = if carrier then carrier:FindFirstChild("Display") else nil
	local frame = if gui then gui:FindFirstChild("Root") else nil
	local found = if frame then frame:FindFirstChild(labelName) else nil
	return if found and found:IsA("TextLabel") then found else nil
end

local function setLabel(l: TextLabel?, text: string)
	if l and l.Text ~= text then
		l.Text = text
	end
end

local function personalize()
	local flow = player:GetAttribute("FlowState")
	local searching = ""
	if flow == "Queued" then
		local queuedAt = player:GetAttribute("QueuedAt")
		local since = if typeof(queuedAt) == "number" then math.max(0, workspace:GetServerTimeNow() - queuedAt) else 0
		local s = math.floor(since)
		searching = string.format("SEARCHING %d:%02d", s // 60, s % 60)
	end
	setLabel(screenLabel("Screen_Deploy", "Personal"), searching)

	local id = player:GetAttribute("Equipped_Primary")
	if typeof(id) ~= "string" then
		id = player:GetAttribute("Loadout_Primary")
	end
	local def = if typeof(id) == "string" then Registry.get(id) else nil
	setLabel(screenLabel("Screen_Loadout", "Equipped"), if def then string.upper(def.displayName) else "CHECK YOUR KIT")
end

local function step(dt: number)
	accumulator += dt
	if accumulator < UPDATE_SECONDS then
		return
	end
	accumulator = 0
	if os.clock() - scannedAt >= RESCAN_SECONDS then
		rescan()
	end
	local pick = choose()
	shown = pick
	for _, prompt in prompts do
		local on = prompt == pick
		if prompt.Enabled ~= on then
			prompt.Enabled = on
		end
	end
	personalize()
end

function HQPromptHelper.start()
	if connection then
		return
	end
	rescan()
	connection = RunService.Heartbeat:Connect(step)
end

function HQPromptHelper.stop()
	local c = connection
	if c then
		c:Disconnect()
		connection = nil
	end
	for _, prompt in prompts do
		prompt.Enabled = false
	end
	shown = nil
end

function HQPromptHelper.setActive(on: boolean?)
	override = on
end

function HQPromptHelper.current(): ProximityPrompt?
	return shown
end

return HQPromptHelper
