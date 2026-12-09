--!strict
-- BLACKLINE revive tokens, server side (docs/blackline/REVIVE_SHOP.md, config shared/ReviveShop.luau).
--
-- Inventory: profile.reviveTokens (DataService), mirrored as the player attribute ReviveTokens.
--   * Credits: ReviveBuy(opId, sku, shownPrice, priceVersion) debits the Credits and adds the tokens
--     in ONE profile update keyed by opId (profile.reviveOps): the same opId twice charges once.
--     A stale price or price version answers RevivePriceChanged and changes nothing; too few
--     Credits answers ReviveBuyError and changes nothing.
--   * Robux: PurchaseSystem's receipt handler (the only ProcessReceipt) grants revive_1 / revive_3.
--
-- Spending (the downed / death panel, client ReviveTokenController):
--   Each down (ReviveSystem.Downed) and each death (TeamSystem.CharacterDied) of a deployed player
--   gets a fresh death ticket, published as player attributes:
--     ReviveTicket      number id (nil = no offer)
--     ReviveTicketKind  "Downed" | "Dead"
--     ReviveTicketAt    server time of the down / death (the dead player's free respawn follows it
--                       after Config.Match.RespawnSeconds)
--     ReviveOffer       true when the mode allows tokens (ReviveShop.EligibleModes) and combat is live
--     ReviveUsesLeft    tokens this player may still use in the current match (MatchIndex)
--   ReviveToken("Use", ticket) checks: rate limit, the ticket matches and is not locked, it belongs
--   to this match, the player is still deployed on a team, the mode is eligible, combat is live,
--   the allowance and the stored stock, the profile loaded and saves, and the character state
--   (downed and alive / dead and not yet respawned, with ReviveShop.DeadRequestMargin to spare).
--   Then the ticket is locked (a second click or request is refused) and the token is RESERVED
--   (kept in the profile, held in memory) while the player is placed:
--     Downed: stands up where they are if that spot is safe, else on a team spawn point;
--     Dead:   LoadCharacter, then the death position if it is safe, else the normal team spawn.
--   Safe = floor within FloorProbe studs (not water, flat enough), Clearance box free of collidable
--   parts, no living enemy within EnemyRadius, and not a down / death with no attacker (lava, fire:
--   always a spawn point). Health is set to MaxHealth. Only after the new life
--   is confirmed (still the player's character, alive) is the token committed (reviveTokens - 1)
--   and the use counted; any failure rolls the reservation back, the token stays, and the player
--   gets ReviveUseError plus the normal respawn. Nothing is persisted before commit, so a server
--   crash mid-revive can never lose or duplicate a token.
--   ReviveToken("Respawn", ticket) on a downed ticket bleeds out at once (the free respawn path);
--   a dead player's free respawn is automatic.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local ReviveShop = require(Shared.ReviveShop)
local DataService = require(script.Parent.DataService)
local TeamSystem = require(script.Parent.TeamSystem)
local ReviveSystem = require(script.Parent.ReviveSystem)
local MapSystem = require(script.Parent.MapSystem)
local ArenaSystem = require(script.Parent.ArenaSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)

local ReviveTokenSystem = {}

type Kind = "Downed" | "Dead"
type Ticket = {
	id: number,
	kind: Kind,
	character: Model,
	deathCFrame: CFrame?,
	at: number,
	matchIndex: number,
	locked: boolean,
}

local tickets: { [Player]: Ticket } = {}
-- Keyed by UserId (not Player) and kept on leave, so leaving and rejoining the server mid-match
-- never resets the per-match allowance.
local uses: { [number]: { match: number, count: number } } = {}
local lastUse: { [Player]: number } = {}
local lastBuy: { [Player]: number } = {}
local ticketSeq = 0
-- Characters downed or eliminated by the environment (no attacker: lava, fire, drowning). Their
-- death spot is never reused: lava parts are CanQuery false, so the floor check can't see them.
local hazardKilled: { [Model]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function notice(player: Player, kind: string, text: string)
	if player.Parent == Players then
		Net.event("FlowNotice"):FireClient(player, kind, text)
	end
end

local function matchIndex(): number
	local value = State.get("MatchIndex")
	return if typeof(value) == "number" then value else 0
end

local function usesLeft(player: Player): number
	local record = uses[player.UserId]
	local used = if record and record.match == matchIndex() then record.count else 0
	return math.max(0, ReviveShop.MaxUsesPerMatch - used)
end

local function publishUses(player: Player)
	local left = usesLeft(player)
	if player:GetAttribute("ReviveUsesLeft") ~= left then
		player:SetAttribute("ReviveUsesLeft", left)
	end
end

-- (ok, reason) for using a token right now, apart from the ticket and stock.
local function eligible(player: Player): (boolean, string?)
	if not ReviveShop.UseEnabled then
		return false, "Revive tokens are switched off."
	end
	if not ReviveShop.isEligibleMode(State.get("Mode")) then
		return false, "Revive tokens can't be used in this mode."
	end
	if not State.isCombatLive() then
		return false, "The match isn't live."
	end
	if not TeamSystem.inMatch(player) or TeamUtil.teamOf(player) == nil then
		return false, "You're not deployed in this match."
	end
	return true, nil
end

local function setTicket(player: Player, ticket: Ticket?)
	if ticket then
		tickets[player] = ticket
		player:SetAttribute("ReviveTicketKind", ticket.kind)
		player:SetAttribute("ReviveTicketAt", ticket.at)
		player:SetAttribute("ReviveOffer", (eligible(player)))
		player:SetAttribute("ReviveTicket", ticket.id) -- last: clients react to this one
	else
		tickets[player] = nil
		if player.Parent == Players then
			player:SetAttribute("ReviveTicket", nil)
			player:SetAttribute("ReviveTicketKind", nil)
			player:SetAttribute("ReviveTicketAt", nil)
			player:SetAttribute("ReviveOffer", nil)
		end
	end
	publishUses(player)
end

local function issue(player: Player, kind: Kind, character: Model)
	local current = tickets[player]
	if current and current.locked then
		return -- a revive is placing this player right now
	end
	if not TeamSystem.inMatch(player) then
		setTicket(player, nil)
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	local deathCFrame: CFrame? = nil
	if root and root:IsA("BasePart") and root.Position.Y > workspace.FallenPartsDestroyHeight + 10 then
		deathCFrame = root.CFrame
	end
	ticketSeq += 1
	setTicket(player, {
		id = ticketSeq,
		kind = kind,
		character = character,
		deathCFrame = deathCFrame,
		at = workspace:GetServerTimeNow(),
		matchIndex = matchIndex(),
		locked = false,
	})
end

-- Placement ----------------------------------------------------------------------------------------

local function excluded(): { Instance }
	local list: { Instance } = { MapSystem.runtime, MapSystem.dummies, MapSystem.bots }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(list, other.Character)
		end
	end
	return list
end

local function enemyNear(team: string, position: Vector3): boolean
	for _, c in MapSystem.combatants() do
		if c.team ~= team then
			local humanoid = c.model:FindFirstChildOfClass("Humanoid")
			local root = c.model:FindFirstChild("HumanoidRootPart")
			if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") and (root.Position - position).Magnitude <= ReviveShop.EnemyRadius then
				return true
			end
		end
	end
	return false
end

-- A standing CFrame at `origin` when that spot is safe, else nil.
local function safeAt(team: string, origin: CFrame): CFrame?
	local list = excluded()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = list
	params.IgnoreWater = false
	params.RespectCanCollide = true
	local start = origin.Position + Vector3.new(0, 2, 0)
	local hit = workspace:Raycast(start, Vector3.new(0, -(ReviveShop.FloorProbe + 2), 0), params)
	if hit == nil or hit.Normal.Y < ReviveShop.MinFloorNormalY then
		return nil
	end
	if hit.Instance:IsA("Terrain") and hit.Material == Enum.Material.Water then
		return nil
	end
	local floor = hit.Position
	local box = ReviveShop.Clearance
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	overlap.FilterDescendantsInstances = list
	overlap.RespectCanCollide = true
	overlap.MaxParts = 1
	local blocking = workspace:GetPartBoundsInBox(CFrame.new(floor + Vector3.new(0, box.Y / 2 + 0.25, 0)), box, overlap)
	if #blocking > 0 then
		return nil
	end
	if enemyNear(team, floor) then
		return nil
	end
	local look = origin.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	local stand = floor + Vector3.new(0, 3, 0)
	return if flat.Magnitude > 0.01 then CFrame.lookAt(stand, stand + flat.Unit) else CFrame.new(stand)
end

local function spawnPoint(team: string): CFrame?
	local points = ArenaSystem.spawnPoints(team :: any)
	if #points == 0 then
		return nil
	end
	return points[math.random(1, #points)]
end

-- Revive ------------------------------------------------------------------------------------------

-- Places the player and returns (character, atSpawn) on success, nil when the new life could not
-- be confirmed. Yields (LoadCharacter) for a dead player.
local function place(player: Player, ticket: Ticket, team: string): (Model?, boolean)
	if ticket.kind == "Downed" then
		local character = ticket.character
		local root = character:FindFirstChild("HumanoidRootPart")
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not (root and root:IsA("BasePart") and humanoid) then
			return nil, false
		end
		local here = if hazardKilled[character] then nil else safeAt(team, root.CFrame)
		local target: CFrame? = nil
		if here == nil then
			target = spawnPoint(team)
			if target == nil then
				return nil, false -- nowhere safe: refuse before anything changes
			end
		end
		if not ReviveSystem.standUp(character) then
			return nil, false
		end
		humanoid.Health = humanoid.MaxHealth
		if target then
			character:PivotTo(target)
		end
		if character.Parent and player.Character == character and humanoid.Health > 0 then
			return character, target ~= nil
		end
		return nil, false
	end

	-- Dead: a fresh character, then the death position when it is safe.
	local deathCFrame = if hazardKilled[ticket.character] then nil else ticket.deathCFrame
	local target = if deathCFrame then safeAt(team, deathCFrame) else nil
	player:LoadCharacter()
	local character = player.Character
	if character == nil or character == ticket.character or character.Parent == nil then
		return nil, false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 5)
	if not (humanoid and humanoid:IsA("Humanoid")) then
		return nil, false
	end
	if target then
		-- Re-checked now that the world moved on during the load.
		target = safeAt(team, target)
	end
	if target then
		character:PivotTo(target)
	end
	humanoid.Health = humanoid.MaxHealth
	task.wait() -- let anything that replaces the character on spawn run first
	if player.Character == character and character.Parent and humanoid.Health > 0 then
		if target then
			-- Back at the death spot, not a spawn: drop the SpawnLocation's spawn shield
			-- (Config.Match.SpawnShieldSeconds), or a paid revive would stand invulnerable mid-fight.
			for _, child in character:GetChildren() do
				if child:IsA("ForceField") and child.Name ~= "BlacklinePhase" then
					child:Destroy()
				end
			end
		end
		return character, target == nil
	end
	return nil, false
end

local function onUse(player: Player, ticket: Ticket)
	if ticket.locked then
		notice(player, "ReviveUseError", "Already reviving.")
		return
	end
	local ok, reason = eligible(player)
	if not ok then
		notice(player, "ReviveUseError", reason or "Revive tokens can't be used now.")
		return
	end
	if ticket.matchIndex ~= matchIndex() then
		setTicket(player, nil)
		notice(player, "ReviveUseError", "That revive offer has expired.")
		return
	end
	if usesLeft(player) <= 0 then
		notice(player, "ReviveUseError", "You've used your revive token for this match.")
		return
	end
	local profile = DataService.get(player)
	if profile == nil or DataService.isVolatile(player) then
		notice(player, "ReviveUseError", "Your progress didn't load, so tokens can't be used.")
		return
	end
	if profile.reviveTokens < 1 then
		notice(player, "ReviveUseError", "You have no revive tokens. Buy them in the HQ Armory.")
		return
	end
	local character = ticket.character
	if player.Character ~= character or character.Parent == nil then
		setTicket(player, nil)
		notice(player, "ReviveUseError", "That revive offer has expired.")
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if ticket.kind == "Downed" then
		if not (humanoid and humanoid.Health > 0 and ReviveSystem.isDowned(character)) then
			notice(player, "ReviveUseError", "You're no longer down.")
			return
		end
	else
		if humanoid and humanoid.Health > 0 then
			notice(player, "ReviveUseError", "You're not down.")
			return
		end
		if workspace:GetServerTimeNow() > ticket.at + Config.Match.RespawnSeconds - ReviveShop.DeadRequestMargin then
			notice(player, "ReviveUseError", "Too late: the free respawn is already on its way.")
			return
		end
	end
	local team = TeamUtil.teamOf(player) :: string

	-- Reserve: the ticket is locked and the token is held until the new life is confirmed.
	ticket.locked = true
	local placed, result, atSpawn = pcall(place, player, ticket, team)
	local revived: Model? = if placed then result else nil
	if not placed then
		warn("[Blackline] revive token placement failed: " .. tostring(result))
	end
	if revived == nil then
		-- Rollback: nothing was spent. A dead player who did get a fresh character keeps it (that is
		-- the normal respawn); otherwise the normal respawn timer still runs.
		ticket.locked = false
		if tickets[player] == ticket and player.Character ~= ticket.character then
			setTicket(player, nil)
		end
		notice(player, "ReviveUseError", "The revive couldn't complete. Your token is safe.")
		return
	end

	-- The match ended (or a new one began) while a dead player was loading: the reset respawns
	-- everyone anyway, so this revive bought nothing. Keep the token.
	if ticket.matchIndex ~= matchIndex() or not State.isCombatLive() then
		ticket.locked = false
		if tickets[player] == ticket then
			setTicket(player, nil)
		end
		notice(player, "ReviveUsed", "The match ended during the revive. No token was spent.")
		return
	end

	-- Commit: one token, one use, this ticket is spent.
	local committed = false
	DataService.update(player, function(p)
		if p.reviveTokens >= 1 then
			p.reviveTokens -= 1
			committed = true
		end
	end)
	if not committed then
		warn("[Blackline] revive token commit found no token for " .. player.Name)
	end
	local record = uses[player.UserId]
	if record == nil or record.match ~= ticket.matchIndex then
		record = { match = ticket.matchIndex, count = 0 }
		uses[player.UserId] = record
	end
	(record :: { match: number, count: number }).count += 1
	if tickets[player] == ticket then
		setTicket(player, nil)
	else
		publishUses(player)
	end
	local left = DataService.get(player)
	notice(player, "ReviveUsed", string.format("Revived at full health%s. Tokens left: %d", if atSpawn then " at your team spawn" else "", if left then left.reviveTokens else 0))
end

local function onToken(player: Player, action: any, ticketId: any)
	local now = os.clock()
	local last = lastUse[player]
	if last and now - last < ReviveShop.UseCooldown then
		return
	end
	lastUse[player] = now
	if (action ~= "Use" and action ~= "Respawn") or typeof(ticketId) ~= "number" or ticketId ~= ticketId or ticketId ~= math.floor(ticketId) then
		return
	end
	local ticket = tickets[player]
	if ticket == nil or ticket.id ~= ticketId then
		notice(player, "ReviveUseError", "That revive offer has expired.")
		return
	end
	if action == "Respawn" then
		-- Free respawn from the downed panel: bleed out now. (A dead player's respawn is automatic.)
		if ticket.kind == "Downed" and not ticket.locked and player.Character == ticket.character then
			ReviveSystem.bleedOut(ticket.character)
		end
		return
	end
	onUse(player, ticket)
end

-- Credits purchase --------------------------------------------------------------------------------

local function isOpId(value: any): boolean
	return typeof(value) == "string" and #value >= 8 and #value <= 64 and string.match(value, "^[%w%-_{}]+$") ~= nil
end

local function trimOps(ops: { [string]: number })
	local keys: { string } = {}
	for key in ops do
		table.insert(keys, key)
	end
	if #keys <= ReviveShop.MaxOpIds then
		return
	end
	table.sort(keys, function(a: string, b: string)
		return ops[a] < ops[b]
	end)
	for i = 1, #keys - ReviveShop.MaxOpIds do
		ops[keys[i]] = nil
	end
end

local function onBuy(player: Player, opId: any, sku: any, shownPrice: any, priceVersion: any)
	local now = os.clock()
	local last = lastBuy[player]
	if last and now - last < ReviveShop.BuyCooldown then
		return -- a repeat within the cooldown: the first request answers for both
	end
	lastBuy[player] = now
	if not isOpId(opId) then
		return
	end
	local product = ReviveShop.product(sku)
	if product == nil or product.creditPrice == nil then
		notice(player, "ReviveBuyError", "That pack isn't sold for Credits.")
		return
	end
	local price = product.creditPrice :: number
	local profile = DataService.get(player)
	if profile == nil then
		notice(player, "ReviveBuyError", "Your profile is still loading.")
		return
	end
	if DataService.isVolatile(player) then
		notice(player, "ReviveBuyError", "The shop is unavailable because your progress didn't load.")
		return
	end
	if profile.reviveOps[opId] ~= nil then
		notice(player, "ReviveBought", "Purchase already completed.") -- the same request again: never charged twice
		return
	end
	if priceVersion ~= ReviveShop.PriceVersion or shownPrice ~= price then
		notice(player, "RevivePriceChanged", string.format("The price is now %d CR. Review it and confirm again.", price))
		return
	end
	if profile.reviveTokens + product.tokens > ReviveShop.MaxStoredTokens then
		notice(player, "ReviveBuyError", "You already hold the most revive tokens allowed.")
		return
	end
	if profile.credits < price then
		notice(player, "ReviveBuyError", string.format("Not enough Credits: %d CR needed, %d CR available.", price, profile.credits))
		return
	end
	local bought = false
	DataService.update(player, function(p)
		if p.reviveOps[opId] ~= nil or p.credits < price then
			return
		end
		p.credits -= price
		p.reviveTokens += product.tokens
		p.reviveOps[opId] = math.floor(workspace:GetServerTimeNow())
		trimOps(p.reviveOps)
		bought = true
	end)
	if bought then
		notice(player, "ReviveBought", string.format("+%d revive token%s for %d CR", product.tokens, if product.tokens == 1 then "" else "s", price))
	else
		notice(player, "ReviveBuyError", "The purchase didn't go through. Nothing was charged.")
	end
end

-- Dev (Studio only, through DevCommands) ----------------------------------------------------------

function ReviveTokenSystem.devSetTokens(player: Player, count: number): boolean
	return DataService.update(player, function(p)
		p.reviveTokens = math.clamp(math.floor(count), 0, ReviveShop.MaxStoredTokens)
	end)
end

function ReviveTokenSystem.devResetUses(player: Player)
	uses[player.UserId] = nil
	publishUses(player)
end

-- Lifecycle ---------------------------------------------------------------------------------------

function ReviveTokenSystem.init()
	Net.event("ReviveToken").OnServerEvent:Connect(onToken)
	Net.event("ReviveBuy").OnServerEvent:Connect(onBuy)

	DataService.Changed:Connect(function(player: Player, profile: any)
		if player:GetAttribute("ReviveTokens") ~= profile.reviveTokens then
			player:SetAttribute("ReviveTokens", profile.reviveTokens)
		end
	end)

	-- (shooterTeam, shooterName, victimTeam, attacker, character, victim, weaponId): no attacker = the
	-- environment (WeaponSystem.hazardDamage). Fires at the down too, so it covers both ticket kinds.
	WeaponSystem.Eliminated:Connect(function(_shooterTeam: any, _shooterName: any, _victimTeam: any, attacker: any, character: any, victim: any)
		if attacker == nil and victim ~= nil and typeof(character) == "Instance" and character:IsA("Model") then
			hazardKilled[character] = true
		end
	end)
	ReviveSystem.Downed:Connect(function(player: Player, character: Model)
		issue(player, "Downed", character)
	end)
	ReviveSystem.Revived:Connect(function(player: Player)
		local ticket = tickets[player]
		if ticket and ticket.kind == "Downed" and not ticket.locked then
			setTicket(player, nil)
		end
	end)
	TeamSystem.CharacterDied:Connect(function(player: Player, character: Model)
		issue(player, "Dead", character)
	end)
	TeamSystem.CharacterSpawned:Connect(function(player: Player, character: Model)
		local ticket = tickets[player]
		if ticket and not ticket.locked and ticket.character ~= character then
			setTicket(player, nil) -- the free respawn happened
		end
	end)

	-- A match ending (or a new one starting) closes every open offer; a new match resets allowances.
	State.changed("Phase", function()
		local live = State.isCombatLive()
		for player, ticket in tickets do
			if not ticket.locked then
				if live then
					player:SetAttribute("ReviveOffer", (eligible(player)))
				else
					setTicket(player, nil)
				end
			end
		end
	end)
	State.changed("MatchIndex", function()
		for _, player in Players:GetPlayers() do
			publishUses(player)
		end
	end)

	Players.PlayerAdded:Connect(publishUses)
	Players.PlayerRemoving:Connect(function(player: Player)
		tickets[player] = nil
		lastUse[player] = nil
		lastBuy[player] = nil
	end)
end

function ReviveTokenSystem.start()
	for _, player in Players:GetPlayers() do
		publishUses(player)
	end
end

return ReviveTokenSystem
