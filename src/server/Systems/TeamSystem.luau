--!strict
-- Teams, balancing, spawning and the 5-second respawn. CharacterAutoLoads is turned off so
-- the server decides when characters load (join, death + RespawnSeconds, match reset).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Teams = game:GetService("Teams")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Signal = require(Shared.Util.Signal)
local TeamUtil = require(Shared.Util.TeamUtil)

local TeamSystem = {}
TeamSystem.CharacterSpawned = Signal.new() -- (player: Player, character: Model, humanoid: Humanoid)
TeamSystem.CharacterDied = Signal.new() -- (player: Player, character: Model)

local teamObjects: { [string]: Team } = {}

local function ensureTeams()
	for _, name in Config.TeamOrder do
		local info = Config.Teams[name]
		local existing = Teams:FindFirstChild(name)
		local team: Team
		if existing and existing:IsA("Team") then
			team = existing
		else
			team = Instance.new("Team")
			team.Name = name
			team.Parent = Teams
		end
		team.TeamColor = BrickColor.new(info.BrickColor)
		team.AutoAssignable = false
		teamObjects[name] = team
	end
end

local function members(team: Team): { Player }
	local list: { Player } = {}
	for _, player in Players:GetPlayers() do
		if player.Team == team then
			table.insert(list, player)
		end
	end
	return list
end

function TeamSystem.assign(player: Player)
	local teal, amber = teamObjects.Teal, teamObjects.Amber
	player.Neutral = false
	player.Team = if #members(teal) <= #members(amber) then teal else amber
end

-- Even out teams before a match (difference of at most one player).
function TeamSystem.balance()
	for _, player in Players:GetPlayers() do
		if TeamUtil.teamOf(player) == nil then
			TeamSystem.assign(player)
		end
	end
	local teal, amber = teamObjects.Teal, teamObjects.Amber
	local tealPlayers, amberPlayers = members(teal), members(amber)
	while #tealPlayers - #amberPlayers > 1 do
		local moved = table.remove(tealPlayers) :: Player
		moved.Team = amber
		table.insert(amberPlayers, moved)
	end
	while #amberPlayers - #tealPlayers > 1 do
		local moved = table.remove(amberPlayers) :: Player
		moved.Team = teal
		table.insert(tealPlayers, moved)
	end
end

function TeamSystem.counts(): (number, number)
	return #members(teamObjects.Teal), #members(teamObjects.Amber)
end

-- Third-person blaster prop welded to the right hand (purely visual, never shot-queried).
local function attachBlaster(character: Model, humanoid: Humanoid, color: Color3)
	TeamSystem.attachBlaster(character, humanoid, color)
end

function TeamSystem.attachBlaster(character: Model, humanoid: Humanoid, color: Color3)
	local handName = if humanoid.RigType == Enum.HumanoidRigType.R15 then "RightHand" else "Right Arm"
	local hand = character:WaitForChild(handName, 5)
	if not (hand and hand:IsA("BasePart")) then
		return
	end
	local old = character:FindFirstChild("PulseBlaster")
	if old then
		old:Destroy()
	end
	local model = Instance.new("Model")
	model.Name = "PulseBlaster"
	local grip = hand.CFrame * CFrame.new(0, -hand.Size.Y / 2 - 0.15, -0.55)
	local function piece(name: string, size: Vector3, offset: CFrame, pieceColor: Color3, material: Enum.Material, shape: Enum.PartType?): Part
		local p = Instance.new("Part")
		p.Name = name
		if shape then
			p.Shape = shape
		end
		p.Size = size
		p.Color = pieceColor
		p.Material = material
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.Massless = true
		p.CastShadow = false
		p.CFrame = grip * offset
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = hand
		weld.Part1 = p
		weld.Parent = p
		p.Parent = model
		return p
	end
	piece("Body", Vector3.new(0.45, 0.55, 1.6), CFrame.identity, Color3.fromRGB(34, 36, 42), Enum.Material.SmoothPlastic)
	local barrel = piece(
		"Barrel",
		Vector3.new(0.8, 0.3, 0.3),
		CFrame.new(0, 0.08, -1.1) * CFrame.Angles(0, math.rad(90), 0),
		Color3.fromRGB(70, 76, 84),
		Enum.Material.Metal,
		Enum.PartType.Cylinder
	)
	piece("Coil", Vector3.new(0.12, 0.12, 1.2), CFrame.new(0.24, 0.12, -0.1), color, Enum.Material.Neon)
	piece("CoilB", Vector3.new(0.12, 0.12, 1.2), CFrame.new(-0.24, 0.12, -0.1), color, Enum.Material.Neon)
	local muzzle = Instance.new("Attachment")
	muzzle.Name = "Muzzle"
	muzzle.Position = Vector3.new(0.42, 0, 0) -- barrel's local +X points forward
	muzzle.Parent = barrel
	model.Parent = character
end

local function setupCharacter(player: Player, character: Model)
	local found = character:WaitForChild("Humanoid", 10)
	if not (found and found:IsA("Humanoid")) then
		-- Never leave a player without a working character (CharacterAutoLoads is off).
		if player.Parent == Players and player.Character == character then
			player:LoadCharacter()
		end
		return
	end
	local humanoid: Humanoid = found
	humanoid.MaxHealth = Config.Blaster.MaxHealth
	humanoid.Health = Config.Blaster.MaxHealth
	humanoid.WalkSpeed = Config.Match.WalkSpeed
	humanoid.UseJumpPower = true
	humanoid.JumpPower = Config.Match.JumpPower

	if Config.Match.DisableHealthRegen then
		task.spawn(function()
			local regen = character:WaitForChild("Health", 3)
			if regen and regen:IsA("Script") then
				regen:Destroy()
			end
		end)
	end

	local ended = false
	local function onEnded()
		if ended then
			return
		end
		ended = true
		TeamSystem.CharacterDied:Fire(player, character)
		task.delay(Config.Match.RespawnSeconds, function()
			if player.Parent == Players and player.Character == character then
				player:LoadCharacter()
			end
		end)
	end
	humanoid.Died:Connect(onEnded)
	-- A Humanoid deleted from the client side counts as an elimination too.
	character.ChildRemoved:Connect(function(child)
		if child == humanoid then
			onEnded()
		end
	end)

	TeamSystem.CharacterSpawned:Fire(player, character, humanoid)
	task.spawn(attachBlaster, character, humanoid, TeamUtil.color(TeamUtil.teamOf(player)))
end

local processed: { [Player]: boolean } = {}

local function onPlayerAdded(player: Player)
	if processed[player] then
		return
	end
	processed[player] = true
	if TeamUtil.teamOf(player) == nil then
		TeamSystem.assign(player)
	end
	player.CharacterAdded:Connect(function(character)
		setupCharacter(player, character)
	end)
	task.spawn(function()
		if player.Parent == Players then
			player:LoadCharacter()
		end
	end)
end

function TeamSystem.respawnAll()
	for _, player in Players:GetPlayers() do
		task.spawn(function()
			if player.Parent == Players then
				player:LoadCharacter()
			end
		end)
	end
end

function TeamSystem.init()
	ensureTeams()
	Players.CharacterAutoLoads = false
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player)
		processed[player] = nil
	end)
end

function TeamSystem.start()
	-- Players who joined before the server script ran (Studio play solo)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

return TeamSystem
