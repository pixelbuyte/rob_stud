--!strict
local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local Players = game:GetService("Players")
local State = require(Shared.State)
local Team = require(Shared.Util.TeamUtil)
local Map = require(script.Parent.MapSystem)
local Arena = require(script.Parent.ArenaSystem)
local Damage = require(script.Parent.WeaponSystem)
local Data = require(script.Parent.DataService)
local cfg = require(Shared.PortWildlife)
local Models = require(Shared.PortFauna)
local Motion = require(Shared.PortMotion)
local System = {}
local pets: { [string]: Model } = {}
local owners: { [string]: Player } = {}
local ride: BasePart? = nil
local caught: { body: BasePart, model: Model, origin: CFrame, time: number }? = nil
local used = false
local poisonAt = 0
local dive: {model: Model, body: BasePart, untilTime: number}? = nil
local lastAttack = -math.huge
local climbStart: { time: number, pos: Vector3 }? = nil
local rope: TrussPart? = nil
type Record = { hp: number, lives: number, ready: number, seconds: number }
local ledgers: { [number]: { [string]: Record } } = {}
local function record(uid: number, id: string): Record
	local petsForPlayer = ledgers[uid]
	if not petsForPlayer then
		petsForPlayer = {}
		ledgers[uid] = petsForPlayer
	end
	local entry = petsForPlayer[id]
	if not entry then
		entry = { hp = cfg.Health[id], lives = cfg.Lives, ready = 0, seconds = 0 }
		petsForPlayer[id] = entry
	end
	return entry
end
local function lose(entry: Record, amount: number, now: number): boolean
	if entry.lives <= 0 or now < entry.ready or amount <= 0 or amount ~= amount or amount == math.huge then
		return false
	end
	entry.hp = math.max(0, entry.hp - amount)
	if entry.hp > 0 then
		return false
	end
	entry.lives -= 1
	entry.ready = now + cfg.Respawn
	return true
end
local function level(p: Player, id: string): number
	local xp = p:GetAttribute("PetXP_" .. id) or 0
	return cfg.level(xp)
end
local function scale(p: Player, id: string): number
	return 1 + (level(p, id) - 1) * cfg.Upgrade
end
local function effect(a: Vector3, b: Vector3, color: Color3, width: number)
	local length = (a - b).Magnitude
	if length < 0.01 then
		return
	end
	local beam = Instance.new("Part")
	beam.Name = "CompanionFX"
	beam.Anchored, beam.CanCollide, beam.CanTouch, beam.CanQuery = true, false, false, false
	beam.Color, beam.Material = color, Enum.Material.Neon
	beam.Size = Vector3.new(width, width, length)
	beam.CFrame = CFrame.lookAt((a + b) * 0.5, b)
	beam.Parent = workspace
	game:GetService("Debris"):AddItem(beam, cfg.EffectTime)
end
local gazeAt, stompAt = 0, 0
local manual = false
local command = false
local function tally(p: Player, id: string, m: Model, dt: number)
	local entry = record(p.UserId, id)
	entry.seconds += dt
	if entry.seconds >= cfg.XPInterval and level(p, id) < 3 then
		entry.seconds -= cfg.XPInterval
		Data.update(p, function(profile: any)
			profile.petXP[id] = math.min(cfg.Level3, (profile.petXP[id] or 0) + cfg.XPInterval)
		end)
	end
	local status = string.format("%s  LV %d  |  %d HP  |  %d lives", id, level(p, id), math.ceil(entry.hp), entry.lives)
	if m:GetAttribute("Status") ~= status then
		m:SetAttribute("Status", status)
		p:SetAttribute("CompanionStatus", status)
		local plate = m:FindFirstChild("Plate")
		if plate then
			(plate:FindFirstChild("Text") :: TextLabel).Text = status
		end
	end
end
local function retract()
	if rope then
		rope:Destroy()
	end
	rope = nil
	climbStart = nil
end
local function drop()
	dive = nil
	local c = caught
	caught = nil
	if c and c.body.Parent then
		c.body.CFrame = c.origin
		c.body.Anchored = false
	end
end
local began = 0
local nextScan, nextCharge = 0, 0
local nextScout = 0
local previous = 0
local wolf: Vector3? = nil
local function root(p: Player?): BasePart?
	if not p or p.Parent ~= Players or p:GetAttribute("FlowState") ~= "InMatch" then
		return nil
	end
	local c = p.Character
	local h = c and c:FindFirstChildOfClass("Humanoid")
	local r = c and c:FindFirstChild("HumanoidRootPart")
	if h and h.Health > 0 and not h.Sit and r and r:IsA("BasePart") then
		return r
	end
	return nil
end
local pilot = cfg.Pilot
local steering = Vector3.zero
local lastPacket = -math.huge
local guided: CFrame? = nil
local function steer(p: Player, axes: any)
	if owners.Aerie ~= p or ride or typeof(axes) ~= "Vector3" or not (axes.Magnitude <= 1.001) then
		return
	end
	local now = os.clock()
	if now - lastPacket < 1 / pilot.MaxHz or not root(p) then return end
	steering, lastPacket = axes, now
end

local function fly(m: Model, orbit: CFrame, dt: number): CFrame
	if os.clock() - lastPacket > pilot.Timeout then
		guided = nil
		return orbit
	end
	local current = guided or m:GetPivot()
	local yaw = current.Rotation * CFrame.Angles(0, -steering.X * pilot.Turn * dt, 0)
	local pos = current.Position
	local dest = pos + (yaw.LookVector * steering.Z * pilot.Speed + Vector3.yAxis * steering.Y * pilot.Climb) * dt
	dest = Vector3.new(math.clamp(dest.X,-pilot.LimitX,pilot.LimitX),
		math.clamp(dest.Y,pilot.Floor,pilot.Ceiling),math.clamp(dest.Z,-pilot.LimitZ,pilot.LimitZ))
	local delta = dest - pos
	if delta.Magnitude > 0 then
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = {m}
		params.RespectCanCollide = true
		local hit = workspace:Spherecast(pos,pilot.Radius,delta,params)
		if hit then dest = pos + delta.Unit * math.max(0,hit.Distance - 0.05) end
	end
	local result = CFrame.new(dest) * yaw
	guided = result
	return result
end

local function release()
	local m = pets.Aerie
	if m then m:SetAttribute("ScoutUntil",nil) m:SetAttribute("DiveUsed",nil) end
	guided, steering, lastPacket = nil, Vector3.zero, -math.huge
	local r = ride
	ride = nil
	if r and r.Parent then
		r.CFrame = CFrame.new(cfg.Perch + Vector3.new(0, 2, 0))
		r.Anchored = false
	end
end
local function clear(keepLives: boolean?)
	if not keepLives then
		table.clear(ledgers)
	end
	for _, player in Players:GetPlayers() do
		player:SetAttribute("CompanionStatus", nil)
	end
	manual = false
	command = false
	gazeAt = 0
	stompAt = 0
	drop()
	retract()
	used = false
	poisonAt = 0
	release()
	for _, m in pets do
		m:Destroy()
	end
	table.clear(pets)
	table.clear(owners)
	wolf = nil
	nextScan, nextCharge, previous, nextScout = 0, 0, 0, 0
end
local function live()
	local phase = State.get("Phase")
	return (phase == "Active" or phase == "SuddenDeath") and Arena.active().id == "Breakwater"
end
local function spawnAll()
	began = os.clock()
	for _, id in cfg.Names do
		local m = Models.create(id, game:GetService("ServerStorage"):FindFirstChild("PortFauna"))
		if m:FindFirstChild("Body") then m:SetAttribute("PortSpecies",id) end
		local body = assert(m.PrimaryPart)
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "Bond"
		prompt.ObjectText = id
		prompt.ActionText = if id == "Aerie" then "Ride one flight" else "Tame for round"
		prompt.MaxActivationDistance = cfg.Reach
		prompt.HoldDuration = cfg.Hold
		prompt.Parent = body
		local function bond(player: Player, board: boolean)
			local r = root(player)
			if not live() or not r or r.Anchored or not prompt.Enabled or owners[id] or pets[id] ~= m then
				return
			end
			if (body.Position - r.Position).Magnitude > cfg.Reach then
				return
			end
			for _, owner in owners do
				if owner == player then
					return
				end
			end
			local entry = record(player.UserId, id)
			if entry.lives <= 0 or os.clock() < entry.ready or m.Parent ~= workspace then
				return
			end
			if entry.hp <= 0 then
				entry.hp = cfg.Health[id]
			end
			if id == "Aerie" then
				local _, _, landed = Motion.sample(id, os.clock() - began)
				if not landed then
					return
				end
				if board then
					r.Anchored = true
					ride = r
				else
					local cycle = cfg.RestSeconds + cfg.FlightSeconds
					m:SetAttribute("ScoutUntil",workspace:GetServerTimeNow() + cycle - (os.clock()-began)%cycle)
				end
			end
			m:SetAttribute("Status", nil)
			owners[id] = player
			m:SetAttribute("Tamer", player.UserId)
			prompt.Enabled = false
		end
		prompt.Triggered:Connect(function(player)
			bond(player, true)
		end)
		if id == "Aerie" then
			local attack = prompt:Clone()
			attack.Name = "SkySlam"
			attack.ActionText = "Eagle eye / manual dive"
			attack.KeyboardKeyCode = Enum.KeyCode.F
			attack.GamepadKeyCode = Enum.KeyCode.ButtonY
			attack.UIOffset = Vector2.new(0, 80)
			attack.Parent = body
			attack.Triggered:Connect(function(player)
				bond(player, false)
			end)
		end
		local plate = Instance.new("BillboardGui")
		plate.Name = "Plate"
		plate.Size = UDim2.fromOffset(238, 24)
		plate.StudsOffset = Vector3.new(0, 4, 0)
		plate.MaxDistance = cfg.Radius
		plate.Adornee = body
		plate.Enabled = false
		plate.Parent = m
		local label = Instance.new("TextLabel")
		label.Name = "Text"
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 0.2
		label.BackgroundColor3 = Color3.fromRGB(16, 21, 29)
		label.TextColor3 = Color3.fromRGB(119, 242, 214)
		label.TextSize = 13
		label.Font = Enum.Font.GothamBold
		label.Parent = plate
		if id == "Cairn" then
			for i, name in { "Toggle aim mode", "Fire violet gaze" } do
				local button = prompt:Clone()
				button.Name = if i == 1 then "Mode" else "Fire"
				button.ActionText = name
				button.KeyboardKeyCode = if i == 1 then Enum.KeyCode.E else Enum.KeyCode.F
				button.GamepadKeyCode = if i == 1 then Enum.KeyCode.ButtonX else Enum.KeyCode.ButtonY
				button.MaxActivationDistance = cfg.CommandRange
				button.UIOffset = Vector2.new(0, (i - 1) * 80)
				button.Enabled = false
				button.Parent = body
				button.Triggered:Connect(function(p)
					local r = root(p)
					if
						not live()
						or owners[id] ~= p
						or not r
						or (body.Position - r.Position).Magnitude > cfg.CommandRange
						or not button.Enabled
					then
						return
					end
					if i == 1 then
						manual = not manual
						command = false
					elseif manual then
						command = true
					end
				end)
			end
		end
		pets[id] = m
		m:PivotTo((Motion.sample(id, 0)))
		m.Parent = workspace
	end
end
local function mark(m: Model, owner: Player)
	local gui = owner:FindFirstChildOfClass("PlayerGui")
	if not gui then
		return
	end
	local h = Instance.new("Highlight")
	h.Adornee = m
	h.DepthMode = Enum.HighlightDepthMode.Occluded
	h.FillTransparency = 0.75
	h.OutlineColor = Color3.fromRGB(67, 235, 217)
	h.Parent = gui
	game:GetService("Debris"):AddItem(h, cfg.ScanDuration)
end
local function nearby(p: Player, origin: Vector3, radius: number, visit: (Model, BasePart) -> ())
	local team = Team.teamOf(p)
	if not team then
		return
	end
	local query = RaycastParams.new()
	local ignore: { Instance } = {}
	if p.Character then
		table.insert(ignore, p.Character)
	end
	for id, owner in owners do
		if owner == p then
			table.insert(ignore, pets[id])
		end
	end
	query.FilterDescendantsInstances = ignore
	local function inspect(m: Model)
		local r = m:FindFirstChild("HumanoidRootPart")
		local h = m:FindFirstChildOfClass("Humanoid")
		if
			not r
			or not r:IsA("BasePart")
			or not h
			or h.Health <= 0
			or h.Sit
			or r.Anchored
			or m:FindFirstChildOfClass("ForceField")
		then
			return
		end
		local d = r.Position - origin
		if d.Magnitude > radius then
			return
		end
		local hit = workspace:Raycast(origin, d, query)
		if not hit or hit.Instance:IsDescendantOf(m) then
			visit(m, r)
		end
	end
	for _, o in Players:GetPlayers() do
		local char = o.Character
		if char and root(o) and Team.teamOf(o) and Team.teamOf(o) ~= team then
			inspect(char)
		end
	end
	for _, b in Map.bots:GetChildren() do
		if b:IsA("Model") and b:GetAttribute("CrosswireBot") and b:GetAttribute("CrosswireTeam") ~= team then
			inspect(b)
		end
	end
end
local function enemy(p: Player, model: Model, body: BasePart): boolean
	local team = Team.teamOf(p)
	local other = Players:GetPlayerFromCharacter(model)
	local rival = if other then Team.teamOf(other) elseif model.Parent == Map.bots and model:GetAttribute("CrosswireBot") then model:GetAttribute("CrosswireTeam") else nil
	local h = model:FindFirstChildOfClass("Humanoid")
	return team ~= nil and rival ~= nil and team ~= rival and (not other or root(other) == body)
		and model:IsDescendantOf(workspace) and body.Parent == model and h ~= nil and h.Health > 0
		and not h.Sit and not model:FindFirstChildOfClass("ForceField")
end

local function attack(p: Player, direction: any)
	if p ~= owners.Aerie or ride or used or dive or caught or not guided or not live() then return end
	local now = os.clock()
	if now - lastAttack < pilot.Retry or now - lastPacket > pilot.Timeout then return end
	lastAttack = now
	if typeof(direction) ~= "Vector3" or not (math.abs(direction.Magnitude - 1) < .001) or not root(p) then return end
	local m = pets.Aerie
	local pose = m:GetPivot()
	local flat = Vector3.new(direction.X,0,direction.Z)
	if flat.Magnitude < .05 or flat.Unit:Dot(pose.LookVector) < pilot.AimDot then return end
	local duration = (m:GetAttribute("ScoutUntil") or 0) - workspace:GetServerTimeNow()
	local query = RaycastParams.new()
	query.FilterDescendantsInstances = {m}
	local hit = workspace:Raycast(pose.Position,direction * cfg.Vision,query)
	local model = hit and hit.Instance:FindFirstAncestorOfClass("Model")
	local body = model and model:FindFirstChild("HumanoidRootPart")
	if not model or not body or not body:IsA("BasePart") or body.Anchored or not enemy(p,model,body) then return end
	if duration <= cfg.LiftTime + pilot.DiveTime then return end
	dive = {model=model,body=body,untilTime=now+pilot.DiveTime}
	m:SetAttribute("ActionAt",now-began)
end

local function eagle(p: Player, cf: CFrame, t: number, dt: number): CFrame
	if ride then return cf end
	local d = dive
	if d then
		local body = d.body
		local gap = body.Position - cf.Position
		local query = RaycastParams.new()
		query.FilterDescendantsInstances = {pets.Aerie}
		local obstacle = workspace:Raycast(cf.Position,gap,query)
		if os.clock()>d.untilTime or not enemy(p,d.model,body) or body.Anchored
			or (obstacle and not obstacle.Instance:IsDescendantOf(d.model)) then
			dive=nil
			return cf
		end
		if gap.Magnitude > pilot.Contact + .01 then
			local pos = cf.Position + gap.Unit * math.min(gap.Magnitude-pilot.Contact,dt*pilot.DiveSpeed)
			guided = CFrame.new(pos) * cf.Rotation
			return guided :: CFrame
		end
		dive=nil
		query.FilterDescendantsInstances = {pets.Aerie,d.model}
		if workspace:Raycast(body.Position,Vector3.yAxis*(cfg.LiftHeight+3),query) then return cf end
		caught={body=body,model=d.model,origin=body.CFrame,time=t}
		body.Anchored=true
		used=true
		pets.Aerie:SetAttribute("DiveUsed",true)
	end
	local c = caught
	if c then
		local u = math.clamp((t-c.time)/cfg.LiftTime,0,1)
		if not enemy(p,c.model,c.body) then
			drop()
		elseif u>=1 then
			drop()
			Damage.damage(p,c.model,cfg.SlamDamage,"Aerie",cf.Position)
		else
			c.body.CFrame=c.origin+Vector3.yAxis*(math.sin(u*math.pi)*cfg.LiftHeight)
			guided=CFrame.new(c.body.Position+Vector3.yAxis*3)*cf.Rotation
			return guided :: CFrame
		end
	end
	return cf
end
local function buoy(p: Player, cf: CFrame, t: number): CFrame
	if not climbStart then
		climbStart = { time = t, pos = cf.Position }
	end
	local start = assert(climbStart)
	local elapsed = t - start.time
	if elapsed > cfg.ClimbTime + cfg.RopeTime then
		retract()
		p:SetAttribute("CompanionStatus", nil)
		owners.Buoy = nil
		pets.Buoy:SetAttribute("Tamer", nil)
		return cf
	end
	local pose, ready = Motion.climb(start.pos, elapsed)
	if ready and not rope then
		local ladder = Instance.new("TrussPart")
		ladder.Name = "BuoyRope"
		ladder.Anchored = true
		ladder.Size = Vector3.new(2, cfg.RopeTop.Y, 2)
		ladder.Position = (cfg.RopeFoot + cfg.RopeTop) * 0.5
		ladder.Color = Color3.fromRGB(225, 158, 68)
		ladder.Parent = workspace
		rope = ladder
		for _, x in { -1, 1 } do
			local cord = Instance.new("Part")
			cord.Anchored = true
			cord.CanCollide = false
			cord.Size = Vector3.new(0.18, ladder.Size.Y, 0.18)
			cord.Position = ladder.Position + Vector3.new(x, 0, 1)
			cord.Material = Enum.Material.Fabric
			cord.Color = ladder.Color
			cord.Parent = ladder
		end
	end
	if t >= nextScan then
		nextScan = t + cfg.ScanPeriod / scale(p, "Buoy")
		nearby(p, pose.Position, cfg.Radius, function(m)
			mark(m, p)
		end)
		for name, other in pets do
			if name ~= "Buoy" and (other:GetPivot().Position - pose.Position).Magnitude < cfg.Radius then
				mark(other, p)
			end
		end
	end
	return pose
end
local function stomp(p: Player, cf: CFrame, t: number)
	if t < stompAt then
		return
	end
	local fired = false
	nearby(p, cf.Position, cfg.StompRadius, function(m, b)
		local delta = b.Position - cf.Position
		if delta.Magnitude > 0.01 and delta.Unit:Dot(cf.LookVector) > 0.45 then
			fired = true
			Damage.damage(p, m, math.floor(cfg.StompDamage * scale(p, "Brineback")), "CrystalStomp", cf.Position)
		end
	end)
	if fired then
		pets.Brineback:SetAttribute("ActionAt", t)
		stompAt = t + cfg.StompCooldown
		for i = -2, 2 do
			local tip = cf.Position + (cf * CFrame.Angles(0, i * 0.44, 0)).LookVector * cfg.StompRadius
			effect(cf.Position, tip, Color3.fromRGB(47, 255, 195), 0.32)
		end
	end
end
local function gaze(p: Player, cf: CFrame, t: number)
	if t < gazeAt or (manual and not command) then
		return
	end
	local best = cfg.GazeRange
	local target: Model? = nil
	local point = cf.Position
	nearby(p, cf.Position, cfg.GazeRange, function(m, b)
		local d = (b.Position - cf.Position).Magnitude
		if d < best then
			target = m
			point = b.Position
			best = d
		end
	end)
	local victim = target
	if victim then
		command = false
		gazeAt = t + cfg.GazeCooldown
		for _, k in { -1, 1 } do
			effect(cf:PointToWorldSpace(Vector3.new(k * 0.5, 1.5, -2.4)), point, Color3.fromRGB(197, 96, 255), 0.14)
		end
		Damage.damage(p, victim, math.floor(cfg.GazeDamage * scale(p, "Cairn")), "VioletGaze", cf.Position)
	end
end
local function hitPet(part: Instance, amount: number, attacker: Player?): boolean
	if not attacker or not live() or not root(attacker) then
		return false
	end
	for id, p in owners do
		local m = pets[id]
		if not m or m.Parent ~= workspace or not part:IsDescendantOf(m) then
			continue
		end
		if not Team.teamOf(attacker) or Team.teamOf(attacker) == Team.teamOf(p) then
			return false
		end
		local entry = record(p.UserId, id)
		if lose(entry, amount, os.clock()) then
			owners[id] = nil
			m:SetAttribute("Tamer", nil)
			m:SetAttribute("Status", nil)
			p:SetAttribute("CompanionStatus", string.format("%s  |  %d lives remaining", id, entry.lives))
			if id == "Aerie" then
				drop()
				release()
				used = false
			end
			if id == "Buoy" then
				retract()
			end
			if id == "Cairn" then
				wolf = nil
				manual = false
				command = false
			end
			m.Parent = nil
			task.delay(cfg.Respawn, function()
				if pets[id] == m then
					m.Parent = workspace
				end
			end)
			if id == "Brineback" then
				local pos = m:GetPivot().Position
				effect(pos - Vector3.yAxis, pos + Vector3.yAxis, Color3.fromRGB(150, 255, 65), cfg.DeathRadius * 2)
				nearby(p, pos, cfg.DeathRadius, function(victim)
					Damage.damage(p, victim, cfg.DeathDamage, "LastVenom", pos)
				end)
			end
		end
		return true
	end
	return false
end
local function charge(p: Player, cf: CFrame, t: number, dt: number): CFrame
	local pos = wolf or cf.Position
	gaze(p, CFrame.new(pos) * cf.Rotation, t)
	local best = cfg.ChargeRadius
	local target: Model? = nil
	local goal = cf.Position
	if t >= nextCharge then
		nearby(p, pos, cfg.ChargeRadius, function(bot, b)
			local delta = b.Position - pos
			if delta.Magnitude < best and math.abs(delta.Y) < 3 then
				best, target, goal = delta.Magnitude, bot, Vector3.new(b.Position.X, pos.Y, b.Position.Z)
			end
		end)
	end
	if target and t >= nextScout then
		mark(target, p)
		nextScout = t + cfg.ScanPeriod
	end
	if target and best <= cfg.BiteRange then
		pets.Cairn:SetAttribute("ActionAt",t)
		nextCharge = t + cfg.Cooldown
		local horn = level(p, "Cairn") >= 2
		local amount = cfg.Bite + (if horn then cfg.HornDamage else 0)
		if horn then
			for _, k in { -1, 1 } do
				effect(pos + Vector3.new(k, 3, 0), goal, Color3.fromRGB(255, 224, 150), 0.3)
			end
		end
		Damage.damage(p, target, amount, "Cairn", pos)
	end
	local d = goal - pos
	if d.Magnitude < 0.01 then
		wolf = goal
		return CFrame.new(goal) * cf.Rotation
	end
	local step = d.Unit * math.min(d.Magnitude, cfg.ChargeSpeed * dt)
	wolf = pos + step
	return CFrame.lookAt(pos + step, pos + step + d.Unit)
end
local function update()
	if not live() then
		if next(pets) or next(ledgers) then
			clear()
		end
		return
	end
	if not next(pets) then
		spawnAll()
	end
	local t = os.clock() - began
	local dt = math.min(t - previous, cfg.Step * 2)
	local cycle = cfg.FlightSeconds + cfg.RestSeconds
	if math.floor(t / cycle) > math.floor(previous / cycle) then
		release()
		drop()
		used = false
		if owners.Aerie then
			owners.Aerie:SetAttribute("CompanionStatus", nil)
		end
		owners.Aerie = nil
		pets.Aerie:SetAttribute("Tamer", nil)
	end
	previous = t
	for id, m in pets do
		local cf, angle, rest = Motion.sample(id, t)
		local p = owners[id]
		local r = root(p)
		if
			p
			and (
				p.Parent ~= Players
				or p:GetAttribute("FlowState") ~= "InMatch"
				or (id == "Aerie" and (not r or (ride ~= nil and r ~= ride)))
			)
		then
			if id == "Aerie" then
				release()
				drop()
			end
			if id == "Buoy" then
				retract()
			end
			p:SetAttribute("CompanionStatus", nil)
			owners[id] = nil
			m:SetAttribute("Tamer", nil)
			p = nil
		end
		local body = assert(m.PrimaryPart)
		body.CanQuery = p ~= nil
		local plate = m:FindFirstChild("Plate") :: BillboardGui
		plate.Enabled = p ~= nil
		if p and r then
			tally(p, id, m, dt)
		end
		if id == "Cairn" then
			local mode = body:FindFirstChild("Mode") :: ProximityPrompt
			local fire = body:FindFirstChild("Fire") :: ProximityPrompt
			mode.Enabled = p ~= nil
			mode.ActionText = if manual then "Enable auto gaze" else "Enable manual gaze"
			fire.Enabled = p ~= nil and manual
			if not p then
				manual = false
				command = false
			end
		end
		local prompt = body:FindFirstChild("Bond") :: ProximityPrompt
		prompt.Enabled = not p and (id ~= "Aerie" or rest)
		if id == "Aerie" then
			local skill = assert(m.PrimaryPart):FindFirstChild("SkySlam") :: ProximityPrompt
			skill.Enabled = prompt.Enabled
			if p and r then
				if not ride then
					cf = if (dive or caught) and guided then guided else fly(m, cf, dt)
					if guided then
						rest = false
						angle = math.sin(t * cfg.FlapRate) * cfg.FlapAngle
					end
				end
				cf = eagle(p, cf, t, dt)
			else
				drop()
			end
		end
		if id == "Aerie" and ride then
			ride.CFrame = cf * CFrame.new(0, 2.6, 0)
		elseif id == "Cairn" and p and r then
			if (r.Position - cf.Position).Magnitude < cfg.Radius then
				cf = charge(p, cf, t, dt)
			else
				wolf = nil
			end
		elseif id == "Buoy" and p then
			cf = buoy(p, cf, t)
		elseif id == "Brineback" and p and r and t >= poisonAt then
			stomp(p, cf, t)
			poisonAt = t + cfg.PoisonInterval
			nearby(p, cf.Position, cfg.PoisonRadius, function(m)
				Damage.damage(p, m, math.floor(cfg.PoisonDamage * scale(p, "Brineback")), "Brineback", cf.Position)
			end)
		end
		if m:GetAttribute("Resting") ~= rest then m:SetAttribute("Resting",rest) end
		Motion.animate(m, cf, angle)
	end
end
function System.init()
	Damage.addWorldHandler(hitPet)
	require(Shared.Net).event("AerieDive").OnServerEvent:Connect(attack)
	require(Shared.Net).unreliable("AerieControl").OnServerEvent:Connect(steer)
end
function System.start()
	while task.wait(cfg.Step) do
		local ok, err = pcall(update)
		if not ok then
			clear(true)
			warn(err)
			task.wait(1)
		end
	end
end
return System
