--!strict
local Shared=game:GetService("ReplicatedStorage").CrosswireShared
local Players=game:GetService("Players")
local State=require(Shared.State)
local Team=require(Shared.Util.TeamUtil)
local Map=require(script.Parent.MapSystem)
local Arena=require(script.Parent.ArenaSystem)
local Damage=require(script.Parent.WeaponSystem)
local cfg=require(Shared.PortWildlife)
local Models=require(Shared.PortFauna)
local Motion=require(Shared.PortMotion)
local System={}
local pets:{[string]:Model}={}
local owners:{[string]:Player}={}
local ride:BasePart?=nil
local caught:{body:BasePart, model:Model, origin:CFrame, time:number}?=nil
local used=false
local visionAt,poisonAt=0,0
local climbStart:{time:number,pos:Vector3}?=nil
local rope:TrussPart?=nil
local function retract()
	if rope then rope:Destroy() end
	rope=nil
	climbStart=nil
end
local function drop()
	local c=caught
	caught=nil
	if c and c.body.Parent then
		c.body.CFrame=c.origin
		c.body.Anchored=false
	end
end
local began=0
local nextScan,nextCharge=0,0
local nextScout=0
local previous=0
local wolf:Vector3?=nil
local function root(p:Player?):BasePart?
	if not p or p.Parent~=Players or p:GetAttribute("FlowState")~="InMatch" then return nil end
	local c=p.Character
	local h=c and c:FindFirstChildOfClass("Humanoid")
	local r=c and c:FindFirstChild("HumanoidRootPart")
	if h and h.Health>0 and not h.Sit and r and r:IsA("BasePart") then return r end
	return nil
end
local function release()
	local r=ride
	ride=nil
	if r and r.Parent then
		r.CFrame=CFrame.new(cfg.Perch+Vector3.new(0,2,0))
		r.Anchored=false
	end
end
local function clear()
	drop() retract()
	used=false
	visionAt,poisonAt=0,0
	release()
	for _,m in pets do m:Destroy() end
	table.clear(pets)
	table.clear(owners)
	wolf=nil
	nextScan,nextCharge,previous,nextScout=0,0,0,0
end
local function live()
	local phase=State.get("Phase")
	return (phase=="Active" or phase=="SuddenDeath") and Arena.active().id=="Breakwater"
end
local function spawnAll()
	began=os.clock()
	for _,id in {"Aerie","Buoy","Brineback","Cairn"} do
		local m=Models.create(id,game:GetService("ServerStorage"):FindFirstChild("PortFauna"))
		local body=assert(m.PrimaryPart)
		local prompt=Instance.new("ProximityPrompt")
		prompt.Name="Bond"
		prompt.ObjectText=id
		prompt.ActionText=if id=="Aerie" then "Ride one flight" else "Tame for round"
		prompt.MaxActivationDistance=cfg.Reach
		prompt.HoldDuration=cfg.Hold
		prompt.Parent=body
		local function bond(player:Player,board:boolean)
			local r=root(player)
			if not live() or not r or r.Anchored or not prompt.Enabled or owners[id] or pets[id]~=m then return end
			if (body.Position-r.Position).Magnitude>cfg.Reach then return end
			for _,owner in owners do if owner==player then return end end
			if id=="Aerie" then
				local _,_,landed=Motion.sample(id,os.clock()-began)
				if not landed then return end
				if board then r.Anchored=true ride=r end
			end
			owners[id]=player
			m:SetAttribute("Tamer",player.UserId)
			prompt.Enabled=false
		end
		prompt.Triggered:Connect(function(player) bond(player,true) end)
		if id=="Aerie" then
			local attack=prompt:Clone()
			attack.Name="SkySlam"
			attack.ActionText="Scout and slam"
			attack.KeyboardKeyCode=Enum.KeyCode.F
			attack.GamepadKeyCode=Enum.KeyCode.ButtonY
			attack.UIOffset=Vector2.new(0,80)
			attack.Parent=body
			attack.Triggered:Connect(function(player) bond(player,false) end)
		end
		pets[id]=m
		m:PivotTo((Motion.sample(id,0)))
		m.Parent=workspace
	end
end
local function mark(m:Model, owner:Player)
	local gui=owner:FindFirstChildOfClass("PlayerGui")
	if not gui then return end
	local h=Instance.new("Highlight")
	h.Adornee=m
	h.DepthMode=Enum.HighlightDepthMode.Occluded
	h.FillTransparency=.75
	h.OutlineColor=Color3.fromRGB(67,235,217)
	h.Parent=gui
	game:GetService("Debris"):AddItem(h,cfg.ScanDuration)
end
local function nearby(p:Player, origin:Vector3, radius:number, visit:(Model,BasePart)->())
	local team=Team.teamOf(p)
	if not team then return end
	local query=RaycastParams.new()
	query.FilterDescendantsInstances=if p.Character then {p.Character} else {}
	local function inspect(m:Model)
		local r=m:FindFirstChild("HumanoidRootPart")
		local h=m:FindFirstChildOfClass("Humanoid")
		if not r or not r:IsA("BasePart") or not h or h.Health<=0 or h.Sit or r.Anchored or m:FindFirstChildOfClass("ForceField") then return end
		local d=r.Position-origin
		if d.Magnitude>radius then return end
		local hit=workspace:Raycast(origin,d,query)
		if not hit or hit.Instance:IsDescendantOf(m) then visit(m,r) end
	end
	for _,o in Players:GetPlayers() do
		local char=o.Character
		if char and root(o) and Team.teamOf(o) and Team.teamOf(o)~=team then inspect(char) end
	end
	for _,b in Map.bots:GetChildren() do
		if b:IsA("Model") and b:GetAttribute("CrosswireBot") and b:GetAttribute("CrosswireTeam")~=team then inspect(b) end
	end
end
local function eagle(p:Player,cf:CFrame,t:number):CFrame
	if t>=visionAt then
		visionAt=t+cfg.ScanPeriod
		nearby(p,cf.Position,cfg.Vision,function(m) mark(m,p) end)
	end
	if ride then return cf end
	if not caught and not used and (t%(cfg.FlightSeconds+cfg.RestSeconds)) < cfg.FlightSeconds+cfg.RestSeconds-cfg.LiftTime then
		nearby(p,cf.Position,cfg.CatchRadius,function(m,b)
			if caught or workspace:Raycast(b.Position+Vector3.new(0,3,0),Vector3.new(0,cfg.LiftHeight+3,0)) then return end
			caught={body=b,model=m,origin=b.CFrame,time=t}
			b.Anchored=true
			used=true
		end)
	end
	local c=caught
	if c then
		local u=math.clamp((t-c.time)/cfg.LiftTime,0,1)
		if not c.body.Parent or c.model:FindFirstChildOfClass("ForceField") then drop()
		elseif u>=1 then
			drop()
			Damage.damage(p,c.model,cfg.SlamDamage,"Aerie",cf.Position)
		else
			c.body.CFrame=c.origin+Vector3.new(0,math.sin(u*math.pi)*cfg.LiftHeight,0)
			return c.body.CFrame*CFrame.new(0,3,0)
		end
	end
	return cf
end
local function buoy(p:Player,cf:CFrame,t:number):CFrame
	if not climbStart then climbStart={time=t,pos=cf.Position} end
	local start=assert(climbStart)
	local elapsed=t-start.time
	if elapsed>cfg.ClimbTime+cfg.RopeTime then
		retract()
		owners.Buoy=nil
		pets.Buoy:SetAttribute("Tamer",nil)
		return cf
	end
	local pose,ready=Motion.climb(start.pos,elapsed)
	if ready and not rope then
		local ladder=Instance.new("TrussPart")
		ladder.Name="BuoyRope"
		ladder.Anchored=true
		ladder.Size=Vector3.new(2,cfg.RopeTop.Y,2)
		ladder.Position=(cfg.RopeFoot+cfg.RopeTop)*.5
		ladder.Color=Color3.fromRGB(225,158,68)
		ladder.Parent=workspace
		rope=ladder
		for _,x in {-1,1} do
			local cord=Instance.new("Part")
			cord.Anchored=true
			cord.CanCollide=false
			cord.Size=Vector3.new(.18,ladder.Size.Y,.18)
			cord.Position=ladder.Position+Vector3.new(x,0,1)
			cord.Material=Enum.Material.Fabric
			cord.Color=ladder.Color
			cord.Parent=ladder
		end
	end
	if t>=nextScan then
		nextScan=t+cfg.ScanPeriod
		nearby(p,pose.Position,cfg.Radius,function(m) mark(m,p) end)
		for name,other in pets do
			if name~="Buoy" and (other:GetPivot().Position-pose.Position).Magnitude<cfg.Radius then mark(other,p) end
		end
	end
	return pose
end
local function charge(p:Player,cf:CFrame,t:number,dt:number):CFrame
	local pos=wolf or cf.Position
	local best=cfg.ChargeRadius
	local target:Model?=nil
	local goal=cf.Position
	local team=Team.teamOf(p)
	if team and t>=nextCharge then
		local query=RaycastParams.new()
		query.FilterDescendantsInstances=if p.Character then {p.Character} else {}
		local candidates=Map.bots:GetChildren()
		for _,other in Players:GetPlayers() do
			local char=other.Character
			if other~=p and char and root(other) and Team.teamOf(other) and Team.teamOf(other)~=team then
				table.insert(candidates,char)
			end
		end
		for _,bot in candidates do
			local b=bot:FindFirstChild("HumanoidRootPart")
			local h=bot:FindFirstChildOfClass("Humanoid")
			if bot:IsA("Model") and (not bot:GetAttribute("CrosswireBot") or bot:GetAttribute("CrosswireTeam")~=team) and b and b:IsA("BasePart") and h and h.Health>0 then
				local delta=b.Position-pos
				if delta.Magnitude<best and math.abs(delta.Y)<3 then
					local hit=workspace:Raycast(pos,delta,query)
					if not hit or hit.Instance:IsDescendantOf(bot) then
						best,target,goal=delta.Magnitude,bot,Vector3.new(b.Position.X,pos.Y,b.Position.Z)
					end
				end
			end
		end
	end
	if target and t>=nextScout then mark(target,p) nextScout=t+cfg.ScanPeriod end
	if target and best<=cfg.BiteRange then
		nextCharge=t+cfg.Cooldown
		Damage.damage(p,target,cfg.Bite,"Cairn",pos)
	end
	local d=goal-pos
	if d.Magnitude<.01 then wolf=goal return CFrame.new(goal)*cf.Rotation end
	local step=d.Unit*math.min(d.Magnitude,cfg.ChargeSpeed*dt)
	wolf=pos+step
	return CFrame.lookAt(pos+step,pos+step+d.Unit)
end
local function update()
	if not live() then if next(pets) then clear() end return end
	if not next(pets) then spawnAll() end
	local t=os.clock()-began
	local dt=math.min(t-previous,cfg.Step*2)
	local cycle=cfg.FlightSeconds+cfg.RestSeconds
	if math.floor(t/cycle)>math.floor(previous/cycle) then
		release() drop() used=false
		owners.Aerie=nil
		pets.Aerie:SetAttribute("Tamer",nil)
	end
	previous=t
	for id,m in pets do
		local cf,angle,rest=Motion.sample(id,t)
		local p=owners[id]
		local r=root(p)
		if p and (p.Parent~=Players or p:GetAttribute("FlowState")~="InMatch" or (id=="Aerie" and (not r or (ride~=nil and r~=ride)))) then
			if id=="Aerie" then release() drop() end
			if id=="Buoy" then retract() end
			owners[id]=nil
			m:SetAttribute("Tamer",nil)
			p=nil
		end
		local prompt=assert(m.PrimaryPart):FindFirstChild("Bond") :: ProximityPrompt
		prompt.Enabled=not p and (id~="Aerie" or rest)
		if id=="Aerie" then
			local skill=assert(m.PrimaryPart):FindFirstChild("SkySlam") :: ProximityPrompt
			skill.Enabled=prompt.Enabled
			if p and r then cf=eagle(p,cf,t) else drop() end
		end
		if id=="Aerie" and ride then
			ride.CFrame=cf*CFrame.new(0,2.6,0)
		elseif id=="Cairn" and p and r then
			if (r.Position-cf.Position).Magnitude<cfg.Radius then cf=charge(p,cf,t,dt) else wolf=nil end
		elseif id=="Buoy" and p then
			cf=buoy(p,cf,t)
		elseif id=="Brineback" and p and r and t>=poisonAt then
			poisonAt=t+cfg.PoisonInterval
			nearby(p,cf.Position,cfg.PoisonRadius,function(m)
				Damage.damage(p,m,cfg.PoisonDamage,"Brineback",cf.Position)
			end)
		end
		Motion.animate(m,cf,angle)
	end
end
function System.init() end
function System.start()
	while task.wait(cfg.Step) do
		local ok,err=pcall(update)
		if not ok then clear() warn(err) task.wait(1) end
	end
end
return System
