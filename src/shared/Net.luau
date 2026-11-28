--!strict
-- Remotes are declared once here and created by the server at startup.
-- Clients only ever wait for them; they never create remotes.
--
-- Client -> Server
--   FireShot(seq: number, origin: Vector3, direction: Vector3, claimedPart: BasePart?, claimedPos: Vector3?)
--   Reload()
-- Server -> Client
--   AmmoState(ammo: number, reloadRemaining: number, ackSeq: number)
--   HitConfirm(kind: Types.HitKind)
--   Damaged(fromPosition: Vector3)
--   KillFeed(killer: string, killerTeam: string, victim: string, victimTeam: string)
--   Announce(announcement: Types.Announcement)
--   ShotFx(shooter: Player, origin: Vector3, hitPos: Vector3, team: string)   [unreliable]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

export type EventName = "FireShot" | "Reload" | "AmmoState" | "HitConfirm" | "Damaged" | "KillFeed" | "Announce"
export type UnreliableName = "ShotFx"

local EVENTS: { EventName } = { "FireShot", "Reload", "AmmoState", "HitConfirm", "Damaged", "KillFeed", "Announce" }
local UNRELIABLE: { UnreliableName } = { "ShotFx" }

local FOLDER_NAME = "CrosswireNet"

local Net = {}

local folder: Instance? = nil
local cache: { [string]: Instance } = {}

local function getFolder(): Instance
	if folder then
		return folder
	end
	if RunService:IsServer() then
		local existing = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
		if existing and existing:IsA("Folder") then
			folder = existing
		else
			local created = Instance.new("Folder")
			created.Name = FOLDER_NAME
			created.Parent = ReplicatedStorage
			folder = created
		end
	else
		folder = ReplicatedStorage:WaitForChild(FOLDER_NAME)
	end
	return folder :: Instance
end

local function getRemote(name: string, className: string): Instance
	local cached = cache[name]
	if cached then
		return cached
	end
	local parent = getFolder()
	local remote: Instance
	if RunService:IsServer() then
		local existing = parent:FindFirstChild(name)
		if existing and existing.ClassName == className then
			remote = existing
		else
			remote = Instance.new(className)
			remote.Name = name
			remote.Parent = parent
		end
	else
		remote = parent:WaitForChild(name)
	end
	cache[name] = remote
	return remote
end

-- Server only: create every remote before any client can ask for one.
function Net.init()
	assert(RunService:IsServer(), "Net.init is server-only")
	for _, name in EVENTS do
		getRemote(name, "RemoteEvent")
	end
	for _, name in UNRELIABLE do
		getRemote(name, "UnreliableRemoteEvent")
	end
end

function Net.event(name: EventName): RemoteEvent
	return getRemote(name, "RemoteEvent") :: RemoteEvent
end

function Net.unreliable(name: UnreliableName): UnreliableRemoteEvent
	return getRemote(name, "UnreliableRemoteEvent") :: UnreliableRemoteEvent
end

return Net
