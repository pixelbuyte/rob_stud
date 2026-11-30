--!strict
-- Environment remotes, created by the server (Environment.init) and only waited for by clients.
--
-- There is deliberately NO client -> server remote: interaction goes through server-owned ProximityPrompts
-- (the engine enforces distance + line of sight; InteractionService adds cooldown and match checks), and damage only
-- ever arrives from the server's own weapon validation via Environment.applyDamage.
--
-- Server -> Client
--   EnvFx(kind: EnvFxKind, payload: { [string]: any })            reliable; one-shot cosmetic events
--       "State"   { model: Model, state: number, prev: number, pos: Vector3?, normal: Vector3?, at: number }
--       "Reset"   { at: number }                                   clear every cosmetic debris piece and mark
--       "Spark"   { pos: Vector3, normal: Vector3? }
--       "Explosion" { model: Model, pos: Vector3, radius: number, at: number }   barrel going off (HazardFx)
--       "Detach"  { model: Model, part: string, debris: { string }, pos: Vector3?, at: number }   valve shot off
--   EnvImpact(pos: Vector3, normal: Vector3, surface: string)       unreliable; impact puffs the server wants shown
--                                                                    (explosions, prop hits). Bullet impacts are
--                                                                    played locally by the weapon effects code.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

export type EnvFxKind = "State" | "Reset" | "Spark" | "Explosion" | "Detach"

local FOLDER = "EnvNet"
local EnvNet = {}

local folder: Instance? = nil

local function getFolder(): Instance
	if folder then
		return folder
	end
	if RunService:IsServer() then
		local f = ReplicatedStorage:FindFirstChild(FOLDER)
		if not f then
			f = Instance.new("Folder")
			f.Name = FOLDER
			f.Parent = ReplicatedStorage
		end
		folder = f
	else
		folder = ReplicatedStorage:WaitForChild(FOLDER)
	end
	return folder :: Instance
end

local function ensure(className: string, name: string): Instance
	local f = getFolder()
	local r = f:FindFirstChild(name)
	if r then
		return r
	end
	assert(RunService:IsServer(), "[Env] clients never create remotes")
	r = Instance.new(className)
	r.Name = name
	r.Parent = f
	return r
end

function EnvNet.init()
	assert(RunService:IsServer(), "[Env] EnvNet.init is server-only")
	ensure("RemoteEvent", "EnvFx")
	ensure("UnreliableRemoteEvent", "EnvImpact")
end

function EnvNet.fx(): RemoteEvent
	if RunService:IsServer() then
		return ensure("RemoteEvent", "EnvFx") :: RemoteEvent
	end
	return getFolder():WaitForChild("EnvFx") :: RemoteEvent
end

function EnvNet.impact(): UnreliableRemoteEvent
	if RunService:IsServer() then
		return ensure("UnreliableRemoteEvent", "EnvImpact") :: UnreliableRemoteEvent
	end
	return getFolder():WaitForChild("EnvImpact") :: UnreliableRemoteEvent
end

return EnvNet
