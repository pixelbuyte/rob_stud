--!strict
-- Run from the repository root with Lune 0.11.2.
-- Service responses and UI objects are local stand-ins. No network, real player or purchase is used.
local fs,luau,rb = require("@lune/fs"),require("@lune/luau"),require("@lune/roblox")
local function run(file, env)
	local s=fs.readFile("src/"..file..".luau")
	local e=table.clone(rb)
	for k,v in env or {} do e[k]=v end
	return luau.load(s,{debugName=file,environment=e,injectGlobals=true})()
end

-- Load the real configuration, progression and cosmetic modules.
local config = run("shared/Config")
local Shared = {Config=config}
local game={ReplicatedStorage={CrosswireShared=Shared}}
function game:GetService(k) return self[k] end
local env={game=game,require=function(m) return assert(m) end}
Shared.Weapons={Registry={},Gadgets={}, Powers=run("shared/Weapons/Powers",{script={Parent={Parent=Shared,FindFirstChild=function() return nil end}}, require=env.require})}
Shared.Skins=run("shared/Skins")
Shared.Progression=run("shared/Progression",{script={Parent=Shared},require=env.require})
local p=Shared.Progression
do
 local badge=run("client/UI/RankBadge")
 local changes=0
 for level=1,30 do
  local cell,name=badge.level(level)
  local expected=if level<10 then "Bronze" elseif level<20 then "Silver" elseif level<30 then "Gold" else "Emerald"
  assert(name==expected)
  if level>1 and cell~=badge.level(level-1) then changes+=1 end
  local base=p.xpForLevel(level)
  assert(p.levelFromXp(base)==level and p.levelFromXp(base+p.xpToNext(level)-1)==level)
 end
 assert(changes==3 and badge.level(100)==4 and p.xpToNext(100)==0)
 local level,into,need=p.levelProgress(3025)
 assert(level==5 and into==525 and need==1250)
 print("Ranks 1-30, three art changes, 525/1250 toward 6 and level cap passed")
end
assert(p.Settings.reduceMotion.default==false)
for _,v in {true,false} do local ok,res=p.cleanSetting("reduceMotion",v) assert(ok and res==v) end
assert(not p.cleanSetting("reduceMotion",1))
assert(not p.cleanSetting("reduceMotion","true"))
assert(not p.cleanSetting("fov",0/0))
local _,fov=p.cleanSetting("fov",100)
assert(fov==90)
print("Settings checks passed")
Shared.PortFauna=run("shared/PortFauna")
local charms=run("client/UI/LandmarkCharm",env)
for _,name in {"Aerie","Buoy","Cairn","Brineback","Frostfang","Anubis"} do
	local id="pet_"..name
	assert(p.isForSale(id) and p.shopItem(id).slot=="Charm" and not p.owns({},id))
	assert(Shared.PortFauna.create(name,nil).PrimaryPart)
end
local seen={}
for _,v in p.itemsForTab("Cosmetics") do assert(not seen[v.id]) seen[v.id]=true end
for _,id in config.Arenas.Rotation do
	assert(config.Maps[id] and config.Maps[id].Thumbnail~="")
	local key=config.LandmarkCharms[id]
	if key then
		assert(seen[key] and p.isForSale(key) and not p.owns({},key) and p.owns({[key]=true},key))
		local m=assert(charms.build(key))
		assert(m.PrimaryPart and #m:GetChildren()>10)
		for _,part in m:GetChildren() do assert(part.Anchored and not part.CanCollide and not part.CanQuery and not part.CanTouch) end
		print(id,key,#m:GetChildren(),p.shopItem(key).price)
		m:Destroy()
	end
end
print("Maps verified",#config.Arenas.Rotation)

-- Sample every pose and exercise the viewport hierarchy with local R15 joints.
local pose=run("client/UI/OperatorPose",env)
local samples=0
for _,name in config.OperatorPoses.Emotes do
	local d=config.OperatorPoses.Seconds[name]
	assert(next(pose.sample(name,0))==nil and next(pose.sample(name,d))==nil)
	for i=1,119 do
		local joints=pose.sample(name,d*i/120)
		assert(joints.Waist and joints.Neck and joints.RightShoulder)
		for _,c in joints do
			for _,n in {c:GetComponents()} do assert(n==n and math.abs(n)<=1.00001) end
		end
		samples+=1
	end
end
assert(next(pose.sample("bad",1))==nil)
local root=rb.Instance.new("Model")
local function part(name)
	local b=rb.Instance.new("Part") b.Name=name b.CFrame=rb.CFrame.identity b.Parent=root return b
end
local a,b,c=part("HumanoidRootPart"),part("Torso"),part("Arm")
local function joint(k,a,b)
	local j=rb.Instance.new("Motor6D") j.Name=k j.Part0=a j.Part1=b j.C0=rb.CFrame.new(0,1,0) j.C1=rb.CFrame.identity j.Parent=b
end
joint("RightShoulder",b,c) joint("Waist",a,b)
local solve=pose.bindPreview(root)
solve({}) assert(c.CFrame.Position.Y==2)
solve(pose.sample("Wave",1)) assert(c.CFrame.Position.Y<2)
solve({}) assert(c.CFrame.Position.Y==2)
print("Pose samples",samples,"and joint chain passed")

-- The feed sees deterministic pages containing duplicates and an unsupported type.
Shared.DesignOutfit=run("shared/DesignOutfit",env)
game.Players={LocalPlayer={}}
local requests=0
game.MarketplaceService={
	PlayerOwnsAssetAsync=function(_,player,id) requests+=1 return id==8 end,
	GetProductInfoAsync=function(_,id) return {AssetTypeId=8,Description="updated",IsForSale=true,PriceInRobux=50} end
}
local function item(id,t) return {Id=id,Name="Item",AssetType=t,Price=10} end
game.AvatarEditorService={SearchCatalogAsync=function(_,params)
	assert(params.Limit==config.DesignShop.PageSize)
	if params.SearchKeyword=="error" then error("mock offline") end
	local page=if params.SearchKeyword=="a" then 1 else 2
	return {
		IsFinished=page==2,
		GetCurrentPage=function() return if page==1 then {item(8,"Hat"),item(8,"Hat"),item(3,"invalid")} else {item(8,"Hat"),item(12,"Pants")} end,
		AdvanceToNextPageAsync=function(self) page+=1 self.IsFinished=true end
	}
end}
local function direct(f,...) f(...) end
env.task={spawn=direct,defer=direct,delay=function(_,f) f() end}
env.CatalogSearchParams={new=function() return {} end}
local catalog=run("client/Screens/DesignShop/Catalog",env)
local function spec(s) return {Keyword=s,AssetTypes={"Hat","Pants"}} end
local f=catalog.feed("feed",{spec("a"),spec("b")})
local changes=0
local function changed() changes+=1 end
f:loadMore(changed)
assert(#f.items==1 and not f.finished and not f.loading)
f:loadMore(changed)
assert(#f.items==2 and not f.finished)
f:loadMore(changed)
assert(f.finished and #f.items==2 and changes==6)
assert(f==catalog.feed("feed",{}))
local i=f.items[1]
catalog.details(i,changed)
assert(i.description=="updated" and i.price==50 and catalog.buyable(i))
catalog.owns(8,function(v) assert(v) end)
catalog.owns(8,function(v) assert(v) end)
assert(requests==1)
catalog.owns(12,function(v) assert(not v) end)
catalog.markOwned(12)
assert(catalog.cachedOwns(12))
catalog.forgetOwned(12)
assert(catalog.cachedOwns(12)==nil)
local bad=catalog.feed("error",{spec("error")})
bad:loadMore(changed)
assert(bad.err and not bad.loading and bad.retryAt>os.clock())
bad:loadMore(changed)
assert(changes==9)
print("Catalog pages, eligibility, deduplication, prices, caching, ownership and retry passed")

-- Exercise the controllers with explicit event ordering and a simulated clock.
local function signal()
	local s={}
	function s:Connect(cb) self.callback=cb end
	function s:Fire(...) self.callback(...) end
	return s
end
local function liveTests()
	local attrs={FlowState="HQ",Setting_reduceMotion=true}
	local now=100
	local motor={Transform=rb.CFrame.identity,Parent=true,IsA=function(_,kind) return kind=="Motor6D" end}
	local rootPart={IsA=function(_,kind) return kind=="BasePart" end,Position=rb.Vector3.zero, AssemblyLinearVelocity=rb.Vector3.zero}
	local character={
		Parent=true,
		FindFirstChildOfClass=function() return {Health=100,Sit=false} end,
		FindFirstChild=function(_,key)
			if key=="HumanoidRootPart" then return rootPart elseif key=="Waist" then return motor end
		end,
	}
	local player={Character=character,GetAttribute=function(_,key) return attrs[key] end}
	game.Players={LocalPlayer=player,GetPlayers=function() return {player} end,GetPlayerFromCharacter=function() return player end, PlayerRemoving=signal()}
	local time={GetServerTimeNow=function() return now end,CurrentCamera={CFrame=rb.CFrame.identity}}
	local sim={RenderStepped=signal(), PreAnimation=signal(), PreSimulation=signal()}
	game.RunService=sim
	local remote=signal()
	Shared.Net={event=function(id) assert(id=="HQEmote") return {OnClientEvent=remote} end}
	local timer=nil
	local controller=run("client/Controllers/OperatorController",{
			game=game,require=env.require,script={Parent={Parent={UI={OperatorPose=pose,LandmarkCharm=charms}}}},
			workspace=time,task={delay=function(_,f) timer=f end}
	})
	controller.init()
	controller.start()
	local function tick(moved)
		sim.PreAnimation:Fire()
		assert(motor.Transform==rb.CFrame.identity)
		sim.PreSimulation:Fire()
		assert((motor.Transform~=rb.CFrame.identity)==moved)
	end
	tick(false)
	remote:Fire(character,"Wave",now-.8)
	tick(true)
	tick(true)
	rootPart.AssemblyLinearVelocity=rb.Vector3.new(5,0,0)
	tick(false)
	rootPart.AssemblyLinearVelocity=rb.Vector3.zero
	tick(false)
	attrs.Setting_reduceMotion=false
	tick(true)
	attrs.FlowState="InMatch"
	tick(false)
	attrs.FlowState="Results"
	attrs.ResultPose="Victory"
	attrs.ResultPoseAt=now-.9
	tick(true)
	now+=5
	tick(false)
	attrs.FlowState="HQ"
	attrs.Setting_reduceMotion=true
	remote:Fire(character,"Salute",now-.6)
	tick(true)
	timer()
	tick(false)
	print("HQ gestures, movement cancellation, restoration, reduced motion, match and results passed")
end
liveTests()

local function guideTests()
	local buttons, labels = {}, {}
	local function dummy() return {} end
	local kit={Colors={}, Fonts={}, new=dummy, panel=dummy}
	local isOpen=false
	function kit.modal()
		return {body={},open=function() isOpen=true end,close=function() isOpen=false end}
	end
	function kit.text(_,_,_,_,_,opt)
		labels[opt.name]={}
		return labels[opt.name]
	end
	function kit.button(_,text)
		local b={Activated=signal(),setLabel=function(self,t) self.Text=t end}
		buttons[text]=b
		return b
	end
	local clicked=nil
	local shop={open=function(tab,opts) assert(tab=="Cosmetics") clicked=opts.item end}
	local guide=run("client/Screens/FieldGuide",{
		game=game,require=env.require,script={Parent={Parent={UI={Kit=kit}},ShopScreen=shop}},
	})
	guide.open()
	assert(isOpen)
	local maps=config.Arenas.Rotation
	for _,id in maps do
		assert(labels.MapTitle.Text==config.Maps[id].DisplayName)
		assert(labels.Objective.Text==config.Maps[id].Objective)
		if config.LandmarkCharms[id] then
			buttons[""].Activated:Fire()
			assert(not isOpen and clicked==config.LandmarkCharms[id])
			guide.open()
		end
		buttons["NEXT MAP"].Activated:Fire()
	end
	assert(labels.MapTitle.Text==config.Maps[maps[1]].DisplayName)
	buttons.PREVIOUS.Activated:Fire()
	assert(labels.MapTitle.Text==config.Maps[maps[#maps]].DisplayName)
	print("Guide navigation, wraparound and all shop links passed")
end
guideTests()

local function upgradeTests()
	local attrs={CloakTier=0,CloakSeconds=8,Credits=500}
	local player={GetAttribute=function(_,k) return attrs[k] end, GetAttributeChangedSignal=signal}
	game.Players={LocalPlayer=player}
	game.HttpService={GenerateGUID=function() return "test" end}
	local inbox=signal()
	local request=nil
	Shared.Net={event=function(id)
		if id=="FlowNotice" then return {OnClientEvent=inbox} end
		assert(id=="GadgetUpgradeBuy")
		return {FireServer=function(_,...) request={...} end}
	end}
	Shared.Weapons.GadgetUpgrades=run("shared/Weapons/GadgetUpgrades")
	local button={root={},Activated=signal()}
	function button:setEnabled(x) self.enabled=x end
	function button:setSelected(x) self.selected=x end
	function button:setLabel(x) self.label=x end
	local kit={button=function() return button end}
	local common={credits=function() return attrs.Credits end,cr=tostring}
	local timers={}
	local panel=run("client/Screens/Armory/CloakUpgradePanel",{
		game=game,require=env.require,script={Parent={Common=common,Parent={Parent={UI={Kit=kit}}}}},
		task={delay=function(_,f) table.insert(timers,f) end}
	}).new({},rb.UDim2.new(),rb.UDim2.new())
	panel:setVisible(true)
	assert(button.enabled and not button.selected)
	button.Activated:Fire()
	assert(not request and button.selected)
	panel:setVisible(false)
	panel:setVisible(true)
	button.Activated:Fire()
	assert(not request and button.selected)
	timers[1]()
	assert(button.selected)
	timers[2]()
	assert(not button.selected)
	button.Activated:Fire()
	button.Activated:Fire()
	assert(request and request[1]=="test" and request[2]=="cloak" and request[3]==1)
	assert(request[4]==Shared.Weapons.GadgetUpgrades.nextPrice(0))
	assert(request[5]==Shared.Weapons.GadgetUpgrades.PriceVersion and not button.enabled)
	attrs.Credits=0
	inbox:Fire("UpgradeBought")
	assert(not button.enabled and string.match(button.label,"NEED"))
	print("Upgrade confirmation, close/reset, timeout and request checks passed")
end
upgradeTests()

-- Exercise the shop screen, including its actual local cart code. Never fire a Roblox event.
local function featuredTests()
	local buttons, owned, cart = {}, {}, {}
	local opened, reviewing, busy, collection = false, false, false, nil
	local function event()
		local sig = signal()
		function sig:Connect(cb)
			self.callback = cb
			return { Disconnect = function() self.callback = nil end }
		end
		return sig
	end
	local actor = { DisplayName = "Test", Name = "Test", GetAttributeChangedSignal = event }
	function actor:GetAttribute(key)
		if key == "Owned" then return "" end
		return nil
	end
	game.Players = { LocalPlayer = actor }
	game.RunService = { RenderStepped = event() }
	local kit = { Colors = {}, Fonts = {}, toast = function() end }
	function kit.modal()
		local m = { body = {}, Closed = event() }
		function m:isOpen() return opened end
		function m:open() opened = true end
		function m:close() opened = false self.Closed:Fire() end
		return m
	end
	function kit.new(class)
		if class == "ViewportFrame" or class == "Camera" then return rb.Instance.new(class) end
		return {}
	end
	function kit.text() return {} end
	function kit.button(_, name, spec)
		local button = { click = spec.onActivated }
		function button:setLabel(value) self.label = value end
		function button:setSelected(value) self.selected = value end
		function button:setEnabled(value) self.enabled = value end
		table.insert(buttons, button)
		return button
	end
	local common = { credits = function() return 1000 end, cr = tostring, owns = function(id) return owned[id] end }
	local shop = { open = function(tab, opts) assert(tab == "Cosmetics" and p.shopItem(opts.item)) end }
	local code = fs.readFile("src/client/Screens/ShopScreen.luau")
	local review = assert(code:match("(function ShopScreen.reviewSet.-)\nfunction ShopScreen.close"))
	luau.load(review, { injectGlobals = true, environment = {
		ShopScreen = shop, Common = common, Progression = p, Kit = kit, cart = cart,
		isOpen = function() return true end, isBusy = function() return busy end,
		inCart = function(id) return table.find(cart, id) ~= nil end,
		addToCart = function(id) table.insert(cart, id) end,
		setCartOpen = function(value) reviewing = value end,
	} })()
	local ui = { Kit = kit, LandmarkCharm = charms, PlayerBanner = { new = function()
		return { root = {}, show = function(id) assert(p.shopItem(id).kind == "Banner") end }
	end } }
	local screens = { Parent = { UI = ui }, ShopScreen = shop, Armory = {
		Common = common, MyItemsPanel = { open = function(tab) collection = tab end },
	} }
	game.UserInputService={InputBegan=event(),GetFocusedTextBox=function() return nil end}
	local featured = run("client/Screens/FeaturedScreen", { game = game, require = env.require, script = { Parent = screens } })
	for _,key in {rb.Enum.KeyCode.B,rb.Enum.KeyCode.Escape,rb.Enum.KeyCode.ButtonB} do
		featured.open()
		game.UserInputService.InputBegan:Fire({KeyCode=key},false)
		assert(not opened)
	end
	featured.open()
	buttons[10].click()
	assert(not opened)
	print("Featured back keys and companion shop link passed")
	for i, set in config.FeaturedSets do
		table.clear(cart)
		featured.open()
		buttons[i].click()
		game.RunService.RenderStepped:Fire()
		assert(buttons[i].selected and buttons[6].enabled)
		local charm = config.LandmarkCharms[set.map]
		assert(p.isForSale(set.banner) and p.isForSale(charm))
		buttons[6].click()
		assert(reviewing and cart[1] == charm and cart[2] == set.banner and not opened)
		shop.reviewSet({charm, set.banner})
		assert(#cart == 2)
		table.clear(cart)
		owned[charm] = true
		featured.open()
		buttons[6].click()
		assert(#cart == 1 and cart[1] == set.banner)
		owned[set.banner] = true
		featured.open()
		collection = nil
		buttons[6].click()
		assert(collection == "Collections")
	end
	table.clear(owned)
	table.clear(cart)
	local pair = {"charm_ember_core", "banner_ember"}
	busy = true
	shop.reviewSet(pair)
	assert(#cart == 0)
	busy = false
	for i = 1, p.MaxCartItems - 1 do cart[i] = tostring(i) end
	shop.reviewSet(pair)
	assert(#cart == p.MaxCartItems - 1)
	assert(not p.isForSale("banner_district09"))
	print("Featured sets, partial ownership, duplicates, capacity and pending checkout passed")
end
featuredTests()

-- Run the real reward and saved banner checks against old and inconsistent profiles.
local function rewardTests()
	local source = fs.readFile("src/server/Systems/DataService.luau")
	local grant = assert(source:match("(local function syncUnlocks.-\nend)"))
	local validate = assert(source:match("(local banner = Progression.shopItem%(profile.equipped.banner%).-return profile)"))
	local check = luau.load(grant .. "\nreturn function(profile) syncUnlocks(profile) " .. validate .. " end", {
		environment = { Progression = p }, injectGlobals = true,
	})()
	local profile = { level = 1, unlocks = {}, owned = {}, wishlist = { banner_district09 = true }, equipped = {} }
	check(profile)
	assert(profile.equipped.banner == "" and not profile.owned.banner_district09)
	profile.level = 2
	check(profile)
	assert(profile.owned.banner_district09 and not profile.wishlist.banner_district09)
	profile.equipped.banner = "banner_district09"
	check(profile)
	assert(profile.equipped.banner == "banner_district09")
	profile.equipped.banner = "banner_ember"
	check(profile)
	assert(profile.equipped.banner == "")
	profile.owned.banner_ember = true
	profile.equipped.banner = "banner_ember"
	check(profile)
	assert(profile.equipped.banner == "banner_ember")
	profile.equipped.banner = "charm_ember_core"
	profile.owned.charm_ember_core = true
	check(profile)
	assert(profile.equipped.banner == "")
	print("Level reward, missing, owned, unowned and wrong-slot banners passed")
end
rewardTests()

-- ShopSystem itself, with isolated profiles and in-memory remotes.
local function serverShopTests()
	local function actor(userId)
		return { UserId = userId, GetAttribute = function() return nil end }
	end
	local alice, bob = actor(1), actor(2)
	local profiles = {}
	for _, actor in { alice, bob } do
		profiles[actor] = { credits = 1000, owned = {}, wishlist = {}, equipped = {}, purchases = {} }
	end
	local remote, notices, cues = {}, {}, {}
	Shared.Net = { event = function(name)
		if not remote[name] then
			remote[name] = {
				OnServerEvent = signal(),
				FireClient = function(_, who, kind, a, b)
					if name == "CinematicCue" then
						table.insert(cues, { who = who, kind = kind, id = a, look = b })
					else
						notices[who] = kind
					end
				end,
			}
		end
		return remote[name]
	end }
	Shared.CinematicConfig = run("shared/CinematicConfig", { script = { Parent = Shared }, require = env.require })
	local badges = {}
	game.BadgeService = { AwardBadge = function(_, userId, badgeId) table.insert(badges, { userId, badgeId }) end }
	Shared.State = {}
	game.Players = { PlayerRemoving = signal() }
	local data = {
		MaxPurchases = 10, isVolatile = function() return false end,
		get = function(actor) return profiles[actor] end,
		update = function(actor, callback) callback(profiles[actor]) return true end,
	}
	local shopClock = 0
	local fakeOS = table.clone(os)
	fakeOS.clock = function() return shopClock end
	local shop = run("server/Systems/ShopSystem", {
		os = fakeOS,
		task = { spawn = function(fn, ...) fn(...) end },
		game = game, require = env.require, workspace = { GetServerTimeNow = function() return 10 end },
		script = { Parent = { DataService = data, LoadoutSystem = {} } },
	})
	shop.init()
	local buy, equip = remote.ShopBuy.OnServerEvent, remote.ShopEquip.OnServerEvent
	buy:Fire(alice, { "banner_ember", "banner_ember" })
	assert(notices[alice] == "ShopBought" and profiles[alice].credits == 700)
	buy:Fire(alice, { "charm_ember_core", "banner_ember" })
	assert(notices[alice] == "ShopError" and profiles[alice].credits == 700)
	assert(not profiles[alice].owned.charm_ember_core and #profiles[alice].purchases == 1)
	equip:Fire(bob, "banner_ember")
	assert(notices[bob] == "ShopEquipError" and not profiles[bob].equipped.banner)
	equip:Fire(alice, "banner_ember")
	assert(profiles[alice].equipped.banner == "banner_ember")
	equip:Fire(alice, "banner_ember")
	assert(profiles[alice].equipped.banner == "")
	buy:Fire(bob, { "banner_district09" })
	assert(profiles[bob].credits == 1000 and notices[bob] == "ShopError")
	profiles[bob].credits = 43000
	for _, id in { "pet_Cairn", "pet_Aerie", "pet_Brineback", "pet_Buoy", "pet_Frostfang", "pet_Anubis" } do
		shopClock += 2 -- allow a new rate window between purchase scenarios
		local amount = profiles[bob].credits - p.shopItem(id).price
		buy:Fire(bob, {id})
		assert(profiles[bob].owned[id] and profiles[bob].credits == amount)
		buy:Fire(bob, {id})
		assert(profiles[bob].credits == amount and notices[bob] == "ShopError")
		equip:Fire(bob,id)
		assert(profiles[bob].equipped.charm == id)
	end
	assert(profiles[bob].credits == 0)
	print("Six companion purchases, duplicate rejection, exact prices and equip passed")
	assert(p.shopItem("pet_Frostfang").price == p.shopItem("pet_Cairn").price and p.shopItem("pet_Anubis").price == p.shopItem("pet_Cairn").price)
	assert(p.shopItem("pet_Frostfang").rarity == "Epic" and p.shopItem("pet_Anubis").rarity == "Epic")
	-- [Cinematic] each companion purchase sends one unlock cue to the buyer; no badge while the ids are 0.
	assert(#cues == 6)
	for i, id in { "Cairn", "Aerie", "Brineback", "Buoy", "Frostfang", "Anubis" } do
		assert(cues[i].who == bob and cues[i].kind == "unlock" and cues[i].id == id)
	end
	assert(#badges == 0)
	-- [Cinematic] looks: owned companion with two looks only, known looks only, "A" clears the stored look.
	local look = remote.CompanionLook.OnServerEvent
	shopClock += 2
	look:Fire(bob, "Cairn", "B")
	assert(profiles[bob].equipped["look:Cairn"] == "B" and notices[bob] == "ShopEquipped")
	look:Fire(bob, "Cairn", "female")
	assert(profiles[bob].equipped["look:Cairn"] == "B" and notices[bob] == "ShopEquipError")
	look:Fire(bob, "Cairn", "A")
	assert(profiles[bob].equipped["look:Cairn"] == nil and notices[bob] == "ShopEquipped")
	shopClock += 2
	look:Fire(bob, "Buoy", "B")
	assert(profiles[bob].equipped["look:Buoy"] == nil and notices[bob] == "ShopEquipError")
	look:Fire(alice, "Aerie", "B")
	assert(profiles[alice].equipped["look:Aerie"] == nil and notices[alice] == "ShopEquipError")
	look:Fire(bob, { "Cairn" }, "B")
	look:Fire(bob, "Cairn", 2)
	assert(profiles[bob].equipped["look:Cairn"] == nil)
	-- [Cinematic] a nonzero badge id is awarded once on purchase.
	config.CompanionBadges.Cairn = 12345
	profiles[alice].credits = p.shopItem("pet_Cairn").price
	shopClock += 2
	buy:Fire(alice, { "pet_Cairn" })
	assert(profiles[alice].owned.pet_Cairn and #badges == 1 and badges[1][1] == 1 and badges[1][2] == 12345)
	config.CompanionBadges.Cairn = 0
	print("Companion unlock cues, badge, look picks (owned, known looks, A clears) passed")
	print("ShopSystem mock profiles passed: duplicate, mixed cart rollback, banner ownership and equip/remove")
end
serverShopTests()
