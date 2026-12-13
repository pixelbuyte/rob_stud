--!strict
-- Visual layers travel with their parent arena. Do not activate imported scripts or physics.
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
end
function Dressing.init() end
function Dressing.start()
	local library=RS:FindFirstChild("BlacklineModels")
	local assets=RS:FindFirstChild("BlacklineAssets")
	if not library then return end
	local kit=library:FindFirstChild("MonasteryKit")
	local props=library:FindFirstChild("HQ_Gadgets_Vehicles_Plants")
	local creatures=library:FindFirstChild("Creatures")
	local storage=game.ServerStorage:WaitForChild("CrosswireArenas")
	local function arena(id:string)
		return storage:FindFirstChild(id) or workspace:FindFirstChild(id)
	end
	local port=arena("Breakwater")
	if port and not port:FindFirstChild("IslandArt") then
		local g=layer(port)
		place(g,props,"Nightshift_Vehicle",V(103,0,12),-28,10)
		place(g,props,"Nightshift_RiderArmor",V(108,0,14),-30,4)
		for i,id in {"B01_Facade","B01_Facade_Assembled"} do
			local x=if i==1 then -94 else 94
			base(g,V(x,-4,137),V(50,8,32),slate)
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
	end
	local hq=workspace:WaitForChild("BlacklineHQ",30)
	if not hq or hq:FindFirstChild("IslandArt") then return end
	local g=layer(hq)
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
