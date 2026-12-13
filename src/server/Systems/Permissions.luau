--!strict
-- CREATOR MODE authorization (docs/blackline/CREATOR_MODE.md section 3.1, owner decisions D2 / D3).
-- Server only. Nothing here is replicated: the client sees only the CreatorAuthorized attribute that
-- CreatorSystem sets, and the server never trusts it (every creator remote calls isAuthorized again).
--
-- A player is authorized when any of these holds:
--   * the server runs in Roblox Studio (every Studio test player, including negative local UserIds);
--   * their UserId is in ALLOWLIST below;
--   * the place is owned by a user and they are that user (game.CreatorType == User, CreatorId ~= 0);
--   * the place is owned by a group and their rank in it is at least CreatorConfig.GroupRankMin (254).
-- The answer is resolved once per player when they join (GetRankInGroup can yield and fail; it is tried
-- 3 times with backoff, then a failure counts as not authorized and is logged once) and cached until
-- they leave.
--
-- Session kind (D3): "Studio" in Studio, "Private" in a private (VIP) server, otherwise "Public".
-- This game never uses TeleportService reserved servers, so a non-empty PrivateServerId always means a
-- private server someone owns.
--
-- API
--   Permissions.Resolved                 Signal (player: Player, authorized: boolean), once per player
--   Permissions.init() / start()
--   Permissions.isAuthorized(player)     cached; false until resolved; never yields
--   Permissions.whenResolved(player)     yields (up to CreatorConfig.Remote.ResolveTimeoutSeconds)
--   Permissions.sessionKind()            "Studio" | "Private" | "Public"
-- OwnerPerks keeps its own owner rule; it is not changed here.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local Signal = require(Shared.Util.Signal)

-- Add extra creator UserIds here. Never put them in replicated config.
-- Example: local ALLOWLIST: { number } = { 123456789, 987654321 }
local ALLOWLIST: { number } = {}

export type SessionKind = "Studio" | "Private" | "Public"

local Permissions = {}
Permissions.Resolved = Signal.new()

local RESOLVE_TIMEOUT: number = CreatorConfig.Remote.ResolveTimeoutSeconds
local POLL_SECONDS = 0.1 -- whenResolved re-checks the cache this often while it waits
local RANK_ATTEMPTS = 3 -- GetRankInGroup tries before a failure counts as not authorized
local RANK_BACKOFF_SECONDS = 1 -- wait before retry n: RANK_BACKOFF_SECONDS * 2^(n-1) (1 s, then 2 s)

local cache: { [Player]: boolean } = {}
local resolving: { [Player]: boolean } = {}
local failureLogged: { [number]: boolean } = {}

local function inAllowlist(userId: number): boolean
	for _, id in ALLOWLIST do
		if id == userId then
			return true
		end
	end
	return false
end

local function compute(player: Player): boolean
	if RunService:IsStudio() then
		return true
	end
	if inAllowlist(player.UserId) then
		return true
	end
	if game.CreatorType == Enum.CreatorType.User then
		return game.CreatorId ~= 0 and player.UserId == game.CreatorId
	end
	if game.CreatorType == Enum.CreatorType.Group and game.CreatorId ~= 0 then
		-- A transient web failure must not cache "not authorized" for the whole visit: retry with backoff.
		-- This yields, but only in resolve's own thread (never inside DataService.update or a remote).
		local ok: boolean, rank: any = false, nil
		for attempt = 1, RANK_ATTEMPTS do
			ok, rank = pcall(player.GetRankInGroup, player, game.CreatorId)
			if ok and typeof(rank) == "number" then
				return rank >= CreatorConfig.GroupRankMin
			end
			if attempt < RANK_ATTEMPTS then
				task.wait(RANK_BACKOFF_SECONDS * 2 ^ (attempt - 1))
				if player.Parent ~= Players then
					return false -- left while we waited
				end
			end
		end
		if not failureLogged[player.UserId] then
			failureLogged[player.UserId] = true
			warn(string.format("[Creator] group rank lookup failed for %s (%d): %s", player.Name, player.UserId, tostring(rank)))
		end
		return false
	end
	return false
end

local function resolve(player: Player)
	if cache[player] ~= nil or resolving[player] then
		return
	end
	resolving[player] = true
	local ok, result = pcall(compute, player)
	resolving[player] = nil
	if player.Parent ~= Players then
		return -- left while the lookup yielded
	end
	local authorized = ok and result == true
	if not ok and not failureLogged[player.UserId] then
		failureLogged[player.UserId] = true
		warn(string.format("[Creator] authorization failed for %s: %s", player.Name, tostring(result)))
	end
	cache[player] = authorized
	Permissions.Resolved:Fire(player, authorized)
end

function Permissions.isAuthorized(player: Player): boolean
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return false
	end
	return cache[player] == true
end

function Permissions.whenResolved(player: Player): boolean
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return false
	end
	local cached = cache[player]
	if cached ~= nil then
		return cached
	end
	if not resolving[player] and player.Parent == Players then
		task.spawn(resolve, player)
	end
	local deadline = os.clock() + RESOLVE_TIMEOUT
	while cache[player] == nil and player.Parent == Players and os.clock() < deadline do
		task.wait(POLL_SECONDS)
	end
	return cache[player] == true
end

function Permissions.sessionKind(): SessionKind
	if RunService:IsStudio() then
		return "Studio"
	end
	if game.PrivateServerId ~= "" then
		return "Private"
	end
	return "Public"
end

function Permissions.init()
	Players.PlayerAdded:Connect(function(player: Player)
		task.spawn(resolve, player)
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		cache[player] = nil
		resolving[player] = nil
	end)
end

function Permissions.start()
	for _, player in Players:GetPlayers() do
		task.spawn(resolve, player)
	end
end

return Permissions
