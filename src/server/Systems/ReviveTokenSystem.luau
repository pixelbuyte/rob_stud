--!strict
-- BLACKLINE revives, server side (docs/blackline/REVIVE_SHOP.md, config shared/ReviveShop.luau).
--
-- Inventory: profile.reviveTokens (DataService), mirrored as the player attribute ReviveTokens.
--   * Credits (HQ): ReviveBuy(opId, sku, shownPrice, priceVersion) debits the Credits and adds the
--     tokens in ONE profile update keyed by opId (profile.reviveOps): the same opId twice charges
--     once. A stale price or price version answers RevivePriceChanged and changes nothing.
--   * Robux: PurchaseSystem's receipt handler (the only ProcessReceipt) grants every revive product
--     and keeps the loyalty / special counters (mirrored here as ReviveRobuxBuys, ReviveSpecials).
--
-- The downed / death panel (client ReviveTokenController):
--   Each down (ReviveSystem.Downed) and each death (TeamSystem.CharacterDied) of a deployed player
--   gets a fresh death ticket, published as player attributes:
--     ReviveTicket       number id (nil = no offer)
--     ReviveTicketKind   "Downed" | "Dead"
--     ReviveTicketAt     server time of the down / death (the dead player's free respawn follows it
--                        after Config.Match.RespawnSeconds)
--     ReviveOffer        true when the mode allows revives (ReviveShop.EligibleModes) and combat is live
--     ReviveUsesLeft     revives this player may still use in the current match (MatchIndex)
--     ReviveCreditPrice  Credits price of the next revive this match (nil when none are left)
--   ReviveToken(action, ticket, ...):
--     "Use"      spend one stored token
--     "Credits"  (shownPrice, priceVersion) pay ReviveShop.CreditRevivePrices[n] Credits; a stale
--                price or version answers ReviveUsePrice and charges nothing
--     "Intent"   (sku) the player opened the Robux prompt from the panel: when that receipt is
--                granted (PurchaseSystem.ReviveGranted) within IntentSeconds and the player is
--                still downed / dead in the SAME life (character), the new token is used at once;
--                otherwise it stays in inventory (ReviveKept). The purchase is never lost.
--                While that Robux window is open the clock stops (startHold, ReviveShop.CheckoutHold*):
--                the bleed-out pauses / the free respawn waits; player attribute ReviveHoldUntil.
--     "IntentEnd" the Robux window closed without a purchase: the clock runs again (endHold).
--     "Respawn"  on a downed ticket: bleed out now (the free respawn). Idempotent, never rate
--                limited, never answers an error.
--   A revive checks: per-action rate limit, the ticket matches and is not locked, it belongs to this
--   match, the player is still deployed on a team, the mode is eligible, combat is live, the
--   allowance, the payment (stock or Credits at the shown price), the profile loaded and saves, and
--   the character state (downed and alive / dead and not yet respawned, with
--   ReviveShop.DeadRequestMargin to spare). Then the ticket is locked and the player is placed:
--     Downed: stands up where they are if that spot is safe, else on a team spawn point;
--     Dead:   LoadCharacter, then the death position if it is safe, else the normal team spawn.
--   Safe = floor within FloorProbe studs (not water, flat enough), Clearance box free of collidable
--   parts, no living enemy within EnemyRadius, and not a down / death with no attacker (lava, fire:
--   always a spawn point). Health is set to MaxHealth. Only after the new life is confirmed is the
--   payment committed (one token, or the Credits) in one profile update and the use counted; any
--   failure leaves everything as it was and the player gets ReviveUseError plus the normal respawn.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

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
local PurchaseSystem = require(script.Parent.PurchaseSystem)

local ReviveTokenSystem = {}

type Kind = "Downed" | "Dead"
type Method = "Token" | "Credits"
type Ticket = {
	id: number,
	kind: Kind,
	character: Model,
	deathCFrame: CFrame?,
	at: number,
	matchIndex: number,
	locked: boolean,
	holdUntil: number?, -- server time the open Robux checkout holds this life until (nil = none)
	holdStarted: number?, -- server time the current hold began
	heldTotal: number, -- seconds of checkout holds used this life
}
type Intent = { character: Model, at: number, sku: string }

local tickets: { [Player]: Ticket } = {}
-- Keyed by UserId (not Player) and kept on leave, so leaving and rejoining the server mid-match
-- never resets the per-match allowance.
local uses: { [number]: { match: number, count: number } } = {}
local lastAction: { [Player]: { [string]: number } } = {}
local lastBuy: { [Player]: number } = {}
local intents: { [Player]: Intent } = {}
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

local function usedThisMatch(player: Player): number
	local record = uses[player.UserId]
	return if record and record.match == matchIndex() then record.count else 0
end

local function usesLeft(player: Player): number
	return math.max(0, ReviveShop.MaxUsesPerMatch - usedThisMatch(player))
end

-- Credits price of this player's next revive, nil when the allowance or the price ladder ran out.
local function creditPrice(player: Player): number?
	if usesLeft(player) <= 0 then
		return nil
	end
	return ReviveShop.creditRevivePrice(usedThisMatch(player))
end

local function publishUses(player: Player)
	if player.Parent ~= Players then
		return
	end
	local left = usesLeft(player)
	if player:GetAttribute("ReviveUsesLeft") ~= left then
		player:SetAttribute("ReviveUsesLeft", left)
	end
	local price = creditPrice(player)
	if player:GetAttribute("ReviveCreditPrice") ~= price then
		player:SetAttribute("ReviveCreditPrice", price)
	end
end

local function countUse(player: Player, forMatch: number)
	local record = uses[player.UserId]
	if record == nil or record.match ~= forMatch then
		record = { match = forMatch, count = 0 }
		uses[player.UserId] = record
	end
	(record :: { match: number, count: number }).count += 1
end

-- (ok, reason) for reviving right now, apart from the ticket and payment.
local function eligible(player: Player): (boolean, string?)
	if not ReviveShop.UseEnabled then
		return false, "Revives are switched off."
	end
	if not ReviveShop.isEligibleMode(State.get("Mode")) then
		return false, "Revives can't be used in this mode."
	end
	if not State.isCombatLive() then
		return false, "The match isn't live."
	end
	if not TeamSystem.inMatch(player) or TeamUtil.teamOf(player) == nil then
		return false, "You're not deployed in this match."
	end
	return true, nil
end

-- Checkout hold (ReviveShop.CheckoutHoldSeconds): a Robux checkout opened from the panel stops the
-- bleed-out (downed) or the free respawn (dead) until it closes. Published as the player attribute
-- ReviveHoldUntil (server time) so the panel stays up and says the clock is paused.
local function endHold(player: Player, ticket: Ticket)
	if ticket.holdUntil == nil then
		return
	end
	local started = ticket.holdStarted or workspace:GetServerTimeNow()
	-- Every hold costs at least the top-up resumeBleedOut can give (ResumeMinSeconds), so opening and
	-- closing the window over and over (or spamming Intent / IntentEnd) can't outlast CheckoutHoldTotal.
	ticket.heldTotal += math.max(ReviveShop.ResumeMinSeconds + 1, workspace:GetServerTimeNow() - started)
	ticket.holdUntil = nil
	ticket.holdStarted = nil
	if ticket.kind == "Downed" then
		ReviveSystem.resumeBleedOut(ticket.character, ReviveShop.ResumeMinSeconds)
	else
		-- Dead: no grace period (the panel and precheck use the normal respawn time). The respawn
		-- follows at once if its normal time has passed.
		TeamSystem.holdRespawn(ticket.character, nil)
	end
	if player.Parent == Players then
		player:SetAttribute("ReviveHoldUntil", nil)
	end
end

local function startHold(player: Player, ticket: Ticket)
	if ticket.holdUntil ~= nil or ticket.locked then
		return
	end
	local budget = math.min(ReviveShop.CheckoutHoldSeconds, ReviveShop.CheckoutHoldTotal - ticket.heldTotal)
	if budget < 1 then
		return -- this life already used its checkout time
	end
	local nowAt = workspace:GetServerTimeNow()
	if ticket.kind == "Downed" then
		if not ReviveSystem.pauseBleedOut(ticket.character, budget) then
			return
		end
	else
		local humanoid = ticket.character:FindFirstChildOfClass("Humanoid")
		if (humanoid and humanoid.Health > 0) or player.Character ~= ticket.character then
			return
		end
		if nowAt > ticket.at + Config.Match.RespawnSeconds - ReviveShop.DeadRequestMargin then
			return -- the free respawn is already on its way
		end
		TeamSystem.holdRespawn(ticket.character, nowAt + budget)
	end
	ticket.holdUntil = nowAt + budget
	ticket.holdStarted = nowAt
	player:SetAttribute("ReviveHoldUntil", ticket.holdUntil)
	-- The cap: a checkout that never reports back lets the clock run again.
	local holdUntil = ticket.holdUntil
	task.delay(budget, function()
		if tickets[player] == ticket and ticket.holdUntil == holdUntil and not ticket.locked then
			endHold(player, ticket)
		end
	end)
end

local function setTicket(player: Player, ticket: Ticket?)
	local old = tickets[player]
	if old and old ~= ticket and old.holdUntil ~= nil then
		-- The offer closed (revived, respawned, match over): drop its hold without restarting a clock.
		old.holdUntil = nil
		TeamSystem.holdRespawn(old.character, nil)
		if player.Parent == Players then
			player:SetAttribute("ReviveHoldUntil", nil)
		end
	end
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
	-- Finished off (or bled out) with the Robux window still open: the hold moves to the death ticket
	-- (same body, same intent), and so does the checkout time already used in this life.
	local carryHold = current ~= nil and current.character == character and current.holdUntil ~= nil
	local carriedTotal = 0
	if current and current.character == character then
		carriedTotal = current.heldTotal
		if current.holdUntil ~= nil and current.holdStarted ~= nil then
			carriedTotal += math.max(0, workspace:GetServerTimeNow() - current.holdStarted)
		end
	end
	ticketSeq += 1
	local ticket: Ticket = {
		id = ticketSeq,
		kind = kind,
		character = character,
		deathCFrame = deathCFrame,
		at = workspace:GetServerTimeNow(),
		matchIndex = matchIndex(),
		locked = false,
		heldTotal = carriedTotal,
	}
	setTicket(player, ticket)
	if carryHold then
		startHold(player, ticket)
	end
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

-- Everything a revive needs apart from the payment. Returns (ok, reason, clearTicket).
local function precheck(player: Player, ticket: Ticket): (boolean, string?, boolean)
	if ticket.locked then
		return false, "Already reviving.", false
	end
	local ok, reason = eligible(player)
	if not ok then
		return false, reason or "Revives can't be used now.", false
	end
	if ticket.matchIndex ~= matchIndex() then
		return false, "That revive offer has expired.", true
	end
	if usesLeft(player) <= 0 then
		return false, string.format("You've used all %d revives for this match.", ReviveShop.MaxUsesPerMatch), false
	end
	if DataService.get(player) == nil or DataService.isVolatile(player) then
		return false, "Your progress didn't load, so paid revives are off.", false
	end
	local character = ticket.character
	if player.Character ~= character or character.Parent == nil then
		return false, "That revive offer has expired.", true
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if ticket.kind == "Downed" then
		if not (humanoid and humanoid.Health > 0 and ReviveSystem.isDowned(character)) then
			return false, "You're no longer down.", false
		end
	else
		if humanoid and humanoid.Health > 0 then
			return false, "You're not down.", false
		end
		-- An open checkout holds the respawn (startHold), so its receipt can still revive.
		local deadline = math.max(ticket.at + Config.Match.RespawnSeconds, ticket.holdUntil or 0)
		if workspace:GetServerTimeNow() > deadline - ReviveShop.DeadRequestMargin then
			return false, "Too late: the free respawn is already on its way.", false
		end
	end
	return true, nil, false
end

-- Runs one revive. `price` is the Credits price (Method "Credits"). Returns (revived, reason).
-- Sends ReviveUsed on success; on failure the caller words the error.
local function runRevive(player: Player, ticket: Ticket, method: Method, price: number): (boolean, string?)
	local ok, reason, clear = precheck(player, ticket)
	if not ok then
		if clear and tickets[player] == ticket then
			setTicket(player, nil)
		end
		return false, reason
	end
	local profile = DataService.get(player) :: any
	if method == "Token" and profile.reviveTokens < 1 then
		return false, "You have no revive tokens."
	end
	if method == "Credits" and profile.credits < price then
		return false, string.format("Not enough Credits: %d CR needed, %d CR available.", price, profile.credits)
	end
	local team = TeamUtil.teamOf(player) :: string

	-- Reserve: the ticket is locked; nothing is charged until the new life is confirmed.
	ticket.locked = true
	local placed, result, atSpawn = pcall(place, player, ticket, team)
	local revived: Model? = if placed then result else nil
	if not placed then
		warn("[Blackline] revive placement failed: " .. tostring(result))
	end
	if revived == nil then
		-- Rollback: nothing was spent. A dead player who did get a fresh character keeps it (that is
		-- the normal respawn); otherwise the normal respawn timer still runs.
		ticket.locked = false
		if tickets[player] == ticket and player.Character ~= ticket.character then
			setTicket(player, nil)
		end
		return false, "The revive couldn't complete. Nothing was charged."
	end

	-- The match ended (or a new one began) while a dead player was loading: the reset respawns
	-- everyone anyway, so this revive bought nothing. Charge nothing.
	if ticket.matchIndex ~= matchIndex() or not State.isCombatLive() then
		ticket.locked = false
		if tickets[player] == ticket then
			setTicket(player, nil)
		end
		notice(player, "ReviveUsed", "The match ended during the revive. Nothing was charged.")
		return true, nil
	end

	-- Commit: the payment, one use, this ticket is spent.
	local committed = false
	DataService.update(player, function(p)
		if method == "Token" then
			if p.reviveTokens >= 1 then
				p.reviveTokens -= 1
				committed = true
			end
		elseif p.credits >= price then
			p.credits -= price
			committed = true
		end
	end)
	if not committed then
		warn("[Blackline] revive commit found no payment (" .. method .. ") for " .. player.Name)
	end
	countUse(player, ticket.matchIndex)
	if tickets[player] == ticket then
		setTicket(player, nil)
	else
		publishUses(player)
	end
	local after = DataService.get(player)
	local where = if atSpawn then " at your team spawn" else ""
	if method == "Token" then
		notice(player, "ReviveUsed", string.format("Revived at full health%s. Tokens left: %d", where, if after then after.reviveTokens else 0))
	else
		notice(player, "ReviveUsed", string.format("Revived at full health%s for %d CR", where, price))
	end
	return true, nil
end

local function rateLimited(player: Player, action: string, cooldown: number): boolean
	local now = os.clock()
	local record = lastAction[player]
	if record == nil then
		record = {}
		lastAction[player] = record
	end
	local stamps = record :: { [string]: number }
	local last = stamps[action]
	if last and now - last < cooldown then
		return true
	end
	stamps[action] = now
	return false
end

local function isWhole(value: any): boolean
	return typeof(value) == "number" and value == value and value == math.floor(value) and math.abs(value) < 2 ^ 31
end

local function onToken(player: Player, action: any, ticketId: any, a: any, b: any)
	if typeof(action) ~= "string" or not isWhole(ticketId) then
		return
	end
	local ticket = tickets[player]
	if action == "Respawn" then
		-- Free respawn from the downed panel: bleed out now. Never rate limited and never an error, so
		-- it can't be swallowed right after another button (a dead player's respawn is automatic).
		if ticket and ticket.id == ticketId and ticket.kind == "Downed" and not ticket.locked and player.Character == ticket.character then
			ReviveSystem.bleedOut(ticket.character)
		end
		return
	end
	if action == "IntentEnd" then
		-- The Robux window closed without a purchase: the clock runs again. Never rate limited.
		if ticket and ticket.id == ticketId and not ticket.locked then
			endHold(player, ticket)
		end
		return
	end
	if action ~= "Use" and action ~= "Credits" and action ~= "Intent" then
		return
	end
	if rateLimited(player, action, ReviveShop.UseCooldown) then
		return
	end
	if ticket == nil or ticket.id ~= ticketId then
		if action ~= "Intent" then
			notice(player, "ReviveUseError", "That revive offer has expired.")
		end
		return
	end

	if action == "Intent" then
		-- The Robux prompt is opening on the client. Remember the life it is for; the receipt decides.
		local product = ReviveShop.product(a)
		if product ~= nil then
			intents[player] = { character = ticket.character, at = os.clock(), sku = a :: string }
			-- Stop the clock while the Roblox window is open, but only when this purchase could revive
			-- now (eligible mode, uses left, profile loaded, still downed / dead) and is a real product.
			if product.productId ~= 0 and (precheck(player, ticket)) then
				startHold(player, ticket)
			end
		end
		return
	end

	if action == "Use" then
		local done, reason = runRevive(player, ticket, "Token", 0)
		if not done then
			notice(player, "ReviveUseError", reason or "The revive couldn't complete.")
		end
		return
	end

	-- Credits: the server's price must be the price the player saw.
	local price = creditPrice(player)
	if price == nil then
		notice(player, "ReviveUseError", string.format("You've used all %d revives for this match.", ReviveShop.MaxUsesPerMatch))
		return
	end
	if b ~= ReviveShop.PriceVersion or a ~= price then
		publishUses(player)
		notice(player, "ReviveUsePrice", string.format("The revive price is now %d CR. Tap again to confirm.", price))
		return
	end
	local done, reason = runRevive(player, ticket, "Credits", price)
	if not done then
		notice(player, "ReviveUseError", reason or "The revive couldn't complete. Nothing was charged.")
	end
end

-- Robux receipt granted and saved (PurchaseSystem.ReviveGranted, own thread).
local function onRobuxGranted(player: Player, _product: ReviveShop.Product, _isTest: boolean)
	local intent = intents[player]
	local ticket = tickets[player]
	if intent == nil then
		return -- bought in HQ (or a Roblox retry): the token is simply in inventory
	end
	intents[player] = nil
	local fresh = os.clock() - intent.at <= ReviveShop.IntentSeconds
	if not (fresh and ticket and ticket.character == intent.character) then
		notice(player, "ReviveKept", "Revive token saved for your next down (this life already ended).")
		return
	end
	local done, reason = runRevive(player, ticket, "Token", 0)
	if not done then
		if tickets[player] == ticket then
			endHold(player, ticket) -- the clock runs again; the token stays in inventory
		end
		notice(player, "ReviveKept", string.format("%s Your new token is saved for later.", reason or "The revive couldn't run now."))
	end
end

-- Credits purchase (HQ) ---------------------------------------------------------------------------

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

local function status(player: Player): string
	local profile = DataService.get(player)
	if profile == nil then
		return player.Name .. ": profile not loaded"
	end
	local ticket = tickets[player]
	local offer = ReviveShop.singleOffer(profile.reviveRobuxBuys, profile.reviveSpecials)
	local specials = {}
	for _, p in ReviveShop.openSpecials(profile.reviveRobuxBuys, profile.reviveSpecials) do
		table.insert(specials, p.sku)
	end
	local price = creditPrice(player)
	return string.format(
		"%s: tokens %d, uses left %d/%d, next CR revive %s, Robux revive buys %d, single offer %s (R$%d), specials open [%s], ticket %s%s",
		player.Name,
		profile.reviveTokens,
		usesLeft(player),
		ReviveShop.MaxUsesPerMatch,
		if price then tostring(price) .. " CR" else "none",
		profile.reviveRobuxBuys,
		offer.sku,
		offer.displayRobux,
		table.concat(specials, ","),
		if ticket then ticket.kind .. " #" .. ticket.id .. (if ticket.locked then " (locked)" else "") else "none",
		if intents[player] then ", Robux intent pending" else ""
	)
end

-- /cwrevive [tokens <n> | receipt <sku> [id] | now [sku] [delay] | uses | buys <n> | specials reset]
-- args[1] is the command itself. Returns the reply text.
function ReviveTokenSystem.devCommand(target: Player, args: { string }): string
	if not RunService:IsStudio() then
		return "Studio only"
	end
	local sub = string.lower(args[2] or "")
	if sub == "tokens" then
		local count = tonumber(args[3])
		if count == nil then
			return "Usage: /cwrevive tokens <n>"
		end
		return if ReviveTokenSystem.devSetTokens(target, count) then "Revive tokens set to " .. math.floor(count) else "Profile not loaded"
	elseif sub == "receipt" then
		-- Test stub: a fake Robux receipt through PurchaseSystem's real handler (no Robux).
		return PurchaseSystem.devReceipt(target, args[3] or "", args[4] or tostring(os.time()))
	elseif sub == "now" then
		-- Simulates the panel's REVIVE NOW: records the intent for the current life, then a fake
		-- receipt after [delay] seconds (a delay past the free respawn tests the "kept" path).
		local ticket = tickets[target]
		if ticket == nil then
			return "No open revive ticket: get downed or killed first (/cwrevive down | die)"
		end
		local profile = DataService.get(target)
		local sku = args[3] or (if profile then ReviveShop.singleOffer(profile.reviveRobuxBuys, profile.reviveSpecials).sku else "revive_1")
		if ReviveShop.product(sku) == nil then
			return "Unknown sku (" .. table.concat(ReviveShop.Order, " | ") .. ")"
		end
		-- [delay] "cancel" = the window closes without a purchase after 3 s (tests the clock resuming).
		local cancel = string.lower(args[4] or "") == "cancel"
		local delay = math.clamp(tonumber(args[4]) or 0, 0, 120)
		intents[target] = { character = ticket.character, at = os.clock(), sku = sku }
		startHold(target, ticket) -- exactly like the panel's Intent
		local held = if ticket.holdUntil then string.format("; clock held %.0fs", ticket.holdUntil - workspace:GetServerTimeNow()) else "; no hold"
		if cancel then
			task.delay(3, function()
				intents[target] = nil
				if tickets[target] == ticket and not ticket.locked then
					endHold(target, ticket)
				end
				print("[Blackline] test checkout canceled: clock running again")
			end)
			return string.format("Intent for %s recorded (%s ticket #%d)%s; canceling in 3s", sku, ticket.kind, ticket.id, held)
		end
		local id = "now-" .. tostring(os.time()) .. "-" .. tostring(math.random(1000, 9999))
		task.delay(delay, function()
			print("[Blackline] " .. PurchaseSystem.devReceipt(target, sku, id))
		end)
		return string.format("Intent for %s recorded (%s ticket #%d)%s; test receipt %s in %.1fs", sku, ticket.kind, ticket.id, held, id, delay)
	elseif sub == "uses" then
		ReviveTokenSystem.devResetUses(target)
		return "Revive allowance reset for this match: " .. usesLeft(target) .. " left"
	elseif sub == "buys" then
		local count = tonumber(args[3])
		if count == nil then
			return "Usage: /cwrevive buys <n>"
		end
		local ok = DataService.update(target, function(p)
			p.reviveRobuxBuys = math.clamp(math.floor(count), 0, 1e6)
		end)
		return if ok then "Robux revive purchases set to " .. math.floor(count) else "Profile not loaded"
	elseif sub == "specials" then
		local ok = DataService.update(target, function(p)
			p.reviveSpecials = {}
		end)
		return if ok then "One-time specials reset (unused again)" else "Profile not loaded"
	elseif sub == "down" then
		if ReviveSystem.devDown(target) then
			return "Downed (bleed-out " .. Config.Revive.BleedOutSeconds .. "s)"
		end
		return "Not downed: needs live combat and a standing teammate or team bot (add bots first)"
	elseif sub == "die" then
		local character = target.Character
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		if humanoid == nil then
			return "No character"
		end
		humanoid.Health = 0
		return "Killed: the death panel should show for " .. Config.Match.RespawnSeconds .. "s"
	end
	return status(target)
end

-- Lifecycle ---------------------------------------------------------------------------------------

function ReviveTokenSystem.init()
	Net.event("ReviveToken").OnServerEvent:Connect(onToken)
	Net.event("ReviveBuy").OnServerEvent:Connect(onBuy)
	PurchaseSystem.ReviveGranted:Connect(onRobuxGranted)

	DataService.Changed:Connect(function(player: Player, profile: any)
		if player:GetAttribute("ReviveTokens") ~= profile.reviveTokens then
			player:SetAttribute("ReviveTokens", profile.reviveTokens)
		end
		-- [ReviveRobux] loyalty / one-time specials, so the panel and HQ offer the right product.
		if player:GetAttribute("ReviveRobuxBuys") ~= profile.reviveRobuxBuys then
			player:SetAttribute("ReviveRobuxBuys", profile.reviveRobuxBuys)
		end
		local specials = ReviveShop.encodeSpecials(profile.reviveSpecials)
		if player:GetAttribute("ReviveSpecials") ~= specials then
			player:SetAttribute("ReviveSpecials", specials)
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
		lastAction[player] = nil
		lastBuy[player] = nil
		intents[player] = nil
	end)
end

function ReviveTokenSystem.start()
	for _, player in Players:GetPlayers() do
		publishUses(player)
	end
end

return ReviveTokenSystem
