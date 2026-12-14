--!strict
-- Local Studio Edit check. Run in the Treasure copy with Play stopped.
assert(game:GetService("RunService"):IsStudio() and not game:GetService("RunService"):IsRunning())
local cl=game.StarterPlayer.StarterPlayerScripts.CrosswireClient
local s=cl.Screens.Storefront.Source
local m=Instance.new("ModuleScript")
m.Source="local Rules=require(game.ReplicatedStorage.CrosswireShared.PortWildlife)\n"..s:sub(s:find("local roles =",1,true),s:find("local function build()",1,true)-1).."\nreturn matches"
m.Parent=game.ServerStorage
local ok,matches=pcall(require,m)
m:Destroy()
if not ok then return tostring(matches) end
local pg=require(game.ReplicatedStorage.CrosswireShared.Progression)
local out={}
for _,query in {"wolf","eagle","turtle","robot","%[","VIOLET wolf"} do
 local names={}
 for _,item in pg.itemsForTab("Cosmetics") do
  if item.collection=="Companions" and matches(item,query) then table.insert(names,item.id) end
 end
 out[query]=table.concat(names,",")
end
return out
