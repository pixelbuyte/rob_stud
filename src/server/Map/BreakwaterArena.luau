--!strict
-- Breakwater: a tidal freight port. All scenery travels with the arena during rotation.
local Arena = {}
-- Only touch the active arena, and restore the prior cells on rotation.
local backup: TerrainRegion? = nil
local low = Vector3int16.new(-80,-6,-64)
function Arena.water(enabled: boolean)
	local t = workspace.Terrain
	if enabled and not backup then
		backup = t:CopyRegion(Region3int16.new(low, Vector3int16.new(79,5,63)))
		t:FillBlock(CFrame.new(0,-12,0),Vector3.new(640,24,512),Enum.Material.Air)
		t:FillBlock(CFrame.new(0,12,0),Vector3.new(640,24,512),Enum.Material.Air)
		for _,box in {{0,160,640,192},{0,-180,640,152},{-236,-20,168,168},{236,-20,168,168}} do
			t:FillBlock(CFrame.new(box[1],-14,box[2]),Vector3.new(box[3],20,box[4]),Enum.Material.Water)
		end
	elseif not enabled and backup then
		t:PasteRegion(backup,low,true)
		backup:Destroy()
		backup=nil
	end
end

function Arena.build(parent: Instance, config: any): Model
	local m = Instance.new("Model")
	m.Name = "Breakwater"
	m:SetAttribute("Mode", "TDM")
	m:SetAttribute("DisplayName", "BREAKWATER")
	m:SetAttribute("MapId", "breakwater")
	local function group(name: string)
		local f = Instance.new("Folder")
		f.Name, f.Parent = name, m
		return f
	end
	local ground, art, starts = group("Gameplay"), group("Cosmetic"), group("Spawns")
	local V, C, R, M = Vector3.new, CFrame.new, CFrame.Angles, Enum.Material
	local iron, cream, brick, stone, moss, sea, wood, gold, glass = "33434A","E3D8B9","994F38","747877","616D47","266674","886244","FAB642","193743"
	local function part(name: string, size: Vector3, cf: CFrame, color: string, mat: Enum.Material, decor: boolean?): Part
		local p = Instance.new("Part")
		p.Name, p.Size, p.CFrame = name, size, cf
		p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch = true, not decor, not decor, false
		p.Color, p.Material = Color3.fromHex(color), mat
		p.Parent = if decor then art else ground
		return p
	end
	-- Dry service tunnel with opposing stairwells on the inland side.
	part("NorthBank",V(300,18,32),C(0,-9,-88),stone,M.Concrete)
	part("Quay",V(300,18,120),C(0,-9,4),stone,M.Concrete)
	part("TunnelFloor",V(300,3,16),C(0,-15.5,-64),stone,M.Concrete)
	part("TunnelRoof",V(176,2,16),C(0,-1,-64),stone,M.Concrete)
	for _,side in {-1,1} do
		part("EndCap",V(36,16,16),C(side*132,-8,-64),stone,M.Concrete)
		for n=1,14 do
			part("Stair",V(2,15-n,16),C(side*(115-2*n),-14+(15-n)/2,-64),stone,M.Concrete)
		end
	end
	for x=-80,80,20 do
		local strip=part("GuideLight",V(5,.2,1),C(x,-2.2,-64),gold,M.Neon,true)
		local light=Instance.new("PointLight")
		light.Range,light.Brightness,light.Color,light.Parent=17,1.4,strip.Color,strip
	end
	part("ChannelBed",V(300,3,56),C(0,-21.5,92),sea,M.Slate)
	part("Pier",V(300,2,14),C(0,-1,105),wood,M.WoodPlanks)
	for x=-120,120,60 do
		part("Gangway",V(16,2,36),C(x,-1,81),wood,M.WoodPlanks)
		for _,z in {71,91} do
			part("ShallowsRamp",V(16,1,18),C(x+16,-2.8,z)*R(0,0,-0.30),wood,M.WoodPlanks)
		end
	end
	for x=-144,144,12 do
		part("Pile",V(1.6,8,1.6),C(x,-2,110),wood,M.Wood)
		part("Lane",V(6,.08,.5),C(x,.04,32),cream,M.SmoothPlastic,true)
	end
	for _,side in {-1,1} do
		for _,cf in {C(151*side,12,0),C(0,12,side*109+4)*R(0,math.pi/2,0)} do
			part("Limit",V(2,80,310),cf,stone,M.SmoothPlastic).Transparency=1
		end
		local team = if side<0 then "Teal" else "Amber"
		local color = if side<0 then "308A94" else "DC8438"
		for i=1,4 do
			local s=Instance.new("SpawnLocation")
			s.Name=team.."Spawn"..i
			s.Size=V(5,1,5)
			local pos=V(side*135,.5,i*8-34)
			s.CFrame=CFrame.lookAt(pos,pos-V(side,0,0))
			s.TeamColor=BrickColor.new(config.Teams[team].BrickColor)
			s.Anchored,s.Neutral,s.Duration=true,false,config.Match.SpawnShieldSeconds
			s.Color,s.Parent=Color3.fromHex(color),starts
		end
		part("SeaWall",V(3,13,55),C(side*148,6,-14),stone,M.Concrete)
		part("Office",V(5,9,24),C(side*115,4.5,-14),color,M.DiamondPlate)
		for _,z in {-30,5} do
			local h=C(side*74,0,z)
			part("Slab",V(40,.6,32),h,stone,M.Concrete)
			for _,k in {-1,1} do
				for _,j in {-1,1} do
					part("Bay",V(1,15,10),h*C(k*19,7.5,j*11),brick,M.Brick)
					part("Facade",V(13,15,1),h*C(j*13,7.5,k*15),brick,M.Brick)
					part("Window",V(10,4,.3),h*C(j*13,10,k*15.6),glass,M.Glass,true)
					for n=-1,1 do
						part("Mullion",V(.25,4,.2),h*C(j*13+n*3,10,k*15.85),cream,M.Metal,true)
					end
				end
				part("Lintel",V(38,4,1),h*C(0,13,k*15),color,M.Metal)
				part("Roof",V(42,1,18),h*C(0,17,k*8)*R(k*.24,0,0),iron,M.Metal)
				part("Truss",V(1,4,32),h*C(k*19,14,0),iron,M.Metal)
			end
			part("Freight",V(7,5,6),h*C(8,2.8,6),wood,M.WoodPlanks)
			part("Pendant",V(7,.3,1),h*C(0,13,0),cream,M.Neon,true)
		end
		for i=0,10 do
			local h=9+7*math.sin(i*1.8)
			part("Ridge",V(23,h*2,28),C(side*(i*14+4),-3,-99)*R(.38,i*.32,.18),moss,M.Grass)
			part("Cliff",V(32,h*3,44),C(side*(i*15+4),0,-126)*R(.2,i*.5,.3),stone,M.Rock)
		end
		for _,z in {-52,49} do
			for i=1,3 do
				local cf=C(side*(i*32-12),4,z)*R(0,i*.13,0)
				part("Container",V(19,8,8),cf,if i==2 then brick else color,M.Metal)
				for n=-8,8,2 do
					part("Rib",V(.3,7.8,8.3),cf*C(n,0,0),iron,M.Metal,true)
				end
			end
		end
		for _,x in {30,90} do
			local b=C(x*side,-2,81)*R(0,if side<0 then math.pi else 0,0)
			part("Hull",V(27,4,10),b,iron,M.Metal)
			part("Deck",V(26,.4,10),b*C(0,2,0),wood,M.WoodPlanks)
			part("Wheelhouse",V(8,6,8),b*C(-5,5,0),cream,M.Metal)
			part("BridgeGlass",V(8.2,2,8.2),b*C(-5,6,0),glass,M.Glass,true)
			part("Visor",V(10,.5,9),b*C(-5,8,0),brick,M.Metal)
			part("Mast",V(.45,6,.45),b*C(-5,11,0),gold,M.Metal,true)
		end
		local a=C(124*side,5,40)*R(0,side*.6,0)
		part("Cabin",V(9,8,16),a,iron,M.Metal)
		part("Cockpit",V(8,6,6),a*C(0,0,-8)*R(-.28,0,0),glass,M.Glass).Shape=Enum.PartType.Ball
		part("Tail",V(2,2,17),a*C(0,1,14)*R(-.14,0,0),moss,M.Metal)
		part("Fin",V(1,7,3),a*C(0,4,21)*R(.26,0,0),gold,M.Metal)
		part("Hub",V(1,3,1),a*C(0,5,0),iron,M.Metal)
		for _,k in {-1,1} do
			part("Rotor",V(35,.25,1),a*C(0,6.5,0)*R(0,k*.785,0),iron,M.Metal,true)
			part("Skid",V(.7,.7,16),a*C(k*4,-4.65,0),iron,M.Metal)
			part("Port",V(.2,3,10),a*C(k*4.55,1,-1),glass,M.Glass,true)
		end
	end
	for _,k in {-1,1} do
		part("Tower",V(5,37,5),C(k*13,18,0),gold,M.Metal)
		part("Stripe",V(5.2,3,5.2),C(k*13,6,0),iron,M.Metal,true)
	end
	part("Crane",V(78,4,5),C(0,37,0),gold,M.Metal)
	part("Cab",V(9,7,8),C(14,31,0),iron,M.Metal)
	for _,x in {-4,4} do
		part("Cable",V(.3,18,.3),C(x,26,0),iron,M.Metal,true)
	end
	part("SuspendedCargo",V(16,7,8),C(0,14,0),brick,M.Metal)
	local view=part("SpectatorView",V(1,1,1),CFrame.lookAt(V(165,132,190),V(0,0,0)),iron,M.Metal,true)
	view.Transparency=1
	view.Parent=m
	m.Parent=parent
	return m
end
return Arena
