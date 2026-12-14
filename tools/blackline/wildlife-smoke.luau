local fs, luau, rb = require("@lune/fs"), require("@lune/luau"), require("@lune/roblox")
local function load(name)
	local e = table.clone(rb)
	e.require = function(m)
		return m
	end
	e.script = { Parent = { PortWildlife = _G.port } }
	return luau.load(fs.readFile("src/shared/" .. name .. ".luau"), { environment = e, injectGlobals = true })()
end
_G.port = load("PortWildlife")
local motion = load("PortMotion")
local models = load("PortFauna")
for _, id in { "Buoy", "Aerie", "Brineback", "Cairn" } do
	local m = models.create(id, nil)
	assert(m.PrimaryPart)
	local hi, lo = -100, 100
	for i = 0, 540 do
		local cf = motion.sample(id, i / 20)
		hi = math.max(hi, cf.Y)
		lo = math.min(lo, cf.Y)
		assert(cf.X == cf.X)
	end
	print(id, #m:GetChildren(), lo, hi)
end
for _, path in fs.readDir("src/server/Systems") do
	if path == "PortWildlifeSystem.luau" then
		print(#luau.compile(fs.readFile("src/server/Systems/" .. path)))
	end
end
local pos = rb.Vector3.new(0, 1.75, 30)
local start, ready = motion.climb(pos, 0)
assert(not ready and start.Position == pos)
local top, done = motion.climb(pos, _G.port.ClimbTime)
assert(done and top.Y >= _G.port.RopeTop.Y)
local _, _, landed = motion.sample("Aerie", 27)
assert(landed)
local source = fs.readFile("src/server/Systems/PortWildlifeSystem.luau")
local header = assert(source:match("local caught:.-local began%s*=%s*0"))
local ability = assert(source:match("local function eagle.-\nend\nlocal function buoy")):gsub("local function buoy", "")
local body = { Position = rb.Vector3.new(0, 3, 0), Parent = true, Anchored = false, CFrame = rb.CFrame.new(0, 3, 0) }
local model = {
	FindFirstChildOfClass = function()
		return nil
	end,
}
local hits = 0
local e = table.clone(rb)
e.cfg = _G.port
e.balances = {}
e.Damage = {
	damage = function(_, m, amount)
		assert(m == model and amount == 36)
		hits += 1
	end,
}
e.workspace = {
	Raycast = function()
		return nil
	end,
}
e.mark = function() end
e.nearby = function(_, _, _, visit)
	visit(model, body)
end
e.enemy=function() return true end
e.RaycastParams={new=function() return {} end}
e.pets={Aerie={SetAttribute=function() end}}
e.pilot=_G.port.Pilot
local function make()
	return luau.load(header .. "\n" .. ability .. [[
	return eagle,drop,function(m,b) dive={body=b,model=m,untilTime=os.clock()+2} end
	]], { environment = e, injectGlobals = true })()
end
local eagle, drop, command=make()
local cf=rb.CFrame.new()
local player={GetAttribute=function() return 0 end}
eagle(player,cf,0,.05)
assert(not body.Anchored and hits==0,"idle eagle attacked")
command(model,body)
eagle(player,cf,0,.05)
assert(body.Anchored)
eagle(player,cf,.55,.05)
assert(body.CFrame.Y>11)
eagle(player,cf,1.2,.05)
assert(not body.Anchored and body.CFrame.Y==3 and hits==1)
eagle(player,cf,2,.05)
assert(hits==1)
local test,cleanup,request=make()
request(model,body)
test(player,cf,0,.05)
cleanup()
assert(not body.Anchored and hits==1)
print("Manual dive, no passive attack, lift, single slam and cancellation passed")

local cfg = _G.port
local state =
	luau.load(header .. "\nreturn record,lose,level,scale,tally,ledgers", { environment = e, injectGlobals = true })
local track, lose, level, scale, tally, ledgers = state()
local a = track(10, "Cairn")
assert(not lose(a, 0, 0) and not lose(a, 0 / 0, 0) and not lose(a, math.huge, 0))
for death = 1, 3 do
	local now = death * 10
	assert(lose(a, a.hp, now))
	assert(a.lives == 3 - death and not lose(a, 50, now + 1))
	if death < 3 then
		a.hp = cfg.Health.Cairn
	end
end
assert(not lose(a, 1, 100) and track(10, "Cairn").lives == 0)
assert(track(10, "Buoy").lives == 3 and track(11, "Cairn").lives == 3)
table.clear(ledgers)
assert(track(10, "Cairn").lives == 3)
local clean = cfg.cleanXP({ Aerie = 1000, Buoy = 30.9, Cairn = -1, Brineback = 0 / 0, Bogus = 20 })
assert(clean.Aerie == 90 and clean.Buoy == 30 and clean.Cairn == 0 and not clean.Brineback and not clean.Bogus)
assert(not next(cfg.cleanXP(nil)))
assert(cfg.level(29) == 1 and cfg.level(30) == 2 and cfg.level(89) == 2 and cfg.level(90) == 3)
print("Three lives, cooldown, isolation, XP migration and progression passed")
