--!strict
-- Arena interactions use trusted systems. Imported scripts stay disabled.
local RS = game:GetService("ReplicatedStorage")
local Dressing = {}
local V,C = Vector3.new,CFrame
local function layer(parent: Instance): Folder
	local group=Instance.new("Folder")
	group.Name="IslandArt"
	group.Parent=parent
	return group
end
local function base(parent: Instance,pos:Vector3,size:Vector3,color:Color3,lit:boolean?)
	local b=Instance.new("Part")
	b.Anchored=true
	b.CanCollide,b.CanTouch,b.CanQuery=false,false,false
	b.Size,b.Position,b.Color=size,pos,color
	b.Material=if lit then Enum.Material.Neon else Enum.Material.Slate
	b.Name=if lit then "Inlay" else "Foundation"
	b.Parent=parent
end
local slate=Color3.fromRGB(43,52,63)
local teal=Color3.fromRGB(61,212,226)
local rules=require(RS.CrosswireShared.PortWildlife)
local function prompt(model:Model,title:string,action:string,kind:string)
	local box,size=model:GetBoundingBox()
	local holder=Instance.new("Part")
	holder.Name="Interaction"
	holder.Transparency=1
	holder.Anchored=true
	holder.CanCollide,holder.CanQuery,holder.CanTouch=false,false,false
	holder.Size=V(.1,.1,.1)
	holder.Position=box.Position+V(0,math.min(0,3-size.Y/2),0)
	holder.Parent=model
	local button=Instance.new("ProximityPrompt")
	button.Name="IslandAction"
	button.ActionText,button.ObjectText=action,title
	button:SetAttribute("Action",kind)
	button.MaxActivationDistance=9
	button.KeyboardKeyCode=Enum.KeyCode.R
	button.RequiresLineOfSight=false
	button.HoldDuration=.28
	button.Parent=holder
	return button,holder
end
local function solid(part:BasePart)
	part.CanCollide=true
	part.CanQuery=true
end
local function wall(group:Instance,pos:Vector3,size:Vector3,hidden:boolean?)
	local p=Instance.new("Part")
	p.Name="Extension"
	p.Anchored=true
	p.Size,p.Position=size,pos
	p.Color=slate
	p.Material=Enum.Material.Slate
	p.Transparency=if hidden then 1 else 0
	p.Parent=group
end
local function extend(abbey:Instance,g:Folder)
	local north=nil
	for _,p in abbey:GetDescendants() do
		if p:IsA("Part") and p.CanCollide and math.abs(p.Position.Z-81)<.2 and p.Size.X>=223 and p.Size.Y>=12 and p.Position.Y<8 then north=p break end
	end
	if not north then return end
	-- Two equal entrances on either side of the greenhouse.
	for _,span in {{-112,-65},{-53,53},{65,112}} do
		local segment=north:Clone()
		segment.Size=V(span[2]-span[1],north.Size.Y,north.Size.Z)
		segment.CFrame=north.CFrame+V((span[2]+span[1])/2,0,0)
		segment.Parent=north.Parent
	end
	north:Destroy()
	for _,v in g:GetChildren() do
		if v:IsA("BasePart") then solid(v) end
	end
	for _,side in {-1,1} do
		wall(g,V(112*side,6,115),V(2,12,66))
		wall(g,V(112*side,54,115),V(2,84,66),true)
	end
	wall(g,V(0,6,147),V(224,12,2))
	wall(g,V(0,54,147),V(224,84,2),true)
end
local function bloom(model:Model,name:string)
	local button,holder=prompt(model,name,"Restore health","Heal")
	local ready=0
	button.Triggered:Connect(function(p)
		local c=p.Character
		local h=c and c:FindFirstChildOfClass("Humanoid")
		local r=c and c:FindFirstChild("HumanoidRootPart")
		if not h or not r or not r:IsA("BasePart") or h.Health<=0 or h.Health>=h.MaxHealth then return end
		if not model:IsDescendantOf(workspace) or p:GetAttribute("FlowState")~="InMatch" or not require(RS.CrosswireShared.State).isCombatLive() then return end
		if (r.Position-holder.Position).Magnitude>button.MaxActivationDistance or os.clock()<ready then return end
		ready=os.clock()+rules.RecoverySeconds
		h.Health=math.min(h.MaxHealth,h.Health+rules.RecoveryHP)
		button.Enabled=false
		local glow=Instance.new("Highlight")
		glow.FillColor=teal
		glow.DepthMode=Enum.HighlightDepthMode.Occluded
		glow.Parent=model
		game:GetService("Debris"):AddItem(glow,1)
		task.delay(rules.RecoverySeconds,function() if button.Parent then button.Enabled=true end end)
	end)
end
local stations={
	HQ_MissionBoard={"Operations","View contracts","Contracts"},
	HQ_TrophyGallery={"Trophy gallery","View cups","Cups"},
	HQ_TrainingGate={"Training gate","Start agility trial","Trial"},
	HQ_InspectionBay={"Inspection bay","Inspect companions","Shop"},
	HQ_EmberIsland={"Ember Isle","View island guide","Guide"},
	HQ_CraftStation={"Workshop","Manage inventory","Items"},
	credit_chip={"Credit chip","Daily supplies","Daily"},
}
local goods={
	WarpGrapple="warp_grapple",KineticBarrier="kinetic_barrier",
	Gadget_CharmSignalTag="charm_signal_tag",Gadget_SmartReconGoggles="goggles",
	Gadget_C="Gadget_C",Gadget_D="Gadget_D",recon_drone="recon_drone",ghost_module="ghost_module",
	decoy_projector="decoy_projector",field_medkit="field_medkit",
}
local function wire(m:Model,name:string)
	local action=stations[name]
	local species=name:match("^(%a+)_")
	if action then
		prompt(m,action[1],action[2],action[3])
	elseif species and rules.Health[species] then
		prompt(m,species,"Try companion","Try_"..species)
	elseif goods[name] then
		prompt(m,name:gsub("_"," "),"Inspect",goods[name])
	elseif name=="ChoirMoss" or name=="CinderOrchid" or name=="MN_Fountain" or name=="MN_Well" then
		bloom(m,name:gsub("^MN_",""))
	elseif name:sub(1,3)=="MN_" or name:sub(1,4)=="B01_" then
		for _,p in m:GetDescendants() do
			if p:IsA("BasePart") and p.Transparency<1 then
				p.CanQuery=true
				p.CanCollide=not (name=="MN_Ivy_Drape" or name=="MN_Banner" or name=="MN_Lamp_Wall")
			end
		end
		if name=="MN_Lamp_Wall" or name=="MN_Obelisk" then
			local light=Instance.new("PointLight")
			light.Color,light.Range,light.Brightness=teal,20,2
			light.Parent=m:FindFirstChildWhichIsA("BasePart",true)
		end
	end
end
local function vehicles(props:Instance?)
	if not props then return end
	local tags=game:GetService("CollectionService")
	local function mount(bike:Instance)
		if not bike:IsA("Model") or bike:FindFirstChild("Nightshift_Vehicle") then return end
		local source=props:FindFirstChild("Nightshift_Vehicle")
		if not source or not source:IsA("Model") then return end
		local skin=source:Clone()
		local box=skin:GetExtentsSize()
		skin:ScaleTo(skin:GetScale()*rules.BikeLength/math.max(box.X,box.Z))
		local center,dimensions=skin:GetBoundingBox()
		skin:PivotTo(bike:GetPivot()*C.new(0,dimensions.Y/2,0)*center:ToObjectSpace(skin:GetPivot()))
		for _,part in skin:GetDescendants() do
			if part:IsA("BasePart") then
				part.Anchored=true
				part.CanTouch,part.CanCollide,part.CanQuery=false,false,false
			elseif part:IsA("LuaSourceContainer") or part:IsA("Constraint") then part:Destroy() end
		end
		for _,part in bike:GetChildren() do
			if part:IsA("BasePart") and not part.Name:match("^Light") then part.Transparency=1 end
		end
		skin:SetAttribute("ArtSource","Nightshift_Vehicle")
		skin.Parent=bike
	end
	tags:GetInstanceAddedSignal("BlacklineBike"):Connect(mount)
	for _,m in tags:GetTagged("BlacklineBike") do mount(m) end
end
local function place(group:Folder,source:Instance?,name:string,pos:Vector3,yaw:number,span:number)
	local template=source and source:FindFirstChild(name)
	if not template or not template:IsA("Model") then return end
	local model=template:Clone()
	for _,v in model:GetDescendants() do
		if v:IsA("BasePart") then
			v.Anchored=true
			v.CanCollide,v.CanTouch,v.CanQuery=false,false,false
		elseif v:IsA("LuaSourceContainer") or v:IsA("ProximityPrompt") or v:IsA("ClickDetector") or v:IsA("Sound") or v:IsA("LayerCollector") then
			v:Destroy()
		end
	end
	local size=model:GetExtentsSize()
	local max=math.max(size.X,size.Y,size.Z)
	if max<=0 then model:Destroy() return end
	model:ScaleTo(model:GetScale()*span/max)
	local cf,dim=model:GetBoundingBox()
	model:PivotTo(C.new(pos+V(0,dim.Y/2,0))*C.Angles(0,math.rad(yaw),0)*cf:ToObjectSpace(model:GetPivot()))
	model:SetAttribute("ArtSource",name)
	model.Parent=group
	wire(model,name)
end
function Dressing.init() end
function Dressing.start()
	local library=RS:FindFirstChild("BlacklineModels")
	local assets=RS:FindFirstChild("BlacklineAssets")
	if not library then return end
	local kit=library:FindFirstChild("MonasteryKit")
	local props=library:FindFirstChild("HQ_Gadgets_Vehicles_Plants")
	local creatures=library:FindFirstChild("Creatures")
	vehicles(props)
	local storage=game.ServerStorage:WaitForChild("CrosswireArenas")
	local function arena(id:string)
		return storage:FindFirstChild(id) or workspace:FindFirstChild(id)
	end
	local port=arena("Breakwater")
	if port and not port:FindFirstChild("IslandArt") then
		local g=layer(port)
		local ground=port:FindFirstChild("Gameplay")
		if ground then
			for _,part in ground:GetChildren() do
				if part:IsA("BasePart") and part.Name=="Limit" and part.Position.Z>110 then
					part.CFrame+=V(0,0,41)
				end
			end
		end
		for _,side in {-1,1} do
			wall(g,V(side*151,12,135),V(2,80,42),true)
			wall(g,V(side*94,-1,117),V(12,2,14))
		end
		for i,id in {"B01_Facade","B01_Facade_Assembled"} do
			local x=if i==1 then -94 else 94
			wall(g,V(x,-4,137),V(50,8,32))
			place(g,props,id,V(x,0,137),0,42)
		end
		-- Equipment laid out on workbenches inside both freight sheds.
		local gadgets=assets and assets:FindFirstChild("Gadgets")
		for side=-1,1,2 do
			local x=74*side
			base(g,V(x,1.55,-42),V(16,2.5,3),slate)
			base(g,V(x,2.78,-40.49),V(16,.08,.05),teal,true)
			local ids=if side<0 then {"WarpGrapple","Gadget_SmartReconGoggles","Gadget_C","recon_drone","field_medkit"}
				else {"KineticBarrier","Gadget_D","Gadget_CharmSignalTag","ghost_module","decoy_projector"}
			for i,id in ids do
				place(g,if i<4 then props else gadgets,id,V(x+(i-3)*3,2.8,-42),165,2.3)
			end
		end
	end
	local ash=arena("Ashwater")
	if ash and not ash:FindFirstChild("IslandArt") then
		local g=layer(ash)
		place(g,props,"ChoirMoss",V(-6395,6,133),12,6)
		place(g,props,"CinderOrchid",V(-6387,6,132),-30,5)
	end
	local abbey=arena("Monastery")
	if abbey and kit and not abbey:FindFirstChild("IslandArt") then
		local g=layer(abbey)
		-- A second cloister garden beyond the playable north wall.
		base(g,V(0,-7,115),V(234,14,66),Color3.fromRGB(88,93,85))
		place(g,kit,"MN_Kit_All",V(-73,0,115),0,50)
		local function mn(id:string,x:number,y:number,z:number,span:number,yaw:number?)
			place(g,kit,"MN_"..id,V(x,y,z),yaw or 0,span)
		end
		mn("Greenhouse_CornerPier",46,0,104,14)
		mn("Greenhouse_GlassBay",51,0,104,11)
		mn("Greenhouse_DoorBay_Wide",63,0,104,16)
		mn("Greenhouse_GlassBay_Half",73,0,104,11)
		mn("Greenhouse_DoorBay",79,0,104,14)
		mn("Greenhouse_GableBay",65,13,104,42)
		mn("Greenhouse_RoofBay",51,13,125,44)
		mn("Greenhouse_RoofBay_Half",57,13,125,44)
		mn("RoseWindow",0,0,122,28)
		mn("Buttress",-9,0,121,12)
		mn("Wall_Plain",-14,0,122,12)
		mn("Wall_Plain_Upper",-14,12,122,12)
		mn("Wall_Plain_Cap",-14,24,122,8)
		mn("Wall_Plain_B",13,0,122,12)
		mn("Wall_Crenel",13,12,122,8)
		mn("Wall_Arch",21,0,122,12)
		mn("Wall_Plain_Fill",29,0,122,8)
		mn("Arcade_Bay",-22,0,120,12)
		mn("Pillar_Gothic",9,0,120,12)
		mn("Stair_Ramp",33,0,104,32)
		mn("Banner",-14,11,121,7)
		mn("Lamp_Wall",13,7,121,3)
		mn("Ivy_Drape",-14,0,121,12)
		mn("KneeWall",-34,0,93,8)
		mn("KneeWall_Half",-40,0,93,4)
		mn("Obelisk",-28,0,96,14)
		mn("Column_Broken",24,0,95,8)
		mn("Fountain",0,0,99,13)
		mn("Well",65,0,94,7)
		mn("Planter",-12,0,91,8)
		mn("Cart",86,0,91,8)
		mn("Barrel",80,0,91,3)
		mn("Crate",91,0,91,4)
		extend(abbey,g)
	end
	local hq=workspace:WaitForChild("BlacklineHQ",30)
	if not hq or hq:FindFirstChild("IslandArt") then return end
	local g=layer(hq)
	place(g,props,"Nightshift_RiderArmor",V(26,600,-36),165,4)
	local armor=g:FindFirstChild("Nightshift_RiderArmor")
	if armor and armor:IsA("Model") then prompt(armor,"Nightshift","Riding guide","Ride") end
	-- Reuse the existing table, rack, lockers, kiosk and supply crate.
	for _,id in {"command_table","armory_rack","locker_bank","supply_kiosk","supply_crate"} do
		local model=hq:FindFirstChild(id,true)
		if model then model:SetAttribute("ArtSource",id) end
	end
	place(g,assets and assets:FindFirstChild("HQ"),"credit_chip",V(-46.8,606.48,-24),90,1.4)
	for i,id in {"HQ_InspectionBay","HQ_CraftStation","HQ_MissionBoard","HQ_EmberIsland","HQ_TrophyGallery","HQ_TrainingGate"} do
		local side=if i<=3 then -1 else 1
		place(g,props,id,V((i-1)%3*13-13,600,side*36),if side<0 then 180 else 0,9)
	end
	for i,id in {"Aerie_Perch","Aerie_Movement_A","Aerie_Movement_B","Buoy_A","Buoy_Refined","Buoy_B",
		"Brineback_A","Brineback_Refined","Brineback_B","Cairn_Original","Cairn_Refined","Cairn_Jaw"} do
		local side=if i<=6 then -1 else 1
		local x=side*39
		local z=(i-1)%6*6-12
		base(g,V(x,601,z),V(4,2,4),slate)
		base(g,V(x,602,z),V(4.1,.08,4.1),teal,true)
		place(g,creatures,id,V(x,602.04,z),side*90,3.6)
	end
end
return Dressing
