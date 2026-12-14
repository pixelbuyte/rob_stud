--!strict
-- Local Studio Edit check. Run in the Treasure copy with Play stopped.
assert(game:GetService("RunService"):IsStudio() and not game:GetService("RunService"):IsRunning())
local cl=game.StarterPlayer.StarterPlayerScripts.CrosswireClient
local m=cl.Controllers.IslandActions:Clone()
local s=m.Source
s=s:gsub('local player=game:GetService%("Players"%).LocalPlayer',[[local char=Instance.new("Model")
Instance.new("Humanoid",char)
local player={Character=char,GetAttribute=function(self,key) return if key=="FlowState" then "InMatch" else false end}
local callbacks={}
local screensForTest={}
]])
s=s:gsub('local kit=require%([^\n]+',[[local kit={screen=function(name) local g=Instance.new("ScreenGui") g.Parent=game.ServerStorage table.insert(screensForTest,g) return g end}]])
s=s:gsub('local run=game:GetService%("RunService"%)',[[local run={BindToRenderStep=function(self,name,prio,fn) callbacks[name]=fn end,UnbindFromRenderStep=function(self,name) callbacks[name]=nil end}]])
s=s:gsub('local input=require%([^\n]+','local input={mode=function() return "Foot" end}')
s=s:gsub('return Actions%s*$',[[return function()
 local out={}
 for id in labels do
  local template=game.ReplicatedStorage.BlacklineModels.HQ_Gadgets_Vehicles_Plants[id]:Clone() template.Parent=workspace
  local ok,err=pcall(function()
   exhibit(template)
   task.wait(.06)
   callbacks.IslandReadout()
   local g=screensForTest[#screensForTest]
   local label=g:FindFirstChildWhichIsA("TextLabel",true)
   assert(label and label.Text~="")
   out[id]=label.Text
  end)
  if dismiss then dismiss() end template:Destroy()
  if not ok then out[id]=tostring(err) end
 end
 char:Destroy()
 return out
end]])
m.Source=s m.Parent=cl.Controllers
local ok,f=pcall(require,m) m:Destroy()
if not ok then return tostring(f) end
return f()
