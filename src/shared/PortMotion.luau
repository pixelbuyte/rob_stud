--!strict
local cfg = require(script.Parent.PortWildlife)
local Motion = {}
function Motion.sample(id:string, t:number): (CFrame,number,boolean)
	if id=="Aerie" then
		local u=math.clamp((t%(cfg.FlightSeconds+cfg.RestSeconds)-cfg.RestSeconds)/cfg.FlightSeconds,0,1)
		local a=u*math.pi*2
		local p=cfg.Perch+Vector3.new(cfg.Span*(1-math.cos(a)),cfg.Height*math.sin(a/2)^2,math.sin(a)*cfg.Orbit)
		return CFrame.lookAt(p,p+Vector3.new(cfg.Span*math.sin(a),0,cfg.Orbit*math.cos(a))),if u>0 then math.sin(t*cfg.FlapRate)*cfg.FlapAngle else 0,u==0
	end
	local path=cfg.Patrol[id]
	local a=t*2*math.pi/path.seconds
	local y=if id=="Brineback" then cfg.Hop*math.abs(math.sin(a*cfg.Hops)) else 0
	local p=path.origin+Vector3.new(math.sin(a)*path.range,y,math.cos(a)*2)
	return CFrame.lookAt(p,p+Vector3.new(math.cos(a)*path.range,0,-math.sin(a)*2)),math.sin(t*cfg.FlapRate)*cfg.Stride,false
end

function Motion.climb(start:Vector3, elapsed:number): (CFrame, boolean)
	local t=math.clamp(elapsed/cfg.ClimbTime,0,1)
	local foot=cfg.RopeFoot+Vector3.new(0,1.75,0)
	local top=cfg.RopeTop+Vector3.new(0,1.75,-3)
	local p=if t<.6 then start:Lerp(foot,t/.6) else foot:Lerp(top,(t-.6)/.4)
	p+=Vector3.new(0,math.sin(t*math.pi*2)^2*2,0)
	return CFrame.new(p),t>=1
end
function Motion.animate(m:Model, cf:CFrame, angle:number)
	m:PivotTo(cf)
	for _,k in {-1,1} do
		local wing=m:FindFirstChild("Wing"..k)
		if wing and wing:IsA("BasePart") then
			local joint=cf*CFrame.new(k*0.5,.1,0)*CFrame.Angles(0,0,k*angle)
			wing:PivotTo(joint)
			for i=1,3 do
				local feather=m:FindFirstChild("Plume"..k.."_"..i)
				if feather and feather:IsA("BasePart") then
					feather.CFrame=joint*CFrame.new(k*3.85,0,(i-2)*.55)*CFrame.Angles(0,-k*(i-2)*.16,0)
				end
			end
		else
			for _,j in {-1,1} do
				local leg=m:FindFirstChild("Leg"..k.."_"..j)
				if leg and leg:IsA("BasePart") and m.PrimaryPart then
					leg:PivotTo(cf*CFrame.new(k*m.PrimaryPart.Size.X*.47,0,j*1.02)*CFrame.Angles(k*j*angle,0,0))
				end
			end
		end
	end
end
return Motion
