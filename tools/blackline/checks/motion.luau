--!strict
-- Offline camera and pose math test. Studio checks the real rig in realms.luau.
local rb,fs,luau=require("@lune/roblox"),require("@lune/fs"),require("@lune/luau")
local env=table.clone(rb)
local methods={}
function methods:PivotTo(cf)
	assert(cf.Position.Magnitude<100,"invalid actor position")
	self.pivot=cf
end
function methods:GetScale() return 1 end
function methods:GetExtentsSize() return rb.Vector3.one end
function methods:ScaleTo() end
function methods:Destroy() end
local function object()
	return setmetatable({}, {__index=methods,__newindex=function(self,k,v)
		rawset(self,k,v)
		if k=="Parent" and v and self.Name then rawset(v,self.Name,self) end
	end})
end
env.Instance={new=object}
env.Random={new=function() return {NextNumber=function(_,a,b) return if a then (a+b)/2 else .5 end} end}
env.script={Parent={StoreArt={model=object},CompanionRig={pose=function(_,_,clock) assert(clock>=0) return true end}}}
env.game={ReplicatedStorage={CrosswireShared={PortFauna={}}}}
env.require=function(x) return x end
local function load(path)
	return luau.load(fs.readFile(path),{environment=env,injectGlobals=true})()
end
local stage=load("src/client/UI/SkyStage.luau")
local styles=load("src/shared/CompanionStyles.luau")
local total=0
for key,scenes in styles.scenes do
	for _,scene in scenes do
		for _,skin in styles.variants[key] or {key} do
		for _,wide in {true,false} do
			local vp={AbsoluteSize=if wide then rb.Vector2.new(1280,720) else rb.Vector2.new(400,540),
				GetAttribute=function() return wide end}
			local draw,dispose=stage.build(vp,key,skin,scene,wide)
			for i=0,576 do
				draw(i/60)
				local camera=vp.CurrentCamera
				assert(camera.CFrame.Position.Magnitude<100 and camera.CFrame.LookVector.Magnitude>.99,scene)
				assert(camera.FieldOfView>=25 and camera.FieldOfView<=40)
				total+=1
			end
			dispose()
		end
		end
	end
end
print("Camera and actor math samples",total)