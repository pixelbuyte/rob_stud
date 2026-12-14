--!strict
-- The server owns wild targets, prompts and bonds. These are client-only visual replacements.
local Players = game:GetService("Players")
local Run = game:GetService("RunService")
local ui = script.Parent.Parent.UI
local Art = require(ui.StoreArt)
local Styles = require(game.ReplicatedStorage.CrosswireShared.CompanionStyles)
local Audio = require(ui.BondAudio)
local Rig = require(ui.CompanionRig)
local cfg = require(game:GetService("ReplicatedStorage").CrosswireShared.PortWildlife)
local localPlayer = Players.LocalPlayer
local Controller = { untilTime = 0, trial = nil :: string?, trialLook = nil :: string? }
function Controller.preview(id: string, look: string?): boolean
	if localPlayer:GetAttribute("FlowState") ~= "HQ" or not Rig.actions[id] then
		return false
	end
	Controller.trialLook = Styles.resolve(id, look)
	Controller.trial = "pet_" .. id
	Controller.untilTime = os.clock() + cfg.TrialSeconds
	return true
end
type Entry = {
	id: string,
	look: string,
	model: Model?,
	source: BasePart,
	hidden: { [BasePart]: number },
	last: Vector3?,
	action: number?,
	stamp: number?,
	launch: Vector3?,
	struck: boolean?,
	floor: number?,
	nextRay: number,
}
local active: { [Instance]: Entry } = {}
local wild: { [Model]: boolean } = {}
local function remove(key: Instance)
	local e = active[key]
	if not e then
		return
	end
	active[key] = nil
	if e.model then
		e.model:Destroy()
	end
	for p, old in e.hidden do
		if p.Parent then
			p.LocalTransparencyModifier = old
		end
	end
end
local function acquire(key: Instance, id: string, source: BasePart): Entry
	local owner = if key:IsA("Player") then key else Players:GetPlayerByUserId(key:GetAttribute("FieldOwner") or key:GetAttribute("Tamer") or 0)
	local style = if owner == localPlayer
			and key == localPlayer
			and Controller.trial
		then Controller.trialLook
		elseif owner then owner:GetAttribute("CompanionLook")
		else nil
	local look = Styles.resolve(id, style)
	local existing = active[key]
	if existing and existing.id == id and existing.look == look and existing.source == source then
		return existing
	end
	remove(key)
	local e: Entry = { id = id, look = look, source = source, hidden = {}, nextRay = 0 }
	active[key] = e
	task.defer(function()
		local model = Art.model(look) or (if look ~= id then Art.model(id) else nil)
		if not model and key:IsA("Player") then
			model = require(game.ReplicatedStorage.CrosswireShared.PortFauna).create(id, nil)
		end
		if not model then
			return
		end
		if active[key] ~= e or not source.Parent then
			model:Destroy()
			return
		end
		local targetHeight = if key:IsA("Player") then cfg.FollowerHeight[id] else cfg.WildHeight[id]
		model:ScaleTo(model:GetScale()*targetHeight / model:GetExtentsSize().Y)
		model.Name = if key:IsA("Player") then "Equipped" .. id else "Wild" .. id
		local uid=key:GetAttribute("FieldOwner")
		if uid then model.Name..="_"..uid end
		model:PivotTo(source.CFrame)
		model.Parent = workspace
		e.model = model
		if key:IsA("Model") then
			for _, p in key:GetDescendants() do
				if p:IsA("BasePart") then
					e.hidden[p] = p.LocalTransparencyModifier
					p.LocalTransparencyModifier = 1
				end
			end
		end
	end)
	return e
end
local function draw(e: Entry, cf: CFrame, clip: number, t: number, dt: number, reduced: boolean)
	local model = e.model
	if not model then
		return
	end
	local old = model:GetPivot()
	if e.last and (cf.Position - old.Position).Magnitude < cfg.WarpDistance then
		model:PivotTo(old:Lerp(cf, 1 - math.exp(-dt * cfg.FollowSpeed)))
	else
		model:PivotTo(cf)
	end
	e.last = cf.Position
	local animation = Rig.actions[e.id][clip][2]
	if e.look=="CairnDusk" then
		animation=({"Cairn_SprintLoop","Cairn_DoubleBite","Cairn_HornToss","Cairn_FaceOff"})[clip]
	elseif e.look=="AerieStorm" then
		animation=({"Aerie_CarryLoop","Aerie_CarryLoop","Aerie_DiveGrab","Aerie_PerchLand"})[clip]
	end
	Rig.pose(model,animation,if reduced then 0 else t)
end
local function bonded(p: Player): boolean
	for m in wild do
		if m:GetAttribute("Tamer") == p.UserId then
			return true
		end
	end
	return false
end
local function follow(p: Player, cam: Camera, t: number, dt: number, reduced: boolean)
	local state = p:GetAttribute("FlowState")
	local id = p:GetAttribute("Charm")
	if p == localPlayer and state == "HQ" and Controller.trial and t < Controller.untilTime then
		id = Controller.trial
	elseif p == localPlayer then
		Controller.trial = nil
	end
	local char = p.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	-- Other players' cosmetics stay in HQ so they cannot give away a position in a match.
	local allowed = state == "HQ" or state == "Queued" or (p == localPlayer and state == "InMatch" and not p:GetAttribute("FieldCompanion") and not bonded(p))
	if
		not allowed
		or typeof(id) ~= "string"
		or id:sub(1, 4) ~= "pet_"
		or not Rig.actions[id:sub(5)]
		or not char
		or not char.Parent
		or not root
		or not root:IsA("BasePart")
		or not hum
		or hum.Health <= 0
		or (root.Position - cam.CFrame.Position).Magnitude > cfg.RenderDistance
	then
		remove(p)
		return
	end
	id = id:sub(5)
	local e = acquire(p, id, root)
	local moving = hum.MoveDirection.Magnitude > 0.05 or root.AssemblyLinearVelocity.Magnitude > 2
	local clip = if moving then 1 else #Rig.actions[id]
	local cf = root.CFrame * CFrame.new(cfg.ShoulderOffset, 0, cfg.TrailOffset)
	if id == "Aerie" then
		clip = if moving then 2 else 1
		cf += Vector3.yAxis * (cfg.HoverHeight + (if reduced then 0 else math.sin(t * 3) * 0.14))
	else
		if t >= e.nextRay then
			e.nextRay = t + cfg.FloorInterval
			local q = RaycastParams.new()
			q.FilterType = Enum.RaycastFilterType.Exclude
			q.FilterDescendantsInstances = { char }
			q.RespectCanCollide = true
			local hit = workspace:Raycast(cf.Position + Vector3.yAxis, -Vector3.yAxis * cfg.FloorDepth, q)
			e.floor = if hit then hit.Position.Y else nil
		end
		if not e.floor then
			if e.model then
				e.model.Parent = nil
			end
			e.last = nil
			return
		end
		if e.model then
			e.model.Parent = workspace
		end
		cf += Vector3.yAxis * (e.floor + cfg.FollowerHeight[id] / 2 - cf.Position.Y)
	end
	draw(e, cf, clip, t, dt, reduced)
end
local function animateWild(m: Model, cam: Camera, t: number, dt: number, reduced: boolean)
	local root = m.PrimaryPart
	local id = m:GetAttribute("PortSpecies")
	if not root or not Rig.actions[id] or (cam.CFrame.Position - root.Position).Magnitude > cfg.RenderDistance then
		remove(m)
		return
	end
	local e = acquire(m, id, root)
	local stamp = m:GetAttribute("ActionAt")
	if stamp and stamp ~= e.stamp and e.last then
		e.action = t
		e.launch=e.last
		e.struck=false
	end
	e.stamp=stamp
	local clip = 1
	if m:GetAttribute("Resting") then
		clip = #Rig.actions[id]
	elseif e.action and t - e.action < cfg.ActionTime then
		clip = if id == "Cairn" then (if t-e.action<cfg.ActionTime*.36 then 2 else 3) else 2
	elseif id~="Aerie" and e.last and (e.last-root.Position).Magnitude<.01 then
		clip = if id=="Buoy" and m:GetAttribute("Tamer") then 2 else #Rig.actions[id]
	end
	local pose=root.CFrame
	local clock=if e.action then t-e.action else t
	if id=="Cairn" and e.action and clock<cfg.ActionTime then
		local u=clock/cfg.ActionTime
		if not e.struck and u>=.22 then
			e.struck=true
			Audio.contact(root)
			if not reduced then
				local spark=Instance.new("ParticleEmitter")
				spark.Texture="rbxasset://textures/particles/sparkles_main.dds"
				spark.Rate=0
				spark.Lifetime=NumberRange.new(.13,.31)
				spark.Speed=NumberRange.new(6,12)
				spark.SpreadAngle=Vector2.new(65,65)
				spark.Color=ColorSequence.new(Color3.fromRGB(255,241,187),Color3.fromRGB(158,81,255))
				spark.Size=NumberSequence.new(.45,0)
				spark.LightEmission=.9
				spark.Parent=root
				spark:Emit(12)
				game:GetService("Debris"):AddItem(spark,.5)
			end
		end
		if e.look=="CairnDusk" and m:GetAttribute("HornStrike")~=true then clip=2 end
	end
	if id=="Cairn" and e.action and clock<cfg.ActionTime and not reduced then
		local point=m:GetAttribute("Contact")
		if typeof(point)=="Vector3" then
			local start=e.launch or pose.Position
			local delta=(point-start)*Vector3.new(1,0,1)
			if delta.Magnitude>.05 and delta.Magnitude<cfg.WarpDistance then
				local u=math.clamp(clock/cfg.ActionTime,0,1)
				local dir=delta.Unit
				local brace=math.sin(math.pi*math.min(1,u/.09))
				local leap=math.sin(math.pi*math.clamp((u-.07)/.38,0,1))
				local drive=math.clamp((u-.08)/.16,0,1)
				local settle=math.clamp((u-.32)/.68,0,1)
				local travel=math.max(0,delta.Magnitude-1.65)*drive-.25*brace
				local pos=start+dir*travel+Vector3.yAxis*(.51*leap-.17*brace)
				local facing=CFrame.lookAt(pos,pos+dir)*CFrame.Angles(.16*leap-.19*brace,0,0)
				pose=facing:Lerp(pose,settle*settle*(3-2*settle))
			end
		end
		if clip==3 then clock=math.max(0,clock-cfg.ActionTime*.36) end
	elseif id=="Brineback" and e.action and clock<cfg.ActionTime and not reduced then
		local u=clock/cfg.ActionTime
		local hop=math.clamp(u/.42,0,1)
		pose+=Vector3.yAxis*(3.6*hop*(1-hop))
		if u>=.42 then clip=3 clock-=cfg.ActionTime*.42 end
	end
	draw(e,pose,clip,clock,dt,reduced)
end
function Controller.init()
	local function track(m: Instance)
		if m:IsA("Model") and Rig.actions[m:GetAttribute("PortSpecies")] then
			wild[m] = true
			local uid=m:GetAttribute("FieldOwner")
			if uid and uid~=localPlayer.UserId then
				local function suppress(prompt:Instance)
					if prompt:IsA("ProximityPrompt") then
						prompt.Enabled=false
						prompt:GetPropertyChangedSignal("Enabled"):Connect(function()
							if prompt.Enabled then prompt.Enabled=false end
						end)
					end
				end
				m.DescendantAdded:Connect(suppress)
				for _,prompt in m:GetDescendants() do suppress(prompt) end
			end
		end
	end
	workspace.ChildAdded:Connect(track)
	workspace.ChildRemoved:Connect(function(m)
		if m:IsA("Model") and wild[m] then
			wild[m] = nil
			remove(m)
		end
	end)
	for _, m in workspace:GetChildren() do
		track(m)
	end
	Players.PlayerRemoving:Connect(remove)
end
local function statusDisplay()
	local gui = Instance.new("ScreenGui")
	gui.Name = "BondStatus"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 2
	gui.Enabled = false
	local bar = Instance.new("TextLabel")
	bar.AnchorPoint = Vector2.new(0.5, 0)
	bar.Position = UDim2.fromScale(0.5, 0.13)
	bar.Size = UDim2.new(0.88, 0, 0, 28)
	bar.BackgroundColor3 = Color3.fromRGB(11, 19, 31)
	bar.BackgroundTransparency = 0.15
	bar.BorderSizePixel = 0
	bar.TextColor3 = Color3.fromRGB(130, 245, 217)
	bar.Font = Enum.Font.GothamBold
	bar.TextScaled = true
	bar.Parent = gui
	local max = Instance.new("UISizeConstraint")
	max.MaxSize = Vector2.new(360, 28)
	max.Parent = bar
	local size = Instance.new("UITextSizeConstraint")
	size.MaxTextSize = 13
	size.Parent = bar
	local xp = Instance.new("Frame")
	xp.BackgroundColor3 = bar.TextColor3
	xp.BorderSizePixel = 0
	xp.Position = UDim2.fromScale(0, 1)
	xp.Parent = bar
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	local function refresh()
		local status = localPlayer:GetAttribute("CompanionStatus")
		local id = if typeof(status) == "string" then status:match("^%a+") else nil
		gui.Enabled = localPlayer:GetAttribute("FlowState") == "InMatch" and id ~= nil and Rig.actions[id] ~= nil
		if not gui.Enabled or not id then
			return
		end
		local value = localPlayer:GetAttribute("PetXP_" .. id) or 0
		local start = if value < cfg.Level2 then 0 else cfg.Level2
		local cap = if value < cfg.Level2 then cfg.Level2 else cfg.Level3
		bar.Text = string.upper(status)
			.. "   /   "
			.. (if value >= cfg.Level3 then "MAX" else string.format("%d/%d XP", value, cap))
		xp.Size = UDim2.new(math.clamp((value - start) / (cap - start), 0, 1), 0, 0, 3)
	end
	for _, key in { "FlowState", "CompanionStatus" } do
		localPlayer:GetAttributeChangedSignal(key):Connect(refresh)
	end
	for _, id in cfg.Names do
		localPlayer:GetAttributeChangedSignal("PetXP_" .. id):Connect(refresh)
	end
	refresh()
end
function Controller.start()
	require(script.Parent.AeriePilot).start()
	require(script.Parent.IslandActions).start()
	require(ui.CompanionReveal).start()
	statusDisplay()
	local elapsed = 0
	Run.Heartbeat:Connect(function(dt)
		elapsed += dt
		if elapsed < cfg.PoseStep then
			return
		end
		local step = elapsed
		elapsed = 0
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		local t = os.clock()
		local reduced = localPlayer:GetAttribute("Setting_reduceMotion") == true
		for _, p in Players:GetPlayers() do
			follow(p, cam, t, step, reduced)
		end
		for m in wild do
			animateWild(m, cam, t, step, reduced)
		end
	end)
end
return Controller
