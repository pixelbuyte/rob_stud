--!strict
-- Run from repo root with Lune. Preserve Studio-only maps, demo scripts and art in the Career build.
local rb,fs,luau,process=require("@lune/roblox"),require("@lune/fs"),require("@lune/luau"),require("@lune/process")
local input,output=process.args[1],process.args[2]
assert(input and output and input~=output and not fs.isFile(output),"Supply Career.rbxl and a NEW output file")
local g=rb.deserializePlace(fs.readFile(input))
local ss=g:GetService("ServerStorage")
local arenas=ss.CrosswireArenas
local cl=g:GetService("StarterPlayer").StarterPlayerScripts.CrosswireClient
local sh=g:GetService("ReplicatedStorage").CrosswireShared
local sv=g:GetService("ServerScriptService").CrosswireServer
local function set(m,src)
	luau.compile(src)
	m.Source=src
end
local function put(parent,name,path)
	local m=parent:FindFirstChild(name) or rb.Instance.new("ModuleScript")
	m.Name=name
	set(m,fs.readFile("src/"..path.."/"..name..".luau"))
	m.Parent=parent
end
local function replace(m,a,b)
	m.Source=m.Source:gsub("\r\n","\n")
	local i,j=m.Source:find(a,1,true)
	assert(i,m:GetFullName().." missing "..a)
	set(m,m.Source:sub(1,i-1)..b..m.Source:sub(j+1))
end
local backup=ss.MapReplacementBackups
if not arenas:FindFirstChild("EmberIsle") then
	local island=backup.EmberIsle:Clone()
	assert(island:FindFirstChild("Volcano") and #island.Spawns:GetChildren()==16)
	island.Parent=arenas
end
local duplicate=g:GetService("Workspace"):FindFirstChild("Ashwater")
if duplicate and arenas:FindFirstChild("Ashwater") then
	duplicate.Name="AshwaterWorkspaceCopy"
	duplicate.Parent=backup
end
for _,id in {"PortWildlife","PortFauna","PortMotion"} do put(sh,id,"shared") end
put(sv.Map,"BreakwaterArena","server/Map")
put(sv.Systems,"PortWildlifeSystem","server/Systems")
put(cl.Controllers,"CompanionController","client/Controllers")
put(cl.UI,"PlayerBanner","client/UI")
put(cl.Controllers,"AeriePilot","client/Controllers")
put(cl.Controllers,"IslandActions","client/Controllers")
put(cl.Screens,"FieldGuide","client/Screens")
replace(sv.Systems.VehicleSystem, 'if Config.Vehicles and Config.Vehicles.SpawnOnMaps == false then', 'if _arena.id ~= "Breakwater" and Config.Vehicles and Config.Vehicles.SpawnOnMaps == false then')
put(sv.Systems,"IslandArtSystem","server/Systems")
put(cl.UI,"ItemStats","client/UI")
replace(sh.Net,'| "DroneFire"', '| "AerieLaunch" | "AerieDive" | "DroneFire"')
replace(sh.Net,'"DroneFire",','"AerieLaunch", "AerieDive", "DroneFire",')
replace(sh.Progression,"Ride / Sky Sight / Slam.","Ride / Eagle eye / Manual dive.")
replace(cl.Screens.Storefront,"Ride    /    Sky Sight    /    Slam","Ride    /    Eagle eye    /    Manual dive")
replace(sv,"local loaded", 'table.insert(ORDER, "IslandArtSystem")\nlocal loaded')
replace(sh.Net,"| \"DroneControl\"","| \"AerieControl\" | \"DroneControl\"")
replace(sh.Net,"\"DroneControl\",","\"AerieControl\", \"DroneControl\",")
replace(cl.Controllers.InputController,"export type Mode = \"Foot\"","export type Mode = \"Aerie\" | \"Foot\"")
replace(cl.Controllers.InputController,"if mode == \"Drone\" then\n\t\t\tdroneBegan","if mode == \"Aerie\" then return elseif mode == \"Drone\" then\n\t\t\tdroneBegan")
replace(sv,"local loaded", "table.insert(ORDER, \"PortWildlifeSystem\")\nlocal loaded")
local a=sv.Systems.ArenaSystem
replace(a,"current.model.Parent = storage",[[if current.id == "Breakwater" then require(script.Parent.Parent.Map.BreakwaterArena).water(false) end
		current.model.Parent = storage]])
replace(a,"arena.model.Parent = workspace",[[if arena.id == "Breakwater" then require(script.Parent.Parent.Map.BreakwaterArena).water(true) end
	arena.model.Parent = workspace]])
replace(a,"-- MONASTERY ARENA:",[[if not storage:FindFirstChild("Breakwater") then
		require(script.Parent.Parent.Map.BreakwaterArena).build(storage, Config)
	end
	-- MONASTERY ARENA:]])
for _,field in {"Pool","Rotation"} do
	local line=assert(fs.readFile("src/shared/Config.luau"):match(field.." = { [^\n}]+}"))
	replace(sh.Config,assert(sh.Config.Source:match(field.." = { [^\n}]+}")),line)
end
local config=fs.readFile("src/shared/Config.luau")
replace(sh.Config,"Config.Maps = {",assert(config:match("Config.FeaturedSets = {.-\n}")).."\nConfig.Maps = {\n"..assert(config:match("Breakwater = { DisplayName[^\n]+")))
local arm=cl.Screens.Armory
replace(arm.Common,"local itemIcons: ",[[if item.kind == "Banner" then
		local banner = require(script.Parent.Parent.Parent.UI.PlayerBanner).new(parent, UDim2.fromOffset(size, size * .58),position,2)
		banner.root.AnchorPoint=anchor or Vector2.zero
		banner.show(item.id)
		return banner.root
	end
	local itemIcons: ]])
replace(arm.Preview,"local function clearModels()",[[local banner = require(script.Parent.Parent.Parent.UI.PlayerBanner).new(root,UDim2.new(.84,0,.36,0),UDim2.fromScale(.08,.32),3)
	Kit.text(banner.root,player.DisplayName,UDim2.new(1,-32,.5,0),UDim2.new(0,16,.08,0),nil,{textSize=22,zIndex=5})
	Kit.text(banner.root,"@"..player.Name,UDim2.new(1,-32,.3,0),UDim2.new(0,16,.55,0),nil,{textSize=14,zIndex=5})
	local function clearModels()
		banner.show(nil)]])
replace(arm.Preview,"local r: Rig?\n\t\tif item.kind",[[if item.kind=="Banner" then
			banner.show(item.id)
			paintControls()
			tools.Visible=false
			return
		end
		local r: Rig?
		if item.kind]])
put(sh,"CompanionStyles","shared")
for _,name in {"WolfClips","WolfGeometry"} do put(cl.UI,name,"client/UI") end
replace(cl.UI.CompanionRig,"require(script.Parent.PartnerClips)[id]","require(script.Parent.PartnerClips)[id] or require(script.Parent.WolfClips)[id]")
replace(cl.UI.StoreArt,"require(script.Parent.PartnerGeometry)[id]","require(script.Parent.PartnerGeometry)[id] or require(script.Parent.WolfGeometry)[id]")
replace(cl.Screens.Storefront,[=[lookButton.Text = if alternate then "STYLE   2 / 2" else "STYLE   1 / 2"]=],[=[lookButton.Text = Styles.counter(id,selected)]=])
replace(cl.Screens.Storefront,[=[if alternate then
				clips =]=],[=[if alternate and not Styles.skills[selected] then
				clips =]=])
replace(cl.Screens.Storefront,[=[current = if alternate then 5 else 3]=],[=[current = if selected=="CairnDusk" then 5 else 3]=])
replace(cl.Screens.Storefront,[=[chosen[id] = if chosen[id] == id then Styles.partner[id] else id]=],[=[chosen[id] = Styles.nextLook(id,chosen[id])]=])
require("./shop-pass")(cl,sh,sv,put,replace)
for _,name in {"Cairn","Aerie","Buoy","Brineback"} do
	put(cl.UI,"Breeze"..name.."Base","client/UI")
	for i=0,5 do put(cl.UI,"Breeze"..name..i,"client/UI") end
end
for i=0,7 do put(cl.UI,"Flight"..i,"client/UI") end
for i=0,8 do put(cl.UI,"FlightPose"..i,"client/UI") end
put(cl.UI,"FlightTiming","client/UI")
for _,name in {"LivingHangar","FlightBase","SkyStage","RealmArt","BondAudio","RealmCairn","RealmAerie","RealmBuoy","RealmBrineback","RealmHangar"} do
	put(cl.UI,name,"client/UI")
end
replace(cl.Screens.OpeningScreen,'local shade: Frame = Kit.new("Frame", {',[=[local background = require(script.Parent.Parent.UI.RealmArt).mount(gui,"Hangar")
	if background then background.ZIndex=0 end
	local shade: Frame = Kit.new("Frame", {]=])
for _,name in {"ChestPixels","CompanionChest","CompanionReveal"} do put(cl.UI,name,"client/UI") end
replace(sv.Systems.ShopSystem,[=[notice(player, "ShopBought", "Unlocked: " .. table.concat(names, ", "))]=],[=[local companionsOnly = true
		for _, id in cart :: { string } do
			if not Styles.scenes[id:sub(5)] or id:sub(1,4)~="pet_" then
				companionsOnly = false
				break
			end
		end
		Net.event("FlowNotice"):FireClient(player, "ShopBought", "Unlocked: " .. table.concat(names, ", "), companionsOnly)]=])
replace(cl.Controllers.FlowController,[=[local function onNotice(kind: any, text: any)]=],[=[local function onNotice(kind: any, text: any, companionsOnly: boolean?)
	-- The reveal already shows the receipt. ShopScreen still gets the confirmation.
	if kind=="ShopBought" and companionsOnly==true then return end]=])
replace(cl,"\nstore.open()\n","\n")
replace(cl,"task.delay(1, demo)","-- Level previews stay on the Studio button.")
replace(cl.Screens.Storefront,"local function selectAt(i: number)",[=[local realm: ImageLabel? = nil
	local function setRealm(key:string?)
		if realm then realm:Destroy() realm=nil end
		if not key then return end
		local image=require(script.Parent.Parent.UI.RealmArt).mount(stage,key)
		if image then
			image.ZIndex=1
			image.ImageColor3=Color3.fromRGB(169,174,190)
			Kit.new("UIGradient",{Transparency=NumberSequence.new({
				NumberSequenceKeypoint.new(0,.71),NumberSequenceKeypoint.new(.43,.06),NumberSequenceKeypoint.new(.66,.04),NumberSequenceKeypoint.new(1,.53)
			})},image)
			realm=image
		end
	end
	local function selectAt(i: number)]=])
replace(cl.Screens.Storefront,"film.Visible = pet",[[setRealm(if pet then item.id:sub(5) else nil)
		film.Visible = pet]])
replace(cl.Screens.Storefront,"dimensions.Z * 0.9) * 2.35","dimensions.Z * 0.9) * 2.86")
local data=rb.serializePlace(g)
local check=rb.deserializePlace(data)
assert(not check:GetService("Workspace"):FindFirstChild("Ashwater"))
assert(check:GetService("ServerStorage").CrosswireArenas.EmberIsle:FindFirstChild("Volcano"))
assert(check:GetService("ServerScriptService").CrosswireServer.Source:find("PortWildlifeSystem"))
fs.writeFile(output,data)
print("Verified local build",output,#data)
