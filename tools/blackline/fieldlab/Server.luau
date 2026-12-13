--!strict
local Shared = game.ReplicatedStorage.CrosswireShared
local C = require(Shared.Config)
local Net = require(Shared.Net)
local Players = game:GetService("Players")
local Lab = workspace:WaitForChild("FieldLab")
local panels = Lab:WaitForChild("Panels")
local bots = Lab:WaitForChild("Simulations")
local template = panels:Clone()
local fx = Instance.new("Folder")
fx.Name = "Fragments"
fx.Parent = Lab
local now = workspace.GetServerTimeNow
local nextUpdate: { [Player]: number } = {}
local ready: { [Player]: number } = {}
local nextCut = 0
local generation = 0
local origins: { [Instance]: CFrame } = {}
local System = {}
local function restore()
	generation += 1
	fx:ClearAllChildren()
	panels:ClearAllChildren()
	for _, p in template:GetChildren() do
		p:Clone().Parent = panels
	end
	for _, bot in bots:GetChildren() do
		bot:SetAttribute("FrozenUntil", 0)
		bot:SetAttribute("OfflineUntil", 0)
	end
end
local function fall(p: BasePart)
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Parent = fx
	p.Anchored = false
	p:SetNetworkOwner(nil)
	p.AssemblyLinearVelocity = Vector3.new(0, -2, 6)
	p.AssemblyAngularVelocity = Vector3.new(2, math.random(), 0.3)
	game:GetService("Debris"):AddItem(p, C.DebrisTime)
end
local function cut(mode: number, index: number)
	local token = generation
	local pieces = {}
	for _, p in panels:GetChildren() do
		if
			p:IsA("BasePart")
			and p:GetAttribute("Breakable") == true
			and not p:GetAttribute("Support")
			and C.intersects(mode, index, p:GetAttribute("Column"), p:GetAttribute("Row"))
		then
			table.insert(pieces, p)
			p.Material = Enum.Material.Neon
			p.Color = C.Orange
		end
	end
	task.delay(C.CollapseWait, function()
		if token ~= generation then
			return
		end
		for _, p in pieces do
			if p.Parent == panels then
				fall(p)
			end
		end
		-- Only cells connected to the base along an unbroken column are retained.
		for x = 1, C.Columns do
			local supported = true
			for y = 1, C.Rows do
				local tile = panels:FindFirstChild("Panel_" .. x .. "_" .. y)
				if not tile then
					supported = false
				elseif
					not supported
					and tile:IsA("BasePart")
					and tile:GetAttribute("Breakable") == true
					and not tile:GetAttribute("Support")
				then
					fall(tile)
				end
			end
		end
	end)
end
function System.init()
	Net.init()
	for _, bot in bots:GetChildren() do
		if bot:IsA("Model") then
			origins[bot] = bot:GetPivot()
		end
		bot:SetAttribute("FrozenUntil", 0)
		bot:SetAttribute("OfflineUntil", 0)
	end
end
function System.start()
	local remote = Net.event("FieldLab")
	local function resetPlayer(p: Player)
		p:SetAttribute("Visor", false)
		p:SetAttribute("Scan", false)
		p:SetAttribute("FocusId", nil)
	end
	local function added(p: Player)
		resetPlayer(p)
		p.CharacterAdded:Connect(function()
			resetPlayer(p)
		end)
	end
	Players.PlayerAdded:Connect(added)
	for _, p in Players:GetPlayers() do
		added(p)
	end
	Players.PlayerRemoving:Connect(function(p)
		nextUpdate[p] = nil
		ready[p] = nil
	end)
	local function valid(p: Player, root: BasePart, id: any): Model?
		if not p:GetAttribute("Scan") or typeof(id) ~= "string" or #id > 12 then
			return nil
		end
		local bot = bots:FindFirstChild(id)
		if
			not bot
			or not bot:IsA("Model")
			or not bot.PrimaryPart
			or bot:GetAttribute("TeamSafe") ~= false
			or bot:GetAttribute("OfflineUntil") > now(workspace)
		then
			return nil
		end
		local delta = bot.PrimaryPart.Position - root.Position
		if
			delta.Magnitude > C.ScanRange
			or delta.Magnitude < 0.1
			or root.CFrame.LookVector:Dot(delta.Unit) < C.LockCone
		then
			return nil
		end
		local q = RaycastParams.new()
		q.FilterType = Enum.RaycastFilterType.Exclude
		q.FilterDescendantsInstances = { root.Parent :: Instance }
		local hit = workspace:Raycast(root.Position, delta, q)
		if hit and not hit.Instance:IsDescendantOf(bot) then
			return nil
		end
		return bot
	end
	remote.OnServerEvent:Connect(function(p: Player, action: any, a: any, b: any)
		local t = now(workspace)
		if typeof(action) ~= "string" or #action > 12 or t < (nextUpdate[p] or 0) then
			return
		end
		nextUpdate[p] = t + C.Interval
		local ch = p.Character
		local r = ch and ch:FindFirstChild("HumanoidRootPart")
		local h = ch and ch:FindFirstChildOfClass("Humanoid")
		if
			not r
			or not r:IsA("BasePart")
			or not h
			or h.Health <= 0
			or (r.Position - C.center(3, 2)).Magnitude > C.Range
		then
			return
		end
		if action == "Equip" then
			if p:GetAttribute("Visor") then
				resetPlayer(p)
			else
				p:SetAttribute("Visor", true)
			end
		elseif action == "Scan" and p:GetAttribute("Visor") then
			p:SetAttribute("Scan", not p:GetAttribute("Scan"))
			p:SetAttribute("FocusId", nil)
		elseif action == "Lock" then
			local target = valid(p, r, a)
			p:SetAttribute("FocusId", if target then target.Name else nil)
		elseif action == "Freeze" or action == "Detonate" then
			if t < (ready[p] or 0) or a ~= p:GetAttribute("FocusId") then
				return
			end
			local bot = valid(p, r, a)
			if not bot then
				return
			end
			ready[p] = t + C.EffectCooldown
			p:SetAttribute("ReadyAt", ready[p])
			bot:SetAttribute(if action == "Freeze" then "FrozenUntil" else "OfflineUntil", t + C.FreezeTime)
			if action == "Detonate" then
				p:SetAttribute("FocusId", nil)
			end
			remote:FireAllClients(action, bot:GetPivot().Position)
		elseif t >= nextCut and action == "Reset" then
			nextCut = t + C.ResetDelay
			restore()
		elseif
			t >= nextCut
			and action == "Cut"
			and typeof(a) == "number"
			and (a == 1 or a == 2 or a == 3)
			and typeof(b) == "number"
			and b % 1 == 0
			and b >= 1
			and b <= C.maxIndex(a)
		then
			nextCut = t + C.ResetDelay
			cut(a, b)
			remote:FireAllClients("Cut", a, b)
		end
	end)
	while task.wait(0.08) do
		local t = now(workspace)
		for bot, base in origins do
			if bot:IsA("Model") and bot.PrimaryPart then
				local off = bot:GetAttribute("OfflineUntil") > t
				if off ~= bot:GetAttribute("Offline") then
					bot:SetAttribute("Offline", off)
					for _, part in bot:GetChildren() do
						if part:IsA("BasePart") then
							part.Transparency = if off then 1 else 0
							part.CanCollide = not off
							part.CanQuery = not off
						end
					end
				end
				if not off and bot:GetAttribute("FrozenUntil") <= t then
					bot:PivotTo(base + Vector3.new(2 * math.sin(t + base.X), 0, 0))
				end
			end
		end
		for _, p in Players:GetPlayers() do
			local id = p:GetAttribute("FocusId")
			local r = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
			if id and (not r or not r:IsA("BasePart") or not valid(p, r, id)) then
				p:SetAttribute("FocusId", nil)
			end
		end
	end
end
return System
