--!strict
-- Reactive lighting: lamps in connection groups, light switches, breakable / flickering lamps, emergency lighting.
--
-- A lamp is any EnvLamp model. It owns one light (PointLight on Root, at the kit's light position or its glow part).
-- Lamp attributes (server-written, replicated, so late joiners match):
--   Powered  group power from its switch (default true)
--   Broken   its destruction state is the last one (or it took LampDurability damage when it has no states)
--   Flicker  damaged past EnvConfig.Electrical.FlickerBelow: clients flicker it locally (cosmetic only)
-- When every lamp of a group is dark (switched off or broken), the group's EnvAlarm models glow as emergency lights
-- (attribute Emergency = true), so a room never goes fully black (brief ENV 08: keep accessible visibility).

local CollectionService = game:GetService("CollectionService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared")
local Env = Shared:WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvKit = require(Env.EnvKit)
local EnvNet = require(Env.EnvNet)
local DestructionService = require(script.Parent.DestructionService)

local E = EnvConfig.Electrical
local T = EnvConfig.Tags

local ElectricalService = {}

type Lamp = { model: Model, light: Light, glow: { BasePart }, group: string }
local lamps: { [Model]: Lamp } = {}

local function groupOf(m: Instance): string
	local g = m:GetAttribute("Group")
	return if type(g) == "string" then g else ""
end

local function updateEmergency(group: string)
	local lit = 0
	local total = 0
	for _, l in lamps do
		if l.group == group then
			total += 1
			if l.light.Enabled then
				lit += 1
			end
		end
	end
	for _, a in CollectionService:GetTagged(T.Alarm) do
		if groupOf(a) == group then
			a:SetAttribute("Emergency", total > 0 and lit == 0)
		end
	end
end

local function refresh(l: Lamp)
	local m = l.model
	local on = m:GetAttribute("Powered") ~= false and m:GetAttribute("Broken") ~= true
	l.light.Enabled = on
	for _, g in l.glow do
		g.Material = if on then Enum.Material.Neon else Enum.Material.SmoothPlastic
		local c = g:GetAttribute("GlowColor")
		if typeof(c) == "Color3" then
			g.Color = if on then c else c:Lerp(Color3.new(0.2, 0.2, 0.22), 0.7)
		end
	end
	updateEmergency(l.group)
end

local function register(m: Model)
	if lamps[m] then
		return
	end
	local kit = EnvKit.get(m:GetAttribute("KitId") :: any)
	local root = m.PrimaryPart or m:FindFirstChild("Root")
	if not (root and root:IsA("BasePart")) then
		return
	end
	local glow: { BasePart } = {}
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("Glow") then
			d:SetAttribute("GlowColor", d.Color)
			table.insert(glow, d)
		end
	end
	local att = root:FindFirstChild("LightPoint") :: Attachment?
	if not att then
		att = Instance.new("Attachment")
		att.Name = "LightPoint"
		local pos = if kit and kit.light then kit.light.position elseif kit and kit.sockets.Light then kit.sockets.Light
			elseif #glow > 0 then root.CFrame:PointToObjectSpace(glow[1].Position) else Vector3.new(0, -0.6, 0)
		att.Position = pos
		att.Parent = root
	end
	local light = (att :: Attachment):FindFirstChildOfClass("PointLight")
	if not light then
		local p = Instance.new("PointLight")
		p.Brightness = if kit and kit.light then kit.light.brightness else E.LampBrightness
		p.Range = if kit and kit.light then kit.light.range else E.LampRange
		p.Color = if kit and kit.light and kit.light.color then kit.light.color else E.LampColor
		p.Shadows = true
		p.Parent = att
		light = p
	end
	local l: Lamp = { model = m, light = light :: Light, glow = glow, group = groupOf(m) }
	lamps[m] = l
	if m:GetAttribute("Powered") == nil then
		m:SetAttribute("Powered", true)
	end
	m:SetAttribute("Broken", false)
	m:SetAttribute("Flicker", false)
	m:GetAttributeChangedSignal("Powered"):Connect(function()
		refresh(l)
	end)
	m:GetAttributeChangedSignal("Broken"):Connect(function()
		refresh(l)
	end)
	m:GetAttributeChangedSignal("Durability"):Connect(function()
		local d = m:GetAttribute("Durability") :: number?
		local mx = m:GetAttribute("MaxDurability") :: number?
		if d and mx and mx > 0 then
			m:SetAttribute("Flicker", d / mx < E.FlickerBelow and m:GetAttribute("Broken") ~= true)
		end
	end)
	m.Destroying:Connect(function()
		lamps[m] = nil
	end)
	refresh(l)
end

function ElectricalService.setGroupPower(group: string, on: boolean)
	for _, l in lamps do
		if l.group == group then
			l.model:SetAttribute("Powered", on)
		end
	end
	updateEmergency(group)
end

function ElectricalService.resetAll()
	local groups: { [string]: boolean } = {}
	for _, s in CollectionService:GetTagged(T.Switch) do
		local def = s:GetAttribute("DefaultOn")
		groups[groupOf(s)] = if def == nil then true else def == true
	end
	for _, l in lamps do
		local p = groups[l.group]
		l.model:SetAttribute("Powered", if p == nil then true else p)
		l.model:SetAttribute("Broken", false)
		l.model:SetAttribute("Flicker", false)
		refresh(l)
	end
	for _, a in CollectionService:GetTagged(T.Alarm) do
		a:SetAttribute("Emergency", false)
	end
end

function ElectricalService.start()
	for _, m in CollectionService:GetTagged(T.Lamp) do
		if m:IsA("Model") then
			register(m)
		end
	end
	CollectionService:GetInstanceAddedSignal(T.Lamp):Connect(function(m)
		if m:IsA("Model") then
			register(m)
		end
	end)
	DestructionService.StateChanged:Connect(function(m: Model, state: number, _prev: number, e: DestructionService.Entry)
		local l = lamps[m]
		if not l then
			return
		end
		local broken = state == #e.kit.states and #e.kit.states > 1
		if broken and m:GetAttribute("Broken") ~= true then
			local root = m.PrimaryPart
			if root then
				EnvNet.fx():FireAllClients("Spark", { pos = l.light.Parent and (l.light.Parent :: Attachment).WorldPosition or root.Position })
			end
		end
		m:SetAttribute("Broken", broken)
		if broken then
			m:SetAttribute("Flicker", false)
		end
	end)
end

return ElectricalService
