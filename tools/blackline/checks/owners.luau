--!strict
-- Local Studio Edit check. Run in the Treasure copy with Play stopped.
assert(game:GetService("RunService"):IsStudio() and not game:GetService("RunService"):IsRunning())
local shared=game.ReplicatedStorage.CrosswireShared
local mod=Instance.new("ModuleScript")
mod.Name="LocalIsolationTest"
local src=game.ServerScriptService.CrosswireServer.Systems.PortWildlifeSystem.Source
local prefix=[==[
local Shared=game.ReplicatedStorage.CrosswireShared
local Players=game.Players
local State={get=function() return "Active" end}
local Team={teamOf=function() return nil end}
local Data={update=function() end}
]==]
mod.Source=prefix..src:sub(src:find("local cfg =",1,true),src:find("local wild = encounter",1,true)-1).."\nreturn encounter"
mod.Parent=game.ServerStorage
local chars={}
local entries={}
local function owner(id,x)
 local char=Instance.new("Model")
 table.insert(chars,char)
 local r=Instance.new("Part")
 r.Name="HumanoidRootPart" r.Position=Vector3.new(x,350,0) r.Parent=char
 Instance.new("Humanoid",char)
 local p={Parent=game.Players,Character=char,UserId=id,FlowState="InMatch"}
 function p:GetAttribute(k) return self[k] end
 function p:SetAttribute(k,v) self[k]=v end
 return p
end
local ok,msg=pcall(function()
 local start=require(mod)
 local a,b=owner(-1501,0),owner(-1502,28)
 for _,id in {"Aerie","Buoy","Brineback","Cairn"} do
  local x,y=start(a,id),start(b,id)
  table.insert(entries,x) table.insert(entries,y)
  x.update() y.update()
  local m=workspace["Bond_"..id.."_-1501"] local n=workspace["Bond_"..id.."_-1502"]
  assert(m~=n and (m:GetPivot().Position-n:GetPivot().Position).Magnitude>20)
  if id=="Aerie" then
   x.scout(b) assert(not m:GetAttribute("Tamer"))
   x.scout(a) assert(m:GetAttribute("Tamer")==a.UserId and not n:GetAttribute("Tamer"))
   y.scout(b)
  end
  assert(m:GetAttribute("Tamer")==a.UserId and n:GetAttribute("Tamer")==b.UserId)
  x.clear(true) y.update() assert(n.Parent==workspace and n:GetAttribute("Tamer")==b.UserId)
  y.clear(true)
 end
end)
for _,s in entries do pcall(s.clear,true) end
for _,c in chars do c:Destroy() end
mod:Destroy()
return {ok,tostring(msg)}
