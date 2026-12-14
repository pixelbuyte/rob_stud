--!strict
-- Update the private Skyfall viewport in the local Career build.
return function(cl, _sh, _sv, _put, replace)
	local stage = cl.UI.SkyStage
	local reveal = cl.UI.CompanionReveal
	-- A paired lid splits at the crest. Keep both halves attached to the case pivots.
	replace(stage,"local chest = {}",[[local chest = {}
	local trim = if id=="Aerie" then gold elseif id=="Cairn" then rgb(220,197,235)
		elseif id=="Buoy" then rgb(202,126,69) else silver
	local enamel = if id=="Aerie" then rgb(15,92,80) elseif id=="Cairn" then rgb(83,32,131)
		elseif id=="Buoy" then rgb(73,44,27) else rgb(22,80,173)
	local jewels = {}]])
	replace(stage,'rgb(61, 83, 117), C(x, 1.04, 0), m)', 'enamel, C(x, 1.04, 0), m)')
	replace(stage,"chest[i] = m", [[local function metal(name,size,cf)
			local p=part(name,size,trim,cf,m)
			p.Material=Enum.Material.Metal
			return p
		end
		part("Enamel",V(1.96,.34,2.73),enamel,C(x,2.1,0),m)
		for _,z in {-1,1} do
			metal("Lip",V(1.98,.14,.13),C(x,1.65,z*1.44))
			metal("Sill",V(1.98,.13,.12),C(x,.35,z*1.44))
			for _,u in {.33,1.64} do
				metal("Strap",V(.24,1.96,.16),C(i*u,1.12,z*1.46))
				metal("Corner",V(.24,.56,.17),C(i*u,2.12,z*1.30)*A(-z*pi/4,0,0))
				metal("Rivet",V(.1,.1,.08),C(i*u,.55,z*1.56)).Shape=Enum.PartType.Ball
			end
		end
		for _,u in {.33,1.64} do metal("Rib",V(.24,.17,2.32),C(i*u,2.31,0)) end
		for k=0,2 do
			metal("Crest",V(.96-k*.16,.125,.12),C(i*(.88-k*.1),1.32-k*.18,1.6)*A(0,0,i*.52))
		end
		metal("Clasp",V(.51,.51,.18),C(i*.36,1.23,1.64)*A(0,0,pi/4))
		local gem=part("Jewel",V(.34,.34,.2),accent,C(i*.36,1.23,1.68)*A(0,0,pi/4),m)
		gem.Material=Enum.Material.Neon
		jewels[i]=gem
		chest[i] = m]])
	replace(stage,"local open = ease(t, 0.45, 1.08)",[[local open = ease(t, 0.45, 1.08)
			jewels[i].Color=accent:Lerp(Color3.new(1,1,1),math.sin(pi*ease(t,.12,.72))^2)]])
	-- AerieStorm and CairnDusk have different baked clips than their partners.
	replace(stage, 'Rig.pose(m, clip, clock)', [[if not Rig.pose(m, clip, math.max(0, clock)) then
				if m == bird or (m == hero and id == "Aerie") then
					if not Rig.pose(m, "Aerie_CarryLoop", clock) then
						Rig.pose(m, "aerie_flight_loop", clock)
					end
				elseif m == wolf or (m == hero and id == "Cairn") then
					Rig.pose(m, "Cairn_FaceOff", clock)
				end
			end]])
	replace(stage, 's - 2.72,', 'if s < 1.6 then s elseif s < 2.72 then s - 1.6 else s - 2.72,')
	replace(stage, 's - 1.85\n', 'if s < 1.85 then s elseif s < 3.1 then s - 1.85 else s - 3.1\n')
	replace(stage, 'local function draw(t: number)', [[-- Preallocate one small pool per film. All parts stay in this viewport.
	local effects: {Part} = {}
	local count = if scene == "Rings" then 16 elseif scene == "Survey" then 2 else 12
	for i = 1, count do
		local color = if scene == "Relay" and lava then rgb(255,135,46)
			elseif scene == "Rings" then gold
			elseif scene == "Survey" then cyan
			else accent:Lerp(silver, (i % 3) * .22)
		local p = part("Signature", V(.1,.1,.1), color, C())
		p.Material = Enum.Material.Neon
		p.Transparency = 1
		effects[i] = p
	end
	local function strand(p: Part, a: Vector3, b: Vector3, width: number, alpha: number)
		local length = (b-a).Magnitude
		if length < .01 then return end
		p.Size = V(width, width, length)
		p.CFrame = CFrame.lookAt((a+b)*.5,b)
		p.Transparency = alpha
	end
	local function signature(s: number, hit: number, center: Vector3)
		for _,p in effects do p.Transparency = 1 end
		if s < 0 or s >= 5.2 then return end
		if scene == "Rings" then
			if s <= 3.95 or s >= 4.72 then return end
			local u = step(s,3.95,4.72)
			for side = 0,1 do
				local x = if side == 0 then -2.38 else 2.38
				local prev = V(x,.15,0)
				for k = 1,8 do
					local a = k*2.4 + 12*u + side*pi
					local point = V(x+math.cos(a)*.92,k*1.24,math.sin(a)*.92)
					strand(effects[side*8+k], prev, point, .075, .12+.86*u*u)
					prev = point
				end
			end
		elseif scene == "Survey" then
			for i,p in effects do
				local side = if i==1 then -1 else 1
				local h = 1.45+math.sin(s*4)
				strand(p,V(0,2.8,.35),V(side*4.4,h,-.5),.055,.25+.45*math.sin(s*2+side)^2)
			end
		elseif hit >= 0 and hit < 1.24 then
			for i,p in effects do
				local a = i*2*pi/count
				local u = step(hit,0,.76+(i%4)*.16)
				local r = .7+u*3
				local height = math.sin(u*pi)
				if scene == "Surge" then
					r = 2.6+u*2.2
					p.Size = V(.5, .05+(2.5+i%3)*height,.5)
					p.CFrame = C(center)*A(0,a,0)*C(0,p.Size.Y*.38,r)*A(.32,.75,0)
				else
					p.Size = V(.08,.28+height*.47,.09)
					p.CFrame = C(center)*A(0,a,0)*C(0,(1.4+i%4)*height,r)*A(1.9*u,.2,a)
				end
				p.Transparency = .08+.92*u*u
			end
		end
	end
	local function draw(t: number)]])
	replace(stage, 'hide(hero)', [[signature(s,hit,center)
		hide(hero)]])
	replace(stage, 'local x = -5.7 +', 'local bound = math.sin(pi*step(s,.1,.62)) + math.sin(pi*step(s,.79,1.34))\n\t\t\t\tlocal x = -5.7 +')
	replace(stage, 'x,\n\t\t\t\t\t2.47,', 'x,\n\t\t\t\t\t2.47 + .42*bound,')
	replace(stage, 'if s < 1.62 then s else s - 1.62\n', 'if s < 1.62 then s else s - 1.62,\n\t\t\t\t\t.13*bound - .16*math.sin(pi*step(s,2.05,2.32))\n')
	replace(stage, 'local hop = if id == "Buoy" then 0 else 2.6 * math.sin(pi * step(s, 0.74, 2.3))', [[local leap = step(s, .74, 2.3)
			local hop = if id == "Buoy" then .065*math.sin(s*5) else 10.4 * leap * (1-leap)]])
	replace(stage, 'show(hero, 0, 2.45 + hop, 0, yaw, if id == "Buoy" then "HeadScan" else "ShellSlam", s)', [[local survey = id=="Buoy"
			local clip = if survey then (if s < .66 then "buoy_walk_loop" else "HeadScan")
				elseif s < .74 then "Idle" elseif s < 2.3 then "brineback_hop" elseif s < 3.5 then "ShellSlam" else "Idle"
			local clock = if survey then (if s < .66 then s else s-.66)
				elseif s < .74 then s elseif s < 2.3 then s-.74 else s-2.3
			show(hero, 0, 2.47+hop, if survey then -2+2*ease(s,0,.66) else 0,
				if survey then pi+.62*math.sin(s*2.3) else yaw, clip,clock,
				if survey then 0 else .24*math.sin(2*pi*leap))]])
	-- Keep the two performers in frame on narrow screens.
	replace(stage,'cam.FieldOfView = fov - (if hit >= 0 then 2 * (1 - pulse) else 0)',[[local view = vp.AbsoluteSize
		local aspect = view.X/math.max(1,view.Y)
		local fit = math.max(1, (if s >= 0 and s < 5.2 then 1.52 else 1.08)/math.max(.4,aspect))
		eye = target + (eye-target)*fit
		cam.FieldOfView = fov - (if hit >= 0 then 2 * (1 - pulse) else 0)]])
	-- Reduced motion uses a static final portrait, including the progress ribbon.
	replace(reveal,'line.Size = UDim2.new(t / len, 0, 0, 4)', 'line.Size = UDim2.new(if reduced then 1 else t / len, 0, 0, 4)')
	replace(reveal,'if not reduced or t == dt then','if not reduced or t == 0 then')
	replace(reveal,'local details = text(data, "Skills", stats, 86, 14, white)',[[local details = text(data, "Skills", stats, 86, 14, white)
	details.TextScaled=true
	Kit.new("UITextSizeConstraint",{MaxTextSize=14,MinTextSize=9},details)]])
end
