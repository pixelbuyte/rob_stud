--!strict
-- Net: the one list of remotes. The server creates them (Net.createServer); clients wait for them
-- (Net.waitClient). Client-to-server remotes carry intent only and are validated by the server.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local FOLDER_NAME = "TideliftNet"

local Net = {}

-- Client -> server (intent only)
Net.ClientToServer = table.freeze({
	"StartRound", -- () start a run from the Dock phase
	"RunAgain", -- () from Debrief, start a fresh run with the current group
	"ReleaseConsole", -- () give up the crane
	"PrimaryAction", -- (targetId: string) hook when empty / drop when loaded
	"RequestSnapshot", -- () ask for the current state (late join, respawn)
	"EquipPaint", -- (paintId: string) wear an unlocked crane paint; Dock and Debrief only (Milestone 3)
})

-- Server -> client
Net.ServerToClient = table.freeze({
	"Snapshot", -- (snapshot: RoundTypes.Snapshot)
	"Cue", -- (cue: RoundTypes.CueName, payload: { [string]: any }?)
})

export type Remotes = { [string]: RemoteEvent }

-- Server -> client remotes that already have a no-op OnServerEvent sink (see createServer).
local sunk: { [RemoteEvent]: boolean } = {}

-- Server only. Creates (or reuses) the folder and every RemoteEvent. Idempotent.
function Net.createServer(): Remotes
	local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	local remotes: Remotes = {}
	local function ensure(name: string)
		local existing = (folder :: Instance):FindFirstChild(name)
		if existing and existing:IsA("RemoteEvent") then
			remotes[name] = existing
			return
		end
		if existing then
			existing:Destroy()
		end
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
		remotes[name] = remote
	end
	for _, name in Net.ClientToServer do
		ensure(name)
	end
	for _, name in Net.ServerToClient do
		ensure(name)
		-- Nobody listens to these on the server. Without a connection, Roblox queues every exploit
		-- FireServer on them for the server's lifetime; a no-op sink drops them instead.
		local remote = remotes[name]
		if not sunk[remote] then
			sunk[remote] = true
			remote.OnServerEvent:Connect(function() end)
		end
	end
	return remotes
end

-- Client only. Yields until the server has created every remote.
function Net.waitClient(): Remotes
	local folder = ReplicatedStorage:WaitForChild(FOLDER_NAME)
	local remotes: Remotes = {}
	for _, list in { Net.ClientToServer, Net.ServerToClient } do
		for _, name in list do
			remotes[name] = folder:WaitForChild(name) :: RemoteEvent
		end
	end
	return remotes
end

return Net
