--!strict
-- Read-only catalog details. Values come from the same definitions as the game.
local shared = game:GetService("ReplicatedStorage").CrosswireShared
local player = game:GetService("Players").LocalPlayer
local P = require(shared.Progression)
local registry = require(shared.Weapons.Registry)
local gadgets = require(shared.Weapons.Gadgets)
local cfg = require(shared.PortWildlife)
local Kit = require(script.Parent.Kit)
local Stats = {}
local modal: any = nil
local list: ScrollingFrame
local amber = Color3.fromRGB(255, 180, 89)
local ice = Color3.fromRGB(117, 230, 212)
local white = Color3.fromRGB(239, 244, 252)
local slate = Color3.fromRGB(26, 39, 54)
type Row = { label: string, value: string, ratio: number? }
local function fmt(n: number): string
	return tostring(math.round(n * 100) / 100)
end
function Stats.rows(item: any): { Row }
	local rows: { Row } = {}
	local function add(label: string, v: any, suffix: string?, ratio: number?)
		if v ~= nil and v ~= "" then
			table.insert(rows, {
				label = label,
				value = (if typeof(v) == "number" then fmt(v) else tostring(v)) .. (suffix or ""),
				ratio = ratio,
			})
		end
	end
	local id = item.id
	add("CLASS", item.role)
	add("RARITY", item.rarity)
	local pet = id:sub(5)
	if item.collection == "Companions" and cfg.Health[pet] then
		local xp = player:GetAttribute("PetXP_" .. pet) or 0
		local lv = cfg.level(xp)
		local multiplier = 1 + (lv - 1) * cfg.Upgrade
		local cap = if lv == 1 then cfg.Level2 else cfg.Level3
		local base = if lv == 1 then 0 else cfg.Level2
		add("LEVEL " .. lv, if lv == 3 then "MAX" else xp .. " / " .. cap .. " XP", nil, (xp - base) / (cap - base))
		for rank, threshold in { 0, cfg.Level2, cfg.Level3 } do
			local bonus = 1 + (rank - 1) * cfg.Upgrade
			local benefit = if pet == "Cairn"
				then ("Gaze " .. math.floor(cfg.GazeDamage * bonus) .. (if rank >= 2 then " + horns" else ""))
				elseif pet == "Brineback" then (
					"Stomp "
					.. math.floor(cfg.StompDamage * bonus)
					.. " / venom "
					.. math.floor(cfg.PoisonDamage * bonus)
				)
				elseif cfg.WolfBite[pet] then ("Bite " .. math.floor(cfg.WolfBite[pet] * bonus) .. " / special " .. math.floor(cfg.WolfPounce[pet] * bonus))
				else ("Scan every " .. fmt(cfg.ScanPeriod / bonus) .. "s")
			add(
				"BOND "
					.. rank
					.. "   /   "
					.. (if rank == lv then "NOW" elseif rank < lv then "EARNED" else threshold .. " XP"),
				benefit
			)
		end
		add("HEALTH", cfg.Health[pet], " HP")
		add("LIVES PER MATCH", cfg.Lives)
		add("RESPAWN", cfg.Respawn, " s")
		if pet == "Aerie" or pet == "Buoy" then
			add("SCAN INTERVAL", cfg.ScanPeriod / multiplier, " s")
			add("MARK TIME", cfg.ScanDuration, " s")
		end
		if pet == "Aerie" then
			add("FLIGHT", cfg.FlightSeconds, " s")
			add("PERCH TIME", cfg.RestSeconds, " s")
			add("SKY SIGHT", cfg.Vision, " studs")
			add("LIFT HEIGHT", cfg.LiftHeight, " studs")
			add("SLAM", cfg.SlamDamage, " HP")
		elseif pet == "Buoy" then
			add("SCAN RADIUS", cfg.Radius, " studs")
			add("CLIMB", cfg.ClimbTime, " s")
			add("ROPE LIFETIME", cfg.RopeTime, " s")
		elseif pet == "Brineback" then
			add("VENOM", math.floor(cfg.PoisonDamage * multiplier), " HP / " .. fmt(cfg.PoisonInterval) .. " s")
			add("VENOM RADIUS", cfg.PoisonRadius, " studs")
			add("STOMP", math.floor(cfg.StompDamage * multiplier), " HP")
			add("STOMP REACH", cfg.StompRadius, " studs")
			add("STOMP COOLDOWN", cfg.StompCooldown, " s")
			add("DEATH CLOUD", cfg.DeathDamage, " HP")
			add("CLOUD RADIUS", cfg.DeathRadius, " studs")
		elseif pet == "Frostfang" or pet == "Anubis" then
			-- [Cinematic] the wolves (numbers: PortWildlife reveal mirrors of Config.CompanionSkills)
			local frost = pet == "Frostfang"
			add(if frost then "SHADOW POUNCE" else "JUDGMENT BEAM", math.floor(cfg.WolfPounce[pet] * multiplier), " HP")
			add(if frost then "FROST FANG" else "EMP BITE", math.floor(cfg.WolfBite[pet] * multiplier), " HP")
			add(if frost then "MOON HOWL" else "PULSE SCAN", cfg.WolfCall[pet], " studs")
		else
			add("BITE", cfg.Bite, " HP")
			add("HORNS", if lv >= 2 then "+" .. cfg.HornDamage .. " HP" else "LV 2   /   +" .. cfg.HornDamage .. " HP")
			add("CHARGE SPEED", cfg.ChargeSpeed, " studs/s")
			add("CHARGE COOLDOWN", cfg.Cooldown, " s")
			add("VIOLET GAZE", math.floor(cfg.GazeDamage * multiplier), " HP")
			add("GAZE COOLDOWN", cfg.GazeCooldown, " s")
			add("GAZE RANGE", cfg.GazeRange, " studs")
		end
		add("LEVELS 2 / 3", cfg.Level2 .. " / " .. cfg.Level3 .. " XP")
		add("BOND XP", cfg.XPInterval, " XP per " .. cfg.XPInterval .. " s")
		add("SHOP UNLOCK", "Cosmetic follower")
		add("MATCH SKILLS", "Tame on Breakwater")
	elseif item.kind == "Weapon" or item.kind == "Melee" then
		for _, bar in P.statBars(id) or {} do
			add(bar.label, math.round(bar.value * 100), " / 100", bar.value)
		end
		local def = registry.get(id)
		if def then
			add("BASE DAMAGE", def.damage, " HP")
			add("MOVE SPEED", def.moveSpeed, "x")
			if def.melee then
				add("REACH", def.melee.range, " studs")
				add("SWING TIME", def.melee.swingSeconds, " s")
				add("POWER", if item.power then item.power.name else nil)
				if item.power then
					add("POWER RANGE", item.power.meters, " m")
				end
			else
				add("MODE", def.fireMode)
				add("RATE", def.rpm, " / min")
				add("MAGAZINE", def.magazine)
				add("RESERVE", if registry.unlimitedReserve() then "Unlimited" else registry.reserveOf(def))
				add("RELOAD", def.reloadSeconds, " s")
				add("RANGE", def.range, " studs")
				add("HEAD BONUS", def.headMultiplier, "x")
				if def.pellets > 1 then
					add("PELLETS", def.pellets)
				end
			end
		end
	elseif item.kind == "Gadget" then
		local g: any = gadgets.get(id)
		if g then
			for _, field in
				{
					{ "cooldown", "COOLDOWN", " s" },
					{ "charges", "CHARGES / LIFE" },
					{ "duration", "BASE DURATION", " s" },
					{ "health", "HEALTH", " HP" },
					{ "healAmount", "HEALING", " HP" },
					{ "healSeconds", "HEAL TIME", " s" },
					{ "range", "RANGE", " studs" },
					{ "scanRadius", "SCAN RADIUS", " studs" },
					{ "scanInterval", "SCAN INTERVAL", " s" },
					{ "markSeconds", "MARK TIME", " s" },
					{ "speed", "SPEED", " studs/s" },
					{ "climb", "CLIMB", " studs/s" },
					{ "ceiling", "CEILING", " studs" },
					{ "hitsToDissipate", "DECOY HITS" },
					{ "placeRange", "PLACEMENT", " studs" },
					{ "armSeconds", "DELAY", " s" },
					{ "breachRadius", "RADIUS", " studs" },
					{ "revealSeconds", "REVEAL", " s" },
					{ "radius", "RADIUS", " studs" },
					{ "damage", "BASE DAMAGE", " HP" },
					{ "barrierDamage", "BARRIER DAMAGE", " HP" },
					{ "disableSeconds", "DISABLE TIME", " s" },
					{ "blurSeconds", "BLUR TIME", " s" },
					{ "windupSeconds", "WINDUP", " s" },
					{ "zipSpeed", "ZIP SPEED", " studs/s" },
					{ "zipMaxSeconds", "MAX ZIP TIME", " s" },
					{ "minRange", "MIN RANGE", " studs" },
					{ "coneDegrees", "SCAN HALF-ANGLE", "°" },
					{ "placeDistance", "DEPLOY DISTANCE", " studs" },
					{ "barrierSize", "DIMENSIONS", " studs" },
				}
			do
				add(field[2], g[field[1]], field[3])
			end
		end
	else
		add("EQUIP SLOT", item.slot)
		add("COLLECTION", item.collection)
		local base = if item.weapon then P.shopItem(item.weapon) else nil
		add("COMPATIBLE WITH", if base then base.displayName else item.weapon)
		if item.color then
			add("COLOR", "#" .. item.color:ToHex())
		end
		add("GAMEPLAY BONUS", "None")
	end
	if item.earn then
		add("UNLOCK", item.earn.caption)
	end
	add("PRICE", if item.free then "Included" elseif P.isForSale(id) then tostring(item.price) .. " CR" else "Reward")
	return rows
end
function Stats.close(): boolean
	if not modal or not modal:isOpen() then
		return false
	end
	modal:close()
	return true
end
function Stats.isOpen(): boolean
	return modal ~= nil and modal:isOpen()
end
function Stats.show(item: any)
	if not item then
		return
	end
	if not modal then
		modal = Kit.modal("ItemStats", {
			title = "ITEM STATS",
			size = Vector2.new(482, 386),
			exclusive = false,
			displayOrder = 85,
			dismissOnDim = false,
		})
		list = Kit.new("ScrollingFrame", {
			Name = "StatRows",
			Size = UDim2.fromScale(1, 1),
			ScrollBarThickness = 5,
			ScrollBarImageColor3 = amber,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollingDirection = Enum.ScrollingDirection.Y,
		}, modal.body)
	end
	list:ClearAllChildren()
	local function label(
		parent: Instance,
		text: string,
		x: number,
		y: number,
		w: number,
		h: number,
		size: number,
		color: Color3,
		right: boolean?
	): TextLabel
		return Kit.new("TextLabel", {
			BackgroundTransparency = 1,
			Text = text,
			Font = Enum.Font.GothamBold,
			TextColor3 = color,
			TextSize = size,
			Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(w, h),
			TextXAlignment = if right then Enum.TextXAlignment.Right else Enum.TextXAlignment.Left,
			ZIndex = 4,
		}, parent)
	end
	local badges = require(script.Parent.RankBadge)
	local pets: { [string]: number } = { Aerie = 1, Buoy = 2, Brineback = 3, Cairn = 4 }
	local skills: { [string]: number } =
		{ ["SKY SIGHT"] = 5, ["SCAN RADIUS"] = 6, ["ROPE LIFETIME"] = 7, STOMP = 8, ["VIOLET GAZE"] = 9 }
	local portrait = if item.collection == "Companions" then pets[item.id:sub(5)] else nil
	local icon = if portrait then badges.draw(list, portrait, 6, 0, 30, true) else nil
	local left = if icon then 44 else 9
	label(list, string.upper(item.displayName), left, 0, 437 - left, 30, 20, amber)
	local y = 34
	for i, row in Stats.rows(item) do
		local h = if row.ratio then 37 else 31
		local line = Kit.new("Frame", {
			Name = row.label,
			Size = UDim2.fromOffset(444, h),
			Position = UDim2.fromOffset(0, y),
			BackgroundColor3 = slate,
			BackgroundTransparency = if i % 2 == 0 then 0.2 else 0,
			BorderSizePixel = 0,
		}, list)
		local cell = if portrait then skills[row.label] else nil
		local badge = if row.label == "RARITY" and item.rarity
			then badges.draw(line, item.rarity, 6, 2, 26)
			elseif cell then badges.draw(line, cell, 6, 2, 26, true)
			else nil
		local start = if badge then 38 else 10
		label(line, row.label, start, 0, 194 - start, 30, 12, white)
		local v = label(line, row.value, 195, 0, 238, 30, 14, ice, true)
		v.TextScaled = true
		Kit.new("UITextSizeConstraint", { MaxTextSize = 14 }, v)
		if row.ratio then
			Kit.new("Frame", {
				Name = "Bar",
				BorderSizePixel = 0,
				Size = UDim2.fromOffset(math.round(424 * math.clamp(row.ratio, 0, 1)), 3),
				Position = UDim2.fromOffset(10, 29),
				BackgroundColor3 = amber,
			}, line)
		end
		y += h + 2
	end
	local desc = label(list, item.description or "", 10, y + 5, 424, 100, 13, white)
	desc.TextWrapped = true
	desc.TextYAlignment = Enum.TextYAlignment.Top
	list.CanvasSize = UDim2.fromOffset(0, y + 112)
	list.CanvasPosition = Vector2.zero
	modal:open()
end
function Stats.button(parent: Instance, pos: UDim2, selected: () -> any): TextButton
	local b: TextButton = Kit.new("TextButton", {
		Name = "Stats",
		Text = "STATS",
		Position = pos,
		Size = UDim2.fromOffset(76, 36),
		BackgroundColor3 = slate,
		TextColor3 = amber,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		ZIndex = 12,
	}, parent)
	Kit.new("UIStroke", { Color = amber, Transparency = 0.32, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, b)
	b.Activated:Connect(function()
		Stats.show(selected())
	end)
	return b
end
return Stats
