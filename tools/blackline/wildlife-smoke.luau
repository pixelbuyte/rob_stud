local fs,luau,rb=require("@lune/fs"),require("@lune/luau"),require("@lune/roblox")
local function load(name)
 local e=table.clone(rb)
 e.require=function(m) return m end
 e.script={Parent={PortWildlife=_G.port}}
 return luau.load(fs.readFile("src/shared/"..name..".luau"),{environment=e,injectGlobals=true})()
end
_G.port=load("PortWildlife")
local motion=load("PortMotion")
local models=load("PortFauna")
for _,id in {"Buoy","Aerie","Brineback","Cairn"} do
 local m=models.create(id,nil)
 assert(m.PrimaryPart)
 local hi,lo=-100,100
 for i=0,540 do
 local cf=motion.sample(id,i/20)
 hi=math.max(hi,cf.Y) lo=math.min(lo,cf.Y)
 assert(cf.X==cf.X)
 end
 print(id,#m:GetChildren(),lo,hi)
end
for _,path in fs.readDir("src/server/Systems") do if path=="PortWildlifeSystem.luau" then print(#luau.compile(fs.readFile("src/server/Systems/"..path))) end end
local pos=rb.Vector3.new(0,1.75,30)
local start,ready=motion.climb(pos,0)
assert(not ready and start.Position==pos)
local top,done=motion.climb(pos,_G.port.ClimbTime)
assert(done and top.Y>=_G.port.RopeTop.Y)
local _,_,landed=motion.sample("Aerie",27)
assert(landed)
local source=fs.readFile("src/server/Systems/PortWildlifeSystem.luau")
local header=assert(source:match("local caught:.-local began=0"))
local ability=assert(source:match("local function eagle.-\nend\nlocal function buoy")):gsub("local function buoy","")
local body={Position=rb.Vector3.new(0,3,0),Parent=true,Anchored=false,CFrame=rb.CFrame.new(0,3,0)}
local model={FindFirstChildOfClass=function() return nil end}
local hits=0
local e=table.clone(rb)
e.cfg=_G.port
e.Damage={damage=function(_,m,amount) assert(m==model and amount==36) hits+=1 end}
e.workspace={Raycast=function() return nil end}
e.mark=function() end
e.nearby=function(_,_,_,visit) visit(model,body) end
local eagle,drop=luau.load(header.."\n"..ability.."\nreturn eagle,drop",{environment=e,injectGlobals=true})()
local cf=rb.CFrame.new()
eagle({},cf,0)
assert(body.Anchored)
eagle({},cf,.55)
assert(body.CFrame.Y>11)
eagle({},cf,1.2)
assert(not body.Anchored and body.CFrame.Y==3 and hits==1)
eagle({},cf,2)
assert(not body.Anchored and hits==1)
local test,cleanup=luau.load(header.."\n"..ability.."\nreturn eagle,drop",{environment=e,injectGlobals=true})()
test({},cf,0)
cleanup()
assert(not body.Anchored and hits==1)
print("Climb, landing, lift, single slam and cancellation passed")
