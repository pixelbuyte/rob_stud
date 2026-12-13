// Run on a local Play client in HQ. Actors are stand-ins. No profile changes.
import fs from 'node:fs';
import { StudioMcp } from './mcp.mjs';
const source=fs.readFileSync('src/client/Controllers/CompanionController.luau','utf8')
if (!/return Controller\s*$/.test(source)) throw Error('Controller layout changed');
const code='local script=game.Players.LocalPlayer.PlayerScripts.CrosswireClient.Controllers.CompanionController\n'+source.replace(/return Controller\s*$/,()=>`
local real=game.Players.LocalPlayer
local char=real.Character
local function actor(uid)
 local a={Character=char,Charm="pet_Aerie",FlowState="HQ",UserId=uid}
 function a:IsA(k) return k=="Player" end
 function a:GetAttribute(k) return self[k] end
 return a
end
local owner,other=actor(101),actor(102)
localPlayer=owner
local cam=workspace.CurrentCamera
local function tick(p)
 follow(p,cam,os.clock(),.1,false)
 task.wait(.5)
 follow(p,cam,os.clock(),.1,false)
end
local function test()
 tick(owner) tick(other)
 assert(active[owner].model and active[other].model,"HQ")
 assert(not active[owner].model.PrimaryPart.CanQuery,"query")
 owner.FlowState="InMatch" other.FlowState="InMatch"
 tick(owner) tick(other)
 assert(active[owner] and not active[other],"visibility")
 owner.Charm="" tick(owner) assert(not active[owner],"unequip")
 owner.FlowState="HQ"
 assert(Controller.preview("Buoy")) tick(owner)
 assert(active[owner] and active[owner].model,"try "..tostring(active[owner]).." "..tostring(Controller.trial).." "..tostring(Controller.untilTime-os.clock()))
 Controller.untilTime=0 tick(owner) assert(not active[owner],"expiry")
 for _,id in cfg.Names do
  local m=require(game.ReplicatedStorage.CrosswireShared.PortFauna).create(id,nil)
  m:SetAttribute("PortSpecies",id)
  m:PivotTo(char.HumanoidRootPart.CFrame)
  animateWild(m,cam,0,.1,false)
  task.wait(.45)
  animateWild(m,cam,.15,.1,false)
  local model=active[m].model
  assert(model and model.PrimaryPart:FindFirstChild("Joint1"),id)
  assert(m.PrimaryPart.LocalTransparencyModifier==1,id)
  remove(m) assert(m.PrimaryPart.LocalTransparencyModifier==0,id)
  m:Destroy()
 end
end
local ok,msg=pcall(test)
for p in active do remove(p) end
assert(ok,tostring(msg))
local stats=require(ui.ItemStats)
local catalog=require(game.ReplicatedStorage.CrosswireShared.Progression)
local total,clips=0,0
for _,id in catalog.ShopOrder do
 local item=catalog.shopItem(id)
 if item then assert(#stats.rows(item)>2,id) total+=1 end
end
for _,id in cfg.Names do
 local model=assert(Art.model(id))
 for _,action in Rig.actions[id] do
  assert(Rig.pose(model,action[2],0))
  local before={}
  for _,joint in model.PrimaryPart:GetChildren() do before[joint]=joint.Transform end
  assert(Rig.pose(model,action[2],.27))
  local moved=false
  for joint,cf in before do if cf~=joint.Transform then moved=true end end
  assert(moved,action[2])
  clips+=1
 end
 model:Destroy()
end
return game.HttpService:JSONEncode({success=true,items=total,clips=clips,followers=true,trial=true,wildSwaps=4})
`);
if(process.argv.includes('--emit')) process.stdout.write(code);
else {
 const mcp=await new StudioMcp().init();
 try {
  const {studios}=JSON.parse(await mcp.call('list_roblox_studios'));
  const list=studios.filter(s=>s.mode==='Play' && s.persistedToCloud===false && s.file);
  if(list.length!==1) throw Error('Expected exactly one running local file playtest');
  const output=await mcp.call('execute_luau',{studio_id:list[0].id,datamodel_type:'Client',code});
  console.log(output);
  if(!JSON.parse(output).success) process.exitCode=1;
 } finally {mcp.close()}
}
