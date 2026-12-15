--!strict
-- Offline tests against the packaged server logic with mocked nearby enemies and damage.
local rb,fs,luau=require("@lune/roblox"),require("@lune/fs"),require("@lune/luau")
local place=rb.deserializePlace(fs.readFile(require("@lune/process").args[1]))
local cl=place:GetService("StarterPlayer").StarterPlayerScripts.CrosswireClient
local sh=place:GetService("ReplicatedStorage").CrosswireShared
local function load(s,e)
	return luau.load(s,{environment=e,injectGlobals=true})()
end
local styles=load(sh.CompanionStyles.Source,table.clone(rb))
local cfg=load(sh.PortWildlife.Source,table.clone(rb))
local s=place:GetService("ServerScriptService").CrosswireServer.Systems.PortWildlifeSystem.Source:gsub("\r","")
local function cut(a,b)
	local i=assert(s:find(a,1,true))
	return s:sub(i,assert(s:find(b,i,true))-1)
end
local code=cut("local function wolfLook","local function hitPet")..cut("local function charge(","local function update()").."return charge"
local geo=load(cl.UI.WolfGeometry.Source,{})
local clips=load(cl.UI.WolfClips.Source,{})
assert(cl.Screens.Storefront.Source:find("Styles.nextLook",1,true))
assert(cl.UI.StoreArt.Source:find("WolfGeometry",1,true))
assert(cl.UI.CompanionRig.Source:find("WolfClips",1,true))
local look="Cairn"
for _,name in {"CairnDusk","CairnFrost","CairnVolt","Cairn"} do
	look=styles.nextLook("Cairn",look)
	assert(look==name and styles.allowed("Cairn",look) and not styles.allowed("Aerie",look))
end
local function run(id,lv,owned,distance,chase)
	local env=table.clone(rb)
	local entry={hp=80}
	local player={UserId=10}
	local hits={}
	local marked={}
	local V=rb.Vector3
	local function ignore() end
	local hidden=false
	local function nearby(_,origin,radius,visit)
		if hidden then return end
		for i=1,3 do
			local x=distance+i-1
			if math.abs(x-origin.X)<=radius then visit(i,{Position=V.new(x,0,0)}) end
		end
	end
	for k,v in {
		cfg=cfg,gazeAt=0,nextCharge=0,nextScout=1000,manual=false,command=false,
		Data={get=function() return {owned={pet_Cairn=owned},equipped={charm="pet_Cairn",companionLook=id}} end},
		scale=function() return 1 end,level=function() return lv end,
		Damage={damage=function(_,target,amount,skill) hits[skill]=(hits[skill] or 0)+1 end},
		mark=function(m) marked[m]=true end,effect=ignore,pets={Cairn={SetAttribute=ignore}},
		nearby=nearby,record=function() return entry end,
	} do env[k]=v end
	local charge=load(code,env)
	local cf=charge(player,rb.CFrame.identity,1,.1)
	if chase then
		local start=cf.Position.X
		hidden=true
		local lost=charge(player,rb.CFrame.identity,1.1,.1)
		assert(lost.Position.X>start and not hits.Cairn,"chase should continue without blind damage")
		hidden=false
		for step=2,25 do
			charge(player,rb.CFrame.identity,1+step*.1,.1)
			if hits.Cairn then break end
		end
		assert(hits.Cairn==1,"wolf never reached the target")
		return hits
	end
	charge(player,rb.CFrame.identity,1.01,.1)
	return hits,entry.hp,marked[1],cf.Position.X
end
for _,id in {"CairnFrost","CairnVolt"} do
	assert(geo[id] and clips[id] and #styles.skills[id]==3)
	for lv=1,3 do
		local hits,hp,marked=run(id,lv,true,2)
		assert(hits.Cairn==1)
		if id=="CairnFrost" then
			assert(marked and hits.IceMark==1 and hp==80+(if lv>=2 then cfg.FrostHeal else 0))
			assert((hits.Shatter or 0)==(if lv==3 then 2 else 0))
		else
			assert(hits.ArcLink==2)
			local _,_,_,x=run(id,lv,true,12)
			assert(math.abs(x-cfg.ChargeSpeed*.1*(if lv>=2 then cfg.VoltDash else 1))<.001)
			assert((hits.Discharge or 0)==(if lv==3 then 2 else 0))
		end
	end
	local hits=run(id,3,false,2)
	assert(hits.VioletGaze and not hits.Shatter and not hits.Discharge)
	assert(cfg.WolfLeash>cfg.ChargeRadius and cfg.ChargeRadius>=52)
	run(id,3,true,52,true)
	print(id,"52 stud pursuit, interrupted visibility, levels 1-3, ownership and cooldown OK")
end