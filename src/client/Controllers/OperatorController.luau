--!strict
-- Apply additive gestures after the animator and remove our contribution before the next tick.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local Net = require(Shared.Net)
local settings = require(Shared.Config).OperatorPoses
local Pose = require(script.Parent.Parent.UI.OperatorPose)
local LandmarkCharm = require(script.Parent.Parent.UI.LandmarkCharm)
local OperatorController = {}
local active: { [Model]: { name: string, started: number } } = {}
local previous: { [Motor6D]: { base: CFrame, applied: CFrame } } = {}
local joints: { [Model]: { [string]: Motor6D } } = {}
local badges: { [Player]: { id: string, model: Model?, torso: BasePart } } = {}

local function clearBadge(actor: Player)
	local badge = badges[actor]
	if badge and badge.model then
		badge.model:Destroy()
	end
	badges[actor] = nil
end

local function updateBadge(actor: Player)
	local state = actor:GetAttribute("FlowState")
	local id = actor:GetAttribute("Charm")
	local character = actor.Character
	if (state ~= "HQ" and state ~= "Queued") or not character or not character.Parent
		or typeof(id) ~= "string" or id == "" then
		clearBadge(actor)
		return
	end
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
	local camera = workspace.CurrentCamera
	if not torso or not torso:IsA("BasePart") or not camera or torso.LocalTransparencyModifier >= 1
		or (camera.CFrame.Position - torso.Position).Magnitude > settings.MaxDistance then
		clearBadge(actor)
		return
	end
	local badge = badges[actor]
	if not badge or badge.id ~= id or badge.torso ~= torso then
		clearBadge(actor)
		local model = LandmarkCharm.build(id)
		if model then
			model:ScaleTo(.32)
			model.Parent = workspace
		end
		badge = { id = id, model = model, torso = torso }
		badges[actor] = badge
	end
	if badge.model then
		if id:sub(1,4) == "pet_" then
			local y = if id == "pet_Aerie" then 1.2 + math.sin(os.clock()*3)*.25 else -1.25
			badge.model:PivotTo(torso.CFrame * CFrame.new(2,y,1))
		else
			LandmarkCharm.position(badge.model, torso)
		end
	end
end

local function restore()
	for joint, pose in previous do
		if joint.Parent and joint.Transform == pose.applied then
			joint.Transform = pose.base
		end
	end
	table.clear(previous)
end

local function apply(actor: Player, character: Model, now: number, reduced: boolean)
	local state = actor:GetAttribute("FlowState")
	local results = state == "Results"
	if state ~= "HQ" and state ~= "Queued" then
		active[character] = nil
		if not results then
			joints[character] = nil
			return
		end
	end
	local human = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not human or human.Health <= 0 or human.Sit or not root or not root:IsA("BasePart")
		or root.AssemblyLinearVelocity.Magnitude > settings.MovingSpeed then
		active[character] = nil
		return
	end
	local camera = workspace.CurrentCamera
	if not camera or (camera.CFrame.Position - root.Position).Magnitude > settings.MaxDistance then
		return
	end
	local gesture = active[character]
	local name, elapsed = "Idle", now
	if gesture then
		name, elapsed = gesture.name, now - gesture.started
	elseif reduced then
		return
	elseif results then
		local outcome = actor:GetAttribute("ResultPose")
		local started = actor:GetAttribute("ResultPoseAt")
		if (outcome ~= "Victory" and outcome ~= "Defeat") or typeof(started) ~= "number" then
			return
		end
		name, elapsed = outcome, now - started
		if elapsed >= settings.Seconds[name] then
			return
		end
	end
	local cache = joints[character] or {}
	joints[character] = cache
	for key, offset in Pose.sample(name, elapsed) do
		local joint = cache[key]
		if not joint or not joint.Parent then
			local found = character:FindFirstChild(key, true)
			if not found or not found:IsA("Motor6D") then
				continue
			end
			joint = found
			cache[key] = joint
		end
		local base = joint.Transform
		joint.Transform = base * offset
		previous[joint] = { base = base, applied = joint.Transform }
	end
end

function OperatorController.init()
	Net.event("HQEmote").OnClientEvent:Connect(function(character: Model?, name: string, started: number)
		local duration = settings.Seconds[name]
		if not character or not duration then
			return
		end
		local gesture = { name = name, started = started }
		active[character] = gesture
		task.delay(math.max(0, started + duration - workspace:GetServerTimeNow()), function()
			if active[character] == gesture then
				active[character] = nil
			end
		end)
	end)
end

function OperatorController.start()
	Players.PlayerRemoving:Connect(clearBadge)
	RunService.RenderStepped:Connect(function()
		for _, actor in Players:GetPlayers() do
			updateBadge(actor)
		end
	end)
	RunService.PreAnimation:Connect(restore)
	RunService.PreSimulation:Connect(function()
		local now = workspace:GetServerTimeNow()
		local reduced = Players.LocalPlayer:GetAttribute("Setting_reduceMotion") == true
		for character in joints do
			if not character.Parent or not Players:GetPlayerFromCharacter(character) then
				joints[character] = nil
			end
		end
		for _, actor in Players:GetPlayers() do
			local model = actor.Character
			if model then
				apply(actor, model, now, reduced)
			end
		end
	end)
end

return OperatorController
