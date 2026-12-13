local sandbox = Instance.new("WorldModel")
sandbox.Name = "BreakwaterCheck"
local function test()
	local workspace = sandbox
	-- MODULES
	local State = {
		get = function()
			return "Active"
		end,
	}
	local Arena = {
		active = function()
			return { id = "Breakwater" }
		end,
	}
	local hits = {}
	local Damage = {
		damage = function(player, target, n, skill)
			hits[skill] = n
			return true
		end,
	}
	local user = Instance.new("Folder")
	user.Parent = workspace
	local actor = {
		UserId = 314,
		GetAttribute = function(_, k)
			return user:GetAttribute(k)
		end,
		SetAttribute = function(_, k, v)
			user:SetAttribute(k, v)
		end,
		FindFirstChildOfClass = function()
			return nil
		end,
	}
	local Players = {
		GetPlayers = function()
			return { actor }
		end,
	}
	actor.Parent = Players
	actor:SetAttribute("FlowState", "InMatch")
	local profile = { petXP = {} }
	local Data = {
		update = function(p, cb)
			cb(profile)
			for id, x in profile.petXP do
				p:SetAttribute("PetXP_" .. id, x)
			end
			return true
		end,
	}
	local Team = {
		teamOf = function(p)
			return if p == actor then "Teal" else "Amber"
		end,
	}
	local Map = { bots = Instance.new("Folder") }
	Map.bots.Parent = workspace
	local function dummy(pos)
		local m = Instance.new("Model")
		local b = Instance.new("Part")
		b.Name = "HumanoidRootPart"
		b.Position = pos
		b.Parent = m
		Instance.new("Humanoid", m)
		m.Parent = workspace
		return m
	end
	actor.Character = dummy(cfg.Perch)
	local hooks = {}
	-- SERVER

	update()
	assert(pets.Aerie and pets.Cairn and pets.Brineback and pets.Buoy)
	hooks.Aerie(actor, true)
	assert(ride and ride.Anchored, "ride not bound")
	update()
	assert(ride, "ride unexpectedly released")
	began = os.clock() - 28
	update()
	assert(not ride and not actor.Character.HumanoidRootPart.Anchored, "rider stuck")
	local function tame(id)
		actor.Character.HumanoidRootPart.Position = pets[id].PrimaryPart.Position
		hooks[id](actor, false)
		assert(owners[id] == actor, id .. " bond failed")
	end
	tame("Buoy")
	update()
	climbStart.time -= 5
	update()
	assert(rope and rope.Parent == workspace, "ladder missing")
	climbStart.time -= 20
	update()
	assert(not rope and not owners.Buoy, "ladder cleanup")
	tame("Cairn")
	for i = 1, 9 do
		tally(actor, "Cairn", pets.Cairn, 10)
	end
	assert(level(actor, "Cairn") == 3, "XP")
	local bot = dummy(pets.Cairn.PrimaryPart.Position + Vector3.new(2, 0, 0))
	bot:SetAttribute("CrosswireBot", true)
	bot:SetAttribute("CrosswireTeam", "Amber")
	bot.Parent = Map.bots
	charge(actor, pets.Cairn.PrimaryPart.CFrame, 42, 0.1)
	assert(hits.VioletGaze and hits.Cairn, "wolf abilities")
	manual = true
	hits.VioletGaze = nil
	gaze(actor, pets.Cairn.PrimaryPart.CFrame, 56)
	assert(not hits.VioletGaze)
	command = true
	gaze(actor, pets.Cairn.PrimaryPart.CFrame, 57)
	assert(hits.VioletGaze and not command)
	assert(not hitPet(pets.Cairn.PrimaryPart, 200, actor))
	local other = {
		UserId = 315,
		Parent = Players,
		Character = dummy(cfg.Perch),
		GetAttribute = function()
			return "InMatch"
		end,
	}
	assert(hitPet(pets.Cairn.PrimaryPart, 200, other))
	assert(not owners.Cairn and record(314, "Cairn").lives == 2)
	for i = 1, 2 do
		pets.Cairn.Parent = workspace
		record(314, "Cairn").ready = 0
		update()
		tame("Cairn")
		assert(hitPet(pets.Cairn.PrimaryPart, 200, other))
	end
	pets.Cairn.Parent = workspace
	record(314, "Cairn").ready = 0
	update()
	actor.Character.HumanoidRootPart.Position = pets.Cairn.PrimaryPart.Position
	hooks.Cairn(actor, false)
	assert(not owners.Cairn and record(314, "Cairn").lives == 0, "fourth life")
	tame("Brineback")
	local here = pets.Brineback.PrimaryPart.CFrame
	bot.HumanoidRootPart.Position = here.Position + here.LookVector * 2
	stomp(actor, here, 50)
	assert(hits.CrystalStomp, "stomp")
	hitPet(pets.Brineback.PrimaryPart, 200, other)
	assert(hits.LastVenom, "venom")
	clear()
	assert(not next(ledgers) and not next(pets))
	return {
		success = true,
		manual = true,
		fourthLifeBlocked = true,
		skills = hits,
		xp = profile.petXP.Cairn,
		ladder = "deployed + removed",
		flight = "landed",
	}
end
local ok, result = pcall(test)
sandbox:Destroy()
if not ok then
	return tostring(result)
end
return result
