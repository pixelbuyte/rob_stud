--!strict
-- Standalone Studio sandbox. No backend, production purchases, imports or persistent writes.
local fs = require("@lune/fs")
local rb = require("@lune/roblox")
local luau = require("@lune/luau")
local args = require("@lune/process").args
local function source(path)
	return fs.readFile("src/" .. path .. ".luau")
end
local function make(parent, class, name, contents)
	local node = rb.Instance.new(class)
	node.Name = name
	if contents then
		luau.compile(contents)
		node.Source = contents
	end
	node.Parent = parent
	return node
end
local function module(parent, name, contents)
	return make(parent, "ModuleScript", name, contents)
end
local function build(code)
	return luau.load(code, { environment = rb, injectGlobals = true })()
end
local place = rb.Instance.new("DataModel")
local world = place:GetService("Workspace")
-- The systems sit where the game keeps them (ServerScriptService.CrosswireServer.Systems) so
-- PortWildlifeSystem's script.Parent.Parent.Creator requires resolve.
local server = make(place:GetService("ServerScriptService"), "Folder", "CrosswireServer")
local scripts = make(server, "Folder", "Systems")
local creator = make(server, "Folder", "Creator")
local shared = make(place:GetService("ReplicatedStorage"), "Folder", "CrosswireShared")
for _, name in { "PortMotion", "PortWildlife", "PortFauna", "Config", "Net", "CinematicConfig" } do
	module(shared, name, source("shared/" .. name))
end
module(creator, "Gate", source("server/Creator/Gate"))
-- No creator context in the sandbox: the slam damages targets but cuts no building.
module(creator, "BuildingCut", [[return {cutInSphere=function() return 0 end,pushLoose=function() return 0 end}]])
local mapCode = source("server/Map/BreakwaterArena")
module(scripts, "Port", mapCode)
local port = build(mapCode).build(
	world,
	{ Teams = { Teal = { BrickColor = "Teal" }, Amber = { BrickColor = "Deep orange" } }, Match = {
		SpawnShieldSeconds = 3,
	} }
)
assert(#port.Spawns:GetChildren() == 8)
port.Spawns:Destroy()
local start = make(world, "SpawnLocation", "Start")
start.Anchored, start.Neutral, start.Duration = true, true, 0
start.Size, start.CFrame = rb.Vector3.new(8, 1, 8), rb.CFrame.new(-38, 0.5, 39)
local art = build(source("shared/PortFauna"))
local preview = make(world, "Folder", "Showcase")
for i, id in { "Aerie", "Buoy", "Brineback", "Cairn" } do
	local m = art.create(id, nil)
	for _, part in m:GetChildren() do
		part.CFrame = rb.CFrame.new(-38 + (i - 1) * 8, 2.2, 32) * part.CFrame
	end
	m.Parent = preview
end
module(shared, "State", [[return {get=function() return "Active" end}]])
module(make(shared, "Folder", "Util"), "TeamUtil", [[return {teamOf=function() return "Teal" end}]])
module(scripts, "ArenaSystem", [[return {active=function() return {id="Breakwater"} end}]])
module(scripts, "MapSystem", [[return {bots=workspace.Targets}]])
make(world, "Folder", "Targets")
module(
	scripts,
	"DataService",
	[[
local profiles={}
return {update=function(p,callback)
	local profile=profiles[p.UserId] or {petXP={}}
	profiles[p.UserId]=profile
	callback(profile)
	for id,v in profile.petXP do p:SetAttribute("PetXP_"..id,v) end
	return true
end}
]]
)
module(
	scripts,
	"WeaponSystem",
	[[
return {
	addWorldHandler=function() end,
	hazardDamage=function(target,amount,sourceId,origin)
		local h=target and target:FindFirstChildOfClass("Humanoid")
		if not h or target.Parent~=workspace.Targets then return false end
		h.DisplayName=tostring(sourceId).."  /  "..amount
		h.Health=math.max(1,h.Health-amount)
		return true
	end,
	damage=function(player,target,amount,skill)
		if target.Parent~=workspace.Targets then return false end
		target.Humanoid.DisplayName=skill.."  /  "..amount
		target.Humanoid.Health=math.max(1,target.Humanoid.Health-amount)
		task.delay(2,function()
			if target.Parent then
				target.Humanoid.DisplayName="PRACTICE"
				target.Humanoid.Health=100
			end
		end)
		return true
	end,
}
]]
)
module(scripts, "PortWildlifeSystem", source("server/Systems/PortWildlifeSystem"))
make(
	scripts,
	"Script",
	"Preview",
	[[
workspace.Showcase:Destroy()
require(script.Parent.Port).water(true)
local players=game:GetService("Players")
local function join(p)
	p:SetAttribute("FlowState","InMatch")
	local gui=Instance.new("ScreenGui")
	gui.Name="PreviewGuide"
	gui.ResetOnSpawn=false
	local label=Instance.new("TextLabel")
	label.AnchorPoint=Vector2.new(.5,0)
	label.Position=UDim2.fromScale(.5,.015)
	label.Size=UDim2.new(.84,0,0,52)
	label.BackgroundColor3=Color3.fromRGB(16,22,32)
	label.BackgroundTransparency=.12
	label.TextColor3=Color3.fromRGB(130,248,230)
	label.Font=Enum.Font.GothamBold
	label.TextWrapped=true
	label.TextSize=15
	local function update()
		label.Text="BREAKWATER    /    PRACTICE\n"..(p:GetAttribute("CompanionStatus") or "Approach a creature. Hold E to bond or F for Aerie’s slam.")
	end
	update()
	p:GetAttributeChangedSignal("CompanionStatus"):Connect(update)
	label.Parent=gui
	gui.Parent=p:WaitForChild("PlayerGui")
end
players.PlayerAdded:Connect(join)
for _,p in players:GetPlayers() do task.spawn(join,p) end
for _,pos in {Vector3.new(-34,3,32),Vector3.new(16,3,35),Vector3.new(54,3,28)} do
	local m=Instance.new("Model")
	m.Name="Practice"
	m:SetAttribute("CrosswireBot",true)
	m:SetAttribute("CrosswireTeam","Amber")
	local body=Instance.new("Part")
	body.Name="HumanoidRootPart"
	body.Size=Vector3.new(2,4,2)
	body.Position=pos
	body.Color=Color3.fromRGB(200,96,46)
	body.Parent=m
	local head=body:Clone()
	head.Name="Head"
	head.Size=Vector3.new(1.8,1.8,1.8)
	head.Position=pos+Vector3.new(0,2.9,0)
	head.Parent=m
	local weld=Instance.new("WeldConstraint")
	weld.Part0=body
	weld.Part1=head
	weld.Parent=head
	local h=Instance.new("Humanoid")
	h.RequiresNeck=false
	h.DisplayName="PRACTICE"
	h.Parent=m
	m.PrimaryPart=body
	m.Parent=workspace.Targets
	body:SetNetworkOwner(nil)
end
local system=require(script.Parent.PortWildlifeSystem)
system.init()
system.start()
]]
)
local bytes = rb.serializePlace(place)
local check = rb.deserializePlace(bytes)
assert(check:GetService("Workspace").Breakwater)
assert(check:GetService("ServerScriptService").CrosswireServer.Systems.PortWildlifeSystem.Source == source("server/Systems/PortWildlifeSystem"))
assert(check:GetService("ServerScriptService").CrosswireServer.Creator.Gate)
local output = assert(args[1], "Supply a new .rbxl output path")
assert(not fs.isFile(output), "Choose a new file to preserve previous previews")
fs.writeFile(output, bytes)
print("Verified standalone place", output, #bytes)
