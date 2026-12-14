--!strict
-- Local Studio Edit check. Run in the Treasure copy with Play stopped.
assert(game:GetService("RunService"):IsStudio() and not game:GetService("RunService"):IsRunning())
local src=game.StarterPlayer.StarterPlayerScripts.CrosswireClient.Controllers.AeriePilot.Source
local mod=Instance.new("ModuleScript")
mod.Source=[[local UIS={TouchEnabled=true}
local gui,hint,zoom,dive={},{},{},{}
local pads={{},{},{},{},{},{}}
]]..src:sub(src:find("local function layout()",1,true),src:find('gui:GetPropertyChangedSignal("AbsoluteSize")',1,true)-1)..[[
local buttons=table.clone(pads)
table.insert(buttons,zoom) table.insert(buttons,dive)
for _,v in {{320,568},{390,844},{568,320},{844,390},{1024,768}} do
 gui.AbsoluteSize=Vector2.new(v[1],v[2])
 layout()
 local seen={}
 for _,b in buttons do
  local p=b.Position
  local x,y=p.X.Scale*v[1]+p.X.Offset,p.Y.Scale*v[2]+p.Y.Offset
  local w=b.Size.X.Offset/2
  assert(x-w>=0 and y>=22 and x+w<=v[1] and y+22<=v[2])
  for _,q in seen do assert(math.abs(x-q[1])>=w+q[3] or math.abs(y-q[2])>=44) end
  table.insert(seen,{x,y,w})
 end
end
return true]]
mod.Parent=game.ServerStorage
local ok,v=pcall(require,mod) mod:Destroy() return {ok,tostring(v)}
