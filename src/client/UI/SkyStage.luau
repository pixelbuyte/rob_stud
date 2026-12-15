--!strict
-- A private film set in a ViewportFrame. The doubles and scenery never enter Workspace.
local Art = require(script.Parent.StoreArt)
local Rig = require(script.Parent.CompanionRig)
local Fauna = require(game.ReplicatedStorage.CrosswireShared.PortFauna)
local Stage = {}
local C, V, A = CFrame.new, Vector3.new, CFrame.Angles
local rgb = Color3.fromRGB
local pi = math.pi
local cyan = rgb(68, 239, 255)
local gold = rgb(255, 194, 82)
local silver = rgb(214, 239, 255)
local violet = rgb(201, 131, 255)
local dark = rgb(17, 28, 54)
local function step(t: number, a: number, b: number): number
	return math.clamp((t - a) / (b - a), 0, 1)
end
local function ease(t: number, a: number, b: number): number
	local x = step(t, a, b)
	return x * x * (3 - 2 * x)
end
function Stage.build(vp: ViewportFrame, id: string, look: string, scene: string, lava: boolean)
	local world = Instance.new("WorldModel")
	world.Parent = vp
	local cam = Instance.new("Camera")
	cam.Parent = vp
	vp.CurrentCamera = cam
	local random = Random.new(832)
	local function part(name: string, size: Vector3, color: Color3, cf: CFrame, container: Instance?): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Anchored = true
		p.CanCollide = false
		p.CastShadow = false
		p.Size = size
		p.Color = color
		p.CFrame = cf
		p.Material = Enum.Material.SmoothPlastic
		p.Parent = container or world
		return p
	end
	local function disc(y: number, d: number, h: number, c: Color3): Part
		local p = part("Dais", V(h, d, d), c, C(0, y, 0) * A(0, 0, pi / 2))
		p.Shape = Enum.PartType.Cylinder
		return p
	end
	local function ring(n: number, color: Color3)
		local bars = {}
		for i = 1, n do
			bars[i] = part("Arc", V(1, 0.05, 0.08), color, C())
		end
		return function(pos: Vector3, r: number, turn: number, alpha: number)
			for i, p in bars do
				p.Transparency = alpha
				if alpha < 1 then
					p.Size = V(r * 6.21 / n, 0.07, 0.095)
					p.CFrame = C(pos) * A(0, i * 2 * pi / n + turn, 0) * C(0, 0, r)
				end
			end
		end
	end
	local accent = if id == "Cairn"
		then violet
		elseif id == "Brineback" then rgb(83, 255, 165)
		elseif id == "Buoy" then gold
		else cyan
	local clouds = {}
	local illustrated = vp:GetAttribute("Illustrated")==true
	for i = 1, (if illustrated then 0 else 30) do
		local x = random:NextNumber(-48, 48)
		local z = random:NextNumber(-48, -22)
		local y = random:NextNumber(-6, 11)
		local col = rgb(124, 192, 238):Lerp(silver, random:NextNumber() * 0.6)
		local w = random:NextNumber(4, 13)
		local p = part("Cirrus", V(w, random:NextNumber(0.3, 1.7), 4), col, C(x, y, z))
		p.Shape = Enum.PartType.Ball
		p.Transparency = 0.25
		table.insert(clouds, { p, p.CFrame })
	end
	for i = 1, (if illustrated then 0 else 22) do
		local x = (i - 11) * 4 + random:NextNumber(-1, 1)
		local y = random:NextNumber(-11, -6)
		local z = random:NextNumber(-33, -18)
		local col = rgb(48, 93, 161):Lerp(rgb(122, 176, 220), random:NextNumber())
		local cf = C(x, y, z) * A(0, 0.48, 0.76)
		part("Peak", V(12, 12, 8), col, cf)
		part("Snow", V(3, 3, 8.03), silver, cf * C(4.53, 4.53, 0))
	end
	if not illustrated then
	disc(-0.68, 20, 1.12, dark)
	disc(-0.15, 19.94, 0.08, cyan)
	disc(-0.065, 19.98, 0.12, rgb(43, 61, 92))
	disc(0, 9.12, 0.05, accent)
	disc(0.042, 8.94, 0.05, rgb(25, 36, 66))
	end
	local orbit = ring(40, accent)
	local shock = ring(40, cyan)
	local loops = { ring(20, cyan), ring(20, cyan) }
	local beams = {}
	for i = 1, 2 do
		local p = part("Halo", V(0.1, 1, 1), cyan, C())
		p.Shape = Enum.PartType.Cylinder
		beams[i] = p
	end
	local rays = {}
	for i = 1, 34 do
		rays[i] = part("Spark", V(0.05, 0.12, 0.06), if i % 3 == 0 then gold else accent, C())
	end
	local chest = {}
	local trim = if id=="Aerie" then gold elseif id=="Cairn" then rgb(220,197,235)
		elseif id=="Buoy" then rgb(202,126,69) else silver
	local enamel = if id=="Aerie" then rgb(15,92,80) elseif id=="Cairn" then rgb(83,32,131)
		elseif id=="Buoy" then rgb(73,44,27) else rgb(22,80,173)
	local jewels = {}
	for i = -1, 1, 2 do
		local m = Instance.new("Model")
		m.Parent = world
		local x = i * 1
		local body = part("Case", V(1.99, 1.97, 2.75), dark, C(x, 1.05, 0), m)
		m.PrimaryPart = body
		part("Casing", V(2, 1.25, 2.84), enamel, C(x, 1.04, 0), m)
		part("Latch", V(0.11, 2.08, 2.94), accent, C(i * 0.09, 1.04, 0), m)
		part("Brace", V(0.3, 2.08, 2.94), rgb(9, 17, 35), C(i * 1.62, 1.04, 0), m)
		for j = 1, 3 do
			part("Chevron", V(0.115, 0.42, 0.1), cyan, C(i * (0.36 + j * 0.24), 1, 1.44) * A(0, 0, -0.42), m)
		end
		local function metal(name,size,cf)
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
		chest[i] = m
	end
	local function actor()
		local m = Instance.new("Model")
		m.Name = "Training double"
		m.Parent = world
		local body = part("Body", V(0.88, 0.96, 0.48), rgb(180, 72, 56), C(), m)
		m.PrimaryPart = body
		part("ChestPlate",V(.8,.62,.55),rgb(62,71,89),C(0,.09,0),m)
		part("Collar",V(.77,.12,.58),rgb(241,112,44),C(0,.44,0),m)
		part("Belt",V(.92,.16,.52),dark,C(0,-.36,0),m)
		part("Buckle",V(.28,.13,.56),silver,C(0,-.36,0),m)
		part("Badge",V(.32,.13,.58),gold,C(0,.12,0),m)
		part("Helmet", V(0.65, 0.57, 0.63), dark, C(0, 0.82, 0), m)
		part("Visor", V(0.53, 0.18, 0.64), gold, C(0, 0.84, 0), m)
		for i = -1, 1, 2 do
			part("Pad"..i,V(.44,.32,.53),rgb(224,87,41),C(),m)
			part("Glove"..i,V(.37,.29,.43),dark,C(),m)
			part("Boot"..i,V(.41,.3,.54),rgb(46,56,71),C(),m)
			part("Knee"..i,V(.37,.22,.43),rgb(96,104,120),C(),m)
			part("Leg"..i, V(0.39, 0.91, 0.41), dark, C(i * 0.23, -0.93, 0), m)
			part("Arm"..i, V(0.34, 0.92, 0.42), rgb(92, 57, 66), C(i * 0.64, 0, 0) * A(0, 0, i * 0.16), m)
		end
		return m
	end
	local targets = { actor(), actor(), actor() }
	local shadow=disc(.03,4.4,.02,dark)
	shadow.Transparency=.65
	local slash={}
	for i=1,14 do
		slash[i]=part("Wake",V(.1,.1,.1),if i<=7 then gold else violet,C())
		slash[i].Material=Enum.Material.Neon
	end
	local function animal(species: string, skin: string, h: number)
		local model = Art.model(skin)
			or (if species ~= skin then Art.model(species) else nil)
			or Fauna.create(species, nil)
		local size = model:GetExtentsSize()
		model:ScaleTo(model:GetScale() * h / size.Y)
		model.Parent = world
		return model
	end
	local hero = animal(id, look, if id == "Aerie" then 3.45 else 4.8)
	local newWolf=look=="CairnFrost" or look=="CairnVolt"
	local wolf = if id == "Cairn" then animal("Cairn", if newWolf then look else "CairnDusk", 4.8) else nil
	local bird = if id == "Aerie"
			or scene == "Relay"
			or scene == "Perch"
		then animal("Aerie", "AerieStorm", 2.7)
		else nil
	local mate = if scene == "Rivals"
		then animal("Cairn", "Cairn", 4.8)
		elseif id == "Aerie" then animal("Aerie", "Aerie", 2.7)
		else nil
	local crater: Part? = nil
	if lava and scene == "Relay" then
		crater = disc(0.07, 5, 0.09, rgb(255, 91, 25))
		crater.CFrame += V(4, 0, -1)
		for i = 1, 14 do
			part(
				"Basalt",
				V(1.6, 1.4, 1.4),
				rgb(70, 39, 51),
				C(4, 0, -1) * A(0, i * pi / 7, 0) * C(0, 0, 2.8) * A(0.3, 0.2, 0.2)
			)
		end
	end
	local function pose(
		m: Model?,
		x: number,
		y: number,
		z: number,
		angle: number,
		clip: string,
		clock: number,
		tilt: number?
	)
		if m then
			m.Parent = world
			m:PivotTo(C(x, y, z) * A(0, angle, 0) * A(tilt or 0, 0, 0))
			if m==wolf and newWolf then
				clip=if clip=="Cairn_DoubleBite" then "LungeBite" elseif clip=="Cairn_HornToss" then "cairn_lunge" elseif clip=="Cairn_SprintLoop" then "cairn_run_loop" else "Idle"
			end
			if not Rig.pose(m, clip, math.max(0, clock)) then
				if m == bird or (m == hero and id == "Aerie") then
					if not Rig.pose(m, "Aerie_CarryLoop", clock) then
						Rig.pose(m, "aerie_flight_loop", clock)
					end
				elseif m == wolf or (m == hero and id == "Cairn") then
					Rig.pose(m, "Cairn_FaceOff", clock)
				end
			end
		end
	end
	-- Preallocate one small pool per film. All parts stay in this viewport.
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
	local function draw(t: number)
		local used: { [Model]: boolean } = {}
		local function show(
			m: Model?,
			x: number,
			y: number,
			z: number,
			yaw: number,
			clip: string,
			time: number,
			pitch: number?
		)
			if m then
				used[m] = true
				pose(m, x, y, z, yaw, clip, time, pitch)
			end
		end
		local function double(i: number, x: number, y: number, z: number, spin: number?)
			local m = targets[i]
			used[m] = true
			m.Parent = world
			local poseCF=C(x,y,z)*A(0,-.45,spin or 0)
			m:PivotTo(poseCF)
			local flinch=math.min(1,math.abs(spin or 0)*2)
			for _,side in {-1,1} do
				local arm=m["Arm"..side] :: BasePart
				local leg=m["Leg"..side] :: BasePart
				arm.CFrame=poseCF*C(.53*side,.34,0)*A(-.26+flinch*.9,0,side*(.18+flinch*.88))*C(0,-.41,0)
				leg.CFrame=poseCF*C(.23*side,-.48,0)*A(side*flinch*.71,0,side*.06)*C(0,-.455,0)
				m["Pad"..side].CFrame=arm.CFrame*C(0,.31,0)
				m["Glove"..side].CFrame=arm.CFrame*C(0,-.35,0)
				m["Boot"..side].CFrame=leg.CFrame*C(0,-.34,.04)
				m["Knee"..side].CFrame=leg.CFrame*C(0,0,.04)
			end
		end
		local function hide(m: Model?)
			if m and not used[m] then
				m.Parent = nil
			end
		end
		local yaw = pi + 0.52
		local target = V(0, 2.32, 0)
		local eye = V(1, 4.2, 14)
		local fov = 32
		local hit = -1
		local center = V(0, 0.12, 0)
		local s = t - 2.3
		-- Ramp through contact, then catch up before the next musical cue.
		local function hold(at:number)
			local u=(s-at)/.32
			if u>0 and u<1 then s-=.27*u*(1-u)^2 end
		end
		if scene=="Relay" then
			hold(.4) hold(1.066) hold(2.286) hold(4.94)
		elseif scene=="Impact" then hold(3.78)
		elseif scene=="Surge" then hold(2.3)
		elseif scene=="Rivals" then hold(1.85) hold(3.52) end
		local entry = ease(t, 0.51, 1.32)
		shadow.Transparency=if s>=0 and s<5.2 then 1 else .64
		for _,p in slash do p.Transparency=1 end
		for i, m in chest do
			m.Parent = if t < 1.08 then world else nil
			local open = ease(t, 0.45, 1.08)
			jewels[i].Color=accent:Lerp(Color3.new(1,1,1),math.sin(pi*ease(t,.12,.72))^2)
			m:PivotTo(
				C(i * (1 + 6 * open), 1.05 + 1.6 * math.sin(pi * open) - 3 * open, 0) * A(0, open * i, open * i * 0.7)
			)
		end
		for i = 1, 2 do
			beams[i].Transparency = 1
			loops[i](V(0, 0, 0), 1, 0, 1)
		end
		if s < 0 or s >= 5.2 then
			local endShot = s >= 5.2
			local clock = if endShot then s - 5.2 else t - 0.48
			local v = if endShot then ease(clock, 0, 1.8) else entry
			local angle = if endShot then 0.93 - v * 0.82 else -1.17 + v * 1.3
			local radius = if endShot then 16 - v * 3.4 else 10 + v * 4
			target = V(0, if endShot then 2.48 else 1.15 + entry * 1.32, 0)
			eye = V(
				math.sin(angle) * radius,
				if endShot then 4 - v * 1.45 else 4.1 - entry * 1.3,
				math.cos(angle) * radius
			)
			if t > 0.48 then
				local h = if id == "Aerie" then 2.82 + 0.25 * math.sin(clock * 3) else 2.48
				local clip = if id == "Aerie"
					then "aerie_flight_loop"
					elseif id == "Cairn" and look == "CairnDusk" then "Cairn_UnlockRoar"
					elseif id == "Buoy" then "HeadScan"
					else "Idle"
				show(hero, 0, h + (if endShot then 0 else (1 - entry) * 8), 0, yaw + 0.12 * math.sin(t), clip, clock)
			end
			hit = if endShot then clock else t - 1.27
		elseif scene == "Relay" then
			if s < 3 then
				local function jump(a:number,b:number)
					local u=step(s,a,b)
					return 4*u*(1-u)
				end
				local bound=jump(.14,.61)+jump(.8,1.31)
				local toss=jump(2.14,2.54)
				local x=-6.8-.28*ease(s,0,.14)+2.13*ease(s,.14,.4)
					+4.6*ease(s,.51,1.066)+3.38*ease(s,1.33,2.28)+.64*ease(s,2.36,2.9)
				shadow.CFrame=C(x,.03,-.4)*A(0,0,pi/2)
				shadow.Transparency=.58+.28*bound
				local windup=jump(0,.19)+jump(.62,.84)+jump(1.76,2.21)
				show(
					wolf,
					x,
					2.43 + .58*bound-.23*windup+.22*toss,
					-0.4,
					-pi / 2,
					if s < 1.62 then "Cairn_DoubleBite" else "Cairn_HornToss",
					if s < 1.62 then s else s - 1.62,
					.12*bound - .18*windup + .26*toss
				)
				for i, at in { 0.4, 1.066, 2.286 } do
					local dx = ({ -2.8, 1.8, 5.18 })[i]
					local v = step(s,at,at+.73)
					if v < 1 then
						double(
							i,
							dx + (1-(1-v)^2) * (if i == 3 then 0 else 2.83),
							1.46 + (if i==3 then 5.2*(2*v-v*v) else 6.5*v*(1-v)),
							if i==3 then .22-1.22*v else .22+v*.84,
							if i==3 then -.58*math.sin(pi*v) else -v*2.55
						)
					end
					if s >= at then
						hit = s - at
						center = V(dx, 0.14, 0)
					end
				end
				target = V(x + 1.25, 2.25 + ease(s, 2.34, 3) * 2.65, 0)
				eye = target + V(1.45, .8+ease(s,2,3), 12.2)
				if hit>=0 and hit<.38 then
					local u=hit/.38
					for i,p in slash do
						local j=(i-1)%7
						local a=-1.15+j*.34+u*.57
						local r=1.16+u*.93+(if i>7 then .24 else 0)
						local function arc(theta:number)
							return center+V(math.cos(theta)*r-.6,1.71+math.sin(theta)*r,.67)
						end
						strand(p,arc(a),arc(a+.36),.105*(1-u)+.02,u*u)
					end
					eye+=V(.11*math.sin(42*hit),.09*math.sin(63*hit),-.93)*(1-u)^2
				end
				if s > 2.32 then
					local catch=ease(s,2.32,3)
					show(bird, 7.4-2.22*catch, 11 - 3.2 * catch, -1, pi+catch*pi*.5, "Aerie_DiveGrab", s - 2.32)
				end
			else
				local fly = step(s, 3, 4.43)
				local drop = step(s, 4.43, 5.08)
				local x = 5.18 - 1.18*fly + 2.1*math.sin(pi*fly)
				show(
					bird,
					x,
					7.8 + math.sin(pi * fly),
					-1,
					-pi / 2,
					if fly < 1 then "Aerie_CarryLoop" else "Aerie_Throw",
					s - 3
				)
				if drop < 1 then
					double(3, x, 6.3 + math.sin(pi * fly) - drop * drop * 6, -1, drop * 4)
				end
				target = V(x, 7 - drop * 5, -1)
				eye = target + V(3-5*fly, 1 + 5 * drop, 11-2*math.sin(pi*fly))
				center = V(4, 0.12, -1)
				hit = s - 4.94
			end
		elseif scene == "Rivals" or scene == "Perch" then
			local v = ease(s, 0.05, 1.85)
			local clash=if scene=="Rivals" then ease(s,1.97,2.72)-ease(s,3.04,3.52)+.7*ease(s,3.63,4.5) else 0
			local spring=if scene=="Rivals" then math.sin(pi*ease(s,3.1,3.82)) else 0
			local x = if scene == "Rivals" then -6 + 3.88*v-1.52*clash else -1.1
			show(
				wolf,
				x,
				2.46+.57*spring,
				0,
				-1.95,
				if v < 1 and scene == "Rivals" then "Cairn_SprintLoop" elseif spring>0 then "Cairn_DoubleBite" else "Cairn_FaceOff",
				if spring>0 then s-3.12 else s
			)
			if scene == "Rivals" then
				show(mate, -x, 2.46+.33*spring, 0, 1.9, if v < 1 then "cairn_run_loop" elseif s<2.55 or spring>0 then "LungeBite" else "Idle", math.max(0,s-(if v<1 then 0 elseif s<2.55 then 1.63 else 3.22)))
			else
				show(
					bird,
					5.6 - 5.2 * v,
					10 - 4.35 * v,
					0.35,
					2.64,
					if v < 1 then "aerie_flight_loop" elseif s < 3.1 then "Aerie_PerchLand" else "idle",
					if s < 1.85 then s elseif s < 3.1 then s - 1.85 else s - 3.1
				)
			end
			target = V(0, if scene == "Rivals" then 2.4 else 3.56, 0)
			eye = target + V(math.sin(s - 2) * 5, 1, 16 - 2 * v)
			hit = s - (if scene=="Rivals" and s>=3.52 then 3.52 else 1.85)
			if scene=="Rivals" then eye+=V(0,-.68*spring,2*clash-2.4*spring) end
		elseif id == "Aerie" then
			local flight = step(s, 0, 2.18)
			local release = step(s, 1.58, 2.33)
			local y = 2.92 + 5 * ease(s, 0.5, 1.58)
			local dive = ease(s, 2.63, 3.75)
			show(
				mate,
				-3 + 3 * math.sin(flight * pi),
				y + release * 2,
				0,
				-2.48,
				if s < 0.76 then "Aerie_DiveGrab" elseif s < 1.58 then "aerie_flight_loop" else "aerie_glide_loop",
				s
			)
			if release < 1 then
				double(3, -3 + 3 * math.sin(flight * pi), y - 1.46 - release ^ 2 * 7, 0.15, release * 4)
			end
			local high = 11 - 2.8 * ease(s, 1.12, 1.9)
			local slam = scene == "Impact"
			local by = high - (if slam then 6.75 else 3.8) * dive
			show(
				bird,
				3 - 3 * dive,
				by,
				0,
				2.36 + 0.77 * dive,
				if s < 1.6
					then "aerie_flight_loop"
					elseif s < 2.72 then "Aerie_LookAt"
					elseif slam then "Aerie_GroundSlam"
					else "Aerie_RingLaunch",
				if s < 1.6 then s elseif s < 2.72 then s - 1.6 else s - 2.72,
				-0.55 * math.sin(pi * dive)
			)
			target = V(0, y - 1 - 4.42 * dive, 0)
			eye = target + V(2.6 * math.cos(s), 2.25, 15.5)
			for i = 1, 2 do
				local x = if i == 1 then -2.38 else 2.38
				local lift = step(s, if slam then 3.78 else 3.95, 4.72)
				if lift < 1 then
					if slam then
						double(i,x*(1+1.33*lift),1.44+9.5*lift*(1-lift),lift, -math.sign(x)*lift*2.8)
					else double(i,x,1.44+lift*5.7,0,0) end
				end
				if not slam then
					local lock = ease(s, 3.38, 3.91)
					loops[i](
						V(x * lock, 3.64 - 2.06 * lock + lift * 5.7, 0),
						0.78 + 0.34 * (1 - lock),
						s * 4,
						if s < 3.38 or lift == 1 then 1 else 0
					)
					if lift > 0 then
						local beam = beams[i]
						beam.Transparency = 0.14 + lift * 0.85
						beam.Size = V(12, 0.9 + lift, 0.9 + lift)
						beam.CFrame = C(x, 6, 0) * A(0, 0, pi / 2)
					end
				end
			end
			hit = s - 3.78
		else
			local leap = step(s, .74, 2.3)
			local hop = if id == "Buoy" then .065*math.sin(s*5) else 10.4 * leap * (1-leap)
			local survey = id=="Buoy"
			local clip = if survey then (if s < .66 then "buoy_walk_loop" else "HeadScan")
				elseif s < .74 then "Idle" elseif s < 2.3 then "brineback_hop" elseif s < 3.5 then "ShellSlam" else "Idle"
			local clock = if survey then (if s < .66 then s else s-.66)
				elseif s < .74 then s elseif s < 2.3 then s-.74 else s-2.3
			show(hero, 0, 2.47+hop, if survey then -2+2*ease(s,0,.66) else 0,
				if survey then pi+.62*math.sin(s*2.3) else yaw, clip,clock,
				if survey then 0 else .24*math.sin(2*pi*leap))
			eye = V(math.sin(s * 1.1) * 6, 4.15, 14)
			hit = if id == "Buoy" then s % 1.64 else s - 2.3
			for i = 1, 2 do
				local x = if i == 1 then -4.4 else 4.4
				local v = if id == "Buoy" then 0 else ease(hit, 0, 1)
				if v < 1 then
					double(i, x * (1 + v), 1.47 + 9*v*(1-v), -.5+v, -math.sign(x)*v*2.6)
				end
				loops[i](V(x, 1.45 + math.sin(s * 4), -0.5), 0.99, s, if id == "Buoy" then 0 else 1)
			end
		end
		if hit>=0 and hit<.42 and s>=0 and s<5.2 and scene~="Survey" and scene~="Perch" and scene~="Relay" then
			local kick=(1-hit/.42)^2
			eye+=V(.12*math.sin(hit*46),-.16*math.cos(hit*39),-1.12)*kick
			target+=V(0,.13*kick,0)
		end
		signature(s,hit,center)
		hide(hero)
		hide(wolf)
		hide(bird)
		hide(mate)
		for _, m in targets do
			hide(m)
		end
		for _, pair in clouds do
			pair[1].CFrame = pair[2] + V(t * 0.28, 0, 0)
		end
		local pulse = step(hit, 0, 0.85)
		shock(center, 0.2 + 7 * pulse, t, if hit < 0 then 1 else pulse)
		orbit(V(0, 0.13, 0), 4.7, t * 0.4, 0.15)
		for i, p in rays do
			local a = i * 2.4 + t * 0.22
			local r = (if i % 2 == 0 then 2 else 4) + pulse * 2
			local h = (i * 0.63 + t * 1.46) % 5
			p.CFrame = C(center + V(math.cos(a) * r, h, math.sin(a) * r)) * A(0.14, a, 0.19)
			p.Size = V(0.044, 0.08 + math.max(0, 1 - pulse) * 0.97, 0.044)
			p.Transparency = 0.1 + 0.87 * h / 5
		end
		local view = vp.AbsoluteSize
		local aspect = view.X/math.max(1,view.Y)
		local fit = math.max(1, (if s >= 0 and s < 5.2 then 1.52 else 1.08)/math.max(.4,aspect))
		eye = target + (eye-target)*fit
		cam.FieldOfView = fov - (if hit >= 0 then 2 * (1 - pulse) else 0)
		cam.CFrame = CFrame.lookAt(eye, target)
	end
	return draw,
		function()
			for _, m in targets do
				m:Destroy()
			end
			for _, m in chest do
				m:Destroy()
			end
			hero:Destroy()
			if wolf then
				wolf:Destroy()
			end
			if mate then
				mate:Destroy()
			end
			if bird then
				bird:Destroy()
			end
			world:Destroy()
		end
end
return Stage
