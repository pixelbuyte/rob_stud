--!strict
-- [Creator] Creator mode smoke test (docs/blackline/CREATOR_MODE.md section 8.1, integrator A2).
-- Run from the repository root with Lune 0.11.2:
--   lune run tools/blackline/creator-smoke.luau
-- Pure checks only: no Roblox services, no network, no game code beyond the pure / data modules.
-- Groups: 1 CreatorConfig, 2 CreatorCatalog, 3 Gate (dependency-free), 4 PlaneSplit, 5 ItemStats,
-- 6 EyeRestore, 7 syntax of every new and changed creator-mode file, 8 merge wiring (remotes, ORDER).
-- Prints "creator-smoke: N checks passed" and exits non-zero on the first failure.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local rb = require("@lune/roblox")

local function run(file: string, env: { [string]: any }?): any
	local source = fs.readFile("src/" .. file .. ".luau")
	local e = table.clone(rb) :: { [string]: any }
	for k, v in env or {} do
		e[k] = v
	end
	return luau.load(source, { debugName = file, environment = e, injectGlobals = true })()
end

local req = function(m: any): any
	return assert(m)
end

local checks = 0
local function check(cond: any, what: string)
	if not cond then
		print("creator-smoke FAIL: " .. what)
		process.exit(1)
	end
	checks += 1
end

local function setOf(list: { any }): { [any]: boolean }
	local set = {}
	for _, v in list do
		set[v] = true
	end
	return set
end

local function sameList(a: { any }, b: { any }): boolean
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

----------------------------------------------------------------------------------------------------
-- 1. CreatorConfig

local CreatorConfig = run("shared/CreatorConfig")
check(type(CreatorConfig) == "table", "CreatorConfig loads")
local toggles: { string } = CreatorConfig.ToggleIds
local actions: { string } = CreatorConfig.ActionIds
local toggleSet, actionSet = setOf(toggles), setOf(actions)
local uniqueToggles, uniqueActions = 0, 0
for _ in toggleSet do
	uniqueToggles += 1
end
for _ in actionSet do
	uniqueActions += 1
end
check(#toggles == 13 and uniqueToggles == 13, "ToggleIds has 13 unique entries")
check(#actions == 20 and uniqueActions == 20, "ActionIds has 20 unique entries")
for actionId, toggleId in CreatorConfig.ActionRequires do
	check(actionSet[actionId], "ActionRequires key is an action: " .. tostring(actionId))
	check(toggleSet[toggleId], "ActionRequires value is a toggle: " .. tostring(toggleId))
end
for _, id in actions do
	local seconds = CreatorConfig.Cooldowns[id]
	check(type(seconds) == "number" and seconds > 0, "Cooldowns entry for " .. id)
end
for id in CreatorConfig.SettingActions do
	check(actionSet[id], "SettingActions key is an action: " .. tostring(id))
end
check(not toggleSet[CreatorConfig.MasterToggle] and not toggleSet[CreatorConfig.AllToggle], "master / all ids are not toggles")
check(sameList(CreatorConfig.Freeze.Choices, { 8, 12, 15 }), "Freeze.Choices == {8, 12, 15}")
check(CreatorConfig.Freeze.MaxSeconds == 15, "Freeze.MaxSeconds == 15")
check(setOf(CreatorConfig.Freeze.Choices)[CreatorConfig.Freeze.DefaultSeconds], "Freeze.DefaultSeconds is a choice")
check(CreatorConfig.Speed.Min == 1 and CreatorConfig.Speed.Max == 4, "Speed 1..4")
local comboDamage: { number } = {}
for _, step in CreatorConfig.HandCombat.Combo do
	table.insert(comboDamage, step.damage)
end
check(sameList(comboDamage, { 20, 20, 30, 45 }), "HandCombat.Combo damages 20, 20, 30, 45")
check(CreatorConfig.HandCombat.ReachStuds == 7, "HandCombat.ReachStuds == 7")
local shot = CreatorConfig.HandCombat.Shot
check(shot.PerSecond == 12 and shot.SpeedStudsPerSecond == 600 and shot.Damage == 22, "HandShot 12/s, 600 studs/s, 22 damage")
local domain = CreatorConfig.Domain
check(domain.Radius == 40 and domain.DurationSeconds == 6 and domain.TickSeconds == 0.25, "Domain 40 studs, 6 s, 0.25 s ticks")
check(CreatorConfig.Creatures.Max == 6, "Creatures.Max == 6")
check(sameList(CreatorConfig.Creatures.Ids, { "aerie", "buoy", "brineback", "cairn", "frostfang", "anubis" }), "Creatures.Ids")
check(CreatorConfig.Equip.OutOfCombatSeconds == 3 and CreatorConfig.Equip.SwapCooldownSeconds == 2, "Equip 3 s out of combat, 2 s swap cooldown")
check(CreatorConfig.GroupRankMin == 254, "GroupRankMin == 254")
check(type(CreatorConfig.AllowPublicServers) == "boolean", "AllowPublicServers is a boolean")
check(CreatorConfig.Ui.HudButton >= 56 and CreatorConfig.Ui.HudButtonMin >= 44 and CreatorConfig.Ui.LauncherSize >= 44, "touch targets 56 / 44 px")
-- Replicated config never carries an allowlist (D2).
local configSource = fs.readFile("src/shared/CreatorConfig.luau")
check(string.find(configSource, "Allowlist", 1, true) == nil and string.find(configSource, "UserIds", 1, true) ~= nil, "no allowlist in replicated config")

----------------------------------------------------------------------------------------------------
-- 2. CreatorCatalog

local Shared: { [string]: any } = { CreatorConfig = CreatorConfig }
local CreatorCatalog = run("shared/CreatorCatalog", { script = { Parent = Shared }, require = req })
Shared.CreatorCatalog = CreatorCatalog
local seenIds: { [string]: boolean } = {}
local perToggle: { [string]: number } = {}
for _, entry in CreatorCatalog.Entries do
	check(type(entry.id) == "string" and not seenIds[entry.id], "catalog id unique: " .. tostring(entry.id))
	seenIds[entry.id] = true
	check(type(entry.name) == "string" and entry.name ~= "", "catalog name " .. entry.id)
	if entry.toggleId ~= nil then
		check(toggleSet[entry.toggleId], "catalog toggleId is a toggle: " .. entry.id)
		perToggle[entry.toggleId] = (perToggle[entry.toggleId] or 0) + 1
	end
	if entry.actionId ~= nil then
		check(actionSet[entry.actionId], "catalog actionId is an action: " .. entry.id)
	end
	check(#entry.stats > 0, "catalog stats " .. entry.id)
	for _, stat in entry.stats do
		check(type(stat.label) == "string" and stat.label ~= "", "stat label " .. entry.id)
		check(type(stat.value) == "string" and stat.value ~= "", "stat value " .. entry.id .. " " .. tostring(stat.label))
	end
	check(CreatorCatalog.get(entry.id) == entry, "CreatorCatalog.get " .. entry.id)
end
for _, id in toggles do
	check(perToggle[id] == 1, "exactly one catalog entry for toggle " .. id)
	check(CreatorCatalog.forToggle(id) ~= nil, "forToggle " .. id)
end

----------------------------------------------------------------------------------------------------
-- 3. Gate: loaded with no game, script or require, to prove it is dependency-free

local gateSource = fs.readFile("src/server/Creator/Gate.luau")
check(string.find(gateSource, "require%s*%(") == nil and string.find(gateSource, "GetService", 1, true) == nil, "Gate source has no require / GetService")
local Gate = luau.load(gateSource, {
	debugName = "Gate",
	environment = {
		require = function()
			error("Gate must not require anything")
		end,
	},
	injectGlobals = true,
})()
local alice = { UserId = 11 }
local bob = { UserId = 22 }
local function model(attrs: { [string]: any }): any
	return {
		GetAttribute = function(_self: any, key: string): any
			return attrs[key]
		end,
	}
end
check(Gate.sessionKind() == "Public", "Gate default session Public")
check(not Gate.rewardsBlocked(alice) and not Gate.matchIsTest(), "rewards open by default")
Gate.setSessionKind("Private")
Gate.setMatchTest(true)
check(Gate.matchIsTest() and Gate.rewardsBlocked(bob), "setMatchTest(true) blocks a player")
Gate.resetMatch()
check(not Gate.matchIsTest() and not Gate.rewardsBlocked(bob), "resetMatch unblocks")
Gate.blockUser(22)
Gate.resetMatch()
check(Gate.rewardsBlocked(bob) and Gate.userBlocked(22) and not Gate.rewardsBlocked(alice), "blockUser survives resetMatch")
Gate.markCreator(alice, false)
check(Gate.isCreatorKill(alice), "marked creator kill")
Gate.resetMatch()
check(not Gate.isCreatorKill(alice), "non-sticky mark cleared by resetMatch")
Gate.markCreator(bob, true)
Gate.resetMatch()
check(Gate.isCreatorKill(bob), "sticky mark survives resetMatch")
check(Gate.isCreatorKill(model({ CreatorSpawned = true })), "CreatorSpawned model is a creator kill")
check(not Gate.isCreatorKill(model({ Betrayed = true })), "a Betrayed bot's kills are not creator kills")
check(Gate.isBetrayedTeamKill(model({ Betrayed = true, CrosswireTeam = "Teal" }), "Teal"), "Betrayed bot on its own team is a betrayed team kill")
check(not Gate.isBetrayedTeamKill(model({ Betrayed = true, CrosswireTeam = "Teal" }), "Amber"), "Betrayed bot on an enemy still counts")
check(not Gate.isBetrayedTeamKill(model({ CrosswireTeam = "Teal" }), "Teal"), "a plain bot team kill is not a betrayed one")
check(not Gate.isBetrayedTeamKill(model({ Betrayed = true }), nil) and not Gate.isBetrayedTeamKill(model({ Betrayed = true }), ""), "no victim team never counts")
check(not Gate.isBetrayedTeamKill(nil, "Teal") and not Gate.isBetrayedTeamKill("x", "Teal"), "junk attackers never count")
check(not Gate.isBetrayedTeamKill({
	GetAttribute = function()
		error("destroyed")
	end,
}, "Teal"), "an erroring model never errors (betrayed team kill)")
check(not Gate.isCreatorKill(model({})), "plain model is not a creator kill")
check(not Gate.isCreatorKill(nil) and not Gate.isCreatorKill("x") and not Gate.isCreatorKill(5), "nil / string / number never count")
check(not Gate.isCreatorKill({
	GetAttribute = function()
		error("destroyed")
	end,
}), "an erroring model never errors")

----------------------------------------------------------------------------------------------------
-- 4. PlaneSplit (pure: Vector3 / CFrame only)

local PlaneSplit = luau.load(fs.readFile("src/shared/Util/PlaneSplit.luau"), {
	debugName = "PlaneSplit",
	environment = { Vector3 = rb.Vector3, Vector2 = rb.Vector2, CFrame = rb.CFrame },
	injectGlobals = true,
})()
local Vector3, CFrame = rb.Vector3, rb.CFrame
math.randomseed(20261213) -- Lune has no Random datatype: a seeded math.random stands in
local rng = {
	NextNumber = function(_self: any, low: number, high: number): number
		return low + (high - low) * math.random()
	end,
}
local function component(v: any, axis: string): number
	return if axis == "X" then v.X elseif axis == "Y" then v.Y else v.Z
end
local function near(a: number, b: number, tolerance: number): boolean
	return math.abs(a - b) <= tolerance * math.max(1, math.abs(a), math.abs(b))
end
local splits, misses = 0, 0
for i = 1, 200 do
	local size = Vector3.new(rng:NextNumber(1, 40), rng:NextNumber(1, 40), rng:NextNumber(1, 40))
	local cf = CFrame.new(rng:NextNumber(-500, 500), rng:NextNumber(-50, 200), rng:NextNumber(-500, 500))
		* CFrame.fromEulerAnglesXYZ(rng:NextNumber(-math.pi, math.pi), rng:NextNumber(-math.pi, math.pi), rng:NextNumber(-math.pi, math.pi))
	local inside = Vector3.new(rng:NextNumber(-0.45, 0.45) * size.X, rng:NextNumber(-0.45, 0.45) * size.Y, rng:NextNumber(-0.45, 0.45) * size.Z)
	local point = cf:PointToWorldSpace(inside)
	local normal = Vector3.new(rng:NextNumber(-1, 1), rng:NextNumber(-1, 1), rng:NextNumber(-1, 1))
	if normal.Magnitude < 0.05 then
		normal = Vector3.new(0, 1, 0)
	end
	local s = PlaneSplit.split(cf, size, point, normal, 0.4)
	if s == nil then
		misses += 1
		continue
	end
	splits += 1
	local whole = PlaneSplit.volume(size)
	check(near(PlaneSplit.volume(s.a.size) + PlaneSplit.volume(s.b.size), whole, 1e-6), "volume kept #" .. i)
	check(s.a.cframe.Rotation:FuzzyEq(cf.Rotation) and s.b.cframe.Rotation:FuzzyEq(cf.Rotation), "rotation kept #" .. i)
	local wn = s.worldNormal
	check((s.a.cframe.Position - s.b.cframe.Position):Dot(wn) > 0, "pieces on opposite sides #" .. i)
	local full = component(size, s.axis)
	local la, lb = component(s.a.size, s.axis), component(s.b.size, s.axis)
	check(near(la + lb, full, 1e-6), "extents add up along the axis #" .. i)
	-- Union of the two extents along the world axis equals the original extent.
	-- Roblox positions are float32: compare world extents to a few ulps of the coordinate size.
	local posTolerance = 1e-4 + 2e-6 * cf.Position.Magnitude
	local function nearPos(x: number, y: number): boolean
		return math.abs(x - y) <= posTolerance
	end
	local centre = cf.Position:Dot(wn)
	local aLow, aHigh = s.a.cframe.Position:Dot(wn) - la / 2, s.a.cframe.Position:Dot(wn) + la / 2
	local bLow, bHigh = s.b.cframe.Position:Dot(wn) - lb / 2, s.b.cframe.Position:Dot(wn) + lb / 2
	check(nearPos(math.min(aLow, bLow), centre - full / 2) and nearPos(math.max(aHigh, bHigh), centre + full / 2), "union equals the original #" .. i)
	check(nearPos(aLow, bHigh), "pieces meet at the cut #" .. i)
	local upper = PlaneSplit.upperIndex(s)
	local higher = if s.a.cframe.Position.Y >= s.b.cframe.Position.Y then "a" else "b"
	check(upper == higher, "upperIndex picks the higher centre #" .. i)
	local tilt = PlaneSplit.tilt(normal, wn)
	check(tilt >= 0 and tilt <= math.pi / 2 + 1e-9, "tilt range #" .. i)
	local slide = PlaneSplit.slideDirection(normal, wn)
	if tilt > 1e-3 and slide.Magnitude > 0 then
		check(near(slide.Magnitude, 1, 1e-6) and slide.Y <= 1e-9, "slideDirection unit and downward #" .. i)
	end
end
check(splits >= 100, "most random planes split (" .. splits .. " of 200)")
-- Planes outside the box or too near a face give nil.
local box = CFrame.new(10, 5, -3) * CFrame.fromEulerAnglesXYZ(0.4, 0.9, -0.2)
local boxSize = Vector3.new(8, 12, 6)
local up = box.UpVector
check(PlaneSplit.split(box, boxSize, box.Position + up * 7, up, 0.4) == nil, "plane outside the box gives nil")
check(PlaneSplit.split(box, boxSize, box.Position + up * 5.9, up, 0.4) == nil, "plane too near a face gives nil")
check(PlaneSplit.split(box, boxSize, box.Position, Vector3.new(0, 0, 0), 0.4) == nil, "zero normal gives nil")
check(PlaneSplit.split(box, boxSize, box.Position, Vector3.new(0 / 0, 1, 0), 0.4) == nil, "NaN normal gives nil")
local level = CFrame.new(0, 10, 0)
local mid = PlaneSplit.split(level, Vector3.new(4, 10, 4), Vector3.new(0, 12, 0), Vector3.new(0, 1, 0), 0.4)
check(mid ~= nil and mid.axis == "Y" and near(component(mid.a.size, "Y"), 3, 1e-9), "level cut at y = 12")
check(mid ~= nil and PlaneSplit.upperIndex(mid) == "a" and mid.a.cframe.Position.Y > mid.b.cframe.Position.Y, "upperIndex on a level cut")
check(PlaneSplit.tilt(Vector3.new(0, 1, 0), Vector3.new(0, 1, 0)) == 0, "tilt 0 when axis-aligned")
check(math.abs(PlaneSplit.tilt(Vector3.new(1, 1, 0), Vector3.new(0, 1, 0)) - math.rad(45)) < 1e-6, "tilt 45 degrees on a diagonal")
check(PlaneSplit.slideDirection(Vector3.new(0, 1, 0), Vector3.new(0, 1, 0)).Magnitude == 0, "no slide when axis-aligned")
local slope = PlaneSplit.slideDirection(Vector3.new(1, 1, 0), Vector3.new(0, 1, 0))
check(near(slope.Magnitude, 1, 1e-6) and slope.Y < 0, "slide downhill on a diagonal")
local face, faceSize = PlaneSplit.faceCFrame(assert(mid))
check(face.LookVector:FuzzyEq(Vector3.new(0, 1, 0), 1e-6) and near(face.Position.Y, 12, 1e-9) and faceSize.X * faceSize.Y == 16, "faceCFrame on a level cut")

----------------------------------------------------------------------------------------------------
-- 5. ItemStats (Config, Registry, Powers, Gadgets, PortWildlife, CreatorConfig, CreatorCatalog)

local Config = run("shared/Config")
Shared.Config = Config
Shared.Weapons = { RigBuilder = {} }
Shared.Weapons.Registry = run("shared/Weapons/Registry", { script = { Parent = { Parent = Shared } }, require = req })
Shared.Weapons.Powers = run("shared/Weapons/Powers", {
	script = {
		Parent = {
			Parent = Shared,
			FindFirstChild = function()
				return nil
			end,
		},
	},
	require = req,
})
Shared.Weapons.Gadgets = run("shared/Weapons/Gadgets", { script = { Parent = { Parent = Shared, RigBuilder = {} } }, require = req })
Shared.PortWildlife = run("shared/PortWildlife")
local ItemStats = run("shared/ItemStats", { script = { Parent = Shared }, require = req })

local function line(stats: any, label: string): any
	for _, section in stats.sections do
		for _, l in section.lines do
			if l.label == label then
				return l
			end
		end
	end
	return nil
end
local function barsOk(stats: any, what: string)
	check(type(stats.sections) == "table" and #stats.sections > 0, "sections " .. what)
	for _, section in stats.sections do
		for _, l in section.lines do
			check(type(l.label) == "string" and type(l.value) == "string", "line strings " .. what)
			if l.bar ~= nil then
				check(type(l.bar) == "number" and l.bar >= 0 and l.bar <= 1, "bar in [0, 1] " .. what .. " " .. l.label)
			end
		end
	end
end

local ar = ItemStats.forId("ar47_vandal")
check(ar ~= nil and ar.kind == "Weapon", "ar47_vandal is a weapon")
check(Config.Ammo.MagazineSize == 64 and line(ar, "MAGAZINE").value == tostring(Config.Ammo.MagazineSize), "MAGAZINE uses Config.Ammo.MagazineSize (64)")
check(line(ar, "FIRE RATE").value == "600 RPM", "FIRE RATE 600 RPM")
local ttkShots = ItemStats.ttk(Shared.Weapons.Registry.get("ar47_vandal"), 100)
check(ttkShots == math.ceil(100 / 21) and ttkShots == 5, "TTK shots == ceil(100 / 21) == 5")
for id, def in Shared.Weapons.Registry.all() do
	local st = ItemStats.forId(id)
	check(st ~= nil and (st.kind == "Weapon" or st.kind == "Melee"), "registry stats " .. id)
	check((def.fireMode == "Melee") == (st.kind == "Melee"), "melee kind " .. id)
	barsOk(st, id)
end
for _, id in Shared.Weapons.Gadgets.ids() do
	local st = ItemStats.forId(id)
	check(st ~= nil and st.kind == "Gadget", "gadget stats " .. id)
	barsOk(st, id)
end
local cairn = ItemStats.forId("pet_Cairn")
check(cairn ~= nil and line(cairn, "HEALTH") ~= nil and line(cairn, "HEALTH").value == "135", "pet_Cairn HEALTH 135")
for _, name in Shared.PortWildlife.Names do
	local st = ItemStats.forId("pet_" .. name)
	check(st ~= nil and st.kind == "Companion", "companion stats " .. name)
	barsOk(st, name)
end
for _, entry in CreatorCatalog.Entries do
	local st = ItemStats.forId(entry.id)
	check(st ~= nil and st.kind == "Creator", "creator stats " .. entry.id)
	barsOk(st, entry.id)
end
check(ItemStats.forId("no_such_item") == nil, "unknown id gives nil")
check(ItemStats.forId((nil :: any)) == nil and ItemStats.forId((5 :: any)) == nil, "non-string id gives nil")

----------------------------------------------------------------------------------------------------
-- 6. EyeRestore

local EyeRestore = run("shared/Util/EyeRestore", { script = { Parent = { Parent = Shared } }, require = req })
local Instance, Enum = rb.Instance, rb.Enum
local function lights(root: any): number
	local n = 0
	for _, d in root:GetDescendants() do
		if d:IsA("PointLight") then
			n += 1
		end
	end
	return n
end
local creature = Instance.new("Model")
creature.Name = "Cairn"
local eye = Instance.new("Part")
eye.Name = "EyeL"
eye.Parent = creature
local hull = Instance.new("Part")
hull.Name = "Body"
hull.Material = Enum.Material.SmoothPlastic
hull.Parent = creature
check(EyeRestore.apply(creature) == 1, "EyeRestore.apply returns 1")
check(eye.Material == Enum.Material.Neon, "EyeL is Neon")
check(hull.Material == Enum.Material.SmoothPlastic, "Body untouched")
check(lights(creature) == 1, "exactly one PointLight")
EyeRestore.apply(creature)
check(lights(creature) == 1, "a second apply adds no second light")

----------------------------------------------------------------------------------------------------
-- 7. Syntax: every new and changed creator-mode file

local files: { string } = {
	"src/shared/CreatorConfig.luau",
	"src/shared/CreatorCatalog.luau",
	"src/shared/ItemStats.luau",
	"src/shared/Util/PlaneSplit.luau",
	"src/shared/Util/EyeRestore.luau",
	"src/shared/Net.luau",
	"src/shared/Config.luau",
	"src/shared/PortFauna.luau",
	"src/server/init.server.luau",
	"src/server/Systems/Permissions.luau",
	"src/server/Systems/CreatorSystem.luau",
	"src/server/Systems/RewardSystem.luau",
	"src/server/Systems/StatsSystem.luau",
	"src/server/Systems/ContractSystem.luau",
	"src/server/Systems/AchievementSystem.luau",
	"src/server/Systems/MasterySystem.luau",
	"src/server/Systems/SeasonSystem.luau",
	"src/server/Systems/DevCommands.luau",
	"src/server/Systems/MeleeAbilitySystem.luau",
	"src/server/Systems/CoreSystem.luau",
	"src/server/Systems/StatusSystem.luau",
	"src/server/Systems/WeaponSystem.luau",
	"src/server/Systems/BotSystem.luau",
	"src/server/Systems/MatchSystem.luau",
	"src/server/Systems/LoadoutSystem.luau",
	"src/server/Systems/OwnerPerks.luau",
	"src/server/Systems/ShopSystem.luau",
	"src/server/Systems/BellvineSystem.luau",
	"src/server/Map/RoofGnawerModel.luau",
	"src/client/init.client.luau",
	"src/client/UI/CreatorClient.luau",
	"src/client/UI/CreatorHud.luau",
	"src/client/UI/CreatorShop.luau",
	"src/client/UI/StatsPopup.luau",
	"src/client/UI/ActionPreview.luau",
	"src/client/Screens/CreatorScreen.luau",
	"src/client/Controllers/CreatorController.luau",
	"src/client/Controllers/GogglesController.luau",
	"src/client/Controllers/HandCombatController.luau",
	"src/client/Controllers/CreatorFx.luau",
	"src/client/Controllers/ShopExtras.luau",
	"src/client/Controllers/WeaponController.luau",
	"src/client/Controllers/CameraController.luau",
	"src/client/Controllers/ViewmodelController.luau",
	"src/client/Controllers/LoadoutController.luau",
}
local HANDLERS = { "Gate", "Movement", "Targeting", "Domain", "BuildingCut", "HandCombat", "Equip", "Creatures", "QuickTests" }
for _, name in HANDLERS do
	table.insert(files, "src/server/Creator/" .. name .. ".luau")
end
for _, path in files do
	check(fs.isFile(path), "file exists: " .. path)
	local source = fs.readFile(path)
	local ok, err = pcall(luau.compile, source)
	check(ok, "syntax " .. path .. ": " .. tostring(err))
	check(string.sub(source, 1, 9) == "--!strict", "--!strict first line: " .. path)
end

----------------------------------------------------------------------------------------------------
-- 8. Merge wiring: remotes declared, ORDER entries present and backed by files

local net = fs.readFile("src/shared/Net.luau")
local eventsBlock = string.match(net, "local EVENTS[^\n]*\n(.-)\n}") or ""
for _, name in { "CreatorToggle", "CreatorAction", "CreatorFx" } do
	check(string.find(net, '| "' .. name .. '"', 1, true) ~= nil, "EventName union has " .. name)
	check(string.find(eventsBlock, '"' .. name .. '"', 1, true) ~= nil, "EVENTS list has " .. name)
end
check(string.find(net, '"CreatorAim"', 1, true) == nil, "no CreatorAim remote")
local serverInit = fs.readFile("src/server/init.server.luau")
for _, name in { "Permissions", "CreatorSystem" } do
	check(string.find(serverInit, '"' .. name .. '")', 1, true) ~= nil, "server ORDER has " .. name)
	check(fs.isFile("src/server/Systems/" .. name .. ".luau"), "server system file " .. name)
end
local clientInit = fs.readFile("src/client/init.client.luau")
for _, name in { "CreatorController", "GogglesController", "HandCombatController", "CreatorFx", "ShopExtras" } do
	check(string.find(clientInit, 'table.insert(ORDER, "' .. name .. '")', 1, true) ~= nil, "client ORDER has " .. name)
	check(fs.isFile("src/client/Controllers/" .. name .. ".luau"), "controller file " .. name)
end
-- Creator handlers are loaded by CreatorSystem, never through the server ORDER.
for _, name in HANDLERS do
	check(string.find(serverInit, '"' .. name .. '"', 1, true) == nil, "handler not in server ORDER: " .. name)
end

----------------------------------------------------------------------------------------------------
-- 9. Contract tables (docs/blackline/CREATOR_MODE.md 2.3, 2.4, 6.2) against the code

local contract = string.gsub(fs.readFile("docs/blackline/CREATOR_MODE.md"), "\r", "")
local function section(startHeading: string, endHeading: string): string
	local first = string.find(contract, startHeading, 1, true)
	check(first ~= nil, "contract has " .. startHeading)
	local last = string.find(contract, endHeading, (first :: number) + 1, true)
	check(last ~= nil, "contract has " .. endHeading)
	return string.sub(contract, first :: number, (last :: number) - 1)
end
local function tableRows(text: string, header: string): { { string } }
	local rows: { { string } } = {}
	for row in string.gmatch(text, "\n(|[^\n]*)") do
		local cells: { string } = {}
		for cell in string.gmatch(string.sub(row, 2), "([^|]*)|") do
			table.insert(cells, (string.gsub(cell, "^%s*(.-)%s*$", "%1")))
		end
		if #cells > 0 and cells[1] ~= header and string.sub(cells[1], 1, 3) ~= "---" then
			table.insert(rows, cells)
		end
	end
	return rows
end
local function dashNil(value: string?): string?
	if value == nil or value == "-" or value == "" then
		return nil
	end
	return value
end

local contractToggles = tableRows(section("### 2.3 Toggle ids", "### 2.4 Action ids"), "Toggle")
check(#contractToggles == #toggles, "contract 2.3 lists " .. #toggles .. " toggles (got " .. #contractToggles .. ")")
for i, row in contractToggles do
	check(toggles[i] == row[1], "toggle " .. i .. " matches the contract: " .. row[1])
end
local actionSection = section("### 2.4 Action ids", "### 2.5 Attributes")
local actionTable = string.sub(actionSection, (string.find(actionSection, "| Action |", 1, true) :: number) - 1)
local contractActions = tableRows(actionTable, "Action")
check(#contractActions == #actions, "contract 2.4 lists " .. #actions .. " actions (got " .. #contractActions .. ")")
for i, row in contractActions do
	check(actions[i] == row[1], "action " .. i .. " matches the contract: " .. row[1])
	local requires = dashNil(row[6])
	check(CreatorConfig.ActionRequires[row[1]] == requires, "ActionRequires matches the contract for " .. row[1])
end
local contractCatalog = tableRows(section("### 6.2 CreatorCatalog entries", "## 7. Integrator hunks"), "order")
check(#contractCatalog == #CreatorCatalog.Entries, "contract 6.2 lists every catalog entry")
for _, row in contractCatalog do
	local entry = CreatorCatalog.get(row[2])
	check(entry ~= nil, "catalog has contract entry " .. row[2])
	if entry then
		check(entry.order == tonumber(row[1]), "catalog order " .. row[2])
		check(entry.name == row[3] and entry.category == row[4] and entry.previewKind == row[5], "catalog name / category / previewKind " .. row[2])
		check(entry.toggleId == dashNil(row[6]), "catalog toggleId " .. row[2])
		check(entry.actionId == dashNil(row[7]), "catalog actionId " .. row[2])
		check(entry.hudAbility == dashNil(row[8]), "catalog hudAbility " .. row[2])
	end
end

----------------------------------------------------------------------------------------------------
-- 10. CreatorConfig: every number finite and sane

local configNumbers = 0
local function walkNumbers(node: any, path: string, seen: { [any]: boolean })
	if seen[node] then
		return
	end
	seen[node] = true
	for key, value in node do
		local here = path .. "." .. tostring(key)
		if type(value) == "number" then
			configNumbers += 1
			check(value == value and value > -math.huge and value < math.huge, "finite " .. here)
			check(value >= 0 and value <= 1e6, "in [0, 1e6] " .. here .. " = " .. tostring(value))
		elseif type(value) == "table" then
			walkNumbers(value, here, seen)
		end
	end
end
walkNumbers(CreatorConfig, "CreatorConfig", {})
check(configNumbers > 150, "walked every CreatorConfig number (" .. configNumbers .. ")")
for id, seconds in CreatorConfig.Cooldowns do
	check(actionSet[id], "Cooldowns key is an action: " .. tostring(id))
	check(seconds > 0 and seconds <= 60, "cooldown 0 < s <= 60: " .. tostring(id))
end
check(math.abs(CreatorConfig.Cooldowns.HandShot - 1 / shot.PerSecond) < 1e-9, "HandShot cooldown == 1 / Shot.PerSecond")
check(CreatorConfig.NoCooldownsScale > 0 and CreatorConfig.NoCooldownsScale < 1, "NoCooldownsScale in (0, 1)")
check(CreatorConfig.MinIntervalSeconds > 0 and CreatorConfig.MinIntervalSeconds <= 0.1, "MinIntervalSeconds in (0, 0.1]")
local speed = CreatorConfig.Speed
check(speed.Default >= speed.Min and speed.Default <= speed.Max and speed.Step > 0 and speed.Step < speed.Max - speed.Min, "Speed default / step")
for _, seconds in CreatorConfig.Freeze.Choices do
	check(seconds == math.floor(seconds) and seconds > 0 and seconds <= CreatorConfig.Freeze.MaxSeconds, "freeze choice whole and <= max: " .. seconds)
end
local remote = CreatorConfig.Remote
check(remote.DirectionMinMagnitude > 0 and remote.DirectionMinMagnitude < 1 and remote.DirectionMaxMagnitude > 1, "direction magnitude window brackets 1")
check(remote.MaxIdLength >= 16 and remote.MaxIdLength <= 64, "MaxIdLength 16..64")
for _, id in toggles do
	check(#id <= remote.MaxIdLength, "toggle id fits MaxIdLength: " .. id)
end
for _, id in actions do
	check(#id <= remote.MaxIdLength, "action id fits MaxIdLength: " .. id)
end
check(remote.TogglesPerSecond >= 1 and remote.ActionsPerSecond >= shot.PerSecond, "rate limits allow the hand-shot rate")
local goggles = CreatorConfig.Goggles
check(#goggles.Zooms == #goggles.Sensitivity and goggles.Zooms[goggles.DefaultZoomIndex] ~= nil, "goggle zooms / sensitivity / default index")
for i = 2, #goggles.Zooms do
	check(goggles.Zooms[i] > goggles.Zooms[i - 1] and goggles.Sensitivity[i] < goggles.Sensitivity[i - 1], "zoom ascending, sensitivity descending " .. i)
end
check(goggles.MinFov > 0 and goggles.MinFov < 70, "goggles MinFov")
check(domain.CutsPerCast >= domain.CutsPerPulse and domain.TickSeconds < domain.DurationSeconds and domain.CutEveryTicks >= 1, "domain cut budget / ticks")
local cut = CreatorConfig.Cut
check(cut.MinPieceThickness > 0 and cut.MinPieceThickness < cut.MinPartAxis and cut.MinPartAxis < cut.MaxPartAxis, "cut thickness / axis bounds")
check(cut.MaxDebris >= 1 and cut.MaxDebris <= 200 and cut.MaxSnapshots >= cut.MaxDebris, "cut caps")
check(shot.MaxLivePerPlayer >= 1 and shot.MaxLivePerPlayer <= shot.MaxLiveTotal and shot.MaxLiveTotal <= 128, "hand shot live caps")
local fxCaps = CreatorConfig.Fx
check(fxCaps.MaxActiveEffects >= 1 and fxCaps.MaxParts >= fxCaps.PoolSize and fxCaps.PhoneScale > 0 and fxCaps.PhoneScale <= 1, "fx caps")
check(CreatorConfig.QuickTests.MaxDummies >= 1 and CreatorConfig.QuickTests.MaxDummies <= 16, "dummy cap")
check(CreatorConfig.Creatures.Max == #CreatorConfig.Creatures.Ids, "one creature slot per creature id")
for _, id in CreatorConfig.Creatures.Ids do
	local name = CreatorConfig.Creatures.Names[id]
	check(type(name) == "string" and CreatorConfig.Eyes.Colors[name] ~= nil, "creature name and eye colour: " .. id)
end
check(CreatorConfig.Eyes.Colors.Default ~= nil and #CreatorConfig.Eyes.PartNames >= 1, "eye defaults")
for _, step in CreatorConfig.HandCombat.Combo do
	check(step.seconds > 0 and step.damage > 0 and (step.side == "Left" or step.side == "Right"), "combo step " .. step.kind)
end
for ability, keys in CreatorConfig.Keys do
	check(type(keys) == "table" and #keys >= 1, "keys bound for " .. tostring(ability))
	for _, key in keys do
		check(typeof(key) == "EnumItem", "key is an EnumItem: " .. tostring(ability))
	end
end
-- Touch targets: 44 px minimum everywhere, 56 px for combat buttons.
check(CreatorConfig.Ui.HudButton >= 56 and CreatorConfig.Ui.HudButtonMin >= 44 and CreatorConfig.Ui.HudButtonMin <= CreatorConfig.Ui.HudButton, "HUD button sizes")
check(CreatorConfig.Ui.ConsoleSizeCompact.X <= CreatorConfig.Ui.ConsoleSize.X and CreatorConfig.Ui.ConsoleSizeCompact.Y <= CreatorConfig.Ui.ConsoleSize.Y, "compact console fits inside the full one")

----------------------------------------------------------------------------------------------------
-- 11. CreatorCatalog: never for sale, helpers

local forbiddenKeys = { "price", "cost", "currency", "forSale", "robux", "productId", "gamePassId", "free" }
for _, entry in CreatorCatalog.Entries do
	for _, key in forbiddenKeys do
		check((entry :: any)[key] == nil, "catalog entry has no " .. key .. ": " .. entry.id)
	end
	check(string.sub(entry.id, 1, 8) == "creator_", "catalog id prefix creator_: " .. entry.id)
	check(type(entry.description) == "string" and #entry.description > 10, "catalog description " .. entry.id)
	if entry.actionId then
		check(CreatorCatalog.forAction(entry.actionId) ~= nil, "forAction " .. entry.actionId)
	end
	if entry.toggleId then
		check(CreatorCatalog.toggleName(entry.toggleId) == entry.name, "toggleName " .. entry.toggleId)
	end
	for _, stat in entry.stats do
		check(stat.bar == nil or (type(stat.bar) == "number" and stat.bar >= 0 and stat.bar <= 1), "catalog bar in [0, 1] " .. entry.id)
		local lower = string.lower(stat.value)
		check(string.find(lower, "nan", 1, true) == nil and string.find(lower, "inf", 1, true) == nil, "catalog stat finite " .. entry.id .. " " .. stat.label)
	end
end
for i = 2, #CreatorCatalog.Entries do
	check(CreatorCatalog.Entries[i].order > CreatorCatalog.Entries[i - 1].order, "Entries ordered by order " .. i)
end
check(CreatorCatalog.get("nope") == nil and CreatorCatalog.get((5 :: any)) == nil and CreatorCatalog.forToggle((nil :: any)) == nil, "catalog lookups reject junk")
check(CreatorCatalog.toggleName("Unknown") == "Unknown", "toggleName falls back to the id")
-- The one cooldown rule (server ctx.cooldownReady and client hint share it).
for _, id in actions do
	local base = CreatorConfig.Cooldowns[id]
	local normal = CreatorCatalog.cooldownFor(id, false)
	local fast = CreatorCatalog.cooldownFor(id, true)
	check(near(normal, math.max(base, CreatorConfig.MinIntervalSeconds), 1e-9), "cooldownFor " .. id)
	check(fast <= normal and fast >= CreatorConfig.MinIntervalSeconds, "NoCooldowns never raises / never below the floor " .. id)
end
check(near(CreatorCatalog.cooldownFor("HandShot", true), 1 / shot.PerSecond, 1e-9), "HandShot keeps its rate floor under NoCooldowns")
check(near(CreatorCatalog.effectiveCooldown("Domain:HandShot", 0, true), 1 / shot.PerSecond, 1e-9), "sub-key ending HandShot keeps the floor")
check(CreatorCatalog.effectiveCooldown("X", 0 / 0, false) == CreatorConfig.MinIntervalSeconds, "NaN seconds falls to the floor")
check(CreatorCatalog.effectiveCooldown("X", -5, false) == CreatorConfig.MinIntervalSeconds, "negative seconds falls to the floor")
check(CreatorCatalog.cooldownFor((nil :: any), false) == CreatorConfig.MinIntervalSeconds, "cooldownFor junk id gives the floor")
-- The real shop never lists a creator item.
Shared.Skins = run("shared/Skins")
local hqGame = { ReplicatedStorage = { CrosswireShared = Shared } }
function hqGame:GetService(name: string): any
	return self[name]
end
local Progression = run("shared/Progression", { script = { Parent = Shared }, require = req, game = hqGame })
for _, entry in CreatorCatalog.Entries do
	check(not Progression.isForSale(entry.id) and Progression.shopItem(entry.id) == nil, "not in the shop: " .. entry.id)
end
for _, path in { "src/shared/Progression.luau", "src/shared/Skins.luau", "src/shared/ReviveShop.luau", "src/shared/Season.luau" } do
	check(string.find(fs.readFile(path), "creator_", 1, true) == nil, "no creator_ ids in " .. path)
end

----------------------------------------------------------------------------------------------------
-- 12. ItemStats: every weapon, melee, gadget, companion and creator item in depth

local Registry = Shared.Weapons.Registry
local magazineOverride: number? = Config.Ammo and Config.Ammo.MagazineSize
local function finiteNum(v: any): boolean
	return type(v) == "number" and v == v and v > -math.huge and v < math.huge
end
local function valuesClean(stats: any, what: string)
	for _, sec in stats.sections do
		check(type(sec.title) == "string" and sec.title ~= "", "section title " .. what)
		for _, l in sec.lines do
			local lower = string.lower(l.value)
			check(string.find(lower, "nan", 1, true) == nil, "no nan in " .. what .. " " .. l.label)
			if l.label ~= "RESERVE" then
				check(string.find(lower, "inf", 1, true) == nil, "no inf in " .. what .. " " .. l.label)
			end
			check(l.value ~= "-", "no placeholder value in " .. what .. " " .. l.label)
		end
	end
end
local weaponCount, meleeCount = 0, 0
for id, def in Registry.all() do
	local st = ItemStats.forId(id)
	check(st ~= nil and st.id == id and type(st.name) == "string" and st.name ~= "", "stats id / name " .. id)
	valuesClean(st, id)
	for _, field in { "damage", "moveSpeed" } do
		check(finiteNum(def[field]) and def[field] > 0, "finite positive " .. field .. " " .. id)
	end
	local shots, seconds = ItemStats.ttk(def, CreatorConfig.Stats.TtkHealth)
	check(finiteNum(shots) and shots >= 1 and shots == math.floor(shots), "TTK shots >= 1 " .. id)
	check(finiteNum(seconds) and seconds >= 0, "TTK seconds >= 0 " .. id)
	if def.fireMode == "Melee" then
		meleeCount += 1
		check(st.kind == "Melee", "melee kind " .. id)
		check(type(def.melee) == "table" and finiteNum(def.melee.swingSeconds) and def.melee.swingSeconds > 0, "melee swingSeconds " .. id)
		check(line(st, "SWING SPEED") ~= nil and line(st, "REACH") ~= nil, "melee lines " .. id)
		check(shots == math.ceil(CreatorConfig.Stats.TtkHealth / def.damage), "melee TTK hits " .. id)
		local power = Shared.Weapons.Powers.forWeapon(id)
		local hasPowerSection = false
		for _, sec in st.sections do
			if sec.title == "POWER" then
				hasPowerSection = true
			end
		end
		check(hasPowerSection == (power ~= nil), "melee power section matches Powers.forWeapon " .. id)
	else
		weaponCount += 1
		check(st.kind == "Weapon", "weapon kind " .. id)
		for _, field in { "rpm", "magazine", "reloadSeconds", "range", "falloffStart", "falloffEnd", "falloffMin", "headMultiplier" } do
			check(finiteNum(def[field]) and def[field] >= 0, "finite " .. field .. " " .. id)
		end
		check(def.rpm > 0 and def.magazine > 0, "firearm fires and has a magazine " .. id)
		if magazineOverride ~= nil then
			check(def.magazine == magazineOverride, "magazine equals Config.Ammo.MagazineSize " .. id)
		end
		check(line(st, "MAGAZINE").value == tostring(def.magazine), "MAGAZINE line " .. id)
		check(line(st, "FIRE RATE").value == string.format("%d RPM", math.round(def.rpm)) or def.rpm ~= math.round(def.rpm), "FIRE RATE line " .. id)
		local perShot = def.damage * math.max(def.pellets or 1, 1)
		check(shots == math.ceil(CreatorConfig.Stats.TtkHealth / perShot), "firearm TTK shots " .. id)
		if Registry.unlimitedReserve() then
			check(line(st, "RESERVE").value == "INF", "unlimited reserve shows INF " .. id)
		end
	end
end
check(weaponCount >= 5 and meleeCount >= 2, "registry has firearms (" .. weaponCount .. ") and melee (" .. meleeCount .. ")")
for _, id in Shared.Weapons.Gadgets.ids() do
	local st = ItemStats.forId(id)
	valuesClean(st, id)
	check(line(st, "COOLDOWN") ~= nil, "gadget COOLDOWN line " .. id)
end
check(sameList(Shared.PortWildlife.Names, { "Aerie", "Buoy", "Brineback", "Cairn", "Frostfang", "Anubis" }), "the six companions")
for _, name in Shared.PortWildlife.Names do
	local st = ItemStats.forId("pet_" .. name)
	valuesClean(st, name)
	check(line(st, "HEALTH").value == tostring(Shared.PortWildlife.Health[name]), "companion HEALTH " .. name)
	local abilities = 0
	for _, sec in st.sections do
		if sec.title == "ABILITIES" then
			abilities = #sec.lines
		end
	end
	check(abilities >= 3, "companion abilities " .. name)
	check(ItemStats.forId(string.lower(name)) ~= nil and ItemStats.forId("pet_" .. string.lower(name)) ~= nil, "companion lookups ignore case " .. name)
end
for _, entry in CreatorCatalog.Entries do
	local st = ItemStats.forId(entry.id)
	valuesClean(st, entry.id)
	check(st.name == entry.name, "creator stats name " .. entry.id)
	if entry.actionId then
		check(line(st, "COOLDOWN") ~= nil, "creator COOLDOWN line " .. entry.id)
	end
	if entry.hudAbility then
		check(line(st, "TOUCH") ~= nil, "creator item reachable on touch " .. entry.id)
	end
end
local ar47 = Registry.get("ar47_vandal")
check(ItemStats.ttk(ar47, (nil :: any)) == ItemStats.ttk(ar47, CreatorConfig.Stats.TtkHealth), "ttk with no health uses Stats.TtkHealth")
check(ItemStats.ttk({ damage = 0, rpm = 600 }, 100) == math.huge, "a weapon that does no damage never kills")
check(ItemStats.ttk({ damage = 10, rpm = 0 }, 100) == math.huge, "a weapon that never fires never kills")
local _, longTime = ItemStats.ttk({ damage = 1, rpm = 600, magazine = 10, reloadSeconds = 2 }, 25)
check(near(longTime, 24 * 0.1 + 2 * 2, 1e-9), "ttk adds a reload per extra magazine")
check(ItemStats.forId("") == nil and ItemStats.forId(string.rep("a", 65)) == nil and ItemStats.forId("pet_Nobody") == nil, "junk ids give nil")

----------------------------------------------------------------------------------------------------
-- 13. PlaneSplit: each local axis at several offsets, bounds, rotation, slivers

local MIN_THICK = CreatorConfig.Cut.MinPieceThickness
local AXES = { "X", "Y", "Z" }
local function localUnit(axis: string): any
	return if axis == "X" then Vector3.new(1, 0, 0) elseif axis == "Y" then Vector3.new(0, 1, 0) else Vector3.new(0, 0, 1)
end
local function cornersInside(original: any, originalSize: any, piece: any, what: string)
	local half = piece.size / 2
	for sx = -1, 1, 2 do
		for sy = -1, 1, 2 do
			for sz = -1, 1, 2 do
				local world = piece.cframe:PointToWorldSpace(Vector3.new(half.X * sx, half.Y * sy, half.Z * sz))
				local l = original:PointToObjectSpace(world)
				local tol = 1e-3 + 2e-6 * original.Position.Magnitude
				check(math.abs(l.X) <= originalSize.X / 2 + tol and math.abs(l.Y) <= originalSize.Y / 2 + tol
					and math.abs(l.Z) <= originalSize.Z / 2 + tol, "piece corner inside the original " .. what)
			end
		end
	end
end
local frames = {
	CFrame.new(0, 0, 0),
	CFrame.new(120, 14, -80) * CFrame.fromEulerAnglesXYZ(0, math.rad(37), 0),
	CFrame.new(-60, 3, 250) * CFrame.fromEulerAnglesXYZ(math.rad(25), math.rad(-70), math.rad(15)),
	CFrame.new(5, 40, 5) * CFrame.fromEulerAnglesXYZ(math.rad(90), 0, math.rad(90)),
}
local axisSize = Vector3.new(6, 10, 14)
local fractions = { -0.4, -0.25, 0, 0.1, 0.33, 0.4 }
for fi, cf in frames do
	for _, axis in AXES do
		local full = component(axisSize, axis)
		for _, fraction in fractions do
			for _, flip in { 1, -1 } do
				local offset = fraction * full
				local worldAxis = cf:VectorToWorldSpace(localUnit(axis)) * flip
				local point = cf:PointToWorldSpace(localUnit(axis) * offset)
				local what = string.format("frame %d axis %s offset %.2f flip %d", fi, axis, offset, flip)
				local s = PlaneSplit.split(cf, axisSize, point, worldAxis, MIN_THICK)
				check(s ~= nil, "axis cut splits " .. what)
				if s then
					check(s.axis == axis, "snapped to the cut axis " .. what)
					check(near(s.offset, offset, 1e-5), "offset reported " .. what)
					check(s.worldNormal:FuzzyEq(worldAxis, 1e-5), "worldNormal is the cut normal " .. what)
					check(near(PlaneSplit.volume(s.a.size) + PlaneSplit.volume(s.b.size), PlaneSplit.volume(axisSize), 1e-6), "volume kept " .. what)
					local expectA = if flip > 0 then full / 2 - offset else full / 2 + offset
					check(near(component(s.a.size, axis), expectA, 1e-5), "piece a on the +normal side has the right length " .. what)
					for _, other in AXES do
						if other ~= axis then
							check(component(s.a.size, other) == component(axisSize, other) and component(s.b.size, other) == component(axisSize, other), "other extents unchanged " .. what)
						end
					end
					check(s.a.cframe.Rotation:FuzzyEq(cf.Rotation) and s.b.cframe.Rotation:FuzzyEq(cf.Rotation), "rotation kept " .. what)
					check((s.a.cframe.Position - point):Dot(worldAxis) > 0 and (s.b.cframe.Position - point):Dot(worldAxis) < 0, "pieces either side of the plane " .. what)
					cornersInside(cf, axisSize, s.a, what)
					cornersInside(cf, axisSize, s.b, what)
					local face, faceSize = PlaneSplit.faceCFrame(s)
					check(face.LookVector:FuzzyEq(s.worldNormal, 1e-5), "face looks along the normal " .. what)
					check(math.abs((face.Position - point):Dot(s.worldNormal)) < 1e-3, "face sits on the cut " .. what)
					check(near(faceSize.X * faceSize.Y * full, PlaneSplit.volume(axisSize), 1e-5), "face area is the cross-section " .. what)
					check(PlaneSplit.tilt(worldAxis, s.worldNormal) < 1e-4 and PlaneSplit.slideDirection(worldAxis, s.worldNormal).Magnitude == 0, "axis-aligned cut has no tilt / slide " .. what)
				end
			end
		end
		-- Slivers: a cut that leaves a piece thinner than MinPieceThickness is refused; just inside is kept.
		local half = full / 2
		local worldAxis = cf:VectorToWorldSpace(localUnit(axis))
		for _, edge in { half - MIN_THICK * 0.5, half - MIN_THICK * 0.99, half + 0.01, half + 5 } do
			for _, sign in { 1, -1 } do
				local point = cf:PointToWorldSpace(localUnit(axis) * (edge * sign))
				check(PlaneSplit.split(cf, axisSize, point, worldAxis, MIN_THICK) == nil, string.format("sliver / miss refused frame %d axis %s at %.3f", fi, axis, edge * sign))
			end
		end
		local keep = cf:PointToWorldSpace(localUnit(axis) * (half - MIN_THICK * 1.05))
		local kept = PlaneSplit.split(cf, axisSize, keep, worldAxis, MIN_THICK)
		check(kept ~= nil, "a cut just thicker than the minimum is kept " .. axis)
		if kept then
			check(math.min(component(kept.a.size, axis), component(kept.b.size, axis)) >= MIN_THICK, "thinnest piece >= MinPieceThickness " .. axis)
		end
	end
end
-- Tilted planes snap to the closest axis; pieces still stay inside the original.
for fi, cf in frames do
	for _, tiltDeg in { 10, 30, 44 } do
		local n = cf:VectorToWorldSpace(Vector3.new(math.sin(math.rad(tiltDeg)), math.cos(math.rad(tiltDeg)), 0))
		local s = PlaneSplit.split(cf, axisSize, cf.Position, n, MIN_THICK)
		local what = string.format("frame %d tilt %d", fi, tiltDeg)
		check(s ~= nil and s.axis == "Y", "tilted cut snaps to Y " .. what)
		if s then
			cornersInside(cf, axisSize, s.a, what)
			cornersInside(cf, axisSize, s.b, what)
			check(math.abs(PlaneSplit.tilt(n, s.worldNormal) - math.rad(tiltDeg)) < 1e-4, "tilt reported " .. what)
		end
	end
end
-- Degenerate inputs.
check(PlaneSplit.split(CFrame.new(), Vector3.new(0.5, 4, 4), Vector3.new(), Vector3.new(1, 0, 0), MIN_THICK) == nil, "a box thinner than two minimum pieces is never split")
check(PlaneSplit.split(CFrame.new(), Vector3.new(4, 4, 4), Vector3.new(), Vector3.new(1, 0, 0), 5) == nil, "minThickness above half the box refuses")
check(PlaneSplit.split(CFrame.new(), Vector3.new(4, 4, 4), Vector3.new(), Vector3.new(1, 0, 0), 0 / 0) ~= nil, "NaN minThickness counts as 0")
check(PlaneSplit.split(CFrame.new(), Vector3.new(math.huge, 4, 4), Vector3.new(), Vector3.new(1, 0, 0), MIN_THICK) == nil, "infinite size refuses")
check(PlaneSplit.split(CFrame.new(), Vector3.new(4, 4, 4), Vector3.new(math.huge, 0, 0), Vector3.new(1, 0, 0), MIN_THICK) == nil, "infinite plane point refuses")
check(PlaneSplit.split(CFrame.new(), Vector3.new(4, 4, 4), Vector3.new(), Vector3.new(1e-12, 0, 0), MIN_THICK) == nil, "tiny normal refuses")
local snapAxis, snapLocal = PlaneSplit.snapAxis(CFrame.new(), Vector3.new(0, 0, -3))
check(snapAxis == "Z" and snapLocal == Vector3.new(0, 0, -1), "snapAxis keeps the normal's sign")

----------------------------------------------------------------------------------------------------
-- 14. Gate: Studio / Private versus Public policy, reset, junk

local function freshGate(): any
	return luau.load(gateSource, { debugName = "Gate", environment = {}, injectGlobals = true })()
end
-- Studio / Private: the creator's first use during a running match makes the whole match a test.
for _, kind in { "Studio", "Private" } do
	local g = freshGate()
	g.setSessionKind(kind)
	check(g.sessionKind() == kind, "session kind " .. kind)
	local creator, other = { UserId = 1 }, { UserId = 2 }
	g.markCreator(creator, false) -- CreatorSystem.noteUse, non-public branch
	g.setMatchTest(true)
	check(g.rewardsBlocked(creator) and g.rewardsBlocked(other), kind .. ": the test match blocks everyone")
	check(g.isCreatorKill(creator) and not g.isCreatorKill(other), kind .. ": only the creator's kills are creator kills")
	check(not g.userBlocked(1), kind .. ": nobody is blocked for the session")
	g.resetMatch() -- MatchSystem next match
	check(not g.rewardsBlocked(creator) and not g.rewardsBlocked(other) and not g.isCreatorKill(creator), kind .. ": next match pays again")
	check(g.snapshot().creators == 0 and g.snapshot().blocked == 0 and not g.snapshot().matchTest, kind .. ": snapshot after reset")
end
-- Public: only the creator loses rewards, for the whole session; their kills never count.
do
	local g = freshGate()
	g.setSessionKind("Public")
	local creator, other = { UserId = 7 }, { UserId = 8 }
	g.blockUser(creator.UserId)
	g.markCreator(creator, true)
	check(g.rewardsBlocked(creator) and not g.rewardsBlocked(other) and not g.matchIsTest(), "Public: only the creator is blocked")
	for _ = 1, 3 do
		g.resetMatch()
	end
	check(g.rewardsBlocked(creator) and g.isCreatorKill(creator), "Public: block and kill mark survive many matches")
	check(not g.rewardsBlocked(other) and not g.isCreatorKill(other), "Public: other players unaffected")
	local snap = g.snapshot()
	check(snap.blocked == 1 and snap.creators == 1 and not snap.matchTest, "Public: snapshot")
	-- Rejoin: state is keyed by UserId, so a new Player object with the same UserId stays blocked.
	check(g.rewardsBlocked({ UserId = 7 }) and g.isCreatorKill({ UserId = 7 }), "Public: rejoin keeps the block")
end
do
	local g = freshGate()
	g.setSessionKind(("Weird" :: any))
	check(g.sessionKind() == "Public", "unknown session kind is ignored")
	g.blockUser(0 / 0)
	g.blockUser(math.huge)
	g.blockUser(("5" :: any))
	check(g.snapshot().blocked == 0, "junk user ids never block")
	check(not g.userBlocked(0 / 0) and not g.userBlocked((nil :: any)), "userBlocked rejects junk")
	g.markCreator(({ UserId = 0 / 0 } :: any), true)
	g.markCreator((nil :: any), true)
	g.markCreator(({} :: any), true)
	check(g.snapshot().creators == 0, "junk players are never marked")
	check(not g.rewardsBlocked((nil :: any)) and not g.rewardsBlocked(({} :: any)), "junk players are not blocked outside a test")
	g.setMatchTest(("yes" :: any))
	check(not g.matchIsTest(), "setMatchTest needs a real true")
	g.setMatchTest(true)
	check(g.rewardsBlocked((nil :: any)), "a test match blocks even an unknown player")
	local spawned = Instance.new("Model")
	spawned:SetAttribute("CreatorSpawned", true)
	local betrayed = Instance.new("Model")
	betrayed:SetAttribute("Betrayed", true)
	local plainPart = Instance.new("Part")
	plainPart:SetAttribute("CreatorSpawned", true)
	check(g.isCreatorKill(spawned) and not g.isCreatorKill(betrayed), "real CreatorSpawned Models are creator kills, Betrayed ones are not")
	betrayed:SetAttribute("CrosswireTeam", "Amber")
	check(g.isBetrayedTeamKill(betrayed, "Amber") and not g.isBetrayedTeamKill(betrayed, "Teal"), "real Betrayed Model: only its own team")
	check(not g.isCreatorKill(plainPart) and not g.isCreatorKill(Instance.new("Model")), "a Part or a plain Model is not")
	local falsy = Instance.new("Model")
	falsy:SetAttribute("CreatorSpawned", false)
	check(not g.isCreatorKill(falsy), "CreatorSpawned=false is not a creator kill")
	check(not g.isCreatorKill({ GetAttribute = "not a function" }), "GetAttribute that is not a function never counts")
end

----------------------------------------------------------------------------------------------------
-- 15. EyeRestore name matching, colours, light

do
	local Color3 = rb.Color3
	local eyes = CreatorConfig.Eyes
	local function build(name: string, partNames: { string }, className: string?): (any, { [string]: any })
		local m = Instance.new("Model")
		m.Name = name
		local parts = {}
		for _, partName in partNames do
			local p = Instance.new(className or "Part")
			p.Name = partName
			p.Material = Enum.Material.SmoothPlastic
			p.Parent = m
			parts[partName] = p
		end
		return m, parts
	end
	local names = table.clone(eyes.PartNames)
	for _, decoy in { "Eyebrow", "eye", "EYE", "EyeLid", "LensCap", "Body", "Head", "GlowRing" } do
		table.insert(names, decoy)
	end
	local m, parts = build("Aerie", names)
	check(EyeRestore.apply(m) == #eyes.PartNames, "apply restores exactly the configured part names")
	for _, partName in eyes.PartNames do
		check(parts[partName].Material == Enum.Material.Neon and parts[partName].Color == eyes.Colors.Aerie, "restored + tinted " .. partName)
	end
	for _, decoy in { "Eyebrow", "eye", "EYE", "EyeLid", "LensCap", "Body", "Head", "GlowRing" } do
		check(parts[decoy].Material == Enum.Material.SmoothPlastic, "name match is exact, untouched: " .. decoy)
	end
	check(lights(m) == 1, "one light for many eyes")
	local light = m:FindFirstChildWhichIsA("PointLight", true)
	check(light ~= nil and light.Name == eyes.LightName and light.Range == eyes.LightRange and not light.Shadows, "light name / range / no shadows")
	check(EyeRestore.LightName == eyes.LightName, "EyeRestore.LightName")
	-- Explicit colour wins and re-tints the existing light.
	local violet = Color3.fromRGB(10, 20, 30)
	EyeRestore.apply(m, violet)
	check(parts.Eye.Color == violet and light.Color == violet and lights(m) == 1, "explicit colour re-tints eyes and light")
	-- creatureId lookup: exact, capitalised, default.
	local m2, p2 = build("Showcase", { "EyeR" })
	EyeRestore.apply(m2, nil, "cairn")
	check(p2.EyeR.Color == eyes.Colors.Cairn, "creatureId is capitalised")
	local m3, p3 = build("Unknown", { "Lens" })
	EyeRestore.apply(m3)
	check(p3.Lens.Color == eyes.Colors.Default, "unknown creature uses the default colour")
	-- Nested eyes and MeshParts count; non-BaseParts named Eye do not.
	local m4 = Instance.new("Model")
	m4.Name = "Buoy"
	local folder = Instance.new("Folder")
	folder.Name = "Eye"
	folder.Parent = m4
	local nested = Instance.new("MeshPart")
	nested.Name = "Scanner"
	nested.Parent = folder
	local attachment = Instance.new("Attachment")
	attachment.Name = "Glow"
	attachment.Parent = nested
	check(EyeRestore.apply(m4) == 1 and nested.Material == Enum.Material.Neon and nested.Color == eyes.Colors.Buoy, "nested MeshPart restored, Folder / Attachment ignored")
	local bare = build("Cairn", { "Body" })
	check(EyeRestore.apply(bare) == 0 and lights(bare) == 0, "no eyes: nothing restored, no light")
	check(EyeRestore.apply((nil :: any)) == 0 and EyeRestore.apply(({} :: any)) == 0, "non-Instance gives 0")
end

----------------------------------------------------------------------------------------------------
-- 16. Permissions policy with stub game / RunService / Players

do
	type FakePlayer = { [string]: any }
	local function loadPermissions(opts: { studio: boolean, creatorType: string, creatorId: number, privateId: string?, ranks: { [number]: any }? }): (any, any, { string })
		local warnings: { string } = {}
		local added: { (any) -> () } = {}
		local removing: { (any) -> () } = {}
		local list: { FakePlayer } = {}
		local Players = {
			PlayerAdded = { Connect = function(_self: any, fn: (any) -> ()) table.insert(added, fn) end },
			PlayerRemoving = { Connect = function(_self: any, fn: (any) -> ()) table.insert(removing, fn) end },
			GetPlayers = function(_self: any): { FakePlayer }
				return list
			end,
		}
		local RunService = {
			IsStudio = function(_self: any): boolean
				return opts.studio
			end,
		}
		local signal = { fired = {} :: { any } }
		function signal.new(): any
			return {
				Fire = function(_self: any, ...: any)
					table.insert(signal.fired, { ... })
				end,
			}
		end
		local SharedStub = { CreatorConfig = CreatorConfig, Util = { Signal = signal } }
		local fakeGame = {
			CreatorType = opts.creatorType,
			CreatorId = opts.creatorId,
			PrivateServerId = opts.privateId or "",
		}
		function fakeGame:GetService(name: string): any
			if name == "Players" then
				return Players
			elseif name == "RunService" then
				return RunService
			elseif name == "ReplicatedStorage" then
				return { CrosswireShared = SharedStub }
			end
			error("unexpected service " .. name)
		end
		local env = {
			game = fakeGame,
			require = req,
			Enum = { CreatorType = { User = "User", Group = "Group" } },
			typeof = function(v: any): string
				if type(v) == "table" and rawget(v, "__fakeInstance") then
					return "Instance"
				end
				return typeof(v)
			end,
			task = {
				spawn = function(fn: any, ...: any)
					fn(...)
				end,
				wait = function() end,
			},
			warn = function(...: any)
				table.insert(warnings, table.concat({ ... }, " "))
			end,
		}
		local P = luau.load(fs.readFile("src/server/Systems/Permissions.luau"), { debugName = "Permissions", environment = env, injectGlobals = true })()
		P.init()
		local api = {
			join = function(userId: number): FakePlayer
				local player: FakePlayer = {
					__fakeInstance = true,
					UserId = userId,
					Name = "P" .. userId,
					Parent = Players,
				}
				player.IsA = function(_self: any, className: string): boolean
					return className == "Player"
				end
				player.GetRankInGroup = function(_self: any, groupId: number): number
					check(groupId == opts.creatorId, "rank asked for the owning group")
					local rank = (opts.ranks or {})[userId]
					if rank == "error" then
						error("HTTP 500")
					end
					return rank or 0
				end
				table.insert(list, player)
				for _, fn in added do
					fn(player)
				end
				return player
			end,
			leave = function(player: FakePlayer)
				player.Parent = nil
				for _, fn in removing do
					fn(player)
				end
			end,
			fired = signal.fired,
		}
		return P, api, warnings
	end

	-- Studio: every test player, including negative local ids.
	local P, api = loadPermissions({ studio = true, creatorType = "User", creatorId = 99 })
	check(P.sessionKind() == "Studio", "Studio session kind")
	local studioPlayer = api.join(-1)
	check(P.isAuthorized(studioPlayer) and P.whenResolved(studioPlayer), "Studio authorizes local test players")
	check(#api.fired == 1 and api.fired[1][1] == studioPlayer and api.fired[1][2] == true, "Resolved fires once with true")

	-- User-owned place: only the owner.
	P, api = loadPermissions({ studio = false, creatorType = "User", creatorId = 99 })
	check(P.sessionKind() == "Public", "live server without PrivateServerId is Public")
	local owner, stranger = api.join(99), api.join(100)
	check(P.isAuthorized(owner) and not P.isAuthorized(stranger), "user place: owner yes, stranger no")
	check(P.whenResolved(stranger) == false, "whenResolved returns the cached false")
	api.leave(owner)
	check(not P.isAuthorized(owner), "leaving clears the cache")
	check(not P.isAuthorized((nil :: any)) and not P.isAuthorized(("99" :: any)) and not P.isAuthorized(({ UserId = 99 } :: any)), "non-Player values are never authorized")
	check(P.whenResolved(({ UserId = 99 } :: any)) == false, "whenResolved rejects a plain table")

	-- A user place with CreatorId 0 (unowned / local file) authorizes nobody.
	P, api = loadPermissions({ studio = false, creatorType = "User", creatorId = 0 })
	check(not P.isAuthorized(api.join(0)), "CreatorId 0 authorizes nobody")

	-- Private server session kind.
	P, api = loadPermissions({ studio = false, creatorType = "User", creatorId = 99, privateId = "abc-123" })
	check(P.sessionKind() == "Private", "PrivateServerId gives Private")

	-- Group place: rank >= GroupRankMin; a failing lookup is not authorized and is logged once.
	local warnings
	P, api, warnings = loadPermissions({ studio = false, creatorType = "Group", creatorId = 555,
		ranks = { [1] = 255, [2] = CreatorConfig.GroupRankMin, [3] = CreatorConfig.GroupRankMin - 1, [4] = "error" } })
	local r255, rMin, rBelow, rError = api.join(1), api.join(2), api.join(3), api.join(4)
	check(P.isAuthorized(r255) and P.isAuthorized(rMin), "group rank >= GroupRankMin is authorized")
	check(not P.isAuthorized(rBelow), "group rank below GroupRankMin is not")
	check(not P.isAuthorized(rError) and #warnings == 1, "a failed rank lookup is denied and logged once")
	api.leave(rError)
	local rError2 = api.join(4)
	check(not P.isAuthorized(rError2) and #warnings == 1, "a repeat failure for the same user is not logged again")
	check(#api.fired == 5, "Resolved fired once per resolved join")

	-- A player who leaves while their lookup runs is never cached or announced.
	P, api = loadPermissions({ studio = false, creatorType = "User", creatorId = 99 })
	local ghost: FakePlayer = { __fakeInstance = true, UserId = 99, Name = "Ghost", Parent = nil }
	ghost.IsA = function(_self: any, className: string): boolean
		return className == "Player"
	end
	P.start() -- GetPlayers is empty: nothing to do
	check(not P.isAuthorized(ghost) and #api.fired == 0, "a player outside Players is never resolved")

	-- No allowlist leaks: the allowlist stays server-side and empty by default.
	local permSource = fs.readFile("src/server/Systems/Permissions.luau")
	check(string.find(permSource, "local ALLOWLIST: { number } = {}", 1, true) ~= nil, "server ALLOWLIST present and empty by default")
end

----------------------------------------------------------------------------------------------------
-- 17. CreatorSystem argument validators (checkArg / checkArgs / SCHEMA lifted from the real source)

do
	local source = string.gsub(fs.readFile("src/server/Systems/CreatorSystem.luau"), "\r", "")
	local function slice(fromText: string, toText: string): string
		local first = string.find(source, fromText, 1, true)
		check(first ~= nil, "CreatorSystem has " .. fromText)
		local last = string.find(source, toText, (first :: number) + 1, true)
		check(last ~= nil, "CreatorSystem has " .. toText)
		return string.sub(source, first :: number, (last :: number) - 1)
	end
	local chunk = table.concat({
		"local Validate, REMOTE, workspace = ...",
		slice("type ArgKind", "local TOGGLE_SET"),
		slice("local function checkArg(", "local function onActionRemote"),
		"return { SCHEMA = SCHEMA, SCHEMA_SOURCE = SCHEMA_SOURCE, checkArg = checkArg, checkArgs = checkArgs }",
	}, "\n")
	local Validate = run("shared/Util/Validate")
	local fakeWorkspace = Instance.new("Folder")
	local V = luau.load(chunk, { debugName = "CreatorSystemValidators", environment = table.clone(rb), injectGlobals = true })(Validate, CreatorConfig.Remote, fakeWorkspace)
	-- Schema covers exactly the action ids and matches the contract table.
	for _, id in actions do
		check(V.SCHEMA[id] ~= nil, "SCHEMA has " .. id)
	end
	for id in V.SCHEMA do
		check(actionSet[id], "SCHEMA key is an action " .. tostring(id))
	end
	for _, row in contractActions do
		local expected: { string } = {}
		for i = 2, 4 do
			local cell = row[i]
			if cell ~= "-" then
				local kind = string.match(cell, "^(%a+)") :: string
				table.insert(expected, kind .. (if string.find(cell, "?", 1, true) then "?" else ""))
			end
		end
		check(sameList(V.SCHEMA_SOURCE[row[1]], expected), "SCHEMA matches contract 2.4 for " .. row[1])
	end
	local inWorld = Instance.new("Model")
	inWorld.Parent = fakeWorkspace
	local orphan = Instance.new("Model")
	local partInWorld = Instance.new("Part")
	partInWorld.Parent = fakeWorkspace
	local nan = 0 / 0
	local cases: { { any } } = {
		{ "model", inWorld, true },
		{ "model", orphan, false },
		{ "model", partInWorld, false },
		{ "model", "Model", false },
		{ "vec", Vector3.new(1, 2, 3), true },
		{ "vec", Vector3.new(nan, 0, 0), false },
		{ "vec", Vector3.new(1e7, 0, 0), false },
		{ "vec", { X = 1, Y = 2, Z = 3 }, false },
		{ "dir", Vector3.new(0, 0, -1), true },
		{ "dir", Vector3.new(0, 0, -0.49), false },
		{ "dir", Vector3.new(0, 0, -1.6), false },
		{ "dir", Vector3.new(0, 0, 0), false },
		{ "num", 2.5, true },
		{ "num", nan, false },
		{ "num", math.huge, false },
		{ "num", "2", false },
		{ "int", 12, true },
		{ "int", 12.5, false },
		{ "int", -math.huge, false },
		{ "str", "Primary", true },
		{ "str", "", false },
		{ "str", string.rep("x", CreatorConfig.Remote.MaxIdLength + 1), false },
		{ "str", 5, false },
	}
	for _, case in cases do
		local ok = V.checkArg(case[1], case[2])
		check(ok == case[3], string.format("checkArg %s %s -> %s", case[1], tostring(case[2]), tostring(case[3])))
	end
	local _, unit = V.checkArg("dir", Vector3.new(0, 1.2, 0))
	check(near(unit.Magnitude, 1, 1e-6), "dir is unitized")
	check(V.checkArgs("Restore", nil, nil, nil) and not V.checkArgs("Restore", 1, nil, nil), "extra arguments are dropped")
	check(V.checkArgs("Freeze", inWorld, nil, nil) and V.checkArgs("Freeze", inWorld, 12, nil), "Freeze optional seconds")
	check(not V.checkArgs("Freeze", inWorld, 12.5, nil) and not V.checkArgs("Freeze", nil, 12, nil), "Freeze needs a model and a whole number")
	check(not V.checkArgs("Freeze", inWorld, 12, "x"), "Freeze third argument must be nil")
	local okSlash, origin, dir = V.checkArgs("Slash", Vector3.new(1, 2, 3), Vector3.new(0, 0, 1.4), nil)
	check(okSlash and origin == Vector3.new(1, 2, 3) and near(dir.Magnitude, 1, 1e-6), "Slash cleaned values")
	check(not V.checkArgs("Slash", Vector3.new(1, 2, 3), nil, nil), "Slash needs a direction")
	check(not V.checkArgs("NotAnAction", nil, nil, nil), "unknown action rejected")
	check(V.checkArgs("SetSpeed", 3.3, nil, nil) and not V.checkArgs("SetSpeed", nan, nil, nil), "SetSpeed num")
	check(V.checkArgs("EquipNow", "Primary", "ar47_vandal", nil) and not V.checkArgs("EquipNow", "Primary", nil, nil), "EquipNow two strings")
end

print(string.format("creator-smoke: %d checks passed", checks))
