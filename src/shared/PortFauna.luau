--!strict
-- Temporary models. Imported variants use the same names and a -Z forward pivot at body centre.
local V,C,R = Vector3.new,CFrame.new,CFrame.Angles
local Fauna = {}
function Fauna.create(id:string, library:Instance?): Model
	local template = if library then library:FindFirstChild(id) else nil
	if template and template:IsA("Model") then
		local copy=template:Clone()
		for _,obj in copy:GetDescendants() do
			if obj:IsA("LuaSourceContainer") or obj:IsA("ProximityPrompt") then obj:Destroy()
			elseif obj:IsA("BasePart") then
				obj.Anchored=true
				obj.CanCollide=false
				obj.CanTouch=false
				obj.CanQuery=false
			end
		end
		-- [Creator] D21b: restore glowing eyes on imported templates (EyeRestore is idempotent).
		local util = (script.Parent :: any):FindFirstChild("Util")
		local eyes = if util then util:FindFirstChild("EyeRestore") else nil
		if eyes and eyes:IsA("ModuleScript") then
			(require(eyes) :: any).apply(copy, nil, id)
		end
		if copy.PrimaryPart then return copy end
		copy:Destroy()
	end
	local m=Instance.new("Model")
	m.Name=id
	local function block(name:string, size:Vector3, cf:CFrame, hex:string, glow:boolean?):Part
		local p=Instance.new("Part")
		p.Name,p.Size,p.CFrame=name,size,cf
		p.Color=Color3.fromHex(hex)
		p.Material=if glow then Enum.Material.Neon else Enum.Material.SmoothPlastic
		p.Anchored,p.CanCollide,p.CanTouch,p.CanQuery=true,false,false,false
		p.Parent=m
		return p
	end
	local dark,light,orange,cyan="343947","F4E5BE","D5792B","4BFFDC"
	local eagle,bot,frog=id=="Aerie",id=="Buoy",id=="Brineback"
	local coat=if eagle then "78432A" elseif bot then orange elseif frog then "63755C" else "595965"
	local size=if eagle then V(1.3,1.2,2.7) elseif frog then V(4.2,2.4,4) else V(2,1.7,3)
	m.PrimaryPart=block("Body",size,C(),coat)
	if eagle then
		block("Crown",V(1.15,1.2,1.35),C(0,.48,-1.38),light)
		block("Beak",V(.55,.4,.8),C(0,.4,-2.22)*R(-.25,0,0),orange)
		block("Tail",V(1.5,.25,1.55),C(0,0,1.66),light)
		for _,k in {-1,1} do
			block("Eye",V(.1,.2,.2),C(.57*k,.65,-1.7),dark)
			local wing=block("Wing"..k,V(3.8,.25,1.72),C(k*2.4,.1,0),"A56932")
			wing.PivotOffset=C(-k*1.9,0,0)
			for i=1,3 do
				block("Plume"..k.."_"..i,V(1.9,.19,.47),C(k*4.35,.1,(i-2)*.55)*R(0,-k*(i-2)*.16,0),dark)
			end
		end
	else
		local y=if frog then .45 elseif bot then .55 else 1.25
		block("Head",if frog then V(3.6,1.5,1.5) else V(1.6,1.35,1.55),C(0,y,-1.6),if bot then orange elseif frog then coat else light)
		if bot then
			block("Visor",V(1.4,1,.3),C(0,y,-2.4),dark)
			block("Scanner",V(.8,.65,.2),C(0,y,-2.6),cyan,true)
			block("Pack",V(1.8,.5,1.8),C(0,.98,.4),dark)
		end
		for _,k in {-1,1} do
			for _,j in {-1,1} do
				local h=if frog then 1.5 elseif bot then 1.75 else 2.1
				local leg=block("Leg"..k.."_"..j,V(if frog then 1.25 else .52,h,.77),C(k*size.X*.47,-h/2,j*1.02),dark)
				leg.PivotOffset=C(0,h/2,0)
			end
			if not bot then
				block("Eye",V(.27,.25,.2),C(k*(if frog then 1.35 else .5),y+.25,-2.39),if frog then cyan else "BC7CFF",true)
			end
			if frog then
				block("Crystal",V(.78,1.55,.72),C(k*.82,1.45,.45)*R(.3,0,-k*.35),cyan,true)
			elseif not bot then
				block("Antler",V(.26,2.3,.26),C(k*.95,2.58,-1.38)*R(.28,0,-k*.38),light)
				block("Tine",V(.2,1,.2),C(k*1.55,2.94,-1.34)*R(0,0,-k*.95),light)
			end
		end
	end
	return m
end
return Fauna
